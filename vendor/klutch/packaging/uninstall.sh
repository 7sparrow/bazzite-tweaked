#!/bin/bash
# Undo packaging/install.sh: stop and remove the service, launcher entry and icon. Leaves your bindings
# (~/.config/klutch) and Klutch's source folder alone.
systemctl --user disable --now klutch.service 2>/dev/null
rm -f ~/.config/systemd/user/klutch.service ~/.local/share/applications/klutch.desktop \
      ~/.config/autostart/klutch.desktop \
      ~/.local/share/icons/hicolor/scalable/apps/klutch.svg
systemctl --user daemon-reload; kbuildsycoca6 >/dev/null 2>&1; echo "Klutch service, launcher and icon removed."
