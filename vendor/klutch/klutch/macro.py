"""Macros: a series of presses with their own timing, sent by a binding like any other key.

In the bindings file a macro is one text: send = "MACRO A:136:746 A:142:658 RS:158", each step being
button:held ms:pause after it in ms. A pause below 0 starts the next step that much before this one is let go, so
presses can overlap: "LT:600:-400 A:80" holds LT for 600 ms and presses A 200 ms in.
The window records and edits them (klutch_ui/macro_recorder.py, MacroOptions.qml) or copies one from GameSir Konnect.

A word before the steps says how it plays:
    (none)   once per press, start to end, however short the press; pressing again while it plays does nothing
    HOLD     over and over while the button is held; letting go ends it after the round it's in
    TOGGLE   over and over until the button is pressed again, which stops it at once
It stops, letting go of everything, when the bindings change (another window or game), remapping is paused, a device
goes away or the screen is locked.
"""
import threading
import time

from evdev import ecodes as e

from .names import macro_mode, macro_steps

MIN_ROUND_GAP = 0.02   # s: a repeating macro lets go at least this long before its next round


def timeline(steps):
    """[(s from the start, code, 1/0)] in order, and the length of a round (s)."""
    out, start, end, length = [], 0, 0, 0
    for i, (code, held, pause) in enumerate(steps):
        # at the same moment letting go comes first, so A:50:0 A:50 is two presses
        out.append((start / 1000, 1, i, code, 1))
        out.append(((start + held) / 1000, 0, i, code, 0))
        end = max(end, start + held)
        start += held + pause
        length = max(end, start)
    out.sort()
    return [(t, code, value) for t, _, _, code, value in out], max(length / 1000, end / 1000 + MIN_ROUND_GAP)


class _Run:
    """One macro being played."""

    def __init__(self):
        self.stop = threading.Event()    # let go of everything now
        self.last_round = False          # end after this round


class MacroPlayer:
    """Stands in for a virtual device in output.Router: a binding "presses" a macro's code on it."""

    def __init__(self, route, log=lambda m: print(m, flush=True)):
        self.route, self.log = route, log
        self.playing = {}   # macro code -> _Run
        self.lock = threading.Lock()

    # --- called like a uinput device ---
    def write(self, etype, code, value):
        mode = macro_mode(code)
        with self.lock:
            run = self.playing.get(code)
            if value == 0:
                if run and mode == "HOLD":
                    run.last_round = True
                return
            if value != 1:
                return
            if run and not run.stop.is_set():
                if mode == "TOGGLE":
                    run.stop.set()
                elif mode == "HOLD":
                    run.last_round = False   # pressed again during its last round: carry on
                return
            run = self.playing[code] = _Run()
            run.last_round = not mode
        threading.Thread(target=self._play, args=(code, run), daemon=True, name="macro").start()

    def syn(self):
        pass

    def stop(self):
        with self.lock:
            for run in self.playing.values():
                run.stop.set()

    def _send(self, code, value):
        ui = self.route(code)
        ui.write(e.EV_KEY, code, value)
        ui.syn()

    def _play(self, macro, run):
        events, length = timeline(macro_steps(macro))
        down = {}   # code -> how many steps hold it: overlapping presses of one button are one long press
        try:
            begin = time.monotonic()
            while True:
                for at, code, value in events:
                    if run.stop.wait(max(0, begin + at - time.monotonic())):
                        return
                    n = down.get(code, 0) + (1 if value else -1)
                    down[code] = n
                    if n == value:   # 0 -> 1 or 1 -> 0
                        self._send(code, value)
                with self.lock:
                    if run.last_round:
                        self._forget(macro, run)
                        return
                if run.stop.wait(max(0, begin + length - time.monotonic())):
                    return
                with self.lock:   # let go during the pause between two rounds
                    if run.last_round:
                        self._forget(macro, run)
                        return
                begin = max(begin + length, time.monotonic() - 0.05)   # on time; after a stall, don't catch up
        except (OSError, KeyError) as err:   # the pad or its virtual device went away
            self.log(f"!! macro stopped: {err}")
        finally:
            for code in [c for c, n in down.items() if n > 0]:
                try:
                    self._send(code, 0)
                except (OSError, KeyError):
                    pass
            with self.lock:
                self._forget(macro, run)

    def _forget(self, macro, run):
        if self.playing.get(macro) is run:
            del self.playing[macro]
