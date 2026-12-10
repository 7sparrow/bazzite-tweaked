"""Remap: the button sends another key (or several together) instead, held exactly as long as the button."""
import time

from evdev import ecodes as e

from ..names import code_name
from .base import Action, us


class Remap(Action):
    name = "remap"

    def __init__(self, kind, ui, trigger, output, mode, log, route):
        super().__init__(kind, ui, trigger, mode, log, route)
        self.output = output
        self.down = None  # what was pressed, so a change of bindings can release it

    def _send(self, code, value):
        ui = self.ui if code == self.trigger else self.route(code)
        ui.write(e.EV_KEY, code, value)
        ui.syn()

    def on_trigger(self, value, ts):
        # output is one code, or several sent together (pressed in order, released in reverse)
        codes = [self.trigger] if self.active_mode == "passthrough" else \
            (list(self.output) if isinstance(self.output, list) else [self.output])
        if value == 1:
            self.down = codes
            for c in codes:
                self._send(c, 1)
            fired = codes != [self.trigger]
            self.report(f"{code_name(self.trigger)} -> {' + '.join(code_name(c) for c in codes)}" if fired
                        else f"{code_name(self.trigger)} (paused)", fired=fired, sent_after=us(time.time() - ts))
            return
        if value == 2:
            self._send((self.down or codes)[-1], 2)  # key repeat: the last key of the chord
            return
        for c in reversed(self.down if self.down is not None else codes):
            self._send(c, 0)
        self.down = None

    def retire(self):
        if self.down is not None:
            for c in reversed(self.down):
                self._send(c, 0)
            self.down = None
