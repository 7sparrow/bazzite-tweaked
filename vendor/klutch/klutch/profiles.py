"""Which profile is active: picks one [[preset]] from the bindings file (or none = Global only).

Priority, highest first:
    1. the game GameSir Konnect has loaded (only with [integrations] gamesir_konnect = true)
    2. the Steam game whose window has focus (Steam starts every game with window class "steam_app_<id>")
    3. a profile whose window rules match the focused window (the most specific match wins)
    4. the profile switched on by hand in Klutch (active_profile)
A profile's bindings replace Global's on the same button; the rest of Global still applies.
"""
import re

RULE_FIELDS = ("application", "title", "process")  # process: the focused window's program (e.g. "game.exe")
RULE_OPS = ("is", "is_not")


def rule_search(pattern, text):
    """Case-insensitive; a regular expression, or plain text if it isn't a valid one, found anywhere in the text
    (so part of a name or title is enough). The same matching GameSir Konnect uses."""
    try:
        return re.search(pattern, text or "", re.I) is not None
    except re.error:
        return pattern.lower() in (text or "").lower()


def steam_window_id(window):
    """The Steam app id of a window started by Steam ("steam_app_<id>" class, shortcuts too), or ""."""
    m = re.fullmatch(r"steam_app_(\d+)", (window or {}).get("class") or "", re.I)
    return m.group(1) if m else ""


def profile_score(rules, window):
    """How well a profile's window rules match the focused window: 0 = no match, else the number of rules (more
    rules = more specific, and wins). Every rule must hold, and at least one must be an "is" rule."""
    rules = [r for r in rules if str(r.get("value", "")).strip()]
    if not window or not any(r.get("op", "is") == "is" for r in rules):
        return 0
    for r in rules:
        value = str(r["value"]).strip()
        field = r.get("field", "application")
        if field == "application":
            found = rule_search(value, window.get("class")) or rule_search(value, window.get("name"))
        elif field == "process":
            found = rule_search(value, window.get("process"))
        else:
            found = rule_search(value, window.get("caption"))
        if found != (r.get("op", "is") == "is"):
            return 0
    return len(rules)


def check_rules(cfg):
    """Raises ValueError for a window rule the UI could never have written."""
    for p in cfg.get("preset", []):
        for r in p.get("rule", []):
            if r.get("field", "application") not in RULE_FIELDS or r.get("op", "is") not in RULE_OPS:
                raise ValueError(f"preset {p.get('name')!r}: a rule needs field = application, title or process "
                                 f"and op = is or is_not")


def pick(cfg, game=None, window=None):
    """(preset dict or None, source) where source says why it's active: "konnect" | "steam" | "window" | "manual"."""
    presets = cfg.get("preset", [])
    konnect_on = bool(cfg.get("integrations", {}).get("gamesir_konnect", False))
    if konnect_on and game:
        p = next((p for p in presets if p.get("konnect_id") and str(p.get("name", "")).lower() == game.lower()), None)
        if p:
            return p, "konnect"
    # Steam entries ignored in the UI ([steam] ignore): their presets are kept but never switch on
    ignored = {str(x) for x in cfg.get("steam", {}).get("ignore", [])}
    if window:
        sid = steam_window_id(window)
        if sid and sid not in ignored:
            p = next((p for p in presets if str(p.get("steam_id", "")) == sid), None)
            if p:
                return p, "steam"
        best = max(((profile_score(p.get("rule", []), window), -i, p) for i, p in enumerate(presets)
                    if (not p.get("konnect_id") or not konnect_on) and str(p.get("steam_id", "")) not in ignored
                    and not p.get("ignored")),
                   default=(0, 0, None), key=lambda x: x[:2])
        if best[0]:
            return best[2], "window"
    if cfg.get("active_profile"):
        p = next((p for p in presets if not p.get("konnect_id") and not p.get("ignored")
                  and p.get("id") == cfg["active_profile"]), None)
        if p:
            return p, "manual"
    return None, None


def describe(preset_name, source, window):
    """The log line for a profile switch, in the UI header's words (Konnect Profile / Autoload / Manual)."""
    if not preset_name:
        return "Profile: Global"
    w = window or {}
    where = f"(window: {w.get('class') or '?'}" + (f" — {w['caption'][:60]})" if w.get("caption") else ")")
    if source == "konnect":
        return f"Konnect Profile: {preset_name} (GameSir Konnect loaded it)"
    if source == "steam":
        return f"Steam game: {preset_name} {where}"
    if source == "window":
        return f"Autoload: {preset_name} {where}"
    return f"Manual: {preset_name} (switched on in Klutch)"
