#!/usr/bin/env bash
# build-low-latency-layer.sh <commit> <out dir>: run INSIDE the base image.
# Builds the Korthos low_latency_layer (Reflex/Anti-Lag, opt-in with LOW_LATENCY_LAYER=1) from the
# author's repo at <commit> (pinned in patches/low_latency_layer/COMMIT), plus
# patches/low_latency_layer/*.patch (fix for upstream issue #39, GPU hangs). If a patch does not apply,
# the build fails: the unfixed layer can hang the GPU, so no layer is better than that one.
# Output: a /usr tree in <out dir>/root, installed by build_files/build.sh.
set -euo pipefail
C=$1; OUT=$(realpath -m "$2"); REPO=$(cd "$(dirname "$0")/.." && pwd)
source "$REPO/scripts/builder-lib.sh"
dnf_exact install --setopt=install_weak_deps=False cmake ninja-build gcc-c++ libstdc++-static \
  vulkan-headers vulkan-loader-devel git-core
W=$(mktemp -d /var/tmp/llayer.XXXXXX)
git clone -q https://github.com/Korthos-Software/low_latency_layer "$W/src"
git -C "$W/src" checkout -q "$C"
rm -rf "$OUT"; mkdir -p "$OUT"
note="upstream $C"
for p in "$REPO"/patches/low_latency_layer/*.patch; do
  git -C "$W/src" apply "$p" || { echo "$(basename "$p") does not apply to $C: not building the layer without it"; exit 1; }
  note+=" + $(basename "$p")"
done
# Vulkan-Utility-Libraries (SafeStruct), static, from Khronos at the version of the installed headers.
# Fedora's -devel has only a .so since 1.4.363, and that .so is in no runtime package: a layer linked
# to it would not load.
VUL=v$(rpm -q --qf '%{VERSION}' vulkan-headers | cut -d. -f1-3)
git clone -q --depth 1 --branch "$VUL" https://github.com/KhronosGroup/Vulkan-Utility-Libraries "$W/vul"
cmake -S "$W/vul" -B "$W/vul-build" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$W/vul-root" \
  -DBUILD_SHARED_LIBS=OFF -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DBUILD_TESTS=OFF >/dev/null
ninja -C "$W/vul-build" install >/dev/null
VULDIR=$(dirname "$(find "$W/vul-root" -name VulkanUtilityLibrariesConfig.cmake)")
# static C++ runtime: the layer loads inside Steam's runtime, whose libstdc++ is older
cmake -S "$W/src" -B "$W/build" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr \
  -DVulkanUtilityLibraries_DIR="$VULDIR" -DCMAKE_SHARED_LINKER_FLAGS="-static-libstdc++ -static-libgcc" >/dev/null
ninja -C "$W/build"
DESTDIR="$OUT/root" cmake --install "$W/build"
grep -q '"/usr/lib64/libVkLayer_KORTHOS_LowLatency.so"' "$OUT"/root/usr/share/vulkan/implicit_layer.d/low_latency_layer.json
! objdump -p "$OUT"/root/usr/lib64/libVkLayer_KORTHOS_LowLatency.so | grep -q 'NEEDED.*libstdc++' \
  || { echo "libstdc++ not static"; exit 1; }
! objdump -p "$OUT"/root/usr/lib64/libVkLayer_KORTHOS_LowLatency.so | grep -q 'NEEDED.*libVulkan[A-Za-z]*\.so' \
  || { echo "layer needs a Vulkan-Utility-Libraries .so (only in -devel): would not load"; exit 1; }
python3 -c 'import ctypes,sys; ctypes.CDLL(sys.argv[1])' "$OUT"/root/usr/lib64/libVkLayer_KORTHOS_LowLatency.so   # really loads?
echo "$note, Vulkan-Utility-Libraries $VUL static" | tee "$OUT/BUILT"; save_drift "$OUT"; find "$OUT/root" -type f; rm -rf "$W"
