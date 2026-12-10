#!/usr/bin/python3 -I
"""upstream-status.py <package> <version> <patches dir> <out json>
For each patch listed in patches/<package>/UPSTREAM, look up its upstream counterpart and decide
whether that fix is already part of <version>. Used when a patch no longer applies: with evidence,
the patch is skipped as 'upstream' instead of failing the build. Runs on the CI runner."""
import json, re, sys, urllib.request

pkg, version, pdir, out = sys.argv[1:5]
KW = "https://invent.kde.org/api/v4/projects/plasma%2Fkwin"

def get(url):
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "bazzite-tweaked-ci", "Accept": "application/json"})
        return json.load(urllib.request.urlopen(req, timeout=20))
    except Exception as e:
        return {"_error": str(e)}

def vkey(v):
    return [int(x) for x in re.findall(r"\d+", v)]

res = {}
try:
    lines = open(f"{pdir}/UPSTREAM").read().splitlines()
except FileNotFoundError:
    lines = []
for line in lines:
    if line.lstrip().startswith("#"):
        continue
    line = line.split()
    if len(line) < 2:
        continue
    name, ref = line[0], line[1]
    info = {"ref": ref, "included": False, "state": "unknown", "detail": ""}
    if ref.startswith("mr:"):
        m = get(f"{KW}/merge_requests/{ref[3:]}")
        if "iid" in m:
            info["state"] = m["state"]
            info["detail"] = f"KWin MR !{m['iid']} {m['state']}: {m['title'][:80]}"
            sha = m.get("merge_commit_sha") or m.get("squash_commit_sha")
            if m["state"] == "merged" and sha:
                tags = get(f"{KW}/repository/commits/{sha}/refs?type=tag&per_page=100")
                names = [t["name"] for t in tags] if isinstance(tags, list) else []
                hit = [t for t in names if t.startswith("v") and vkey(t) and vkey(t)[:3] <= vkey(version)[:3]]
                info["included"] = bool(hit)
                info["detail"] += f" (merged {m['merged_at'][:10]}, first in {sorted(names, key=vkey)[0] if names else 'no release yet'})"
    elif ref.startswith("bug:"):
        b = get(f"https://bugs.kde.org/rest/bug/{ref[4:]}")
        if "bugs" in b:
            b = b["bugs"][0]
            info["state"] = f"{b['status']} {b['resolution']}".strip()
            info["detail"] = f"KDE bug {ref[4:]} {info['state']}: {b['summary'][:80]}"
            # fixed upstream; the patch not applying any more is then the expected sign
            info["included"] = b["resolution"] == "FIXED"
    elif ref.startswith("gh:"):
        repo, num = ref[3:].split("#")
        p = get(f"https://api.github.com/repos/{repo}/pulls/{num}")
        if "number" in p:
            info["state"] = "merged" if p.get("merged_at") else p["state"]
            info["detail"] = f"{repo} PR #{num} {info['state']}: {p['title'][:80]}"
            sha = p.get("merge_commit_sha")
            if p.get("merged_at") and sha:
                # is the merge commit part of the release tag v<version>?
                c = get(f"https://api.github.com/repos/{repo}/compare/{sha}...v{version}")
                info["included"] = c.get("status") in ("ahead", "identical")
                info["detail"] += f" (merged {p['merged_at'][:10]}; {'in' if info['included'] else 'not in'} v{version})"
    else:
        info["detail"] = "our own patch, no upstream counterpart"
    res[name] = info
json.dump(res, open(out, "w"), indent=1)
for k, v in res.items():
    print(f"{k}: {'INCLUDED' if v['included'] else 'not included'} — {v['detail']}")
