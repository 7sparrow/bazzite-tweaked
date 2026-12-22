"""Reads and changes ~/.config/kwin-bfi.conf. Comments, order and unknown lines stay as they are.

"<key>_<Steam app id> = value" is for one game and wins over "<key> = value" (the rules are in drm_bfi.cpp).
"""
import os
import re
import tempfile

DEFAULTS = {  # what KWin uses when a key is missing
    "enabled": "0", "fps": "0", "strobe_hz": "0", "multiplier": "2", "fps_cap": "auto", "lit_lead_us": "2500", "lead_us": "0",
    "lcd_swap_s": "30", "log": "1", "output": "", "frame_sync": "0", "split": "0", "split_pos": "50",
    "brightness": "1", "panel_boost": "0.85", "present_mode": "fifo", "smooth_highlights": "auto",
    "dark_level": "0", "method": "bfi", "mprt_peak": "0", "mprt_smooth": "4",
    "lit_curve_on": "0", "lit_curve": "1,1,1,1,1,1,1,1/1,1,1,1,1,1,1,1/1,1,1,1,1,1,1,1",
    # not read by KWin: the R/G/B trims the settings window has multiplied into lit_curve (to show them and take them out again)
    "rgb_trim": "1,1,1",
    "lut": "", "lut_strength": "1", "gamma": "1",  # 3D colour table after the curve (shown in Colour correction's text)
    "highlights": "compress", "highlight_knee": "0.6", "highlight_source": "0",
    # 12-19 frame warp (drm_bfi.h)
    "late_pick": "0", "late_pick_margin_us": "1500", "lcd_swap_mode": "1", "lcd_swap_fade_ms": "120",  # 12-19 late pick (drm_bfi.h)
    "frame_warp": "0", "warp_min_rate": "75", "warp_ahead": "0.5", "warp_max_shift": "0.05", "warp_force": "0",
}
OLD_NAMES = {"vsync": "frame_sync", "black_frames": "multiplier"}
LINE = re.compile(r"^(\s*)([a-z_]+?)(?:_(\d+))?(\s*=\s*)([^#]*?)(\s*(?:#.*)?)$")
HEADER = re.compile(r"^#\s*-{2,}\s*(.*?)\s*(?:\((\d+)\))?\s*-{2,}\s*$")


def path():
    return os.path.realpath(os.environ.get("KWIN_BFI_CONFIG") or os.path.expanduser("~/.config/kwin-bfi.conf"))


def calibrations_path():
    return os.environ.get("KWIN_BFI_CURVES") or os.path.expanduser("~/.config/kwin-bfi-curves.conf")


def calibrations():
    """{dark floor: (lit_curve, colour table file or "")}, measured with a colorimeter. The file has "floor<level> = <curve>" and
    "lut<level> = <file>"; lines with a name after the level (floor0.05-old) are only for kwin-bfi-floor"""
    curves, luts = {}, {}
    try:
        with open(calibrations_path(), encoding="utf-8") as f:
            for line in f:
                m = re.match(r"\s*(floor|lut)(\d+(?:\.\d+)?)\s*=\s*(.*?)\s*$", line)
                if m:
                    (curves if m[1] == "floor" else luts)[float(m[2])] = m[3]
    except (OSError, UnicodeDecodeError):
        return {}
    good = {}
    for level, curve in curves.items():
        try:
            chans = [[float(x) for x in ch.split(",")] for ch in curve.split("/")]
        except ValueError:
            continue
        if [len(ch) for ch in chans] == [8, 8, 8]:
            good[level] = (curve, luts.get(level, ""))
    return good


def parse_line(line):
    """(key, app id or "", value) or None"""
    m = LINE.match(line)
    if not m:
        return None
    key, value = m[2], m[5].strip()
    if key == "black_frames":
        value = str(int(value) + 1) if value.isdigit() else "2"
    key = OLD_NAMES.get(key, key)
    return (key, m[3] or "", value) if key in DEFAULTS else None


class Conf:
    def __init__(self, text=""):
        self.lines = text.split("\n")
        if self.lines and self.lines[-1] == "":
            self.lines.pop()

    @classmethod
    def load(cls):
        try:
            with open(path(), encoding="utf-8") as f:
                return cls(f.read())
        except FileNotFoundError:
            return cls()

    def values(self):
        """{(app id or "", key): value}, the last line wins like in KWin"""
        return {(p[1], p[0]): p[2] for p in map(parse_line, self.lines) if p}

    def games(self):
        """{app id: name or ""} in the order of the file"""
        found = {}
        title = ""
        for line in self.lines:
            h, p = HEADER.match(line), parse_line(line)
            if h:
                title = h[1]
                if h[2]:
                    found[h[2]] = h[1]
            elif p and p[1]:
                found[p[1]] = found.get(p[1]) or title
        return found

    def set(self, app, key, value):
        """value None = remove the line"""
        hits = [i for i, l in enumerate(self.lines) if (p := parse_line(l)) and p[:2] == (key, app)]
        if value is None:
            for i in reversed(hits):
                del self.lines[i]
            return
        name = f"{key}_{app}" if app else key
        if hits:
            # one line is enough, and an old name gets the new one
            m = LINE.match(self.lines[hits[-1]])
            self.lines[hits[-1]] = f"{m[1]}{name}{m[4]}{value}{m[6]}"
            for i in reversed(hits[:-1]):
                del self.lines[i]
            return
        at = self._end_of(app)
        self.lines.insert(at, f"{name} = {value}")

    def _end_of(self, app):
        last = None
        for i, line in enumerate(self.lines):
            h, p = HEADER.match(line), parse_line(line)
            if (p and p[1] == app) or (app and h and h[2] == app):
                last = i
        if last is not None:
            return last + 1
        if app:
            return len(self.lines)
        # global ones go in front of the first game
        first = next((i for i, l in enumerate(self.lines) if HEADER.match(l) or ((p := parse_line(l)) and p[1])), len(self.lines))
        return first

    def add_game(self, app, name):
        if app not in self.games():
            name = re.sub(r"[\r\n#()]|-{2,}", " ", name).strip() or app
            self.lines += ["", f"# --- {name} ({app}) ---"]

    def name_header(self, app, name):
        """Keeps a game in the list that has no settings of its own left"""
        own = [i for i, l in enumerate(self.lines) if (p := parse_line(l)) and p[1] == app]
        for i in range(own[0] - 1 if own else -1, -1, -1):
            h = HEADER.match(self.lines[i])
            if h and not h[2] and h[1] == name:
                self.lines[i] = f"# --- {name} ({app}) ---"
                return
            if h or parse_line(self.lines[i]) and parse_line(self.lines[i])[1] != app:
                break
        self.lines[own[0] if own else len(self.lines):own[0] if own else len(self.lines)] = ["", f"# --- {name} ({app}) ---"]

    def remove_game(self, app):
        name = self.games().get(app, "")
        others = {n for a, n in self.games().items() if a != app}
        keep = []
        for line in self.lines:
            h, p = HEADER.match(line), parse_line(line)
            if (p and p[1] == app) or (h and (h[2] == app or (not h[2] and h[1] == name and name not in others))):
                while h and keep and keep[-1] == "":
                    keep.pop()
                continue
            keep.append(line)
        self.lines = keep

    def save(self):
        """In one step, so that KWin never reads half a file"""
        p = path()
        os.makedirs(os.path.dirname(p), exist_ok=True)
        mode = os.stat(p).st_mode & 0o777 if os.path.exists(p) else 0o600
        fd, tmp = tempfile.mkstemp(prefix=".kwin-bfi.", dir=os.path.dirname(p))
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                f.write("\n".join(self.lines) + "\n")
            os.chmod(tmp, mode)
            os.replace(tmp, p)
        except BaseException:
            os.unlink(tmp)
            raise
