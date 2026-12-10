#!/usr/bin/python3 -s
"""Klutch's window: edits the bindings file (~/.config/klutch/bindings.toml, or KLUTCH_BINDINGS) that the running
remapper reloads on save, so every edit applies live.

    ui/run.sh                      start it (closes an earlier window first)
    --autostart                    how the login entry starts it (klutch_ui/autostart.py): also start the remapper, and
                                   with Minimize to tray on, stay in the tray with no window
    main.py --screenshot out.png   render once without showing a window (QT_QPA_PLATFORM=offscreen), for checking
                                   the layout; --view=<page> --select=<code> --index=<row> --set=<property>=<value>
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))   # the klutch package (the remapper) next to ui/

os.environ.setdefault("QT_QUICK_CONTROLS_STYLE", "Basic")
from PyQt6.QtCore import QEvent, QMetaObject, Q_ARG, QObject, QTimer, QUrl, QVariant  # noqa: E402
from PyQt6.QtGui import QIcon  # noqa: E402
from PyQt6.QtQml import QQmlApplicationEngine  # noqa: E402
from PyQt6.QtWidgets import QApplication  # noqa: E402

from klutch import paths  # noqa: E402
from klutch_ui.backend import Backend  # noqa: E402
from klutch_ui.tray import Tray  # noqa: E402


class PressWatch(QObject):
    """Tells the window about every mouse press before any item takes it (Main.windowPressed: closing the open
    sidebar panel on a press anywhere else). QML's own handlers only see presses no button or drawing has taken."""

    def __init__(self, win):
        super().__init__(win)
        self.win = win

    def eventFilter(self, obj, ev):
        if ev.type() == QEvent.Type.MouseButtonPress:
            p = ev.position()
            QMetaObject.invokeMethod(self.win, "windowPressed", Q_ARG(QVariant, p.x()), Q_ARG(QVariant, p.y()))
        return False


def screenshot(engine, app, out):
    """Set the window up from --view= / --select= / --index= / --set=, save it as an image after 1.5 s, quit."""
    from PyQt6 import sip
    from PyQt6.QtQuick import QQuickWindow
    win = sip.cast(engine.rootObjects()[0], QQuickWindow)
    for arg in sys.argv:
        if arg.startswith("--view="):
            win.setProperty("view", arg.split("=", 1)[1])
        if arg.startswith("--select="):
            win.setProperty("selCode", arg.split("=", 1)[1])
        if arg.startswith("--set="):
            name, _, val = arg[6:].partition("=")
            win.setProperty(name, int(val) if val.lstrip("-").isdigit() else val)
        if arg.startswith("--index="):
            win.setProperty("selIndex", int(arg.split("=", 1)[1]))
    QTimer.singleShot(1500, lambda: (win.grabWindow().save(out), app.quit()))


def main():
    # PyQt aborts on an uncaught exception in a slot; print it and keep running instead.
    sys.excepthook = lambda *exc: __import__("traceback").print_exception(*exc)
    app = QApplication(sys.argv)
    app.setQuitOnLastWindowClosed(False)   # the window can hide to the tray; Main.qml quits when it really closes
    app.setApplicationName("Klutch")
    app.setDesktopFileName("klutch")
    app.setWindowIcon(QIcon.fromTheme("input-gaming"))
    os.makedirs(os.path.dirname(paths.BINDINGS), exist_ok=True)
    backend = Backend(paths.BINDINGS)
    engine = QQmlApplicationEngine()
    engine.rootContext().setContextProperty("backend", backend)
    autostarted = "--autostart" in sys.argv
    engine.rootContext().setContextProperty("startHidden", autostarted and backend.minimizeToTray)
    engine.load(QUrl.fromLocalFile(os.path.join(HERE, "qml", "Main.qml")))
    if not engine.rootObjects():
        sys.exit(1)
    root = engine.rootObjects()[0]
    root.installEventFilter(PressWatch(root))
    if autostarted:
        backend.startTest()
    if "--screenshot" in sys.argv:
        screenshot(engine, app, sys.argv[sys.argv.index("--screenshot") + 1])
    else:
        Tray(backend, root)
    code = app.exec()
    del engine  # before the backend goes, so QML doesn't see it vanish
    sys.exit(code)


if __name__ == "__main__":
    main()
