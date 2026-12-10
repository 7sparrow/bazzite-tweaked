#!/usr/bin/env bash
# Runs inside the image build (Containerfile). Inputs: /ctx/out (prebuilt RPMs + amdgpu.ko),
# /ctx/patches, /ctx/build_files. Hard failures (KWin, amdgpu) stop the build, so the last good
# image stays live. mpv/Piper failures only warn: stock mpv/Piper ship instead.
set -euo pipefail
OUT=/ctx/out
KVER=$(rpm -q --qf '%{VERSION}-%{RELEASE}.%{ARCH}\n' kernel | tail -1)
mkdir -p /usr/share/bazzite-tweaked
WARN=/usr/share/bazzite-tweaked/build-warnings
: > "$WARN"
warn() { echo "WARNING: $*"; echo "$*" >> "$WARN"; }
step() { echo; echo "=== $* ==="; }

# install the built RPMs whose names the base already has (or all, with "all")
install_built() { # dir mode
  local f n pk=()
  for f in "$1"/*.rpm; do
    n=$(rpm -qp --qf '%{NAME}' "$f")
    case $n in *-devel|*-debuginfo|*-debugsource) continue ;; esac
    if [ "$2" = all ] || rpm -q "$n" >/dev/null 2>&1; then pk+=("$f"); fi
  done
  [ ${#pk[@]} -gt 0 ] || return 1
  dnf5 -y install "${pk[@]}"
}

step "KWin with HDR scanout patches"
install_built "$OUT/kwin" installed
rpm -q kwin | grep -q tweaked || { echo "patched KWin not installed"; exit 1; }

step "mpv with bypass-kde-scaling"
if compgen -G "$OUT/mpv/*.rpm" >/dev/null && install_built "$OUT/mpv" all; then
  rpm -q mpv
else
  warn "patched mpv missing (patch did not apply?): installing stock mpv"
  dnf5 -y install mpv
fi

step "amdgpu with generic COLOR_PIPELINE for $KVER"
M=$OUT/amdgpu/$KVER
[ -f "$M/amdgpu.ko" ] || { echo "no amdgpu.ko for $KVER"; exit 1; }
D=/usr/lib/kwin-direct-scanout/$KVER
install -Dm644 "$M/amdgpu.ko" "$D/amdgpu.ko"
install -m644 "$M/deps" "$M/kver" "$D/"
cat > /usr/lib/dracut/dracut.conf.d/90-kwin-direct-scanout.conf <<EOC
# bazzite-tweaked: COLOR_PIPELINE amdgpu + its loader in the initramfs (amdgpu loads early)
install_items+=" /usr/lib/modprobe.d/kwin-direct-scanout.conf /usr/libexec/kwin-direct-scanout/load.sh $D/amdgpu.ko $D/deps $D/kver "
EOC

step "Packages"
mapfile -t PKGS < <(sed -e 's/#.*//' -e '/^\s*$/d' /ctx/build_files/packages.txt)
dnf5 -y install "${PKGS[@]}"
dnf5 -y install --enablerepo=terra --setopt=terra.includepkgs='luciole*' luciole-nightly \
  || warn "luciole-nightly (Terra) failed to install"
dnf5 -y remove vulkan-low-latency-layer || true

step "Piper patch (applied on the PC to the Flathub Piper, see piper-patch)"
mkdir -p /usr/share/bazzite-tweaked/patches
cp -r /ctx/patches/piper /usr/share/bazzite-tweaked/patches/
systemctl enable bazzite-tweaked-piper.path bazzite-tweaked-piper.service

step "initramfs for $KVER"
dracut --no-hostonly --kver "$KVER" --reproducible --zstd -v --add ostree \
  -f "/usr/lib/modules/$KVER/initramfs.img" 2>&1 | grep -E 'amdgpu|kwin-direct|edid|Creating|ERROR' || true
chmod 0600 "/usr/lib/modules/$KVER/initramfs.img"
lsinitrd "/usr/lib/modules/$KVER/initramfs.img" | grep -q "kwin-direct-scanout/$KVER/amdgpu.ko" \
  || { echo "amdgpu.ko not in initramfs"; exit 1; }

step "Cleanup"
dnf5 clean all
rm -rf /var/cache/* /var/log/* /var/lib/dnf
echo; echo "build warnings:"; cat "$WARN"
