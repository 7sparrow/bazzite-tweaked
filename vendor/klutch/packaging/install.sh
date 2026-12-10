#!/bin/bash
# Install Klutch for this user, running from this source folder: the systemd user service (not started at login
# unless you enable it), the launcher entry and icon, and a first bindings file. Undo with packaging/uninstall.sh.
set -e
D="$(cd "$(dirname "$0")" && pwd)"
KLUTCH_DIR="$(dirname "$D")"
mkdir -p ~/.config/systemd/user ~/.local/share/applications ~/.local/share/icons/hicolor/scalable/apps ~/.config/klutch
sed "s|@KLUTCH_DIR@|$KLUTCH_DIR|g" "$D/klutch.service" > ~/.config/systemd/user/klutch.service
sed "s|@KLUTCH_DIR@|$KLUTCH_DIR|g" "$D/klutch.desktop" > ~/.local/share/applications/klutch.desktop
cp "$D/klutch.svg" ~/.local/share/icons/hicolor/scalable/apps/klutch.svg
[ -e ~/.config/klutch/bindings.toml ] || cp "$KLUTCH_DIR/examples/bindings.example.toml" ~/.config/klutch/bindings.toml
systemctl --user daemon-reload
kbuildsycoca6 >/dev/null 2>&1 || true
echo "Installed. Start: systemctl --user start klutch   Log: journalctl --user -fu klutch"
# window detection (profiles that switch on by window) needs jeepney (python3-jeepney on Fedora)
/usr/bin/python3 -s -c "import jeepney" 2>/dev/null \
    || echo "Note: python3-jeepney is missing, so profiles can't switch by window. Install it to turn that on."
[ -w /dev/uhid ] || echo "Note: run 'sudo packaging/install-root.sh' once for the virtual controller's udev rules."
