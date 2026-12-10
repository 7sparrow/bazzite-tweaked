#!/usr/bin/env bash
# build-amdgpu-in-base.sh <out dir>: run INSIDE the base image. Builds amdgpu.ko with the generic
# COLOR_PIPELINE for the image's kernel into <out dir>/<kver>/ (see build-amdgpu.sh).
set -euo pipefail
OUT=$(realpath -m "$1"); HERE=$(cd "$(dirname "$0")" && pwd)
KVER=$(rpm -q --qf '%{VERSION}-%{RELEASE}.%{ARCH}\n' kernel | tail -1)
# no "dnf upgrade": the compiler must stay the one the base (and its kernel) came with
dnf5 -y -q --allowerasing --setopt=disable_excludes='*' install --setopt=install_weak_deps=False make flex bison bc elfutils-libelf-devel openssl-devel \
  perl dwarves rust rust-src bindgen-cli clang-libs binutils kmod curl xz diffutils findutils git-core >/dev/null
mkdir -p "$OUT"; rm -rf "${OUT:?}"/*
"$HERE/build-amdgpu.sh" "$KVER" "$OUT/$KVER"
