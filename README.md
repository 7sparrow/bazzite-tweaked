# bazzite-tweaked

Bazzite (stable + testing) with:

- **KWin HDR direct scanout fixes**: the base's own KWin package rebuilt with
  `patches/kwin/<version>/` (MR !10567 port, clamp-after-encode, bug 521803 shaper skip,
  matrix-scale: SDR fullscreen windows keep their colours on an HDR screen).
  Runtime switches (defaults = the fix): `KWIN_HDRTEST_PLANE_ENCODE=curve|lut|0`, `KWIN_HDRTEST_SKIP_FIRST_LUT=1|0`,
  `KWIN_HDRTEST_MATRIX_SCALE=1|0`.
- **amdgpu with the generic DRM COLOR_PIPELINE** (Steam Deck private colour API compiled out), built
  for the image's kernel and loaded from the initramfs by `/usr/libexec/kwin-direct-scanout/load.sh`.
  `kwin-scanout-switch stock|kwin` picks stock amdgpu (gamescope colour path) or ours for the next boot.
- `KWIN_DRM_USE_COLOR_PIPELINE=1` (`/usr/lib/environment.d/`).
- **mpv**: the latest mpv **release from GitHub** (mpv-player/mpv) with `patches/mpv/<version>/`
  (`--bypass-kde-scaling`, mpv #18857; **on by default** via `/etc/mpv/mpv.conf`, `bypass-kde-scaling=no` in
  `~/.config/mpv/mpv.conf` turns it off), packaged with Fedora's spec (`scripts/source-mpv.sh`): Fedora's own
  patches are kept only while they apply; if the release needs a newer libplacebo than Bazzite has, that
  libplacebo release is linked into mpv statically (the system libplacebo is untouched). If the exact ffmpeg
  -devel for Bazzite's ffmpeg is gone from fedora-multimedia, the same major.minor headers are used and mpv
  links against Bazzite's own ffmpeg libraries. If the fix is upstream, the GitHub release is built unpatched.
- **Piper**: the Flathub Piper stays untouched; `bazzite-tweaked-piper.{path,service}` copies its python
  package to `/var/lib/bazzite-tweaked/piper/<commit>/`, applies `patches/piper/<version>/` and points Piper
  at it with a system flatpak override. Re-runs on every Piper update; if no patch set applies, the
  override is removed and stock Piper runs.
- **low_latency_layer** (Korthos Reflex/Anti-Lag, opt-in `LOW_LATENCY_LAYER=1`): built from the author's
  repo at the commit in `patches/low_latency_layer/COMMIT` with the issue #39 GPU hang fix, replacing Bazzite's
  package. Never shipped without the fix: if it stops applying, the image has no layer and the run warns.
- **lsfg-vk**: the author's official prebuilt "latest git version" from builds.lsfg-vk.dev, unmodified
  (CC BY-NC-ND 4.0), 64- and 32-bit layers, lsfg-vk-ui/cli.
- **xpad-g7** (GameSir G7 Pro 8K paddles + extras): latest github.com/paroj/xpad + `vendor/xpad-g7`, built per
  kernel into `/usr/lib/modules/<kver>/updates/`. Verdict like the patches: applied / upstream (stock xpad) /
  conflict (stock xpad, no paddles). `g7_extras=0` module option turns the extras off.
- **kstacks** (Icons-only Task Manager with Stacks, `org.kde.plasma.icontasks.kstacks2`): `vendor/kstacks`,
  compiled against the image's exact Plasma every build.
- **kwin-bfi** (black frame insertion in the KDE desktop): patch `04-kwin-bfi` in the KWin set (a fullscreen game
  strobes through the display hardware, black refreshes from a compute queue), **off unless
  `~/.config/kwin-bfi.conf` turns it on**. User side from `vendor/kwin-bfi`: `kwin-bfi %command%` (Steam launch
  option), the settings window `kwin-bfi-settings` (app menu: KWin BFI; per-game settings, live), the frame
  limiter layer `VK_LAYER_KWIN_BFI_limit` (acts only for games started with `kwin-bfi` or added in the settings
  window; `DISABLE_KWIN_BFI_LIMIT=1` turns it off), `kwin-bfi-floor` (switches a game between dark floors with
  their colour curves) and `/usr/share/kwin-bfi/kwin-bfi.conf.example`. Installed only when the built KWin has BFI.
- **Big Picture Display** KWin script (`/usr/share/kwin/scripts/bigpicture-display`), enabled per user in
  System Settings > KWin Scripts.
- **Klutch** input remapper (`vendor/klutch` → `/usr/share/klutch`, user unit `klutch.service`, udev rules,
  `/usr/libexec/klutch-pad`, sudo rule for `%wheel`), with its controller line art (GameSir/Valve, see `vendor/klutch/VENDORED.md`).
- Build tools and packages: `build_files/packages.txt`, plus luciole-nightly (Terra) and the custom EDID.

## Build recap
Every run page shows a recap per tag: what was applied, skipped or warned, versions, and which pieces were
rebuilt or reused. The same recap is in the image: `cat /usr/share/bazzite-tweaked/build-report.md`.

## Notifications and status
Every build (stable and testing alike) publishes `status/<tag>.json` on the `status` branch. On the PC,
`bazzite-tweaked-notify.timer` (user, after login + every 30 min) stages a new image right away
(`rpm-ostree upgrade`; off: `echo 0 > ~/.config/bazzite-tweaked/autostage`) and shows a KDE notification for each new build of
the tag you run: new image or failure, what changed (KWin/mpv/kernel/...), patches that are upstream now
(dropped automatically) or conflict. `bazzite-tweaked-status` prints both tags plus the booted recap.

Patches are judged one by one (`scripts/build-rpm.sh`): applied / already upstream (not applied) /
conflict. Upstream links in `patches/<pkg>/UPSTREAM` (`scripts/upstream-status.py` checks KDE GitLab,
bugs.kde.org, GitHub). KWin conflict without an upstream fix = build fails (current image stays);
mpv conflict = stock mpv. When every KWin patch is upstream, stock KWin is used.

## How builds happen
`.github/workflows/build.yml` checks `ghcr.io/ublue-os/bazzite:{stable,testing}` every 30 min and rebuilds a
tag when its digest changed (also on push and by hand). KWin/mpv/amdgpu are built **inside the base image**
(`scripts/`), cached by package version + patch hash, so most rebuilds only redo the image.
Patch sets: exact version first, then newest first. A KWin/amdgpu failure fails the build (the previous
image stays); an mpv failure ships stock mpv with a warning in the run summary.

Adding a patch for a new version: put it in `patches/<pkg>/<new version>/`.

## Using it
1. The repo and image are public: no token needed.
2. Before rebasing, remove the local versions of what the image now provides:
   `sudo ~/kwin-direct-scanout/uninstall.sh` (local amdgpu service + initramfs args),
   `rm ~/.config/environment.d/70-kwin-color-pipeline.conf`,
   `flatpak override --user --reset org.freedesktop.Piper`, `flatpak uninstall --user io.mpv.Mpv` (optional).
3. Local EDID setup is in the image now (file, initramfs, karg via kargs.d): after the rebase
   `rpm-ostree initramfs --disable` and delete the local kargs the image now sets (`drm.edid_firmware=...`, `firmware_class.path=/etc/firmware`,
   `amdgpu.ppfeaturemask`, `amdgpu.mcbp`, `bluetooth.disable_ertm`, `clearcpuid`), see `/usr/lib/bootc/kargs.d/`.
4. `rpm-ostree reset` (drop layered packages; the image has them) then
   `rpm-ostree rebase ostree-unverified-registry:ghcr.io/<owner>/bazzite-tweaked:stable` and reboot.
5. Back to Bazzite: `rpm-ostree rebase ostree-image-signed:docker://ghcr.io/ublue-os/bazzite:stable`.
