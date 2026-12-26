# Klutch

A low-latency input remapper for Linux gaming **with Steam**, in the spirit of reWASD: remap keyboards, mice and
controllers, add double taps, long presses, cycles and combos, and switch profiles per Steam game or window.
Made for KDE Plasma.

## What it's built for

| | Status | What you get |
|---|---|---|
| **Steam** | the main target | your Steam games and non-Steam shortcuts become profiles that switch on by themselves while the game has focus; Steam Input's own remaps are shown next to Klutch's |
| **GameSir G7 Pro 8K** | optional | its 4 extra buttons (L4/R4 back paddles, L5/R5 top) become bindable and reach Steam as Xbox Elite paddles, with a G7 drawing (see Controller drawings). The extra buttons need the separate xpad-g7 kernel driver; without it the G7 works like any Xbox pad |
| **GameSir Konnect** | optional, off by default | follows the game Konnect has loaded and shows each game's pad mapping (read-only) |

Any keyboard, mouse or Xbox-style controller works without the optional parts.

- **Event driven, no polling tick:** a press goes out as soon as the kernel delivers it.
- **Live editing:** the window writes a plain TOML file and the running remapper reloads it on save.
- **Profiles** switch by Steam game, by window rules (application, title or process), or by hand.
- **A virtual Xbox Elite 2 controller** (uhid). Extra back buttons show up as paddles in Steam, and rumble can't
  stall games.

## Actions

| Action | What it does | Code |
|---|---|---|
| Remap | the button sends another key (or several together), held exactly as long | `klutch/actions/remap.py` |
| Double Tap | two quick taps send another key; a single tap waits out the window, or goes out at once | `klutch/actions/double_tap.py` |
| Long Press | holding the button sends another key, once or held | `klutch/actions/long_press.py` |
| Cycle | each press sends the next key of a list | `klutch/actions/cycle.py` |
| Combo | while one input is held, another sends a key instead (any devices, the scroll wheel too) | `klutch/actions/combo.py` |
| Several on one button | single press + double tap + long press on the same button | `klutch/actions/multi.py` |

**Macros**: a binding can also send a series of presses with their own timing, on any device. In the window, *Record a
macro* and play it (presses may overlap; left clicks and stick movement aren't recorded), then edit its steps: button,
how long it's held, the wait after it. It plays once per press, repeats while the button is held, or repeats until the
next press (On / off). *Use a macro from Konnect* copies one from a back button in GameSir Konnect (needs `konnect_data`
under `[integrations]`; remove it from the controller there, or both play). In the file:
`send = "MACRO A:136:100 A:142:100 RS:158"`, each step being button:held ms:pause ms; a pause below 0 overlaps the next
step; `MACRO HOLD ...` and `MACRO TOGGLE ...` repeat (`klutch/macro.py`).

**Kill window** (type it as what a button sends, `KILL_WINDOW` in the file): opens KWin's window picker; put the
crosshair on a stuck window and press A to force-close it, B to cancel. A and B only do that while the picker is open.
Other buttons: `[kill_window] confirm / cancel` in the bindings file. The desktop and panels are never closed.

## Requirements

- Linux, Python 3.11+, and your user allowed to read /dev/input and write /dev/uinput
- `python3-evdev`, `python3-pyqt6` (for the window), `python3-jeepney` (switching profiles by window)
- KDE Plasma 5 or 6 for window detection (everything else works on any desktop)
- Optional: `ratbagd` / Piper (shows what a gaming mouse's own buttons send)

## Install

```sh
git clone <this repo> klutch && cd klutch
packaging/install.sh            # user service, launcher entry, a first ~/.config/klutch/bindings.toml
sudo packaging/install-root.sh  # once: udev rules for the virtual controller (/dev/uhid, paddles)
systemctl --user start klutch   # start the remapper (Defaults > Run at startup starts it and the window at login)
ui/run.sh                       # the window (also in the launcher as "Klutch")
```

Undo with `packaging/uninstall.sh` and `sudo packaging/uninstall-root.sh`. Without the root part Klutch still
runs, but the virtual controller falls back to uinput: no paddles, and rumble can stall a game.

Pause/Break (or `systemctl --user kill -s USR1 klutch`) switches all remapping off and on.
Log: `journalctl --user -fu klutch`.

## Files

| Where | What |
|---|---|
| `~/.config/klutch/bindings.toml` | your bindings; every setting is documented in `examples/bindings.example.toml` |
| `~/.local/state/klutch/captures/` | one press log per run (the timing charts and the auto double tap read them) |
| `~/.local/state/klutch/seen-buttons.json` | mouse buttons seen pressed (the mouse drawing shows those) |
| `~/.cache/klutch/` | window detection status and recent windows, for the window |

`KLUTCH_BINDINGS=/some/file.toml` points both the remapper and the window at another bindings file.

## Source layout

```
klutch/               the remapper (python3 -m klutch); klutch/__init__.py has the module map
  engine.py           the main loop: reads devices, runs the bindings, picks up changes live
  actions/            one module per action (see the table above); base.py has what they share
  config.py           reading and checking the bindings file
  profiles.py         which profile is active
  grabber.py          grabbing devices, hotplug, the virtual devices behind them
  ...
ui/                   the window (Qt Quick)
  main.py             starts it; ui/run.sh closes an earlier window first
  klutch_ui/          the Python side: backend.py is what QML talks to
  qml/                the QML; BindingEditor.qml plus one *Options.qml per action
  tools/              making drawings (mice from Piper, controller line art)
packaging/            systemd user service, launcher entry, udev rules, install scripts
examples/             an example bindings file with every setting
tools/                developer tools: latency probes, a double-tap test window, a press recorder
```

## Controller and mouse drawings

Mouse drawings are imported from [Piper](https://github.com/libratbag/piper) (GPL-2.0) with
`ui/tools/import_piper_mouse.py`. The controller line art is traced from Steam's and GameSir's own artwork with
`ui/tools/png_to_line_svg.py` / `make_line_svg.py`. That artwork, GameSir Konnect's logo and the G7 paddle outline
aren't Klutch's to publish, so they aren't in the repository (see .gitignore): make them from your own copies (see
the tools' notes), or those views show labels only.

## Optional integrations

- **Steam** (read-only): lists your Steam games and apps as profiles and shows what Steam Input remaps on each.
- **GameSir Konnect** (read-only): follows the game Konnect has loaded (`[integrations] gamesir_konnect` and
  `konnect_data`, see `klutch/konnect.py`).
