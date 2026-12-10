"""Klutch remapper: grabs keyboards, mice and controllers, re-emits them on virtual copies, and applies the bindings
from the bindings file (default ~/.config/klutch/bindings.toml). Saving that file applies changes within a moment;
a broken file keeps the last good bindings.

Actions (one module each in klutch/actions/):
    remap    the button sends another key instead, held exactly as long
    double   two taps within the window send another key
    long     holding the button sends another key
    cycle    each press sends the next key of a list
    combo    while one button is held, another input sends a key instead

Run as the systemd user service (packaging/klutch.service) or in a terminal: python3 -m klutch
"""
import argparse

from . import paths
from .devices import DETECT
from .engine import Engine


def main():
    ap = argparse.ArgumentParser(prog="klutch", description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--config", default=paths.BINDINGS, help=f"bindings file (default {paths.BINDINGS})")
    ap.add_argument("--seconds", type=float, default=0, help="stop after this long (default 0 = run until Ctrl+C)")
    ap.add_argument("--debug", action="store_true", help="print every key event passed through")
    ap.add_argument("--show-all", action="store_true",
                    help="print every press decision (single, double...), not only the ones that fired")
    ap.add_argument("--service", action="store_true",
                    help="running as the systemd service: Ctrl+C from the grabbed keyboard doesn't stop it")
    ap.add_argument("--only", default="keyboard,mouse,controller", help="comma list of device kinds to grab")
    for kind in DETECT:
        ap.add_argument(f"--{kind}", metavar="NAME", help=f"only grab {kind}s whose name contains this")
    Engine(ap.parse_args()).run()


if __name__ == "__main__":
    main()
