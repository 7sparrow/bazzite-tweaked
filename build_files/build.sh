#!/usr/bin/env bash
# Runs inside the image build (Containerfile). Inputs: /ctx/out (prebuilt pieces), /ctx/patches,
# /ctx/build_files. Writes a recap of what was applied/skipped to
# /usr/share/bazzite-tweaked/build-report.md (shown on the GitHub run page and kept in the image).
# Hard failures (KWin, amdgpu) stop the build, so the last good image stays live.
set -euo pipefail
OUT=/ctx/out
KVER=$(rpm -q --qf '%{VERSION}-%{RELEASE}.%{ARCH}\n' kernel | tail -1)
S=/usr/share/bazzite-tweaked; mkdir -p "$S"
REP=$S/build-report.md; ROWS=$(mktemp); WARNS=$(mktemp)
row()  { printf '| %s | %s | %s |\n' "$1" "$2" "$3" >> "$ROWS"; }
ok()   { row "$1" "✅ applied" "$2"; }
skip() { row "$1" "⏭️ skipped" "$2"; echo "$1: $2" >> "$WARNS"; echo "WARNING: $1: $2"; }
warn() { row "$1" "⚠️ applied with warning" "$2"; echo "$1: $2" >> "$WARNS"; echo "WARNING: $1: $2"; }
step() { echo; echo "=== $* ==="; }
built() { cat "$1/BUILT" 2>/dev/null || echo "?"; }

# install built RPMs whose names the base already has (or all, with "all")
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

patch_rows() { # out dir, label: one recap row per patch from STATUS
  [ -f "$1/STATUS" ] || return 0
  while IFS='|' read -r b st d; do
    case $st in
      applied)  row "$2 patch $b" "✅ applied" "$d" ;;
      upstream) row "$2 patch $b" "🎉 upstream — not applied" "$d"; echo "$2 patch $b: $d" >> "$WARNS" ;;
      conflict) row "$2 patch $b" "❌ conflict" "$d"; echo "$2 patch $b: $d" >> "$WARNS" ;;
    esac
  done < "$1/STATUS"
}

step "KWin with HDR scanout patches"
if [ -f "$OUT/kwin/STOCK" ]; then
  row "KWin" "🎉 stock (no patches needed)" "$(cat "$OUT/kwin/STOCK") — $(rpm -q kwin)"
else
  install_built "$OUT/kwin" installed
  rpm -q kwin | grep -q tweaked || { echo "patched KWin not installed"; exit 1; }
  ok "KWin" "$(rpm -q kwin) — $(built "$OUT/kwin")"
fi
patch_rows "$OUT/kwin" KWin
if grep -qx 'KWIN_DRM_USE_COLOR_PIPELINE=1' /usr/lib/environment.d/70-kwin-color-pipeline.conf; then
  ok "KWin colour pipeline" "KWIN_DRM_USE_COLOR_PIPELINE=1 for every login (/usr/lib/environment.d)"
else
  echo "colour pipeline env file missing"; exit 1
fi

step "mpv with bypass-kde-scaling"
if [ -f "$OUT/mpv/BUILT" ] && install_built "$OUT/mpv" all; then
  ok "mpv" "$(rpm -q mpv) — $(built "$OUT/mpv")"
elif [ -f "$OUT/mpv/STOCK" ]; then
  dnf5 -y install mpv
  if grep -q "already upstream" "$OUT/mpv/STOCK"; then row "mpv" "🎉 stock (no patches needed)" "$(cat "$OUT/mpv/STOCK")"
  else skip "mpv" "$(cat "$OUT/mpv/STOCK"): stock $(rpm -q mpv) installed"; fi
else
  dnf5 -y install mpv
  skip "mpv" "patched build failed: stock $(rpm -q mpv) installed"
fi
[ -f "$OUT/mpv/BUILT" ] && [ -f "$OUT/mpv/SOURCE" ] && while IFS= read -r l; do row "mpv source" "ℹ️ info" "$l"; done < "$OUT/mpv/SOURCE"
patch_rows "$OUT/mpv" mpv
# the KDE HDR fix on by default (system-wide; ~/.config/mpv/mpv.conf can still say no). Only when the
# installed mpv really has the option: stock mpv would reject an unknown option in its config.
if mpv --no-config --bypass-kde-scaling=yes --version >/dev/null 2>&1; then
  mkdir -p /etc/mpv
  printf '%s\n' '# bazzite-tweaked: declare HDR with KWin'"'"'s own reference white, so KDE'"'"'s SDR brightness' \
    '# slider no longer scales HDR video (mpv #18857). Turn off in ~/.config/mpv/mpv.conf: bypass-kde-scaling=no' \
    'bypass-kde-scaling=yes' >> /etc/mpv/mpv.conf
  ok "mpv KDE HDR fix default" "bypass-kde-scaling=yes in /etc/mpv/mpv.conf (override per user in ~/.config/mpv/mpv.conf)"
else
  skip "mpv KDE HDR fix default" "installed mpv has no --bypass-kde-scaling: not enabled"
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
ok "amdgpu COLOR_PIPELINE" "built for kernel $KVER (stock with karg kwin_direct_scanout=off)"

step "xpad-g7 (GameSir G7 Pro 8K paddles, latest paroj/xpad)"
if [ -f "$OUT/xpad/$KVER/xpad.ko" ]; then
  install -Dm644 "$OUT/xpad/$KVER/xpad.ko" "/usr/lib/modules/$KVER/updates/xpad.ko"
  depmod -a "$KVER"
  modinfo -k "$KVER" -n xpad | grep -q updates/xpad.ko || { echo "depmod does not prefer our xpad"; exit 1; }
  ok "xpad-g7" "$(built "$OUT/xpad")"
elif [ -f "$OUT/xpad/STOCK" ]; then
  if grep -q upstream "$OUT/xpad/STOCK"; then row "xpad-g7" "🎉 stock (G7 support upstream)" "$(cat "$OUT/xpad/STOCK")"
  else skip "xpad-g7" "$(cat "$OUT/xpad/STOCK"): stock xpad (no paddles)"; fi
else
  skip "xpad-g7" "build failed: stock xpad (no paddles)"
fi
patch_rows "$OUT/xpad" xpad

step "kstacks (Icons-only Task Manager with Stacks)"
if [ -f "$OUT/kstacks/BUILT" ]; then
  cp -a "$OUT/kstacks/root/." /
  ok "kstacks" "$(built "$OUT/kstacks")"
else
  skip "kstacks" "build failed against this Plasma: widget missing (panel shows a placeholder; pick the stock task manager or wait for a fix)"
fi

step "kwin-bfi (black frame insertion in KWin)"
# BFI is in KWin itself (patch 04-kwin-bfi); off unless ~/.config/kwin-bfi.conf turns it on
LIBKWIN=$(ls /usr/lib64/libkwin.so.6.* 2>/dev/null | head -1)
if [ -n "$LIBKWIN" ] && grep -q "BFI: dark pictures on the compute queue" "$LIBKWIN"; then
  if [ -f "$OUT/kwinbfi/BUILT" ]; then
    cp -a "$OUT/kwinbfi/root/." /
    mkdir -p /usr/share/kwin-bfi; : > /usr/share/kwin-bfi/kwin-has-bfi
    # what the settings window may offer with this KWin (same checks as the local install)
    { if grep -q "follow the frame sync" "$LIBKWIN"; then printf 'max_brightness=6.0\nframe_sync=2\n'; else printf 'max_brightness=4.0\nframe_sync=1\n'; fi
      grep -q "dark level" "$LIBKWIN" && echo "dark_level=1"; true; } > /usr/share/kwin-bfi/features
    # the settings window needs PyQt6 (also in packages.txt, but that step runs later)
    rpm -q python3-pyqt6 >/dev/null 2>&1 || dnf5 -y install python3-pyqt6
    python3 -c "import PyQt6.QtWidgets, PyQt6.QtQml, PyQt6.QtGui"
    ok "kwin-bfi" "KWin with BFI ($(rpm -q kwin)) + $(built "$OUT/kwinbfi"); use: Steam launch option kwin-bfi %command%, settings: KWin BFI in the app menu"
  else
    warn "kwin-bfi" "KWin has BFI, but the launcher/limiter/settings window failed to build: BFI only by editing ~/.config/kwin-bfi.conf"
  fi
else
  skip "kwin-bfi" "this KWin has no BFI (patch 04-kwin-bfi not applied): launcher and settings window not installed"
fi

step "Big Picture Display (KWin script)"
[ -f /usr/share/kwin/scripts/bigpicture-display/contents/ui/main.qml ] || { echo "bigpicture script missing"; exit 1; }
ok "Big Picture Display" "KWin script in /usr/share/kwin/scripts (enable/disable: System Settings > Window Management > KWin Scripts)"

step "Packages"
mapfile -t PKGS < <(sed -e 's/#.*//' -e '/^\s*$/d' /ctx/build_files/packages.txt)
dnf5 -y install "${PKGS[@]}"
ok "Packages (packages.txt)" "${#PKGS[@]} packages: ${PKGS[*]}"
# mesa-libEGL-devel: Bazzite's Mesa is Terra's and every repo excludes mesa-*, so take the -devel of
# exactly the installed Mesa from terra-mesa; refuse if any Mesa package would move.
mv=$(rpm -q --qf '%{VERSION}-%{RELEASE}' mesa-libEGL.x86_64); mbefore=$(rpm -qa 'mesa-*' | grep -v -- -devel | sort)
if dnf5 -y install --enablerepo=terra-mesa --setopt=terra-mesa.includepkgs='mesa-libEGL-devel' \
     --setopt=disable_excludes=terra-mesa "mesa-libEGL-devel-$mv.x86_64" \
   && [ "$mbefore" = "$(rpm -qa 'mesa-*' | grep -v -- -devel | sort)" ]; then
  ok "mesa-libEGL-devel" "$(rpm -q mesa-libEGL-devel) (Terra, matches Mesa $mv)"
else
  [ "$mbefore" = "$(rpm -qa 'mesa-*' | grep -v -- -devel | sort)" ] || { echo "Mesa changed while adding mesa-libEGL-devel"; exit 1; }
  skip "mesa-libEGL-devel" "no Terra mesa-libEGL-devel $mv available"
fi
if dnf5 -y install --enablerepo=terra --setopt=terra.includepkgs='luciole*' luciole-nightly; then
  ok "Luciole (Terra)" "$(rpm -q luciole-nightly)"
else
  skip "Luciole (Terra)" "install from Terra failed"
fi

step "low_latency_layer (Korthos, author's repo + issue #39 fix)"
dnf5 -y remove vulkan-low-latency-layer || true   # Bazzite's package, replaced by the author's build
if [ -f "$OUT/llayer/BUILT" ]; then
  cp -a "$OUT/llayer/root/." /
  if [ -f "$OUT/llayer/WARN" ]; then warn "low_latency_layer" "$(built "$OUT/llayer"); $(tr '\n' ' ' < "$OUT/llayer/WARN")"
  else ok "low_latency_layer" "$(built "$OUT/llayer")"; fi
else
  skip "low_latency_layer" "build failed: not installed (Bazzite's package was removed)"
fi

step "lsfg-vk (official prebuilt, unmodified)"
if rpm -q lsfg-vk >/dev/null 2>&1; then dnf5 -y remove lsfg-vk; fi
if [ -f "$OUT/lsfg/BUILT" ]; then
  cp -a "$OUT/lsfg/root/." /
  ok "lsfg-vk" "$(built "$OUT/lsfg") from builds.lsfg-vk.dev, 64 + 32-bit layer"
else
  skip "lsfg-vk" "download failed: not installed"
fi

step "Klutch (input remapper, vendor/klutch)"
KL=/usr/share/klutch
mkdir -p "$KL"; cp -a /ctx/vendor/klutch/. "$KL/"
# image layout: the root helper lives in /usr/libexec (/usr/local is not part of an image)
install -m 755 "$KL/packaging/klutch-pad" /usr/libexec/klutch-pad
sed -i 's#/usr/local/libexec/klutch-pad#/usr/libexec/klutch-pad#g' "$KL/klutch/pad_hider.py" "$KL/packaging/klutch-unhide-later" \
  "$KL/packaging/udev/71-klutch-hide-pad.rules" "$KL/packaging/klutch-pad"
for r in 70-klutch-uhid 71-klutch-hide-pad 72-klutch-elite-paddles; do
  install -m 644 "$KL/packaging/udev/$r.rules" "/usr/lib/udev/rules.d/$r.rules"
done
echo uhid > /usr/lib/modules-load.d/klutch-uhid.conf
# show/hide the pad without a password: any admin (wheel) account, no user names baked in
printf '# Klutch: show/hide the controller from Steam without a password prompt (admins only).\n%%wheel ALL=(root) NOPASSWD: /usr/libexec/klutch-pad hide, /usr/libexec/klutch-pad unhide\n' > /etc/sudoers.d/klutch
chmod 440 /etc/sudoers.d/klutch; visudo -cf /etc/sudoers.d/klutch
sed -e "s#@KLUTCH_DIR@#$KL#g" "$KL/packaging/klutch.service" > /usr/lib/systemd/user/klutch.service
sed -e "s#@KLUTCH_DIR@#$KL#g" "$KL/packaging/klutch.desktop" > /usr/share/applications/klutch.desktop
install -Dm644 "$KL/packaging/klutch.svg" /usr/share/icons/hicolor/scalable/apps/klutch.svg
python3 -c "import PyQt6.QtQml, PyQt6.QtSvg, evdev, jeepney, PIL" && python3 -m py_compile "$KL"/klutch/*.py
ok "Klutch" "/usr/share/klutch (start: app menu or systemctl --user enable --now klutch); helper /usr/libexec/klutch-pad, sudo rule for %wheel"

step "Piper patch (applied on the PC to the Flathub Piper, see piper-patch)"
mkdir -p "$S/patches"; cp -r /ctx/patches/piper "$S/patches/"
systemctl enable bazzite-tweaked-piper.path bazzite-tweaked-piper.service
ok "Piper patches" "patch sets $(ls /ctx/patches/piper | tr '\n' ' ')shipped; applied on the PC on each Piper update (check: systemctl status bazzite-tweaked-piper)"

step "Kernel arguments (kargs.d)"
ka=$(cat /usr/lib/bootc/kargs.d/2?-bazzite-tweaked-*.toml | sed -n 's/^kargs = \[\(.*\)\]/\1/p' | tr -d '"' | tr ',' ' ' | xargs)
ok "Kernel arguments" "$ka"

step "Build notifications (KDE, per user)"
systemctl --global enable bazzite-tweaked-notify.timer
ok "Build notifications" "bazzite-tweaked-notify.timer: after login + every 30 min, for the tag you run; new images are staged automatically (Restart now button); bazzite-tweaked-status in a terminal"

step "initramfs for $KVER"
dracut --no-hostonly --kver "$KVER" --reproducible --zstd -v --add ostree \
  -f "/usr/lib/modules/$KVER/initramfs.img" 2>&1 | grep -E 'amdgpu|kwin-direct|edid|Creating|ERROR' || true
chmod 0600 "/usr/lib/modules/$KVER/initramfs.img"
lsinitrd "/usr/lib/modules/$KVER/initramfs.img" > /tmp/initrd.list
grep -q "kwin-direct-scanout/$KVER/amdgpu.ko" /tmp/initrd.list || { echo "amdgpu.ko not in initramfs"; exit 1; }
if grep -q "firmware/edid/edid.bin" /tmp/initrd.list && grep -q 'drm.edid_firmware=DP-1:edid/edid.bin' /usr/lib/bootc/kargs.d/20-bazzite-tweaked-edid.toml; then
  ok "Custom EDID" "edid.bin in initramfs + karg drm.edid_firmware=DP-1:edid/edid.bin (kargs.d)"
else warn "Custom EDID" "edid.bin or its kernel argument missing"; fi

step "Builder drift"
drift=$(cat "$OUT"/kwin/DRIFT "$OUT"/mpv/DRIFT "$OUT"/llayer/DRIFT "$OUT"/amdgpu/*/DRIFT "$OUT"/xpad/DRIFT "$OUT"/kstacks/DRIFT "$OUT"/kwinbfi/DRIFT 2>/dev/null | sort -u | tr '\n' ';' || true)
if [ -n "$drift" ]; then warn "Build environment" "no exact -devel match for some non-critical libs, compiled against newer: $drift"
else ok "Build environment" "everything compiled against the exact package versions of this Bazzite base"; fi

step "Cleanup"
dnf5 clean all
rm -rf /var/cache/* /var/log/* /var/lib/dnf

{
  echo "## bazzite-tweaked build recap"
  echo
  echo "Base: $(. /usr/lib/os-release; echo "${PRETTY_NAME:-?} ${VERSION:-}") — kernel $KVER — built $(date -u '+%Y-%m-%d %H:%M UTC')"
  echo
  echo "| Component | Result | Details |"
  echo "|---|---|---|"
  cat "$ROWS"
  echo
  if [ -s "$WARNS" ]; then echo "**Needs attention:**"; sed 's/^/- /' "$WARNS"; else echo "Everything applied."; fi
} > "$REP"
cp "$WARNS" "$S/build-warnings"
echo; cat "$REP"
