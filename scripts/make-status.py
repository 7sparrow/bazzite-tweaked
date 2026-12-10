#!/usr/bin/python3 -I
"""make-status.py <out json>: machine-readable result of one build (one tag), from env vars set by
the workflow and the files the build steps leave in out/. Published on the 'status' branch and read
by the notifier on the PC (bazzite-tweaked-notify)."""
import json, os, sys, time

E = os.environ.get
def rd(p):
    try:
        return open(p).read().strip()
    except OSError:
        return ""

def patches(pkg):
    res = []
    for line in rd(f"out/{pkg}/STATUS").splitlines():
        b, st, d = (line.split("|", 2) + ["", ""])[:3]
        res.append({"patch": b, "status": st, "detail": d})
    return res

steps = {k[8:].lower(): v for k, v in os.environ.items() if k.startswith("OUTCOME_")}
failed = [k for k, v in steps.items() if v == "failure"]
st = {
    "tag": E("TAG"), "run_id": E("RUN_ID"), "run_url": E("RUN_URL"),
    "time": time.strftime("%Y-%m-%d %H:%M UTC", time.gmtime()),
    "result": E("JOB_STATUS"), "pushed": bool(E("PUSHED")), "image": E("PUSHED") or "",
    "failed_steps": failed,
    "base": {"version": E("BASE_VERSION"), "digest": E("DIGEST")},
    "versions": {"kwin": E("KWIN"), "mpv": E("MPV"), "kernel": E("KVER"),
                 "low_latency_layer": (E("LLSHA") or "")[:12], "lsfg_vk": E("LSFG"),
                 "xpad": (E("XPAD") or "")[:12], "plasma": E("PLASMA")},
    "kwin": {"built": rd("out/kwin/BUILT"), "stock": rd("out/kwin/STOCK"), "patches": patches("kwin")},
    "mpv": {"built": rd("out/mpv/BUILT"), "stock": rd("out/mpv/STOCK"), "patches": patches("mpv")},
    "xpad": {"built": rd("out/xpad/BUILT"), "stock": rd("out/xpad/STOCK"), "patches": patches("xpad")},
    "kstacks": {"built": rd("out/kstacks/BUILT")},
    "low_latency_layer": {"built": rd("out/llayer/BUILT"), "warn": rd("out/llayer/WARN")},
    "lsfg_vk": {"built": rd("out/lsfg/BUILT")},
    "warnings": [w for w in rd("warnings.txt").splitlines() if w],
    "upstream": {},
}
for pkg in ("kwin", "mpv"):
    try:
        st["upstream"][pkg] = json.load(open(f"out/upstream-{pkg}.json"))
    except (OSError, ValueError):
        pass
json.dump(st, open(sys.argv[1], "w"), indent=1)
print(json.dumps(st, indent=1))
