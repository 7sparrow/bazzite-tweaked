"""Which button was really pressed, while the window waits for one ("press the button to change").

A back button with a macro stored in the controller (GameSir Konnect) sends the macro's first button at once, and the
back button itself only after: Klutch may hold that back until it's let go. So a press that could be a macro starting
waits a moment for its back button; if that comes, it's the answer and the rest of the macro is ignored.
"""
import time

WAIT = 1.0           # s the back button may take to show up
WAIT_NOT_MACRO = 0.12   # s, once the press turned out shorter or longer than the macro's own first press
SLACK = 0.025        # s a macro press can differ from its stored length


class MacroFilter:
    def __init__(self, emit, macros, clock=time.monotonic):
        """emit(kind, code, value): the presses that count. macros(): [{button code, steps [(code, held, pause)]}]"""
        self.emit, self.macros, self.clock = emit, macros, clock
        self.held = None        # the press being held back: {code, t, up, due, macros}
        self.ignore = {}        # button code -> until when the running macro may still press it
        self.swallowed = set()  # ignored presses still down: their release is ignored too

    def due(self):
        """Seconds until the held back press counts as itself, or None."""
        return max(0, self.held["due"] - self.clock()) if self.held else None

    def settle(self):
        """No back button came: the press was itself."""
        h, self.held = self.held, None
        if h:
            self.emit("controller", h["code"], 1)
            if h["up"]:
                self.emit("controller", h["code"], 0)

    def event(self, kind, code, value):
        now = self.clock()
        if self.held and now >= self.held["due"]:
            self.settle()
        if kind != "controller":
            self.settle()
            return self.emit(kind, code, value)
        h = self.held
        if h:
            m = next((m for m in h["macros"] if m["button"] == code), None) if value else None
            if m:
                end = h["t"] + sum(held + pause for _, held, pause in m["steps"]) / 1000 + 0.2
                self.ignore = {c: end for c, _, _ in m["steps"]}
                if not h["up"]:
                    self.swallowed.add(h["code"])
                self.held = None
                return self.emit(kind, code, value)
            if code == h["code"] and not value and not h["up"]:
                h["up"] = True
                length = now - h["t"]
                if all(abs(length - m["steps"][0][1] / 1000) > SLACK for m in h["macros"]):
                    h["due"] = min(h["due"], now + WAIT_NOT_MACRO)
                return
            if value:
                self.settle()
        if not value and code in self.swallowed:
            self.swallowed.discard(code)
            return
        if value and now < self.ignore.get(code, 0):
            self.swallowed.add(code)
            return
        if value:
            starts = [m for m in self.macros() if m["steps"][0][0] == code]
            if starts:
                self.held = {"code": code, "t": now, "up": False, "due": now + WAIT, "macros": starts}
                return
        self.emit(kind, code, value)
