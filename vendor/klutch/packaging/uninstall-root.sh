#!/bin/sh
# Undo install-root.sh: remove Klutch's udev rules.
[ "$(id -u)" = 0 ] || { echo "Run it with sudo: sudo $0"; exit 1; }
# give a hidden pad back first (the helper is about to go)
[ -x /usr/local/libexec/klutch-pad ] && /usr/local/libexec/klutch-pad unhide
rm -f /etc/udev/rules.d/71-klutch-hide-pad.rules
udevadm control --reload
[ -x /usr/local/libexec/klutch-pad ] && /usr/local/libexec/klutch-pad unhide   # again, now without the rule
rm -f /usr/local/libexec/klutch-pad /etc/sudoers.d/klutch
rm -f /etc/udev/rules.d/70-klutch-uhid.rules /etc/udev/rules.d/72-klutch-elite-paddles.rules
# left behind by older Klutch versions
rm -f /etc/udev/rules.d/99-zz-klutch-uhid-hidraw.rules /etc/udev/rules.d/99-zz-klutch-elite-paddles.rules /usr/local/bin/klutch-g7-hide
udevadm control --reload
setfacl -b /dev/uhid 2>/dev/null; chmod 600 /dev/uhid
echo "Removed Klutch's udev rules."
