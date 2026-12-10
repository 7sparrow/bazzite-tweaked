#!/usr/bin/env bash
# build-rpm.sh <package> <out dir> <on-conflict: fail|skip> [upstream json]
# Rebuilds the base image's own version of <package> (installed version, else what its repos offer)
# from the Fedora source RPM, adding our patches from patches/<package>/<version>/ (exact version,
# else the newest set). Run INSIDE the base image so it matches the image's libraries exactly.
# Every patch is judged on its own, against the source with Fedora's own patches applied:
#   applied   - applies cleanly: used
#   upstream  - already in this version (reverse-applies), or doesn't apply and upstream-status.py
#               found the upstream fix included: NOT used, reported
#   conflict  - doesn't apply and no upstream fix found: fail (KWin) or ship stock (mpv), reported
# Outputs in <out dir>: RPMs, STATUS (patch|status|detail lines), BUILT, or STOCK (= no rebuild needed/possible),
# SOURCE (notes from an optional scripts/source-<package>.sh hook, which may swap the upstream source,
# e.g. mpv is built from its latest GitHub release instead of Fedora's tarball).
set -euo pipefail
N=$1; OUT=$(realpath -m "$2"); POLICY=${3:-fail}; UP=${4:-}; REPO=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$OUT"; rm -f "$OUT"/*.rpm "$OUT"/STATUS "$OUT"/BUILT "$OUT"/STOCK "$OUT"/DRIFT "$OUT"/SOURCE
VR=$(rpm -q --qf '%{VERSION}-%{RELEASE}' "$N" 2>/dev/null) || \
VR=$(dnf5 -q repoquery --latest-limit 1 --arch x86_64,noarch --qf '%{version}-%{release}\n' "$N" | tail -1)
V=${VR%-*}; R=${VR##*-}
if [ -f "$REPO/scripts/source-$N.sh" ]; then echo "== $N: Fedora's $VR source RPM, used for its spec (scripts/source-$N.sh picks the source)"
else echo "== $N $VR"; fi
source "$REPO/scripts/builder-lib.sh"
dnf_exact install rpm-build dnf5-plugins patch
T=$(mktemp -d /var/tmp/rpmbuild.XXXXXX)
curl -fsSL --retry 5 -o "$T/$N.src.rpm" "https://kojipkgs.fedoraproject.org/packages/$N/$V/$R/src/$N-$VR.src.rpm"
rpm -i --define "_topdir $T" "$T/$N.src.rpm"
SPEC=$T/SPECS/$N.spec
if [ -f "$REPO/scripts/source-$N.sh" ]; then source "$REPO/scripts/source-$N.sh"; fi   # may change V/R/SPEC
cp "$SPEC" "$SPEC.orig"
grep -q '^%autosetup.*-p1' "$SPEC" || { echo "spec does not use %autosetup -p1: patch hook needs updating"; exit 1; }
dnf_exact builddep "$SPEC"

if [ -d "$REPO/patches/$N/$V" ]; then SET=$REPO/patches/$N/$V
else SET=$(ls -d "$REPO/patches/$N"/*/ | sed 's#/$##' | sort -rV | head -1); fi
setname=$(basename "$SET"); [ "$setname" = "$V" ] || setname="$setname (no set for $V, trying newest)"
echo "== patch set $setname"

# Fedora's tree (its own patches applied) to test ours against
rpmbuild -bp --nodeps --define "_topdir $T" "$SPEC" > "$T/prep.log" 2>&1 || { tail -20 "$T/prep.log"; exit 1; }
SRC=$(find "$T/BUILD" -maxdepth 4 \( -name CMakeLists.txt -o -name meson.build \) | awk '{print length, $0}' | sort -n | head -1 | cut -d' ' -f2-)
SRC=$(dirname "$SRC"); echo "== source tree $SRC"

upstream() { # patch name -> "detail" if upstream says included
  [ -n "$UP" ] && [ -f "$UP" ] || return 0
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])).get(sys.argv[2]) or {}; print(d.get("detail","") if d.get("included") else "")' "$UP" "$1"
}
st() { echo "$1|$2|$3" >> "$OUT/STATUS"; printf '   %-36s %-9s %s\n' "$1" "$2" "$3"; }
applied=(); conflicts=0
for p in "$SET"/*.patch; do
  b=$(basename "$p" .patch)
  if patch -d "$SRC" -p1 -s -f --dry-run < "$p" >/dev/null 2>&1; then
    patch -d "$SRC" -p1 -s -f < "$p"; applied+=("$p"); st "$b" applied "applies to $N $V"
  elif patch -d "$SRC" -p1 -s -f -R --dry-run < "$p" >/dev/null 2>&1; then
    st "$b" upstream "already contained in $N $V — not applied"
  else
    ev=$(upstream "$b")
    if [ -n "$ev" ]; then st "$b" upstream "no longer applies and upstream has it: $ev — not applied, please check it works"
    else st "$b" conflict "does not apply to $N $V and no upstream fix found — needs re-porting"; conflicts=$((conflicts+1)); fi
  fi
done

if [ "$conflicts" -gt 0 ]; then
  if [ "$POLICY" = fail ]; then echo "$N: $conflicts patch(es) conflict — failing (previous image stays)"; exit 1; fi
  echo "$N $VR stock: $conflicts patch(es) conflict" > "$OUT/STOCK"; echo "== shipping stock $N"; exit 0
fi
if [ ${#applied[@]} -eq 0 ] && [ -z "${BUILD_WITHOUT_PATCHES:-}" ]; then   # a source hook may want its newer source anyway
  echo "$N $VR stock: all patches already upstream" > "$OUT/STOCK"; echo "== nothing to apply: stock $N"; exit 0
fi

cp "$SPEC.orig" "$SPEC"
sed -i "0,/^Release:.*/s//Release: ${R%.fc[0-9]*}.100.tweaked%{?dist}/" "$SPEC"
i=9000; lines=
for p in "${applied[@]}"; do cp "$p" "$T/SOURCES/"; lines+="Patch$i: $(basename "$p")\n"; i=$((i+1)); done
sed -i "0,/^Release:.*/s//&\n${lines%\\n}/" "$SPEC"
echo "== building $N $VR with ${#applied[@]} patch(es) ($(nproc) cpus)"
grep -nE '^(Release|Patch9)' "$SPEC"
rpmbuild -bb --nocheck --define "_topdir $T" --define 'debug_package %{nil}' "$SPEC" > "$T/build.log" 2>&1 \
  || { tail -60 "$T/build.log"; exit 1; }
find "$T/RPMS" -name '*.rpm' ! -name '*-debug*' -exec cp {} "$OUT/" \;
echo "$N $VR + ${#applied[@]} patch(es) from set $setname" > "$OUT/BUILT"; save_drift "$OUT"
ls "$OUT"; rm -rf "$T"
