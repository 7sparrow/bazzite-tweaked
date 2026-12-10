#!/bin/sh
# primary.sh on|off: make the TV the primary display while Big Picture is open, so games that
# pick "the main monitor" (most Proton/XWayland games) open on it, then give primary back.
#
# State lives on disk so a crash during Big Picture still gets restored the next time the KWin
# script loads.
TV=HDMI-A-1
STATE=${XDG_STATE_HOME:-$HOME/.local/state}/bigpicture-primary

exec 9>"$STATE.lock" && flock 9              # on and off must not overlap

outputs() { kscreen-doctor -o 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g'; }
# Enabled outputs only: KWin keeps reporting "priority 1" on a disabled output (the TV after Big Picture).
primary() { outputs | awk '/^Output:/{n=$3; e=0} /^[[:space:]]*enabled$/{e=1} e && /^[[:space:]]*priority 1$/{print n; exit}'; }
connected() { outputs | awk -v o="$1" '/^Output:/{n=$3} n==o && /^[[:space:]]*enabled$/{f=1} END{exit !f}'; }

case "$1" in
on)
    connected "$TV" || { echo "primary: $TV not enabled"; exit 0; }
    cur=$(primary)
    [ "$cur" = "$TV" ] && { echo "primary: already $TV"; exit 0; }
    # Keep an older save: it holds the real original after a crash.
    [ -e "$STATE" ] || echo "$cur" > "$STATE"
    kscreen-doctor "output.$TV.priority.1" >/dev/null 2>&1
    echo "primary: $TV (was $cur)"
    ;;
off)
    [ -e "$STATE" ] || exit 0
    read -r prev < "$STATE"
    # Only undo our own change: if the TV was made primary some other way, leave it.
    if [ -n "$prev" ] && [ "$(primary)" = "$TV" ] && connected "$prev"; then
        kscreen-doctor "output.$prev.priority.1" >/dev/null 2>&1
    fi
    rm -f "$STATE"
    echo "primary restored: $(primary)"
    ;;
esac
