"""The virtual controller as a HID device (uhid), posing as an Xbox Elite Series 2 (Bluetooth, 045E:0B22).

Why not uinput: a uinput pad makes the game (or Steam) wait on every rumble upload until Klutch answers, and a lost
request froze Steam's controller thread, and all pad input with it, for 30 s. A uhid pad is a HID device instead:
the kernel's hid-microsoft driver answers rumble uploads itself and hands Klutch a one-way output report, so nothing
ever waits on Klutch.

Steam would read an Elite raw (hidraw) with its own driver, which ignores the paddles. The udev rule
99-zz-klutch-elite-paddles.rules hides the hidraw node of pads marked with UHID_PHYS, so Steam uses the evdev node,
where the 4 extra buttons are the Elite's paddles P1-P4. Report layout: SDL's SDL_hidapi_xboxone.c, 20-byte report.

Same calls as the uinput pad (write/syn/capabilities/close), so output.PadOut and every binding use it unchanged:
Klutch keeps writing evdev-style events, this turns them into Elite reports.
"""
import os
import struct
import time

import evdev
from evdev import ecodes as e

from . import paths
from .devices import OWN_PREFIX

UHID_DESTROY, UHID_START, UHID_STOP, UHID_OPEN, UHID_CLOSE, UHID_OUTPUT = 1, 2, 3, 4, 5, 6
UHID_GET_REPORT, UHID_GET_REPORT_REPLY, UHID_CREATE2, UHID_INPUT2 = 9, 10, 11, 12
UHID_SET_REPORT, UHID_SET_REPORT_REPLY = 13, 14
UHID_EV_SIZE = 4 + 4372                 # sizeof(struct uhid_event)
UHID_PHYS = b"klutch-hidraw-hidden"     # marker the paddles udev rule looks for
ELITE_VENDOR, ELITE_PRODUCT, ELITE_VERSION = 0x045E, 0x0B22, 0x0513
BUS_BLUETOOTH = 0x05

REPORT_DESCRIPTOR = bytes([
    0x05, 0x01, 0x09, 0x05, 0xA1, 0x01, 0x85, 0x01,
    0x09, 0x01, 0xA1, 0x00, 0x09, 0x30, 0x09, 0x31, 0x15, 0x00, 0x27, 0xFF, 0xFF, 0x00, 0x00,
    0x75, 0x10, 0x95, 0x02, 0x81, 0x02, 0xC0,                                   # left stick 16 bit
    0x09, 0x01, 0xA1, 0x00, 0x09, 0x32, 0x09, 0x35, 0x15, 0x00, 0x27, 0xFF, 0xFF, 0x00, 0x00,
    0x75, 0x10, 0x95, 0x02, 0x81, 0x02, 0xC0,                                   # right stick 16 bit
    0x05, 0x02, 0x09, 0xC5, 0x15, 0x00, 0x26, 0xFF, 0x03, 0x95, 0x01, 0x75, 0x0A, 0x81, 0x02,
    0x15, 0x00, 0x25, 0x00, 0x75, 0x06, 0x95, 0x01, 0x81, 0x03,                 # LT (Brake) 10 bit
    0x05, 0x02, 0x09, 0xC4, 0x15, 0x00, 0x26, 0xFF, 0x03, 0x95, 0x01, 0x75, 0x0A, 0x81, 0x02,
    0x15, 0x00, 0x25, 0x00, 0x75, 0x06, 0x95, 0x01, 0x81, 0x03,                 # RT (Accelerator) 10 bit
    0x05, 0x01, 0x09, 0x39, 0x15, 0x01, 0x25, 0x08, 0x35, 0x00, 0x46, 0x3B, 0x01, 0x66, 0x14, 0x00,
    0x75, 0x04, 0x95, 0x01, 0x81, 0x42,
    0x75, 0x04, 0x95, 0x01, 0x15, 0x00, 0x25, 0x00, 0x35, 0x00, 0x45, 0x00, 0x65, 0x00, 0x81, 0x03,  # hat
    0x05, 0x09, 0x19, 0x01, 0x29, 0x0F, 0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x0F, 0x81, 0x02,
    0x75, 0x01, 0x95, 0x01, 0x15, 0x00, 0x25, 0x00, 0x81, 0x03,                 # 15 buttons
    0x05, 0x0C, 0x0A, 0xB2, 0x00, 0x15, 0x00, 0x25, 0x01, 0x95, 0x01, 0x75, 0x01, 0x81, 0x02,
    0x15, 0x00, 0x25, 0x00, 0x75, 0x07, 0x95, 0x01, 0x81, 0x03,                 # Share
    0x06, 0x00, 0xFF, 0x09, 0x01, 0x15, 0x00, 0x26, 0xFF, 0x00, 0x75, 0x08, 0x95, 0x02, 0x81, 0x02,
    0x05, 0x09, 0x19, 0x15, 0x29, 0x18, 0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x04, 0x81, 0x02,
    0x75, 0x04, 0x95, 0x01, 0x81, 0x03,                                         # paddles: buttons 21-24
    0x85, 0x03, 0x09, 0x02, 0x15, 0x00, 0x26, 0xFF, 0x00, 0x75, 0x08, 0x95, 0x08, 0x91, 0x02,  # rumble out
    0xC0,
])
# evdev pad buttons (BTN_NORTH == BTN_X, BTN_WEST == BTN_Y) -> (report byte, bit)
BUTTONS = {
    e.BTN_SOUTH: (14, 0x01), e.BTN_EAST: (14, 0x02), e.BTN_NORTH: (14, 0x08), e.BTN_WEST: (14, 0x10),
    e.BTN_TL: (14, 0x40), e.BTN_TR: (14, 0x80),
    e.BTN_SELECT: (15, 0x04), e.BTN_START: (15, 0x08), e.BTN_MODE: (15, 0x10),
    e.BTN_THUMBL: (15, 0x20), e.BTN_THUMBR: (15, 0x40),
    # Steam draws the paddles as a left column P2 over P4 and a right column P1 over P3; each extra button goes to
    # the paddle drawn where it sits on the pad:
    e.BTN_GRIPR2: (19, 0x01),   # top-right extra   (R5) -> P1
    e.BTN_GRIPR: (19, 0x02),    # rear-right paddle (R4) -> P3
    e.BTN_GRIPL2: (19, 0x04),   # top-left extra    (L5) -> P2
    e.BTN_GRIPL: (19, 0x08),    # rear-left paddle  (L4) -> P4
}
# The Elite's paddles as the kernel reports them on the virtual pad -> the extra buttons they came from.
PADDLE_SOURCE = {e.BTN_TRIGGER_HAPPY5: e.BTN_GRIPR2, e.BTN_TRIGGER_HAPPY6: e.BTN_GRIPR,
                 e.BTN_TRIGGER_HAPPY7: e.BTN_GRIPL2, e.BTN_TRIGGER_HAPPY8: e.BTN_GRIPL}
HAT = {(0, -1): 1, (1, -1): 2, (1, 0): 3, (1, 1): 4, (0, 1): 5, (-1, 1): 6, (-1, 0): 7, (-1, -1): 8}


def usable():
    """Whether this user can create uhid devices (needs udev rule 70-klutch-uhid.rules)."""
    return os.access("/dev/uhid", os.R_OK | os.W_OK)


class UhidElite:
    def __init__(self, devs, extra_keys, pads):
        self.pads = pads                    # callable: the grabbed controllers (rumble goes to them)
        self.caps, self.absinfo = {}, {}
        self.add_caps(devs, extra_keys)
        self.fd = os.open("/dev/uhid", os.O_RDWR | os.O_CLOEXEC)
        req = struct.pack("<128s64s64sHHIIII", f"{OWN_PREFIX} controller".encode(), UHID_PHYS,
                          b"4b:4c:00:00:00:04", len(REPORT_DESCRIPTOR), BUS_BLUETOOTH,
                          ELITE_VENDOR, ELITE_PRODUCT, ELITE_VERSION, 0) + REPORT_DESCRIPTOR
        self._send(UHID_CREATE2, req)
        self.state = None
        self.neutral()
        self.rumble_ids = {}                # id(pad) -> effect id on that pad
        self.rumble_now = (0, 0)

    def add_caps(self, devs, extra_keys=()):
        """What the real pads can send, so the engine never needs to rebuild the pad (Steam would see it
        reconnect). Only the fields in BUTTONS and the axes reach the report."""
        for d in devs:
            for t, codes in d.capabilities(absinfo=True).items():
                if t in (e.EV_SYN, e.EV_FF):
                    continue
                for c in codes:
                    if isinstance(c, tuple):
                        self.absinfo[c[0]] = c[1]
                        c = c[0]
                    self.caps.setdefault(t, set()).add(c)
        self.caps.setdefault(e.EV_KEY, set()).update(extra_keys)

    def capabilities(self, absinfo=True, verbose=False):
        return {t: sorted((c, self.absinfo[c]) if t == e.EV_ABS and absinfo and c in self.absinfo else c
                          for c in codes) for t, codes in self.caps.items()}

    def _send(self, kind, payload):
        os.write(self.fd, (struct.pack("<I", kind) + payload).ljust(UHID_EV_SIZE, b"\0"))

    def neutral(self):
        self.state = {"lx": 0x8000, "ly": 0x8000, "rx": 0x8000, "ry": 0x8000, "lt": 0, "rt": 0,
                      "hat": [0, 0], "btn": set()}
        self.syn()

    def _scale(self, code, value, top):
        """An axis value from the real pad's range to 0..top."""
        info = self.absinfo.get(code)
        lo, hi = (info.min, info.max) if info else (-32768, 32767)
        if hi <= lo:
            return 0
        return max(0, min(top, (value - lo) * top // (hi - lo)))

    def write(self, etype, code, value):
        s = self.state
        if etype == e.EV_KEY and code in BUTTONS:
            (s["btn"].add if value else s["btn"].discard)(code)
        elif etype == e.EV_ABS:
            if code == e.ABS_X: s["lx"] = self._scale(code, value, 0xFFFF)
            elif code == e.ABS_Y: s["ly"] = self._scale(code, value, 0xFFFF)
            elif code == e.ABS_RX: s["rx"] = self._scale(code, value, 0xFFFF)
            elif code == e.ABS_RY: s["ry"] = self._scale(code, value, 0xFFFF)
            elif code == e.ABS_Z: s["lt"] = self._scale(code, value, 1023)
            elif code == e.ABS_RZ: s["rt"] = self._scale(code, value, 1023)
            elif code == e.ABS_HAT0X: s["hat"][0] = max(-1, min(1, value))
            elif code == e.ABS_HAT0Y: s["hat"][1] = max(-1, min(1, value))
        elif etype == e.EV_SYN and code == e.SYN_REPORT:
            self.syn()

    def write_event(self, ev):
        self.write(ev.type, ev.code, ev.value)

    def syn(self):
        s = self.state
        r = bytearray(20)
        r[0] = 0x01
        struct.pack_into("<HHHHHH", r, 1, s["lx"], s["ly"], s["rx"], s["ry"], s["lt"], s["rt"])
        r[13] = HAT.get(tuple(s["hat"]), 0)
        for code in s["btn"]:
            i, m = BUTTONS[code]
            r[i] |= m
        self._send(UHID_INPUT2, struct.pack("<H", len(r)) + bytes(r))

    def handle(self):
        """The uhid fd is readable. Only GET/SET_REPORT expect an answer (none are used; answered at once)."""
        try:
            ev = os.read(self.fd, UHID_EV_SIZE)
        except BlockingIOError:
            return
        got = time.monotonic()
        kind = struct.unpack_from("<I", ev)[0]
        if kind == UHID_OUTPUT:
            size, = struct.unpack_from("<H", ev, 4 + 4096)
            data = ev[4:4 + size]
            # 03 <enable> <lt> <rt> <strong/left> <weak/right> <duration> <delay> <loops>, magnitudes 0..100
            if size >= 6 and data[0] == 0x03:
                self.rumble(min(100, data[4]), min(100, data[5]), got)
        elif kind == UHID_GET_REPORT:
            rid, = struct.unpack_from("<I", ev, 4)
            self._send(UHID_GET_REPORT_REPLY, struct.pack("<IHH", rid, 5, 0))
        elif kind == UHID_SET_REPORT:
            rid, = struct.unpack_from("<I", ev, 4)
            self._send(UHID_SET_REPORT_REPLY, struct.pack("<IH", rid, 0))

    def rumble(self, left, right, got=None):
        """0..100 per motor onto every grabbed pad (the pad driver's own force feedback: in-kernel, never waits)."""
        self.rumble_now = (left, right)
        for d in self.pads():
            if e.EV_FF not in d.capabilities():
                continue
            rid = self.rumble_ids.get(id(d), -1)
            try:
                if left == right == 0:
                    if rid >= 0:
                        d.write(e.EV_FF, rid, 0)
                    continue
                eff = evdev.ff.Effect(e.FF_RUMBLE, rid, 0, evdev.ff.Trigger(0, 0), evdev.ff.Replay(0xFFFF, 0),
                                      evdev.ff.EffectType(ff_rumble_effect=evdev.ff.Rumble(
                                          strong_magnitude=left * 655, weak_magnitude=right * 655)))
                self.rumble_ids[id(d)] = d.upload_effect(eff)
                d.write(e.EV_FF, self.rumble_ids[id(d)], 1)
            except OSError as err:
                print(f"{'rumble':<10} {d.name}: {err.strerror}", flush=True)
        # Opt-in latency record (tools/rumble-latency): while the flag file exists, one line per rumble message:
        # time read from uhid, time handed to the pad(s), strengths. Off, it costs one stat() per message.
        if got is not None and os.path.exists(paths.RUMBLE_TIMING_FLAG):
            with open(paths.RUMBLE_TIMING_FILE, "a") as f:
                f.write(f"{got:.6f}\t{time.monotonic():.6f}\t{left}\t{right}\n")

    def forget(self, d):
        """A pad went away: its effect id means nothing on whatever comes back."""
        self.rumble_ids.pop(id(d), None)

    def close(self):
        self.rumble(0, 0)
        for d in self.pads():
            rid = self.rumble_ids.pop(id(d), None)
            if rid is not None:
                try:
                    d.erase_effect(rid)
                except OSError:
                    pass
        try:
            self._send(UHID_DESTROY, b"")
            os.close(self.fd)
        except OSError:
            pass
