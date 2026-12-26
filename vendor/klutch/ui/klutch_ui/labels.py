"""How keys and buttons are named in the UI ("Left Shift", "Menu", "Wheel ↑"), and reading typed names back."""
import re

from evdev import ecodes as e

from klutch.names import code_name, is_macro, macro_steps, resolve_with, split_macro

SPECIAL = {"WHEEL_UP": "Wheel ↑", "WHEEL_DOWN": "Wheel ↓", "BTN_SIDE": "Back", "BTN_EXTRA": "Forward",
           "BTN_TL": "LB", "BTN_TR": "RB", "BTN_SELECT": "View", "BTN_START": "Menu", "BTN_MODE": "Guide",
           "BTN_THUMBL": "Left stick", "BTN_THUMBR": "Right stick", "BTN_LEFT": "Left click",
           "BTN_RIGHT": "Right click", "BTN_MIDDLE": "Middle click", "KEY_ESC": "Esc", "KEY_VOLUMEUP": "Vol +",
           "KEY_VOLUMEDOWN": "Vol −", "BTN_TL2": "LT", "BTN_TR2": "RT", "DPAD": "D-pad",
           "BTN_DPAD_UP": "D-pad ↑", "BTN_DPAD_DOWN": "D-pad ↓", "BTN_DPAD_LEFT": "D-pad ←",
           "BTN_DPAD_RIGHT": "D-pad →",
           # extra pad buttons: rear paddles L4/R4, top extras L5/R5
           "BTN_GRIPL": "L4", "BTN_GRIPR": "R4", "BTN_GRIPL2": "L5", "BTN_GRIPR2": "R5",
           "BTN_TRIGGER_HAPPY": "M",   # the G7's M button (xpad-g7)
           "KILL_WINDOW": "Kill window"}


def pretty(name):
    """An evdev code name as shown: BTN_Y -> Y, KEY_LEFTSHIFT -> Left Shift, WHEEL_UP -> Wheel ↑."""
    if name in SPECIAL:
        return SPECIAL[name]
    if is_macro(name):   # "Macro (A, A, Right stick), repeats"
        mode, parts = split_macro(name)
        return "Macro (" + ", ".join(pretty(p.split(":")[0]) for p in parts) + ")" + (", repeats" if mode else "")
    n = re.sub(r"^(KEY_|BTN_)", "", name)
    for side in ("LEFT", "RIGHT"):
        if n.startswith(side) and len(n) > len(side):
            return side.title() + " " + n[len(side):].title()
    return n if len(n) <= 3 else n.title()


def sent_codes(code):
    """The keys a sent code presses: a macro's buttons (each once), else the code itself."""
    return list(dict.fromkeys(s[0] for s in macro_steps(code) or [(code,)]))


def output_kind(code):
    """Which device's drawing a sent code lights up on: keys -> keyboard, mouse buttons -> mouse, else controller."""
    if code < e.BTN_MISC:
        return "keyboard"
    if e.BTN_MOUSE <= code < e.BTN_JOYSTICK:
        return "mouse"
    return "controller"


_BY_PRETTY = {}   # "left shift" -> ["KEY_LEFTSHIFT"], filled on first use


def typed_code(name, kind):
    """A name typed into the editor -> its code name. Takes everything the file takes ("LEFTCTRL", "KEY_F", "f",
    "START") and also what the UI shows ("Left Ctrl", "Menu", "Wheel ↑"), so a field's own text can be typed back.
    Raises ValueError for unknown names."""
    try:
        return code_name(resolve_with(name, kind))
    except ValueError:
        pass
    if not _BY_PRETTY:
        for n in list(e.ecodes) + ["WHEEL_UP", "WHEEL_DOWN"]:
            if isinstance(n, str) and n.startswith(("KEY_", "BTN_", "WHEEL_")):
                _BY_PRETTY.setdefault(pretty(n).lower(), []).append(n)
    for n in _BY_PRETTY.get(str(name).strip().lower(), []):
        try:
            return code_name(resolve_with(n, kind))
        except ValueError:
            continue
    raise ValueError(f"unknown button {name!r} for {kind}")


def pretty_name(name, kind):
    """A stored name ("START", "KEY_M", "rightctrl") as shown ("Menu", "M"); unknown names are shown as they are."""
    if not name:
        return ""
    try:
        return pretty(code_name(resolve_with(name, kind)))
    except ValueError:
        return name
