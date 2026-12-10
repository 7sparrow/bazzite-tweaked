# bazzite-tweaked

Bazzite (stable + testing) with:

- **KWin HDR direct scanout fixes**: the base's own KWin package rebuilt with
  `patches/kwin/<version>/` (MR !10567 port, clamp-after-encode, bug 521803 shaper skip).
  Runtime switches (defaults = the fix): `KWIN_HDRTEST_PLANE_ENCODE=curve|lut|0`, `KWIN_HDRTEST_SKIP_FIRST_LUT=1|0`.
- **amdgpu with the generic DRM COLOR_PIPELINE** (Steam Deck private colour API compiled out), built
  for the image's kernel and loaded from the initramfs by `/usr/libexec/kwin-direct-scanout/load.sh`.
  `kwin-scanout-switch stock|kwin` picks stock amdgpu (gamescope colour path) or ours for the next boot.
- `KWIN_DRM_USE_COLOR_PIPELINE=1` (`/usr/lib/environment.d/`).
- **mpv**: the base's mpv package rebuilt with `patches/mpv/<version>/` (`--bypass-kde-scaling`, mpv #18857).
- **Piper**: the Flathub Piper stays untouched; `bazzite-tweaked-piper.{path,service}` copies its python
  package to `/var/lib/bazzite-tweaked/piper/<commit>/`, applies `patches/piper/<version>/` and points Piper
  at it with a system flatpak override. Re-runs on every Piper update; if no patch set applies, the
  override is removed and stock Piper runs.
- Build tools and packages: `build_files/packages.txt`, plus luciole-nightly (Terra) and the custom EDID.

## How builds happen
`.github/workflows/build.yml` checks `ghcr.io/ublue-os/bazzite:{stable,testing}` every 4 h and rebuilds a
tag when its digest changed (also on push and by hand). KWin/mpv/amdgpu are built **inside the base image**
(`scripts/`), cached by package version + patch hash, so most rebuilds only redo the image.
Patch sets: exact version first, then newest first. A KWin/amdgpu failure fails the build (the previous
image stays); an mpv failure ships stock mpv with a warning in the run summary.

Adding a patch for a new version: put it in `patches/<pkg>/<new version>/`.

## Using it (private repo)
1. Token for pulling: a classic PAT with `read:packages`, stored for rpm-ostree:
   `/etc/ostree/auth.json` = `{"auths":{"ghcr.io":{"auth":"<base64 user:token>"}}}` (mode 600).
2. Before rebasing, remove the local versions of what the image now provides:
   `sudo ~/kwin-direct-scanout/uninstall.sh` (local amdgpu service + initramfs args),
   `rm ~/.config/environment.d/70-kwin-color-pipeline.conf`,
   `flatpak override --user --reset org.freedesktop.Piper`, `flatpak uninstall --user io.mpv.Mpv` (optional).
3. `rpm-ostree reset` (drop layered packages; the image has them) then
   `rpm-ostree rebase ostree-unverified-registry:ghcr.io/<owner>/bazzite-tweaked:stable` and reboot.
4. Back to Bazzite: `rpm-ostree rebase ostree-image-signed:docker://ghcr.io/ublue-os/bazzite:stable`.
