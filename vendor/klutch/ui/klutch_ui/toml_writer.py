"""Writing the bindings file back out, readable and in a stable order (Python has no TOML writer built in)."""
import json
import re

HEADER = """\
# Klutch bindings. Written by the Klutch UI; you can still edit it by hand.
# The running remapper reloads this file on save. A mistake keeps the last good bindings.
#
# device: keyboard | mouse | controller
# action: remap | double | long | cycle | combo
# Names: keyboard N, F1, LEFTSHIFT ...; mouse LEFT, RIGHT, BACK, FORWARD; pad A, B, X, Y, START, BACK, LB ...
# Per binding, optional: ms, short_press_ms, short_press, output, reset_ms (cycle), hold_device and hold_ms (combo),
# enabled = false. See examples/bindings.example.toml in Klutch's source for every setting.
"""

# Order keys are written in, so a binding reads naturally.
KEY_ORDER = ["enabled", "device", "action", "hold_device", "hold", "with", "tap", "send", "ms", "hold_ms",
             "short_press_ms", "short_press", "auto", "single_after_ms", "output", "reset_ms"]
TOP_ORDER = ["defaults", "timing", "integrations", "devices", "preset", "bind"]


def toml_value(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return str(int(v)) if float(v).is_integer() else str(v)
    if isinstance(v, list):
        return "[" + ", ".join(toml_value(x) for x in v) + "]"
    return json.dumps(str(v))


def toml_key(k):
    return k if re.fullmatch(r"[A-Za-z0-9_-]+", k) else json.dumps(k)


def _is_table_list(v):
    return isinstance(v, list) and v and isinstance(v[0], dict)


def dump_table(out, path, table, array=False):
    """Write one table: its plain values, then sub-tables, then arrays of tables (TOML order)."""
    out.append(f"\n[[{path}]]\n" if array else f"\n[{path}]\n")
    keys = [k for k in KEY_ORDER if k in table] + sorted(k for k in table if k not in KEY_ORDER) \
        if path.endswith("bind") else list(table)
    for k in keys:
        v = table[k]
        if not isinstance(v, dict) and not _is_table_list(v):
            out.append(f"{toml_key(k)} = {toml_value(v)}\n")
    for k in keys:
        if isinstance(table[k], dict):
            dump_table(out, f"{path}.{toml_key(k)}", table[k])
    for k in keys:
        if _is_table_list(table[k]):
            for item in table[k]:
                dump_table(out, f"{path}.{toml_key(k)}", item, array=True)


def dump_config(cfg):
    """The whole bindings file as text."""
    out = [HEADER]
    for k in ("mode", "active_profile"):
        if cfg.get(k):
            out.append(f"{k} = {toml_value(cfg[k])}\n")
    for k in TOP_ORDER + sorted(k for k in cfg if k not in TOP_ORDER and k not in ("mode", "active_profile")):
        v = cfg.get(k)
        if isinstance(v, dict) and v:
            dump_table(out, k, v)
        elif _is_table_list(v):
            for item in v:
                dump_table(out, k, item, array=True)
    return "".join(out)
