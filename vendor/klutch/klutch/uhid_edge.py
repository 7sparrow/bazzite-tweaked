"""The virtual controller as a Sony DualSense Edge (uhid, USB 054C:0DF2): `[integrations] virtual_pad = "dualsense-edge"`.

Instead of the Xbox Elite 2 (uhid_pad.py), for games that read a DualSense raw (hidraw) and ignore anything an XInput
pad has beyond the standard buttons. The G7's 4 extra buttons become the Edge's own extra inputs, which Steam and
such games can bind:
    L4 (rear left,  BTN_GRIPL)  -> left back button    byte 10 bit 0x40
    R4 (rear right, BTN_GRIPR)  -> right back button   byte 10 bit 0x80
    L5 (top left,   BTN_GRIPL2) -> left Fn             byte 10 bit 0x10
    R5 (top right,  BTN_GRIPR2) -> right Fn            byte 10 bit 0x20
Only one virtual pad exists (this one replaces the Elite), so Steam lists only the Edge.

The hidraw node stays open to the user on purpose (different UHID phys than the Elite's, so the 99-zz paddles rule
leaves it alone): the back buttons only exist in the raw report; the kernel's hid-playstation doesn't map them.
Rumble: the kernel (force feedback on the evdev node) and Steam/games (hidraw) both send output report 0x02; its
motor bytes go to the real pad like the Elite's. Lightbar/LEDs/adaptive triggers are ignored.
Report layout: Linux hid-playstation (struct dualsense_input_report / dualsense_output_report) and SDL's PS5 driver.
A USB DualSense streams reports at 250 Hz; a small thread does the same (sensor timestamp keeps moving), on top of
every change Klutch writes.
Prototype: tools/dualsense-edge/edge_bridge.py (mirrored the Elite into an Edge, 2026-11-15).
"""
import os
import struct
import threading
import time

from evdev import ecodes as e

from . import paths
from .devices import OWN_PREFIX
from .uhid_pad import (UHID_CREATE2, UHID_DESTROY, UHID_GET_REPORT, UHID_GET_REPORT_REPLY, UHID_INPUT2, UHID_OUTPUT,
                       UHID_SET_REPORT, UHID_SET_REPORT_REPLY, UHID_EV_SIZE, UhidElite)

UHID_PHYS = b"klutch-dualsense-edge"    # not the Elite's marker: hidraw must stay readable (see above)
VENDOR, PRODUCT, VERSION = 0x054C, 0x0DF2, 0x0100
BUS_USB = 0x03
MAC = bytes([0x4B, 0x4C, 0x00, 0x00, 0xED, 0x6E])       # made up; "4b:4c" like the Elite's
STREAM_SECS = 0.004                                     # 250 Hz, like a USB DualSense

# feature reports: id -> payload length (without the id byte), as on a real DualSense (Edge)
FEATURES = {0x05: 40, 0x08: 47, 0x09: 19, 0x0A: 26, 0x20: 63, 0x21: 4, 0x22: 63, 0x80: 63, 0x81: 63, 0x82: 9,
            0x83: 63, 0x84: 63, 0x85: 2, 0xA0: 1, 0xE0: 63, 0xF0: 63, 0xF1: 63, 0xF2: 15, 0xF4: 63, 0xF5: 3}


def descriptor():
    d = [0x05, 0x01, 0x09, 0x05, 0xA1, 0x01,                     # Generic Desktop / Gamepad, application
         0x85, 0x01,                                             # report 1 (input, 63 bytes after the id)
         0x09, 0x30, 0x09, 0x31, 0x09, 0x32, 0x09, 0x35,         # X Y Z Rz: sticks
         0x15, 0x00, 0x26, 0xFF, 0x00, 0x75, 0x08, 0x95, 0x04, 0x81, 0x02,
         0x09, 0x33, 0x09, 0x34,                                 # Rx Ry: L2 R2 analog
         0x95, 0x02, 0x81, 0x02,
         0x06, 0x00, 0xFF, 0x09, 0x20, 0x95, 0x01, 0x81, 0x02,   # sequence byte
         0x05, 0x01, 0x09, 0x39, 0x15, 0x00, 0x25, 0x07, 0x35, 0x00, 0x46, 0x3B, 0x01, 0x65, 0x14,
         0x75, 0x04, 0x95, 0x01, 0x81, 0x42, 0x65, 0x00,         # hat, 8 = centred
         0x05, 0x09, 0x19, 0x01, 0x29, 0x0F, 0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x0F, 0x81, 0x02,
         0x06, 0x00, 0xFF, 0x09, 0x21, 0x95, 0x0D, 0x81, 0x02,   # 13 vendor bits (mute, Edge Fn/back...)
         0x06, 0x00, 0xFF, 0x09, 0x22, 0x15, 0x00, 0x26, 0xFF, 0x00, 0x75, 0x08, 0x95, 0x34, 0x81, 0x02,
         0x85, 0x02, 0x09, 0x23, 0x95, 0x2F, 0x91, 0x02]         # output report 2 (47 bytes)
    for i, (rid, n) in enumerate(FEATURES.items()):
        d += [0x85, rid, 0x09, 0x24 + i, 0x95, n, 0xB1, 0x02]
    return bytes(d + [0xC0])


REPORT_DESCRIPTOR = descriptor()


def feature(rid, mac=MAC):
    """A feature report's answer (hid-playstation reads 0x05, 0x09, 0x20 when the pad appears), or None."""
    n = FEATURES.get(rid)
    if n is None:
        return None
    r = bytearray(1 + n)
    r[0] = rid
    if rid == 0x05:      # IMU calibration: zero bias, plausible ranges (nothing may divide by zero)
        vals = [0, 0, 0, 8192, -8192, 8192, -8192, 8192, -8192, 540, 540, 8192, -8192, 8192, -8192, 8192, -8192]
        struct.pack_into("<17h", r, 1, *vals)
    elif rid == 0x09:    # pairing info: MAC (little endian) first
        r[1:7] = mac[::-1]
    elif rid == 0x20:    # firmware info
        r[1:12] = b"Nov 15 2026"
        r[12:20] = b"17:00:00"
        struct.pack_into("<HH", r, 20, 0x0003, 0x0001)
        struct.pack_into("<II", r, 24, 0x00000617, 0x0100002A)   # hardware info, firmware version
        struct.pack_into("<H", r, 44, 0x0418)                     # update version
    return bytes(r)


HAT = {(0, -1): 0, (1, -1): 1, (1, 0): 2, (1, 1): 3, (0, 1): 4, (-1, 1): 5, (-1, 0): 6, (-1, -1): 7}
# evdev pad buttons (as the real pad sends them; BTN_NORTH == BTN_X = Xbox X, left) -> (report byte, bit)
BUTTONS = {
    e.BTN_NORTH: (8, 0x10),   # X (left)    -> Square
    e.BTN_SOUTH: (8, 0x20),   # A           -> Cross
    e.BTN_EAST: (8, 0x40),    # B           -> Circle
    e.BTN_WEST: (8, 0x80),    # Y (top)     -> Triangle
    e.BTN_TL: (9, 0x01), e.BTN_TR: (9, 0x02),
    e.BTN_SELECT: (9, 0x10), e.BTN_START: (9, 0x20),   # View -> Create, Menu -> Options
    e.BTN_THUMBL: (9, 0x40), e.BTN_THUMBR: (9, 0x80),
    e.BTN_MODE: (10, 0x01),                            # Guide -> PS
    e.BTN_GRIPL2: (10, 0x10),                          # L5 -> left Fn
    e.BTN_GRIPR2: (10, 0x20),                          # R5 -> right Fn
    e.BTN_GRIPL: (10, 0x40),                           # L4 -> left back
    e.BTN_GRIPR: (10, 0x80),                           # R4 -> right back
}


class UhidEdge(UhidElite):
    """Same calls as UhidElite (and the uinput pad); caps, axis scaling and rumble are shared."""
    PRODUCT = PRODUCT
    MAC = MAC

    def __init__(self, devs, extra_keys, pads):
        self.pads = pads
        self.caps, self.absinfo = {}, {}
        self.add_caps(devs, extra_keys)
        self.lock = threading.Lock()        # the engine and the stream thread both send reports
        self.fd = os.open("/dev/uhid", os.O_RDWR | os.O_CLOEXEC)
        req = struct.pack("<128s64s64sHHIIII", f"{OWN_PREFIX} controller".encode(), UHID_PHYS,
                          b":".join(b"%02x" % b for b in self.MAC), len(REPORT_DESCRIPTOR), BUS_USB,
                          VENDOR, self.PRODUCT, VERSION, 0) + REPORT_DESCRIPTOR
        self._send(UHID_CREATE2, req)
        self.seq = 0
        self.t0 = time.monotonic()
        self.state = None
        self.rumble_ids = {}
        self.rumble_now = (0, 0)
        self.neutral()
        self.stop = threading.Event()
        self.streamer = threading.Thread(target=self._stream, name="dualsense-edge stream", daemon=True)
        self.streamer.start()

    def neutral(self):
        self.state = {"lx": 128, "ly": 128, "rx": 128, "ry": 128, "lt": 0, "rt": 0, "hat": [0, 0], "btn": set()}
        self.syn()

    def write(self, etype, code, value):
        s = self.state
        if etype == e.EV_KEY and code in BUTTONS:
            (s["btn"].add if value else s["btn"].discard)(code)
        elif etype == e.EV_ABS:
            if code == e.ABS_X: s["lx"] = self._scale(code, value, 255)
            elif code == e.ABS_Y: s["ly"] = self._scale(code, value, 255)
            elif code == e.ABS_RX: s["rx"] = self._scale(code, value, 255)
            elif code == e.ABS_RY: s["ry"] = self._scale(code, value, 255)
            elif code == e.ABS_Z: s["lt"] = self._scale(code, value, 255)
            elif code == e.ABS_RZ: s["rt"] = self._scale(code, value, 255)
            elif code == e.ABS_HAT0X: s["hat"][0] = max(-1, min(1, value))
            elif code == e.ABS_HAT0Y: s["hat"][1] = max(-1, min(1, value))
        elif etype == e.EV_SYN and code == e.SYN_REPORT:
            self.syn()

    def syn(self):
        s = self.state
        r = bytearray(64)
        r[0] = 0x01
        r[1:7] = bytes([s["lx"], s["ly"], s["rx"], s["ry"], s["lt"], s["rt"]])
        r[8] = HAT.get(tuple(s["hat"]), 8)
        if s["lt"] > 0: r[9] |= 0x04
        if s["rt"] > 0: r[9] |= 0x08
        for code in list(s["btn"]):
            i, m = BUTTONS[code]
            r[i] |= m
        struct.pack_into("<hhh", r, 22, 0, 8192, 0)                       # accel: lying flat
        r[33] = r[37] = 0x80                                                # no finger on the touchpad
        r[53] = 0x0A                                                        # battery: full-ish
        with self.lock:
            r[7] = self.seq = (self.seq + 1) & 0xFF
            struct.pack_into("<I", r, 28, int((time.monotonic() - self.t0) * 3_000_000) & 0xFFFFFFFF)
            self._send(UHID_INPUT2, struct.pack("<H", len(r)) + bytes(r))
            self.last_sent = time.monotonic()

    def _stream(self):
        while not self.stop.wait(STREAM_SECS):
            if time.monotonic() - self.last_sent >= STREAM_SECS:
                try:
                    self.syn()
                except OSError:
                    return

    def handle(self):
        """The uhid fd is readable: feature reports (answered at once) and output reports (rumble)."""
        try:
            ev = os.read(self.fd, UHID_EV_SIZE)
        except BlockingIOError:
            return
        got = time.monotonic()
        kind = struct.unpack_from("<I", ev)[0]
        if kind == UHID_OUTPUT:
            size, = struct.unpack_from("<H", ev, 4 + 4096)
            data = ev[4:4 + size]
            self._debug(f"{size:3d} {data.hex(' ')}")
            # 02 <valid_flag0> <valid_flag1> <motor_right/weak> <motor_left/strong> ... <valid_flag2 at 39>
            # rumble counts when flag0 has COMPATIBLE_VIBRATION|HAPTICS_SELECT or flag2 COMPATIBLE_VIBRATION2
            if size >= 5 and data[0] == 0x02 and (data[1] & 0x03 or (size > 39 and data[39] & 0x04)):
                self.rumble(data[4] * 100 // 255, data[3] * 100 // 255, got)
        elif kind in (2, 3, 4, 5):                      # START STOP OPEN CLOSE
            self._debug({2: "START", 3: "STOP", 4: "OPEN", 5: "CLOSE"}[kind])
        elif kind == UHID_GET_REPORT:
            rid, rnum = struct.unpack_from("<IB", ev, 4)
            data = feature(rnum, self.MAC)
            self._debug(f"GET_REPORT 0x{rnum:02x} -> {len(data) if data else 'unknown: error'}")
            with self.lock:
                if data:
                    self._send(UHID_GET_REPORT_REPLY, struct.pack("<IHH", rid, 0, len(data)) + data)
                else:
                    self._send(UHID_GET_REPORT_REPLY, struct.pack("<IHH", rid, 5, 0))
        elif kind == UHID_SET_REPORT:
            rid, rnum, rtype, size = struct.unpack_from("<IBBH", ev, 4)
            self._debug(f"SET_REPORT 0x{rnum:02x} type {rtype} size {size}: {ev[12:12 + size].hex(' ')}")
            with self.lock:
                self._send(UHID_SET_REPORT_REPLY, struct.pack("<IH", rid, 0))

    def _debug(self, msg):
        """Debug log of everything the host asks of the pad, while the flag file exists (off: one stat)."""
        if os.path.exists(paths.EDGE_OUTPUT_FLAG):
            with open(paths.EDGE_OUTPUT_FILE, "a") as f:
                f.write(f"{time.monotonic():.3f} {msg}\n")

    def close(self):
        self.stop.set()
        self.streamer.join(timeout=0.1)
        super().close()


class UhidDualSense(UhidEdge):
    """`virtual_pad = "dualsense"`: a plain DualSense (054C:0CE6), for games that know the DualSense but not the Edge.
    Same report; the extra buttons still set the Edge bits, which a plain DualSense's readers ignore."""
    PRODUCT = 0x0CE6
    MAC = bytes([0x4B, 0x4C, 0x00, 0x00, 0xD5, 0x05])
