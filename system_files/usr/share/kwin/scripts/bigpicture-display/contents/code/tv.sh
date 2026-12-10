#!/bin/sh
# tv.sh on|off: Big Picture needs the TV. If it is disabled in Display Settings, enable it for
# Big Picture (on) and disable it again afterwards (off). Only a TV this script enabled gets
# disabled again; a TV that was already on is left alone.
#
# "on" only enables the output: the KWin script waits for KWin to report the new screen and then
# runs the rest (moving Big Picture, primary.sh, audio.sh, sleep.sh), so nothing races the enable.
# "off" runs last, after the other display is back and primary again.
#
# State lives on disk so a crash during Big Picture still gets restored the next time the KWin
# script loads.
TV=HDMI-A-1
STATE=${XDG_STATE_HOME:-$HOME/.local/state}/bigpicture-tv

exec 9>"$STATE.lock" && flock 9              # on and off must not overlap

# enabled | disabled | empty (not connected)
tv_state() {
    kscreen-doctor -o 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g' |
        awk -v o="$TV" '/^Output:/{n=$3} n==o && /^[[:space:]]*(enabled|disabled)$/{print $1; exit}'
}

case "$1" in
on)
    # At the desk (sleep.sh desk) the TV is disabled on purpose: that's not "disabled in Display Settings".
    [ -e "${XDG_STATE_HOME:-$HOME/.local/state}/bigpicture-asleep.desk" ] && { echo "tv: at the desk, leaving $TV"; exit 0; }
    s=$(tv_state)
    [ "$s" = disabled ] || { echo "tv: $TV ${s:-not connected}, nothing to do"; exit 0; }
    : > "$STATE"
    kscreen-doctor "output.$TV.enable" >/dev/null 2>&1
    echo "tv: enabled $TV ($(tv_state))"
    ;;
off)
    [ -e "$STATE" ] || exit 0
    rm -f "$STATE"
    [ "$(tv_state)" = enabled ] && kscreen-doctor "output.$TV.disable" >/dev/null 2>&1
    echo "tv: $TV back to disabled ($(tv_state))"
    ;;
esac
