#!/bin/sh
# bazzite-tweaked: /usr/libexec/kwin-direct-scanout/load.sh. modprobe runs this instead of loading amdgpu
# (/usr/lib/modprobe.d/kwin-direct-scanout.conf), normally inside the initramfs (build.sh adds it).
# Builds live in $D/<kernel>/ (kver file = kernel release).
# Loads the COLOR_PIPELINE build if it was made for this kernel, otherwise Bazzite's stock amdgpu.
# The GPU driver must never end up not loaded, so every failure falls through to stock.
# Only shell builtins + kmod tools: the initramfs may have no uname/cat.
D=/usr/lib/kwin-direct-scanout
log() { echo "kwin-direct-scanout: $*" > /dev/kmsg 2>/dev/null; }
read -r running < /proc/sys/kernel/osrelease
read -r cmdline < /proc/cmdline
case " $cmdline " in *" kwin_direct_scanout=off "*)
	log "kwin_direct_scanout=off on the kernel command line - using stock amdgpu"
	exec modprobe --ignore-install amdgpu ;;
esac
B=; deps=
for k in "$D"/*/kver; do   # one build per kernel in the image
	[ -r "$k" ] || continue
	read -r v < "$k"; [ "$v" = "$running" ] && B=${k%/kver}
done
[ -n "$B" ] && [ -r "$B/deps" ] && read -r deps < "$B/deps"
if [ -n "$B" ] && [ -f "$B/amdgpu.ko" ]; then
	[ -n "$deps" ] && modprobe -q --ignore-install -a $deps
	if insmod "$B/amdgpu.ko" "$@"; then
		log "loaded amdgpu with generic COLOR_PIPELINE ($running)"
		exit 0
	fi
	log "COLOR_PIPELINE amdgpu failed to load - using stock amdgpu"
else
	log "no COLOR_PIPELINE amdgpu for $running yet - using stock amdgpu"
fi
exec modprobe --ignore-install amdgpu
