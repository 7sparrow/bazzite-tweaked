"""Asking a Logitech mouse (HID++ 2.0) which onboard profile it's running, read-only.

ratbagd can't be trusted with this: on a G502 HERO it reported the profile at index 2 (empty, disabled) as active
while the mouse was on profile 1, because HID++ numbers profiles by memory sector starting at 1 and ratbagd took
the sector for the index. The mouse's own answer is used instead whenever it can be read. Only "get" requests are
sent (onboard mode, current profile); nothing is ever written to the mouse.
"""
import glob
import os
import select

LOGITECH = 0x046D
ONBOARD_PROFILES = 0x8100          # HID++ feature: onboard profiles
FN_GET_ONBOARD_MODE, FN_GET_CURRENT_PROFILE = 2, 4
ONBOARD_MODE = 1                   # 1 = the mouse runs its onboard profile, 2 = host mode (software drives it)
SOFTWARE_ID = 0x0A                 # marks our requests, so replies to other programs (Piper, ratbagd) are skipped
REPLY_TIMEOUT = 0.2                # s per reply


def _hidraw_nodes(vendor, product):
    """The mouse's hidraw nodes (/dev/hidrawN), any of which may speak HID++."""
    want = f"HID_ID=0003:{vendor:08X}:{product:08X}"
    nodes = []
    for uevent in sorted(glob.glob("/sys/class/hidraw/hidraw*/device/uevent")):
        try:
            with open(uevent) as f:
                if want in f.read().upper():
                    nodes.append("/dev/" + uevent.split("/")[4])
        except OSError:
            continue
    return nodes


def _call(fd, feature_index, fn, params=b""):
    """One short HID++ request; its reply's parameters, or None (no reply, or an error reply)."""
    head = (fn << 4) | SOFTWARE_ID
    os.write(fd, (bytes([0x10, 0xFF, feature_index, head]) + params).ljust(7, b"\0"))
    while True:
        ready, _, _ = select.select([fd], [], [], REPLY_TIMEOUT)
        if not ready:
            return None
        rep = os.read(fd, 64)
        if len(rep) < 4 or rep[0] not in (0x10, 0x11):
            continue
        if rep[2] == 0xFF and rep[3] == feature_index:   # error reply to this request
            return None
        if rep[2] == feature_index and rep[3] == head:
            return rep[4:]


def current_profile(usb):
    """The onboard profile index (0-based, as Piper and ratbagctl number them) the mouse is running, or None if
    it isn't a Logitech HID++ mouse, isn't in onboard mode, or can't be asked. usb: "046d:c08b"."""
    try:
        vendor, product = (int(x, 16) for x in usb.split(":"))
    except ValueError:
        return None
    if vendor != LOGITECH:
        return None
    for node in _hidraw_nodes(vendor, product):
        try:
            fd = os.open(node, os.O_RDWR | os.O_NONBLOCK)
        except OSError:
            continue
        try:
            feature = _call(fd, 0x00, 0, ONBOARD_PROFILES.to_bytes(2, "big"))   # root feature: getFeature
            if not feature or feature[0] == 0:
                continue
            mode = _call(fd, feature[0], FN_GET_ONBOARD_MODE)
            if not mode or mode[0] != ONBOARD_MODE:
                return None
            cur = _call(fd, feature[0], FN_GET_CURRENT_PROFILE)
            if cur:
                sector = int.from_bytes(cur[0:2], "big")
                return sector - 1 if sector >= 1 else None
        except OSError:
            continue
        finally:
            os.close(fd)
    return None
