"""Several actions on one button (reWASD style): a single press, a double tap and/or a long press.

Held past the long-press time -> long; released and pressed again within the double-tap time -> double; otherwise
-> single (its remap or cycle, or the button itself). With a double tap bound, the single press waits out the
double-tap time, so the game never sees a stray press. The single press is sent as a tap held short_secs.
"""
import time

from ..names import code_name, keys_of, out_name
from .base import Action, ms, us


class Multi(Action):
    """IDLE -> DOWN -> LONG (held long enough) | GAP (released, double open) -> SECOND (2nd press) | single
    parts: {"single": binding, "double": binding, "long": binding}, any of them may be missing."""
    name = "multi"

    def __init__(self, kind, ui, trigger, parts, mode, log, route):
        super().__init__(kind, ui, trigger, mode, log, route)
        self.parts = parts
        self.single, self.double, self.long = parts.get("single"), parts.get("double"), parts.get("long")
        # the button itself, sent as a quick press when it has no single action; each action uses its own tap time
        self.short_secs = min(p["short_secs"] for p in parts.values())
        self.guard = False
        self.tname = code_name(trigger)
        self.state = "IDLE"
        self.t_down = self.t_up = None
        self.no_long = False      # this press may be a combo's (combo_armed)
        self.releases = []        # [(when, codes)] outputs to let go of later (tapped singles, tap-style long)
        self.held = []            # outputs down until the button is released (double, hold-style long)
        self.step, self.t_step = 0, None   # a cycle single's position

    def describe(self):
        out = []
        if self.single:
            o = self.single["output"]
            out.append(("cycle " + " -> ".join(out_name(x) for x in o)) if self.single["action"] == "cycle"
                       else "-> " + out_name(o))
        if self.double:
            out.append(f"x2 within {self.double['secs'] * 1000:.0f} ms -> {out_name(self.double['output'])}")
        if self.long:
            out.append(f"long {self.long['secs'] * 1000:.0f} ms -> {out_name(self.long['output'])}")
        return " | ".join(out)

    def press(self, codes):
        for c in codes:
            self.emit(c, 1)

    def release(self, codes):
        for c in reversed(codes):
            self.emit(c, 0)

    def fire_single(self, now):
        """The single press: its remap (keys together), the cycle's next key, or the button itself."""
        s = self.single
        if s is None:
            codes = [self.trigger]
        elif s["action"] == "cycle":
            steps = s["output"]
            if s.get("reset_secs") and self.t_step is not None and now - self.t_step > s["reset_secs"]:
                self.step = 0
            codes = keys_of(steps[self.step % len(steps)])
            self.step, self.t_step = (self.step + 1) % len(steps), now
        else:
            codes = s["output"] if isinstance(s["output"], list) else [s["output"]]
        self.press(codes)
        self.releases.append((now + (s["short_secs"] if s else self.short_secs), codes))
        fired = codes != [self.trigger]
        self.report(f"{self.tname} (single) -> {' + '.join(code_name(c) for c in codes)}" if fired
                    else f"{self.tname} (single)", fired=fired, held=ms((self.t_up or now) - self.t_down),
                    sent_after_press=ms(now - self.t_down))

    def on_trigger(self, value, ts):
        if self.active_mode == "passthrough":
            self.emit(self.trigger, value)
            return
        if value == 2:
            return
        now = time.time()
        if value == 1:
            if self.state == "GAP" and ts - self.t_up <= self.double["secs"]:
                codes = keys_of(self.double["output"])
                self.press(codes)
                self.held, self.state = codes, "SECOND"
                self.report(f"{self.tname}x2 -> {out_name(self.double['output'])}", fired=True,
                            gap=ms(ts - self.t_up), sent_after_2nd_press=us(time.time() - ts))
                return
            if self.state == "GAP":  # the double-tap time ran out just now: that was a single
                self.fire_single(now)
            self.t_down, self.t_up, self.state, self.no_long = ts, None, "DOWN", False
            return
        if self.state == "DOWN":
            if self.double:
                self.t_up, self.state = ts, "GAP"
            else:
                self.t_up = ts
                self.fire_single(now)
                self.state = "IDLE"
        elif self.state in ("LONG", "SECOND"):
            self.release(self.held)
            self.held, self.state = [], "IDLE"
        elif self.state == "USED":
            self.state = "IDLE"

    def deadline(self):
        due = [t for t, _ in self.releases]
        if self.state == "DOWN" and self.long and not self.no_long:
            due.append(self.t_down + self.long["secs"])
        if self.state == "GAP":
            due.append(self.t_up + self.double["secs"])
        return min(due) if due else None

    def on_timeout(self, now):
        for item in [r for r in self.releases if r[0] <= now]:
            self.release(item[1])
            self.releases.remove(item)
        if self.state == "DOWN" and self.long and not self.no_long and now >= self.t_down + self.long["secs"]:
            codes = keys_of(self.long["output"])
            self.press(codes)
            if self.long.get("out_style") == "hold":
                self.held = codes
            else:
                self.releases.append((now + self.long["short_secs"], codes))
            self.state = "LONG"
            self.report(f"{self.tname} long -> {out_name(self.long['output'])}", fired=True,
                        fired_after_press=ms(now - self.t_down))
        elif self.state == "GAP" and now >= self.t_up + self.double["secs"]:
            self.fire_single(now)
            self.state = "IDLE"

    def flush(self):
        """Another button went down: a pending single goes out first, so the order holds."""
        if self.state == "GAP":
            self.fire_single(time.time())
            self.state = "IDLE"

    def combo_armed(self):
        self.no_long = self.state == "DOWN"

    def cancel(self):
        """Used as a combo's hold: none of its own actions fire."""
        if self.state == "DOWN":
            self.state = "USED"

    def retire(self):
        for _, codes in self.releases:
            self.release(codes)
        self.releases = []
        self.release(self.held)
        self.held, self.state = [], "IDLE"
