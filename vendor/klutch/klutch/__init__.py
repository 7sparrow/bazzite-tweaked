"""Klutch: a low-latency input remapper for Linux (keyboards, mice and controllers).

Module map:
    __main__.py      command line: python3 -m klutch
    engine.py        the main loop: reads devices, runs bindings, picks up changes live
    grabber.py       grabbing devices, hotplug, the virtual devices behind them
    bindings.py      turns loaded bindings into live actions
    actions/         one module per action: remap, double tap, long press, cycle, combo, several on one button
    config.py        reading and checking the bindings file
    profiles.py      which profile is active (Steam game, window rules, manual)
    names.py         key/button names <-> evdev codes
    devices.py       which devices are keyboards, mice and controllers
    axes.py          triggers and D-pad as buttons
    output.py        the uinput virtual devices and where each key is sent
    uhid_pad.py      the virtual controller as an Xbox Elite 2 (uhid)
    uhid_edge.py     ... or as a DualSense Edge (uhid, virtual_pad = "dualsense-edge")
    rumble.py        rumble for the uinput virtual controller
    window_watch.py  the focused window (KDE Plasma, via a KWin script)
    steam_library.py read-only access to the Steam library and Steam Input layouts (for the UI)
    konnect.py       optional read-only link to GameSir Konnect
    seen_buttons.py  mouse buttons seen pressed (for the UI)
    paths.py         where files live
"""
