#!/bin/sh
# audio.sh on|off: route audio to the TV (through the Navi 48 HDMI/DP card) and back to the speakers.
# Runs outside KWin, so a failure here can't hurt the compositor.
#
# on:  if the Navi 48 card's profile already has the TV's output, that sink is used. Otherwise
#      (the profile is on another HDMI/DP port: the card only exposes one at a time) the TV is added
#      as its own temporary sink, so the other port's output isn't taken away.
# off: back to the speakers (the Ryzen analog line out). If they're missing, back to whatever was the
#      default before. Only undoes our own change: if another output was picked meanwhile, it's kept.
#
# State lives on disk so a crash during Big Picture still gets restored the next time the KWin
# script loads.
TV_MONITOR="LG TV SSCR2"                     # as listed by aplay -l / the sink description; absent while the TV is off
TV_CARD=alsa_card.pci-0000_03_00.1           # Navi 48 HDMI/DP Audio Controller
SPEAKERS=alsa_output.pci-0000_13_00.6.analog-stereo
TEMP_SINK=bigpicture_tv
STATE=${XDG_STATE_HOME:-$HOME/.local/state}/bigpicture-audio

exec 9>"$STATE.lock" && flock 9              # on and off must not overlap

sink_exists() { pactl list short sinks | cut -f2 | grep -qxF "$1"; }
# The Navi 48 card's own sink for the TV, if its profile has it.
card_tv_sink() {
    pactl list sinks | awk -v card="${TV_CARD#alsa_card.}" -v tv="[$TV_MONITOR]" '
        /^[[:space:]]*Name:/ {n=$2}
        /^[[:space:]]*Description:/ && index(n, card) && index($0, tv) {print n; exit}'
}
tv_sink() { s=$(card_tv_sink); [ -n "$s" ] && echo "$s" || { sink_exists "$TEMP_SINK" && echo "$TEMP_SINK"; }; }
wait_sink() {
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
        sink_exists "$1" && return 0
        sleep 0.2
    done
    return 1
}
temp_node_id() { pw-cli ls Node | awk -v n="node.name = \"$TEMP_SINK\"" '/^[[:space:]]*id [0-9]+,/{id=$2} index($0,n){gsub(",","",id); print id; exit}'; }

case "$1" in
on)
    # Right after the TV is enabled again its HDMI audio takes a moment to show up.
    sink=
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
        sink=$(tv_sink)
        [ -n "$sink" ] && break
        hw=$(aplay -l | sed -n "s/^card [0-9]*: \([^ ]*\) .*device \([0-9]*\): .*\[$TV_MONITOR\].*/hw:\1,\2/p" | head -1)
        [ -n "$hw" ] && break
        sleep 0.25
    done
    if [ -z "$sink" ]; then
        [ -n "$hw" ] || { echo "TV audio not available"; exit 0; }
        pw-cli create-node adapter "{ factory.name=api.alsa.pcm.sink node.name=$TEMP_SINK node.description=\"TV\" media.class=Audio/Sink api.alsa.path=\"$hw\" object.linger=true audio.rate=48000 audio.channels=2 audio.position=[FL FR] }" >/dev/null
        wait_sink "$TEMP_SINK" || { echo "could not create TV sink on $hw"; exit 0; }
        sink=$TEMP_SINK
    fi
    # Keep an older save: it holds the real original after a crash.
    [ -e "$STATE" ] || pactl get-default-sink > "$STATE"
    pactl set-default-sink "$sink"
    echo "audio on TV ($sink)"
    ;;
off)
    [ -e "$STATE" ] || exit 0
    read -r prev < "$STATE"
    cur=$(pactl get-default-sink)
    if [ "$cur" = "$TEMP_SINK" ] || [ "$cur" = "$(card_tv_sink)" ]; then
        if sink_exists "$SPEAKERS"; then pactl set-default-sink "$SPEAKERS"
        elif [ -n "$prev" ] && sink_exists "$prev"; then pactl set-default-sink "$prev"
        fi
        sleep 0.3                            # let streams move before a temporary sink goes away
    fi
    id=$(temp_node_id)
    [ -n "$id" ] && pw-cli destroy "$id" >/dev/null
    rm -f "$STATE"
    echo "audio restored: $(pactl get-default-sink)"
    ;;
esac
