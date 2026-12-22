#!/usr/bin/python3 -s
"""KWin BFI's window: edits ~/.config/kwin-bfi.conf, which the patched KWin re-reads while a game runs.

    main.py [--game=<Steam app id>]          start it on that game's page
    main.py --screenshot=out.png [--scroll=N] render once and quit (QT_QPA_PLATFORM=offscreen), to check the layout
KWIN_BFI_CONFIG = another settings file, for trying things out.
KWIN_BFI_UI_CONFIG = another file for the window's own preferences (default ~/.config/kwin-bfi-settings.conf).
"""
import glob
import json
import math
import os
import re
import struct
import sys
import time

HERE = os.path.dirname(os.path.realpath(__file__))
sys.path.insert(0, HERE)
os.environ.setdefault("QT_QUICK_CONTROLS_STYLE", "org.kde.desktop")
from PyQt6 import sip  # noqa: E402
from PyQt6.QtCore import QFileSystemWatcher, QObject, QProcess, QProcessEnvironment, QSettings, QTimer, QUrl, pyqtProperty, pyqtSignal, pyqtSlot  # noqa: E402
from PyQt6.QtGui import QGuiApplication, QIcon  # noqa: E402
from PyQt6.QtQml import QQmlApplicationEngine  # noqa: E402
from PyQt6.QtWidgets import QApplication  # noqa: E402

import conf  # noqa: E402

INSTALL = os.path.expanduser("~/.local/lib/kwin-bfi")
SYSTEM = "/usr/share/kwin-bfi"  # an image whose own KWin has BFI: features + the marker kwin-has-bfi
RUN = os.environ.get("XDG_RUNTIME_DIR", "/tmp")
# 12-18 (user): per-game starting values, written when a game is added and used by its reset (never global keys)
GAME_DEFAULTS = {"gamma": "0.95"}
MODE_KEYS = {"fps", "strobe_hz", "multiplier", "enabled", "output"}  # these can switch the display mode: black for a moment
STEAM = os.path.expanduser("~/.local/share/Steam")


def edid_min_hz(connector):
    """the lowest refresh rate in the screen's EDID range limits (KWin's BFI refuses modes below it), 0 = unknown"""
    for path in glob.glob(f"/sys/class/drm/card*-{connector}/edid"):
        try:
            with open(path, "rb") as f:
                d = f.read(128)
        except OSError:
            continue
        for i in range(54, 126, 18):
            b = d[i:i + 18]
            if len(b) == 18 and b[:3] == b"\0\0\0" and b[3] == 0xFD:
                return b[5] + (255 if b[4] & 1 else 0)
    return 0


def steam_games():
    """{app id: name} of what's installed, without Proton and the runtimes"""
    folders = {STEAM}
    try:
        with open(f"{STEAM}/steamapps/libraryfolders.vdf", encoding="utf-8") as f:
            folders |= set(re.findall(r'"path"\s+"([^"]+)"', f.read()))
    except OSError:
        pass
    found = {}
    for folder in folders:
        for file in glob.glob(f"{glob.escape(folder)}/steamapps/appmanifest_*.acf"):
            try:
                with open(file, encoding="utf-8") as f:
                    text = f.read()
            except OSError:
                continue
            app, name = re.search(r'"appid"\s+"(\d+)"', text), re.search(r'"name"\s+"([^"]*)"', text)
            if app and name and not re.match(r"Proton|Steam Linux Runtime|Legacy Steam Runtime|Steamworks Common|Lossless Scaling$", name[1]):
                found[app[1]] = name[1]
    found |= steam_shortcuts()
    return found


def _binary_vdf(data, i=0):
    """Steam's binary key/value format (shortcuts.vdf): 0 = section, 1 = text, 2 = 32 bit number, 8 = end"""
    out = {}
    while i < len(data):
        kind = data[i]
        i += 1
        if kind == 8:
            return out, i
        end = data.index(b"\0", i)
        key = data[i:end].decode(errors="replace")
        i = end + 1
        if kind == 0:
            value, i = _binary_vdf(data, i)
        elif kind == 1:
            end = data.index(b"\0", i)
            value = data[i:end].decode(errors="replace")
            i = end + 1
        elif kind == 2:
            value = struct.unpack_from("<I", data, i)[0]
            i += 4
        else:
            raise ValueError(f"unknown type {kind}")
        out[key] = value
    return out, i


NON_STEAM = " (non-Steam)"
SHORTCUTS = set()  # app ids of the non-Steam games, marked in the list for adding


def steam_shortcuts():
    """{app id: name} of the non-Steam games added to Steam (Proton or native). Their id is the one Steam
    starts them with (reaper AppId=), which KWin and the limiter look for"""
    found = {}
    for file in glob.glob(f"{glob.escape(STEAM)}/userdata/*/config/shortcuts.vdf"):
        try:
            with open(file, "rb") as f:
                data, _ = _binary_vdf(f.read())
        except (OSError, ValueError, IndexError, struct.error):
            continue
        for entry in data.get("shortcuts", {}).values():
            if not isinstance(entry, dict):
                continue
            entry = {k.lower(): v for k, v in entry.items()}
            app, name = entry.get("appid"), str(entry.get("appname", "")).strip()
            if isinstance(app, int) and app:
                found[str(app)] = name or "Non-Steam game"
                SHORTCUTS.add(str(app))
    return found


def running_games(added=()):
    """app ids of the processes started with the kwin-bfi launcher, and of the added games Steam has running
    (its "reaper SteamLaunch AppId=<id>" process, also for non-Steam games)"""
    found = set()
    for entry in os.scandir("/proc"):
        if not entry.name.isdigit():
            continue
        try:
            with open(f"/proc/{entry.name}/environ", "rb") as f:
                variables = f.read().split(b"\0")
        except OSError:
            continue
        if b"KWIN_BFI_LIMIT=1" in variables:
            found |= {v[11:].decode(errors="replace") for v in variables if v.startswith(b"SteamAppId=")}
        try:
            with open(f"/proc/{entry.name}/cmdline", "rb") as f:
                args = f.read().split(b"\0")
        except OSError:
            continue
        if b"SteamLaunch" in args:
            rest = args[args.index(b"SteamLaunch"):]
            rest = rest[:rest.index(b"--")] if b"--" in rest else rest
            found |= {a[6:].decode() for a in rest if a.startswith(b"AppId=") and a[6:].isdigit() and a[6:].decode() in added}
    return found


class Backend(QObject):
    changed = pyqtSignal()        # any setting
    gamesChanged = pyqtSignal()
    statusChanged = pyqtSignal()
    screensChanged = pyqtSignal()
    autoApplyChanged = pyqtSignal()
    failed = pyqtSignal(str)

    def __init__(self):
        super().__init__()
        self._revision = 0
        self._pending = {}  # (app, key) -> value or None, not in the file yet
        self._running, self._status, self._screens = set(), {}, []
        self._installed = steam_games()
        # the window's own preferences: not for KWin, so not in kwin-bfi.conf
        self._prefs = QSettings(os.environ.get("KWIN_BFI_UI_CONFIG") or os.path.expanduser("~/.config/kwin-bfi-settings.conf"), QSettings.Format.IniFormat)
        self._features = {}
        try:
            path = f"{INSTALL}/features" if os.path.exists(f"{INSTALL}/features") else f"{SYSTEM}/features"
            with open(path, encoding="utf-8") as f:
                self._features = dict(line.strip().split("=", 1) for line in f if "=" in line)
        except OSError:
            pass
        self._save = QTimer(self, singleShot=True)
        self._save.timeout.connect(self.flush)
        self._watch = QFileSystemWatcher(self)
        self._watch.fileChanged.connect(self._file_changed)
        self._watch.directoryChanged.connect(self._file_changed)
        self._text = None
        self._load()
        self._poll = QTimer(self, interval=2500)
        self._poll.timeout.connect(self.refresh)
        self._poll.start()
        self._kscreen = QProcess(self)
        env = QProcessEnvironment.systemEnvironment()
        env.remove("QT_QPA_PLATFORM")  # a screenshot run is offscreen, this has to ask the real desktop
        self._kscreen.setProcessEnvironment(env)
        self._kscreen.finished.connect(self._read_screens)
        self.readScreens()
        self.refresh()

    # --- settings ---
    def _load(self):
        p = conf.path()
        self._watch.addPaths([x for x in (p, os.path.dirname(p)) if os.path.exists(x) and x not in self._watch.files() + self._watch.directories()])
        c = conf.Conf.load()
        if c.lines != self._text:
            self._text = c.lines
            self._values, self._games = c.values(), c.games()
            self._bump()
            self.gamesChanged.emit()

    def _file_changed(self, _):
        QTimer.singleShot(50, self._load)

    def _bump(self):
        self._revision += 1
        self.changed.emit()

    @pyqtProperty(int, notify=changed)
    def revision(self):
        return self._revision

    def _own(self, app, key):
        return self._pending[(app, key)] if (app, key) in self._pending else self._values.get((app, key))

    @pyqtSlot(str, str, result=str)
    def value(self, app, key):
        own = self._own(app, key) if app else None
        own = own if own is not None else self._own("", key)
        return own if own is not None else conf.DEFAULTS[key]

    @pyqtSlot(str, str, result=bool)
    def isOwn(self, app, key):
        own = self._own(app, key) if app else None
        if own is not None and key in GAME_DEFAULTS and float(own) == float(GAME_DEFAULTS[key]):
            return False  # at the game's starting value: nothing to undo
        return own is not None

    def _change(self, app, key, value):
        if self._own(app, key) == value:
            return
        self._pending[(app, key)] = value
        if any(k in MODE_KEYS for _, k in self._pending):
            self._save.start(900)  # wait for the last click
        elif not self._save.isActive():
            self._save.start(150)
        self._bump()

    @pyqtSlot(str, str, str)
    def set(self, app, key, value):
        if key in conf.DEFAULTS and not re.search(r"[\r\n#=]", value) and (not app or app.isdigit()):
            self._change(app, key, value)
            if key == "dark_level":
                self._load_calibration(app)

    @pyqtSlot(str, str)
    def reset(self, app, key):
        if app:
            self._change(app, key, GAME_DEFAULTS.get(key))
            if key == "dark_level":
                self._load_calibration(app)

    # --- the panel's colours depend on the dark floor: each measured floor has its own curve + colour table (they belong together) ---
    def _calibration(self, app):
        """(floor, curve, table) measured nearest to the dark level in use, or None"""
        found = conf.calibrations()
        try:
            level = float(self.value(app, "dark_level"))
        except ValueError:
            return None
        if not found:
            return None
        floor = min(found, key=lambda f: (abs(f - level), f))
        return (floor, *found[floor])

    def _load_calibration(self, app):
        c = self._calibration(app)
        if not c:
            return
        # the R/G/B trims stay on top
        chans = [[float(x) for x in ch.split(",")] for ch in c[1].split("/")]
        trims = self._trims(app)
        curve = c[1] if trims == [1.0] * 3 else "/".join(",".join(f"{g * t:.4f}" for g in ch) for ch, t in zip(chans, trims))
        self._change(app, "lit_curve", curve)
        self._change(app, "lut", c[2])

    @pyqtSlot(str, result=str)
    def calibratedFloor(self, app):
        """the measured dark floor nearest to the one in use, in percent; empty = no calibrations"""
        c = self._calibration(app) if self.revision >= 0 else None
        return f"{c[0] * 100:g}" if c else ""

    @pyqtSlot(str)
    def resetAll(self, app):
        for a, key in list(self._values) + list(self._pending):
            if app and a == app:
                self._change(app, key, GAME_DEFAULTS.get(key))
        for key, v in GAME_DEFAULTS.items():
            if app:
                self._change(app, key, v)

    # --- R/G/B trim: one factor per channel on the whole colour curve, written into lit_curve right away ---
    # KWin keeps each gain as log2(gain) in 1/40 steps, so a trim moves in those steps (about 1.7 %)
    TRIM_STEP = 2 ** (1 / 40)

    def _trims(self, app):
        try:
            t = [float(x) for x in self.value(app, "rgb_trim").split(",")]
            return t if len(t) == 3 and all(x > 0 for x in t) else [1.0] * 3
        except ValueError:
            return [1.0] * 3

    @pyqtSlot(str, result=list)
    def trimSteps(self, app):
        return [round(math.log(t, self.TRIM_STEP)) for t in self._trims(app)] if self.revision >= 0 else [0, 0, 0]

    @pyqtSlot(str, int, int)
    def setTrimSteps(self, app, channel, steps):
        """steps: -20..20 for one channel (0 = as calibrated)"""
        if not app.isdigit() or channel not in (0, 1, 2):
            return
        old = self._trims(app)
        new = list(old)
        new[channel] = self.TRIM_STEP ** max(-20, min(20, steps))
        self._apply_trims(app, old, new)

    # 12-18 (user): the window opens on the game that was selected when it was closed
    @pyqtProperty(str, constant=True)
    def lastGame(self):
        app = str(self._prefs.value("lastGame", ""))
        return app if app in self._games else ""  # removed since: Global

    @pyqtSlot(str)
    def setLastGame(self, app):
        self._prefs.setValue("lastGame", app)
        self._prefs.sync()

    @pyqtSlot(str)
    def resetTrim(self, app):
        if app.isdigit():
            self._apply_trims(app, self._trims(app), [1.0] * 3)

    def _apply_trims(self, app, old, new):
        try:
            chans = [[float(x) for x in ch.split(",")] for ch in self.value(app, "lit_curve").split("/")]
        except ValueError:
            return
        if len(chans) != 3 or any(len(ch) != 8 for ch in chans):
            return
        curve = "/".join(",".join(f"{g * n / o:.4f}" for g in ch) for ch, o, n in zip(chans, old, new))
        self._change(app, "lit_curve", curve)
        self._change(app, "rgb_trim", None if all(abs(n - 1) < 1e-4 for n in new) else ",".join(f"{n:.4f}" for n in new))

    def _edit(self, change):
        """change(Conf) on what's in the file right now, so that edits from elsewhere survive"""
        try:
            c = conf.Conf.load()
            change(c)
            c.save()
        except (OSError, UnicodeDecodeError) as e:
            self.failed.emit(str(e))
            return False
        return True

    @pyqtSlot()
    def flush(self):
        self._save.stop()
        pending = self._pending
        if not pending:
            return

        def change(c):
            for (app, key), value in pending.items():
                if value is None and app and app not in {h[2] for l in c.lines if (h := conf.HEADER.match(l))}:
                    c.name_header(app, self._name(app, c.games().get(app)))
                c.set(app, key, value)
        if self._edit(change):
            self._pending = {}
            self._load()

    @pyqtSlot()
    def openDisplaySettings(self):
        """KDE's Display Configuration page in System Settings"""
        if not QProcess.startDetached("systemsettings", ["kcm_kscreen"])[0]:
            self.failed.emit("Couldn't start System Settings")

    # --- the window's own preferences ---
    @pyqtProperty(bool, notify=autoApplyChanged)
    def autoApply(self):
        """strobe rate changes in Custom mode go to KWin without asking first"""
        return str(self._prefs.value("autoApplyFrameRate", "false")).lower() == "true"

    @autoApply.setter
    def autoApply(self, on):
        if on != self.autoApply:
            self._prefs.setValue("autoApplyFrameRate", "true" if on else "false")
            self._prefs.sync()
            self.autoApplyChanged.emit()

    # --- games ---
    def _name(self, app, name=None):
        return name or self._installed.get(app) or f"Steam app {app}"

    @pyqtProperty(list, notify=gamesChanged)
    def games(self):
        return [{"app": a, "name": self._name(a, n)} for a, n in self._games.items()]

    @pyqtProperty(list, notify=gamesChanged)
    def installedGames(self):
        return [{"app": a, "name": n + (NON_STEAM if a in SHORTCUTS else "")} for a, n in sorted(self._installed.items(), key=lambda x: x[1].lower()) if a not in self._games]

    @pyqtSlot(str, str, result=bool)
    def addGame(self, app, name):
        if not re.fullmatch(r"\d{1,10}", app):
            return False
        self.flush()
        name = name.removesuffix(NON_STEAM)  # the mark is only for the list; the file can't keep brackets in a name
        new = app not in self._games
        def add(c):
            c.add_game(app, name.strip() or self._name(app))
            if new:
                for key, v in GAME_DEFAULTS.items():
                    c.set(app, key, v)
        ok = self._edit(add)
        self._load()
        return ok

    @pyqtSlot(str)
    def removeGame(self, app):
        self._pending = {k: v for k, v in self._pending.items() if k[0] != app}
        self.flush()
        self._edit(lambda c: c.remove_game(app))
        self._load()

    @pyqtSlot(str)
    def copy(self, text):
        QGuiApplication.clipboard().setText(text)

    # --- what's going on ---
    @pyqtSlot()
    def refresh(self):
        windows = QGuiApplication.topLevelWindows()
        if windows and not any(w.isVisible() for w in windows):
            return
        running = running_games(set(self._games))
        status = {"patched": self._patched(), "running": sorted(running), "hz": 0.0, "fps": 0.0, "repeated": 0}
        try:
            log = f"{RUN}/kwin-bfi.log"
            if running and time.time() - os.stat(log).st_mtime < 12:
                with open(log, "rb") as f:
                    f.seek(max(0, os.stat(log).st_size - 2000))
                    words = f.read().decode(errors="replace").strip().split("\n")[-1].split()
                fields = dict(zip(words[1:], words[2:]))
                seconds = int(fields["flips"]) / float(fields["strobe_hz"])
                status |= {"hz": float(fields["strobe_hz"]), "fps": int(fields["new"]) / seconds, "repeated": int(fields["repeated"])}
        except (OSError, KeyError, ValueError, ZeroDivisionError, IndexError):
            pass
        if status != self._status:
            self._status = status
            self.statusChanged.emit()

    @staticmethod
    def _patched():
        if os.path.exists(f"{SYSTEM}/kwin-has-bfi"):
            return True  # the system's own KWin has BFI
        try:
            with open(f"{RUN}/kwin-bfi-desktop", encoding="utf-8") as f:
                pid = f.read().strip()
            with open(f"/proc/{int(pid)}/comm", encoding="utf-8") as f:
                return f.read().strip() == "kwin_wayland"
        except (OSError, ValueError):
            return False

    @pyqtProperty("QVariantMap", notify=statusChanged)
    def status(self):
        return self._status

    @pyqtSlot()
    def readScreens(self):
        if self._kscreen.state() == QProcess.ProcessState.NotRunning:
            self._kscreen.start("kscreen-doctor", ["-j"])

    def _read_screens(self):
        try:
            outputs = json.loads(bytes(self._kscreen.readAllStandardOutput()))["outputs"]
        except (ValueError, KeyError):
            return
        # the peak brightness set in KDE (Display Configuration > override), for the highlight rows
        peaks = {}
        try:
            with open(os.path.expanduser("~/.config/kwinoutputconfig.json"), encoding="utf-8") as f:
                for section in json.load(f):
                    for d in section.get("data", []) if isinstance(section, dict) else []:
                        if isinstance(d, dict) and d.get("connectorName") and d.get("maxPeakBrightnessOverride"):
                            peaks[d["connectorName"]] = float(d["maxPeakBrightnessOverride"])
        except (OSError, ValueError, TypeError):
            pass
        screens = []
        for o in outputs:
            modes = {m["id"]: m for m in o.get("modes", [])}
            current = modes.get(o.get("currentModeId"))
            if o.get("connected") and current:
                same = [m["refreshRate"] for m in modes.values() if m["size"] == current["size"]]
                screens.append({"name": o["name"], "enabled": bool(o.get("enabled")), "hz": current["refreshRate"], "maxHz": max(same), "minHz": edid_min_hz(o["name"]),
                                "modesHz": sorted({round(x, 3) for x in same}), "peak": peaks.get(o["name"], 0)})
        if screens != self._screens:
            self._screens = screens
            self.screensChanged.emit()

    @pyqtProperty(list, notify=screensChanged)
    def screens(self):
        return self._screens

    @pyqtProperty(float, constant=True)
    def maxBrightness(self):
        return float(self._features.get("max_brightness", 4.0))

    @pyqtProperty(bool, constant=True)
    def darkLevelReady(self):
        return int(self._features.get("dark_level", 0)) >= 1

    @pyqtProperty(bool, constant=True)
    def frameSyncFixed(self):
        return int(self._features.get("frame_sync", 1)) >= 2


def main():
    args = dict(a[2:].split("=", 1) for a in sys.argv[1:] if a.startswith("--") and "=" in a)
    app = QApplication(sys.argv[:1])
    app.setApplicationName("kwin-bfi-settings")
    app.setApplicationDisplayName("KWin BFI")
    app.setDesktopFileName("kwin-bfi-settings")
    app.setWindowIcon(QIcon.fromTheme("video-display-brightness", QIcon.fromTheme("video-display")))
    backend = Backend()
    engine = QQmlApplicationEngine()
    engine.rootContext().setContextProperty("backend", backend)
    engine.rootContext().setContextProperty("startGame", args.get("game", backend.lastGame))
    engine.load(QUrl.fromLocalFile(f"{HERE}/qml/Main.qml"))
    if not engine.rootObjects():
        return 1
    app.aboutToQuit.connect(backend.flush)
    if "screenshot" in args:
        from PyQt6.QtQuick import QQuickWindow
        win = sip.cast(engine.rootObjects()[0], QQuickWindow)
        QTimer.singleShot(1200, lambda: win.setProperty("testScroll", float(args.get("scroll", 0))))
        QTimer.singleShot(2000, lambda: (win.grabWindow().save(args["screenshot"]), app.quit()))
    result = app.exec()
    del engine
    return result


if __name__ == "__main__":
    sys.exit(main())
