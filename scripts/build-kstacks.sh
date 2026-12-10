#!/usr/bin/env bash
# build-kstacks.sh <out dir>: run INSIDE the base image. Builds the kstacks v2 task manager widget
# (vendor/kstacks) against the image's exact Plasma/KF6/Qt and stages it as a /usr tree in <out dir>/root.
set -euo pipefail
OUT=$(realpath -m "$1"); REPO=$(cd "$(dirname "$0")/.." && pwd)
source "$REPO/scripts/builder-lib.sh"
dnf_exact install --setopt=install_weak_deps=False cmake ninja-build gcc-c++ extra-cmake-modules \
  'cmake(Qt6Core)' 'cmake(Qt6Qml)' 'cmake(Qt6Quick)' 'cmake(KF6Config)' 'cmake(KF6GlobalAccel)' 'cmake(KF6I18n)' \
  'cmake(KF6KIO)' 'cmake(KF6Notifications)' 'cmake(KF6XmlGui)' 'cmake(KF6Service)' 'cmake(KF6WindowSystem)' \
  'cmake(KF6IconThemes)' 'cmake(Plasma)' 'cmake(PlasmaActivities)' 'cmake(PlasmaActivitiesStats)' \
  'cmake(KSysGuard)' 'cmake(LibNotificationManager)' 'cmake(LibTaskManager)' \
  'cmake(KF6ItemModels)'   # LibTaskManager's config needs it; its -devel does not pull it in
rm -rf "$OUT"; mkdir -p "$OUT"
W=$(mktemp -d /var/tmp/kstacks.XXXXXX)
cmake -S "$REPO/vendor/kstacks" -B "$W" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr -DBUILD_TESTING=OFF >/dev/null
cmake --build "$W"
DESTDIR="$OUT/root" cmake --install "$W" | grep -v Up-to-date
so=$(find "$OUT/root" -name 'org.kde.plasma.icontasks.kstacks2.so' | head -1)
[ -n "$so" ] || { echo "plugin not built"; exit 1; }
echo "kstacks2 for Plasma $(rpm -q --qf '%{VERSION}' plasma-workspace) (${so#$OUT/root})" | tee "$OUT/BUILT"
save_drift "$OUT"; rm -rf "$W"
