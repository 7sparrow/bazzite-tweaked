"""KILL_WINDOW: force-close a stuck window from any bound button (send = "KILL_WINDOW").

It opens KWin's window picker (crosshair pointer) with queryWindowInfo, which only answers once a window is picked or
the picker is cancelled, however that happens (controller, mouse, keyboard). So Klutch knows exactly how long the
picker is open, and only then the controller's confirm and cancel buttons (default A and B, see config.kill_buttons)
are sent as Enter and Escape, which is what the picker listens to; the game doesn't get them. KWin's own "Kill Window"
(skull pointer) never says when it ends, so it can't be used for this.

The D-Bus call waits on its own thread; the input loop never does.
"""
import os
import signal
import threading

from evdev import ecodes as e

# never closed: the desktop and panels, the compositor, the session
PROTECTED = {"plasmashell", "kwin_wayland", "kwin_x11", "Xwayland", "ksmserver", "startplasma-wayland", "systemd"}


def _query():
    """Open the picker and wait. The picked window's info, or None (cancelled)."""
    from jeepney import DBusAddress, MessageType, new_method_call
    from jeepney.io.blocking import open_dbus_connection
    kwin = DBusAddress("/KWin", bus_name="org.kde.KWin", interface="org.kde.KWin")
    osd = DBusAddress("/org/kde/osdService", bus_name="org.kde.plasmashell", interface="org.kde.osdService")
    with open_dbus_connection(bus="SESSION") as conn:
        try:
            conn.send(new_method_call(osd, "showText", "ss", ("window-close", _query.hint)))
        except Exception:
            pass   # only the on-screen hint
        reply = conn.send_and_get_reply(new_method_call(kwin, "queryWindowInfo"))   # no timeout: until it's closed
        if reply.header.message_type != MessageType.method_return:
            name = str(reply.header.fields.get(4, ""))
            if name.endswith("UserCancel"):
                return None
            raise RuntimeError(name or "KWin refused")
        return {k: v[1] for k, v in reply.body[0].items()}


_query.hint = "Close which window?"


class WindowKiller:
    """Stands in for a virtual device in output.Router: a binding "presses" KILL_WINDOW on it."""

    def __init__(self, query=_query, kill=os.kill, log=lambda m: print(m, flush=True)):
        self.query, self.kill, self.log = query, kill, log
        self.active = False         # the picker is open
        self.confirm, self.cancel = e.BTN_SOUTH, e.BTN_EAST
        self.names = ("A", "B")
        self.taken = set()          # confirm/cancel buttons whose press went to the picker: their release does too

    def set_buttons(self, confirm, cancel, names):
        self.confirm, self.cancel, self.names = confirm, cancel, names

    # --- called like a uinput device ---
    def write(self, etype, code, value):
        if value == 1 and not self.active:
            self.active = True
            _query.hint = f"{self.names[0]} = close this window, {self.names[1]} = cancel"
            threading.Thread(target=self._pick, daemon=True, name="window-kill").start()

    def syn(self):
        pass

    # --- the engine asks this for every controller button ---
    def key_for(self, code, value):
        """What a controller button means right now: a key to tap, 0 = swallow it, None = not ours."""
        if value == 1 and self.active and code in (self.confirm, self.cancel):
            self.taken.add(code)
            return e.KEY_ENTER if code == self.confirm else e.KEY_ESC
        if value != 1 and code in self.taken:
            if value == 0:
                self.taken.discard(code)
            return 0
        return None

    def _pick(self):
        try:
            win = self.query()
        except Exception as err:
            self.active = False
            self.log(f"!! kill window: the window picker failed: {err}")
            return
        self.active = False     # first of all: the buttons are the game's again
        if win is None:
            self.log("kill window: cancelled")
            return
        self._close(win)

    def _close(self, win):
        name = win.get("resourceClass") or "?"
        try:
            pid = int(win.get("pid") or 0)
        except (TypeError, ValueError):
            pid = 0
        if pid <= 1 or pid == os.getpid():
            self.log(f"!! kill window: {name} has no usable process, nothing closed")
            return
        from .window_watch import process_name   # needs jeepney, like the picker itself
        if name in PROTECTED or process_name(pid) in PROTECTED:
            self.log(f"kill window: {name} is part of the desktop, nothing closed")
            return
        try:
            self.kill(pid, signal.SIGKILL)
        except OSError as err:
            self.log(f"!! kill window: can't close {name} ({pid}): {err.strerror}")
        else:
            self.log(f"kill window: closed {name} ({pid})")
