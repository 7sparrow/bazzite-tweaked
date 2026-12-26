"""The remapper's main loop: reads every grabbed device, runs the bindings, writes the virtual devices.

One thread, event driven: it sleeps in select() until a device has input, a binding's timer is due, or the window
watcher reports a focus change. Everything that changes while running is picked up live:
    the bindings file      checked every 0.25 s; a broken file keeps the last good bindings
    devices                scanned every 2 s (pads waking up, replugged mice)
    the focused window     pushed by window_watch.py; can switch the active profile
    GameSir Konnect        its status file, when that link is on (see konnect.py)
    klutch-pad             hands over the G7's node when it's hidden from Steam (see pad_hider.py)
Pause/Break (or SIGUSR1) toggles all remapping off and on.
"""
import faulthandler
import os
import select
import signal
import time

from evdev import ecodes as e

from . import config, konnect, paths, profiles
from .actions import PressLog
from .axes import AxisButtons
from .bindings import BindingSet
from .devices import open_sources
from .grabber import Grabber, pad_kind_from, wait_until_released
from .lock_screen import LockPad, LockWatch, wake_pipe
from .pad_hider import PADS, PadHider
from .names import WHEEL_DOWN, WHEEL_UP, code_name
from .output import Router, emit_keys, make_keys_device
from .running_games import RunningGames
from .seen_buttons import SeenButtons

CONFIG_CHECK_SECS = 0.25
SCAN_SECS = 2
RUMBLE_SWEEP_SECS = 0.1
IDLE_WAKE_SECS = 0.2        # loop wake-up when nothing is due (doesn't add latency: input wakes it at once)
WATCHDOG_SECS = 3           # a loop round longer than this dumps every thread's stack to the log
STALL_SECS = 1              # a round longer than this stops rumble (its "off" may have been lost)
KBM_ACTIVITY_SECS = 0.5     # paths.KBM_ACTIVITY is touched at most this often


class Engine:
    def __init__(self, args):
        self._kbm_touched = {}   # _note_kbm: device name -> when it last wrote paths.KBM_ACTIVITY
        self.args = args
        self.config_path = args.config
        self.only = args.only.split(",")
        self.matches = {k: getattr(args, k) for k in ("keyboard", "mouse", "controller")}
        self.paused = False
        self.toggle_requests = []
        self.held = {}        # kind -> buttons physically down
        self.held_at = {}     # (kind, code) -> when it went down, for combo time limits
        self.pressed_by = {}  # (kind, code) -> the action that took the press, or None if it went straight through
        self.current = None   # (mode, binds, settings) last applied, re-applied when a new kind of device appears
        self.game = None      # the game GameSir Konnect has loaded
        self.konnect_mtime = None
        self.focused = None   # the focused window
        self.pending_windows = []
        self.running_games = None   # running_games.py, only in the service

    # --- start and stop ---
    def run(self):
        try:
            self.current = config.load(self.config_path)
        except (OSError, ValueError) as err:
            raise SystemExit(f"{self.config_path}: {err}")
        sources = open_sources(self.only, self.matches)
        if not sources:
            raise SystemExit("Nothing to grab")
        wait_until_released(sources)

        os.makedirs(paths.CAPTURES, exist_ok=True)
        self.log = PressLog(os.path.join(paths.CAPTURES, time.strftime("live-%Y%m%d-%H%M%S.jsonl")),
                            self.args.show_all)
        try:
            integrations = config.read(self.config_path).get("integrations", {})
        except (OSError, ValueError):
            integrations = {}
        pad_kind = pad_kind_from(integrations)
        print(f"{'controller':<10} virtual pad: {pad_kind}", flush=True)

        self.sources = sources
        self.grabber = Grabber(sources, self.only, self.matches, self.log, pad_kind,
                               rumble_wanted=bool(integrations.get("forward_rumble", True)),
                               retire_kind=lambda kind: self.bindings.retire_kind(kind), on_lost=self._device_lost)
        self.grabber.disabled = set(self.current[2]["disabled"])
        # [integrations] hide_pad_from_steam, applied from the loop (the helper asks it). Read here, not only at the
        # first profile switch/reload: that left Steam seconds after a Klutch start to grab the real pad.
        self.hide_pad = self.current[2].get("hide_pad", False)
        self.lock_screen_on = self.current[2].get("lock_screen", True)
        self.hider = PadHider(wants=self._hide_wanted, holds=self.grabber.holds)
        self.hider.listen()
        self.grabber.hider = self.hider
        self.seen_buttons = SeenButtons()
        try:
            self.keys_ui = make_keys_device()
            self.grabber.all_uis.append(self.keys_ui)
            self.route = Router(self.grabber.uis, self.keys_ui)
            self.bindings = BindingSet(self.log, self.route)
            self.axes = AxisButtons(self.bindings.is_bound)
            self.grabber.attach_initial()
            print()
            self.route.killer.set_buttons(*self.current[2]["kill_buttons"])
            self.apply(*self.current[:2])
            stop = f"in {self.args.seconds:.0f}s or on Ctrl+C" if self.args.seconds else "on Ctrl+C"
            print(f"\nEdit and save {self.config_path} to change bindings live. Stops {stop}.")
            print(f"Pause/Break (or: kill -USR1 {os.getpid()}) toggles the remapping on/off.\n", flush=True)
            signal.signal(signal.SIGUSR1, lambda *_: self.toggle_requests.append(1))
            signal.signal(signal.SIGTERM, self._stop)   # systemctl stop: clean up like Ctrl+C
            if self.args.service and integrations.get("share_games", True):
                self.running_games = RunningGames(self.config_path, log=lambda m: print(m, flush=True))
                self.running_games.start()
            self._start_window_watch()
            self.lock_watch = LockWatch(wake_pipe(self.wake_w))
            self.lock_pad = LockPad(self.lock_watch, lambda code, value: emit_keys(self.route, code, value))
            self.lock_watch.start()
            self.loop()
        except KeyboardInterrupt:
            pass
        finally:
            faulthandler.cancel_dump_traceback_later()
            if self.running_games:
                self.running_games.stop()
            if hasattr(self, "lock_pad"):
                self.lock_pad.leave()
            if hasattr(self, "bindings"):
                self.bindings.retire_all()
            self.grabber.release_all()
            self.hider.close()   # after letting go of the pad: Steam picks the real G7 up again
            self.log.close()
            print(f"\nReleased everything. Saved to {self.log.path}", flush=True)

    @staticmethod
    def _stop(*_):
        raise KeyboardInterrupt

    # --- bindings ---
    def apply(self, mode, binds, settings=None):
        if settings is not None:
            self.grabber.set_disabled(settings["disabled"])
            self.hide_pad = settings.get("hide_pad", False)
            self.lock_screen_on = settings.get("lock_screen", True)
            if "kill_buttons" in settings:
                self.route.killer.set_buttons(*settings["kill_buttons"])
        lines = self.bindings.apply(mode, binds, self.grabber.uis, self.sources)
        print("Bindings:", flush=True)
        print("\n".join(lines) or "  (no bindings)", flush=True)
        self.log.write({"t": round(time.time(), 4), "bindings": lines, "mode": mode})

    def switch(self, cfg, headline, record=None):
        """Apply newly loaded bindings (a profile switch or an edited file)."""
        print(f"\n===== {headline} =====", flush=True)
        if record:
            self.log.write({"t": round(time.time(), 4), "preset": cfg[2]["preset"], **record})
        self.current = cfg
        self.apply(*cfg)
        print(flush=True)

    def _profile_headline(self, cfg):
        return profiles.describe(cfg[2]["preset"], cfg[2]["preset_source"], self.focused)

    def flip(self):
        """Pause/resume all remapping."""
        self.paused = not self.paused
        self.bindings.set_paused(self.paused)
        state = "PAUSED: everything passes straight through" if self.paused else "ACTIVE: bindings on"
        print(f"\n===== {state} =====\n", flush=True)
        self.log.write({"toggle": "paused" if self.paused else "active", "t": time.time()})

    # --- what can change while running ---
    def _config_mtime(self):
        try:
            return os.stat(self.config_path).st_mtime_ns
        except OSError:
            return None

    def check_config(self):
        """The bindings file was saved: reload it."""
        try:
            cfg = config.load(self.config_path, self.game, self.focused)
        except (OSError, ValueError) as err:
            print(f"\n!! {os.path.basename(self.config_path)} not applied, keeping the old bindings: {err}\n",
                  flush=True)
            return
        changed = cfg[2]["preset"] != self.current[2].get("preset")
        self.switch(cfg, self._profile_headline(cfg) if changed else "bindings reloaded")

    def follow_konnect(self):
        """Whether the game GameSir Konnect has loaded changed (always None while that link is off)."""
        if not self.current[2].get("konnect", False):
            if self.game is not None:
                self.game = None
                return True
            return False
        path = self.current[2].get("konnect_status")
        try:
            m = os.stat(path).st_mtime_ns if path else None
        except OSError:
            m = None
        stale = m and time.time() - m / 1e9 > konnect.STALE_AFTER and self.game
        if m == self.konnect_mtime and not stale:
            return False
        self.konnect_mtime = m
        g = konnect.current_game(path)
        if g == self.game:
            return False
        self.game = g
        return True

    def reload_for_game(self):
        try:
            cfg = config.load(self.config_path, self.game, self.focused)
        except (OSError, ValueError) as err:
            print(f"!! can't apply the preset: {err}", flush=True)
            return
        headline = self._profile_headline(cfg)
        if not cfg[2]["preset"] and self.game:
            headline += f" ({self.game} has no Klutch preset)"
        self.switch(cfg, headline, {"game": self.game})

    def _start_window_watch(self):
        """The focused window comes from a KWin script over D-Bus (window_watch.py), on its own thread; it stores
        the window and wakes the loop through a pipe."""
        self.wake_r, self.wake_w = os.pipe()
        os.set_blocking(self.wake_r, False)
        try:
            from . import window_watch
        except ImportError as err:
            print(f"!! window detection off: {err} (install python3-jeepney)", flush=True)
            self._detection_status(False, f"the Python module jeepney is missing ({err}); install python3-jeepney")
        else:
            window_watch.start(self._on_window, log=lambda m: print(m, flush=True), status=self._detection_status)

    def _on_window(self, win):   # window watcher thread
        self.pending_windows.append(win)
        try:
            os.write(self.wake_w, b"w")
        except OSError:
            pass
        if self.running_games:   # after waking the loop: this reads /proc and must not hold up a profile switch
            try:
                self.running_games.window(win)
            except Exception as err:   # never let it end window detection
                print(f"!! running games: {err}", flush=True)

    def _detection_status(self, ok, msg):
        """For the UI's warning: whether window detection works, and why not (only the service writes it)."""
        if not self.args.service:
            return
        import json
        try:
            os.makedirs(os.path.dirname(paths.WINDOW_DETECTION), exist_ok=True)
            with open(paths.WINDOW_DETECTION + ".tmp", "w") as f:
                json.dump({"ok": ok, "error": msg, "pid": os.getpid(), "t": round(time.time(), 3)}, f)
            os.replace(paths.WINDOW_DETECTION + ".tmp", paths.WINDOW_DETECTION)
        except OSError:
            pass

    def follow_window(self):
        """A focus/title change: switch profile if the window rules now pick a different one."""
        win = None
        while self.pending_windows:
            win = self.pending_windows.pop(0)
        try:
            while os.read(self.wake_r, 256):
                pass
        except (BlockingIOError, OSError):
            pass
        if win is None:
            return
        self.focused = win
        try:
            cfg = config.load(self.config_path, self.game, win)
        except (OSError, ValueError):
            return  # a broken file is reported by the reload check
        if cfg[2]["preset"] == self.current[2].get("preset"):
            return
        self.switch(cfg, self._profile_headline(cfg), {"window": win})

    def _hide_wanted(self, vendor=None, product=None):
        """Whether the G7 should be hidden from Steam now: the setting is on and Klutch takes controllers (and that
        pad isn't switched off in Klutch)."""
        if not self.hide_pad or "controller" not in self.only:
            return False
        pads = [(vendor, product)] if vendor is not None else PADS
        # a pad switched off in Klutch isn't grabbed, so it must stay visible (or it would work nowhere)
        return all(f"{v:04x}:{p:04x}" not in self.grabber.disabled for v, p in pads)

    def follow_lock(self):
        """The screen was locked or unlocked: hand the controller to the lock screen, or back (lock_screen.py)."""
        if self.lock_watch.locked:
            self.bindings.stop_macros()   # a repeating one would type on the lock screen
        on = self.lock_watch.locked and self.lock_screen_on
        if on == self.lock_pad.active:
            return
        if on:
            if self.grabber.uis.get("controller") is not None:
                self._device_lost("controller")   # let go of everything: Steam won't see the releases
                self.grabber._release_pad()
            self.lock_pad.enter()
        else:
            self.lock_pad.leave()
        print(f"lock screen: controller {'moves the pointer' if on else 'back to normal'}", flush=True)

    def _device_lost(self, kind):
        self.held.get(kind, set()).clear()
        for key in [k for k in self.pressed_by if k[0] == kind]:
            del self.pressed_by[key]
        self.bindings.retire_kind(kind)

    # --- the loop ---
    def loop(self):
        end = time.time() + self.args.seconds if self.args.seconds else float("inf")
        seen_mtime, next_check, next_scan, next_sweep = self._config_mtime(), 0, time.time() + SCAN_SECS, 0
        last_round = time.time()
        grabber = self.grabber
        while time.time() < end:
            # Watchdog: if one round of this loop takes too long, every thread's stack goes to the log.
            faulthandler.dump_traceback_later(WATCHDOG_SECS, exit=False)
            dls = [x for x in (t.deadline() for t in self.bindings.all()) if x]
            timeout = max(0, min(dls) - time.time()) if dls else IDLE_WAKE_SECS
            due = self.lock_pad.deadline()
            if due is not None:
                timeout = min(timeout, max(0, due - time.monotonic()))
            up = grabber.uhid_pad()
            hider = self.hider
            hider.set_enabled(self._hide_wanted())   # only runs the helper when it changes
            hfd = hider.fileno()
            try:
                r, _, _ = select.select(list(grabber.by_fd) + [self.wake_r] + grabber.extra_fds()
                                        + ([hfd] if hfd is not None else []), [], [], timeout)
            except InterruptedError:
                r = []
            if hfd is not None and hfd in r:
                r.remove(hfd)
                hider.handle()
                if hider.arrived:   # a hidden pad's node came in: pick it up now, not at the next 2 s scan
                    hider.arrived = False
                    next_scan = 0
            if grabber.relay.ui and grabber.relay.ui.fd in r:
                r.remove(grabber.relay.ui.fd)
                grabber.relay.handle()
            if up and up.fd in r:
                r.remove(up.fd)
                up.handle()
            # A stall can overflow the kernel's uhid output queue, which may drop the game's "rumble off": stop
            # rumble as a safe default; the game's next update turns it back on.
            gap = time.time() - last_round
            last_round = time.time()
            if up and gap > STALL_SECS and up.rumble_now != (0, 0):
                print(f"{'rumble':<10} loop stalled {gap:.1f} s: rumble stopped as a precaution", flush=True)
                up.rumble(0, 0)
            if self.wake_r in r:
                r.remove(self.wake_r)
                self.follow_window()
            self.follow_lock()
            self.lock_pad.move()
            while self.toggle_requests:
                self.toggle_requests.pop()
                self.flip()
            now = time.time()
            if grabber.relay.ui and now >= next_sweep:
                next_sweep = now + RUMBLE_SWEEP_SECS
                grabber.relay.sweep()
            if now >= next_check:
                next_check = now + CONFIG_CHECK_SECS
                m = self._config_mtime()
                if m != seen_mtime:
                    seen_mtime = m
                    self.check_config()
                if self.follow_konnect():
                    self.reload_for_game()
            if now >= next_scan:
                next_scan = now + SCAN_SECS
                if grabber.scan():
                    self.switch(self.current, "new device, bindings re-applied")
            for t in self.bindings.all():
                dl = t.deadline()
                if dl and now >= dl:
                    t.on_timeout(now)
            for fd in r:
                if fd not in grabber.by_fd:
                    continue  # detached earlier in this round
                d, kind = grabber.by_fd[fd]
                try:
                    events = list(d.read())
                except OSError:
                    print(f"{d.name} disconnected; carrying on and grabbing it again when it's back", flush=True)
                    self.lock_pad.forget(d.path)
                    grabber.detach(d, kind)
                    continue
                if kind == "controller":
                    events = [ev for ev in events if not self.lock_pad.take(d, ev)]
                    events = self.axes.convert(d, events, self.paused)
                else:
                    self._note_kbm(d.name, events)
                for ev in events:
                    self.handle(d, kind, ev)

    def _note_kbm(self, name, events):
        """A grabbed keyboard/mouse was used (key press, movement, click, wheel): write its name to
        paths.KBM_ACTIVITY, at most every KBM_ACTIVITY_SECS per device. Readers decide which names count (a
        controller's own mouse interface is grabbed as a mouse too)."""
        now = time.monotonic()
        if now - self._kbm_touched.get(name, float("-inf")) < KBM_ACTIVITY_SECS:
            return
        if not any(ev.type == e.EV_REL or (ev.type == e.EV_KEY and ev.value == 1) for ev in events):
            return
        self._kbm_touched[name] = now
        try:
            os.makedirs(paths.RUNTIME_DIR, exist_ok=True)
            tmp = paths.KBM_ACTIVITY + ".tmp"
            with open(tmp, "w") as f:
                f.write(name + "\n")
            os.replace(tmp, paths.KBM_ACTIVITY)
        except OSError:
            pass  # best effort: never let this disturb input

    # --- one input event ---
    def handle(self, d, kind, ev):
        if ev.type == e.EV_KEY and ev.code == e.KEY_PAUSE:
            if ev.value == 1:
                self.flip()
            return
        if kind == "mouse" and ((ev.type == e.EV_KEY and ev.value == 1 and ev.code >= e.BTN_MISC) or
                                (ev.type == e.EV_REL and ev.code == e.REL_HWHEEL)):
            self.seen_buttons.note(d.name, ev.code if ev.type == e.EV_KEY else "tilt")
        if kind == "controller" and ev.type == e.EV_KEY:
            key = self.route.killer.key_for(ev.code, ev.value)
            if key is not None:     # the window picker is open: this press is for it, not for the game
                if key:
                    for value in (1, 0):
                        emit_keys(self.route, key, value)
                return
        if ev.type == e.EV_KEY and self._combo_key(kind, ev):
            return
        if ev.type == e.EV_REL and ev.code in (e.REL_WHEEL, e.REL_WHEEL_HI_RES) and not self.paused \
                and self._combo_wheel(kind, ev):
            return
        if ev.type == e.EV_KEY:
            kind_taps = self.bindings.taps.get(kind, {})
            action = kind_taps.get(ev.code)
            key = (kind, ev.code)
            if ev.value == 1:
                self.pressed_by[key] = action
                for t in kind_taps.values():
                    if t is not action:
                        t.flush()   # settle other buttons' pending presses first, so the order holds
            elif key in self.pressed_by and self.pressed_by[key] is not action:
                # The bindings changed while the button was down (a profile switch). Its release/repeat belongs to
                # whatever took the press: a key that went straight through is released as itself; an action that
                # was replaced already released its output when it was retired, so there's nothing left to send.
                owner = self.pressed_by[key]
                if ev.value == 0:
                    del self.pressed_by[key]
                if owner is not None:
                    return
                action = None
            elif ev.value == 0:
                self.pressed_by.pop(key, None)
            if action:
                action.on_trigger(ev.value, ev.timestamp())
                return
            if ev.value == 1 and ev.code == e.KEY_C and not self.args.service and \
                    {e.KEY_LEFTCTRL, e.KEY_RIGHTCTRL} & set(d.active_keys()):
                raise KeyboardInterrupt
            if self.args.debug:
                print(f"    fwd {d.path[-7:]} {code_name(ev.code)} {ev.value}", flush=True)
        if kind == "mouse" and ev.type == e.EV_KEY and ev.code < e.BTN_MISC:
            out = self.route(ev.code)   # a mouse's own keys come out of the one keyboard too
            out.write_event(ev)
            out.syn()
            return
        self.grabber.uis[kind].write_event(ev)

    def _combo_ready(self, c, ts):
        """Whether combo c's hold button is down (and was pressed recently enough, if the combo has a window)."""
        if c.hold not in self.held.get(c.hold_kind, ()):
            return False
        return not c.window or ts - self.held_at.get((c.hold_kind, c.hold), ts) <= c.window

    def _hold_action(self, c):
        return self.bindings.taps.get(c.hold_kind, {}).get(c.hold)

    def _combo_key(self, kind, ev):
        """Track held buttons and let combos take a key event. True if a combo used it."""
        kind_held = self.held.setdefault(kind, set())
        kind_used = self.bindings.consumed.setdefault(kind, {})
        kind_taps = self.bindings.taps.get(kind, {})
        ts = ev.timestamp()
        if ev.value == 1:
            kind_held.add(ev.code)
            self.held_at[(kind, ev.code)] = ts
        elif ev.value == 0:
            kind_held.discard(ev.code)
            for kind_combos in self.bindings.combos.values():
                for hc in kind_combos:
                    if hc.hold == ev.code and hc.hold_kind == kind:
                        hc.hold_released()
        c = kind_used.get(ev.code)
        if c:  # a combo's `with` button: its repeat/release belong to the combo
            if ev.value == 0:
                c.release()
                del kind_used[ev.code]
                wt = kind_taps.get(ev.code)
                if getattr(wt, "combo_with", False) and wt.state != "IDLE":
                    wt.on_trigger(0, ts)  # held back: sends nothing; instant: its release
            return True
        if ev.value != 1 or self.paused:
            return False
        kind_combos = self.bindings.combos.get(kind, [])
        c = next((c for c in kind_combos if ev.code in c.withs and self._combo_ready(c, ts)), None)
        if not c:
            # `with` first, then hold: same as hold first, then `with`
            c = next((c for c in kind_combos if c.hold == ev.code and c.hold_kind == kind
                      and c.pending is None and not c.out_down and any(
                          w in kind_held and getattr(kind_taps.get(w), "combo_with", False)
                          and kind_taps[w].state == "DOWN" for w in c.withs)), None)
            if c:
                w = next(w for w in c.withs if w in kind_held and kind_taps.get(w) and kind_taps[w].state == "DOWN")
                kind_taps[w].cancel()
                hold_tap = kind_taps.get(ev.code)
                if hold_tap:
                    hold_tap.on_trigger(1, ts)
                kind_used[w] = c
                if c.hold_secs:
                    c.arm(w, ts)
                    if hold_tap:
                        hold_tap.combo_armed()
                else:
                    c.press(ts, timed=False)
                    if hold_tap:
                        hold_tap.cancel()
                return True
        if c and c.hold_secs and c.pending is None:
            c.arm(ev.code, ts)  # fires later from on_timeout, or not at all
            if self._hold_action(c):
                self._hold_action(c).combo_armed()
            kind_used[ev.code] = c
            return True
        if c:
            c.press(ts, timed=False)
            kind_used[ev.code] = c
            hold_tap = self._hold_action(c)
            if hold_tap:
                hold_tap.cancel()
            return True
        # Any other press settles held-back combo hold buttons on other devices (the same device is covered by
        # the flush in handle()), e.g. Right Ctrl + mouse click.
        for other, other_taps in self.bindings.taps.items():
            if other != kind:
                for t in other_taps.values():
                    if getattr(t, "guard", False):
                        t.flush()
        return False

    def _combo_wheel(self, kind, ev):
        """A scroll notch while a combo's hold button is down: one key tap per notch, the scroll swallowed."""
        way = WHEEL_UP if ev.value > 0 else WHEEL_DOWN
        ts = ev.timestamp()
        c = next((c for c in self.bindings.combos.get(kind, []) if way in c.withs and self._combo_ready(c, ts)), None)
        if not c:
            return False
        if ev.code == e.REL_WHEEL:   # the hi-res events of the same notch are just swallowed
            c.press(ts, timed=True)
            hold_tap = self._hold_action(c)
            if hold_tap:
                hold_tap.cancel()
        return True
