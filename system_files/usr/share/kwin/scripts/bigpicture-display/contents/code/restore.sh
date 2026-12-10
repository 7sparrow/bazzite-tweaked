#!/bin/sh
# restore.sh close|login|rescue: the "never locked out" guarantee. Doesn't trust any state file:
# it looks at what the displays actually are and fixes them.
#   close   Big Picture closed (runs after the other off steps): the desk display must be on and primary.
#   login   the KWin script loaded with no Big Picture open (= login, or a KWin restart). If the desk
#           display is off or not primary, the last session died during Big Picture (or the desk switch
#           failed): desk display on + primary, TV off. Leftover Big Picture state files are removed.
#   rescue  hotkey (Meta+Ctrl+Shift+D): desk display on + primary right now, TV left on (both on is
#           always safe), the TV sleep/desk watcher stopped.
here=$(dirname "$0")
. "$here/lib.sh"

exec 9>"$ST/bigpicture-restore.lock" && flock 9

desk_ok() { d=$(desk_output); [ -z "$d" ] || { is_enabled "$d" && [ "$(primary)" = "$d" ]; }; }

fix_desk() {
    d=$(desk_output)
    [ -n "$d" ] || { echo "restore: no desk display connected"; return 0; }
    apply "is_enabled $d" "output.$d.enable"
    apply "[ \"\$(primary)\" = $d ]" "output.$d.priority.1"
}

case "$1" in
close)
    # A rescue or a dead session may have left these; Big Picture is gone now.
    rm -f "$ST/bigpicture-asleep.desk"
    desk_ok && { echo "restore: displays OK"; exit 0; }
    fix_desk
    echo "restore: desk display $(desk_output) on + primary"
    ;;
login)
    rm -f "$ST/bigpicture-asleep" "$ST/bigpicture-asleep.desk" "$ST/bigpicture-primary"
    wait_ready 120 || exit 0
    desk_ok && exit 0
    fix_desk
    d=$(desk_output)
    [ -n "$d" ] && is_enabled "$d" && is_enabled "$TV" && apply "! is_enabled $TV" "output.$TV.disable"
    rm -f "$ST/bigpicture-tv"
    echo "restore: login found the desk display off/not primary; fixed ($d on + primary, $TV off)"
    ;;
rescue)
    sh "$here/sleep.sh" stop
    fix_desk
    echo "restore: rescue: $(desk_output) on + primary"
    ;;
esac
