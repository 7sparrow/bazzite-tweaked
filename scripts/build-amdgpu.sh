#!/usr/bin/env bash
# Rebuild amdgpu.ko for a Bazzite (OGC) kernel with the Steam Deck private colour API
# (AMD_PLANE_* props, used by gamescope) compiled out, so amdgpu exposes the generic DRM
# COLOR_PIPELINE that KWin needs for HDR direct scanout. The kernel itself is untouched.
# Usage: build-amdgpu.sh <kernel release, e.g. 7.3.5-ogc3.1.fc45.x86_64> <out dir>
# Exit 3 = toolchain differs from the one the kernel was built with (refresh the builder, retry).
#   KERNEL_DEVEL=<dir>  kernel-devel tree (default /usr/src/kernels/<kver>; in distrobox: /run/host/...)
#   CACHE=<dir>         keep the source downloads there (default: a temp dir, deleted)
set -euo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin
KVER=$1; OUT=$(realpath -m "$2"); mkdir -p "$OUT"
DEVEL=${KERNEL_DEVEL:-/usr/src/kernels/$KVER}
[ -f "$DEVEL/.config" ] || { echo "no kernel-devel for $KVER at $DEVEL"; exit 1; }
BASE=${KVER%%-*}                                          # 7.3.5
OGC=$(sed -nE 's/^[^-]+-(ogc[0-9]+)\..*/\1/p' <<<"$KVER")  # ogc3
[ -n "$OGC" ] || { echo "$KVER is not an OGC kernel"; exit 1; }
TAG=v$BASE-$OGC
W=$(mktemp -d /var/tmp/kwin-direct-scanout-build.XXXXXX); trap 'rm -rf "$W"' EXIT
C=${CACHE:-$W}; mkdir -p "$C"

# The compiler must be the one the kernel was built with (module ABI)
want=$(sed -n 's/^CONFIG_GCC_VERSION=//p' "$DEVEL/.config")
have=$(gcc -dumpfullversion | awk -F. '{printf "%d%02d%02d", $1,$2,$3}')
[ "$want" = "$have" ] || { echo "gcc $have != kernel gcc $want "; exit 3; }

get() { [ -s "$C/$2" ] || { curl -fsSL --retry 5 --retry-all-errors -o "$C/$2.part" "$1" && mv "$C/$2.part" "$C/$2"; }; }
echo "downloading linux-$BASE + OGC patch $TAG"
get "https://cdn.kernel.org/pub/linux/kernel/v${BASE%%.*}.x/linux-$BASE.tar.xz" "linux-$BASE.tar.xz"
get "https://github.com/OpenGamingCollective/linux/releases/download/$TAG/monolithic.patch" "ogc-$TAG.patch"
find "$C" -maxdepth 1 -name 'linux-*.tar.xz' ! -name "linux-$BASE.tar.xz" -delete   # keep the cache small
find "$C" -maxdepth 1 -name 'ogc-*.patch' ! -name "ogc-$TAG.patch" -delete

cd "$W"; tar xf "$C/linux-$BASE.tar.xz"; cd "linux-$BASE"
git apply "$C/ogc-$TAG.patch"

# The one change: take the generic-colorop branch of every Steam Deck #ifdef
D=drivers/gpu/drm/amd/display/amdgpu_dm
grep -l '^#ifdef CONFIG_DRM_AMD_COLOR_STEAMDECK' $D/*.c | xargs sed -i \
  's|^#ifdef CONFIG_DRM_AMD_COLOR_STEAMDECK|#if 0 /* kwin-direct-scanout: use the generic COLOR_PIPELINE */|'
if grep -rnE '^[[:space:]]*#.*(CONFIG_DRM_AMD_COLOR_STEAMDECK|AMD_PRIVATE_COLOR)|IS_ENABLED\(CONFIG_DRM_AMD_COLOR_STEAMDECK' drivers/gpu/drm/amd; then
  echo "the option is used in a new way - this kernel's patch layout changed, needs a look"; exit 1; fi

cp "$DEVEL/.config" .config; cp "$DEVEL/Module.symvers" .
make -s olddefconfig
f(){ grep -v -e '^#' -e '^CONFIG_PAHOLE_VERSION=' -e '^CONFIG_RUSTC_LLVM_VERSION=' "$1"; }   # BTF / Rust-only version numbers, not amdgpu (C)
diff <(f "$DEVEL/.config") <(f .config) || { echo "kernel config drifted (toolchain differs)"; exit 3; }
echo "compiling amdgpu (a few minutes)"
make -s KERNELRELEASE="$KVER" modules_prepare
make -s KERNELRELEASE="$KVER" M=drivers/gpu/drm/amd/amdgpu -j"$(nproc)" modules 2>&1 | grep -v 'Skipping BTF' || true
M=drivers/gpu/drm/amd/amdgpu/amdgpu.ko
[ -f "$M" ] || { echo "compile failed"; exit 1; }
strip --strip-debug "$M"

vm=$(modinfo -F vermagic "$M"); [[ $vm == "$KVER "* ]] || { echo "wrong vermagic: $vm"; exit 1; }
! strings "$M" | grep -q AMD_PLANE_ || { echo "private props still present"; exit 1; }
cp "$M" "$OUT/amdgpu.ko"
modinfo -F depends "$M" | tr , ' ' > "$OUT/deps"
echo "$KVER" > "$OUT/kver"
echo "built $OUT/amdgpu.ko for $KVER"
