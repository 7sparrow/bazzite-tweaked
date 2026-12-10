#!/usr/bin/env bash
# build-amdgpu-in-base.sh <out dir>: run INSIDE the base image. Builds amdgpu.ko with the generic
# COLOR_PIPELINE for the image's kernel into <out dir>/<kver>/ (see build-amdgpu.sh).
set -euo pipefail
OUT=$(realpath -m "$1"); HERE=$(cd "$(dirname "$0")" && pwd)
KVER=$(rpm -q --qf '%{VERSION}-%{RELEASE}.%{ARCH}\n' kernel | tail -1)
# no "dnf upgrade": the compiler must stay the one the base (and its kernel) came with
source "$HERE/builder-lib.sh"
# rust is not in the base, so "latest" could be newer than the one the kernel was built with (updates-testing):
# take the exact version from the kernel's own config ("... (Fedora 1.100.0-1.fc45)")
RUSTVR=$(sed -n 's/^CONFIG_RUSTC_VERSION_TEXT=.*(Fedora \([^)]*\)).*/\1/p' "/usr/src/kernels/$KVER/.config")
RUST=(rust rust-src); [ -n "$RUSTVR" ] && RUST=("rust-$RUSTVR" "rust-src-$RUSTVR")
echo "== kernel was built with rust ${RUSTVR:-?}: installing ${RUST[*]}"
dnf_exact install --setopt=install_weak_deps=False make flex bison bc elfutils-libelf-devel openssl-devel \
  perl dwarves "${RUST[@]}" bindgen-cli clang-libs binutils kmod curl xz diffutils findutils git-core
mkdir -p "$OUT"; rm -rf "${OUT:?}"/*
"$HERE/build-amdgpu.sh" "$KVER" "$OUT/$KVER"
save_drift "$OUT/$KVER"
