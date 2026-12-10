"""Mouse buttons seen pressed, per device name, so the UI can draw the buttons a mouse really has (mice declare more
buttons than they have; some declare 16)."""
import json
import os

from . import paths


class SeenButtons:
    def __init__(self, path=paths.SEEN_BUTTONS):
        self.path = path
        try:
            with open(path) as f:
                self.seen = {k: set(v) for k, v in json.load(f).items()}
        except (OSError, ValueError):
            self.seen = {}

    def note(self, dev_name, code):
        """code: a button code, or "tilt" for a tilting wheel."""
        codes = self.seen.setdefault(dev_name, set())
        if code in codes:
            return
        codes.add(code)
        os.makedirs(os.path.dirname(self.path), exist_ok=True)
        tmp = self.path + ".tmp"
        with open(tmp, "w") as f:
            json.dump({k: sorted(v, key=str) for k, v in self.seen.items()}, f)
        os.replace(tmp, self.path)
