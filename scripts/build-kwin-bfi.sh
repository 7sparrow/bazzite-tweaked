#!/usr/bin/env bash
# build-kwin-bfi.sh <out dir>: run INSIDE the base image. Stages the user side of kwin-bfi (vendor/kwin-bfi) as a
# /usr tree in <out dir>/root: the frame limiter Vulkan layer (compiled here), the kwin-bfi launcher, the
# settings window (kwin-bfi-settings), kwin-bfi-floor and the example config. The KWin side is the patch
# patches/kwin/<version>/04-kwin-bfi.patch; build_files/build.sh installs this tree only if that KWin has BFI.
set -euo pipefail
OUT=$(realpath -m "$1"); REPO=$(cd "$(dirname "$0")/.." && pwd); V=$REPO/vendor/kwin-bfi
source "$REPO/scripts/builder-lib.sh"
dnf_exact install --setopt=install_weak_deps=False gcc vulkan-headers binutils
rm -rf "$OUT"; mkdir -p "$OUT"; T=$OUT/root
install -d "$T/usr/lib64" "$T/usr/share/vulkan/implicit_layer.d" "$T/usr/bin" "$T/usr/share/kwin-bfi/app/qml" "$T/usr/share/applications"
gcc -std=gnu11 -O2 -Wall -fPIC -shared -fvisibility=hidden -o "$T/usr/lib64/libVkLayer_kwin_bfi_limit.so" "$V/limiter/limiter.c" -lpthread
objdump -T "$T/usr/lib64/libVkLayer_kwin_bfi_limit.so" | grep -q vkNegotiateLoaderLayerInterfaceVersion || { echo "limiter exports no loader entry"; exit 1; }
python3 -c 'import ctypes,sys; ctypes.CDLL(sys.argv[1])' "$T/usr/lib64/libVkLayer_kwin_bfi_limit.so"   # really loads?
install -m644 "$V/limiter/VkLayer_kwin_bfi_limit.json" "$T/usr/share/vulkan/implicit_layer.d/"
install -m755 "$V/kwin-bfi" "$V/kwin-bfi-floor" "$T/usr/bin/"
install -m644 "$V/kwin-bfi.conf.example" "$T/usr/share/kwin-bfi/"
install -m755 "$V/app/main.py" "$T/usr/share/kwin-bfi/app/"; install -m644 "$V/app/conf.py" "$T/usr/share/kwin-bfi/app/"
install -m644 "$V"/app/qml/*.qml "$T/usr/share/kwin-bfi/app/qml/"
ln -s ../share/kwin-bfi/app/main.py "$T/usr/bin/kwin-bfi-settings"
install -m644 "$V/kwin-bfi-settings.desktop" "$T/usr/share/applications/"
python3 -m py_compile "$T/usr/share/kwin-bfi/app/main.py" "$T/usr/share/kwin-bfi/app/conf.py" "$T/usr/bin/kwin-bfi-floor"
find "$T" -name __pycache__ -prune -exec rm -rf {} +
echo "kwin-bfi user side: limiter layer (gcc $(rpm -q --qf '%{VERSION}' gcc), vulkan-headers $(rpm -q --qf '%{VERSION}' vulkan-headers)), launcher, settings window" | tee "$OUT/BUILT"
save_drift "$OUT"; find "$T" -type f -o -type l | sed "s#^$T##"
