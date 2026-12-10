"""Rumble for the uinput virtual pad (`[integrations] virtual_pad = "uinput"`; the default uhid pad doesn't need this).

The uinput pad declares the real pads' force feedback and Klutch passes every effect on. A game's upload/erase on the
virtual pad waits in the kernel until Klutch answers it (UI_FF_UPLOAD / UI_FF_ERASE on the uinput fd); play, stop
and gain arrive there as EV_FF events. Effects are kept, so a pad that reconnects gets them again on its next play.
"""
import ctypes

import evdev
from evdev import ecodes as e

UINPUT_NUM_REQUESTS = 16   # request slots the kernel keeps per uinput device


class RumbleRelay:
    def __init__(self, pads):
        self.pads = pads      # callable: the grabbed controllers right now
        self.ui = None        # the virtual pad's UInput
        self.effects = {}     # virtual effect id -> ff.Effect as the game uploaded it
        self.real = {}        # (id(pad), virtual id) -> effect id on that pad
        self.gain = None

    def targets(self):
        return [d for d in self.pads() if e.EV_FF in d.capabilities()]

    def attach(self, ui):
        """A (re)made virtual pad: the old one's effects died with it."""
        self.reset()
        self.ui = ui if e.EV_FF in ui.capabilities() else None

    def reset(self):
        for d in self.targets():
            for (pid, vid), rid in list(self.real.items()):
                if pid == id(d):
                    self._try(d.erase_effect, rid)
        self.effects.clear()
        self.real.clear()

    def forget(self, d):
        """A pad went away: its effect ids mean nothing on whatever comes back."""
        for key in [k for k in self.real if k[0] == id(d)]:
            del self.real[key]

    @staticmethod
    def _try(fn, *args):
        try:
            return fn(*args)
        except OSError as err:
            return err

    def _upload(self, d, vid):
        if self.gain is not None and not any(k[0] == id(d) for k in self.real):
            self._try(d.write, e.EV_FF, e.FF_GAIN, self.gain)   # a pad new to the relay: the game's gain too
        eff = evdev.ff.Effect.from_buffer_copy(self.effects[vid])
        eff.id = self.real.get((id(d), vid), -1)   # -1: new on that pad
        rid = self._try(d.upload_effect, eff)
        if isinstance(rid, OSError):
            print(f"{'rumble':<10} {d.name}: upload failed: {rid.strerror}", flush=True)
            return rid
        self.real[(id(d), vid)] = rid
        return None

    def _answer_upload(self, request_id):
        """False if no upload is pending under that id (already answered, or a free slot)."""
        # python-evdev's begin_upload never sets request_id, so fill the struct in here
        up = evdev.ff.UInputUpload()
        up.request_id = request_id
        if self.ui.dll._uinput_begin_upload(self.ui.fd, ctypes.byref(up)):
            return False
        vid = up.effect.id
        self.effects[vid] = bytes(up.effect)
        err = None
        for d in self.targets():
            err = self._upload(d, vid) or err
        up.retval = -err.errno if err else 0
        if err:
            del self.effects[vid]
        self.ui.dll._uinput_end_upload(self.ui.fd, ctypes.byref(up))
        return True

    def _answer_erase(self, request_id):
        er = evdev.ff.UInputErase()
        er.request_id = request_id
        if self.ui.dll._uinput_begin_erase(self.ui.fd, ctypes.byref(er)):
            return False
        vid = er.effect_id
        self.effects.pop(vid, None)
        for d in self.targets():
            rid = self.real.pop((id(d), vid), None)
            if rid is not None:
                self._try(d.erase_effect, rid)
        er.retval = 0
        self.ui.dll._uinput_end_erase(self.ui.fd, ctypes.byref(er))
        return True

    def sweep(self):
        """Answer requests whose event never arrived. The kernel keeps only 16 events for Klutch on the uinput fd
        and silently overwrites the oldest, so a burst of plays can wipe out an upload/erase request, which then
        blocks the game until the kernel's 30 s timeout. This asks every request slot directly; a free or
        answered slot fails to begin."""
        self.handle()   # drain first, so only requests whose event is really gone get logged
        for rq in range(UINPUT_NUM_REQUESTS):
            for kind, answer in (("upload", self._answer_upload), ("erase", self._answer_erase)):
                if answer(rq):
                    print(f"{'rumble':<10} answered a lost {kind} request (slot {rq}): its event never arrived",
                          flush=True)

    def handle(self):
        """The virtual pad's fd is readable: answer requests, pass plays on."""
        try:
            events = list(self.ui.read())
        except (BlockingIOError, OSError):
            return
        for ev in events:
            if ev.type == e.EV_UINPUT and ev.code == e.UI_FF_UPLOAD:
                self._answer_upload(ev.value)
            elif ev.type == e.EV_UINPUT and ev.code == e.UI_FF_ERASE:
                self._answer_erase(ev.value)
            elif ev.type == e.EV_FF:
                for d in self.targets():
                    if ev.code in (e.FF_GAIN, e.FF_AUTOCENTER):
                        self._try(d.write, e.EV_FF, ev.code, ev.value)
                        continue
                    if ev.code not in self.effects:
                        continue
                    if (id(d), ev.code) not in self.real and self._upload(d, ev.code):
                        continue   # a pad that reconnected: give it the effect first
                    self._try(d.write, e.EV_FF, self.real[(id(d), ev.code)], ev.value)
                if ev.code == e.FF_GAIN:
                    self.gain = ev.value
