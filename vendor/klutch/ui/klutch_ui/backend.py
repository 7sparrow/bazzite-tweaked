"""The bridge between the QML window and Klutch: everything QML reads (properties) and does (slots).

Every edit is written to the bindings file at once; the running remapper reloads it on save, so edits apply live.
The file is checked with the remapper's own loader before it's replaced, so the UI can never save a file the
remapper would reject. Work that isn't Qt glue lives in the other modules of this package.
"""
import importlib
import json
import os
import re
import signal
import subprocess
import sys
import threading
import time

from PyQt6.QtCore import (QFileSystemWatcher, QObject, QSettings, QStandardPaths, QTimer, QUrl, pyqtProperty, pyqtSignal,
                          pyqtSlot)

from klutch import config, konnect, paths, steam_library
from klutch.actions.double_tap import learn
from klutch.profiles import RULE_FIELDS

from . import autostart, binding_rows, gamesir, macro_recorder, remapper_status
from .device_scan import scan_devices
from .keyboard_layout import keyboard_layout
from .labels import pretty, pretty_name, typed_code
from .live_input import LiveInput
from .macro_filter import MacroFilter
from .macro_recorder import MacroRecorder
from .mice import ratbag_mappings
from .presets import find_preset, own_profiles
from .toml_writer import dump_config

try:  # window detection needs jeepney; the remapper does the detecting, the UI only checks it can
    importlib.import_module("klutch.window_watch")
    JEEPNEY_ERROR = ""
except ImportError as _err:
    JEEPNEY_ERROR = str(_err)

ASSETS = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets")
LEARNED_CACHE_SECS = 10      # learned double taps are re-read from the logs at most this often
RATBAG_POLL_SECS = 10        # mice's onboard mappings only change when set in Piper
SCAN_POLL_SECS = 1.5
STATUS_POLL_MS = 1000


def _copy(cfg):
    return json.loads(json.dumps(cfg))


class Backend(QObject):
    bindingsChanged = pyqtSignal()
    statusChanged = pyqtSignal()
    devicesChanged = pyqtSignal()
    konnectChanged = pyqtSignal()
    windowsChanged = pyqtSignal()
    autostartChanged = pyqtSignal()
    scanned = pyqtSignal(dict)  # from the scanner thread
    liveEvent = pyqtSignal(str, str, int)  # device kind, code name, value
    recordingChanged = pyqtSignal()          # a macro recording started, ended or got a press
    captureEvent = pyqtSignal(str, str, int)  # the same while waiting for a press, minus the controller's own macros

    def __init__(self, bindings_path):
        super().__init__()
        self.path = bindings_path
        # the window's own settings; Main.qml keeps its layout in the same file
        self._ui_settings = QSettings(
            QStandardPaths.writableLocation(QStandardPaths.StandardLocation.GenericConfigLocation) + "/klutch-ui.conf",
            QSettings.Format.IniFormat)
        self._tray_up = False
        self._cfg = {}
        self._bindings = []
        self._error = ""
        self._remapper_pid = 0
        self._paused = False
        self._backed_up = False
        self._editing, self._slots = "", []  # the profile being edited ("" = Global, else a profile id)
        self._learned_cache = {}
        self.watcher = QFileSystemWatcher([self.path])
        self.watcher.fileChanged.connect(self._on_file_changed)
        self.load()
        self._scan = {}
        self._active_game = ""
        self._windows, self._windows_mtime, self._windows_seen, self._applied = {}, 0, 0, {"name": "", "source": ""}
        self._detection = None
        self._konnect_games, self._konnect_maps, self._mapping_mtime = [], {}, 0
        self._steam, self._steam_sig, self._steam_layouts_mtime = [], None, None
        self.scanned.connect(self._on_scanned)
        threading.Thread(target=self._scanner, daemon=True).start()
        self._ratbag = ratbag_mappings()   # first read now (~0.2 s), so the mouse drawing is right from the start
        threading.Thread(target=self._ratbag_loop, daemon=True).start()
        self.status_timer = QTimer(interval=STATUS_POLL_MS, timeout=self._poll_status)
        self.status_timer.start()
        self._poll_status()
        self._filter = MacroFilter(self.captureEvent.emit, lambda: gamesir.pad_macros(self._cfg))
        self._filter_timer = QTimer(self)
        self._filter_timer.setSingleShot(True)
        self._filter_timer.timeout.connect(self._settle_capture)
        self.liveEvent.connect(self._filter_live)
        self._recorder = MacroRecorder(self.recordingChanged.emit)
        threading.Thread(target=LiveInput(self.liveEvent.emit, self._recorder.press).run, daemon=True).start()

    # --- bindings file --------------------------------------------------------

    def load(self):
        try:
            self._cfg = config.read(self.path)
            config.load(self.path)  # same validation as the remapper
            self._error = ""
        except (OSError, ValueError) as err:
            self._error = f"{os.path.basename(self.path)}: {err}"
        self._cfg.setdefault("bind", [])
        self._rebuild()
        self.konnectChanged.emit()  # padMap reads the profile's saved Steam layout and the extras setting

    def _on_file_changed(self, path):
        # Editors (and our own atomic save) replace the file, which drops it from the watcher.
        QTimer.singleShot(100, lambda: (self.watcher.addPath(self.path), self.load()))

    def _learned(self, trigger, kind):
        """The user's own double taps of a button, cached: it reads the press logs."""
        key, now = (trigger, kind), time.time()
        hit = self._learned_cache.get(key)
        if hit and now - hit[0] < LEARNED_CACHE_SECS:
            return hit[1]
        val = learn(trigger, kind)
        self._learned_cache[key] = (now, val)
        return val

    def _rebuild(self):
        self._bindings, self._slots = binding_rows.build(self._cfg, self._editing, self._learned)
        self.bindingsChanged.emit()
        self.devicesChanged.emit()  # device on/off and names live in the same file

    def _target(self, cfg, row):
        """(list the row's binding lives in, its index, inherited, overrides). Inherited: Global's list."""
        scope, idx, inherited, overrides = self._slots[row]
        lst = self._preset_table(cfg, scope).setdefault("bind", []) if scope else cfg["bind"]
        return lst, idx, inherited, overrides

    def _own_list(self, cfg):
        """Where new bindings go: the profile being edited (its preset is created if needed), else Global."""
        return self._preset_table(cfg, self._editing).setdefault("bind", []) if self._editing else cfg["bind"]

    def _row_of(self, scope, idx):
        return next((r for r, s in enumerate(self._slots) if s[0] == scope and s[1] == idx), -1)

    @pyqtSlot(str)
    def setEditingProfile(self, pid):
        """The profile picked in the sidebar: "" = Global, else a profile id. Binding edits go to it."""
        if pid != self._editing:
            self._editing = pid
            self._rebuild()
            self.konnectChanged.emit()  # the pad mapping shown follows the profile

    @pyqtProperty(str, notify=bindingsChanged)
    def editingProfile(self):
        return self._editing

    def _check(self, path, cfg):
        """Raise ValueError if the remapper would reject the file, as Global or with any profile switched on."""
        config.load(path)
        for p in cfg.get("preset", []):  # every profile's merged bindings must work too
            try:
                if p.get("konnect_id"):
                    config.load(path, str(p.get("name", "")))
                else:  # one of Klutch's own profiles: check it as if it were switched on
                    one = config.read(path)
                    one["active_profile"] = p.get("id")
                    with open(path + "1", "w") as f:
                        f.write(dump_config(one))
                    try:
                        config.load(path + "1")
                    finally:
                        os.unlink(path + "1")
            except ValueError as err:
                raise ValueError(f"{p.get('name', 'preset')}: {err}")

    def _save(self, cfg):
        """Validate with the remapper's own loader, then replace the file atomically. Returns an error or ""."""
        tmp = self.path + ".klutch-tmp"
        with open(tmp, "w") as f:
            f.write(dump_config(cfg))
        try:
            self._check(tmp, cfg)
        except ValueError as err:
            os.unlink(tmp)
            return str(err)
        if not self._backed_up and os.path.exists(self.path) and not os.path.exists(self.path + ".before-ui"):
            with open(self.path) as src, open(self.path + ".before-ui", "w") as dst:
                dst.write(src.read())   # the hand-written file, kept once before the UI first rewrites it
        self._backed_up = True
        os.replace(tmp, self.path)
        self._cfg = cfg
        self._error = ""
        self._rebuild()
        return ""

    @pyqtProperty("QVariantList", notify=bindingsChanged)
    def bindings(self):
        return self._bindings

    @pyqtProperty(str, notify=bindingsChanged)
    def fileError(self):
        return self._error

    @pyqtProperty("QVariantMap", notify=bindingsChanged)
    def timing(self):
        return {**{f"{k}_ms": v for k, v in config.DEFAULT_MS.items()}, **self._cfg.get("timing", {})}

    @pyqtProperty("QVariantMap", notify=bindingsChanged)
    def defaults(self):
        d = {**config.DEFAULTS, **self._cfg.get("defaults", {})}
        if not d["double_short_press"]:   # not set: what the file's global mode does
            d["double_short_press"] = "on_release" if self._cfg.get("mode") == "delayed" else "instant"
        return d

    @pyqtSlot(int, "QVariantMap", result=str)
    def updateBinding(self, index, fields):
        """Change a binding. While editing a profile, changing a Global one gives the profile its own copy."""
        cfg = _copy(self._cfg)
        lst, idx, inherited, _ = self._target(cfg, index)
        if inherited:
            b = _copy(lst[idx])
            lst = self._own_list(cfg)
            lst.append(b)
        else:
            b = lst[idx]
        for k, v in fields.items():
            if v is None or v == "":
                b.pop(k, None)
            else:
                b[k] = v
        if b.get("enabled") is True:
            b.pop("enabled")
        return self._save(cfg)

    def _fail(self, err):
        self._error = err
        self.bindingsChanged.emit()
        return -1

    @pyqtSlot("QVariantMap", result=int)
    def addBinding(self, fields):
        """A new binding, in the profile being edited. Returns its row."""
        cfg = _copy(self._cfg)
        lst = self._own_list(cfg)
        lst.append({k: v for k, v in fields.items() if v not in (None, "")})
        err = self._save(cfg)
        return self._fail(err) if err else self._row_of(self._editing, len(lst) - 1)

    @pyqtSlot(int, result=int)
    def duplicateBinding(self, index):
        """Copy a binding, switched off so it can't clash with the original. A Global binding duplicated while
        editing a profile becomes the profile's own copy, left on (same behaviour, now editable for this profile)."""
        cfg = _copy(self._cfg)
        lst, idx, inherited, _ = self._target(cfg, index)
        if inherited:
            own = self._own_list(cfg)
            own.append(_copy(lst[idx]))
            scope, new = self._editing, len(own) - 1
        else:
            lst.insert(idx + 1, dict(lst[idx], enabled=False))
            scope, new = self._slots[index][0], idx + 1
        err = self._save(cfg)
        return self._fail(err) if err else self._row_of(scope, new)

    @pyqtSlot(int, result=str)
    def removeBinding(self, index):
        """Delete a binding. While editing a profile, a Global binding (or the profile's override of one) is
        switched off for that profile only; Global keeps it."""
        cfg = _copy(self._cfg)
        lst, idx, inherited, overrides = self._target(cfg, index)
        if inherited:
            self._own_list(cfg).append(dict(_copy(lst[idx]), enabled=False))
        elif overrides:
            lst[idx]["enabled"] = False
        else:
            del lst[idx]
        return self._save(cfg)

    @pyqtSlot(int, result=str)
    def useGlobalBinding(self, index):
        """Drop a profile's override so the Global binding applies to that profile again."""
        cfg = _copy(self._cfg)
        lst, idx, inherited, overrides = self._target(cfg, index)
        if not overrides:
            return ""
        key = config.bind_key(lst[idx])
        lst[:] = [b for b in lst if config.bind_key(b) != key]
        return self._save(cfg)

    @pyqtSlot(str, str, "QVariant", result=str)
    def setGlobal(self, table, key, value):
        cfg = _copy(self._cfg)
        cfg.setdefault(table, {})[key] = value
        return self._save(cfg)

    @pyqtSlot(str, bool, str, result=str)
    def setDeviceActive(self, did, active, preset):
        """Switch a device on/off in Klutch, globally or for one profile."""
        cfg = _copy(self._cfg)
        table = self._preset_table(cfg, preset) if preset else cfg
        devs = table.setdefault("devices", {})
        off = [x for x in devs.get("disabled", []) if x.lower() != did.lower()]
        if not active:
            off.append(did)
        devs["disabled"] = off
        return self._save(cfg)

    @pyqtSlot(str, str, result=str)
    def renameDevice(self, did, name):
        cfg = _copy(self._cfg)
        names = cfg.setdefault("devices", {}).setdefault("names", {})
        if name.strip():
            names[did] = name.strip()
        else:
            names.pop(did, None)
        return self._save(cfg)

    def _preset_table(self, cfg, pid):
        """The preset for a profile id; a Steam entry's or Konnect game's is created on first use."""
        cfg.setdefault("preset", [])
        p = find_preset(cfg, pid)
        if p is not None:
            return p
        if pid.startswith("s:"):  # a Steam game/app: recognised by its window, plus its exe as a rule
            entry = next((x for x in self._steam if x["steam_id"] == pid[2:]), {"name": pid[2:], "exe_name": ""})
            p = {"steam_id": pid[2:], "name": entry["name"],
                 "steam_pad": self._pad_snapshot(self._steam_live(pid[2:]))}
            if entry.get("exe_name"):
                p["rule"] = [{"field": "process", "op": "is", "value": entry["exe_name"]}]
            cfg["preset"].append(p)
            return p
        games = gamesir.games(self._cfg) if self.konnectEnabled else []
        game = next((g for g in games if g["id"] == pid), {"name": pid})
        p = {"konnect_id": pid, "name": game["name"]}
        cfg["preset"].append(p)
        return p

    # --- GameSir Konnect (optional, read-only) --------------------------------

    @pyqtProperty("QVariantList", notify=bindingsChanged)
    def games(self):
        """Konnect's games (it does the window detection), each with its Klutch preset if there is one."""
        presets = {p.get("konnect_id"): p for p in self._cfg.get("preset", [])}
        return [{**g, "konnect": True, "hasPreset": g["id"] in presets,
                 "timing": presets.get(g["id"], {}).get("timing", {}),
                 "disabled": presets.get(g["id"], {}).get("devices", {}).get("disabled", [])}
                for g in (self._konnect_games if self.konnectEnabled else [])]

    @pyqtProperty("QVariantMap", notify=konnectChanged)
    def konnectPad(self):
        """The pad's own mapping (read-only): only while editing a Konnect game, that game's saved mapping."""
        if self._editing and not self._editing.startswith("p:"):
            return self._konnect_maps.get(self._editing, {})
        return {}

    @pyqtProperty(str, notify=konnectChanged)
    def activeGame(self):
        """The game Konnect has loaded right now (so its preset is active), or ""."""
        return self._active_game

    def _poll_konnect(self):
        game = (konnect.current_game(konnect.status_file(self._cfg)) or "") if self.konnectEnabled else ""
        if game != self._active_game:
            self._active_game = game
            self.konnectChanged.emit()
        # Konnect's game list and each game's pad mapping: picked up as soon as a mapping is saved there
        mapping = konnect.mapping_file(self._cfg) if self.konnectEnabled else ""
        try:
            m = os.path.getmtime(mapping) if mapping else None
        except OSError:
            m = None
        if m != self._mapping_mtime:
            self._mapping_mtime = m
            self._konnect_games = gamesir.games(self._cfg) if mapping else []
            self._konnect_maps = gamesir.mappings(self._cfg) if mapping else {}
            self.bindingsChanged.emit()
            self.konnectChanged.emit()

    @pyqtProperty(bool, notify=bindingsChanged)
    def konnectEnabled(self):
        """The GameSir Konnect link (Defaults page). Off: Klutch doesn't read anything from Konnect."""
        return bool(self._cfg.get("integrations", {}).get("gamesir_konnect", False))

    @pyqtSlot(str, result=str)
    def createPreset(self, pid):
        cfg = _copy(self._cfg)
        self._preset_table(cfg, pid)
        return self._save(cfg)

    @pyqtSlot(str, result=str)
    def deletePreset(self, pid):
        cfg = _copy(self._cfg)
        gone = find_preset(cfg, pid)
        cfg["preset"] = [p for p in cfg.get("preset", []) if p is not gone]
        if gone is not None and cfg.get("active_profile") and cfg["active_profile"] == gone.get("id"):
            cfg.pop("active_profile")
        return self._save(cfg)

    # --- Klutch's own profiles: switched on by hand or by window rules ---------

    @pyqtProperty("QVariantList", notify=bindingsChanged)
    def profiles(self):
        """Klutch's own profiles, as {id: "p:<id>", name, hasPreset, timing, disabled, active} (not the ignored ones)."""
        return [x for x in own_profiles(self._cfg) if not x["ignored"]]

    @pyqtProperty("QVariantList", notify=bindingsChanged)
    def profilesIgnored(self):
        """Klutch's own profiles put in the Ignored section (ignored = true): kept, but never switched on."""
        return [x for x in own_profiles(self._cfg) if x["ignored"]]

    @pyqtSlot(str, bool, result=str)
    def setProfileIgnored(self, pid, ignored):
        """Ignore one of Klutch's own profiles (Ignored section; its rules and Force On do nothing) or restore it."""
        cfg = _copy(self._cfg)
        p = find_preset(cfg, pid)
        if p is None:
            return "That profile doesn't exist anymore"
        if ignored:
            p["ignored"] = True
            if cfg.get("active_profile") == pid[2:]:
                cfg.pop("active_profile")   # an ignored profile can't stay forced on
        else:
            p.pop("ignored", None)
        return self._save(cfg)

    @pyqtProperty("QVariantList", notify=bindingsChanged)
    def allProfiles(self):
        """Every profile the sidebar can show, for lookups by id."""
        return self.games + self.steamGames + self.steamGamescope + self.steamApps + self.steamIgnored + self.profiles + self.profilesIgnored

    @pyqtProperty(str, notify=bindingsChanged)
    def activeProfile(self):
        """The profile switched on by hand ("p:<id>"), or ""."""
        act = self._cfg.get("active_profile", "")
        return "p:" + act if act and any(p["id"] == "p:" + act for p in self.profiles) else ""

    @pyqtSlot(str, result=str)
    def createProfile(self, name):
        """A new, empty profile. Returns its id ("p:<id>"), or "" if the name is empty."""
        name = name.strip()
        if not name:
            return ""
        cfg = _copy(self._cfg)
        taken = {p.get("id") for p in cfg.get("preset", [])}
        base = re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-") or "profile"
        pid, n = base, 2
        while pid in taken:
            pid, n = f"{base}-{n}", n + 1
        cfg.setdefault("preset", []).append({"id": pid, "name": name})
        err = self._save(cfg)
        if err:
            self._fail(err)
            return ""
        return "p:" + pid

    @pyqtSlot(str, str, result=str)
    def renameProfile(self, pid, name):
        cfg = _copy(self._cfg)
        p = find_preset(cfg, pid)
        if p is None or not name.strip():
            return ""
        p["name"] = name.strip()
        return self._save(cfg)

    @pyqtSlot(str, "QVariantList", result=str)
    def setProfileRules(self, pid, rules):
        """A profile's window rules: [{field: application|title|process, op: is|is_not, value}]. Empty values are
        kept (so the row stays in the UI) but match nothing."""
        cfg = _copy(self._cfg)
        p = find_preset(cfg, pid) if not pid.startswith("s:") else self._preset_table(cfg, pid)
        if p is None:
            return "That profile doesn't exist anymore"
        clean = [{"field": r.get("field", "application") if r.get("field") in RULE_FIELDS else "application",
                  "op": r.get("op", "is"), "value": str(r.get("value", ""))} for r in rules]
        if clean:
            p["rule"] = clean
        else:
            p.pop("rule", None)
        return self._save(cfg)

    @pyqtSlot(str, result=str)
    def setActiveProfile(self, pid):
        """Switch a profile on (the remapper follows at once), or all off with ""."""
        cfg = _copy(self._cfg)
        if pid.startswith("p:"):
            cfg["active_profile"] = pid[2:]
        else:
            cfg.pop("active_profile", None)
        return self._save(cfg)

    @pyqtSlot(str, str, "QVariant", result=str)
    def setPresetTiming(self, pid, key, value):
        """A profile's own timing (overrides Global); value None removes the override."""
        cfg = _copy(self._cfg)
        p = self._preset_table(cfg, pid)
        timing = p.setdefault("timing", {})
        if value is None:
            timing.pop(key, None)
        else:
            timing[key] = value
        if not timing:
            p.pop("timing")
        return self._save(cfg)

    # --- window detection (done by the remapper) -------------------------------

    @pyqtProperty("QVariantList", notify=windowsChanged)
    def recentWindows(self):
        """The last windows focused (from the remapper's window detection), newest first."""
        return self._windows.get("recent", [])

    @pyqtProperty(str, notify=windowsChanged)
    def detectionError(self):
        """Why window detection isn't working ("" = it is): jeepney missing here, or what the remapper reported."""
        if JEEPNEY_ERROR:
            return f"the Python module jeepney is missing ({JEEPNEY_ERROR}); install python3-jeepney"
        if not self._remapper_pid:
            return ""  # the remapper isn't running: the status bar says so already
        d = self._detection
        if not d or d.get("pid") != self._remapper_pid:
            return "the running remapper has no window detection (restart it)" if d is not None else ""
        return "" if d.get("ok") else d.get("error") or "not running"

    @pyqtProperty("QVariantMap", notify=windowsChanged)
    def appliedProfile(self):
        """What the remapper applies right now: {name, source: konnect|steam|window|manual|""}, worked out the
        same way."""
        return self._applied

    def _poll_windows(self):
        try:
            m = os.path.getmtime(paths.RECENT_WINDOWS)
        except OSError:
            m = None
        if m != self._windows_mtime:
            self._windows_mtime = m
            try:
                with open(paths.RECENT_WINDOWS) as f:
                    self._windows = json.load(f)
            except (OSError, ValueError):
                self._windows = {}
        try:
            with open(paths.WINDOW_DETECTION) as f:
                det = json.load(f)
        except (OSError, ValueError):
            det = {}
        if det != self._detection:
            self._detection = det
            self.windowsChanged.emit()
        try:
            dev = config.load(self.path, self._active_game or None, self._windows.get("current"))[2]
            applied = {"name": dev["preset"] or "", "source": dev["preset_source"] or ""}
        except (OSError, ValueError):
            applied = self._applied
        if applied != self._applied or m != self._windows_seen:
            self._applied, self._windows_seen = applied, m
            self.windowsChanged.emit()

    # --- Steam's library (read-only): games -> Games section, tools/apps -> Apps section --------------------------

    def _steam_settings(self):
        integ = self._cfg.get("integrations", {})
        return (bool(integ.get("steam_shortcuts", True)), bool(integ.get("steam_games", False)),
                bool(integ.get("steam_tools", False)))

    def _poll_steam(self):
        """Re-read Steam's library and layouts when their files change (cheap: steam_library caches by mtime)."""
        settings = self._steam_settings()
        try:
            entries = steam_library.library(*settings)
        except Exception as err:  # never let Steam's files break the UI
            print(f"!! reading Steam's library: {err}", file=sys.stderr)
            entries = []
        sig = (settings, tuple((x["steam_id"], x["name"], x["kind"], bool(x.get("gamescope"))) for x in entries))
        if sig != self._steam_sig:
            self._steam_sig, self._steam = sig, entries
            self.bindingsChanged.emit()
            self.konnectChanged.emit()
        m = steam_library.layouts_mtime()
        if m != self._steam_layouts_mtime:
            self._steam_layouts_mtime = m
            self._sync_steam_pads()  # Steam's layout (or the pad in use) changed: profiles follow it
            self.konnectChanged.emit()  # the selected game's paddle layout may have changed

    def _sync_steam_pads(self):
        """Take Steam's current extra-button layout into every Steam profile whose copy differs. Skipped for games
        whose layout can't be known right now (no pad plugged in, file missing), so a copy is never wiped by that.
        Returns how many profiles changed, or an error text."""
        cfg = _copy(self._cfg)
        updated = 0
        for p in cfg.get("preset", []):
            sid = str(p.get("steam_id", ""))
            lay = self._steam_live(sid) if sid else None
            if lay is None or lay.get("source") in ("nopad", "error"):
                continue
            snap = self._pad_snapshot(lay)
            if p.get("steam_pad") != snap:
                p["steam_pad"] = snap
                updated += 1
        if updated:
            err = self._save(cfg)
            if err:
                print(f"!! saving Steam's layouts into profiles: {err}", file=sys.stderr)
                return err
        return updated

    def _steam_kind(self, entry):
        """"game" or "app": the user's choice (Move to Games/Apps) wins over Klutch's guess."""
        return self._cfg.get("steam", {}).get("kind", {}).get(entry["steam_id"], entry["kind"])

    def _steam_ignored(self):
        """Steam entries put in the Ignored section: listed there only, and their preset never switches on."""
        return {str(x) for x in self._cfg.get("steam", {}).get("ignore", [])}

    def _steam_entry(self, entry):
        p = find_preset(self._cfg, "s:" + entry["steam_id"]) or {}
        return {"id": "s:" + entry["steam_id"], "name": entry["name"], "steam": True, "steamType": entry["type"],
                "exe": entry.get("exe", ""), "exeName": entry.get("exe_name", ""), "kind": self._steam_kind(entry),
                "guessedKind": entry["kind"], "hasPreset": bool(p), "timing": p.get("timing", {}),
                "disabled": p.get("devices", {}).get("disabled", []), "rules": p.get("rule", []), "active": False,
                "gamescope": bool(entry.get("gamescope"))}

    @pyqtProperty("QVariantList", notify=bindingsChanged)
    def steamGames(self):
        """Steam's games (per the Steam settings), for the Games section. Their profile switches on by itself while
        the game's window ("steam_app_<id>") has focus."""
        ign = self._steam_ignored()
        return [self._steam_entry(x) for x in self._steam if self._steam_kind(x) == "game" and x["steam_id"] not in ign
                and not x.get("gamescope")]

    @pyqtProperty("QVariantList", notify=bindingsChanged)
    def steamGamescope(self):
        """Steam games launched through gamescope-watcher (own gamescope session on tty8), for the Gamescope section.
        Their profile switches on from gamescope-watcher's focus hint (KWin can't see the game there)."""
        ign = self._steam_ignored()
        return [self._steam_entry(x) for x in self._steam if x.get("gamescope") and x["steam_id"] not in ign]

    @pyqtProperty("QVariantList", notify=bindingsChanged)
    def steamApps(self):
        """Steam entries that aren't games (tools, installers, utilities), for the Apps section."""
        ign = self._steam_ignored()
        return [self._steam_entry(x) for x in self._steam if self._steam_kind(x) != "game" and x["steam_id"] not in ign
                and not x.get("gamescope")]

    @pyqtProperty("QVariantList", notify=bindingsChanged)
    def steamIgnored(self):
        """Steam entries the user ignored, for the Ignored section at the bottom (Restore puts them back)."""
        ign = self._steam_ignored()
        return [self._steam_entry(x) for x in self._steam if x["steam_id"] in ign]

    @pyqtSlot(str, bool, result=str)
    def setSteamIgnored(self, pid, ignored):
        """Ignore a Steam entry (its preset is kept but never applied) or restore it. Kept in [steam] ignore."""
        sid = pid[2:] if pid.startswith("s:") else pid
        cfg = _copy(self._cfg)
        ign = [str(x) for x in cfg.setdefault("steam", {}).get("ignore", []) if str(x) != sid]
        if ignored:
            ign.append(sid)
        if ign:
            cfg["steam"]["ignore"] = ign
        else:
            cfg["steam"].pop("ignore", None)
        if not cfg["steam"]:
            cfg.pop("steam")
        return self._save(cfg)

    @pyqtProperty(str, constant=True)
    def steamIcon(self):
        """Steam's own app icon from the system icon theme (Klutch's own marker if it isn't installed)."""
        for size in ("48x48", "32x32", "256x256"):
            path = f"/usr/share/icons/hicolor/{size}/apps/steam.png"
            if os.path.exists(path):
                return QUrl.fromLocalFile(path).toString()
        return QUrl.fromLocalFile(os.path.join(ASSETS, "steam.svg")).toString()

    @pyqtProperty("QVariantMap", notify=bindingsChanged)
    def steamSettings(self):
        s = self._steam_settings()
        return {"shortcuts": s[0], "games": s[1], "tools": s[2]}

    @pyqtSlot(str, str, result=str)
    def setSteamKind(self, pid, kind):
        """Move a Steam entry to the Games ("game") or Apps ("app") section; kept in [steam.kind]."""
        sid = pid[2:] if pid.startswith("s:") else pid
        cfg = _copy(self._cfg)
        kinds = cfg.setdefault("steam", {}).setdefault("kind", {})
        guess = next((x["kind"] for x in self._steam if x["steam_id"] == sid), None)
        if kind == guess:
            kinds.pop(sid, None)  # back to Klutch's own guess: nothing to remember
        else:
            kinds[sid] = kind
        if not kinds:
            cfg["steam"].pop("kind")
        if not cfg["steam"]:
            cfg.pop("steam")
        return self._save(cfg)

    @pyqtProperty(bool, notify=bindingsChanged)
    def g7ExtrasShown(self):
        """Defaults > Extra Buttons: show what Steam Input does with L4/R4/L5/R5 on the drawing."""
        return bool(self._cfg.get("integrations", {}).get("g7_extra_buttons", True))

    @pyqtProperty(bool, notify=bindingsChanged)
    def hidePadFromSteam(self):
        """Defaults > Hide controller from Steam ([integrations] hide_pad_from_steam, klutch/pad_hider.py)."""
        return bool(self._cfg.get("integrations", {}).get("hide_pad_from_steam", False))

    @pyqtProperty(bool, constant=True)
    def hidePadInstalled(self):
        """Whether its system part (udev rule + helper, packaging/install-root.sh) is installed."""
        from klutch import pad_hider
        return pad_hider.installed()

    @pyqtProperty(bool, notify=autostartChanged)
    def runAtStartup(self):
        return autostart.is_enabled()

    @pyqtSlot(bool, result=str)
    def setRunAtStartup(self, enabled):
        """Turn the login entry on/off. Returns what went wrong, if anything."""
        try:
            autostart.set_enabled(enabled)
        except OSError as err:
            return f"Couldn't change the autostart entry: {err}"
        finally:
            self.autostartChanged.emit()
        return ""

    @pyqtProperty(bool, notify=autostartChanged)
    def minimizeToTray(self):
        return self._ui_settings.value("window/minimizeToTray", False, type=bool)

    @pyqtSlot(bool)
    def setMinimizeToTray(self, on):
        self._ui_settings.setValue("window/minimizeToTray", on)
        self._ui_settings.sync()
        self.autostartChanged.emit()

    def setTrayUp(self, up):
        self._tray_up = up
        self.autostartChanged.emit()

    @pyqtProperty(bool, notify=autostartChanged)
    def closeToTray(self):
        """Closing the window hides it, as long as there's an icon to bring it back with."""
        return self._tray_up and self.minimizeToTray

    def _steam_live(self, sid):
        """Steam's current layout for a Steam entry (steam_library.layout), or None."""
        entry = next((x for x in self._steam if x["steam_id"] == sid), None)
        if not entry:
            return None
        try:
            return steam_library.layout(entry)
        except Exception as err:
            return {"source": "error", "name": "", "detail": f"couldn't read Steam's layout: {err}", "buttons": {}}

    @staticmethod
    def _pad_snapshot(lay):
        """What a profile keeps of Steam's layout: {L4: {to, toCode}, LB: ...} (the buttons Steam remaps)."""
        return {k: {"to": v["to"], "toCode": v.get("toCode", "")} for k, v in sorted((lay or {}).get("buttons", {}).items())}

    @pyqtProperty("QVariantMap", notify=konnectChanged)
    def steamPad(self):
        """What Steam Input remaps in the Steam game/app being edited (read-only), on the pad games get input from.
        A profile keeps its own copy ([preset.steam_pad]), kept in step with Steam by _poll_steam; "changed" is only
        true if that save failed (the UI then offers Update). Shown: Steam's layout now, or the copy when it can't be
        known (no pad plugged in). Without a preset, Steam's current layout is shown.
        {source: "steam", detail, mapping, buttons: {L4: {to, toCode, remapped}}, changed, saved}"""
        if not self._editing.startswith("s:"):
            return {}
        sid = self._editing[2:]
        lay = self._steam_live(sid)
        if lay is None:
            return {}
        name = next((x["name"] for x in self._steam if x["steam_id"] == sid), sid)
        live = self._pad_snapshot(lay)
        preset = find_preset(self._cfg, self._editing)
        saved = (preset or {}).get("steam_pad")
        known = lay["source"] not in ("nopad", "error")
        shown = live if known or saved is None else saved
        return {"source": "steam", "kind": lay["source"], "detail": lay["detail"], "mapping": name,
                "buttons": {k: {**v, "remapped": True} for k, v in shown.items()},
                "saved": saved is not None, "changed": known and preset is not None and saved != live,
                "live": {k: v["to"] for k, v in live.items()}}

    @pyqtSlot(result=str)
    def syncSteam(self):
        """Double-click on Global: read Steam's library again now (no cache) and take Steam's current extra-button
        layout into every Steam profile. Returns a short note for the UI."""
        steam_library._cache.clear()
        self._steam_sig = None
        self._steam_layouts_mtime = steam_library.layouts_mtime()  # the sync below is the one that counts
        self._poll_steam()
        updated = self._sync_steam_pads()
        if isinstance(updated, str):
            return "Sync failed: " + updated
        self.konnectChanged.emit()
        games = sum(1 for x in self._steam if self._steam_kind(x) == "game")
        return f"Synced from Steam: {games} games, {updated} profile{'s' if updated != 1 else ''} updated"

    @pyqtSlot(str, result=str)
    def updateSteamPad(self, pid):
        """Save Steam's current extra-button layout into the profile (the Update button)."""
        if not pid.startswith("s:"):
            return ""
        cfg = _copy(self._cfg)
        p = self._preset_table(cfg, pid)
        p["steam_pad"] = self._pad_snapshot(self._steam_live(pid[2:]))
        return self._save(cfg)

    @pyqtProperty("QVariantMap", notify=konnectChanged)
    def padMap(self):
        """The pad mapping the drawings show: GameSir Konnect's (link on, editing a Konnect game) or Steam Input's
        (editing a Steam game/app). Each carries "source" ("konnect"/"steam") for its colour and logo."""
        if self._editing.startswith("s:"):
            pad = self.steamPad
            if pad and not self.g7ExtrasShown:  # Hide only hides the extra buttons
                pad = {**pad, "buttons": {k: v for k, v in pad["buttons"].items()
                                          if k not in steam_library.EXTRA_BUTTONS}}
            return pad
        k = self.konnectPad
        return {**k, "source": "konnect"} if k else {}

    # --- names ---------------------------------------------------------------

    # --- macros ---

    @pyqtSlot(str, str, int)
    def _filter_live(self, kind, code, value):
        if self._recorder.on:
            return   # these presses are the macro, not an answer to "press the key to send"
        self._filter.event(kind, code, value)
        due = self._filter.due()
        if due is None:
            self._filter_timer.stop()
        else:
            self._filter_timer.start(int(due * 1000) + 1)

    def _settle_capture(self):
        self._filter.settle()

    @pyqtSlot(result="QVariantList")
    def konnectMacros(self):
        """The macros GameSir Konnect has, the edited game's first: [{button, send, text, game, own}]."""
        sid = self._editing[2:] if self._editing.startswith("s:") else ""
        return [{**m, "text": pretty(m["send"])} for m in gamesir.macros(self._cfg, sid)]

    @pyqtProperty(bool, notify=recordingChanged)
    def recording(self):
        return self._recorder.on

    @pyqtProperty(str, notify=recordingChanged)
    def recordedText(self):
        return ", ".join(pretty(c) for c in self._recorder.codes())

    @pyqtSlot(QObject)
    def startRecording(self, owner):
        """owner: the item with the Stop button; the recording is dropped if it goes away."""
        self._filter.settle()
        self._recorder.start()
        run = self._recording_run = object()
        owner.destroyed.connect(lambda: self.stopRecording() if self._recording_run is run and self.recording else None)
        self.recordingChanged.emit()

    @pyqtSlot(result=str)
    def stopRecording(self):
        """Ends a recording; the macro's text, "" if nothing was pressed."""
        send = self._recorder.stop(time.time())
        self.recordingChanged.emit()
        return send

    @pyqtSlot(str, str, result="QVariantMap")
    def macroParts(self, send, kind):
        """A macro for the step editor: {mode, steps: [{code, name, held, pause}]}. A name that would be read back as
        another device's button (the A key in a controller's macro) is shown as its code, KEY_A."""
        def name(code):
            shown = pretty_name(code, kind)
            return shown if self.codeFor(shown, kind) == code else code
        mode, steps = macro_recorder.parse(send)
        return {"mode": mode, "steps": [{**s, "name": name(s["code"])} for s in steps]}

    @pyqtSlot(str, "QVariantList", result=str)
    def macroText(self, mode, steps):
        return macro_recorder.build(mode, steps)

    @pyqtSlot(str, str, result=str)
    def checkName(self, name, kind):
        """'' if the name is fine for that device, else what's wrong (and how to enter it instead)."""
        try:
            typed_code(name, kind)
            return ""
        except ValueError:
            return (f"'{name.strip()}' isn't a key Klutch knows. Type a key name like F, F13, Left Ctrl or "
                    f"LEFTCTRL (keys sent together: Left Ctrl + F), or use Record Input and press it.")

    @pyqtSlot(str, str, result=str)
    def codeFor(self, name, kind):
        """A typed name -> the code saved in the file ("Left Ctrl" -> "KEY_LEFTCTRL"); '' if unknown."""
        try:
            return typed_code(name, kind)
        except ValueError:
            return ""

    @pyqtProperty("QVariantList", constant=True)
    def keyboardLayout(self):
        return keyboard_layout()

    @pyqtSlot(str, result=str)
    def pretty(self, code):
        return pretty(code) if code else ""

    @pyqtSlot(str, str, result=str)
    def prettyName(self, name, kind):
        """What a stored name (e.g. "START", "KEY_M", "rightctrl") is called in the UI (e.g. "Menu", "M")."""
        return pretty_name(name, kind)

    # --- devices (scanned off the UI thread) ------------------------------------

    @pyqtProperty("QVariantMap", notify=devicesChanged)
    def controller(self):
        return self._scan.get("controller", {"model": "none", "name": "", "drawing": "xbox360", "note": ""})

    @pyqtProperty("QVariantMap", notify=devicesChanged)
    def mouse(self):
        """The detected mouse, plus what its buttons send by themselves (onboard profile, via ratbag): {index: ...}."""
        m = dict(self._scan.get("mouse", {}))
        onboard = self._ratbag.get(m.get("usb", ""), {})
        m["onboard"] = {str(k): v for k, v in onboard.get("buttons", {}).items()}
        m["onboardProfile"] = onboard.get("profile")
        m["onboardWarning"] = onboard.get("warning", "")   # Klutch couldn't tell which profile the mouse runs
        return m

    def _ratbag_loop(self):
        while True:
            time.sleep(RATBAG_POLL_SECS)
            got = ratbag_mappings()
            if got != self._ratbag:
                self._ratbag = got
                self.devicesChanged.emit()

    @pyqtProperty("QVariantList", notify=devicesChanged)
    def devices(self):
        """Physical devices Klutch can handle, one entry per device (its nodes grouped by vendor:product)."""
        names = {k.lower(): v for k, v in self._cfg.get("devices", {}).get("names", {}).items()}
        off = {x.lower() for x in self._cfg.get("devices", {}).get("disabled", [])}
        return [{**d, "name": names.get(d["id"], d["defaultName"]), "active": d["id"] not in off}
                for d in self._scan.get("devices", [])]

    def _on_scanned(self, result):
        self._scan = result
        self.devicesChanged.emit()

    def _scanner(self):
        """Rescans (slow: opens every input node) only when /dev/input or the seen-buttons file changes."""
        last = None
        seen_file = paths.SEEN_BUTTONS
        while True:
            key = (tuple(sorted(os.listdir("/dev/input"))),
                   os.path.getmtime(seen_file) if os.path.exists(seen_file) else None)
            if key != last:
                last = key
                try:
                    self.scanned.emit(scan_devices(seen_file))
                except Exception as err:  # never kill the thread over one odd device
                    print("device scan failed:", err, file=sys.stderr)
            time.sleep(SCAN_POLL_SECS)

    # --- the running remapper -------------------------------------------------

    @pyqtSlot(str, str, result="QVariantMap")
    def histogram(self, kind, metric):
        """The user's own presses from the press logs. metric: hold or gap."""
        return remapper_status.histogram(kind, metric)

    def _poll_status(self):
        self._poll_konnect()
        self._poll_steam()
        self._poll_windows()
        pid = remapper_status.remapper_pid()
        paused = remapper_status.is_paused() if pid else self._paused
        if (pid, paused) != (self._remapper_pid, self._paused):
            self._remapper_pid, self._paused = pid, paused
            self.statusChanged.emit()
            self.windowsChanged.emit()  # detectionError depends on which remapper is running

    @pyqtProperty(bool, notify=statusChanged)
    def testRunning(self):
        return bool(self._remapper_pid)

    @pyqtProperty(bool, notify=statusChanged)
    def paused(self):
        return self._paused

    @pyqtSlot()
    def togglePause(self):
        if self._remapper_pid:
            os.kill(self._remapper_pid, signal.SIGUSR1)
            QTimer.singleShot(300, self._poll_status)

    @pyqtSlot()
    def startTest(self):
        """Start the installed klutch service (packaging/install.sh)."""
        subprocess.Popen(["systemctl", "--user", "start", "klutch.service"], start_new_session=True)
        QTimer.singleShot(2000, self._poll_status)
