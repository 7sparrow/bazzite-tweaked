"""Names for keys and buttons: what the bindings file says ("A", "LB", "BACK", "LEFTCTRL") -> evdev codes and back.

An output is one code, or a list of codes sent together (a chord such as LEFTCTRL + C): pressed in order, released in
reverse. A cycle's steps are outputs too, so each step can be a chord.
"""
from evdev import ecodes as e

# Pseudo codes for the scroll wheel, usable as the second input of a combo.
WHEEL_UP, WHEEL_DOWN = -1, -2
WHEEL_NAMES = {WHEEL_UP: "WHEEL_UP", WHEEL_DOWN: "WHEEL_DOWN"}
# Not a key but something Klutch does, usable as an output: pick a window and force-close it (window_kill.py).
KILL_WINDOW = -3
# Macros get a pseudo code each, from here down, the first time they're read (see macro.py).
MACRO_FIRST = -100
MACRO_MAX_MS = 10000   # longest press or pause of one step
MACRO_MODES = ("HOLD", "TOGGLE")   # a word before the steps: repeat while held / until pressed again
_macros = {}           # code -> (text, [(button code, held ms, pause ms)], mode)
_macro_codes = {}      # text -> code

# --- mouse ---
MOUSE_BTNS = list(range(e.BTN_LEFT, e.BTN_TASK + 1))
# Thumb buttons: the back one reports BTN_SIDE, the forward one BTN_EXTRA (true for most mice).
MOUSE_ALIASES = {"BACK": "BTN_SIDE", "FORWARD": "BTN_EXTRA", "THUMB_BACK": "BTN_SIDE", "THUMB_FORWARD": "BTN_EXTRA"}

# --- controller ---
# Extra back/top buttons (L4/R4 rear paddles, L5/R5 top extras), as the kernel reports them for pads that have them
# (e.g. the GameSir G7 Pro with the xpad-g7 driver).
PAD_GRIP_BTNS = [e.BTN_GRIPL, e.BTN_GRIPR, e.BTN_GRIPL2, e.BTN_GRIPR2]
PAD_BTNS = [e.BTN_SOUTH, e.BTN_EAST, e.BTN_NORTH, e.BTN_WEST, e.BTN_TL, e.BTN_TR,
            e.BTN_SELECT, e.BTN_START, e.BTN_MODE, e.BTN_THUMBL, e.BTN_THUMBR] + PAD_GRIP_BTNS
# LT/RT and the D-pad are axes on an XInput pad (ABS_Z/ABS_RZ, ABS_HAT0X/Y). Klutch names them with evdev's own
# button codes and turns the axis into presses while one of them has a binding (see axes.py).
PAD_AXIS_BTNS = [e.BTN_TL2, e.BTN_TR2, e.BTN_DPAD_UP, e.BTN_DPAD_DOWN, e.BTN_DPAD_LEFT, e.BTN_DPAD_RIGHT]
PAD_ALIASES = {"VIEW": "BTN_SELECT", "MENU": "BTN_START", "BACK": "BTN_SELECT", "GUIDE": "BTN_MODE",
               "HOME": "BTN_MODE", "LB": "BTN_TL", "RB": "BTN_TR", "LS": "BTN_THUMBL", "RS": "BTN_THUMBR",
               "LT": "BTN_TL2", "RT": "BTN_TR2", "L2": "BTN_TL2", "R2": "BTN_TR2",
               "UP": "BTN_DPAD_UP", "DOWN": "BTN_DPAD_DOWN", "LEFT": "BTN_DPAD_LEFT", "RIGHT": "BTN_DPAD_RIGHT",
               "L4": "BTN_GRIPL", "R4": "BTN_GRIPR", "L5": "BTN_GRIPL2", "R5": "BTN_GRIPR2"}

# Every key a virtual keyboard can send.
ALL_KEYS = list(range(e.KEY_ESC, e.KEY_MICMUTE + 1))


def code_name(code):
    """evdev code -> its name ("KEY_A", "BTN_A", "WHEEL_UP"); a number for buttons evdev has no name for."""
    if code in WHEEL_NAMES:
        return WHEEL_NAMES[code]
    if code == KILL_WINDOW:
        return "KILL_WINDOW"
    if code in _macros:
        return _macros[code][0]
    n = e.KEY.get(code) or e.BTN.get(code) or str(code)
    if isinstance(n, (list, tuple)):
        # Prefer the Xbox label (BTN_Y) over the position name (BTN_WEST).
        n = [x for x in n if x != "KEY_MIN_INTERESTING"] or n  # KEY_MUTE's odd alias
        return next((x for x in n if x in ("BTN_A", "BTN_B", "BTN_X", "BTN_Y")), n[0])
    return n


def macro_steps(code):
    """[(button code, held ms, pause ms)] of a macro's code, or None for anything else."""
    return _macros[code][1] if code in _macros else None


def macro_mode(code):
    """"HOLD" or "TOGGLE" for a macro that repeats, "" for one that plays once (or anything else)."""
    return _macros[code][2] if code in _macros else ""


def holds_macro(out):
    """Whether an output (one code or a chord) has a macro that repeats while the button is held."""
    return any(macro_mode(c) == "HOLD" for c in keys_of(out))


def split_macro(name):
    """"MACRO HOLD A:136:746 RS:158" -> ("HOLD", ["A:136:746", "RS:158"])."""
    parts = str(name).split()[1:]
    if parts and parts[0].upper() in MACRO_MODES:
        return parts[0].upper(), parts[1:]
    return "", parts


def is_macro(name):
    return str(name).strip().upper().startswith("MACRO ")


def _resolve_macro(name, kind):
    """"MACRO A:136:746 RS:158" -> its code. The pause may be left out (0)."""
    steps = []
    mode, parts = split_macro(name)
    for part in parts:
        bits = part.split(":")
        try:
            held, pause = int(bits[1]), int(bits[2]) if len(bits) > 2 else 0
            if len(bits) > 3 or not (1 <= held <= MACRO_MAX_MS and -held <= pause <= MACRO_MAX_MS):
                raise ValueError
        except (ValueError, IndexError):
            raise ValueError(f"macro step {part!r}: use button:held ms:pause ms, each up to {MACRO_MAX_MS} "
                             "(a pause below 0 overlaps the next step, by at most the time held)") from None
        code = resolve(bits[0], kind)
        if code < 0:
            raise ValueError(f"macro step {part!r}: a macro can only press keys and buttons")
        steps.append((code, held, pause))
    if not steps:
        raise ValueError("the macro has no steps")
    text = " ".join(["MACRO"] + ([mode] if mode else []) + [f"{code_name(c)}:{h}:{p}" for c, h, p in steps])
    if text not in _macro_codes:
        code = MACRO_FIRST - len(_macros)
        _macro_codes[text], _macros[code] = code, (text, steps, mode)
    return _macro_codes[text]


def keys_of(out):
    """An output (one code or a chord) as a list of codes."""
    return list(out) if isinstance(out, list) else [out]


def out_name(out):
    return " + ".join(code_name(c) for c in keys_of(out))


def resolve(name, kind):
    """Button name from the bindings file -> code. Short names prefer the binding's own device ("BACK" is the
    View button on a controller and the back thumb button on a mouse). Raises ValueError for unknown names."""
    if is_macro(name):
        return _resolve_macro(name, kind)
    n = str(name).strip().upper().replace(" ", "_")
    if n == "KILL_WINDOW":
        return KILL_WINDOW
    if n.isdigit():  # buttons without an evdev name (some mice report 280-287)
        return int(n)
    full = e.ecodes.get(n)
    if full is not None and n.startswith(("KEY_", "BTN_")):
        return full
    if kind == "controller":
        c = e.ecodes.get(PAD_ALIASES.get(n, "BTN_" + n))
        if c in PAD_BTNS or c in PAD_AXIS_BTNS:
            return c
    elif kind == "mouse":
        c = e.ecodes.get(MOUSE_ALIASES.get(n, "BTN_" + n))
        if c in MOUSE_BTNS:
            return c
    c = e.ecodes.get("KEY_" + n)
    if c is not None:
        return c
    raise ValueError(f"unknown button {name!r} for {kind}")


def resolve_with(name, kind):
    """Like resolve(), but also accepts the scroll wheel (a combo's second input)."""
    n = str(name).strip().upper().replace(" ", "_")
    if n in ("WHEEL_UP", "SCROLL_UP"):
        return WHEEL_UP
    if n in ("WHEEL_DOWN", "SCROLL_DOWN"):
        return WHEEL_DOWN
    return resolve(name, kind)
