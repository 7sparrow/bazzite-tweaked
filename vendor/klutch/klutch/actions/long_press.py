"""Long press: hold a button for `window` seconds to send another key, right then, without waiting for release.

    output = "tap"   the output is pressed and released short_secs later (default)
    output = "hold"  the output is held until the button is released
A shorter press sends the button itself on release, held for short_secs (games that poll once a frame miss a
0 ms press). short_press = "instant": the button goes out untouched the moment it's pressed instead, and a long
press adds the output on top of it.

Also used, with no output, for a combo's hold button that has no binding of its own (see the `guard` flag).
"""
import time

from ..names import code_name, out_name
from .base import Action, ms, us


class LongPress(Action):
    """IDLE -> DOWN (press, nothing sent yet) -> FIRED (held long enough, output sent) -> IDLE on release
    DOWN -> SHORT (released early: button replayed, held for short_secs) -> IDLE
    DOWN -> USED (used as a combo's hold: nothing of its own is sent) -> IDLE
    DOWN -> PASSED (guard only: another button went down, so it's a normal modifier and was sent) -> IDLE
    """
    name = "long"

    def __init__(self, kind, ui, trigger, output, window, mode, log, route, out_style="tap", short_secs=0.05,
                 short_style="on_release"):
        super().__init__(kind, ui, trigger, mode, log, route)
        self.output, self.window = output, window
        self.out_style, self.short_secs = out_style, short_secs
        self.instant = short_style == "instant"
        # A combo's hold button with no binding of its own: no long press (output None). Another key/button going
        # down means it's being used as a normal modifier, so it's sent straight away.
        self.guard = output is None
        # Also a combo's second button, held back so the combo works in either order (set by the engine).
        self.combo_with = False
        self.t_short_end = self.t_out_end = None
        self.out_down = False
        self.tname, self.oname = code_name(trigger), out_name(output)
        self.state = "IDLE"
        self.t_down = None
        self.no_long = False   # this press may be a combo's: only the combo or a short press can come of it

    def release_output(self):
        if self.out_down:
            self.emit(self.output, 0)
            self.out_down = False

    def combo_armed(self):
        self.no_long = self.state == "DOWN"

    def cancel(self):
        """The button was used as a combo's hold: don't fire the long press or replay a short press."""
        if self.state == "DOWN":
            self.state = "USED"
            what = "not sent" if self.output is None else "long press cancelled"
            self.report(f"{self.tname} {what} (used in a combo)")

    def retire(self):
        self.release_output()
        if self.state in ("SHORT", "PASSED") or (self.instant and self.state in ("DOWN", "FIRED", "USED")):
            self.emit(self.trigger, 0)
        self.state = "IDLE"

    def flush(self):
        # Real long presses aren't settled by other buttons; they're decided by time or release.
        if self.guard and self.state in ("DOWN", "USED") and not self.instant:
            self.emit(self.trigger, 1)
            self.state = "PASSED"

    def deadline(self):
        due = []
        if self.state == "DOWN" and self.window != float("inf") and not self.no_long:
            due.append(self.t_down + self.window)
        if self.state == "SHORT":
            due.append(self.t_short_end)
        if self.out_down and self.out_style == "tap":
            due.append(self.t_out_end)
        return min(due) if due else None

    def on_timeout(self, now):
        if self.out_down and self.out_style == "tap" and now >= self.t_out_end:
            self.release_output()  # tap-style output has been down long enough
        if self.state == "SHORT" and now >= self.t_short_end:
            self.emit(self.trigger, 0)
            self.state = "IDLE"
        if self.state != "DOWN" or self.no_long or now < self.t_down + self.window:
            return
        self.emit(self.output, 1)
        self.out_down, self.t_out_end = True, now + self.short_secs
        self.state = "FIRED"
        self.report(f"{self.tname} long -> {self.oname}" + (" (held)" if self.out_style == "hold" else " (tap)"),
                    fired=True, fired_after_press=ms(now - self.t_down), late_by=us(now - (self.t_down + self.window)))

    def on_trigger(self, value, ts):
        if self.active_mode == "passthrough":
            self.emit(self.trigger, value)
            return
        if value == 1:
            self.no_long = False
        if self.instant:
            return self._instant(value, ts)
        if value == 1:
            self.release_output()  # pressed again before a tap-style output ended
        if value == 1 and self.state == "SHORT":
            self.emit(self.trigger, 0)  # pressed again before the replayed press ended
            self.state = "IDLE"
        if value == 1 and self.state == "IDLE":
            self.t_down, self.state = ts, "DOWN"
        elif value == 0 and self.state == "DOWN":
            self.emit(self.trigger, 1)
            self.t_short_end, self.state = time.time() + self.short_secs, "SHORT"
            self.report(f"{self.tname} (short press, sent on release)", held=ms(ts - self.t_down),
                        sent_after_release=us(time.time() - ts), replay_held=ms(self.short_secs))
        elif value == 0 and self.state == "USED":
            self.state = "IDLE"  # was a combo's hold: send nothing
        elif self.state == "PASSED" and value in (0, 2):
            self.emit(self.trigger, value)  # being used as a normal modifier
            if value == 0:
                self.state = "IDLE"
        elif value == 0 and self.state == "FIRED":
            if self.out_style == "hold":
                self.release_output()
            self.state = "IDLE"  # a tap-style output still pending is released by its own deadline
            self.report(f"{self.tname} released", held=ms(ts - self.t_down))

    def _instant(self, value, ts):
        self.emit(self.trigger, value)  # the button itself always goes straight out
        if value == 1:
            self.release_output()
            self.t_down, self.state = ts, "DOWN"
            self.report(f"{self.tname} (instant)", sent_after=us(time.time() - ts))
        elif value == 0:
            if self.out_style == "hold":
                self.release_output()
            if self.state == "DOWN":
                self.report(f"{self.tname} (short press)", held=ms(ts - self.t_down))
            elif self.state == "FIRED":
                self.report(f"{self.tname} released", held=ms(ts - self.t_down))
            self.state = "IDLE"
