# Sourced by the build scripts that run INSIDE the Bazzite base image.
# Goal: builder = the untouched Bazzite base + extra build packages, so what we compile matches the
# image exactly (Bazzite's Terra mesa + Xwayland, Qt, KF6, ...).
# 1. Bazzite disables the repos it was built from (Terra, its COPRs, ...) after building: enable
#    them all again, so matching -devel packages exist (e.g. terra-mesa mesa-libEGL-devel 26.3.1).
# 2. Lock every base package at its installed version: dnf must pick -devel versions that match
#    (Fedora's updates-archive keeps older builds).
# 3. If no exact match exists, retry unlocked and allow only harmless drift; any change to a
#    CRITICAL package fails the build. Drift is written to $DRIFT and shows in the build recap.
DNF=(dnf5 -y -q --enablerepo='*' --disablerepo='*-source' --disablerepo='*-debug*' --disablerepo='*-debuginfo')
CRITICAL='^(mesa-|terra-mesa|xorg-x11-server-Xwayland|terra-xorg-x11-server-Xwayland|qt6-|kf6-|plasma-|kwin|wayland-|libwayland|libdrm|libglvnd|libepoxy|vulkan-|glibc|gcc|libgcc|libstdc\+\+|kernel|ffmpeg|libav|libsw|libplacebo|libva|pipewire|systemd-libs)'
DRIFT=$(mktemp)
save_drift() { [ -s "$DRIFT" ] && cp "$DRIFT" "$1/DRIFT" || true; }   # call with the out dir at the end
BASE_SNAPSHOT=$(mktemp)
q() { rpm -qa --qf '%{NAME}.%{ARCH} %{EPOCHNUM}:%{VERSION}-%{RELEASE}\n' | grep -v '^gpg-pubkey' | sort; }
q > "$BASE_SNAPSHOT"
rpm -qa --qf '%{NAME}-%{EPOCHNUM}:%{VERSION}-%{RELEASE}.%{ARCH}\n' | grep -v '^gpg-pubkey' \
  | xargs dnf5 -q versionlock add >/dev/null 2>&1 || echo "versionlock unavailable: exact matching off, CRITICAL guard still on"

check_base() {
  local now changed crit
  now=$(mktemp); q > "$now"
  changed=$(comm -23 "$BASE_SNAPSHOT" "$now" | cut -d' ' -f1)
  [ -n "$changed" ] || return 0
  report() { for n in $1; do printf '%s %s -> %s\n' "$n" "$(grep "^$n " "$BASE_SNAPSHOT" | cut -d' ' -f2)" "$(grep "^$n " "$now" | cut -d' ' -f2 || echo removed)"; done; }
  crit=$(echo "$changed" | grep -E "$CRITICAL" || true)
  if [ -n "$crit" ]; then
    echo "build dependencies would change CRITICAL packages of the Bazzite base (refusing: result would not match the image):"
    report "$crit" | sed 's/^/  /'; exit 1
  fi
  echo "note: builder needed newer non-critical packages than the base has (harmless drift):"
  report "$changed" | sed 's/^/  /' | tee -a "$DRIFT"
}

# dnf_exact <dnf subcommand + args>: exact match first, then unlocked with the CRITICAL guard
dnf_exact() {
  if ! "${DNF[@]}" "$@" >/tmp/dnf.log 2>&1; then
    echo "no exact-version match for: $*  (retrying, allowing non-critical drift)"
    { grep -E 'Problem|requires' /tmp/dnf.log || true; } | sed -n '1,8s/^/  /p'   # no head: SIGPIPE + pipefail
    dnf5 -q versionlock clear >/dev/null
    "${DNF[@]}" "$@" || { echo "dnf failed:"; exit 1; }
  fi
  check_base
}
