"""Read-only access to the local Steam install: the library (non-Steam shortcuts, installed Steam apps with their
type) and Steam Input's per-game controller layouts (which buttons Steam remaps in each game).

Klutch never writes to Steam. Everything here is plain file reading, cached by modification time.

Ids: a Steam entry is identified by its Steam app id as a string (non-Steam shortcuts have a 32-bit id too). A game
started by Steam has the window class "steam_app_<id>" (also for shortcuts), which is how Klutch recognises it.
"""
import glob
import os
import re
import struct

STEAM_ROOT = os.environ.get("KLUTCH_STEAM_ROOT") or os.path.expanduser("~/.local/share/Steam")

_cache = {}


def _cached(path, parse):
    """parse(path) once per modification time of path."""
    try:
        m = os.stat(path).st_mtime_ns
    except OSError:
        return None
    hit = _cache.get(path)
    if hit and hit[0] == m:
        return hit[1]
    try:
        val = parse(path)
    except (OSError, ValueError, IndexError, struct.error):
        val = None
    _cache[path] = (m, val)
    return val


# --- text VDF (KeyValues): libraryfolders, appmanifests, controller configs ----------------------------------

_TOKEN = re.compile(r'"((?:[^"\\]|\\.)*)"|([{}])|(//[^\n]*)|([^\s{}"]+)')


def parse_text_vdf(text):
    """KeyValues text -> nested dicts. A key that repeats (Steam layouts have many "group"s) becomes a list."""
    stack = [{}]
    key = None

    def put(d, k, v):
        if k in d:
            if not isinstance(d[k], list):
                d[k] = [d[k]]
            d[k].append(v)
        else:
            d[k] = v
    for m in _TOKEN.finditer(text):
        s, brace, comment, bare = m.groups()
        if comment:
            continue
        if brace == "{":
            d = {}
            if key is not None:
                put(stack[-1], key, d)
            stack.append(d)
            key = None
        elif brace == "}":
            if len(stack) > 1:
                stack.pop()
            key = None
        else:
            tok = s if s is not None else bare
            if s is not None:
                tok = tok.replace('\\"', '"').replace("\\\\", "\\")
            if key is None:
                key = tok
            else:
                put(stack[-1], key, tok)
                key = None
    return stack[0]


def _read_text_vdf(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        return parse_text_vdf(f.read())


# --- binary VDF: shortcuts.vdf ------------------------------------------------------------------------------

def _parse_binary_kv(b, i=0, strings=None):
    """Steam's binary KeyValues. strings: appinfo v29's string table (keys are indices into it)."""
    out = {}
    while True:
        t = b[i]
        i += 1
        if t == 8:
            return out, i
        if strings is None:
            j = b.index(b"\0", i)
            key = b[i:j].decode("utf-8", "replace")
            i = j + 1
        else:
            key = strings[struct.unpack_from("<I", b, i)[0]]
            i += 4
        if t == 0:
            out[key], i = _parse_binary_kv(b, i, strings)
        elif t == 1:
            j = b.index(b"\0", i)
            out[key] = b[i:j].decode("utf-8", "replace")
            i = j + 1
        elif t in (2, 4, 6):  # int32, float, pointer
            out[key] = struct.unpack_from("<I" if t != 4 else "<f", b, i)[0]
            i += 4
        elif t == 7:  # uint64
            out[key] = struct.unpack_from("<Q", b, i)[0]
            i += 8
        elif t == 10:  # int64
            out[key] = struct.unpack_from("<q", b, i)[0]
            i += 8
        else:
            raise ValueError(f"binary VDF type {t}")


def user_dir():
    """The logged-in user's userdata folder (the most recently used one; "0" is Steam's anonymous one)."""
    dirs = [d for d in glob.glob(os.path.join(STEAM_ROOT, "userdata", "*")) if os.path.basename(d) != "0"]
    if not dirs:
        return None

    def used(d):
        try:
            return os.stat(os.path.join(d, "config", "localconfig.vdf")).st_mtime
        except OSError:
            return 0
    return max(dirs, key=used)


# names that make a non-Steam shortcut a tool/app rather than a game (Steam stores no type for shortcuts)
APP_HINTS = re.compile(r"setup|install|uninstall|reshade|vortex|mod ?manager|\bdmm\b|^dmm_|g-sync|boot-windows|"
                       r"launcher|updater|redist|vcredist|directx|dxsetup|config(urator)?\b|editor\b|benchmark|"
                       r"trainer|tool\b|tools\b", re.I)


def guess_shortcut_kind(name, exe, start_dir=""):
    """"game" or "app" for a non-Steam shortcut. Steam has no type for these, so: installers, setups, mod
    managers, things run from Downloads -> app; Lutris games and exes inside a Games folder or a Wine prefix ->
    game. Klutch lets the user move an entry when this is wrong."""
    exe_l = exe.lower()
    base = os.path.basename(exe_l)
    if APP_HINTS.search(name) or APP_HINTS.search(base):
        return "app"
    if "/downloads/" in exe_l:
        return "app"
    if base == "lutris" or "/games/" in exe_l or "/drive_c/" in exe_l or "/steamapps/common/" in exe_l:
        return "game"
    return "game" if base.endswith(".exe") else "app"


def _parse_shortcuts(path):
    with open(path, "rb") as f:
        data, _ = _parse_binary_kv(f.read())
    out = []
    for s in (data.get("shortcuts") or {}).values():
        if not isinstance(s, dict) or "appid" not in s:
            continue
        name = s.get("AppName") or s.get("appname") or "?"
        exe = (s.get("Exe") or s.get("exe") or "").strip().strip('"')
        out.append({
            "steam_id": str(s["appid"] & 0xFFFFFFFF),
            "name": name,
            "exe": exe,
            # the process to match by default: the exe's file name ("" for launchers like lutris)
            "exe_name": "" if os.path.basename(exe) in ("lutris", "steam", "flatpak", "env", "bash", "sh")
                        else os.path.basename(exe),
            "launch": s.get("LaunchOptions") or "",
            "type": "shortcut",
            "kind": guess_shortcut_kind(name, exe, s.get("StartDir", "")),
        })
    return out


def shortcuts():
    """Non-Steam games/apps added to Steam: [{steam_id, name, exe, exe_name, launch, type: "shortcut", kind}]."""
    d = user_dir()
    if not d:
        return []
    return _cached(os.path.join(d, "config", "shortcuts.vdf"), _parse_shortcuts) or []


# --- installed Steam apps and their type (appinfo.vdf) ------------------------------------------------------

def _parse_appinfo_types(path):
    """{appid: common.type lowercased ("game", "tool", "application", "demo", ...)} from appcache/appinfo.vdf
    (format v28 or v29). Only the type is kept."""
    with open(path, "rb") as f:
        b = f.read()
    magic, _universe = struct.unpack_from("<II", b, 0)
    i = 8
    strings = None
    if magic == 0x07564429:  # v29: a string table at the offset in the header
        (table_off,) = struct.unpack_from("<q", b, 8)
        i = 16
        (count,) = struct.unpack_from("<I", b, table_off)
        strings, j = [], table_off + 4
        for _ in range(count):
            k = b.index(b"\0", j)
            strings.append(b[j:k].decode("utf-8", "replace"))
            j = k + 1
    elif magic != 0x07564428:
        raise ValueError(f"unknown appinfo.vdf format {magic:#x}")
    types = {}
    while True:
        (appid,) = struct.unpack_from("<I", b, i)
        if appid == 0:
            break
        (size,) = struct.unpack_from("<I", b, i + 4)
        end = i + 8 + size
        # appid, size, infostate, last_updated, pics token (8), sha1 (20), change number, binary sha1 (20)
        kv_start = i + 4 + 4 + 4 + 4 + 8 + 20 + 4 + 20
        try:
            kv, _ = _parse_binary_kv(b, kv_start, strings)
            t = ((kv.get("appinfo") or {}).get("common") or {}).get("type", "")
            types[str(appid)] = str(t).lower()
        except (ValueError, IndexError, struct.error):
            pass
        i = end
    return types


def _library_folders():
    lf = _cached(os.path.join(STEAM_ROOT, "steamapps", "libraryfolders.vdf"), _read_text_vdf) or {}
    paths = [v.get("path") for v in (lf.get("libraryfolders") or {}).values() if isinstance(v, dict) and v.get("path")]
    return paths or [STEAM_ROOT]


def installed_apps():
    """Installed Steam apps: [{steam_id, name, type: "steam", kind: game|tool|app}] (kind from Steam's own type;
    Proton, runtimes and redistributables are tools, utilities like 3DMark are apps)."""
    types = _cached(os.path.join(STEAM_ROOT, "appcache", "appinfo.vdf"), _parse_appinfo_types) or {}
    out, seen = [], set()
    for lib in _library_folders():
        for man in glob.glob(os.path.join(lib, "steamapps", "appmanifest_*.acf")):
            st = (_cached(man, _read_text_vdf) or {}).get("AppState") or {}
            appid = st.get("appid")
            if not appid or appid in seen:
                continue
            seen.add(appid)
            t = types.get(appid, "")
            kind = "game" if t in ("game", "demo", "beta", "mod") else "tool" if t in ("tool", "config") else \
                   "app" if t else ("tool" if re.search(r"proton|runtime|redistributable", st.get("name", ""), re.I)
                                    else "game")
            out.append({"steam_id": appid, "name": st.get("name", appid), "exe": "", "exe_name": "",
                        "launch": "", "type": "steam", "kind": kind, "steam_type": t})
    return out


def _parse_launch_options(path):
    """{app id: launch options} from the user's localconfig.vdf."""
    root = _read_text_vdf(path) or {}
    out = {}
    def walk(d):
        for k, v in d.items():
            if isinstance(v, dict):
                if k.lower() == "apps":
                    for aid, a in v.items():
                        if isinstance(a, dict) and a.get("LaunchOptions"):
                            out[str(aid)] = a["LaunchOptions"]
                else:
                    walk(v)
    walk(root)
    return out


def gamescope_ids():
    """Steam app ids whose launch options run gamescope-watcher (the game opens in its own gamescope session)."""
    d = user_dir()
    if not d:
        return set()
    opts = _cached(os.path.join(d, "config", "localconfig.vdf"), _parse_launch_options) or {}
    return {aid for aid, o in opts.items() if "gamescope-watcher" in o}


def library(shortcut_games=True, steam_games=False, steam_tools=False):
    """The entries Klutch lists, each with kind "game" or "app" (tools count as apps):
    shortcut_games: non-Steam shortcuts (games and the apps among them); steam_games: installed Steam games and
    applications; steam_tools: Steam's own tools (Proton, runtimes, redistributables)."""
    out = []
    if shortcut_games:
        out += shortcuts()
    if steam_games or steam_tools:
        for a in installed_apps():
            if a["kind"] == "tool" and steam_tools:
                out.append({**a, "kind": "app"})
            elif a["kind"] != "tool" and steam_games:
                out.append(a)
    gs = gamescope_ids()
    if gs:  # gamescope-watcher games are always listed (their own section), whatever the settings say
        have = {e["steam_id"] for e in out}
        out += [a for a in installed_apps() if a["steam_id"] in gs and a["steam_id"] not in have]
        out = [{**e, "gamescope": e["steam_id"] in gs} for e in out]
    return sorted(out, key=lambda e: e["name"].lower())


# --- Steam Input layouts (what L4/R4/L5/R5 do per game) -----------------------------------------------------

def controller_configs_dir():
    d = user_dir()
    if not d:
        return None
    path = os.path.join(STEAM_ROOT, "steamapps", "common", "Steam Controller Configs", os.path.basename(d), "config")
    return path if os.path.isdir(path) else None


def layout_key(entry):
    """The folder Steam keeps a game's layout in: the app id for Steam apps, the lower-cased shortcut name (dots
    become underscores) for non-Steam shortcuts. Renaming a shortcut in Steam starts a new layout."""
    if entry.get("type") == "shortcut":
        return entry["name"].lower().replace(".", "_")
    return str(entry["steam_id"])


# Steam Input's inputs -> Klutch's button names, per kind of group ("source" in a preset's group_source_bindings),
# with what each sends by default (a binding that differs from it is a remap). Back buttons: the G7 Pro's L4/R4 rear
# paddles and L5/R5 top extras; unbound by default.
STEAM_INPUTS = {
    "switch": {"button_escape": ("Menu", "start"), "button_menu": ("View", "select"),
               "left_bumper": ("LB", "shoulder_left"), "right_bumper": ("RB", "shoulder_right"),
               "button_back_left": ("L4", None), "button_back_right": ("R4", None),
               "button_back_left_upper": ("L5", None), "button_back_right_upper": ("R5", None)},
    "button_diamond": {"button_a": ("A", "a"), "button_b": ("B", "b"), "button_x": ("X", "x"), "button_y": ("Y", "y")},
    "dpad": {"dpad_north": ("D-pad \u2191", "dpad_up"), "dpad_south": ("D-pad \u2193", "dpad_down"),
             "dpad_west": ("D-pad \u2190", "dpad_left"), "dpad_east": ("D-pad \u2192", "dpad_right")},
    "left_trigger": {"click": ("LT", "trigger_left")}, "right_trigger": {"click": ("RT", "trigger_right")},
    "joystick": {"click": ("Left stick", "joystick_left")}, "right_joystick": {"click": ("Right stick", "joystick_right")},
}
EXTRA_BUTTONS = ("L4", "R4", "L5", "R5")

XINPUT_NAMES = {"a": ("A", "BTN_A"), "b": ("B", "BTN_B"), "x": ("X", "BTN_X"), "y": ("Y", "BTN_Y"),
                "select": ("View", "BTN_SELECT"), "start": ("Menu", "BTN_START"), "guide": ("Guide", "BTN_MODE"),
                "shoulder_left": ("LB", "BTN_TL"), "shoulder_right": ("RB", "BTN_TR"),
                "trigger_left": ("LT", "BTN_TL2"), "trigger_right": ("RT", "BTN_TR2"),
                "joystick_left": ("Left stick", "BTN_THUMBL"), "joystick_right": ("Right stick", "BTN_THUMBR"),
                "dpad_up": ("D-pad ↑", "BTN_DPAD_UP"), "dpad_down": ("D-pad ↓", "BTN_DPAD_DOWN"),
                "dpad_left": ("D-pad ←", "BTN_DPAD_LEFT"), "dpad_right": ("D-pad →", "BTN_DPAD_RIGHT")}


def describe_binding(binding):
    """Steam's binding text ("xinput_button a, , ", "key_press T, , ", "mouse_button LEFT, ") -> (label, code).
    code is the controller button it sends (for the drawing's arcs), else ""."""
    head = binding.split(",")[0].strip()
    kind, _, arg = head.partition(" ")
    arg = arg.strip()
    if kind == "xinput_button":
        a = arg.lower()
        if a in XINPUT_NAMES:
            return XINPUT_NAMES[a]
        m = re.fullmatch(r"([lr])stick_(up|down|left|right)", a)  # a stick direction
        if m:
            arrow = {"up": "\u2191", "down": "\u2193", "left": "\u2190", "right": "\u2192"}[m.group(2)]
            return ("Left" if m.group(1) == "l" else "Right") + " stick " + arrow, ""
        return arg.replace("_", " ").title(), ""
    if kind == "key_press":
        return arg.replace("_", " ").title() if len(arg) > 1 else arg.upper(), ""
    if kind == "mouse_button":
        return "Mouse " + arg.lower(), ""
    if kind == "mouse_wheel":
        return "Wheel " + arg.lower(), ""
    if kind == "controller_action":
        return arg.replace("_", " ").lower(), ""
    return head, ""


def _first(x):
    return x[0] if isinstance(x, list) and x else x


def _all(x):
    """A key the parser keeps once as a value and repeated as a list: always a list."""
    return x if isinstance(x, list) else [] if x is None else [x]


def _remaps(vdf):
    """{name: binding text or "" (unbound)} from a parsed layout: every button whose Full_Press binding differs from
    what it sends by default. Only the groups the default action set has active count (a layout keeps groups it
    doesn't use, e.g. an old right stick group)."""
    cm = _first(vdf.get("controller_mappings")) or {}
    groups = {}
    for g in _all(cm.get("group")):
        g = _first(g)
        if isinstance(g, dict):
            groups[str(_first(g.get("id")))] = g
    presets = [_first(p) for p in _all(cm.get("preset"))]
    preset = next((p for p in presets if isinstance(p, dict) and _first(p.get("id")) == "0"), presets[0] if presets else {})
    found = {}
    for gid, how in (_first((preset or {}).get("group_source_bindings")) or {}).items():
        words = str(_first(how)).split()
        if len(words) != 2 or words[1] != "active" or words[0] not in STEAM_INPUTS:
            continue  # inactive, or a mode shift / layer
        inputs = _first((groups.get(gid) or {}).get("inputs")) or {}
        for key, (name, default) in STEAM_INPUTS[words[0]].items():
            node = _first(inputs.get(key))
            if not isinstance(node, dict) or name in found:
                continue
            act = _first((_first(node.get("activators")) or {}).get("Full_Press"))
            b = _first((_first(act.get("bindings")) or {}).get("binding")) if isinstance(act, dict) else None
            b = b.strip() if isinstance(b, str) else ""
            head = b.split(",")[0].strip().lower()
            if head != (f"xinput_button {default}" if default else ""):
                found[name] = b
    return found


def _pad_stems():
    """The game controllers plugged in, as Steam names its per-controller layout files ("3537-10b9", "4b4c-4"),
    without Steam's own virtual pads (28de-11ff)."""
    stems, ident = [], None
    try:
        with open("/proc/bus/input/devices") as f:
            for line in f:
                if line.startswith("I:"):
                    kv = dict(x.split("=", 1) for x in line[2:].split() if "=" in x)
                    ident = f"{int(kv.get('Vendor', '0'), 16):x}-{int(kv.get('Product', '0'), 16):x}"
                elif line.startswith("H:") and re.search(r"\bjs\d+", line) and ident != "28de-11ff" \
                        and ident not in stems:
                    stems.append(ident)
    except OSError:
        pass
    return stems


# Klutch's virtual pad, as Steam names its layout files: "45e-b22" = the uhid pad (uhid_pad.py, poses as an Xbox
# Elite 2; the default), "54c-df2" = the DualSense Edge (uhid_edge.py, virtual_pad = "dualsense-edge"),
# "54c-ce6" = the plain DualSense (virtual_pad = "dualsense"), "4b4c-4" = the uinput pad ([integrations] virtual_pad = "uinput").
KLUTCH_PADS = ("45e-b22", "54c-df2", "54c-ce6", "4b4c-4")


def _steam_type(stem):
    """The controller type Steam files a pad under when a game has no layout for that one pad: the
    configset_controller_<type>.vdf it falls back to. "45e-b22" -> "xboxone" (an Elite counts as an Xbox One pad)."""
    vid, _, pid = stem.partition("-")
    if vid == "45e":
        return "xbox360" if pid in ("28e", "28f", "291", "2a1", "719") else "xboxone"
    if vid == "54c":
        return "ps5" if pid in ("ce6", "df2") else "ps4"
    if vid == "57e" and pid in ("2009", "2017"):
        return "switch_pro"
    return "generic"  # everything else (GameSir, Klutch's uinput pad, ...): Steam's generic gamepad


def _pad_in_use():
    """The stem of the pad games get input from: Klutch's virtual pad while Klutch runs (it grabs the real pad, so
    only "klutch controller" reaches Steam), otherwise the first real pad. None with no pad plugged in."""
    stems = [s for s in _pad_stems() if s != "1234-5678"]  # Steam's own "extest fake device"
    want = [p for p in KLUTCH_PADS if p in stems][:1] or stems
    return want[0] if want else None


def _choice(base, setname, key):
    """A game's entry in configset_<setname>.vdf ({"autosave": "1"} / {"workshop": id} / {"template": file}), or None."""
    sets = _cached(os.path.join(base, f"configset_{setname}.vdf"), _read_text_vdf) or {}
    entry = (_first(sets.get("controller_config")) or {}).get(key)
    entry = _first(entry)
    return entry if isinstance(entry, dict) and entry else None


def resolve_layout(base, key, pad):
    """The layout file Steam uses for this game on this pad, the way Steam picks it:
    1. the pad's own set (configset_<vid>-<pid>-<id>.vdf, made when a layout is saved for that one controller),
    2. else the set for its type (configset_controller_<type>.vdf),
    each pointing at the game's autosaved file (<game>/<set name>.vdf), a workshop layout or one of Steam's templates.
    Returns (path or None, how: "local"/"workshop"/"template"/"none", what: workshop id or template name)."""
    sets = [os.path.basename(f)[len("configset_"):-len(".vdf")]
            for f in sorted(glob.glob(os.path.join(base, f"configset_{pad}-*.vdf")))]
    for setname in sets + [f"controller_{_steam_type(pad)}"]:
        entry = _choice(base, setname, key)
        if not entry:
            continue
        if entry.get("workshop"):
            wid = str(_first(entry["workshop"]))
            hits = glob.glob(os.path.join(STEAM_ROOT, "steamapps", "workshop", "content", "241100", wid, "*"))
            return (hits[0] if hits else None), "workshop", wid
        if entry.get("template"):
            name = str(_first(entry["template"]))
            path = os.path.join(STEAM_ROOT, "controller_base", "templates", name)
            return (path if os.path.isfile(path) else None), "template", name
        path = os.path.join(base, key, setname + ".vdf")
        return (path if os.path.isfile(path) else None), "local", setname
    return None, "none", ""


def layout(entry):
    """What Steam Input does with the pad's buttons in this game (only the ones it remaps):
    {"source": "local"|"workshop"|"template"|"none", "name": layout title, "detail": str,
     "buttons": {"L4": {"to": "A", "toCode": "BTN_A", "binding": raw, "remapped": True}, "LB": ..., ...}}"""
    base = controller_configs_dir()
    if not base:
        return {"source": "none", "name": "", "detail": "Steam's controller configs folder wasn't found", "buttons": {}}
    pad = _pad_in_use()
    if not pad:
        return {"source": "nopad", "name": "", "buttons": {},
                "detail": "no controller plugged in: which of Steam's layouts applies depends on the pad"}
    key = layout_key(entry)
    path, how, what = resolve_layout(base, key, pad)
    if how == "none":
        return {"source": "none", "name": "", "buttons": {}, "controller": pad,
                "detail": "no layout saved in Steam for this game and controller (Steam's default: nothing remapped)"}
    if not path:
        return {"source": "error", "name": what, "buttons": {}, "controller": pad,
                "detail": f"Steam uses {how} layout {what} for this game, but its file isn't on disk"}
    vdf = _cached(path, _read_text_vdf) or {}
    cm = _first(vdf.get("controller_mappings")) or {}
    title = _first(cm.get("title")) or ""
    named = "" if title.startswith("#") else title
    buttons = {}
    for name, raw in _remaps(vdf).items():
        label, code = describe_binding(raw) if raw else ("Unbound", "")
        buttons[name] = {"to": label, "toCode": code, "binding": raw, "remapped": True}
    detail = {"local": "Steam Input layout", "workshop": f"community layout #{what}",
              "template": f"Steam's template {what}"}[how] + (f" “{named}”" if named else "")
    return {"source": how, "name": named, "buttons": buttons, "detail": detail, "file": path, "controller": pad}


def layouts_mtime():
    """Newest change in Steam's controller configs, and the pads plugged in (to know when to read again)."""
    base = controller_configs_dir()
    if not base:
        return 0
    try:  # the folder, its configsets, and every game's layout files (editing a file doesn't touch its folder)
        return max([os.stat(base).st_mtime_ns] + [os.stat(p).st_mtime_ns for p in
                    glob.glob(os.path.join(base, "*")) + glob.glob(os.path.join(base, "*", "*.vdf"))]), \
            tuple(_pad_stems())  # which pad's layout is in use changes when Klutch or a pad comes or goes
    except OSError:
        return 0


def window_steam_id(window):
    """The Steam id of the game a window belongs to ("steam_app_<id>" class), or ""."""
    cls = (window or {}).get("class") or ""
    m = re.fullmatch(r"steam_app_(\d+)", cls, re.I)
    return m.group(1) if m else ""


if __name__ == "__main__":  # quick look: python3 steam_lib.py
    for e in library(True, True, True):
        lay = layout(e)
        if lay["buttons"]:
            print(f"      ({lay.get('controller')}: {os.path.basename(lay.get('file', ''))})")
        pads = ", ".join(f"{k} → {v['to']}" for k, v in sorted(lay["buttons"].items()))
        print(f"{e['kind']:5} {e['type']:8} {e['steam_id']:>11}  {e['name'][:38]:38} {e['exe_name'][:24]:24} "
              f"[{lay['source']}] {pads}")
