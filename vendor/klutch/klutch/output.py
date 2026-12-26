"""Klutch's virtual output devices ("klutch keyboard", "klutch mouse", "klutch controller", "klutch keys").

Each grabbed kind of device is re-emitted on a virtual copy that bindings write into. All keyboard keys go out
through one virtual keyboard (see Router), so games only ever see one keyboard: Wine/Proton under XWayland handles
keys alternating between two keyboards badly. KDE also ignores keyboard keys coming from a joystick device.
"""
from evdev import UInput, ecodes as e

from .devices import HAT_AXES, OWN_PREFIX, TRIGGER_AXES
from .macro import MacroPlayer
from .names import ALL_KEYS, KILL_WINDOW, MACRO_FIRST, MOUSE_BTNS, PAD_AXIS_BTNS, PAD_BTNS, keys_of
from .window_kill import WindowKiller

# Klutch's own USB ids. evdev's default (0001:0001) is shared with other remappers, and Steam names controllers by
# id, so it would show Klutch's pad under another program's name.
OWN_VENDOR = 0x4B4C  # "KL"
OWN_PRODUCT = {"keys": 0x0001, "keyboard": 0x0002, "mouse": 0x0003, "controller": 0x0004}

# Buttons each virtual device can send besides what the real device has, so any binding can be added live without
# recreating devices.
EXTRA = {"keyboard": ALL_KEYS, "mouse": MOUSE_BTNS, "controller": PAD_BTNS}


def make_uinput(kind, devs, extra_keys, rumble=False):
    """A virtual device that can send everything `devs` can, plus `extra_keys`.
    rumble: also declare the real pads' force feedback (passed on by rumble.RumbleRelay)."""
    ff_devs = [d for d in devs if e.EV_FF in d.capabilities()] if rumble else []
    skip = (e.EV_SYN,) if ff_devs else (e.EV_SYN, e.EV_FF)
    slots = min(d.ff_effects_count for d in ff_devs) if ff_devs else 0
    ui = UInput.from_device(*devs, filtered_types=skip, max_effects=slots, name=f"{OWN_PREFIX} {kind}",
                            vendor=OWN_VENDOR, product=OWN_PRODUCT[kind])
    missing = [k for k in extra_keys if k not in ui.capabilities().get(e.EV_KEY, [])]
    if missing:
        # Rebuild with the output buttons added.
        ui.close()
        caps, absinfo = {}, {}
        for d in devs:
            for t, codes in d.capabilities(absinfo=True).items():
                if t in skip:
                    continue
                for c in codes:
                    if isinstance(c, tuple):
                        absinfo[c[0]] = c[1]
                        caps.setdefault(t, set()).add(c[0])
                    else:
                        caps.setdefault(t, set()).add(c)
        caps.setdefault(e.EV_KEY, set()).update(missing)
        caps = {t: [(c, absinfo[c]) if t == e.EV_ABS else c for c in sorted(v)] for t, v in caps.items()}
        ui = UInput(caps, name=f"{OWN_PREFIX} {kind}", vendor=OWN_VENDOR, product=OWN_PRODUCT[kind],
                    max_effects=slots)
    return ui


def make_keys_device():
    """A keyboard-only virtual device: where keys go when no real keyboard is grabbed."""
    return UInput({e.EV_KEY: ALL_KEYS}, name=f"{OWN_PREFIX} keys", vendor=OWN_VENDOR, product=OWN_PRODUCT["keys"])


def covers(ui, d):
    """Whether virtual device `ui` can send everything real device `d` sends."""
    have = ui.capabilities()
    for t, codes in d.capabilities().items():
        if t in (e.EV_SYN, e.EV_FF):
            continue
        want = {c[0] if isinstance(c, tuple) else c for c in codes}
        got = {c[0] if isinstance(c, tuple) else c for c in have.get(t, [])}
        if not want <= got:
            return False
    return True


class PadOut:
    """The virtual pad: forwards everything, but LT/RT/D-pad "buttons" are written as their axes."""

    def __init__(self, ui):
        self.ui = ui
        abs_caps = dict(ui.capabilities(absinfo=True).get(e.EV_ABS, []))
        self.max = {a: (abs_caps[a].max if a in abs_caps else 255) for a in TRIGGER_AXES}
        self.min = {a: (abs_caps[a].min if a in abs_caps else 0) for a in TRIGGER_AXES}
        self.hat = {e.ABS_HAT0X: set(), e.ABS_HAT0Y: set()}   # directions held by bindings

    def write(self, etype, code, value):
        if etype == e.EV_KEY and code in PAD_AXIS_BTNS:
            for axis, btn in TRIGGER_AXES.items():
                if code == btn:
                    self.ui.write(e.EV_ABS, axis, self.max[axis] if value else self.min[axis])
                    return
            for axis, (neg, pos) in HAT_AXES.items():
                if code in (neg, pos):
                    held = self.hat[axis]
                    held.add(code) if value else held.discard(code)
                    self.ui.write(e.EV_ABS, axis, (pos in held) - (neg in held))
                    return
        self.ui.write(etype, code, value)

    def write_event(self, ev):
        self.write(ev.type, ev.code, ev.value)

    def __getattr__(self, name):
        return getattr(self.ui, name)


class Router:
    """Which virtual device sends a given code: keys -> the one keyboard, mouse buttons -> the mouse,
    pad buttons -> the controller."""

    def __init__(self, uis, keys_ui):
        self.uis, self.keys_ui = uis, keys_ui   # uis: {kind: virtual device}, filled in as devices are grabbed
        self.killer = WindowKiller()
        self.macros = MacroPlayer(self)

    def __call__(self, code):
        if code == KILL_WINDOW:
            return self.killer
        if code <= MACRO_FIRST:
            return self.macros
        if code < e.BTN_MISC:
            return self.uis.get("keyboard") or self.keys_ui
        if code in MOUSE_BTNS:
            return self.uis["mouse"]
        return self.uis["controller"]


def emit_keys(ui_for, out, value):
    """Send an output's keys: down in order, up in reverse; a key repeat (value 2) goes to the last key only.
    ui_for(code) picks the virtual device for each key."""
    codes = keys_of(out)
    for c in (codes[-1:] if value == 2 else codes if value else reversed(codes)):
        ui = ui_for(c)
        ui.write(e.EV_KEY, c, value)
        ui.syn()
