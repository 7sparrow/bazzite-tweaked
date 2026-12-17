kwin-bfi user side: black frame insertion for KWin (the KWin part is patches/kwin/<version>/04-kwin-bfi.patch).
- limiter/: Vulkan layer VK_LAYER_KWIN_BFI_limit (frame cap timed to the strobe, present mode), built by scripts/build-kwin-bfi.sh.
- app/: settings window (PyQt6 + QML), edits ~/.config/kwin-bfi.conf; KWin re-reads it live.
- kwin-bfi: Steam launcher (kwin-bfi %command%). kwin-bfi-floor: dark floor + colour curve switch per game.
- kwin-bfi.conf.example: defaults; the launcher copies it to ~/.config/kwin-bfi.conf (enabled = 1) on first use.
