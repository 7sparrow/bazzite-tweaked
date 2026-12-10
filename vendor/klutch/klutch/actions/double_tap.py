"""Double tap: two quick taps of a button send another key.

The window is measured from releasing the first tap to pressing the second (the way reWASD does it). Modes:
    instant      the button goes out on press as usual; a quick 2nd tap sends the output instead
    undo         like instant, but on a keyboard Backspace goes out first, so typing "nn" leaves just the output
    delayed      a single press waits out the window, so the button and the output are never both sent
                 (a binding's short_press = "on_release" picks this one)
    passthrough  no double tap at all

Auto (a binding's `auto = true`): the window and the "held long = single" time are learned from the user's own
logged double taps of that button (learn() / tune()).
"""
import json
import time

from evdev import ecodes as e

from .. import paths
from ..names import code_name, keys_of, out_name
from .base import Action, ms, us

AUTO_MIN_SAMPLES = 10        # logged doubles needed before auto kicks in
AUTO_MIN_WINDOW = 0.080      # s: auto never sets the window shorter than this
AUTO_WINDOW_MARGIN = 0.020   # s: added to the user's p95 gap
AUTO_HELD_MARGIN = 0.030     # s: added to the user's p95 first-press hold


def learn(tname, kind, max_lines=20000):
    """The user's own double taps of one button, from the press logs (newest first): p95 of the gap (release ->
    2nd press) and of how long the first press was held, in ms. Only doubles that registered are logged as "x2",
    so the gap is biased low; tune() therefore never sets the window below AUTO_MIN_WINDOW or above the binding's
    own window. None if there aren't enough yet."""
    gaps, helds, seen = [], [], 0
    for path in reversed(paths.capture_logs()):
        try:
            with open(path) as f:
                lines = f.readlines()
        except OSError:
            continue
        for line in reversed(lines):
            seen += 1
            if seen > max_lines:
                break
            if f'"{tname}x2 -> ' not in line or f'"kind": "{kind}"' not in line:
                continue
            try:
                r = json.loads(line)
                gaps.append(float(r["gap"].split()[0]))
                helds.append(float(r["first_held"].split()[0]))
            except (ValueError, KeyError):
                pass
        if seen > max_lines:
            break
    if len(gaps) < AUTO_MIN_SAMPLES:
        return None
    p95 = lambda v: sorted(v)[min(len(v) - 1, int(len(v) * 0.95))]
    return {"n": len(gaps), "gap": p95(gaps), "held": p95(helds)}


class DoubleTap(Action):
    """IDLE -> FIRST (down) -> GAP (released, window open) -> SECOND (output down) -> IDLE
    delayed mode adds HELD: the first press outlasted the window, so it's a plain press."""

    def __init__(self, kind, ui, trigger, output, window, mode, log, route):
        super().__init__(kind, ui, trigger, mode, log, route)
        self.output, self.window = output, window
        self.single_after = None   # delayed: a first press held this long is a single, sent on release (no window)
        self.tname, self.oname = code_name(trigger), out_name(output)
        self.state = "IDLE"
        self.t_down1 = self.t_up1 = None

    def tune(self, binding):
        """Apply a binding's single_after_ms and auto settings. Returns a note for the log ("" if none)."""
        learned = learn(self.tname, self.kind) if binding.get("auto") else None
        if learned:   # just above the user's own double taps, never above the set window
            self.window = max(AUTO_MIN_WINDOW, min(self.window, learned["gap"] / 1000 + AUTO_WINDOW_MARGIN))
        if binding.get("single_after"):
            self.single_after = binding["single_after"]
        elif learned:
            self.single_after = learned["held"] / 1000 + AUTO_HELD_MARGIN
        if learned:
            return (f" [auto from {learned['n']} doubles: single on release when held > "
                    f"{self.single_after * 1000:.0f} ms]")
        note = " [auto: not enough logged doubles yet]" if binding.get("auto") else ""
        if binding.get("single_after"):
            note += f" [single on release when held > {self.single_after * 1000:.0f} ms]"
        return note

    @property
    def active_mode(self):
        return "passthrough" if self.paused else self.mode

    @property
    def instant(self):
        return self.active_mode in ("instant", "undo")

    @property
    def undo(self):
        return self.active_mode == "undo" and self.kind == "keyboard"

    def set_paused(self, paused):
        self.flush()
        if self.state == "SECOND":
            self.emit(self.output, 0)
        self.state = "IDLE"
        self.paused = paused

    def retire(self):
        self.flush()
        if self.state == "SECOND":
            self.emit(self.output, 0)
        elif self.state == "HELD" or (self.state == "FIRST" and self.instant):
            self.emit(self.trigger, 0)
        self.state = "IDLE"

    def deadline(self):
        if self.state == "FIRST" and self.active_mode == "delayed":
            # still held: past this it can't be a double's first press
            return self.t_down1 + max(self.window, self.single_after or 0)
        if self.state == "GAP" and self.active_mode == "delayed":
            return self.t_up1 + self.window
        return None

    def on_timeout(self, now):
        if self.state == "FIRST":
            self.emit(self.trigger, 1)
            self.state = "HELD"
            self.report(f"{self.tname} (held)", sent_after_press=ms(now - self.t_down1))
        elif self.state == "GAP":
            self.tap(self.trigger)
            self.state = "IDLE"
            self.report(f"{self.tname} (single)", held=ms(self.t_up1 - self.t_down1),
                        sent_after_press=ms(now - self.t_down1))

    def flush(self):
        if self.instant or self.active_mode == "passthrough":
            if self.state == "GAP":
                self.state = "IDLE"
            return
        if self.state == "FIRST":
            self.emit(self.trigger, 1)
            self.state = "HELD"
        elif self.state == "GAP":
            self.tap(self.trigger)
            self.state = "IDLE"
            self.report(f"{self.tname} (single, flushed by next button)", held=ms(self.t_up1 - self.t_down1))

    def on_trigger(self, value, ts):
        if self.active_mode == "passthrough":
            self.emit(self.trigger, value)
            if value == 1:
                self.report(f"{self.tname} (passthrough)", sent_after=us(time.time() - ts))
            return
        if self.instant:
            return self._instant(value, ts)
        return self._delayed(value, ts)

    def _second_tap(self, ts):
        if self.undo and all(c < e.BTN_MISC for c in keys_of(self.output)):
            self.tap(e.KEY_BACKSPACE)
        self.emit(self.output, 1)
        done = time.time()
        self.state = "SECOND"
        self.report(f"{self.tname}x2 -> {self.oname}", fired=True, first_held=ms(self.t_up1 - self.t_down1),
                    gap=ms(ts - self.t_up1), sent_after_2nd_press=us(done - ts))

    def _instant(self, value, ts):
        if value == 2:
            if self.state == "FIRST":
                self.emit(self.trigger, 2)
            return
        if value == 1 and self.state == "GAP" and ts - self.t_up1 <= self.window:
            self._second_tap(ts)
        elif value == 1:
            self.emit(self.trigger, 1)
            done = time.time()
            extra = {}
            if self.t_up1 is not None and ts - self.t_up1 < 3 * self.window:   # log-only note on near misses
                gap = ts - self.t_up1
                extra["gap"] = ms(gap)
                extra["note"] = "TOO SLOW for double" if gap > self.window else "after a double"
            self.t_down1, self.state = ts, "FIRST"
            self.report(self.tname, sent_after=us(done - ts), **extra)
        elif self.state == "FIRST":
            self.emit(self.trigger, 0)
            self.t_up1, self.state = ts, "GAP"
        elif self.state == "SECOND":
            self.emit(self.output, 0)
            self.t_up1, self.state = ts, "IDLE"

    def _delayed(self, value, ts):
        if value == 2:
            if self.state == "HELD":
                self.emit(self.trigger, 2)
            return
        if self.state == "IDLE" and value == 1:
            self.t_down1, self.state = ts, "FIRST"
        elif self.state == "FIRST" and value == 0 and self.single_after and ts - self.t_down1 >= self.single_after:
            # held longer than the user's double-tap presses: a deliberate single, no need to wait for a second tap
            self.t_up1 = ts
            self.tap(self.trigger)
            self.state = "IDLE"
            self.report(f"{self.tname} (single: held {ms(ts - self.t_down1)}, sent on release)",
                        sent_after_release=us(time.time() - ts))
        elif self.state == "FIRST" and value == 0:
            self.t_up1, self.state = ts, "GAP"
        elif self.state == "GAP" and value == 1:
            self._second_tap(ts)
        elif self.state == "SECOND" and value == 0:
            self.emit(self.output, 0)
            self.state = "IDLE"
        elif self.state == "HELD" and value == 0:
            self.emit(self.trigger, 0)
            self.state = "IDLE"
