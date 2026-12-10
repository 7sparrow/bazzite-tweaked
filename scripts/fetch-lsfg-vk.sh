#!/usr/bin/env bash
# fetch-lsfg-vk.sh <out dir> [file]: download lsfg-vk's official prebuilt tarball from the author's
# build server (default: the "Latest git version" entry, which is what this PC used) and stage it
# UNMODIFIED as a /usr tree in <out dir>/root (license CC BY-NC-ND 4.0: no changes allowed).
set -euo pipefail
OUT=$(realpath -m "$1"); B=https://builds.lsfg-vk.dev
F=${2:-$(curl -fsSL "$B/" | grep -m1 -oE 'href="lsfg-vk-[^"]+\.tar\.xz">&gt;&gt; Latest git version' | sed -E 's/href="([^"]+)".*/\1/')}
[ -n "$F" ] || { echo "could not find the latest git build on $B"; exit 1; }
rm -rf "$OUT"; mkdir -p "$OUT/root/usr"
curl -fsSL --retry 5 -o "$OUT/$F" "$B/$F"
tar xf "$OUT/$F" -C "$OUT/root/usr" --no-same-owner
for f in lib/liblsfg-vk-layer.so lib/liblsfg-vk-layer.x86.so bin/lsfg-vk-cli bin/lsfg-vk-ui \
         share/vulkan/implicit_layer.d/VkLayer_LSFGVK_frame_generation.json \
         share/vulkan/implicit_layer.d/VkLayer_LSFGVK_frame_generation.x86.json; do
  [ -f "$OUT/root/usr/$f" ] || { echo "tarball layout changed: $f missing"; exit 1; }
done
mkdir -p "$OUT/root/usr/share/licenses/lsfg-vk"
cat > "$OUT/root/usr/share/licenses/lsfg-vk/NOTICE" <<EON
lsfg-vk by PancakeTAS, https://lsfg-vk.dev - unmodified prebuilt $F from $B
License: CC BY-NC-ND 4.0, https://creativecommons.org/licenses/by-nc-nd/4.0/
Needs Lossless Scaling (Steam, "lsfg-vk" branch). Config: ~/.config/lsfg-vk/conf.toml
EON
sha=$(sha256sum "$OUT/$F" | cut -c1-12); rm -f "$OUT/$F"
echo "${F%.tar.xz} (sha256 $sha)" | tee "$OUT/BUILT"
