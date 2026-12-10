"""Cycle: each press sends the next key in a list, wrapping around (e.g. Shift, then Esc, then Shift...).

Each key is held for as long as the button is. reset_secs: back to the first key if the next press doesn't come in
time (0 = never).
"""
import time

from ..names import code_name, out_name
from .base import Action, ms, us


class Cycle(Action):
    name = "cycle"

    def __init__(self, kind, ui, trigger, steps, reset_secs, mode, log, route):
        super().__init__(kind, ui, trigger, mode, log, route)
        self.steps, self.reset_secs = steps, reset_secs
        self.tname = code_name(trigger)
        self.index, self.down, self.t_up = 0, None, None

    def retire(self):
        if self.down is not None:
            self.emit(self.down, 0)
            self.down = None
        self.index = 0

    def on_trigger(self, value, ts):
        if self.active_mode == "passthrough":
            self.emit(self.trigger, value)
            return
        if value == 1:
            if self.down is not None:  # shouldn't happen, but never leave a key stuck
                self.emit(self.down, 0)
            extra = {}
            if self.reset_secs and self.index and self.t_up is not None and ts - self.t_up > self.reset_secs:
                self.index = 0
                extra["note"] = f"reset to first key (gap {ms(ts - self.t_up)})"
            code = self.steps[self.index]
            self.emit(code, 1)
            self.down = code
            self.report(f"{self.tname} press {self.index + 1}/{len(self.steps)} -> {out_name(code)}",
                        fired=code != self.trigger, sent_after=us(time.time() - ts), **extra)
            self.index = (self.index + 1) % len(self.steps)
        elif value == 2 and self.down is not None:
            self.emit(self.down, 2)
        elif value == 0 and self.down is not None:
            self.emit(self.down, 0)
            self.down, self.t_up = None, ts
