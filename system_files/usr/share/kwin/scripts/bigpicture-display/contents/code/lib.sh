# Shared helpers, sourced by the other scripts.
#
# The rule here (2026-12-02 incident): never assume a display change happened. When another session
# holds the GPU (a gamescope/framescope game on tty8, or a text console), KWin can't commit anything
# ("Atomic commit failed: EACCESS"), yet the scripts went on as if it had. So every change is read back,
# and changes wait until this session is on screen again.
TV=HDMI-A-1
DESK_OUTPUT=DP-1          # the display the desktop belongs on; any other connected non-TV output if it's gone
ST=${XDG_STATE_HOME:-$HOME/.local/state}

outputs() { kscreen-doctor -o 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g'; }
enabled() { outputs | awk '/^Output:/{n=$3} /^[[:space:]]*enabled$/{print n}'; }
connected_outputs() { outputs | awk '/^Output:/{n=$3} /^[[:space:]]*connected$/{print n}'; }
# Enabled outputs only: KWin keeps reporting "priority 1" on a disabled output (the TV after Big Picture).
primary() { outputs | awk '/^Output:/{n=$3; e=0} /^[[:space:]]*enabled$/{e=1} e && /^[[:space:]]*priority 1$/{print n; exit}'; }
is_enabled() { enabled | grep -qxF "$1"; }
desk_output() {
    c=$(connected_outputs)
    echo "$c" | grep -qxF "$DESK_OUTPUT" && { echo "$DESK_OUTPUT"; return; }
    echo "$c" | grep -vxF "$TV" | head -n1
}

# This KWin session is the one on screen (its VT is the active one) and KWin reports outputs.
vt_ok() {
    [ -n "$XDG_VTNR" ] || return 0
    a=$(cat /sys/class/tty/tty0/active 2>/dev/null) || return 0
    [ "$a" = "tty$XDG_VTNR" ]
}
ready() { vt_ok && outputs | grep -q '^Output:'; }
# wait_ready [seconds]: default 1 hour; returns 1 on timeout
wait_ready() {
    n=${1:-3600}
    while ! ready; do
        n=$((n - 1)); [ "$n" -gt 0 ] || return 1
        sleep 1
    done
}

# check CHECK...: CHECK is a shell condition, run until true (5 tries, 1 s apart)
settled() {
    for _ in 1 2 3 4 5; do eval "$1" && return 0; sleep 1; done
    return 1
}
# apply CHECK ARGS...: kscreen-doctor ARGS (one call, atomic), retried until CHECK holds.
# Up to 5 rounds; each round first waits for this session to be on screen again.
apply() {
    check=$1; shift
    [ $# -gt 0 ] || return 0
    for _ in 1 2 3 4 5; do
        eval "$check" && return 0
        wait_ready || return 1
        kscreen-doctor "$@" >/dev/null 2>&1
        settled "$check" && return 0
    done
    echo "! could not apply: $*" >&2
    return 1
}
