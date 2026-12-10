#!/bin/sh
# sleep.sh on|off|desk|stop: while Big Picture is open, switch every display except the TV off,
# and back on afterwards.
#
# "Off" means disabled as an output, not DPMS: on KWin 6.8.3 a DPMS request for one output
# powers off all of them, TV included.
#   desk  keyboard/mouse input (idle.py): the other displays come back on, the KWin script moves
#         everything on the TV there (Big Picture keeps running: Steam only gives a game the controller and
#         the overlay while Big Picture is open), then the TV is disabled (KWin moves anything left over). When Big Picture
#         is closed later, "off" checks the desk display is really on and leaves the TV off until Big
#         Picture opens again (the KWin script's tv.sh enables it then). Ignored while this session isn't
#         the one on screen; the marker is only set once the desk display is verifiably back.
#
# The TV goes dark (DPMS) after TV_IDLE_SECONDS without controller, keyboard or mouse input
# (games included) and comes back on the next controller press (idle.py reads the pads).
#
# Only displays this script switched off are switched back on; the list lives on disk so a crash
# during Big Picture still gets undone the next time the KWin script loads.
here=$(dirname "$0")
. "$here/lib.sh"                           # TV, outputs/enabled, apply (verified), vt_ok
TV_IDLE_SECONDS=600
STATE=${XDG_STATE_HOME:-$HOME/.local/state}/bigpicture-asleep
PIDFILE=$STATE.pid
LOG=$STATE.log
DESK=$STATE.desk                           # exists after the switch to the desk, until "off"

# set_outputs enable|disable NAME...: one kscreen-doctor call (atomic), read back and retried (lib.sh apply)
set_outputs() {
    what=$1; shift
    [ $# -gt 0 ] || return 0
    if [ "$what" = enable ]; then check="all_on $*"; else check="all_off $*"; fi
    # shellcheck disable=SC2046
    apply "$check" $(for o; do echo "output.$o.$what"; done)
}
all_on()  { e=$(enabled); for o; do echo "$e" | grep -qxF "$o" || return 1; done; }
all_off() { e=$(enabled); for o; do echo "$e" | grep -qxF "$o" && return 1; done; return 0; }

idle_running() {
    [ -e "$PIDFILE" ] && read -r pid < "$PIDFILE" &&
        { tr '\0' ' ' < "/proc/$pid/cmdline"; } 2>/dev/null | grep -qF "$here/idle.py"
}
start_idle() {
    idle_running && return 0
    [ -e "$DESK" ] && return 0                # at the desk: nothing left to watch
    # Own session, no inherited lock or KWin pipe: it must not hold up this script or the next call.
    setsid python3 -I "$here/idle.py" "$here/sleep.sh" "$TV_IDLE_SECONDS" "$TV" >"$LOG" 2>&1 </dev/null 9>&- &
    echo $! > "$PIDFILE"
}
# Stop the idle watcher we started, and only that process (checked by its command line).
stop_idle() {
    idle_running && kill "$pid"
    rm -f "$PIDFILE"
}

exec 9>"$STATE.lock" && flock 9              # calls must not overlap

case "$1" in
on)
    # Already done (reinstall or crash while Big Picture was open): just make sure the watcher runs.
    [ -e "$STATE" ] && { start_idle; exit 0; }
    on=$(enabled)
    echo "$on" | grep -qxF "$TV" || { echo "sleep: $TV not enabled, leaving displays on"; exit 0; }
    others=$(echo "$on" | grep -vxF "$TV")
    [ -n "$others" ] || exit 0
    echo "$others" > "$STATE"
    # shellcheck disable=SC2086
    set_outputs disable $others
    echo "sleep: off" $others
    start_idle
    ;;
desk)
    [ -e "$STATE" ] && [ ! -e "$DESK" ] || exit 0   # Big Picture closed meanwhile, or already done
    # Typing on another VT (text console, a gamescope session on tty8) isn't "back at the desk", and
    # KWin can't change displays then anyway.
    ready || { echo "sleep: input while this session isn't on screen, ignored"; exit 0; }
    on=$(enabled)
    back=$(for o in $(cat "$STATE"); do echo "$on" | grep -qxF "$o" || echo "$o"; done)
    # shellcheck disable=SC2086
    set_outputs enable $back || { echo "sleep: desk display didn't come back, staying on $TV"; exit 1; }
    : > "$DESK"                               # only once the desk display really is on
    sleep 2                                   # the KWin script moves the TV's windows meanwhile
    set_outputs disable "$TV"
    sh "$here/primary.sh" off
    sh "$here/audio.sh" off
    echo "sleep: at the desk:" $back "on, $TV off"
    ;;
off)
    stop_idle                                 # first, so it can't switch them off again
    [ -e "$STATE" ] || exit 0
    if [ -e "$DESK" ]; then
        # From the desk: the TV stays off. The desk display should be on; make sure (only if it isn't,
        # re-enabling one that's on blanks it), never take the marker's word for it.
        # shellcheck disable=SC2046
        set_outputs enable $(cat "$STATE")
        rm -f "$STATE" "$DESK"
        echo "sleep: closed at the desk ($(enabled | tr '\n' ' ')on)"
        exit 0
    fi
    python3 -I "$here/dpms.py" "$TV" on >/dev/null   # in case it was idle-dark
    on=$(enabled)
    # Only the ones still off: re-enabling a display that's on makes it blank for a moment.
    back=$(for o in $(cat "$STATE"); do echo "$on" | grep -qxF "$o" || echo "$o"; done)
    # shellcheck disable=SC2086
    set_outputs enable $back
    echo "sleep: back on" ${back:-"(already on)"}
    rm -f "$STATE"
    ;;
stop)
    # restore.sh rescue: stop watching and forget the Big Picture layout (the rescue turns the desk on).
    stop_idle
    rm -f "$STATE" "$DESK"
    ;;
esac
