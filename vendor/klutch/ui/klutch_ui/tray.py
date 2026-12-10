"""Klutch's tray icon: click to bring the window back; the menu also pauses the remapper and quits the window."""
import os

from PyQt6.QtCore import QObject, QTimer
from PyQt6.QtDBus import QDBusConnection
from PyQt6.QtGui import QAction, QIcon
from PyQt6.QtWidgets import QApplication, QMenu, QSystemTrayIcon

ICON_FILE = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))),
                         "packaging", "klutch.svg")
TRAY_SERVICE = "org.kde.StatusNotifierWatcher"
TRAY_POLL_MS = 1000
SHOW_WINDOW_AFTER_POLLS = 20     # started with no window but no tray has appeared: show the window after all


class Tray(QObject):
    def __init__(self, backend, win):
        super().__init__(win)
        self.backend, self.win = backend, win
        self.icon = None
        self.polls = 0
        # At login the panel may not be up yet. Qt only checks for a tray once, the first time it's asked, and never
        # looks again, so don't ask it until the panel's service is there.
        self.timer = QTimer(self, interval=TRAY_POLL_MS, timeout=self._wait_for_tray)
        self.timer.start()
        self._wait_for_tray()

    def _wait_for_tray(self):
        bus = QDBusConnection.sessionBus().interface()
        if bus is not None and bus.isServiceRegistered(TRAY_SERVICE).value():
            self.timer.stop()
            self._create()
            return
        self.polls += 1
        if self.polls == SHOW_WINDOW_AFTER_POLLS and not self.win.isVisible():
            self.show_window()

    def _create(self):
        self.menu = QMenu()
        self.menu.addAction("Show Klutch", self.show_window)
        self.remapper_action = QAction(self.menu, triggered=self._toggle_remapper)
        self.menu.addAction(self.remapper_action)
        self.menu.addSeparator()
        self.menu.addAction("Quit window (remapper keeps running)", QApplication.quit)
        self.icon = QSystemTrayIcon(QIcon.fromTheme("klutch", QIcon(ICON_FILE)), self)
        self.icon.setContextMenu(self.menu)
        self.icon.activated.connect(self._activated)
        self.backend.statusChanged.connect(self._status_changed)
        self._status_changed()
        self.icon.show()
        self.backend.setTrayUp(True)

    def _activated(self, reason):
        if reason == QSystemTrayIcon.ActivationReason.Trigger:
            self.show_window()

    def show_window(self):
        # Hide first: under Wayland a window can't tell it was minimized, so a plain show wouldn't bring that one back.
        if not self.win.isActive():
            self.win.hide()
            self.win.show()
            self.win.requestActivate()

    def _toggle_remapper(self):
        if self.backend.testRunning:
            self.backend.togglePause()
        else:
            self.backend.startTest()

    def _status_changed(self):
        running, paused = self.backend.testRunning, self.backend.paused
        self.remapper_action.setText(
            ("Resume remapping" if paused else "Pause remapping") if running else "Start remapper")
        state = ("Paused" if paused else "Live") if running else "Off"
        self.icon.setToolTip(f"Klutch: {state}")
