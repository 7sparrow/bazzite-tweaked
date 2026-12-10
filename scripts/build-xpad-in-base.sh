#!/usr/bin/env bash
# build-xpad-in-base.sh <xpad commit> <out dir>: run INSIDE the base image. Builds xpad.ko for the image's
# kernel from the latest xpad driver (github.com/paroj/xpad at <commit>) plus the GameSir G7 Pro 8K changes
# (vendor/xpad-g7). Verdict in <out dir>/STATUS, like the KWin/mpv patches:
#   applied  - G7 changes applied, module built
#   upstream - xpad already supports the G7 Pro 8K extras (ids + vendor-HID heartbeat): nothing applied, stock xpad
#   conflict - apply-g7.py no longer fits that xpad.c: nothing applied, stock xpad, needs a look
set -euo pipefail
C=$1; OUT=$(realpath -m "$2"); REPO=$(cd "$(dirname "$0")/.." && pwd); V=$REPO/vendor/xpad-g7
KVER=$(rpm -q --qf '%{VERSION}-%{RELEASE}.%{ARCH}\n' kernel | tail -1)
source "$REPO/scripts/builder-lib.sh"
dnf_exact install --setopt=install_weak_deps=False make gcc elfutils-libelf-devel curl python3
rm -rf "$OUT"; mkdir -p "$OUT"
W=$(mktemp -d /var/tmp/xpad.XXXXXX)
curl -fsSL --retry 5 -o "$W/xpad.c" "https://raw.githubusercontent.com/paroj/xpad/$C/xpad.c"
grep -q 'xpad_device\[\]' "$W/xpad.c" || { echo "downloaded file is not xpad.c"; exit 1; }
st() { echo "g7-paddles|$1|$2" > "$OUT/STATUS"; echo "== $1: $2"; }
if grep -qiE '0x3537, 0x10b7' "$W/xpad.c" && grep -qiE 'heartbeat|0x0f, *0xf2|0xf2, *0x' "$W/xpad.c"; then
  st upstream "xpad ${C:0:7} supports the G7 Pro 8K paddles itself — not applied, stock xpad"
  echo "xpad stock: G7 support upstream" > "$OUT/STOCK"; exit 0
fi
if ! python3 -I "$V/apply-g7.py" "$W/xpad.c" "$W/xpad_core.c" > "$W/apply.log" 2>&1; then
  cat "$W/apply.log"
  st conflict "G7 changes do not fit xpad ${C:0:7} ($(tail -1 "$W/apply.log" | cut -c1-120)) — stock xpad, needs re-porting"
  echo "xpad stock: G7 changes conflict" > "$OUT/STOCK"; exit 0
fi
cp "$V/src/xpad_g7.c" "$V/src/xpad_g7.h" "$W/"
printf 'obj-m := xpad.o\nxpad-y := xpad_core.o xpad_g7.o\n' > "$W/Makefile"
make -s -C "/usr/src/kernels/$KVER" M="$W" modules 2>&1 | grep -vE 'pahole|built with|You are using|Skipping BTF|fall through|fallthrough|\^|note: here|^\s+[0-9]+ \|' || true
[ -f "$W/xpad.ko" ] || { st conflict "G7 xpad failed to compile for $KVER — stock xpad"; echo "xpad stock: build failed" > "$OUT/STOCK"; exit 0; }
strip --strip-debug "$W/xpad.ko"
vm=$(modinfo -F vermagic "$W/xpad.ko"); [[ $vm == "$KVER "* ]] || { echo "wrong vermagic: $vm"; exit 1; }
install -Dm644 "$W/xpad.ko" "$OUT/$KVER/xpad.ko"
st applied "G7 Pro 8K paddles + extras on xpad ${C:0:7} ($(modinfo -F version "$W/xpad.ko")) for $KVER"
echo "xpad ${C:0:7} + G7 changes ($(modinfo -F version "$W/xpad.ko"))" > "$OUT/BUILT"
save_drift "$OUT"; rm -rf "$W"
