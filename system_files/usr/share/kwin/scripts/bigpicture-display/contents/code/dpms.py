#!/usr/bin/env python3
"""dpms.py OUTPUT... on|off|show: turn these displays' power on or off, leaving the others alone.

kscreen-doctor --dpms only switches every output at once; KWin's org_kde_kwin_dpms protocol is
per output, so this speaks it directly over the Wayland socket (stdlib only, nothing to install).
The mode sticks after we disconnect. KWin itself wakes outputs on keyboard/mouse input.
"""
import os
import socket
import struct
import sys
import time

MODES = {"on": 0, "standby": 1, "suspend": 2, "off": 3}
NAMES = {v: k for k, v in MODES.items()}


class Wl:
    def __init__(self):
        path = os.environ.get("WAYLAND_DISPLAY", "wayland-0")
        if not path.startswith("/"):
            path = os.path.join(os.environ["XDG_RUNTIME_DIR"], path)
        self.s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.s.connect(path)
        self.next_id = 2  # 1 is wl_display
        self.buf = b""

    def new_id(self):
        i = self.next_id
        self.next_id += 1
        return i

    def send(self, obj, op, *args):
        body = b""
        for a in args:
            if isinstance(a, str):
                b = a.encode() + b"\0"
                body += struct.pack("=I", len(b)) + b + b"\0" * (-len(b) % 4)
            else:
                body += struct.pack("=I", a)
        self.s.sendall(struct.pack("=II", obj, (8 + len(body)) << 16 | op) + body)

    def recv(self):
        while len(self.buf) < 8 or len(self.buf) < (struct.unpack_from("=I", self.buf, 4)[0] >> 16):
            chunk = self.s.recv(65536)
            if not chunk:
                sys.exit("compositor closed the connection")
            self.buf += chunk
        obj, so = struct.unpack_from("=II", self.buf)
        size, op = so >> 16, so & 0xFFFF
        body, self.buf = self.buf[8:size], self.buf[size:]
        return obj, op, body

    def roundtrip(self, handle):
        cb = self.new_id()
        self.send(1, 0, cb)  # wl_display.sync
        while True:
            obj, op, body = self.recv()
            if obj == cb:
                return
            if obj == 1 and op == 0:  # wl_display.error
                sys.exit("wayland error: " + string(body, 8)[0])
            handle(obj, op, body)


def string(body, off):
    n = struct.unpack_from("=I", body, off)[0]
    return body[off + 4:off + 4 + n - 1].decode(), off + 4 + n + (-n % 4)


def main():
    if len(sys.argv) < 3 or sys.argv[-1] not in ("on", "off", "show"):
        sys.exit("usage: dpms.py OUTPUT... on|off|show")
    wants, action = sys.argv[1:-1], sys.argv[-1]
    wl = Wl()

    registry = wl.new_id()
    wl.send(1, 1, registry)  # wl_display.get_registry
    outputs, manager = {}, None  # outputs: wl_output id -> name

    def on_global(obj, op, body):
        nonlocal manager
        if obj != registry or op != 0:
            return
        name = struct.unpack_from("=I", body)[0]
        iface, off = string(body, 4)
        version = struct.unpack_from("=I", body, off)[0]
        if iface == "wl_output" and version >= 4:
            oid = wl.new_id()
            wl.send(registry, 0, name, iface, 4, oid)
            outputs[oid] = None
        elif iface == "org_kde_kwin_dpms_manager":
            manager = wl.new_id()
            wl.send(registry, 0, name, iface, 1, manager)

    wl.roundtrip(on_global)

    def on_output(obj, op, body):
        if obj in outputs and op == 4:  # wl_output.name
            outputs[obj] = string(body, 0)[0]

    wl.roundtrip(on_output)
    if manager is None:
        sys.exit("compositor has no org_kde_kwin_dpms_manager")
    failed = False
    for want in wants:
        out = next((o for o, n in outputs.items() if n == want), None)
        if out is None:
            print(f"no output {want} (have: {', '.join(n for n in outputs.values() if n)})")
            failed = True
        elif not set_mode(wl, manager, out, want, action):
            failed = True
    sys.exit(1 if failed else 0)


def set_mode(wl, manager, out, want, action):
    dpms = wl.new_id()
    wl.send(manager, 0, dpms, out)  # get(id, output)
    state = {}

    def on_dpms(obj, op, body):
        if obj == dpms and op == 0:
            state["supported"] = struct.unpack_from("=I", body)[0]
        elif obj == dpms and op == 1:
            state["mode"] = struct.unpack_from("=I", body)[0]

    wl.roundtrip(on_dpms)
    if not state.get("supported"):
        print(f"{want}: DPMS not supported")
        return False
    if action != "show":
        wl.send(dpms, 0, MODES[action])  # set(mode)
        # KWin reports the new mode once the output has actually switched, which can take a
        # moment (a modeset): keep asking for up to ~2 s before reporting what we got.
        for _ in range(10):
            wl.roundtrip(on_dpms)
            if state.get("mode") == MODES[action]:
                break
            time.sleep(0.2)
    wl.send(dpms, 1)  # release
    wl.roundtrip(lambda *a: None)
    print(f"{want}: {NAMES.get(state.get('mode'), state.get('mode'))}")
    return True


if __name__ == "__main__":
    main()
