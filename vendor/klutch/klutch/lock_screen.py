"""The controller on the lock screen: left stick = pointer, A = on-screen keyboard, then click.

While KDE's screen is locked nothing the controller does reaches Steam or the game (they keep running behind the lock
screen, and would act on presses you can't see). Instead:
    left stick   moves the pointer
    A            opens the on-screen keyboard; while that's open: left click
    B            backspace (held: repeats)
    X            shows / hides the on-screen keyboard
    Start        Enter
KDE's own controller pointer (KWin's gamecontroller plugin) steps aside while any program has the pad open, and Steam
and Klutch always do. Nothing here is logged: these presses type a password.

LockWatch follows KDE over D-Bus on its own thread; LockPad runs in the engine's loop.
"""
import os
import threading
import time

from evdev import UInput, ecodes as e

SAVER = ("/ScreenSaver", "org.freedesktop.ScreenSaver", "org.freedesktop.ScreenSaver")
KEYBOARD = ("/VirtualKeyboard", "org.kde.KWin", "org.kde.kwin.VirtualKeyboard")
RETRY_SECS = 5

STEP_SECS = 0.008        # pointer update interval while the stick is off centre
MAX_STEP_SECS = 0.05     # a late loop round never makes the pointer jump further than this much time is worth
DEADZONE = 0.18
SPEED = 1100             # units per second at full stick
CURVE = 2.0              # > 1: finer near the centre


class LockWatch:
    """locked and keyboard_visible, kept up to date. wake() is called (on this thread) when locked changes."""

    def __init__(self, wake, log=lambda m: print(m, flush=True)):
        self.wake, self.log = wake, log
        self.locked = False
        self.keyboard_visible = False

    def start(self):
        threading.Thread(target=self._run, daemon=True, name="lock-watch").start()

    def _run(self):
        told = False
        while True:
            try:
                self._follow()
            except Exception as err:   # no session bus yet, KWin restarting, ...
                if not told:
                    told = True
                    self.log(f"!! lock screen detection: {err}; retrying")
            self._set_locked(False)    # unknown: the controller must work normally
            time.sleep(RETRY_SECS)

    def _set_locked(self, on):
        if on != self.locked:
            self.locked = on
            self.wake()

    def _follow(self):
        from jeepney import DBusAddress, MatchRule, MessageType, message_bus, new_method_call
        from jeepney.io.blocking import open_dbus_connection
        with open_dbus_connection(bus="SESSION") as conn:
            for path, bus, iface, member in (SAVER + ("ActiveChanged",),
                                             (KEYBOARD[0], KEYBOARD[1], "org.freedesktop.DBus.Properties",
                                              "PropertiesChanged")):
                conn.send_and_get_reply(message_bus.AddMatch(
                    MatchRule(type="signal", sender=bus, path=path, interface=iface, member=member)), timeout=5)
            gone = MatchRule(type="signal", sender="org.freedesktop.DBus", interface="org.freedesktop.DBus",
                             member="NameOwnerChanged", path="/org/freedesktop/DBus")
            gone.add_arg_condition(0, SAVER[1])
            conn.send_and_get_reply(message_bus.AddMatch(gone), timeout=5)

            def ask(address, method, *args):
                reply = conn.send_and_get_reply(new_method_call(address, method, *args), timeout=5)
                if reply.header.message_type != MessageType.method_return:
                    raise RuntimeError(f"{method} refused: {reply.body}")
                return reply.body[0]

            props = DBusAddress(KEYBOARD[0], bus_name=KEYBOARD[1], interface="org.freedesktop.DBus.Properties")
            try:
                self.keyboard_visible = bool(ask(props, "Get", "ss", (KEYBOARD[2], "visible"))[1])
            except Exception:
                self.keyboard_visible = False   # no on-screen keyboard: the pointer still works
            self._set_locked(bool(ask(DBusAddress(SAVER[0], bus_name=SAVER[1], interface=SAVER[2]), "GetActive")))
            while True:
                msg = conn.receive()
                member = msg.header.fields.get(3)
                if msg.header.message_type != MessageType.signal:
                    continue
                if member == "ActiveChanged":
                    self._set_locked(bool(msg.body[0]))
                elif member == "PropertiesChanged" and "visible" in msg.body[1]:
                    self.keyboard_visible = bool(msg.body[1]["visible"][1])
                elif member == "NameOwnerChanged" and msg.body[0] == SAVER[1]:
                    raise RuntimeError("the lock screen service restarted")


def show_keyboard(on):
    """Show or hide the on-screen keyboard; on its own thread, so the input loop never waits for KWin."""
    def call():
        try:
            from jeepney import DBusAddress, Properties, new_method_call
            from jeepney.io.blocking import open_dbus_connection
            address = DBusAddress(KEYBOARD[0], bus_name=KEYBOARD[1], interface=KEYBOARD[2])
            msg = new_method_call(address, "forceActivate") if on else Properties(address).set("active", "b", False)
            with open_dbus_connection(bus="SESSION") as conn:
                conn.send_and_get_reply(msg, timeout=3)
        except Exception as err:
            print(f"!! on-screen keyboard: {err}", flush=True)
    threading.Thread(target=call, daemon=True, name="osk").start()


def make_pointer():
    from .output import OWN_PREFIX, OWN_VENDOR
    return UInput({e.EV_KEY: [e.BTN_LEFT, e.BTN_RIGHT], e.EV_REL: [e.REL_X, e.REL_Y]},
                  name=f"{OWN_PREFIX} pointer", vendor=OWN_VENDOR, product=0x0005)


class LockPad:
    """What the controller does while the screen is locked. The pointer device exists only that long."""

    KEYS = {e.BTN_EAST: e.KEY_BACKSPACE, e.BTN_START: e.KEY_ENTER}

    def __init__(self, watch, key_out, pointer=make_pointer, keyboard=show_keyboard, clock=time.monotonic):
        self.watch, self.key_out = watch, key_out     # key_out(code, value): send a keyboard key
        self.make_pointer, self.keyboard, self.clock = pointer, keyboard, clock
        self.active = False
        self.ui = None
        self.stick = {}          # device path -> [x, y], each -1..1
        self.down = {}           # (device path, button) -> code sent for it, None = swallowed
        self.rest = [0.0, 0.0]   # sub-pixel remainder
        self.last = 0.0

    def enter(self):
        self.active = True
        self.stick.clear()
        self.down.clear()
        self.rest = [0.0, 0.0]
        try:
            self.ui = self.make_pointer()
        except OSError as err:
            self.ui = None
            print(f"!! lock screen: no pointer ({err})", flush=True)

    def leave(self):
        """Back to normal. Buttons still held (the A that clicked Enter) stay ours until they're let go."""
        self.active = False
        for key, code in self.down.items():
            if code is not None:
                self._send(code, 0)
                self.down[key] = None
        self.stick.clear()
        if self.ui is not None:
            self.ui.close()
            self.ui = None

    def forget(self, path):
        """That controller went away: release what it held."""
        self.stick.pop(path, None)
        for key in [k for k in self.down if k[0] == path]:
            code = self.down.pop(key)
            if code is not None:
                self._send(code, 0)

    def _send(self, code, value):
        if code == e.BTN_LEFT:
            if self.ui is not None:
                self.ui.write(e.EV_KEY, code, value)
                self.ui.syn()
        else:
            self.key_out(code, value)

    def take(self, d, ev):
        """One controller event. True: it was for the lock screen, don't pass it on."""
        if ev.type == e.EV_KEY:
            key = (d.path, ev.code)
            if ev.value != 1:
                if key not in self.down:
                    return self.active
                if ev.value == 0:
                    code = self.down.pop(key)
                    if code is not None:
                        self._send(code, 0)
                return True
            if not self.active:
                self.down.pop(key, None)
                return False
            self.down[key] = self._press(ev.code)
            return True
        if not self.active:
            return False
        if ev.type == e.EV_ABS and ev.code in (e.ABS_X, e.ABS_Y):
            info = d.absinfo(ev.code)
            half = max(1, (info.max - info.min) / 2)
            was_still = self.deadline() is None
            self.stick.setdefault(d.path, [0.0, 0.0])[ev.code == e.ABS_Y] = (ev.value - info.min) / half - 1
            if was_still:
                self.last = self.clock()
        return True

    def _press(self, button):
        """What this press does; returns the code to release later, if any."""
        code = self.KEYS.get(button)
        if button == e.BTN_X:
            self.keyboard(not self.watch.keyboard_visible)
        elif button == e.BTN_SOUTH:
            if self.watch.keyboard_visible:
                code = e.BTN_LEFT
            else:
                self.keyboard(True)
        if code is not None:
            self._send(code, 1)
        return code

    def _speed(self):
        vx = vy = 0.0
        for x, y in self.stick.values():
            size = (x * x + y * y) ** 0.5
            if size > DEADZONE:
                v = SPEED * min(1.0, (size - DEADZONE) / (1 - DEADZONE)) ** CURVE / size
                vx, vy = vx + x * v, vy + y * v
        return vx, vy

    def deadline(self):
        """When the pointer moves next (clock time), or None while the stick rests."""
        return self.last + STEP_SECS if self.active and any(self._speed()) else None

    def move(self):
        """Move the pointer if it's due."""
        due, now = self.deadline(), self.clock()
        if due is None or now < due or self.ui is None:
            return
        dt, self.last = min(now - self.last, MAX_STEP_SECS), now
        for i, (axis, v) in enumerate(zip((e.REL_X, e.REL_Y), self._speed())):
            self.rest[i] += v * dt
            whole = int(self.rest[i])
            if whole:
                self.rest[i] -= whole
                self.ui.write(e.EV_REL, axis, whole)
        self.ui.syn()


def wake_pipe(fd):
    """wake() for LockWatch: makes the engine's select() return."""
    def wake():
        try:
            os.write(fd, b"l")
        except OSError:
            pass
    return wake
