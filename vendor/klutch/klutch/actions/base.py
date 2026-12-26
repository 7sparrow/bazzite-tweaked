"""What every action (a binding on one button) has in common, and the press log they all write to.

The engine talks to every action through the same few calls:
    on_trigger(value, ts)  the button went down (1), up (0) or repeated (2); ts = the event's own timestamp
    flush()                another button went down: settle anything pending first, so the order of presses holds
    combo_armed()          a combo that needs both buttons held for a while may be starting: no long press this time
    cancel()               the button was just used as a combo's hold button: don't fire its own action
    deadline()             the time something is due (a window running out), or None
    on_timeout(now)        that time has come
    retire()               bindings are being replaced: release anything this action holds down
    set_paused(paused)     remapping switched off/on (paused = the button passes straight through)
"""
import json
import time

from ..output import emit_keys


def ms(x):
    return f"{x * 1000:.0f} ms"


def us(x):
    return f"{x * 1e6:.0f} µs"


class PressLog:
    """One JSON line per press decision, in the remapper's capture log (the UI's timing charts and the auto double
    tap read it). Presses where a binding did something (fired) are also printed, i.e. reach the journal; ordinary
    typing isn't, unless show_all is on (for test windows)."""

    def __init__(self, path, show_all=False):
        self.path, self.show_all = path, show_all
        self.f = open(path, "w")

    def report(self, kind, mode, result, fired=False, **kw):
        if fired or self.show_all:
            print(f"[{kind:<10}] " + " | ".join([result] + [f"{k} {v}" for k, v in kw.items()]), flush=True)
        self.write({"t": round(time.time(), 4), "kind": kind, "mode": mode, "result": result, "fired": fired, **kw})

    def write(self, record):
        """Any other record (bindings applied, device found/lost, pause toggled, profile switched)."""
        self.f.write(json.dumps(record) + "\n")
        self.f.flush()   # the UI reads this file live (e.g. the pause state)

    def close(self):
        self.f.close()


class Action:
    """A binding on one trigger button of one kind of device.

    kind     "keyboard" | "mouse" | "controller"
    ui       the kind's virtual device (where the trigger button itself is sent)
    trigger  the button's evdev code
    mode     the global double-tap mode; "passthrough" turns every binding off
    log      PressLog
    route    route(code) -> the virtual device that sends that code (output.Router)
    """
    name = "action"   # shown as the "mode" of each logged press

    def __init__(self, kind, ui, trigger, mode, log, route):
        self.kind, self.ui, self.trigger = kind, ui, trigger
        self.mode, self.log, self.route = mode, log, route
        self.paused = False

    @property
    def active_mode(self):
        return "passthrough" if self.paused or self.mode == "passthrough" else self.name

    def emit(self, code, value):
        """Send one key or a chord (pressed in order, released in reverse). The trigger itself goes out on this
        device's own virtual device; anything else wherever it belongs."""
        emit_keys(lambda c: self.ui if c == self.trigger else self.route(c), code, value)

    def tap(self, code):
        self.emit(code, 1)
        self.emit(code, 0)

    def report(self, result, fired=False, **kw):
        self.log.report(self.kind, self.active_mode, result, fired, **kw)

    # --- the engine's calls; actions override what they need ---
    def on_trigger(self, value, ts):
        raise NotImplementedError

    def flush(self):
        pass

    def combo_armed(self):
        pass

    def cancel(self):
        pass

    def deadline(self):
        return None

    def on_timeout(self, now):
        pass

    def retire(self):
        pass

    def set_paused(self, paused):
        self.retire()
        self.paused = paused
