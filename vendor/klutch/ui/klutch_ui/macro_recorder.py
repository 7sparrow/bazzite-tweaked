"""Recording a macro from real presses, and taking a macro's text apart for the step editor (MacroOptions.qml).

Times come from the input events themselves, so a busy window doesn't change what's recorded.
"""
import threading

from klutch.names import MACRO_MAX_MS, is_macro, split_macro

MAX_STEPS = 200    # a recording left running stops growing here
LOOP_PAUSE = 100   # ms before a repeating macro starts over, unless one was set


class MacroRecorder:
    """press() is called from the input thread, the rest from the window."""

    def __init__(self, changed):
        self.changed = changed      # called after every press or release that was recorded
        self.on = False
        self.lock = threading.Lock()
        self.steps = []             # [[code, pressed at, let go at or None]] in the order pressed

    def start(self):
        with self.lock:
            self.steps, self.on = [], True

    def press(self, kind, code, value, ts):
        # a left click is you using this window (Stop), a scroll has no length
        if not self.on or code == "BTN_LEFT" or code.startswith("WHEEL_"):
            return
        with self.lock:
            down = next((s for s in self.steps if s[0] == code and s[2] is None), None)
            if value and not down:
                if len(self.steps) >= MAX_STEPS:
                    return
                self.steps.append([code, ts, None])
            elif not value and down:
                down[2] = ts
            else:
                return   # let go of something pressed before the recording
        self.changed()

    def stop(self, now):
        """Ends the recording. Returns the macro's text, "" if nothing was pressed."""
        with self.lock:
            self.on = False
            steps, self.steps = self.steps, []
        return build("", [{"code": c, "held": ((up or now) - t) * 1000,
                           "pause": (steps[i + 1][1] - (up or now)) * 1000 if i + 1 < len(steps) else 0}
                          for i, (c, t, up) in enumerate(steps)])

    def codes(self):
        with self.lock:
            return [s[0] for s in self.steps]


def parse(send):
    """A macro's text -> (mode, [{code, held, pause}])."""
    if not is_macro(send):
        return "", []
    mode, parts = split_macro(send)
    out = []
    for part in parts:
        code, held, pause = (part.split(":") + ["0"])[:3]
        out.append({"code": code, "held": int(held), "pause": int(pause)})
    return mode, out


def build(mode, steps):
    """The reverse of parse(); times are kept within what a macro can have. "" without steps."""
    parts = []
    for i, s in enumerate(steps):
        held = min(max(round(float(s["held"])), 1), MACRO_MAX_MS)
        pause = min(max(round(float(s["pause"])), -held), MACRO_MAX_MS)
        if i == len(steps) - 1:   # only a repeating macro has something after its last step
            pause = (pause if pause > 0 else LOOP_PAUSE) if mode else 0
        parts.append(f"{s['code']}:{held}:{pause}")
    return " ".join(["MACRO"] + ([mode] if mode else []) + parts) if parts else ""
