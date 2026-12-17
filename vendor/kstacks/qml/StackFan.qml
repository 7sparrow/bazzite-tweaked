/*
    kstacks: an open stack as a fan (macOS style). The apps spring out of the stack's icon in a
    gentle arc away from the panel, nearest first, name pills on the outside of the curve. No
    background: only the icons and their pills are drawn. Closes when it loses focus, when an
    app is picked, on Esc, or on a click on the stack's icon.

    SPDX-License-Identifier: GPL-2.0-or-later
*/
pragma ComponentBehavior: Bound

import QtQuick

import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid

PlasmaCore.Dialog {
    id: fan

    required property var core
    required property string sid
    required property Item task
    property string view: "fan"

    readonly property var apps: { core.rev; core.orderRev; return core.items(sid).slice(0, core.fanCapacity()); }
    readonly property int n: apps.length
    readonly property int icon: core.fanIcon
    readonly property real step: core.fanStep
    readonly property real radius: icon * 70                  // big radius: a slight curve (~12° at the top)
    readonly property int margin: Kirigami.Units.largeSpacing
    readonly property int pillMax: Kirigami.Units.gridUnit * 14
    readonly property bool top: Plasmoid.location === PlasmaCore.Types.TopEdge
    readonly property int vdir: top ? 1 : -1                   // away from the panel
    property int hdir: 1                                       // curves right, left near the screen's right edge

    // 0 = folded into the stack's icon, 1 = open
    property real progress: 0
    property bool closing: false

    // The apps as a model that moves rows (not rebuilt), so a reordered app keeps its delegate
    // and animates to its new place.
    // Bring the shown rows to the stack's current order (live while scroll-reordering) by moving
    // rows, never rebuilding them; idempotent, so any number of triggers can't double-move.
    // Where each app sits (appId -> slot). A reorder only changes this: the items stay where they
    // are in the scene and glide to their new slot (moving rows re-sorts the scene, which stalls
    // a frame or two).
    property var slotOf: ({})
    // Glide clock. A plain timer, not Qt's animation clock: in plasmashell that clock isn't
    // reliably driven for this popup window (measured: 3 frames per glide, then a jump).
    // 12-17: 0 = each scroll notch puts the app in its new place at once (as the KWin-script
    // version did, which the user found smoother). Back to Kirigami.Units.shortDuration for the glide.
    readonly property int glideDuration: 0
    property double clock: Date.now()
    property double glideUntil: 0

    function syncSlots(): void {
        clock = Date.now();
        glideUntil = clock + glideDuration + 20;
        const m = {};
        core.items(sid).slice(0, core.fanCapacity()).forEach((a, i) => m[a] = i);
        slotOf = m;
    }
    function syncModel(): void {
        syncSlots();
        const want = core.items(sid).slice(0, core.fanCapacity());
        const have = [];
        for (let i = 0; i < appModel.count; ++i) {
            have.push(appModel.get(i).appId);
        }
        // same apps: positions are enough
        if (have.length === want.length && want.every(a => have.indexOf(a) >= 0)) {
            return;
        }
        // apps removed or added (middle-click, settings): drop/append just those rows, so the
        // rest keep their items and glide to their new places
        for (let i = appModel.count - 1; i >= 0; --i) {
            if (want.indexOf(appModel.get(i).appId) < 0) {
                appModel.remove(i);
            }
        }
        const kept = [];
        for (let i = 0; i < appModel.count; ++i) {
            kept.push(appModel.get(i).appId);
        }
        want.forEach(a => {
            if (kept.indexOf(a) < 0) {
                appModel.append({ appId: a });
            }
        });
        sizeN = Math.max(sizeN, appModel.count);
    }
    // apps the window is sized for: it keeps its size while open (shrinking it would shift the
    // apps for a frame when one is removed)
    property int sizeN: 0
    onAppsChanged: syncModel()

    // distance along the arc of item i from the panel edge
    function along(i: int): real {
        return margin + icon / 2 + i * step;
    }
    function arc(s: real): point {
        const th = s / radius;
        return Qt.point(hdir * radius * (1 - Math.cos(th)), radius * Math.sin(th));
    }
    readonly property real reach: n ? arc(along(n - 1)).x * hdir : 0
    readonly property real reachMax: sizeN ? arc(along(sizeN - 1)).x * hdir : 0

    location: PlasmaCore.Types.Floating
    type: PlasmaCore.Dialog.PopupMenu
    flags: Qt.WindowStaysOnTopHint
    backgroundHints: PlasmaCore.Types.NoBackground
    hideOnWindowDeactivate: false

    // Place the window so the arc starts at the stack icon's centre, at the panel's edge.
    function place(): void {
        const w = canvas.width, h = canvas.height;
        // the stack icon's centre (a stack's button is wider than its icon: the mini icons' room
        // is on the icon's right)
        const c = task.mapToGlobal((task.width - (task.kreserve || 0)) / 2, top ? task.height : 0);
        const scr = task.Window.window ? task.Window.window.screen : null;
        if (scr) {
            hdir = c.x + reach + icon + margin > scr.virtualX + scr.width ? -1 : 1;
        }
        x = Math.round(c.x - w / 2);
        y = Math.round(top ? c.y : c.y - h);
    }

    function dismiss(): void {
        if (closing || !visible) {
            return;
        }
        closing = true;
        openAnim.stop();
        closeAnim.duration = Kirigami.Units.longDuration * Math.max(0.3, progress);
        closeAnim.start();
    }
    function finish(): void {
        visible = false;
        core.popupClosed(fan);
        Qt.callLater(fan.destroy);
    }
    onActiveChanged: if (!active && progress > 0) deactivateTimer.restart()
    Component.onDestruction: core.viewClosed()
    property double lastFrame: 0   // TEMP perf
    onFrameSwapped: {
        const t = Date.now();
        if (core.perfLog && lastFrame) {
            const sl = [];
            for (let i = 0; i < rep.count; ++i) { const it = rep.itemAt(i); if (it) sl.push(it.slot.toFixed(2)); }
            console.info("kstacks-perf", t % 100000, "frame gap", t - lastFrame, "slots", sl.join(" "), "short", Kirigami.Units.shortDuration, "long", Kirigami.Units.longDuration);
        }
        lastFrame = t;
    }
    mainItem: Item {
        id: canvas
        // symmetric around the stack icon's centre so the window can be centred on it
        width: 2 * (fan.pillMax + fan.icon + fan.reachMax + 2 * fan.margin)
        height: fan.along(Math.max(0, fan.sizeN - 1)) + fan.icon / 2 + fan.margin
        focus: true
        Keys.onEscapePressed: fan.dismiss()
        Connections {
            target: fan.core
            function onItemMoved(sid: string, from: int, to: int): void {
                if (sid === fan.sid) {
                    fan.syncModel();
                }
            }
        }

        ListModel {
            id: appModel
        }

        Timer {   // the glide clock (see glideDuration); also drives frames for open/close
            interval: 4
            repeat: true
            // also while the fan opens or folds away: same frame problem as the glide
            running: fan.glideUntil > 0 || openAnim.running || closeAnim.running
            onTriggered: {
                fan.clock = Date.now();
                fan.update();   // ask for the frame explicitly: moved items alone don't get one here
                if (fan.glideUntil && fan.clock > fan.glideUntil) {
                    fan.glideUntil = 0;
                }
            }
        }


        Timer {
            id: deactivateTimer
            interval: 50
            onTriggered: if (!fan.active) fan.dismiss()
        }

        NumberAnimation {
            id: openAnim
            target: fan; property: "progress"; to: 1
            duration: Kirigami.Units.veryLongDuration
        }
        NumberAnimation {
            id: closeAnim
            target: fan; property: "progress"; to: 0
            onFinished: fan.finish()
        }

        // a click on the empty part of the window closes the fan, like a click outside it
        MouseArea {
            anchors.fill: parent
            onClicked: fan.dismiss()
            // between apps (where the pointer lands while an app glides away): keep moving the
            // app being reordered
            onWheel: wheel => {
                if (fan.core.movingApp) {
                    fan.core.wheelMove(fan.sid, fan.core.movingApp, wheel.angleDelta.y, fan.top ? -1 : 1, appModel.count);
                }
            }
        }

        Repeater {
            id: rep
            model: appModel

            delegate: Item {
                id: fi
                required property int index
                required property string appId
                // where along the fan it sits; glides to its new place when it's reordered
                // glides from where it was to its new slot (OutCubic, KDE's duration)
                readonly property real target: fan.slotOf[appId] ?? index
                property real from: target
                property double since: 0
                onTargetChanged: {
                    from = slot;
                    since = Date.now();
                }
                readonly property real glideK: fan.glideDuration > 0 ? Math.min(1, Math.max(0, (fan.clock - since) / fan.glideDuration)) : 1
                readonly property real slot: from + (target - from) * (1 - Math.pow(1 - glideK, 3))
                // the app being moved swings out to the side (away from its name) and passes over
                // the one it swaps with, instead of sliding through it
                readonly property bool mover: fan.core.movingApp === appId
                readonly property real swing: mover && from !== target ? Math.sin(Math.PI * glideK) * fan.icon * 0.5 : 0
                z: mover ? 1 : 0
                readonly property var info: { fan.core.rev; return fan.core.appInfo(appId); }
                // staggered: nearest items leave first on open, farthest fold in first on close
                readonly property real delay: fan.n > 1 ? (fan.slotOf[appId] ?? index) / (fan.n - 1) * 0.45 : 0
                readonly property real t: {
                    const x = Math.max(0, Math.min(1, (fan.progress - delay) / 0.55));
                    return 1 - Math.pow(1 - x, 3);
                }
                readonly property real s: fan.along(slot) * t
                readonly property point p: fan.arc(s)
                // while scroll-reordering, the app being moved stays lit (not whatever is under the pointer)
                readonly property bool lit: !fan.closing && (fan.core.movingApp ? fan.core.movingApp === appId : hit.containsMouse)

                width: fan.icon
                height: fan.icon
                x: canvas.width / 2 + p.x + fan.hdir * swing - width / 2
                y: (fan.top ? p.y : canvas.height - p.y) - height / 2
                rotation: fan.core.perfOff.indexOf("rot") >= 0 ? 0 : -fan.vdir * fan.hdir * (s / fan.radius) * 180 / Math.PI
                scale: 0.4 + 0.6 * t
                opacity: Math.min(1, t * 3)

                Kirigami.Icon {
                    anchors.fill: parent
                    visible: fan.core.perfOff.indexOf("icon") < 0
                    source: fi.info.icon || "application-x-executable"
                    active: fi.lit
                    scale: fi.lit ? 1.08 : 1
                    Behavior on scale { NumberAnimation { duration: Kirigami.Units.shortDuration } }
                }

                Rectangle {
                    id: pill
                    visible: fan.core.perfOff.indexOf("pill") < 0
                    readonly property color bg: Kirigami.Theme.backgroundColor
                    readonly property color fg: Kirigami.Theme.textColor
                    anchors.verticalCenter: parent.verticalCenter
                    x: fan.hdir > 0 ? -width - Kirigami.Units.largeSpacing : parent.width + Kirigami.Units.largeSpacing
                    width: label.width + 2 * Kirigami.Units.largeSpacing
                    height: label.implicitHeight + 2 * Kirigami.Units.smallSpacing
                    radius: height / 2
                    antialiasing: true
                    color: fi.lit ? Kirigami.Theme.highlightColor : Qt.rgba(bg.r, bg.g, bg.b, 0.9)
                    border.width: 1
                    border.color: Qt.rgba(fg.r, fg.g, fg.b, 0.12)
                    opacity: Math.max(0, (fi.t - 0.6) / 0.4)

                    PlasmaComponents3.Label {
                        id: label
                        anchors.centerIn: parent
                        renderType: Text.QtRendering   // tilted along the arc: hinted text turns jagged
                        width: Math.min(implicitWidth, fan.pillMax - 2 * Kirigami.Units.largeSpacing)
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        color: fi.lit ? Kirigami.Theme.highlightedTextColor : Kirigami.Theme.textColor
                        text: fi.info.name || fi.appId
                    }
                }

                MouseArea {
                    id: hit
                    // icon + pill are one target
                    x: Math.min(0, pill.x)
                    width: Math.max(parent.width, pill.x + pill.width) - x
                    height: parent.height
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                    onClicked: mouse => {
                        if (mouse.button === Qt.MiddleButton) {
                            fan.core.removeFromStack(fan.sid, fi.appId);   // middle-click: out of the stack
                            return;
                        }
                        fan.dismiss();
                        fan.core.launch(fi.appId);
                    }
                    // scrolling "up" moves the app away from the panel
                    onWheel: wheel => fan.core.wheelMove(fan.sid, fi.appId, wheel.angleDelta.y, fan.top ? -1 : 1, appModel.count)
                }
            }
        }
    }

    Component.onCompleted: {
        syncModel();
        place();
        visible = true;
        requestActivate();
        openAnim.start();
    }
}
