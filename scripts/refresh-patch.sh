#!/usr/bin/env bash
# refresh-patch.sh <package> <patch name> <old upstream diff> <new upstream diff> <out file>
# Run INSIDE the base image. Carries an upstream revision change over to one of our ported patches:
#   delta = interdiff(old upstream diff, new upstream diff)  (what upstream changed between revisions)
#   tree  = the base's <package> source (Fedora's own patches applied) + our patches before this one
#   new   = our patch + delta, applied without fuzz beyond 2 lines and with no rejects
# Then checks that our later patches still apply on top. Writes the refreshed patch (same header text)
# to <out file>. Exit 3 = delta empty (nothing to do), 4 = delta does not apply / later patch broke
# (needs a manual port; reason in <out file>.why), anything else = error.
set -euo pipefail
N=$1; NAME=$2; OLD=$(realpath "$3"); NEW=$(realpath "$4"); OUTF=$(realpath -m "$5")
REPO=$(cd "$(dirname "$0")/.." && pwd); mkdir -p "$(dirname "$OUTF")"
why() { echo "$*" > "$OUTF.why"; echo "manual port needed: $*"; exit 4; }
source "$REPO/scripts/builder-lib.sh"
"${DNF[@]}" install rpm-build patch patchutils git-core >/dev/null
VR=$(rpm -q --qf '%{VERSION}-%{RELEASE}' "$N"); V=${VR%-*}; R=${VR##*-}
T=$(mktemp -d /var/tmp/refresh.XXXXXX)
curl -fsSL --retry 5 -o "$T/$N.src.rpm" "https://kojipkgs.fedoraproject.org/packages/$N/$V/$R/src/$N-$VR.src.rpm"
rpm -i --define "_topdir $T" "$T/$N.src.rpm"
rpmbuild -bp --nodeps --define "_topdir $T" "$T/SPECS/$N.spec" > "$T/prep.log" 2>&1 || { tail -20 "$T/prep.log"; exit 1; }
SRC=$(dirname "$(find "$T/BUILD" -maxdepth 4 \( -name CMakeLists.txt -o -name meson.build \) | awk '{print length, $0}' | sort -n | head -1 | cut -d' ' -f2-)")
if [ -d "$REPO/patches/$N/$V" ]; then SET=$REPO/patches/$N/$V
else SET=$(ls -d "$REPO/patches/$N"/*/ | sed 's#/$##' | sort -rV | head -1); fi
TARGET=$SET/$NAME.patch; [ -f "$TARGET" ] || { echo "no $TARGET"; exit 1; }

interdiff "$OLD" "$NEW" > "$T/delta.diff" 2> "$T/interdiff.err" || {
  # interdiff cannot relate the two revisions (e.g. rebased onto a very different base)
  why "interdiff failed: $(head -3 "$T/interdiff.err" | tr '\n' ' ')"; }
[ -s "$T/delta.diff" ] || { echo "upstream revisions differ only in context: nothing to carry over"; exit 3; }
echo "== upstream delta: $(grep -c '^@@' "$T/delta.diff") hunk(s) in $(grep -c '^+++ ' "$T/delta.diff") file(s)"

cd "$SRC"; git init -q; git add -A; git -c user.name=b -c user.email=b@localhost commit -qm fedora
for p in "$SET"/*.patch; do
  [ "$p" = "$TARGET" ] && break
  patch -p1 -s -f < "$p" || { echo "earlier patch $(basename "$p") does not apply"; exit 1; }
done
git add -A; git -c user.name=b -c user.email=b@localhost commit -qm before --allow-empty; git tag before
patch -p1 -s -f < "$TARGET" || { echo "our $NAME does not apply to $N $V"; exit 1; }
if ! patch -p1 -f --fuzz=2 --no-backup-if-mismatch -r "$T/rej" < "$T/delta.diff" > "$T/delta.log" 2>&1; then
  why "upstream's change does not apply to our port ($(grep -E 'FAILED|can.t find file|No file to patch' "$T/delta.log" | head -3 | tr '\n' ' '))"
fi
find . -name '*.orig' -delete
git add -A
# header = the text above the first diff in our patch (what it is, its switches)
awk '/^(diff |--- )/{exit} {print}' "$TARGET" > "$OUTF"
git diff --cached --no-color before >> "$OUTF"
git -c user.name=b -c user.email=b@localhost commit -qm ours

for p in "$SET"/*.patch; do
  [[ "$p" > "$TARGET" ]] || continue
  patch -p1 -s -f --dry-run < "$p" > /dev/null 2>&1 || why "our later patch $(basename "$p") no longer applies on top"
done
echo "== refreshed $NAME: $(grep -c '^@@' "$OUTF") hunks (was $(grep -c '^@@' "$TARGET"))"
