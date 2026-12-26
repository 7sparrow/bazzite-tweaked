"""The binding list the UI shows: one row per binding, with everything the editor and the drawings need.

While a profile is being edited, its list is Global's bindings with the profile's own ones merged in (see entries()).
"""
from klutch.config import DEFAULT_MS, DEFAULTS, bind_key, flat_send
from klutch.names import code_name, is_macro, resolve, resolve_with

from .labels import output_kind, pretty, sent_codes
from .presets import find_preset


def entries(cfg, editing):
    """The bindings shown while editing a profile: [(scope, index, binding, inherited, overrides)].
    Global (editing ""): just [[bind]]. A profile: Global's bindings, each replaced in place by the profile's own
    binding(s) on the same button (overrides), then the profile's other bindings. scope is "" or the profile id."""
    glob = cfg.get("bind", [])
    if not editing:
        return [("", i, b, False, False) for i, b in enumerate(glob)]
    own = (find_preset(cfg, editing) or {}).get("bind", [])
    own_keys = [bind_key(b) for b in own]
    glob_keys = {bind_key(b) for b in glob}
    out, done = [], set()
    for i, b in enumerate(glob):
        k = bind_key(b)
        if k not in own_keys:
            out.append(("", i, b, True, False))
        elif k not in done:
            done.add(k)
            out += [(editing, j, o, False, True) for j, o in enumerate(own) if own_keys[j] == k]
    out += [(editing, j, o, False, False) for j, o in enumerate(own) if own_keys[j] not in glob_keys]
    return out


def _names(values, kind, resolver=resolve):
    return [pretty(code_name(resolver(x, kind))) for x in values]


def _describe(row, b, kind, action):
    """trigger, summary and the action's own fields."""
    if action == "combo":
        hk = b.get("hold_device", kind)
        row["holdDevice"] = hk
        row["trigger"] = code_name(resolve(b["hold"], hk))
        withs = b["with"] if isinstance(b["with"], list) else [b["with"]]
        row["withs"] = [code_name(resolve_with(w, kind)) for w in withs]
        row["sendPretty"] = " + ".join(_names(flat_send(b["send"]), kind))   # each Sends field can be a group
        row["withPretty"] = " / ".join(_names(withs, kind, resolve_with))
        row["summary"] = row["withPretty"] + " → " + row["sendPretty"]
        return
    row["trigger"] = code_name(resolve(b["tap"], kind))
    if action == "cycle":
        steps = b["send"] if isinstance(b["send"], list) else [b["tap"], b["send"]]
        # the keys in the order they're sent; a step can be several keys together: "A, Left Shift + B"
        row["cycleSteps"] = [" + ".join(_names(s if isinstance(s, list) else [s], kind)) for s in steps]
        row["summary"] = ", ".join(row["cycleSteps"])
    else:
        out = " + ".join(_names(flat_send(b["send"]), kind))
        row["summary"] = {"long": "Hold → ", "double": "x2 → ", "remap": "→ "}.get(action, "") + out


def _timings(row, b, cfg, action, timing, defaults, learned):
    row["ms"] = float(b.get("ms", timing.get(action, 0)))
    row["msDefault"] = "ms" not in b
    # cycle: back to the first key after this long (0 = never)
    row["reset"] = float(b.get("reset_ms", timing["cycle"]))
    row["resetDefault"] = "reset_ms" not in b
    # combo: fire only after both are held together this long (0 = at once)
    row["holdMs"] = float(b.get("hold_ms", timing["combo_hold"]))
    row["holdMsDefault"] = "hold_ms" not in b
    # how long a tapped output is held down (quick press, tap-style long, wheel notch)
    row["shortMs"] = float(b.get("short_press_ms", timing["short_press"]))
    row["shortMsDefault"] = "short_press_ms" not in b
    # each action's own default (Defaults page): Long Press, Combo and Double Tap are separate
    row["shortPress"] = b.get("short_press", defaults["combo_short_press"] if action == "combo"
                              else defaults["double_short_press"] if action == "double"
                              else defaults["short_press"])
    if action == "double" and not row["shortPress"]:   # no default set: the file's global mode decides
        row["shortPress"] = "on_release" if cfg.get("mode") == "delayed" else "instant"
    if action == "double":
        # single-press speed: auto (learned from the user's doubles) and "single when held over"
        lr = learned(row["trigger"], row["device"]) or {}
        row["auto"] = bool(b.get("auto", False))
        row["learnedN"], row["learnedGap"], row["learnedHeld"] = lr.get("n", 0), lr.get("gap", 0), lr.get("held", 0)
        row["singleAfterSet"] = "single_after_ms" in b
        row["singleAfter"] = float(b["single_after_ms"]) if "single_after_ms" in b \
            else (lr["held"] + 30 if lr and row["auto"] else 0)
        # the window the remapper really uses: auto = just above the user's own doubles, never above ms
        row["effectiveMs"] = max(80, min(row["ms"], lr["gap"] + 20)) if lr and row["auto"] else row["ms"]
    row["output"] = b.get("output", defaults["output"])


def _sends(b, kind, action):
    """What a binding sends, per device, so the drawings can light the send keys green."""
    try:
        sends = b.get("send", [])
        sends = sends if isinstance(sends, list) else [sends]
        if action == "cycle" and not isinstance(b.get("send"), list):
            sends = [b["tap"], b["send"]]
        flat = [y for x in sends for y in (x if isinstance(x, list) else [x])]  # cycle steps can be chords
        return [{"kind": output_kind(c), "code": code_name(c)} for x in flat
                for c in sent_codes(resolve(x, kind))]
    except (KeyError, ValueError):
        return []


def build(cfg, editing, learned):
    """(rows, slots). slots[i] = (scope, index, inherited, overrides) says where row i lives in the file.
    learned(trigger, kind): the user's own double taps of a button (klutch.actions.double_tap.learn), or None."""
    timing = {**DEFAULT_MS, **{k[:-3]: v for k, v in cfg.get("timing", {}).items()}}
    # editing a profile: its own timings are what its bindings use
    editing_preset = find_preset(cfg, editing) if editing else None
    timing.update({k[:-3]: v for k, v in (editing_preset or {}).get("timing", {}).items() if k.endswith("_ms")})
    defaults = {**DEFAULTS, **cfg.get("defaults", {})}
    rows, slots = [], []
    for i, (scope, idx, b, inherited, overrides) in enumerate(entries(cfg, editing)):
        slots.append((scope, idx, inherited, overrides))
        kind, action = b.get("device", ""), b.get("action", "double")
        row = {"index": i, "device": kind, "action": action, "enabled": b.get("enabled", True),
               "raw": dict(b), "trigger": "", "summary": "", "problem": "",
               "inherited": inherited, "overrides": overrides, "scope": scope}
        try:
            _describe(row, b, kind, action)
            _timings(row, b, cfg, action, timing, defaults, learned)
        except (KeyError, ValueError) as err:
            row["problem"] = str(err)
        row["triggerPretty"] = pretty(row["trigger"]) if row["trigger"] else "?"
        row["sends"] = _sends(b, kind, action)
        # a single press that only sends a macro is its own type in the UI; in the file it's a remap
        sent = flat_send(b.get("send", ""))
        row["type"] = "macro" if action == "remap" and len(sent) == 1 and is_macro(sent[0]) else action
        rows.append(row)
    # a button with several actions (remap + long / double) sends its quick press as a tap; alone, a remap is
    # held exactly as long as the button, so its tap time does nothing
    taken = {}
    for r in rows:
        if r["enabled"] and r["action"] != "combo" and r["trigger"]:
            taken.setdefault((r["device"], r["trigger"]), set()).add(r["action"])
    for r in rows:
        r["sharesButton"] = len(taken.get((r["device"], r["trigger"]), ())) > 1
    return rows, slots
