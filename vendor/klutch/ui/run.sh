#!/bin/bash
# Start the Klutch window, closing any earlier one first (one window at a time).
HERE="$(cd "$(dirname "$0")" && pwd)"
export PYTHONPATH="$HOME/.local/share/klutch/pyqt6"   # PyQt6 from pip: -s below ignores the user site, not this
pkill -f "^/usr/bin/python3 -s $HERE/main.py" && sleep 0.5
setsid /usr/bin/python3 -s "$HERE/main.py" "$@" >/dev/null 2>&1 < /dev/null &
disown
