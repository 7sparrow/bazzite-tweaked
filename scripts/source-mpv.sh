# source-mpv.sh: sourced by build-rpm.sh right after Fedora's mpv source RPM is unpacked.
# mpv is built from the latest mpv RELEASE on GitHub, not Fedora's tarball (Fedora can be a release
# behind). Fedora's spec is kept for its build options, file lists and dependencies:
#   - Source0 -> github.com/mpv-player/mpv tag (override with MPV_TAG=v0.x.y)
#   - Fedora's own patches: kept if they still apply, dropped (and reported) if they don't
#   - if the release needs a newer libplacebo than the base has, that libplacebo release is
#     bundled as a static meson subproject: it lives inside mpv only, the system libplacebo
#     (used by ffmpeg and others) is not touched.
# In: T SPEC N V R OUT. Out: V R (new version), $OUT/SOURCE (notes for the recap).
# newest release tag (vX.Y.Z, no -rc) straight from git: no GitHub API, so no rate limit on shared CI runners
latest_tag() { git ls-remote --tags --refs "https://github.com/$1.git" 'v*' | sed 's#.*refs/tags/##' \
  | grep -E '^v[0-9]+(\.[0-9]+)+$' | sort -V | tail -1; }
TAG=${MPV_TAG:-$(latest_tag mpv-player/mpv)}
[ -n "$TAG" ] || { echo "could not find mpv's latest release tag"; exit 1; }
NV=${TAG#v}
echo "== mpv source: GitHub $TAG (Fedora's package is $V)"
echo "mpv $TAG from github.com/mpv-player/mpv (Fedora's package: $V)" > "$OUT/SOURCE"
curl -fsSL --retry 5 -o "$T/SOURCES/mpv-$NV.tar.gz" "https://github.com/mpv-player/mpv/archive/$TAG/mpv-$NV.tar.gz"
GT=$(mktemp -d); tar -xzf "$T/SOURCES/mpv-$NV.tar.gz" -C "$GT"; GSRC=$(echo "$GT"/mpv-*)

# Fedora's patches against the GitHub tree
for pl in $(grep -oE '^Patch[0-9]+:' "$SPEC" | tr -d :); do
  pf=$(awk -v k="$pl:" '$1==k {print $2}' "$SPEC"); pf=$(basename "$pf")
  if patch -d "$GSRC" -p1 -s -f --dry-run < "$T/SOURCES/$pf" >/dev/null 2>&1; then
    echo "   Fedora patch $pf: applies, kept"
  else
    if patch -d "$GSRC" -p1 -s -f -R --dry-run < "$T/SOURCES/$pf" >/dev/null 2>&1; then why="already in $TAG"
    else why="does not apply to $TAG (usually: upstream has it in a newer form)"; fi
    sed -i "/^$pl:/d" "$SPEC"; echo "   Fedora patch $pf: dropped, $why"
    echo "Fedora patch $pf dropped: $why" >> "$OUT/SOURCE"
  fi
done

# libplacebo
need=$(grep -oP "dependency\('libplacebo',\s*version:\s*'>=\s*\K[0-9.]+" "$GSRC/meson.build" || true)
have=$(rpm -q --qf '%{VERSION}' libplacebo 2>/dev/null || dnf5 -q repoquery --latest-limit 1 --qf '%{version}\n' libplacebo | tail -1)
if [ -n "$need" ] && [ "$(printf '%s\n%s\n' "$need" "$have" | sort -V | head -1)" != "$need" ]; then
  LTAG=${LIBPLACEBO_TAG:-$(latest_tag haasn/libplacebo)}
  [ -n "$LTAG" ] || { echo "could not find libplacebo's latest release tag"; exit 1; }
  [ "$(printf '%s\n%s\n' "$need" "${LTAG#v}" | sort -V | head -1)" = "$need" ] \
    || { echo "mpv $TAG needs libplacebo >= $need, newest release is $LTAG"; exit 1; }
  echo "== mpv $TAG needs libplacebo >= $need, base has $have: bundling libplacebo $LTAG (static, inside mpv only)"
  echo "libplacebo $LTAG bundled statically (mpv needs >= $need, Bazzite has $have; system libplacebo untouched)" >> "$OUT/SOURCE"
  # kept as a directory in SOURCES (with its submodules: glad, jinja, fast_float, Vulkan headers)
  git -c advice.detachedHead=false clone -q --depth 1 --recurse-submodules --shallow-submodules \
    --branch "$LTAG" https://github.com/haasn/libplacebo.git "$T/SOURCES/libplacebo"
  # (its .git folders stay: deleting them failed on the CI runner's overlayfs, and meson ignores them)
  # what Fedora's libplacebo is built with, so the bundled copy has the same features (shaderc, dovi, lcms2)
  sed -i "0,/^BuildRequires:/s//BuildRequires: gcc-c++ lcms2-devel libdovi-devel libepoxy-devel libunwind-devel libshaderc-devel glslang-devel spirv-tools-devel vulkan-devel xxhash-devel python3-jinja2 python3-markupsafe\n&/" "$SPEC"
  sed -i '/^%autosetup/a mkdir -p subprojects \&\& cp -a %{_sourcedir}/libplacebo subprojects/' "$SPEC"
  # meson would also install the bundled libplacebo's headers / .a / .pc: keep them out of the package
  sed -i 's/^%meson_install$/%meson_install --skip-subprojects/' "$SPEC"
  grep -q -- '--skip-subprojects' "$SPEC" || { echo "spec: %meson_install line not found"; exit 1; }
  # keep the bundled libplacebo's symbols private: mpv/libmpv would otherwise export them and ffmpeg's
  # libavfilter (built against the system libplacebo, unversioned symbols) would bind to this newer copy.
  # lld, because bfd rejects hiding a symbol a linked DSO references ("hidden symbol ... referenced by
  # DSO"); at runtime that reference correctly goes to the system libplacebo.
  sed -i '0,/^BuildRequires:/s//BuildRequires: lld\n&/' "$SPEC"
  sed -i '0,/^%meson /s//export LDFLAGS="${LDFLAGS:-%{build_ldflags}} -fuse-ld=lld -Wl,--exclude-libs,libplacebo.a"\n&/' "$SPEC"
  grep -q -- '--exclude-libs,libplacebo.a' "$SPEC" || { echo "spec: %meson line not found"; exit 1; }
fi
rm -rf "$GT"

# ffmpeg headers. mpv refuses to start if it was built against a different ffmpeg micro version than
# the one it runs with, so the headers must be the base's exact upstream version. Bazzite's ffmpeg
# comes from fedora-multimedia, which keeps only its newest build, so its exact -devel can vanish.
# Then: Fedora's own *-free-devel of the SAME upstream version (headers only, rpm --nodeps); the
# runtime libraries stay the base's, mpv links against those. Neither available = build fails.
FFLIBS="libavcodec libavdevice libavfilter libavformat libavutil libswresample libswscale"
if fv=$(rpm -q --qf '%{VERSION}-%{RELEASE}' libavcodec.x86_64 2>/dev/null); then
  if "${DNF[@]}" install $(for l in $FFLIBS; do printf '%s-devel-%s.x86_64 ' "$l" "$fv"; done) >/dev/null 2>&1; then
    echo "== ffmpeg headers: exact $fv"
  else
    up=${fv%-*}; FD=$(mktemp -d)
    for l in $FFLIBS; do
      evr=$(dnf5 -q repoquery --enablerepo='*' --disablerepo='*-source' --disablerepo='*debug*' --arch x86_64 \
              --qf '%{evr}\n' "$l-free-devel" 2>/dev/null | grep -E "^([0-9]+:)?$up-" | sort -V | tail -1) || true
      [ -n "$evr" ] || { echo "no ffmpeg $up headers for $l (neither $l-devel-$fv nor $l-free-devel-$up): refusing"; exit 1; }
      (cd "$FD" && dnf5 -q download --enablerepo='*' --disablerepo='*-source' --disablerepo='*debug*' --arch x86_64 "$l-free-devel-${evr#*:}")
    done
    rpm -i --nodeps --noscripts "$FD"/*.rpm; rm -rf "$FD"
    # their linker symlinks name the -free build's files; point them at the base's libraries (same soname)
    for l in $FFLIBS; do
      [ -e "/usr/lib64/$l.so" ] && continue
      so=$(ls /usr/lib64/$l.so.[0-9]* 2>/dev/null | awk '{print length, $0}' | sort -n | head -1 | cut -d' ' -f2-) || true
      [ -n "$so" ] || { echo "no base library for $l"; exit 1; }
      ln -sf "$(basename "$so")" "/usr/lib64/$l.so"
    done
    # already provided now; left in, builddep would "repair" them by upgrading the base's ffmpeg
    sed -i -E '/^BuildRequires:\s*pkgconfig\((libav(codec|device|filter|format|util)|libsw(resample|scale))\)/d' "$SPEC"
    echo "== ffmpeg headers: Fedora's *-free-devel $up (base runtime $fv kept; its exact -devel is gone from fedora-multimedia)"
    echo "ffmpeg headers: Fedora's *-free-devel $up (same upstream version as Bazzite's ffmpeg $fv, whose own -devel is gone from fedora-multimedia); mpv links against the base's libraries" >> "$OUT/SOURCE"
  fi
fi

sed -i "s/^Version:.*/Version:        $NV/" "$SPEC"
V=$NV; R=1; VR=$V-$R
# if our patch is upstream, still build: the fix may exist only in this GitHub release, not in Fedora's
BUILD_WITHOUT_PATCHES=1
