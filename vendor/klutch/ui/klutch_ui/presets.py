"""Profile ids as the UI uses them, and finding a profile's [[preset]] table in the bindings file.

    "p:<id>"        one of Klutch's own profiles (switched on by hand or by window rules)
    "s:<steam id>"  a game or app from Steam's library
    anything else   a GameSir Konnect game id
"""


def find_preset(cfg, pid):
    """The [[preset]] for a profile id, or None."""
    for p in cfg.get("preset", []):
        if pid.startswith("p:"):
            if not p.get("konnect_id") and not p.get("steam_id") and p.get("id") == pid[2:]:
                return p
        elif pid.startswith("s:"):
            if str(p.get("steam_id", "")) == pid[2:]:
                return p
        elif p.get("konnect_id") == pid:
            return p
    return None


def own_profiles(cfg):
    """Klutch's own profiles, as the sidebar lists them."""
    act = cfg.get("active_profile", "")
    return [{"id": "p:" + p["id"], "name": p.get("name", p["id"]), "hasPreset": True, "konnect": False,
             "timing": p.get("timing", {}), "disabled": p.get("devices", {}).get("disabled", []),
             "active": p["id"] == act and not p.get("ignored"), "rules": p.get("rule", []),
             "ignored": bool(p.get("ignored"))}
            for p in cfg.get("preset", []) if not p.get("konnect_id") and not p.get("steam_id") and p.get("id")]
