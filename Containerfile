# bazzite-tweaked: Bazzite + KWin HDR direct-scanout fixes + patched mpv/Piper + build tools.
# Built by .github/workflows/build.yml. Artifacts in out/ come from scripts/build-*.sh
# (KWin and mpv RPMs, amdgpu.ko), each built inside this same base image.
ARG BASE_IMAGE=ghcr.io/ublue-os/bazzite:stable
FROM ${BASE_IMAGE}

COPY system_files/ /
RUN --mount=type=bind,source=build_files,target=/ctx/build_files \
    --mount=type=bind,source=patches,target=/ctx/patches \
    --mount=type=bind,source=out,target=/ctx/out \
    --mount=type=bind,source=vendor,target=/ctx/vendor \
    --mount=type=tmpfs,target=/tmp \
    /ctx/build_files/build.sh

RUN bootc container lint || echo "bootc lint reported problems (non-fatal for now)"
