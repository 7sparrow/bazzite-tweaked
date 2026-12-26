"""Reading the bindings file (TOML). See examples/bindings.example.toml for the format.

load() returns the bindings as plain dicts with codes resolved and times in seconds, ready for the engine. Any
mistake raises ValueError with a message for the user; the engine then keeps the last good bindings.
"""
import tomllib

from . import konnect, profiles
from .devices import DETECT
from .names import PAD_BTNS, code_name, holds_macro, resolve, resolve_with

ACTIONS = ("remap", "double", "long", "cycle", "combo")
MODES = ("instant", "undo", "delayed", "passthrough")
SHORT_STYLES = ("on_release", "instant")
OUTPUT_STYLES = ("tap", "hold")

# Timings in ms; [timing] <name>_ms changes them for everything, a binding's own `ms` for just that binding.
DEFAULT_MS = {
    "double": 250,      # double tap: max gap from releasing the 1st tap to pressing the 2nd
    "triple": 250,
    "long": 300,        # long press: hold this long (reWASD's default too)
    "short_press": 50,  # how long a replayed short press is held down; 0 ms is missed by games that poll per frame
    "combo": 0,         # combo: the second input must come within this long of the hold press (0 = any time)
    "combo_hold": 0,    # combo with a button: fire only after both are held together this long (0 = at once)
    "cycle": 0,         # cycle: back to the first key if the next press comes later than this (0 = never)
}

# [defaults]: behaviour each binding can override. Each action has its own quick-tap setting:
# short_press = Long Press, combo_short_press = Combo, double_short_press = Double Tap ("" = the global mode).
DEFAULTS = {"short_press": "on_release", "combo_short_press": "on_release", "double_short_press": "",
            "output": "tap"}


def read(path):
    """The raw file as a dict."""
    try:
        with open(path, "rb") as f:
            return tomllib.load(f)
    except tomllib.TOMLDecodeError as err:
        raise ValueError(f"not valid TOML: {err}")


def action_slot(action):
    """Which of a button's slots an action takes: its single press (remap, cycle), double tap, or long press."""
    return "single" if action in ("remap", "cycle") else action


def flat_send(send):
    """A remap/long/double/combo `send` as one list of keys. The UI stores each Sends field as its own group
    ([["LEFTCTRL", "D"], ["U"]]); every key is sent together either way. (Cycle steps are different: not flattened.)"""
    out = []
    for x in send if isinstance(send, list) else [send]:
        out += x if isinstance(x, list) else [x]
    return out


def bind_key(b):
    """What a binding is "on": its device and button (a combo: hold device, hold and second input). A profile's
    binding with the same key replaces the global one while that profile is active."""
    kind = b.get("device", "")
    try:
        if b.get("action") == "combo":
            hk = b.get("hold_device", kind)
            withs = b.get("with", [])
            withs = withs if isinstance(withs, list) else [withs]
            return ("combo", hk, resolve(b.get("hold", ""), hk), kind, tuple(resolve_with(w, kind) for w in withs))
        return (kind, resolve(b.get("tap", ""), kind), action_slot(b.get("action", "double")))
    except ValueError:
        return (kind, str(b.get("tap") or b.get("hold")), action_slot(b.get("action", "double")))


def _timings(cfg, preset):
    timing = dict(DEFAULT_MS)
    if "window_ms" in cfg:  # older name for double_ms
        timing["double"] = cfg["window_ms"]
    for k, v in cfg.get("timing", {}).items():
        if not k.endswith("_ms") or k[:-3] not in DEFAULT_MS:
            raise ValueError(f"[timing]: unknown setting {k!r} (use " + ", ".join(f"{a}_ms" for a in DEFAULT_MS) + ")")
        timing[k[:-3]] = v
    for k, v in (preset or {}).get("timing", {}).items():  # the active profile's own timings win
        if k.endswith("_ms") and k[:-3] in DEFAULT_MS:
            timing[k[:-3]] = v
    return timing


def _defaults(cfg):
    defaults = dict(DEFAULTS)
    for k, v in cfg.get("defaults", {}).items():
        if k not in defaults:
            raise ValueError(f"[defaults]: unknown setting {k!r} (use " + ", ".join(defaults) + ")")
        defaults[k] = v
    return defaults


def _keys(send, kind, i):
    """`send` of a remap/long/double/combo: one code, or a list of codes sent together."""
    if not isinstance(send, list):
        return resolve(send, kind)
    if not send:
        raise ValueError(f"binding {i}: send is empty")
    output = [resolve(x, kind) for x in flat_send(send)]
    return output[0] if len(output) == 1 else output


def _cycle_steps(b, kind, i):
    # A single key means [the button itself, that key].
    steps = b["send"] if isinstance(b["send"], list) else [b["tap"], b["send"]]
    if len(steps) < 2:
        raise ValueError(f"binding {i}: cycle needs at least 2 keys in send")
    # each step is a key, or a list of keys sent together (send = ["LEFTSHIFT", ["LEFTCTRL", "C"]])
    output = []
    for x in steps:
        if isinstance(x, list):
            if not x:
                raise ValueError(f"binding {i}: a cycle step is empty")
            step = [resolve(y, kind) for y in x]
            output.append(step if len(step) > 1 else step[0])
        else:
            output.append(resolve(x, kind))
    return output


def _short_style(b, default, i):
    style = b.get("short_press", default)
    if style not in SHORT_STYLES:
        raise ValueError(f"binding {i}: short_press must be on_release or instant, not {style!r}")
    return style


def _combo(b, i, kind, timing, defaults, seen):
    if "hold" not in b or "with" not in b or "send" not in b:
        raise ValueError(f"binding {i}: a combo needs hold, with and send")
    hold_kind = b.get("hold_device", kind)
    if hold_kind not in DETECT:
        raise ValueError(f"binding {i}: hold_device must be keyboard, mouse or controller, not {hold_kind!r}")
    trigger = resolve(b["hold"], hold_kind)
    withs = [resolve_with(x, kind) for x in (b["with"] if isinstance(b["with"], list) else [b["with"]])]
    key = (hold_kind, kind, "combo", trigger, tuple(withs))
    if key in seen:
        raise ValueError(f"binding {i}: the same combo is bound twice")
    seen.add(key)
    return {"kind": kind, "action": "combo", "trigger": trigger, "withs": withs, "output": _keys(b["send"], kind, i),
            "secs": float(b.get("ms", timing["combo"])) / 1000,
            "short_secs": float(b.get("short_press_ms", timing["short_press"])) / 1000,
            "hold_secs": float(b.get("hold_ms", timing["combo_hold"])) / 1000,
            "short_style": _short_style(b, defaults["combo_short_press"], i), "hold_kind": hold_kind}


def _button(b, i, kind, action, timing, defaults, seen):
    """A remap, double tap, long press or cycle."""
    if "tap" not in b or "send" not in b:
        raise ValueError(f"binding {i}: needs both tap and send")
    trigger = resolve(b["tap"], kind)
    output = _cycle_steps(b, kind, i) if action == "cycle" else _keys(b["send"], kind, i)
    # a button can have one single-press action (remap or cycle), one double tap and one long press
    slot = action_slot(action)
    if (kind, trigger, slot) in seen:
        raise ValueError(f"binding {i}: {kind} {code_name(trigger)} has two enabled "
                         + {"single": "single-press (remap/cycle)", "double": "double-tap",
                            "long": "long-press"}[slot] + " bindings")
    seen.add((kind, trigger, slot))
    out_style = b.get("output", defaults["output"])
    if out_style not in OUTPUT_STYLES:
        raise ValueError(f"binding {i}: output must be hold or tap, not {out_style!r}")
    if action == "long" and holds_macro(output):
        out_style = "hold"   # it repeats while the button is held, so it has to know when that ends
    double = action == "double"
    return {"kind": kind, "action": action, "trigger": trigger, "output": output,
            "short_style": _short_style(b, defaults["short_press"], i),
            "secs": float(b.get("ms", timing.get(action, 0))) / 1000, "out_style": out_style,
            "short_secs": float(b.get("short_press_ms", timing["short_press"])) / 1000,
            "reset_secs": float(b.get("reset_ms", timing["cycle"])) / 1000,
            # a double tap's own quick-tap choice: on_release = wait out the window ("delayed": single OR double),
            # instant = single at once; not set = the global mode
            "double_mode": {"on_release": "delayed", "instant": "instant"}.get(
                b.get("short_press", defaults["double_short_press"])),
            # double tap: window and "held long = single" learned from the user's logged doubles
            "auto": bool(b.get("auto", False)) if double else False,
            # double tap: a first press held this long is a single, sent on release (not set: learned with auto)
            "single_after": float(b["single_after_ms"]) / 1000 if double and "single_after_ms" in b else None}


def kill_buttons(cfg):
    """[kill_window] confirm / cancel: the controller buttons that pick or cancel while KILL_WINDOW's window picker is
    open (default A and B). Returns (confirm code, cancel code, (their names))."""
    own = cfg.get("kill_window", {})
    names = (str(own.get("confirm", "A")), str(own.get("cancel", "B")))
    codes = [resolve(n, "controller") for n in names]
    if codes[0] == codes[1] or any(c not in PAD_BTNS for c in codes):
        raise ValueError("[kill_window]: confirm and cancel must be two different controller buttons (not LT, RT or "
                         "the D-pad)")
    return codes[0], codes[1], names


def load(path, game=None, window=None):
    """Returns (mode, [binding dicts], settings); raises ValueError on mistakes.
    game: the game GameSir Konnect has loaded; window: the focused window (both pick the active profile).
    settings = {"disabled": dev_ids Klutch leaves alone, "names": {dev_id: display name}, "konnect": link on,
                "hide_pad": hide the grabbed G7 from Steam (pad_hider.py),
                "lock_screen": the controller works the lock screen while it's locked (lock_screen.py),
                "konnect_status": its status file, "preset": active profile's name, "preset_source": why}"""
    cfg = read(path)
    mode = cfg.get("mode", "instant")
    if mode not in MODES:
        raise ValueError(f"mode must be instant, undo, delayed or passthrough, not {mode!r}")
    profiles.check_rules(cfg)
    preset, source = profiles.pick(cfg, game, window)
    timing = _timings(cfg, preset)
    defaults = _defaults(cfg)

    entries = cfg.get("bind", [])
    if preset:  # the profile's own bindings replace global ones on the same button, the rest add to them
        own = preset.get("bind", [])
        replaced = {bind_key(b) for b in own}
        entries = [b for b in entries if bind_key(b) not in replaced] + own
    binds, seen = [], set()
    for i, b in enumerate(entries, 1):
        if not b.get("enabled", True):
            continue
        kind, action = b.get("device"), b.get("action", "double")
        if kind not in DETECT:
            raise ValueError(f"binding {i}: device must be keyboard, mouse or controller, not {kind!r}")
        if action not in ACTIONS:
            raise ValueError(f"binding {i}: action must be " + " or ".join(ACTIONS) + f", not {action!r}")
        if action == "combo":
            binds.append(_combo(b, i, kind, timing, defaults, seen))
        else:
            binds.append(_button(b, i, kind, action, timing, defaults, seen))

    dev_cfg = cfg.get("devices", {})
    disabled = {str(x).lower() for x in dev_cfg.get("disabled", [])}
    disabled |= {str(x).lower() for x in (preset or {}).get("devices", {}).get("disabled", [])}
    settings = {"disabled": disabled,
                "names": {str(k).lower(): str(v) for k, v in dev_cfg.get("names", {}).items()},
                "konnect": bool(cfg.get("integrations", {}).get("gamesir_konnect", False)),
                "hide_pad": bool(cfg.get("integrations", {}).get("hide_pad_from_steam", False)),
                "lock_screen": bool(cfg.get("integrations", {}).get("lock_screen_pointer", True)),
                "kill_buttons": kill_buttons(cfg),
                "konnect_status": konnect.status_file(cfg),
                "preset": preset.get("name") if preset else None, "preset_source": source}
    return mode, binds, settings
