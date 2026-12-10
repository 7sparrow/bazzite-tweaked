"""Defaults > Run at startup: Klutch's entry in ~/.config/autostart, the one place this setting is kept.

The entry starts the window with --autostart (also start the remapper; stay in the tray if Minimize to tray is on).
Turning it off marks the entry Hidden, the desktop's own "don't autostart this". An entry made some other way (no
--autostart) doesn't start the remapper, so it counts as off until it's turned on from here.
"""
import os
import re

RUN_SH = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "run.sh")


def _entry_path():
    config_home = os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config")
    return os.path.join(config_home, "autostart", "klutch.desktop")


def is_enabled():
    try:
        with open(_entry_path()) as f:
            lines = f.read().splitlines()
    except OSError:
        return False
    exec_line = next((x for x in lines if x.startswith("Exec=")), "")
    return "--autostart" in exec_line and "Hidden=true" not in lines


def set_enabled(enabled):
    """Replace the entry (raises OSError if it can't)."""
    run_sh = re.sub(r'(["`$\\])', r"\\\1", RUN_SH)   # the quoting desktop entries use
    path = _entry_path()
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".klutch-tmp"
    with open(tmp, "w") as f:
        f.write("[Desktop Entry]\n"
                "Type=Application\n"
                "Name=Klutch\n"
                "Comment=Start the Klutch window and remapper at login\n"
                f'Exec="{run_sh}" --autostart\n'
                "Icon=klutch\n"
                f"Hidden={'false' if enabled else 'true'}\n")
    os.replace(tmp, path)
