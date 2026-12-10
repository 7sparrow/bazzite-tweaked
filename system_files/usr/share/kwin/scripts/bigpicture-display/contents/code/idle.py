#!/usr/bin/env python3
"""idle.py SLEEP_SH TV_TIMEOUT_SECONDS TV: the idle side of Big Picture mode.

- On the TV (the other displays disabled by sleep.sh): real keyboard/mouse input runs
  `sh SLEEP_SH desk`: the desk display comes back, everything on the TV moves there (the KWin script), the
  TV goes off. This watcher is done then and exits.
- The TV, while in use: powered off after TV_TIMEOUT_SECONDS without any input at all (games
  included), and back on at the next controller press. (On KWin 6.8.3 DPMS off hits every output,
  which is fine since the others are disabled.)

Why not KWin's idle signal: the controller also shows up to KWin as keyboards and mice (the G7
dongle's own keyboard/mouse interfaces, Klutch's virtual keys/mouse, Steam's "extest" device),
so a controller press counted as keyboard input. Instead, input devices are read here directly,
passively (nothing is grabbed; Steam, KWin and games still get every event), and sorted by
device name (event numbers change between boots/replugs):
  keyboard/mouse  = names containing one of KBM_NAMES (the AULA keyboard, the G502 mouse)
  controller      = every other joystick, keyboard or mouse: the G7 and its dongle's keyboard/mouse
                    interfaces, Klutch's virtual pad/keys/mouse, Steam's pad and "extest" device
Only the event *times* matter; key codes are never looked at or stored. When Klutch has grabbed the
keyboard/mouse (it normally has), their nodes are silent and Klutch's KLUTCH_KBM marker is used instead.

Cost: devices are only waited on when an instant reaction is needed (keyboard/mouse while the
displays are off, controllers while the TV is dark); otherwise they're drained once a second
just to note "there was activity". Started and stopped by sleep.sh.
"""
import errno
import fcntl
import glob
import os
import select
import struct
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
KBM_NAMES = ("AULA", "G502")  # case-insensitive substrings of real keyboard/mouse device names
RESCAN_S = 5          # look for newly connected devices this often
TICK_S = 1.0          # how often idle devices are drained
FAST_S = 0.25         # how often Klutch's marker is checked while on the TV
# Klutch grabs the real keyboard and mouse and re-sends them together with controller-bound keys, so their
# own nodes go quiet; Klutch rewrites this file with the device's name instead (klutch/engine.py). It grabs the
# G7 dongle's mouse interface as a mouse too, so the name is checked against KBM_NAMES.
KLUTCH_KBM = os.path.join(os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}", "klutch", "kbm-activity")

EV_KEY, EV_REL, EV_ABS = 1, 2, 3
EVENT = struct.Struct("llHHi")  # struct input_event on 64-bit: timeval, type, code, value
READ_SIZE = EVENT.size * 4096
STICKS, TRIGGERS, HATS = (0, 1, 3, 4), (2, 5), (16, 17)  # ABS_X/Y/RX/RY, ABS_Z/RZ, ABS_HAT0X/Y
STICK_FRACTION = 0.35   # of the half range from centre: ignores drift and resting thumbs
TRIGGER_FRACTION = 0.3


def log(*a):
    print(time.strftime("%H:%M:%S"), *a, flush=True)


def eviocgabs(code):
    return (2 << 30) | (24 << 16) | (ord("E") << 8) | (0x40 + code)  # _IOR('E', 0x40+code, input_absinfo)


def udev_props(name):
    try:
        with open(f"/run/udev/data/c13:{64 + int(name[len('event'):])}") as f:
            return {line[2:].split("=", 1)[0] for line in f if line.startswith("E:") and line.rstrip().endswith("=1")}
    except (OSError, ValueError):
        return set()


class Dev:
    def __init__(self, path, fd, kind, ranges):
        self.path, self.fd, self.kind, self.ranges = path, fd, kind, ranges

    def drain(self):
        """Read everything queued; True if it held deliberate input. None if the device is gone."""
        hit = False
        while True:
            try:
                data = os.read(self.fd, READ_SIZE)
            except BlockingIOError:
                return hit
            except OSError as e:
                if e.errno in (errno.ENODEV, errno.EIO):
                    return None
                raise
            if not data:
                return hit
            if hit:
                continue  # already know; just empty the queue
            if self.kind == "kbm":
                hit = any(t == EV_REL or (t == EV_KEY and v == 1)
                          for _, _, t, _, v in EVENT.iter_unpack(data[:len(data) - len(data) % EVENT.size]))
                continue
            for _, _, t, code, v in EVENT.iter_unpack(data[:len(data) - len(data) % EVENT.size]):
                if t == EV_KEY and v == 1 or t == EV_REL or (t == EV_ABS and code in HATS and v != 0):
                    hit = True
                elif t == EV_ABS and code in self.ranges:
                    lo, hi = self.ranges[code]
                    if code in STICKS:
                        half = (hi - lo) / 2
                        hit = abs(v - (lo + half)) > STICK_FRACTION * half
                    else:
                        hit = v - lo > TRIGGER_FRACTION * (hi - lo)
                if hit:
                    break


class Devices:
    def __init__(self):
        self.devs = {}  # fd -> Dev
        self.last_scan = -RESCAN_S

    def rescan(self, now):
        if now - self.last_scan < RESCAN_S:
            return
        self.last_scan = now
        known = {d.path for d in self.devs.values()}
        nodes = {os.path.basename(p): udev_props(os.path.basename(p)) for p in glob.glob("/dev/input/event*")}
        for name, props in nodes.items():
            path = "/dev/input/" + name
            if path in known or not props & {"ID_INPUT_JOYSTICK", "ID_INPUT_KEYBOARD", "ID_INPUT_MOUSE", "ID_INPUT_KEY"}:
                continue
            try:
                with open(f"/sys/class/input/{name}/device/name") as f:
                    label = f.read().strip()
            except OSError:
                continue
            if "ID_INPUT_JOYSTICK" not in props and any(k.lower() in label.lower() for k in KBM_NAMES):
                kind = "kbm"   # every interface of the named keyboard/mouse, media keys included
            elif props & {"ID_INPUT_JOYSTICK", "ID_INPUT_KEYBOARD", "ID_INPUT_MOUSE"}:
                kind = "pad"
            else:
                continue       # other key-only devices: power button, video bus, ...
            try:
                fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
            except OSError:
                continue  # not readable (the raw G7 node is root-only)
            ranges = {}
            for code in STICKS + TRIGGERS if kind == "pad" else ():
                buf = bytearray(24)
                try:
                    fcntl.ioctl(fd, eviocgabs(code), buf)
                except OSError:
                    continue
                lo, hi = struct.unpack_from("ii", buf, 4)
                if hi > lo:
                    ranges[code] = (lo, hi)
            self.devs[fd] = Dev(path, fd, kind, ranges)
            log(f"{'keyboard/mouse' if kind == 'kbm' else 'controller'}: {path} {label}")

    def of(self, kind):
        return [fd for fd, d in self.devs.items() if d.kind == kind]

    def drain(self, fds):
        """Drain these devices; returns the set of kinds that saw deliberate input."""
        kinds = set()
        for fd in fds:
            d = self.devs.get(fd)
            if d is None:
                continue
            r = d.drain()
            if r is None:
                os.close(fd)
                del self.devs[fd]
                log("gone:", d.path)
            elif r:
                kinds.add(d.kind)
        return kinds


def main():
    if len(sys.argv) != 4:
        sys.exit("usage: idle.py SLEEP_SH TV_TIMEOUT_SECONDS TV")
    sleep_sh, tv_timeout, tv = sys.argv[1], int(sys.argv[2]), sys.argv[3]

    def sleep_sh_run(what):
        r = subprocess.run(["sh", sleep_sh, what], capture_output=True, text=True)
        log((r.stdout + r.stderr).strip() or f"sleep: {what} (nothing to do)")

    def tv_power(state):
        r = subprocess.run([sys.executable, "-I", os.path.join(HERE, "dpms.py"), tv, state],
                           capture_output=True, text=True)
        log("tv:", (r.stdout + r.stderr).strip())

    devices = Devices()
    now = time.monotonic()
    devices.rescan(now)
    devices.drain(list(devices.devs))  # ignore whatever was queued before we started
    tv_asleep = False
    last_any = now
    next_tick = now

    def klutch_mtime():
        try:
            return os.stat(KLUTCH_KBM).st_mtime_ns
        except OSError:
            return 0

    def klutch_is_kbm():
        try:
            with open(KLUTCH_KBM) as f:
                name = f.read().strip().lower()
        except OSError:
            return False
        return any(k.lower() in name for k in KBM_NAMES)

    seen_klutch = klutch_mtime()
    log(f"watching: keyboard/mouse -> desk (until Big Picture closes); {tv} dark after {tv_timeout}s without any input")

    while True:
        # Wait only on what needs an instant reaction; everything else is drained once a tick.
        urgent = devices.of("kbm") + (devices.of("pad") if tv_asleep else [])
        wait = max(0.0, next_tick - time.monotonic())
        ready, _, _ = select.select(urgent, [], [], min(wait, FAST_S))
        now = time.monotonic()
        if now >= next_tick:
            next_tick = now + TICK_S
            devices.rescan(now)
            ready = list(devices.devs)
        kinds = devices.drain(ready)
        m = klutch_mtime()
        if m != seen_klutch:
            seen_klutch = m
            # A grabbed keyboard/mouse, or the G7 dongle's own mouse interface (a controller).
            kinds.add("kbm" if klutch_is_kbm() else "pad")
        if kinds:
            last_any = now
        if "kbm" in kinds:
            sleep_sh_run("desk")
            log("at the desk until Big Picture closes; done")
            return
        if "pad" in kinds and tv_asleep:
            tv_power("on")
            tv_asleep = False
        if not tv_asleep and now - last_any >= tv_timeout:
            tv_power("off")
            tv_asleep = True


if __name__ == "__main__":
    main()
