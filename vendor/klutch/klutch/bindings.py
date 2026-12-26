"""Turns the loaded bindings (config.load) into live actions on the grabbed devices.

Per kind of device, each bound button gets one action object (actions/): a Remap, DoubleTap, LongPress or Cycle, or
a Multi when one button has several of them. Combos are kept in their own list, since they involve two buttons.
"""
from evdev import ecodes as e

from .actions import Combo, Cycle, DoubleTap, LongPress, Multi, Remap
from .config import action_slot
from .devices import has_input
from .names import MOUSE_BTNS, PAD_AXIS_BTNS, PAD_BTNS, code_name, keys_of, macro_steps, out_name

GUIDE = e.BTN_MODE


class BindingSet:
    def __init__(self, log, route):
        self.log, self.route = log, route
        self.taps = {}      # kind -> {trigger code: action}
        self.combos = {}    # kind of the `with` input -> [Combo]
        self.consumed = {}  # kind -> {button: Combo} for combo `with` buttons that are down
        self.paused = False

    def all(self):
        """Every action and combo, for deadlines and timeouts."""
        return [t for kind_taps in self.taps.values() for t in kind_taps.values()] + \
            [c for kind_combos in self.combos.values() for c in kind_combos]

    def stop_macros(self):
        macros = getattr(self.route, "macros", None)
        if macros:
            macros.stop()

    def retire_all(self):
        self.stop_macros()
        for t in self.all():
            t.retire()

    def retire_kind(self, kind):
        self.stop_macros()   # the button that would stop a repeating one may be gone
        for t in self.taps.get(kind, {}).values():
            t.retire()

    def set_paused(self, paused):
        self.paused = paused
        self.stop_macros()
        for t in self.all():
            t.set_paused(paused)

    def is_bound(self, code):
        """Whether a controller button (LT/RT/D-pad) is used by any binding, for axes.AxisButtons."""
        return code in self.taps.get("controller", {}) or any(
            code in c.withs for kind_combos in self.combos.values() for c in kind_combos)

    def apply(self, mode, binds, uis, sources):
        """Replace all actions with these bindings. uis: {kind: virtual device}; sources: {kind: [real devices]}.
        Returns the lines describing what was set up (and what was skipped, and why)."""
        self.retire_all()
        self.taps.clear()
        self.combos.clear()
        self.consumed.clear()
        lines = []
        for b in binds:
            kind, trigger = b["kind"], b["trigger"]
            problem = self._problem(b, uis, sources)
            if problem:
                lines.append(f"  ! {problem}, skipped")
                continue
            if b["action"] == "combo":
                lines.append(self._add_combo(b, binds, mode, uis))
                continue
            group = [x for x in binds if x["action"] != "combo" and x["kind"] == kind and x["trigger"] == trigger]
            if len(group) > 1:
                if trigger in self.taps.get(kind, {}):
                    continue  # already built with the first of its group
                t = Multi(kind, uis[kind], trigger, {action_slot(x["action"]): x for x in group},
                          mode, self.log, self.route)
                what = t.describe()
            else:
                t, what = self._single_action(b, mode, uis[kind])
            t.paused = self.paused
            self.taps.setdefault(kind, {})[trigger] = t
            lines.append(f"  {kind:<10} {code_name(trigger)} {what}")
        # Guide is also the pad's power button: holding it to switch the pad off made Steam open its power menu
        # over the game. Held back unless it has its own binding: a tap goes out on release, guide + another
        # button goes out at once (Steam's chords still work), a hold that ends in the pad switching off sends nothing.
        if "controller" in uis and GUIDE not in self.taps.get("controller", {}):
            self._hold_back("controller", uis["controller"], GUIDE,
                            {"short_secs": 0.05, "short_style": "on_release"}, mode)
        return lines

    @staticmethod
    def _problem(b, uis, sources):
        """Why a binding can't work with the devices grabbed right now, or None."""
        kind, trigger = b["kind"], b["trigger"]
        if kind not in uis:
            return f"{kind} {code_name(trigger)}: no {kind} grabbed"
        outs = [c for o in keys_of(b["output"]) for c in keys_of(o)]  # cycle steps can be chords
        outs = [c for o in outs for c in ([s[0] for s in macro_steps(o)] if macro_steps(o) else [o])]
        bad = [o for o in outs if (o >= e.BTN_MISC and o not in MOUSE_BTNS + PAD_BTNS + PAD_AXIS_BTNS) or
               (o in MOUSE_BTNS and "mouse" not in uis)
               or (o in PAD_BTNS + PAD_AXIS_BTNS and "controller" not in uis)]
        if bad:
            return f"{kind} {code_name(trigger)} -> {code_name(bad[0])}: can't send that"
        if b["action"] != "combo":
            if not any(has_input(d, trigger) for d in sources[kind]):
                return f"{kind} {code_name(trigger)}: the {kind} doesn't have that button"
            return None
        hk = b["hold_kind"]
        if hk not in uis:
            return f"combo: no {hk} grabbed"
        if not any(has_input(d, trigger) for d in sources[hk]):
            return f"combo: the {hk} doesn't have {code_name(trigger)}"
        missing = [w for w in b["withs"] if not any(
            (e.REL_WHEEL in d.capabilities().get(e.EV_REL, [])) if w < 0 else has_input(d, w)
            for d in sources[kind])]
        if missing:
            return f"{kind} combo: the {kind} doesn't have {code_name(missing[0])}"
        return None

    def _single_action(self, b, mode, ui):
        """The action for a button with just one binding, and its description for the log."""
        kind, trigger, output, window = b["kind"], b["trigger"], b["output"], b["secs"]
        if b["action"] == "remap":
            return (Remap(kind, ui, trigger, output, mode, self.log, self.route),
                    "-> " + " + ".join(code_name(o) for o in keys_of(output)))
        if b["action"] == "cycle":
            return (Cycle(kind, ui, trigger, output, b["reset_secs"], mode, self.log, self.route),
                    "cycle " + " -> ".join(out_name(o) for o in output)
                    + (f" (reset after {b['reset_secs'] * 1000:.0f} ms)" if b["reset_secs"] else " (never resets)"))
        if b["action"] == "long":
            return (LongPress(kind, ui, trigger, output, window, mode, self.log, self.route, b["out_style"],
                              b["short_secs"], b["short_style"]),
                    f"long {window * 1000:.0f} ms -> {out_name(output)} ({b['out_style']}"
                    + (", short press instant)" if b["short_style"] == "instant" else ")"))
        dmode = b.get("double_mode") or mode
        t = DoubleTap(kind, ui, trigger, output, window, dmode, self.log, self.route)
        note = t.tune(b)
        return t, f"x2 within {t.window * 1000:.0f} ms -> {out_name(output)} ({dmode})" + note

    def _add_combo(self, b, binds, mode, uis):
        kind, hk, trigger = b["kind"], b["hold_kind"], b["trigger"]
        c = Combo(kind, trigger, b["withs"], b["output"], b["short_secs"], self.log, self.route, hk, b["secs"],
                  b["hold_secs"])
        c.paused = self.paused
        # hold_ms: the held-back hold button is dropped only once the combo really fires
        def on_fire(c=c):
            self.stop_macros()   # one its hold button had already started
            getattr(self.taps.get(c.hold_kind, {}).get(c.hold), "cancel", lambda: None)()
        c.on_fire = on_fire
        self.combos.setdefault(kind, []).append(c)

        def has_own_binding(k, code):
            return code in self.taps.get(k, {}) or any(
                x["kind"] == k and x.get("trigger") == code and x["action"] != "combo" for x in binds)

        note = ""
        if not has_own_binding(hk, trigger):
            # A hold button with no binding of its own: a long press that never fires, so its plain press follows
            # short_press (on_release: sent on release unless used in a combo).
            self._hold_back(hk, uis[hk], trigger, b, mode)
            note = f" (plain {code_name(trigger)}: {b['short_style'].replace('_', ' ')})"
        if hk == kind:
            # Either order: a `with` button on the same device with no binding of its own is held back too, so
            # pressing it first and then the hold button still makes the combo.
            for w in b["withs"]:
                if w >= 0 and not has_own_binding(kind, w):
                    self._hold_back(kind, uis[kind], w, b, mode).combo_with = True
            if any(getattr(self.taps.get(kind, {}).get(w), "combo_with", False) for w in b["withs"]):
                note += ", either order"
        where = kind if hk == kind else f"{hk}+{kind}"
        return f"  {where:<10} combo {c.label}{note}"

    def _hold_back(self, kind, ui, code, b, mode):
        t = LongPress(kind, ui, code, None, float("inf"), mode, self.log, self.route, "tap",
                      b["short_secs"], b["short_style"])
        t.paused = self.paused
        self.taps.setdefault(kind, {})[code] = t
        return t
