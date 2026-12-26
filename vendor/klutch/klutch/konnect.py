"""Optional, read-only link to GameSir Konnect (a separate tool that loads per-game configs onto GameSir pads).

Off unless the bindings file has
    [integrations]
    gamesir_konnect = true
    konnect_data = "/path/to/konnect/data"     # the folder holding status.json and mapping/mapping.json
(or KLUTCH_KONNECT_DATA is set). Klutch only ever reads these files; it never writes to Konnect or the controller.
"""
import json
import os
import time

STALE_AFTER = 30   # s: Konnect rewrites its status every 10 s, so an older file means it isn't running


def data_dir(cfg):
    d = os.environ.get("KLUTCH_KONNECT_DATA") or cfg.get("integrations", {}).get("konnect_data") or ""
    return os.path.expanduser(str(d)) if d else ""


def status_file(cfg):
    d = data_dir(cfg)
    return os.path.join(d, "status.json") if d else ""


def mapping_file(cfg):
    d = data_dir(cfg)
    return os.path.join(d, "mapping", "mapping.json") if d else ""


def presets_file(cfg):
    """Konnect's per-game presets (the pad's settings, macros included)."""
    d = data_dir(cfg)
    return os.path.join(d, "presets", "presets.json") if d else ""


def current_game(path):
    """The game Konnect has loaded onto the pad (path: its status.json, see status_file()), or None."""
    if not path:
        return None
    try:
        with open(path) as f:
            st = json.load(f)
    except (OSError, ValueError):
        return None
    if time.time() - st.get("updated", 0) > STALE_AFTER:
        return None
    return st.get("game") or None
