#!/usr/bin/env bash
# build-rpm.sh <package> <out dir>
# Rebuilds the base image's own version of <package> (installed version, else the version its
# repos offer) from the Fedora source RPM with patches/<package>/<version>/*.patch added.
# Run INSIDE the base image so it links against exactly the image's libraries (Qt for KWin).
# Patch sets are tried exact version first, then newest first (prep only, cheap).
# Exit 2 = no patch set applies.
set -euo pipefail
N=$1; OUT=$(realpath -m "$2"); REPO=$(cd "$(dirname "$0")/.." && pwd)
VR=$(rpm -q --qf '%{VERSION}-%{RELEASE}' "$N" 2>/dev/null) || \
VR=$(dnf5 -q repoquery --latest-limit 1 --arch x86_64,noarch --qf '%{version}-%{release}\n' "$N" | tail -1)
V=${VR%-*}; R=${VR##*-}
echo "== $N $VR"
# Throwaway builder: Bazzite's own mesa/Xwayland block Fedora's -devel packages, so let dnf swap them
# here (--allowerasing, no excludes). Qt must stay the base's exact version (KWin uses Qt private API).
DNF=(dnf5 -y -q --allowerasing --setopt=disable_excludes='*')
QT0=$(rpm -q --qf '%{VERSION}-%{RELEASE}' qt6-qtbase 2>/dev/null || echo none)
"${DNF[@]}" install rpm-build dnf5-plugins >/dev/null
T=$(mktemp -d /var/tmp/rpmbuild.XXXXXX)
curl -fsSL --retry 5 -o "$T/$N.src.rpm" "https://kojipkgs.fedoraproject.org/packages/$N/$V/$R/src/$N-$VR.src.rpm"
rpm -i --define "_topdir $T" "$T/$N.src.rpm"
SPEC=$T/SPECS/$N.spec; cp "$SPEC" "$SPEC.orig"
grep -q '^%autosetup.*-p1' "$SPEC" || { echo "spec does not use %autosetup -p1: patch hook needs updating"; exit 1; }

sets=()
[ -d "$REPO/patches/$N/$V" ] && sets+=("$REPO/patches/$N/$V")
for d in $(ls -d "$REPO/patches/$N"/*/ | sed 's#/$##' | sort -rV); do [ "$d" = "$REPO/patches/$N/$V" ] || sets+=("$d"); done
use=
for s in "${sets[@]}"; do
  cp "$SPEC.orig" "$SPEC"
  sed -i "0,/^Release:.*/s//Release: ${R%.fc[0-9]*}.100.tweaked%{?dist}/" "$SPEC"
  i=9000; lines=
  for p in "$s"/*.patch; do cp "$p" "$T/SOURCES/"; lines+="Patch$i: $(basename "$p")\n"; i=$((i+1)); done
  sed -i "0,/^Release:.*/s//&\n${lines%\\n}/" "$SPEC"
  "${DNF[@]}" builddep "$SPEC" >/dev/null
  QT1=$(rpm -q --qf '%{VERSION}-%{RELEASE}' qt6-qtbase 2>/dev/null || echo none)
  [ "$QT0" = "$QT1" ] || { echo "build deps changed Qt $QT0 -> $QT1: the result would not fit the image"; exit 1; }
  if rpmbuild -bp --nodeps --define "_topdir $T" "$SPEC" >"$T/prep.log" 2>&1; then use=$s; break; fi
  echo "patch set $(basename "$s") does not apply:"; tail -5 "$T/prep.log"
done
[ -n "$use" ] || { echo "no patch set applies to $N $VR"; exit 2; }
echo "== building $N $VR with patch set $(basename "$use") ($(nproc) cpus)"
grep -nE '^(Release|Patch9)' "$SPEC"
rpmbuild -bb --nocheck --define "_topdir $T" --define 'debug_package %{nil}' "$SPEC" > "$T/build.log" 2>&1 \
  || { tail -60 "$T/build.log"; exit 1; }
mkdir -p "$OUT"; rm -f "$OUT"/*.rpm
find "$T/RPMS" -name '*.rpm' ! -name '*-debug*' -exec cp {} "$OUT/" \;
echo "$N $VR patchset=$(basename "$use")" > "$OUT/BUILT"
ls "$OUT"; rm -rf "$T"
