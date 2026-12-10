"""Mice: the drawing to show for a mouse, and what its buttons send by themselves (its onboard profile).

Drawings are imported from Piper (libratbag's GUI) with ui/tools/import_piper_mouse.py. Onboard profiles are read
from ratbagd through `ratbagctl`, read-only: nothing is ever written to a mouse. Both are optional. Which profile
is running comes from the mouse itself where possible (logitech_hidpp.py): ratbagd can get that wrong.
"""
import configparser
import json
import os
import re
import subprocess

from PyQt6.QtCore import QUrl

from .labels import pretty
from .logitech_hidpp import current_profile

MICE_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "mice")

# a mouse's onboard "button N" -> the code Linux gets
RATBAG_BUTTONS = {1: "BTN_LEFT", 2: "BTN_RIGHT", 3: "BTN_MIDDLE", 4: "BTN_SIDE", 5: "BTN_EXTRA", 6: "BTN_FORWARD",
                  7: "BTN_BACK", 8: "BTN_TASK"}
MACRO_KEY_NAMES = {"DELETE": "Del", "LEFTCTRL": "Ctrl", "RIGHTCTRL": "Ctrl", "LEFTALT": "Alt", "RIGHTALT": "AltGr",
                   "LEFTSHIFT": "Shift", "RIGHTSHIFT": "Shift", "LEFTMETA": "Meta", "RIGHTMETA": "Meta"}


def piper_drawing(usb):
    """The imported drawing for this mouse ("vendor:product"), or None."""
    ini = configparser.ConfigParser(interpolation=None)
    ini.read(os.path.join(MICE_DIR, "svg-lookup.ini"))
    for section in ini.sections():
        if f"usb:{usb}" in ini[section].get("DeviceMatch", "").lower():
            path = os.path.join(MICE_DIR, ini[section]["Svg"].replace(".svg", ".json"))
            if os.path.exists(path):
                with open(path) as f:
                    info = json.load(f)
                info["url"] = QUrl.fromLocalFile(os.path.join(MICE_DIR, info["svg"])).toString()
                info["base"] = QUrl.fromLocalFile(MICE_DIR + "/").toString()
                return info
    return None


def _ratbagctl(*args):
    return subprocess.run(["ratbagctl", *args], capture_output=True, text=True, timeout=5).stdout


def _button_target(what):
    """One "Button: N is mapped to ..." line's target, as the UI shows it."""
    if (k := re.fullmatch(r"key '(KEY_\w+)'", what)):
        return {"to": pretty(k.group(1)), "toCode": k.group(1), "kind": "key"}
    if (b := re.fullmatch(r"'button (\d+)'", what)):
        code = RATBAG_BUTTONS.get(int(b.group(1)), "")
        return {"to": pretty(code) if code else "button " + b.group(1), "toCode": code,
                "kind": "button", "button": int(b.group(1))}
    if what.startswith("macro") and (one := re.fullmatch(r"macro '(?:↕(KEY_\w+)|↓(KEY_\w+) ↑\2)'", what)):
        # a macro that just taps one key (Piper saves keys as macros too) sends that key: bindable like a key
        k = one.group(1) or one.group(2)
        return {"to": pretty(k), "toCode": k, "kind": "key"}
    if what.startswith("macro"):
        keys = re.findall(r"[↓↕]KEY_(\w+)", what)   # pressed (down / down-up) keys, in order
        return {"to": "Macro " + "+".join(MACRO_KEY_NAMES.get(x, pretty("KEY_" + x)) for x in keys),
                "toCode": "", "kind": "macro"}
    return {"to": what.strip("'"), "toCode": "", "kind": "special"}


def _profiles(info):
    """{index: {"enabled", "active", "buttons": {button index: target}}} from `ratbagctl <mouse> info`."""
    out = {}
    for pm in re.finditer(r"^Profile (\d+):([^\n]*)\n(.*?)(?=^Profile \d+:|\Z)", info, re.S | re.M):
        flags, body = pm.group(2), pm.group(3)
        out[int(pm.group(1))] = {
            "enabled": "(disabled)" not in flags, "active": "(active)" in flags,
            "buttons": {int(bm.group(1)): _button_target(bm.group(2).strip())
                        for bm in re.finditer(r"Button: (\d+) is mapped to (.*)", body)}}
    return out


def _agreed(profiles):
    """Each button's target where every usable profile agrees on it (for when the running profile is unknown)."""
    usable = [p["buttons"] for p in profiles]
    if not usable:
        return {}
    return {i: t for i, t in usable[0].items() if all(b.get(i) == t for b in usable[1:])}


def pick_profile(usb, profiles):
    """The buttons of the profile the mouse is really running: {"buttons", "profile", "warning"}.
    1. the mouse's own answer (Logitech, read-only HID++);
    2. ratbagd's active profile, if it's enabled and has buttons (ratbagd can name an empty, disabled one);
    3. otherwise only what every enabled profile agrees on, with a warning for the rest."""
    usable = {i: p for i, p in profiles.items() if p["enabled"] and p["buttons"]}
    real = current_profile(usb)
    if real in usable:
        return {"buttons": usable[real]["buttons"], "profile": real, "warning": ""}
    ratbag = next((i for i, p in profiles.items() if p["active"]), None)
    if ratbag in usable:
        return {"buttons": usable[ratbag]["buttons"], "profile": ratbag, "warning": ""}
    if len(usable) == 1:
        (only, p), = usable.items()
        return {"buttons": p["buttons"], "profile": only, "warning": ""}
    return {"buttons": _agreed(usable.values()), "profile": None,
            "warning": "Klutch can't tell which onboard profile the mouse is running"
                       + (f" (ratbag says profile {ratbag}, which is empty or switched off)" if ratbag is not None else "")
                       + ", so buttons that differ between profiles can't be bound. Switching profiles in Piper fixes it."}


def ratbag_mappings():
    """{"vendor:product": {"buttons": {button index: {"to", "toCode", "kind"}}, "profile", "warning"}} for every
    mouse ratbagd knows; {} without it."""
    out = {}
    try:
        names = [line.split(":", 1)[0] for line in _ratbagctl("list").splitlines() if ":" in line]
    except (OSError, subprocess.SubprocessError):
        return out
    for name in names:
        try:
            info = _ratbagctl(name, "info")
        except (OSError, subprocess.SubprocessError):
            continue
        m = re.search(r"Model:\s*usb:([0-9a-f]{4}):([0-9a-f]{4})", info)
        if not m:
            continue
        usb = f"{m.group(1)}:{m.group(2)}"
        out[usb] = pick_profile(usb, _profiles(info))
    return out
