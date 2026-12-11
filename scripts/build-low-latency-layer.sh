#!/usr/bin/env bash
# build-low-latency-layer.sh <commit> <out dir>: run INSIDE the base image.
# Builds the Korthos low_latency_layer (Reflex/Anti-Lag, opt-in with LOW_LATENCY_LAYER=1) from the
# author's repo at <commit>, plus patches/low_latency_layer/*.patch (fix for upstream issue #39,
# RDNA4 GPU hangs). If the patches no longer apply, builds plain upstream and writes WARN.
# Output: a /usr tree in <out dir>/root, installed by build_files/build.sh.
set -euo pipefail
C=$1; OUT=$(realpath -m "$2"); REPO=$(cd "$(dirname "$0")/.." && pwd)
source "$REPO/scripts/builder-lib.sh"
dnf_exact install --setopt=install_weak_deps=False cmake ninja-build gcc-c++ libstdc++-static \
  vulkan-headers vulkan-loader-devel vulkan-utility-libraries-devel git-core
W=$(mktemp -d /var/tmp/llayer.XXXXXX)
git clone -q https://github.com/Korthos-Software/low_latency_layer "$W/src"
git -C "$W/src" checkout -q "$C"
rm -rf "$OUT"; mkdir -p "$OUT"
note="upstream $C"
for p in "$REPO"/patches/low_latency_layer/*.patch; do
  if git -C "$W/src" apply --check "$p" 2>/dev/null; then
    git -C "$W/src" apply "$p"; note+=" + $(basename "$p")"
  else
    echo "low_latency_layer: $(basename "$p") no longer applies to upstream $C (fixed upstream?): built without it" | tee -a "$OUT/WARN"
  fi
done
# link Vulkan-Utility-Libraries' SafeStruct statically: Fedora's -devel ships a .so too, which CMake's
# Vulkan::SafeStruct picks, but that .so is only in the -devel package, so the layer would not load
sed -i 's|^\(\s*\)Vulkan::SafeStruct\s*$|\1/usr/lib64/libVulkanSafeStruct.a|' "$W/src/CMakeLists.txt"
grep -q '/usr/lib64/libVulkanSafeStruct.a' "$W/src/CMakeLists.txt" || { echo "SafeStruct link line not found"; exit 1; }
# static C++ runtime: the layer loads inside Steam's runtime, whose libstdc++ is older
cmake -S "$W/src" -B "$W/build" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr \
  -DCMAKE_SHARED_LINKER_FLAGS="-static-libstdc++ -static-libgcc" >/dev/null
ninja -C "$W/build"
DESTDIR="$OUT/root" cmake --install "$W/build"
grep -q '"/usr/lib64/libVkLayer_KORTHOS_LowLatency.so"' "$OUT"/root/usr/share/vulkan/implicit_layer.d/low_latency_layer.json
! objdump -p "$OUT"/root/usr/lib64/libVkLayer_KORTHOS_LowLatency.so | grep -q 'NEEDED.*libstdc++' \
  || { echo "libstdc++ not static"; exit 1; }
! objdump -p "$OUT"/root/usr/lib64/libVkLayer_KORTHOS_LowLatency.so | grep -q 'NEEDED.*libVulkan[A-Za-z]*\.so' \
  || { echo "layer needs a Vulkan-Utility-Libraries .so (only in -devel): would not load"; exit 1; }
echo "$note" | tee "$OUT/BUILT"; save_drift "$OUT"; find "$OUT/root" -type f; rm -rf "$W"
