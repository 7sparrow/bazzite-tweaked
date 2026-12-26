"""Which games are running, and which games there are, written to $XDG_RUNTIME_DIR/klutch/games.json for other
programs (GameSir Konnect loads a game's controller preset from it). Off with [integrations] share_games = false.

A game counts as running from the first time one of its windows has focus until its process ends, so alt-tabbing out
of it changes nothing. A Steam game (shortcuts too) is recognised by the "reaper SteamLaunch AppId=<id>" process Steam
starts it under: that id is right even when the launch options pretend to be another game (SteamGameId=...), and it
also covers games inside gamescope. Klutch's own profiles count while a window that matches their rules is open.

    {"pid": Klutch's pid, "t": time,
     "running": [{"id", "name"}],              the game used last first
     "games": [{"id", "name", "source"}]}      source: "steam" (id = Steam app id) | "klutch" (id = "klutch:<profile>")

Runs on its own threads (never in the input loop). While nothing runs it only wakes up on focus changes.
"""
import json
import os
import re
import threading
import time

from . import config, paths, profiles, steam_library

POLL_SECS = 2          # how soon a closed game is noticed
LIBRARY_SECS = 30      # the game list is read again at most this often (on a focus change)
APP_ID = re.compile(rb"^AppId=(\d+)$")


def _stat(proc, pid):
    """(parent pid, start time) of a process, or None. The start time tells a reused pid apart."""
    try:
        with open(f"{proc}/{pid}/stat", "rb") as f:
            fields = f.read().rsplit(b")", 1)[1].split()
        if fields[0] in (b"Z", b"X"):
            return None
        return int(fields[1]), int(fields[19])
    except (OSError, IndexError, ValueError):
        return None


def _launch_id(proc, pid):
    """The Steam app id if this process is Steam's "reaper SteamLaunch AppId=<id> -- ...", or ""."""
    try:
        with open(f"{proc}/{pid}/cmdline", "rb") as f:
            args = f.read(4096).split(b"\0")
    except OSError:
        return ""
    if b"SteamLaunch" not in args[:3]:
        return ""
    return next((m.group(1).decode() for m in map(APP_ID.match, args[:6]) if m and m.group(1) != b"0"), "")


def steam_game_of(pid, proc="/proc"):
    """(steam id, the reaper's pid) of the Steam game a process belongs to, or ("", 0)."""
    try:
        pid = int(pid)
    except (TypeError, ValueError):
        return "", 0
    for _ in range(40):
        if pid <= 1:
            break
        sid = _launch_id(proc, pid)
        if sid:
            return sid, pid
        st = _stat(proc, pid)
        if not st:
            break
        pid = st[0]
    return "", 0


def launched_games(proc="/proc"):
    """[(steam id, reaper pid)] of every Steam game running now (once, when Klutch starts)."""
    out = []
    try:
        pids = [p for p in os.listdir(proc) if p.isdigit()]
    except OSError:
        return out
    for pid in pids:
        sid = _launch_id(proc, pid)
        if sid:
            out.append((sid, int(pid)))
    return out


class RunningGames:
    def __init__(self, config_path, file=paths.GAMES, proc="/proc", library=None, log=print):
        self.config_path, self.file, self.proc, self.log = config_path, file, proc, log
        self._library = library or self._steam_library
        self.lock = threading.RLock()
        self.wake = threading.Event()
        self.running = []       # [{"id", "name", "pid", "start"}], last used first
        self.games = []
        self.cfg = {}
        self.cfg_mtime = None
        self.library_at = 0
        self.stopped = False

    # --- what there is ---
    def _config(self):
        try:
            m = os.stat(self.config_path).st_mtime_ns
            if m != self.cfg_mtime:
                self.cfg, self.cfg_mtime = config.read(self.config_path), m
                self.library_at = 0
        except (OSError, ValueError):
            pass
        return self.cfg

    @staticmethod
    def _steam_library(cfg):
        i = cfg.get("integrations", {})
        return steam_library.library(bool(i.get("steam_shortcuts", True)), bool(i.get("steam_games", False)), False)

    def _refresh_library(self):
        cfg = self._config()
        if time.time() - self.library_at < LIBRARY_SECS:
            return False
        self.library_at = time.time()
        ignored = {str(x) for x in cfg.get("steam", {}).get("ignore", [])}
        games = [{"id": e["steam_id"], "name": e["name"].strip(), "source": "steam"} for e in self._library(cfg)
                 if e.get("kind") == "game" and e["steam_id"] not in ignored]
        games += [{"id": f"klutch:{p['id']}", "name": str(p.get("name") or p["id"]), "source": "klutch"}
                  for p in cfg.get("preset", [])
                  if p.get("id") and p.get("rule") and not p.get("steam_id") and not p.get("ignored")]
        changed = games != self.games
        self.games = games
        return changed

    def _name(self, gid):
        return next((g["name"] for g in self.games if g["id"] == gid), "")

    # --- what runs ---
    def window(self, win):
        """The focused window changed (called on the window watcher's thread)."""
        with self.lock:
            changed = self._refresh_library()
            gid, pid = steam_game_of(win.get("pid"), self.proc)
            if not gid:
                gid, pid = profiles.steam_window_id(win), win.get("pid")
            if not gid:
                rules = [p for p in self.cfg.get("preset", []) if p.get("id") and not p.get("steam_id")
                         and not p.get("ignored")]
                best = max(rules, key=lambda p: profiles.profile_score(p.get("rule", []), win), default=None)
                if best and profiles.profile_score(best.get("rule", []), win):
                    gid, pid = f"klutch:{best['id']}", win.get("pid")
            if gid:
                changed |= self._add(gid, pid, win.get("caption") or gid)
            if changed:
                self.write()
        self.wake.set()

    def _add(self, gid, pid, fallback):
        try:
            pid = int(pid)
        except (TypeError, ValueError):
            return False
        st = _stat(self.proc, pid)
        if not st:
            return False
        old = [g["id"] for g in self.running]
        entry = {"id": gid, "name": self._name(gid) or fallback, "pid": pid, "start": st[1]}
        self.running = [entry] + [g for g in self.running if g["id"] != gid]
        return [g["id"] for g in self.running] != old

    def check(self):
        """Drops games whose process ended."""
        with self.lock:
            alive = [g for g in self.running if (_stat(self.proc, g["pid"]) or (0, None))[1] == g["start"]]
            if len(alive) == len(self.running):
                return
            self.running = alive
            self.write()

    def write(self):
        data = {"pid": os.getpid(), "t": round(time.time(), 3),
                "running": [{"id": g["id"], "name": g["name"]} for g in self.running], "games": self.games}
        try:
            os.makedirs(os.path.dirname(self.file), exist_ok=True)
            with open(self.file + ".tmp", "w") as f:
                json.dump(data, f)
            os.replace(self.file + ".tmp", self.file)
        except OSError as err:
            self.log(f"!! can't write {self.file}: {err}")

    # --- threads ---
    def start(self):
        threading.Thread(target=self._loop, daemon=True, name="running-games").start()

    def _loop(self):
        with self.lock:
            self._refresh_library()
            for gid, pid in launched_games(self.proc):   # Klutch restarted while a game runs
                self._add(gid, pid, gid)
            self.write()
        while not self.stopped:
            self.wake.wait(POLL_SECS if self.running else None)
            self.wake.clear()
            if self.stopped:
                return
            time.sleep(0.05)
            self.check()

    def stop(self):
        """Klutch is quitting: without the file, readers keep what they have."""
        self.stopped = True
        self.wake.set()
        try:
            os.unlink(self.file)
        except OSError:
            pass
