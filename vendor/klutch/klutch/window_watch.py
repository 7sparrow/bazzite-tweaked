"""Reports the focused window (KDE Plasma 5/6, Wayland and X11), the way GameSir Konnect does it: a small KWin
script calls back into Klutch over the session D-Bus on every focus or title change. Event-driven, so it costs
nothing while you stay in one window. Runs in its own thread; the callback gets {"class", "name", "caption",
"pid", "process"} (process: the program's file name, e.g. "konsole" or, for a Wine/Proton game, "game.exe")."""
import json
import os
import threading
import time

from jeepney import DBusAddress, MessageType, new_method_call, new_method_return
from jeepney.bus_messages import MatchRule, message_bus
from jeepney.io.blocking import open_dbus_connection

from . import paths

SERVICE = "org.klutch.Window"
OBJECT_PATH = "/org/klutch/Window"
INTERFACE = "org.klutch.Window"
SCRIPT_NAME = "klutch-window"
SCRIPT_FILE = os.path.join(os.environ.get("XDG_RUNTIME_DIR") or "/tmp", "klutch", SCRIPT_NAME + ".js")
# the last windows seen, for the UI's "pick a window" list
RECENT_FILE = paths.RECENT_WINDOWS

KWIN_SCRIPT = f"""
let current = null;
function send(w) {{
    if (!w) {{ callDBus("{SERVICE}", "{OBJECT_PATH}", "{INTERFACE}", "WindowChanged", "", "", "", ""); return; }}
    callDBus("{SERVICE}", "{OBJECT_PATH}", "{INTERFACE}", "WindowChanged",
             String(w.resourceClass || ""), String(w.resourceName || ""), String(w.caption || ""),
             String(w.pid || ""));
}}
function onCaptionChanged() {{ send(current); }}
function onActivated(w) {{
    if (current && current.captionChanged) {{
        try {{ current.captionChanged.disconnect(onCaptionChanged); }} catch (e) {{}}
    }}
    current = w;
    if (w && w.captionChanged) w.captionChanged.connect(onCaptionChanged);
    send(w);
}}
if (workspace.windowActivated) {{
    workspace.windowActivated.connect(onActivated);
    onActivated(workspace.activeWindow);
}} else {{
    workspace.clientActivated.connect(onActivated);
    onActivated(workspace.activeClient);
}}
"""

KWIN = DBusAddress("/Scripting", bus_name="org.kde.KWin", interface="org.kde.kwin.Scripting")


def load_script(conn):
    """(Re)load the KWin script. Plasma 6 runs it at /Scripting/Script<id>, Plasma 5 at /<id>."""
    os.makedirs(os.path.dirname(SCRIPT_FILE), exist_ok=True)
    with open(SCRIPT_FILE, "w") as f:
        f.write(KWIN_SCRIPT)
    try:
        conn.send_and_get_reply(new_method_call(KWIN, "unloadScript", "s", (SCRIPT_NAME,)), timeout=5)
    except Exception:
        pass
    reply = conn.send_and_get_reply(new_method_call(KWIN, "loadScript", "ss", (SCRIPT_FILE, SCRIPT_NAME)), timeout=5)
    sid = reply.body[0]
    for path in (f"/Scripting/Script{sid}", f"/{sid}"):
        run = new_method_call(DBusAddress(path, bus_name="org.kde.KWin", interface="org.kde.kwin.Script"), "run")
        if conn.send_and_get_reply(run, timeout=5).header.message_type == MessageType.method_return:
            return sid
    raise RuntimeError(f"could not run KWin script {sid}")


def unload_script():
    try:
        with open_dbus_connection(bus="SESSION") as conn:
            conn.send_and_get_reply(new_method_call(KWIN, "unloadScript", "s", (SCRIPT_NAME,)), timeout=2)
    except Exception:
        pass


def process_name(pid):
    """A process's program file name. Wine/Proton games run as "Z:\\...\\game.exe" (the Windows path is the
    command line's first word), so that gives the game's exe; other programs give their binary's name."""
    try:
        pid = int(pid)
        with open(f"/proc/{pid}/cmdline", "rb") as f:
            first = f.read().split(b"\0")[0].decode("utf-8", "replace")
    except (ValueError, OSError):
        return ""
    if not first:
        try:
            with open(f"/proc/{pid}/comm") as f:
                return f.read().strip()
        except OSError:
            return ""
    return first.replace("\\", "/").rsplit("/", 1)[-1]


def save_recent(recent, win):
    """Keep the last 15 distinct windows (by class + title) in RECENT_FILE, newest first."""
    if not win["class"] and not win["caption"]:
        return
    recent[:] = [win] + [w for w in recent if (w["class"], w["caption"]) != (win["class"], win["caption"])][:14]
    try:
        os.makedirs(os.path.dirname(RECENT_FILE), exist_ok=True)
        tmp = RECENT_FILE + ".tmp"
        with open(tmp, "w") as f:
            json.dump({"current": win, "recent": recent}, f)
        os.replace(tmp, RECENT_FILE)
    except OSError:
        pass


def start(on_window, log=print, status=lambda ok, msg: None):
    """Watch the focused window in a background thread. Returns False if the session bus isn't there.
    status(ok, message) is told whether detection works (for the UI's warning)."""
    try:
        serve = open_dbus_connection(bus="SESSION")
        calls = open_dbus_connection(bus="SESSION")
    except Exception as err:
        log(f"!! window detection off: no session D-Bus ({err})")
        status(False, f"no session D-Bus ({err})")
        return False
    reply = serve.send_and_get_reply(message_bus.RequestName(SERVICE, 4))  # 4 = don't queue
    if reply.body[0] != 1:
        log(f"!! window detection off: {SERVICE} is taken (is Klutch running twice?)")
        status(False, f"{SERVICE} is taken (is Klutch running twice?)")
        return False
    # KWin can restart (a crash, a Plasma update): load the script again when it's back
    rule = MatchRule(type="signal", sender="org.freedesktop.DBus", interface="org.freedesktop.DBus",
                     member="NameOwnerChanged", path="/org/freedesktop/DBus")
    rule.add_arg_condition(0, "org.kde.KWin")
    serve.send_and_get_reply(message_bus.AddMatch(rule))

    def load():
        try:
            sid = load_script(calls)
            log(f"window detection running (KWin script {sid})")
            status(True, "")
        except Exception as err:
            log(f"!! window detection: couldn't load the KWin script: {err}")
            status(False, f"couldn't load the KWin script: {err}")

    recent = []
    try:
        with open(RECENT_FILE) as f:
            recent = json.load(f).get("recent", [])
    except (OSError, ValueError):
        pass

    def loop():
        while True:
            try:
                msg = serve.receive()
            except Exception as err:
                log(f"!! window detection stopped: {err}")
                status(False, f"stopped: {err}")
                return
            h = msg.header
            if h.message_type == MessageType.method_call and h.fields.get(3) == "WindowChanged":
                serve.send(new_method_return(msg))
                cls, name, caption, pid = (list(msg.body) + ["", "", "", ""])[:4]
                win = {"class": cls, "name": name, "caption": caption, "pid": pid, "process": process_name(pid),
                       "t": round(time.time(), 3)}
                save_recent(recent, win)
                on_window(win)
            elif h.message_type == MessageType.method_call:
                serve.send(new_method_return(msg))
            elif h.message_type == MessageType.signal and h.fields.get(3) == "NameOwnerChanged" and msg.body[2]:
                log("KWin restarted, loading the window script again")
                threading.Thread(target=load, daemon=True).start()

    threading.Thread(target=loop, daemon=True, name="window-watch").start()
    threading.Thread(target=load, daemon=True).start()  # the script's first call arrives on the serving thread
    return True
