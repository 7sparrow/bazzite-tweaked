"""The running remapper as the UI sees it: is it running, is it paused, and the user's own press timings from its
logs (the timing charts)."""
import glob
import json
import os
import re
import subprocess

from klutch import paths

# How the remapper shows up in the process list (the service runs `python3 -s -m klutch --service`).
PROCESS_PATTERN = r"python3 (-s )?-m klutch( |$)"

HISTOGRAM_BIN_MS, HISTOGRAM_TOP_MS = 20, 800


def remapper_pid():
    """The remapper's process id, or 0."""
    try:
        out = subprocess.run(["pgrep", "-f", PROCESS_PATTERN], capture_output=True, text=True).stdout.split()
        return int(out[0]) if out else 0
    except (OSError, ValueError):
        return 0


def is_paused():
    """Whether the newest press log ends paused (the remapper logs every Pause toggle)."""
    logs = paths.capture_logs()
    paused = False
    if logs:
        with open(logs[-1]) as f:
            for line in f:
                if '"toggle"' in line:
                    paused = '"paused"' in line
    return paused


def histogram(kind, metric):
    """The user's own presses from the press logs. metric: "hold" (how long a press is held) or "gap" (between the
    taps of a double). Stats only cover the charted range: long holds (seconds) would swamp the typical numbers."""
    values = []
    fields = ("held", "first_held") if metric == "hold" else ("gap",)
    for path in glob.glob(os.path.join(paths.CAPTURES, "*.jsonl")):
        with open(path) as f:
            for line in f:
                try:
                    d = json.loads(line)
                except ValueError:
                    continue
                if kind and d.get("kind") != kind:
                    continue
                for k in fields:
                    m = re.match(r"([\d.]+) ms", str(d.get(k, "")))
                    if m:
                        values.append(float(m.group(1)))
    bins = [0] * (HISTOGRAM_TOP_MS // HISTOGRAM_BIN_MS)
    for v in values:
        if v < HISTOGRAM_TOP_MS:
            bins[int(v // HISTOGRAM_BIN_MS)] += 1
    values = sorted(v for v in values if v < HISTOGRAM_TOP_MS)
    return {"bins": bins, "binMs": HISTOGRAM_BIN_MS, "top": HISTOGRAM_TOP_MS, "count": len(values),
            "median": values[len(values) // 2] if values else 0,
            "p95": values[min(len(values) - 1, int(len(values) * 0.95))] if values else 0}
