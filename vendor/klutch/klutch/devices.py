"""Finding the user's input devices: which /dev/input nodes are keyboards, mice and controllers.

Klutch's own virtual devices are all named "klutch <kind>" (with a space) and are never grabbed.
"""
import os

import evdev
from evdev import ecodes as e

from .names import PAD_AXIS_BTNS

OWN_PREFIX = "klutch"
# LT/RT and D-pad "buttons" come from these axes (see axes.py).
TRIGGER_AXES = {e.ABS_Z: e.BTN_TL2, e.ABS_RZ: e.BTN_TR2}
HAT_AXES = {e.ABS_HAT0X: (e.BTN_DPAD_LEFT, e.BTN_DPAD_RIGHT), e.ABS_HAT0Y: (e.BTN_DPAD_UP, e.BTN_DPAD_DOWN)}


def is_own_or_virtual(d):
    """Klutch's own devices, Steam's virtual pad, and Steam's virtual keyboard ("extest fake device", which Steam
    Input types with on Wayland): none of them are the user's devices."""
    n = d.name.lower()
    return d.name.startswith(OWN_PREFIX + " ") or n.startswith("microsoft x-box 360 pad") or n.startswith("extest fake")


def is_keyboard(d, match):
    if match:
        return match in d.name
    keys = d.capabilities().get(e.EV_KEY, [])
    n = d.name.lower()
    # A controller's own keyboard interface counts as a keyboard too: the GameSir G7's dongle has one
    # ("Xbox 360 Controller for Windows Keyboard"), and xpad-g7 (g7-4+) sends the pad's Share button there as F14,
    # so grabbing it makes Share bindable (keyboard F14; no real keyboard here has F14). "xbox" used to be excluded.
    return all(k in keys for k in (e.KEY_N, e.KEY_M, e.KEY_SPACE)) and "mouse" not in n


def is_mouse(d, match):
    if match:
        return match in d.name
    caps = d.capabilities()
    if e.BTN_RIGHT in caps.get(e.EV_KEY, []) and e.REL_X in caps.get(e.EV_REL, []):
        return True
    # A gaming mouse's own keyboard interface (e.g. "<brand> Gaming Mouse Keyboard"): the keys its onboard profile
    # gives the extra buttons come from here. It counts as part of the mouse, so a binding on the mouse's F8 never
    # touches the keyboard's F8.
    n = d.name.lower()
    return "mouse" in n and n.endswith(" keyboard") and "xbox" not in n and bool(caps.get(e.EV_KEY))


def is_controller(d, match):
    if match:
        return match in d.name
    caps = d.capabilities()
    return e.BTN_SOUTH in caps.get(e.EV_KEY, []) and e.EV_ABS in caps


# Checked in this order; a device belongs to the first kind that claims it.
DETECT = {"keyboard": is_keyboard, "mouse": is_mouse, "controller": is_controller}


def kind_of(d, only=DETECT, matches=None):
    """"keyboard", "mouse", "controller" or None."""
    matches = matches or {}
    if is_own_or_virtual(d):
        return None
    return next((k for k, detect in DETECT.items() if k in only and detect(d, matches.get(k))), None)


def has_input(d, code):
    """Whether a device can produce this button: a real key/button, or an axis Klutch reads as one."""
    caps = d.capabilities()
    if code in PAD_AXIS_BTNS:
        axes = caps.get(e.EV_ABS, [])
        axes = [a[0] if isinstance(a, tuple) else a for a in axes]
        return any(code == b for a, b in TRIGGER_AXES.items() if a in axes) or \
            any(code in pair for a, pair in HAT_AXES.items() if a in axes)
    return code in caps.get(e.EV_KEY, [])


def dev_id(d):
    """Stable id for a physical device (all its nodes share it, and it survives reconnects): vendor:product."""
    return f"{d.info.vendor:04x}:{d.info.product:04x}"


def node_id(path):
    """Kernel input number behind a node ("input141"): new on every reconnect, even when the eventN is reused."""
    try:
        return os.readlink(f"/sys/class/input/{os.path.basename(path)}/device").rsplit("/", 1)[-1]
    except OSError:
        return None


class HiddenDevice:
    """What device detection needs from an input node that can't be opened because its permissions were taken
    away (made root-only by "Hide controller from Steam", see pad_hider.py): read from sysfs. Only name, ids and capabilities; nothing to read events from."""

    def __init__(self, path):
        n = os.path.basename(path)
        sys_dir = f"/sys/class/input/{n}/device"
        self.path = path

        def read(p):
            with open(os.path.join(sys_dir, p)) as f:
                return f.read().strip()
        self.name = read("name")
        self.info = evdev.device.DeviceInfo(int(read("id/bustype"), 16), int(read("id/vendor"), 16),
                                            int(read("id/product"), 16), int(read("id/version"), 16))
        self._caps = {}
        for kind, typ in (("key", e.EV_KEY), ("rel", e.EV_REL), ("abs", e.EV_ABS)):
            words = read(f"capabilities/{kind}").split()
            bits = int("".join(w.zfill(16) for w in words), 16) if words else 0
            if bits:
                self._caps[typ] = [i for i in range(bits.bit_length()) if bits >> i & 1]

    def capabilities(self, absinfo=True):
        return self._caps

    def close(self):
        pass


def open_device(path):
    """evdev.InputDevice, or a HiddenDevice for a node this user can't open (hidden); OSError otherwise."""
    try:
        return evdev.InputDevice(path)
    except PermissionError:
        return HiddenDevice(path)


def open_sources(only, matches):
    """{kind: [devices]} for every device present now, each claimed by one kind at most."""
    all_devs = []
    for p in evdev.list_devices():
        try:
            all_devs.append(evdev.InputDevice(p))
        except OSError:
            pass  # e.g. a pad hidden from Steam: the grabber's scan gets it from klutch-pad (pad_hider.py)
    claimed, sources = set(), {}
    for kind, detect in DETECT.items():
        if kind not in only:
            continue
        devs = [d for d in all_devs
                if d.path not in claimed and not is_own_or_virtual(d) and detect(d, matches.get(kind))]
        claimed.update(d.path for d in devs)
        if devs:
            sources[kind] = devs
        else:
            print(f"! no {kind} found, skipping")
    for d in all_devs:
        if d.path not in claimed:
            d.close()
    return sources


def why_not(d, only):
    """For the log: why a device wasn't taken as any kind."""
    if is_own_or_virtual(d):
        return "own/Steam device"
    caps = d.capabilities()
    keys = caps.get(e.EV_KEY, [])
    return (f"only={','.join(only)}, keys {len(keys)}, BTN_SOUTH {e.BTN_SOUTH in keys}, ABS {e.EV_ABS in caps}, "
            f"BTN_RIGHT {e.BTN_RIGHT in keys}, REL {e.EV_REL in caps}")
