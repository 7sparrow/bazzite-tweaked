"""Hide controller from Steam ([integrations] hide_pad_from_steam): Steam and games see only Klutch's virtual pad.

While Klutch has the G7 grabbed, the real pad sends Steam nothing, but Steam still lists it (often as player 1), so
games can end up reading a dead pad. With this on, the pad's gamepad nodes are made root-only as they appear
(packaging/udev/71-klutch-hide-pad.rules), before Steam can open them; reconnects included.

Klutch runs as the same user as Steam, so it can't open a hidden node either. The rule's helper (klutch-pad, root)
opens it and hands the open file to Klutch over this module's socket ($XDG_RUNTIME_DIR/klutch/pad.sock); the
grabber then uses it like any other device (grab, input, rumble). Klutch answers the helper "no" while the setting is
off, so then nothing is hidden. For a pad that's already there (Klutch starting, the setting turned on) and for
giving it back (Klutch stopping, the setting turned off) Klutch runs `sudo -n klutch-pad hide|unhide` (sudoers rule
from install-root.sh). Without the system part installed: one warning, nothing hidden, everything else as before.
"""
import array
import os
import socket
import subprocess
import threading

import evdev

from .devices import node_id

HELPER = "/usr/local/libexec/klutch-pad"
# gives the pad back a few seconds after Klutch stops, unless a new Klutch starts first (restart: no gap for Steam)
UNHIDE_LATER = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "packaging", "klutch-unhide-later")
PADS = {(0x3537, 0x10B7), (0x3537, 0x10B9)}   # GameSir G7 Pro 8K: cable, dongle (same as the helper and the rule)


def installed():
    return os.access(HELPER, os.X_OK)


def socket_path():
    run = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
    return os.path.join(run, "klutch", "pad.sock")


class FdInputDevice(evdev.InputDevice):
    """An evdev device from an already open file (the helper's), for a node Klutch can't open by path."""

    def __init__(self, path, fd):
        real_open = os.open
        try:
            # InputDevice.__init__ opens the path itself; give it the handed-over file instead. Only this one call
            # is redirected (the path is checked), so nothing else that opens files at the same moment is affected.
            def opener(p, *args, **kwargs):
                if p == path:
                    return fd
                return real_open(p, *args, **kwargs)
            evdev.device.os.open = opener
            super().__init__(path)
        finally:
            evdev.device.os.open = real_open


class PadHider:
    def __init__(self, wants, holds):
        self.wants = wants      # callback(vendor, product) -> bool: should Klutch take this pad now
        self.holds = holds      # callback(path, node_id) -> bool: Klutch already has this node open
        self.enabled = False
        self.sock = None
        self.pending = {}       # "/dev/input/eventN" -> (fd, node_id) handed over, waiting for the next scan
        self.arrived = False    # set when a node came in, so the engine scans at once
        self.warned = False

    # --- the socket ---
    def listen(self):
        # a Klutch that just stopped (restart) scheduled giving the pad back: keep it hidden instead
        subprocess.run(["systemctl", "--user", "stop", "klutch-unhide-later.timer"], capture_output=True, timeout=5)
        path = socket_path()
        try:
            os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
            try:
                os.unlink(path)
            except FileNotFoundError:
                pass
            s = socket.socket(socket.AF_UNIX, socket.SOCK_SEQPACKET | socket.SOCK_NONBLOCK | socket.SOCK_CLOEXEC)
            s.bind(path)
            os.chmod(path, 0o600)   # root (the helper) gets in anyway; nothing else of the user's needs to
            s.listen(4)
            self.sock = s
        except OSError as err:
            print(f"! hide from Steam: can't listen on {path} ({err}); the pad stays visible", flush=True)

    def fileno(self):
        return self.sock.fileno() if self.sock else None

    def handle(self):
        """The helper connected: answer whether to hide the node, and keep the open node it sent along."""
        try:
            conn, _ = self.sock.accept()
        except (BlockingIOError, OSError):
            return
        with conn:
            conn.settimeout(0.5)
            try:
                creds = conn.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12)
                if int.from_bytes(creds[4:8], "little") != 0:
                    return  # only the root helper hands out nodes
                fds = array.array("i")
                msg, anc, _, _ = conn.recvmsg(64, socket.CMSG_SPACE(fds.itemsize))
                for level, typ, data in anc:
                    if level == socket.SOL_SOCKET and typ == socket.SCM_RIGHTS:
                        fds.frombytes(data[:len(data) - len(data) % fds.itemsize])
                conn.sendall(b"yes" if self._take(msg.decode(errors="replace"), list(fds)) else b"no")
            except OSError:
                pass

    def _take(self, msg, fds):
        verb, _, node = msg.partition(" ")
        fd = fds[0] if fds else None
        for extra in fds[1:]:
            os.close(extra)
        ok = self.enabled and verb in ("ask", "offer") and node[:2] in ("ev", "js") and self._is_pad(node)
        path = f"/dev/input/{node}"
        if ok and fd is not None:
            nid = node_id(path)
            if self.holds(path, nid):
                os.close(fd)        # already ours (e.g. `hide` re-running the rule): just keep it hidden
            else:
                old = self.pending.pop(path, None)
                if old:
                    os.close(old[0])
                self.pending[path] = (fd, nid)
                self.arrived = True
                print(f"{'steam':<10} {node}: received from klutch-pad, hidden from Steam", flush=True)
        elif fd is not None:
            os.close(fd)
        return ok

    def _is_pad(self, node):
        try:
            d = f"/sys/class/input/{node}/device/id"
            with open(f"{d}/vendor") as f:
                v = int(f.read(), 16)
            with open(f"{d}/product") as f:
                p = int(f.read(), 16)
        except (OSError, ValueError):
            return False
        return (v, p) in PADS and self.wants(v, p)

    def take(self, path):
        """An InputDevice for a hidden node the helper handed over, or None."""
        fd, nid = self.pending.pop(path, (None, None))
        if fd is None:
            return None
        if nid != node_id(path):   # the pad went away (and maybe came back) since: that file is stale
            os.close(fd)
            return None
        try:
            return FdInputDevice(path, fd)
        except OSError:
            os.close(fd)
            return None

    # --- hiding / showing a pad that's already there ---
    def set_enabled(self, on):
        on = bool(on)
        if on == self.enabled:
            return
        self.enabled = on
        if on and not installed():
            if not self.warned:
                self.warned = True
                print("! hide from Steam is on, but its system part isn't installed "
                      "(sudo packaging/install-root.sh): Steam still sees the real pad", flush=True)
            return
        # udevadm is slow and the rule asks this process (answered by the main loop): run it on its own thread
        threading.Thread(target=self._run, args=("hide" if on else "unhide",), daemon=True).start()

    def _run(self, what):
        if what == "hide":
            # A pad still hidden from the Klutch before this one (restart: klutch-unhide-later was cancelled) is skipped
            # by `klutch-pad hide`, so this Klutch would never get it. `unhide` re-adds hidden nodes; with this Klutch
            # listening and wanting them, the rule keeps them hidden and hands each one over. No-op for visible nodes.
            try:
                subprocess.run(["sudo", "-n", HELPER, "unhide"], capture_output=True, text=True, timeout=30)
            except (OSError, subprocess.TimeoutExpired):
                pass
        try:
            r = subprocess.run(["sudo", "-n", HELPER, what], capture_output=True, text=True, timeout=30)
            if r.returncode:
                print(f"! hide from Steam: {what} failed: {(r.stderr or r.stdout).strip()[:200]}", flush=True)
            else:
                print(f"{'steam':<10} pad {'hidden from' if what == 'hide' else 'shown to'} Steam", flush=True)
        except (OSError, subprocess.TimeoutExpired) as err:
            print(f"! hide from Steam: {what} failed: {err}", flush=True)

    def close(self):
        """Klutch stopping: stop answering (so the helper says no), then give the pad back to Steam."""
        if self.sock:
            self.sock.close()
            self.sock = None
            try:
                os.unlink(socket_path())
            except OSError:
                pass
        for fd, _ in self.pending.values():
            os.close(fd)
        self.pending.clear()
        if self.enabled and installed():
            self.enabled = False
            try:
                r = subprocess.run([UNHIDE_LATER], capture_output=True, text=True, timeout=30)
                print(f"{'steam':<10} pad goes back to Steam in a few seconds (unless Klutch restarts)"
                      if r.returncode == 0 else f"! hide from Steam: unhide failed: {r.stderr.strip()[:200]}", flush=True)
            except (OSError, subprocess.TimeoutExpired) as err:
                print(f"! hide from Steam: {err}; unhiding now", flush=True)
                self._run("unhide")
