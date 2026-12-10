#!/bin/sh
# Klutch's system part, installed once: `sudo packaging/install-root.sh`. Undo: `sudo packaging/uninstall-root.sh`.
#   70-klutch-uhid.rules              /dev/uhid usable by the logged-in user (Klutch's virtual controller)
#   72-klutch-elite-paddles.rules     extra buttons work as paddles in Steam (see the file)
#   71-klutch-hide-pad.rules          "Hide controller from Steam": the G7 is hidden from Steam while Klutch has it
#   /usr/local/libexec/klutch-pad     that rule's helper (hands the hidden pad to Klutch; see the file)
#   /etc/sudoers.d/klutch             lets Klutch run only `klutch-pad hide` / `klutch-pad unhide` without a password
# Without these Klutch still runs: the virtual controller falls back to uinput (no paddles, rumble can stall games).
set -e
[ "$(id -u)" = 0 ] || { echo "Run it with sudo: sudo $0"; exit 1; }
d="$(cd "$(dirname "$0")" && pwd)/udev"
install -m 644 "$d/70-klutch-uhid.rules" /etc/udev/rules.d/70-klutch-uhid.rules
install -m 644 "$d/72-klutch-elite-paddles.rules" /etc/udev/rules.d/72-klutch-elite-paddles.rules
rm -f /etc/udev/rules.d/99-zz-klutch-elite-paddles.rules   # replaced by 72- (it left Steam a window)
# Hide controller from Steam (off until turned on in Klutch's Defaults)
install -d -m 755 /usr/local/libexec
install -m 755 "$d/../klutch-pad" /usr/local/libexec/klutch-pad
install -m 644 "$d/71-klutch-hide-pad.rules" /etc/udev/rules.d/71-klutch-hide-pad.rules
u="${SUDO_USER:-}"
if [ -n "$u" ] && [ "$u" != root ]; then
    t="$(mktemp)"
    printf '# Klutch (packaging/install-root.sh): show/hide the G7 from Steam without a password prompt.\n%s ALL=(root) NOPASSWD: /usr/local/libexec/klutch-pad hide, /usr/local/libexec/klutch-pad unhide\n' "$u" > "$t"
    if visudo -cf "$t" >/dev/null; then install -m 440 "$t" /etc/sudoers.d/klutch; else echo "sudoers rule failed its check; not installed"; fi
    rm -f "$t"
else
    echo "Run it with sudo from your own account (not as root) to install the sudoers rule for $0."
fi
udevadm control --reload
modprobe uhid   # /dev/uhid is only a placeholder until the module loads
udevadm settle
udevadm trigger --action=change /sys/devices/virtual/misc/uhid
echo "Installed the udev rules. If /dev/uhid isn't usable yet, log out and in again."
