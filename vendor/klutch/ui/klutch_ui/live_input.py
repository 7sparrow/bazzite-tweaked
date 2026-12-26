"""Key and button presses as they happen, for the live view and for "press the key to send" (Record Input).

Reads the remapper's virtual devices (what apps receive) AND the real devices: a real device the remapper has
grabbed gives nothing to other readers, so there's no double report; one it leaves alone (switched off, or the
remapper not running) still shows up here. Runs in its own thread; reopens everything when /dev/input changes.
"""
import os
import select
import time

import evdev
from evdev import ecodes as e

from klutch.axes import TRIGGER_PRESS, TRIGGER_RELEASE
from klutch.devices import HAT_AXES, OWN_PREFIX, TRIGGER_AXES, kind_of
from klutch.names import code_name
from klutch.uhid_pad import PADDLE_SOURCE


class LiveInput:
    def __init__(self, emit, timed=None):
        self._emit = emit       # emit(kind, code name, value 0/1), called from this thread
        self._timed = timed     # the same with the event's own time, for recording macros
        self.axis_state = {}    # (device path, button) -> pressed

    def emit(self, kind, code, value, ts):
        if self._timed:
            self._timed(kind, code, value, ts)
        self._emit(kind, code, value)

    def _axis_buttons(self, d, ev):
        """[(button code, pressed)] that changed with this axis event (same thresholds as the remapper)."""
        out = []
        if ev.code in TRIGGER_AXES:
            btn = TRIGGER_AXES[ev.code]
            info = d.absinfo(ev.code)
            frac = (ev.value - info.min) / max(1, info.max - info.min)
            was = self.axis_state.get((d.path, btn), False)
            now = frac >= TRIGGER_PRESS if not was else frac > TRIGGER_RELEASE
            if now != was:
                self.axis_state[(d.path, btn)] = now
                out.append((btn, now))
        elif ev.code in HAT_AXES:
            neg, pos = HAT_AXES[ev.code]
            for btn, on in ((neg, ev.value < 0), (pos, ev.value > 0)):
                if self.axis_state.get((d.path, btn), False) != on:
                    self.axis_state[(d.path, btn)] = on
                    out.append((btn, on))
        return out

    @staticmethod
    def _open_all():
        """{fd: (device, kind, is Klutch's own pad)} for every keyboard, mouse and controller, real or Klutch's."""
        devs = {}
        for p in evdev.list_devices():
            try:
                d = evdev.InputDevice(p)
            except OSError:
                continue
            kind = d.name.split(" ", 1)[1] if d.name.startswith(OWN_PREFIX + " ") else kind_of(d)
            if kind:
                devs[d.fd] = (d, kind, d.name == OWN_PREFIX + " controller")
            else:
                d.close()
        return devs

    def _report(self, d, kind, own_pad, ev):
        if ev.type == e.EV_KEY and ev.value in (0, 1):
            # Klutch's uhid pad shows the extra buttons as Elite paddles: name them as the real pad does, or Record
            # Input would save buttons the real pad doesn't have
            code = PADDLE_SOURCE.get(ev.code, ev.code) if own_pad else ev.code
            self.emit("keyboard" if kind == "keys" else kind, code_name(code), ev.value, ev.timestamp())
        elif ev.type == e.EV_ABS and kind == "controller":
            # LT/RT and the D-pad are axes: report them as the buttons Klutch binds them as
            for code, on in self._axis_buttons(d, ev):
                self.emit("controller", code_name(code), int(on), ev.timestamp())
        elif ev.type == e.EV_REL and ev.code == e.REL_WHEEL and kind == "mouse" and ev.value:
            # a wheel notch, as the names combos use (a combo's second input can be recorded by scrolling)
            name = "WHEEL_UP" if ev.value > 0 else "WHEEL_DOWN"
            self.emit("mouse", name, 1, ev.timestamp())
            self.emit("mouse", name, 0, ev.timestamp())

    def run(self):
        devs, listing = {}, None
        while True:
            now = sorted(os.listdir("/dev/input"))
            if now != listing:
                listing = now
                for d, *_ in devs.values():
                    d.close()
                devs = self._open_all()
            if not devs:
                time.sleep(2)
                continue
            try:
                r, _, _ = select.select(list(devs), [], [], 2)
            except (OSError, ValueError):
                r = []
            for fd in r:
                if fd not in devs:
                    continue
                d, kind, own_pad = devs[fd]
                try:
                    for ev in d.read():
                        self._report(d, kind, own_pad, ev)
                except OSError:
                    listing = None  # a device went away: reopen everything next round
                    break
