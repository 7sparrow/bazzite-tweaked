"""The keyboard drawing: a full-size 108-key ANSI board (with 4 media keys)."""
from evdev import ecodes as e

from klutch.names import code_name

# Rows of (label, key, width[, height]) in key units; a None key is a gap, a None key with a label can't be bound.
# The function row has a quarter-key gap under it.
ROWS = [
    (0, [("Esc", "ESC", 1), (None, None, 1), ("F1", "F1", 1), ("F2", "F2", 1), ("F3", "F3", 1), ("F4", "F4", 1),
         (None, None, .5), ("F5", "F5", 1), ("F6", "F6", 1), ("F7", "F7", 1), ("F8", "F8", 1), (None, None, .5),
         ("F9", "F9", 1), ("F10", "F10", 1), ("F11", "F11", 1), ("F12", "F12", 1), (None, None, .25),
         ("PrtSc", "SYSRQ", 1), ("ScrLk", "SCROLLLOCK", 1), ("Pause", "PAUSE", 1), (None, None, .25),
         ("🔇", "MUTE", 1), ("🔉", "VOLUMEDOWN", 1), ("🔊", "VOLUMEUP", 1), ("⏯", "PLAYPAUSE", 1)]),
    (1.25, [("`", "GRAVE", 1)] + [(c, c, 1) for c in "1234567890"] + [("-", "MINUS", 1), ("=", "EQUAL", 1),
            ("Backspace", "BACKSPACE", 2), (None, None, .25), ("Ins", "INSERT", 1), ("Home", "HOME", 1),
            ("PgUp", "PAGEUP", 1), (None, None, .25), ("Num", "NUMLOCK", 1), ("/", "KPSLASH", 1),
            ("*", "KPASTERISK", 1), ("-", "KPMINUS", 1)]),
    (2.25, [("Tab", "TAB", 1.5)] + [(c, c, 1) for c in "QWERTYUIOP"] + [("[", "LEFTBRACE", 1), ("]", "RIGHTBRACE", 1),
            ("\\", "BACKSLASH", 1.5), (None, None, .25), ("Del", "DELETE", 1), ("End", "END", 1),
            ("PgDn", "PAGEDOWN", 1), (None, None, .25), ("7", "KP7", 1), ("8", "KP8", 1), ("9", "KP9", 1),
            ("+", "KPPLUS", 1, 2)]),
    (3.25, [("Caps", "CAPSLOCK", 1.75)] + [(c, c, 1) for c in "ASDFGHJKL"] + [(";", "SEMICOLON", 1),
            ("'", "APOSTROPHE", 1), ("Enter", "ENTER", 2.25), (None, None, 3.5), ("4", "KP4", 1), ("5", "KP5", 1),
            ("6", "KP6", 1)]),
    (4.25, [("Shift", "LEFTSHIFT", 2.25)] + [(c, c, 1) for c in "ZXCVBNM"] + [(",", "COMMA", 1), (".", "DOT", 1),
            ("/", "SLASH", 1), ("Shift", "RIGHTSHIFT", 2.75), (None, None, 1.25), ("↑", "UP", 1), (None, None, 1.25),
            ("1", "KP1", 1), ("2", "KP2", 1), ("3", "KP3", 1), ("Enter", "KPENTER", 1, 2)]),
    (5.25, [("Ctrl", "LEFTCTRL", 1.25), ("Meta", "LEFTMETA", 1.25), ("Alt", "LEFTALT", 1.25), ("", "SPACE", 6.25),
            ("Alt", "RIGHTALT", 1.25), ("Fn", None, 1.25), ("Menu", "COMPOSE", 1.25), ("Ctrl", "RIGHTCTRL", 1.25),
            (None, None, .25), ("←", "LEFT", 1), ("↓", "DOWN", 1), ("→", "RIGHT", 1), (None, None, .25),
            ("0", "KP0", 2), (".", "KPDOT", 1)]),
]


def keyboard_layout():
    """[{label, code, x, y, w, h, note}] for the QML keyboard view."""
    keys = []
    for y, row in ROWS:
        x = 0.0
        for item in row:
            label, key, w = item[:3]
            h = item[3] if len(item) > 3 else 1
            if label is not None:
                code = code_name(e.ecodes["KEY_" + key]) if key else ""
                note = "the keyboard handles Fn itself" if key is None else \
                       "Klutch's pause toggle" if key == "PAUSE" else ""
                keys.append({"label": label, "code": code, "x": x, "y": y, "w": w, "h": h, "note": note})
            x += w
    return keys
