"""Grabbing devices and keeping up with them: plugged in, unplugged, asleep, switched off in Klutch.

A grabbed device's events no longer reach the desktop; the engine re-emits them on the kind's virtual device
(made on first use, see output.py). Devices switched off in Klutch ([devices] disabled) are left alone.
"""
import os
import time

import evdev

from . import uhid_edge, uhid_pad
from .devices import OWN_PREFIX, dev_id, kind_of, node_id, why_not
from .output import EXTRA, PadOut, covers, make_uinput
from .rumble import RumbleRelay


class Grabber:
    def __init__(self, sources, only, matches, log, pad_kind, rumble_wanted, retire_kind, on_lost):
        self.sources = sources         # kind -> [grabbed real devices]
        self.only, self.matches = only, matches
        self.log = log
        self.pad_kind = pad_kind       # "uhid" | "dualsense-edge" | "uinput": what the virtual controller is
        self.rumble_wanted = rumble_wanted
        self.retire_kind = retire_kind   # callback(kind): release whatever the bindings hold on that kind
        self.on_lost = on_lost           # callback(kind): a device of that kind went away
        self.uis = {}                  # kind -> virtual device
        self.all_uis = []              # every virtual device made, to close at the end
        self.by_fd = {}                # fd -> (device, kind), what the engine selects on
        self.grabbed = []
        self.rebuilt = set()           # kinds whose virtual device was remade (bindings hold the old one: re-apply)
        self.relay = RumbleRelay(lambda: self.sources.get("controller", []))
        # Device nodes already looked at. Opening a device can take tens of ms, and scanning runs in the input loop,
        # so only nodes that are new since the last scan get opened (opening all of them makes the mouse skip).
        self.examined = {p: None for p in evdev.list_devices()}   # path -> dev_id (None: not a device we use)
        self.seen_as = {p: node_id(p) for p in self.examined}     # path -> node_id when last scanned
        self.noted = {}                # path -> last reason logged for not grabbing it (logged once per reason)
        self.disabled = set()          # dev_ids switched off in Klutch
        self.hider = None              # pad_hider.PadHider: hidden pads' nodes come from there

    # --- the virtual controller ---
    def uhid_pad(self):
        ui = self.uis.get("controller")
        return ui.ui if ui is not None and isinstance(ui.ui, uhid_pad.UhidElite) else None

    def extra_fds(self):
        """Virtual-pad fds that need reading: uinput rumble requests, uhid output reports."""
        fds = [self.relay.ui.fd] if self.relay.ui else []
        up = self.uhid_pad()
        if up:
            fds.append(up.fd)
        return fds

    def rebuild_ui(self, kind):
        """(Re)make the kind's virtual device from all its real devices. Bindings must be re-applied after."""
        old = self.uis.get(kind)
        if old is not None:
            self.retire_kind(kind)  # release anything held on the old device first
        if kind == "controller" and self.pad_kind in UHID_PADS:
            cls = UHID_PADS[self.pad_kind]
            if old is not None and type(old.ui) is cls:
                old.ui.add_caps(self.sources[kind], EXTRA[kind])   # same pad: Steam must not see it reconnect
                return
            try:
                self.uis[kind] = PadOut(cls(self.sources[kind], EXTRA[kind],
                                            lambda: self.sources.get("controller", [])))
            except OSError as err:
                print(f"! uhid pad failed ({err.strerror}): falling back to uinput", flush=True)
                self.pad_kind = "uinput"
        if kind != "controller" or self.pad_kind not in UHID_PADS:
            rumble = kind == "controller" and self.rumble_wanted
            self.uis[kind] = make_uinput(kind, self.sources[kind], EXTRA[kind], rumble=rumble)
            if kind == "controller":
                self.uis[kind] = PadOut(self.uis[kind])
                if self.rumble_wanted:
                    self.relay.attach(self.uis[kind].ui)
        self.all_uis.append(self.uis[kind])
        if old is not None:
            self.all_uis.remove(old)
            old.close()
            print(f"{kind:<10} virtual device rebuilt to cover {len(self.sources[kind])} device(s)", flush=True)

    # --- grabbing ---
    def attach(self, kind, d):
        """Grab a device and forward it through the kind's virtual device."""
        try:
            d.grab()
        except OSError as err:
            # e.g. another remapper has it: leave it alone rather than fight or crash
            print(f"! can't grab {d.name} ({d.path}): {err.strerror}. Is another remapper using it? Skipping it.",
                  flush=True)
            d.close()
            return False
        self.grabbed.append(d)
        # Drop events queued before the grab; they've already reached the desktop.
        try:
            for _ in d.read():
                pass
        except BlockingIOError:
            pass
        self.by_fd[d.fd] = (d, kind)
        if d not in self.sources.setdefault(kind, []):
            self.sources[kind].append(d)
        # The kind's virtual device must be able to send everything every one of its real devices sends. A keyboard
        # can be several devices (modifiers on one node, letters on another); a virtual device built from just one
        # of them silently drops the others' keys.
        if kind not in self.uis or not covers(self.uis[kind], d):
            self.rebuild_ui(kind)
            self.rebuilt.add(kind)
        return True

    def attach_initial(self):
        """Grab every device found at start (except switched-off ones)."""
        for kind, devs in list(self.sources.items()):
            for d in [d for d in devs if dev_id(d) in self.disabled]:
                print(f"{kind:<10} {d.name}: switched off in Klutch, left alone", flush=True)
                self.examined[d.path] = dev_id(d)
                devs.remove(d)
                d.close()
            ok = [d for d in list(devs) if self.attach(kind, d)]
            self.sources[kind] = ok
            if ok:
                print(f"{kind:<10} grabbed: " + ", ".join(f"{d.name} ({d.path})" for d in ok), flush=True)
        self.rebuilt.clear()

    def detach(self, d, kind):
        """A device went away (unplugged, pad asleep): keep running without it."""
        self.by_fd.pop(d.fd, None)
        self.examined.pop(d.path, None)  # so it's picked up again even if it comes back on the same node
        if d in self.grabbed:
            self.grabbed.remove(d)
        if d in self.sources.get(kind, []):
            self.sources[kind].remove(d)
        self.on_lost(kind)
        if kind == "controller":
            self.relay.forget(d)
            if self.uhid_pad():
                self.uhid_pad().forget(d)
            if not self.sources.get(kind):
                self._release_pad()
        try:
            d.close()
        except OSError:
            pass
        self.log.write({"t": round(time.time(), 4), "device_lost": d.name, "kind": kind})

    def _release_pad(self):
        """The last real pad went away: let go of everything on the virtual pad. A pad powered off by holding
        its guide button disconnects mid-press, so its release never comes; the virtual pad would keep
        reporting guide held and Steam would read every later press as a guide chord."""
        e = evdev.ecodes
        out = self.uis.get("controller")
        if out is None:
            return
        for held in out.hat.values():
            held.clear()
        try:
            if hasattr(out.ui, "neutral"):          # uhid pads (Elite, DualSense Edge)
                out.ui.neutral()
                return
            caps = out.ui.capabilities(absinfo=True)   # uinput pad
            for c in caps.get(e.EV_KEY, []):
                out.write(e.EV_KEY, c, 0)
            for c, info in caps.get(e.EV_ABS, []):
                mid = info.min if c in (e.ABS_Z, e.ABS_RZ, e.ABS_GAS, e.ABS_BRAKE) else (info.min + info.max) // 2
                out.ui.write(e.EV_ABS, c, 0 if c in (e.ABS_HAT0X, e.ABS_HAT0Y) else mid)
            out.ui.syn()
        except OSError:
            pass

    def set_disabled(self, new):
        """Apply the switched-off device list: release newly switched-off devices, pick switched-on ones up again."""
        newly_on = self.disabled - set(new)
        self.disabled = set(new)
        for d, kind in list(self.by_fd.values()):
            if dev_id(d) in self.disabled:
                print(f"{kind:<10} {d.name}: switched off in Klutch, released", flush=True)
                path, did = d.path, dev_id(d)
                self.detach(d, kind)
                self.examined[path] = did
        for path in [p for p, did in self.examined.items() if did in newly_on]:
            del self.examined[path]  # switched back on: the next scan opens and grabs these again

    # --- hotplug ---
    def _note(self, path, msg):
        """Why a new node wasn't grabbed, logged once per node and reason (scan retries every 2 s)."""
        if msg.startswith(OWN_PREFIX + " "):
            return  # our own virtual devices: expected, not worth a line
        if self.noted.get(path) != msg:
            self.noted[path] = msg
            print(f"scan       {path}: {msg}", flush=True)

    def scan(self):
        """Pick up devices that appeared (a pad waking up, a replugged mouse). Returns the kinds whose bindings
        need re-applying (first device of that kind, or its virtual device was rebuilt)."""
        current = {f"/dev/input/{n}" for n in os.listdir("/dev/input") if n.startswith("event")}
        ids = {p: node_id(p) for p in current}
        # A node that went away can come back as a different device, even between two scans on the same eventN.
        for gone in [p for p in self.examined if p not in current or ids[p] != self.seen_as.get(p)]:
            del self.examined[gone]
        for gone in [p for p in self.noted if p not in current or ids[p] != self.seen_as.get(p)]:
            del self.noted[gone]
        self.seen_as = ids
        new_kinds = []
        for path in sorted(current - self.examined.keys()):
            try:
                d = evdev.InputDevice(path)
            except OSError as err:
                # hidden from Steam: klutch-pad hands the open node over (pad_hider.py)
                d = self.hider.take(path) if self.hider and isinstance(err, PermissionError) else None
                if d is None:
                    self._note(path, f"can't open yet ({err.strerror}), retrying")
                    continue
            kind = kind_of(d, self.only, self.matches)
            if kind is None or dev_id(d) in self.disabled:
                self.examined[path] = dev_id(d) if kind else None  # not ours, or switched off; don't open it again
                self._note(path, f"{d.name} [{dev_id(d)}]: " + (
                    f"{kind}, switched off in Klutch" if kind
                    else f"not ours, ignored until it reconnects ({why_not(d, self.only)})"))
                d.close()
                continue
            if d.active_keys():
                self._note(path, f"{d.name}: held {d.active_keys()}, waiting for release")
                d.close()  # something is held: grabbing now would leave it stuck down; try again next scan
                continue
            self.noted.pop(path, None)
            self.examined[path] = dev_id(d)
            first = not self.sources.get(kind)
            if not self.attach(kind, d):
                continue
            print(f"{kind:<10} grabbed: {d.name} ({d.path})", flush=True)
            self.log.write({"t": round(time.time(), 4), "device_found": d.name, "kind": kind})
            if first or kind in self.rebuilt:
                new_kinds.append(kind)
            self.rebuilt.discard(kind)
        return new_kinds

    def holds(self, path, nid):
        """Whether Klutch has this node (the same connection of it) grabbed."""
        return self.seen_as.get(path) == nid and any(d.path == path for d, _ in self.by_fd.values())

    def release_all(self):
        for d in self.grabbed:
            try:
                d.ungrab()
            except OSError:
                pass
        self.relay.reset()
        for ui in self.all_uis:
            ui.close()


def wait_until_released(sources):
    """Don't grab while something is held, or it would stick down."""
    while any(d.active_keys() for devs in sources.values() for d in devs):
        time.sleep(0.05)


# uhid virtual controllers by [integrations] virtual_pad: what each one poses as
UHID_PADS = {"uhid": uhid_pad.UhidElite, "dualsense-edge": uhid_edge.UhidEdge, "dualsense": uhid_edge.UhidDualSense}


def pad_kind_from(integrations):
    """The virtual controller to make: "uhid" (default: an Xbox Elite 2 whose rumble can't block games),
    "dualsense-edge" (a Sony DualSense Edge: the extra buttons are its back/Fn buttons), "dualsense" (a plain
    DualSense, for games that don't know the Edge) or "uinput".
    The uhid ones fall back to uinput if /dev/uhid can't be used; an unknown value means the default."""
    kind = str(integrations.get("virtual_pad", "uhid"))
    if kind not in UHID_PADS and kind != "uinput":
        print(f"! [integrations] virtual_pad = {kind!r} unknown: using \"uhid\"", flush=True)
        kind = "uhid"
    if kind in UHID_PADS and not uhid_pad.usable():
        print("! /dev/uhid not usable (udev rules from packaging/install-root.sh missing?): "
              "virtual pad falls back to uinput", flush=True)
        kind = "uinput"
    return kind

