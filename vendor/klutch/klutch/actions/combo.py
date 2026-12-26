"""Combo: while a `hold` button is held, a `with` input sends another key instead of its normal action.

`with` is a button, the scroll wheel (WHEEL_UP / WHEEL_DOWN: one key tap per notch) or a list of them. The hold
button can be on another device (hold_kind, e.g. keyboard Right Ctrl + mouse wheel).
    window     the second input must come this soon after pressing the hold button (0: any time)
    hold_secs  with a button: fire (a tap) only after both have been held together this long; let go of either
               before then and nothing fires, each button acts as itself
The engine (see Engine._combo_press) decides when a combo is used; this class sends its output.
"""
import time

from evdev import ecodes as e

from ..names import code_name, holds_macro
from .base import us


class Combo:
    name = "combo"
    active_mode = "combo"

    def __init__(self, kind, hold, withs, output, short_secs, log, route, hold_kind=None, window=0, hold_secs=0):
        self.kind, self.hold, self.withs, self.output = kind, hold, withs, output
        self.hold_kind = hold_kind or kind
        self.window, self.hold_secs = window, hold_secs
        self.short_secs, self.log, self.route = short_secs, log, route
        self.paused = False
        self.pending = None       # the `with` button held while armed or after firing
        self.t_fire = None        # armed (hold_secs): fire at this time
        self.t_ts = None          # armed: when the `with` button went down
        self.passthru = False     # hold let go early, `with` still down: sent as itself, held
        self.t_replay_end = None  # `with` let go early: its replayed tap ends here
        self.on_fire = None       # set by the engine: cancels the hold button's held-back press
        self.out_down, self.t_out_end = False, None
        self.codes = list(output) if isinstance(output, list) else [output]
        self.label = (f"{code_name(hold)} + {'/'.join(code_name(w) for w in withs)} -> "
                      + " + ".join(code_name(c) for c in self.codes)
                      + (f" after both held {hold_secs * 1000:.0f} ms" if hold_secs else ""))

    def report(self, result, fired=False, **kw):
        self.log.report(self.kind, self.active_mode, result, fired, **kw)

    def emit(self, value):
        # several keys: pressed in order, released in reverse
        for c in (self.codes if value else reversed(self.codes)):
            ui = self.route(c)
            ui.write(e.EV_KEY, c, value)
            ui.syn()

    def press(self, ts, timed):
        """Send the output. timed: release it short_secs later (a wheel notch, a hold_secs combo); otherwise it's
        held until the `with` button is released."""
        if self.out_down:
            self.emit(0)
        self.emit(1)
        self.out_down = True
        self.t_out_end = time.time() + self.short_secs if timed else None
        self.report(self.label, fired=True, sent_after=us(time.time() - ts))

    def send_with(self, value):
        ui = self.route(self.pending)
        ui.write(e.EV_KEY, self.pending, value)
        ui.syn()

    def arm(self, code, ts):
        """hold_secs combo: `with` went down while hold is held. Fires at t_fire unless either is let go first."""
        self.pending, self.t_fire, self.t_ts = code, time.time() + self.hold_secs, ts

    def hold_released(self):
        """The hold button was let go before firing: the held `with` button becomes itself (sent now, held)."""
        if self.t_fire is not None:
            self.t_fire = None
            self.send_with(1)
            self.passthru = True
            self.report(f"{self.label}: cancelled ({code_name(self.hold)} let go early)")

    def release(self):
        """The `with` button went up (or wheel tap / retire)."""
        if self.t_fire is not None:  # let go early: nothing fired, replay it as a tap
            self.t_fire = None
            self.send_with(1)
            self.t_replay_end = time.time() + self.short_secs
            self.report(f"{self.label}: cancelled ({code_name(self.pending)} let go early)")
        elif self.passthru:
            self.send_with(0)
            self.passthru = False
        if self.t_replay_end is None:
            self.pending = None
        if self.out_down:
            self.emit(0)
            self.out_down, self.t_out_end = False, None

    def deadline(self):
        dls = [t for t in (self.t_out_end if self.out_down else None, self.t_fire, self.t_replay_end)
               if t is not None]
        return min(dls) if dls else None

    def on_timeout(self, now):
        if self.t_fire is not None and now >= self.t_fire:
            self.t_fire = None
            if self.on_fire:
                self.on_fire()
            self.press(self.t_ts + self.hold_secs, timed=not holds_macro(self.output))  # sent_after = lateness vs the target
        if self.t_replay_end is not None and now >= self.t_replay_end:
            self.t_replay_end = None
            self.send_with(0)
            self.pending = None
        if self.t_out_end is not None and now >= self.t_out_end:
            self.emit(0)
            self.out_down, self.t_out_end = False, None

    def retire(self):
        self.t_fire = None
        if self.t_replay_end is not None or self.passthru:
            self.send_with(0)
        self.t_replay_end, self.passthru, self.pending = None, False, None
        self.release()

    def set_paused(self, paused):
        self.retire()
        self.paused = paused
