"""What's plugged in, for the UI: the controller (and which drawing to use), the mouse, and every device Klutch can
handle. Opens every input node, so it's slow: run it off the UI thread."""
import glob
import json

import evdev
from evdev import ecodes as e

from klutch.devices import kind_of, dev_id, open_device
from klutch.names import PAD_GRIP_BTNS, code_name

from . import gamesir
from .mice import piper_drawing

KIND_ORDER = {"keyboard": 0, "mouse": 1, "controller": 2}
NO_CONTROLLER = {"model": "none", "name": "", "drawing": "xbox360", "note": "No controller detected"}


def controller_info(d):
    """Which drawing to show for a pad, by vendor id or name."""
    n, vendor = d.name.lower(), d.info.vendor
    if vendor == gamesir.VENDOR or "gamesir" in n:
        grips = set(d.capabilities().get(e.EV_KEY, [])) >= set(PAD_GRIP_BTNS)
        return {"model": "gamesir", "name": d.name, "drawing": "g7pro", "note": "", "grips": grips}
    if vendor == 0x054C or "dualsense" in n or "playstation" in n or "wireless controller" in n:
        return {"model": "playstation", "name": d.name, "drawing": "xbox360",
                "note": "PlayStation drawing not made yet; showing the Xbox layout"}
    if vendor == 0x057E or "nintendo" in n or "pro controller" in n:
        return {"model": "nintendo", "name": d.name, "drawing": "xbox360",
                "note": "Nintendo drawing not made yet; showing the Xbox layout"}
    return {"model": "xbox", "name": d.name, "drawing": "xbox360", "note": ""}


def scan_devices(seen_file):
    """{"controller", "mouse", "devices"}. seen_file: the remapper's seen-buttons.json (mouse buttons pressed)."""
    try:
        with open(seen_file) as f:
            seen_all = json.load(f)
    except (OSError, ValueError):
        seen_all = {}
    controller, dongle_only, best_mouse, groups = None, False, None, {}
    # every node, not evdev.list_devices(): that skips nodes this user can't read, i.e. a pad hidden from Steam
    # (root-only, see pad_hider.py), which open_device() reads from sysfs instead
    for p in sorted(glob.glob("/dev/input/event*")):
        try:
            d = open_device(p)  # a node whose permissions were taken away is read from sysfs instead
        except OSError:
            continue
        try:
            if (d.info.vendor, d.info.product) == gamesir.DONGLE_ID:
                dongle_only = True  # the dongle with no pad connected
                continue
            kind = kind_of(d)
            if kind is None:
                continue
            did = dev_id(d)
            g = groups.setdefault(did, {"id": did, "defaultName": d.name, "kinds": [], "nodes": 0})
            g["nodes"] += 1
            if len(d.name) < len(g["defaultName"]):
                g["defaultName"] = d.name  # "<brand> <model>" rather than "<brand> <model> Keyboard"
            if kind not in g["kinds"]:
                g["kinds"].append(kind)
            if kind == "controller" and controller is None:
                controller = controller_info(d)
            if kind == "mouse":
                caps = d.capabilities()
                buttons = [c for c in caps.get(e.EV_KEY, []) if e.BTN_MOUSE <= c < e.BTN_JOYSTICK]
                if best_mouse is None or len(buttons) > len(best_mouse["declared"]):
                    best_mouse = {"name": d.name, "declared": buttons, "usb": did,
                                  "tilt": e.REL_HWHEEL in caps.get(e.EV_REL, [])}
        finally:
            d.close()
    if controller is None:
        controller = ({"model": "gamesir", "name": "", "drawing": "g7pro",
                       "note": "GameSir dongle found, controller off or asleep"} if dongle_only else NO_CONTROLLER)
    mouse = {"name": "", "declared": [], "seen": [], "tilt": False, "tiltSeen": False, "drawing": None}
    if best_mouse:
        seen = seen_all.get(best_mouse["name"], [])
        mouse = {"name": best_mouse["name"], "declared": [code_name(c) for c in best_mouse["declared"]],
                 "seen": [code_name(c) for c in seen if isinstance(c, int)], "tilt": best_mouse["tilt"],
                 "tiltSeen": "tilt" in seen, "drawing": piper_drawing(best_mouse["usb"]), "usb": best_mouse["usb"]}
    devices = sorted(groups.values(), key=lambda g: (min(KIND_ORDER[k] for k in g["kinds"]), g["defaultName"]))
    return {"controller": controller, "mouse": mouse, "devices": devices}
