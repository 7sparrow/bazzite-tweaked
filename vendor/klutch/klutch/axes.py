"""LT/RT and the D-pad as buttons.

On an XInput pad these are axes (ABS_Z/ABS_RZ for the triggers, ABS_HAT0X/Y for the D-pad). While one of them has a
binding, its axis is turned into press/release events with evdev's button codes (BTN_TL2, BTN_DPAD_UP...), so
bindings treat them like any other button. Unbound, the axis passes through untouched (triggers stay analog).
"""
import evdev
from evdev import ecodes as e

from .devices import HAT_AXES, TRIGGER_AXES

TRIGGER_PRESS, TRIGGER_RELEASE = 0.30, 0.15   # fraction of the full pull (hysteresis, so it can't chatter)


class AxisButtons:
    def __init__(self, is_bound):
        self.is_bound = is_bound   # is_bound(button code) -> whether any binding uses it
        self.down = {}             # (device path, button code) -> pressed

    def convert(self, d, events, paused):
        """Events from pad `d` with bound trigger/D-pad axis events replaced by button presses."""
        out = []
        for ev in events:
            if ev.type == e.EV_ABS and ev.code in TRIGGER_AXES and self.is_bound(TRIGGER_AXES[ev.code]) and not paused:
                btn = TRIGGER_AXES[ev.code]
                info = d.absinfo(ev.code)
                frac = (ev.value - info.min) / max(1, info.max - info.min)
                was = self.down.get((d.path, btn), False)
                now = frac >= TRIGGER_PRESS if not was else frac > TRIGGER_RELEASE
                if now != was:
                    self.down[(d.path, btn)] = now
                    out.append(evdev.InputEvent(ev.sec, ev.usec, e.EV_KEY, btn, int(now)))
                continue
            if ev.type == e.EV_ABS and ev.code in HAT_AXES:
                neg, pos = HAT_AXES[ev.code]
                if not paused and (self.is_bound(neg) or self.is_bound(pos)):
                    for btn, on in ((neg, ev.value < 0), (pos, ev.value > 0)):
                        was = self.down.get((d.path, btn), False)
                        if on != was:
                            self.down[(d.path, btn)] = on
                            if self.is_bound(btn):
                                out.append(evdev.InputEvent(ev.sec, ev.usec, e.EV_KEY, btn, int(on)))
                            else:  # the other direction has no binding: pass it on as the hat
                                out.append(evdev.InputEvent(ev.sec, ev.usec, e.EV_ABS, ev.code,
                                                            (1 if btn == pos else -1) if on else 0))
                    continue
            out.append(ev)
        return out
