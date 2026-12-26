"""Klutch's window (Qt/QML). main.py starts it; backend.py is what the QML talks to.

Module map:
    backend.py          everything QML reads and does (Qt properties and slots)
    binding_rows.py     the binding list as the editor shows it (profiles merged with Global)
    toml_writer.py      writing the bindings file back out
    presets.py          profile ids and finding a profile in the file
    labels.py           key names as shown ("Left Shift") and typed names back to codes
    keyboard_layout.py  the keyboard drawing
    mice.py             mouse drawings (from Piper) and onboard button mappings (from ratbagd)
    gamesir.py          GameSir Konnect's games and pad mappings (optional)
    device_scan.py      what's plugged in
    macro_recorder.py   recording a macro, and its text <-> steps for the editor
    macro_filter.py     ignores the controller's own macros while a press is recorded
    live_input.py       presses as they happen (live view, Record Input)
    remapper_status.py  is the remapper running/paused, and the press timing charts
"""
