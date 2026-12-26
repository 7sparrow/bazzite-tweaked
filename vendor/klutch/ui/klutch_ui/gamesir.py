"""GameSir Konnect's game list and each game's pad mapping, for the UI (read-only; see klutch/konnect.py).

A Konnect game mapping stores the pad's own profile as raw bytes (the 1070-byte G7 profile GameSir's app writes);
they're decoded here the way GameSir's app does, so the controller drawing can show what each button sends.
"""
import json
import os

from klutch import konnect
from klutch.names import MACRO_MAX_MS, code_name, resolve

ASSETS = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets")

# GameSir's button names -> the names Klutch uses (Xbox layout)
NAMES = {"FL1": "L4", "FR1": "R4", "FL2": "L5", "FR2": "R5", "CRO": "A", "CIR": "B", "SQU": "X", "TRI": "Y",
         "L1": "LB", "R1": "RB", "L2": "LT", "R2": "RT", "L3": "Left stick", "R3": "Right stick",
         "Sel": "View", "Sta": "Menu", "PS": "Guide", "Camera": "Share", "M": "M",
         "Up": "D-pad ↑", "Under": "D-pad ↓", "Left": "D-pad ←", "Right": "D-pad →"}

# What Linux receives for each GameSir target (XInput mode): the pad sends this code instead of the button pressed.
CODES = {"CRO": "BTN_A", "CIR": "BTN_B", "SQU": "BTN_X", "TRI": "BTN_Y", "L1": "BTN_TL", "R1": "BTN_TR",
         "L3": "BTN_THUMBL", "R3": "BTN_THUMBR", "Sel": "BTN_SELECT", "Sta": "BTN_START", "PS": "BTN_MODE",
         # axes on an XInput pad; Klutch reads them as buttons (klutch/axes.py)
         "L2": "BTN_TL2", "R2": "BTN_TR2", "Up": "BTN_DPAD_UP", "Under": "BTN_DPAD_DOWN",
         "Left": "BTN_DPAD_LEFT", "Right": "BTN_DPAD_RIGHT"}

# GameSir's numeric codes in a profile's raw bytes -> its names ("Sel", "KB_F6", ...), from the app's own
# PROFILE_INDEX_* / PROFILE_KEYBOARD_INDEX_* tables
with open(os.path.join(ASSETS, "gamesir-codes.json")) as _f:
    CODE_NAMES = {int(k): v for k, v in json.load(_f).items()}

# Layout of a G7 profile (1070 bytes): name 32, settings 32, then 7 bytes for each of these buttons (turbo on, turbo
# speed, map on, up to 3 targets, toggle), then 169 bytes for each back paddle (same start).
PROFILE_SIZE = 1070
RAW_BUTTONS = ["Up", "Under", "Left", "Right", "L1", "R1", "L3", "R3", "CRO", "CIR", "SQU", "TRI", "PS", "Sel", "Sta",
               "Camera"]
RAW_PADDLES = ["FL1", "FR1", "FL2", "FR2"]

# The GameSir dongle with no pad connected (its own USB id), so the UI can say the pad is off or asleep.
DONGLE_ID = (0x3537, 0x0575)
VENDOR = 0x3537


def target_name(key):
    """A GameSir mapping target ("KB_F6", "FL1", "MS_Left", ...) as shown in Klutch."""
    for prefix, label in (("KB_", ""), ("MS_", "Mouse ")):
        if key.startswith(prefix):
            return label + key[len(prefix):].replace("_", " ")
    return NAMES.get(key, key)


def pad_button(gs_name, targets, macro=False, turbo=False):
    """One button of the pad's own mapping, as the UI shows it."""
    remapped = bool(targets) and targets != [gs_name]
    return {"remapped": remapped or macro,
            "to": "Macro" if macro else " + ".join(target_name(t) for t in targets) if remapped else "",
            # the one controller button Linux then sees (so Klutch bindings for this button belong on that code)
            "toCode": CODES.get(targets[0], "") if remapped and not macro and len(targets) == 1 else "",
            "type": "Mapped" if remapped else "Self", "turbo": turbo}


def decode_profile(raw):
    """The pad mapping in a profile's raw bytes. {} if the bytes don't look like a G7 profile."""
    if not isinstance(raw, list) or len(raw) != PROFILE_SIZE:
        return {}
    buttons = {}
    starts = [(n, 64 + i * 7) for i, n in enumerate(RAW_BUTTONS)] + \
             [(n, 64 + 16 * 7 + i * 169) for i, n in enumerate(RAW_PADDLES)]
    for gs_name, at in starts:
        on = raw[at + 2]
        targets = [CODE_NAMES.get(v, str(v)) for v in raw[at + 3:at + 6] if v not in (0, 255)] if on else []
        buttons[NAMES.get(gs_name, gs_name)] = pad_button(gs_name, targets, turbo=bool(raw[at]))
    return buttons


# A paddle's 169 bytes, for its macro: flags at 7 (bit 0: it has one), the number of steps at 10, then 5 bytes a step:
# button, held ms and the pause after it (both big-endian).
MACRO_FLAGS, MACRO_COUNT, MACRO_STEPS, PADDLE_SIZE = 7, 10, 11, 169


def _macro_code(n):
    """The name a macro step's button has in Klutch's bindings file, or None if Klutch can't send it."""
    gs_name = CODE_NAMES.get(n, "")
    if gs_name.startswith("KB_"):
        try:
            return code_name(resolve(gs_name[3:], "keyboard"))
        except ValueError:
            return None
    return CODES.get(gs_name)


def decode_macro(raw, at):
    """The macro of the paddle at byte `at` as Klutch's own macro text ("MACRO BTN_A:136:746 ..."); "" if it has none
    or a step Klutch can't send."""
    if not raw[at + MACRO_FLAGS] & 1:
        return ""
    count = min(raw[at + MACRO_COUNT], (PADDLE_SIZE - MACRO_STEPS) // 5)
    steps = []
    for i in range(count):
        o = at + MACRO_STEPS + i * 5
        code = _macro_code(raw[o])
        if not code:
            return ""
        held, pause = raw[o + 1] << 8 | raw[o + 2], raw[o + 3] << 8 | raw[o + 4]
        last = i == count - 1
        steps.append(f"{code}:{min(max(held, 1), MACRO_MAX_MS)}:{0 if last else min(pause, MACRO_MAX_MS)}")
    return "MACRO " + " ".join(steps) if steps else ""


def _presets(cfg):
    path = konnect.presets_file(cfg)
    try:
        with open(path) as f:
            data = json.load(f)
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def _paddle_macros(raw):
    if not isinstance(raw, list) or len(raw) != PROFILE_SIZE:
        return []
    found = [(NAMES[n], decode_macro(raw, 64 + 16 * 7 + i * PADDLE_SIZE)) for i, n in enumerate(RAW_PADDLES)]
    return [(button, macro) for button, macro in found if macro]


def macros(cfg, steam_id=""):
    """[{button, send, game, own}]: every back button macro in Konnect's presets. First the ones the controller has in
    the Steam game being edited (own: its preset, or Default without one), then the other games'."""
    data = _presets(cfg)
    presets = data.get("presets") or {}
    entries = [("", data.get("default") or {})] + list(presets.items())
    mine = steam_id if steam_id in presets else ""
    entries.sort(key=lambda x: x[0] != mine)   # stable: the others keep Konnect's order
    return [{"button": b, "send": m, "game": p.get("name", "") if sid else "Default", "own": sid == mine}
            for sid, p in entries for b, m in _paddle_macros(p.get("draft") or p.get("bytes"))]


def pad_macros(cfg):
    """[{button code, steps}]: the macros on the controller right now, for MacroFilter."""
    data = _presets(cfg)
    entry = (data.get("presets") or {}).get(data.get("onPad")) or data.get("default") or {}
    out = []
    for button, macro in _paddle_macros(entry.get("bytes")):
        steps = [part.split(":") for part in macro.split()[1:]]
        out.append({"button": code_name(resolve(button, "controller")),
                    "steps": [(c, int(held), int(pause)) for c, held, pause in steps]})
    return out


def _read_mapping(cfg):
    path = konnect.mapping_file(cfg)
    if not path:
        return {}
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def games(cfg):
    """Games from Konnect's Mapping (id, name, rules). Konnect detects the windows; Klutch only follows."""
    return [{"id": p["id"], "name": p.get("name", "?"), "application": p.get("application", ""),
             "title": p.get("title", "")} for p in _read_mapping(cfg).get("profiles", []) if p.get("id")]


def mappings(cfg):
    """{Konnect game id: its pad mapping}."""
    out = {}
    for p in _read_mapping(cfg).get("profiles", []):
        buttons = decode_profile(p.get("bytes"))
        if p.get("id") and buttons:
            out[p["id"]] = {"device": "", "slot": 0, "mapping": p.get("name", ""), "buttons": buttons}
    return out
