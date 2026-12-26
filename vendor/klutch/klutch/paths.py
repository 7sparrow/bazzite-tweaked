"""Where Klutch keeps its files.

Follows the XDG base directories, so nothing depends on where Klutch itself is installed:
    config  ~/.config/klutch/bindings.toml          the bindings (the UI writes it, the remapper reloads it on save)
    state   ~/.local/state/klutch/captures/         one press log per remapper run (timing charts, auto double tap)
            ~/.local/state/klutch/seen-buttons.json mouse buttons seen pressed, per device (the UI draws those)
    cache   ~/.cache/klutch/                        window detection status and recent windows, for the UI
    runtime $XDG_RUNTIME_DIR/klutch/kbm-activity    name of the last keyboard/mouse used (for other programs)
            $XDG_RUNTIME_DIR/klutch/games.json      the running games and the game list (for GameSir Konnect)

KLUTCH_BINDINGS points both the remapper and the UI at another bindings file (handy for tests).
"""
import os


def _xdg(var, fallback):
    return os.path.join(os.environ.get(var) or os.path.expanduser(fallback), "klutch")


CONFIG_DIR = _xdg("XDG_CONFIG_HOME", "~/.config")
STATE_DIR = _xdg("XDG_STATE_HOME", "~/.local/state")
CACHE_DIR = _xdg("XDG_CACHE_HOME", "~/.cache")

BINDINGS = os.environ.get("KLUTCH_BINDINGS") or os.path.join(CONFIG_DIR, "bindings.toml")

CAPTURES = os.path.join(STATE_DIR, "captures")
SEEN_BUTTONS = os.path.join(STATE_DIR, "seen-buttons.json")
# Opt-in rumble latency record (tools/rumble-latency): written while the flag file exists.
RUMBLE_TIMING_FLAG = os.path.join(STATE_DIR, "rumble-timing.on")
RUMBLE_TIMING_FILE = os.path.join(STATE_DIR, "rumble-timing.tsv")
EDGE_OUTPUT_FLAG = os.path.join(STATE_DIR, "edge-output.on")      # uhid_edge.py: log output reports
EDGE_OUTPUT_FILE = os.path.join(STATE_DIR, "edge-output.log")

# Rewritten with the device's name (at most every KBM_ACTIVITY_SECS per device) when a grabbed keyboard/mouse is used.
# Other programs can't tell real typing apart from controller-bound keys, since both come out of "klutch keyboard"
# (bigpicture-display's idle.py reads this).
RUNTIME_DIR = os.path.join(os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}", "klutch")
KBM_ACTIVITY = os.path.join(RUNTIME_DIR, "kbm-activity")

# The running games and the game list, for GameSir Konnect (running_games.py)
GAMES = os.path.join(RUNTIME_DIR, "games.json")

WINDOW_DETECTION = os.path.join(CACHE_DIR, "window-detection.json")
RECENT_WINDOWS = os.path.join(CACHE_DIR, "windows.json")


def capture_logs():
    """The remapper's press logs, oldest first."""
    try:
        names = [n for n in os.listdir(CAPTURES) if n.startswith("live-") and n.endswith(".jsonl")]
    except OSError:
        return []
    return sorted((os.path.join(CAPTURES, n) for n in names), key=os.path.getmtime)
