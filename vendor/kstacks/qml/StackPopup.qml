/*
    kstacks: an open stack. Plasma's own applet popup (the same window type the Task Manager
    uses for grouped tasks), so it opens, closes and animates like every other panel popup.

    SPDX-License-Identifier: GPL-2.0-or-later
*/
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid

PlasmaCore.PopupPlasmaWindow {
    id: popup

    required property var core
    required property string sid
    required property Item task
    property string view: "grid"

    readonly property var apps: { core.rev; core.orderRev; return core.items(sid); }
    readonly property int columns: Math.max(1, Math.min(4, apps.length))
    readonly property int tile: Kirigami.Units.gridUnit * 5

    width: mainItem.implicitWidth + leftPadding + rightPadding
    height: mainItem.implicitHeight + topPadding + bottomPadding

    visualParent: task
    animated: true
    removeBorderStrategy: Plasmoid.location === PlasmaCore.Types.Floating
            ? PlasmaCore.AppletPopup.AtScreenEdges
            : PlasmaCore.AppletPopup.AtScreenEdges | PlasmaCore.AppletPopup.AtPanelEdges
    margin: (Plasmoid.containmentDisplayHints & PlasmaCore.Types.ContainmentPrefersFloatingApplets) ? Kirigami.Units.largeSpacing : 0
    popupDirection: switch (Plasmoid.location) {
        case PlasmaCore.Types.TopEdge: return Qt.BottomEdge;
        case PlasmaCore.Types.LeftEdge: return Qt.RightEdge;
        case PlasmaCore.Types.RightEdge: return Qt.LeftEdge;
        default: return Qt.TopEdge;
    }

    // Bring the shown rows to the stack's current order (live while scroll-reordering) by moving
    // rows, never rebuilding them; idempotent, so any number of triggers can't double-move.
    function syncModel(): void {
        const want = core.items(sid);
        const have = [];
        for (let i = 0; i < appModel.count; ++i) {
            have.push(appModel.get(i).appId);
        }
        if (have.length !== want.length || want.some(a => have.indexOf(a) < 0)) {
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
        }
        for (let i = 0; i < want.length; ++i) {
            if (appModel.get(i).appId !== want[i]) {
                for (let j = i + 1; j < appModel.count; ++j) {
                    if (appModel.get(j).appId === want[i]) {
                        appModel.move(j, i, 1);
                        break;
                    }
                }
            }
        }
    }
    onAppsChanged: syncModel()

    function dismiss(): void {
        visible = false;
    }
    onVisibleChanged: {
        if (!visible) {
            core.popupClosed(popup);
            Qt.callLater(popup.destroy);
        }
    }
    onActiveChanged: if (!active) closeTimer.restart()
    Component.onDestruction: core.viewClosed()
    property double lastFrame: 0   // TEMP perf
    onFrameSwapped: {
        const t = Date.now();
        if (core.perfLog && lastFrame) console.info("kstacks-perf", t % 100000, "GRID frame gap", t - lastFrame);
        lastFrame = t;
    }
    Timer {
        id: closeTimer
        interval: 100
        onTriggered: if (!popup.active) popup.dismiss()
    }

    mainItem: ColumnLayout {
        spacing: Kirigami.Units.smallSpacing
        Keys.onEscapePressed: popup.dismiss()
        Connections {
            target: popup.core
            function onItemMoved(sid: string, from: int, to: int): void {
                if (sid === popup.sid) {
                    popup.syncModel();
                }
            }
        }
        focus: true

        RowLayout {
            Layout.fillWidth: true
            Kirigami.Heading {
                Layout.fillWidth: true
                Layout.leftMargin: Kirigami.Units.smallSpacing
                level: 3
                text: { popup.core.rev; return popup.core.title(popup.sid); }
                elide: Text.ElideRight
            }
            PlasmaComponents3.ToolButton {
                icon.name: "configure"
                display: PlasmaComponents3.AbstractButton.IconOnly
                text: i18nc("@action:button", "Stack Settings…")
                PlasmaComponents3.ToolTip.text: text
                PlasmaComponents3.ToolTip.visible: hovered
                onClicked: {
                    popup.dismiss();
                    popup.core.configure();
                }
            }
        }

        // Tiles placed by slot (not a GridLayout) so a reordered app glides to its new tile.
        Item {
            id: grid
            readonly property int rowsN: Math.ceil(appModel.count / popup.columns)
            implicitWidth: popup.columns * popup.tile
            implicitHeight: rowsN * popup.tile

            ListModel {
                id: appModel
            }

            // between tiles (while one glides): keep moving the app being reordered
            WheelHandler {
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                onWheel: event => {
                    if (popup.core.movingApp) {
                        popup.core.wheelMove(popup.sid, popup.core.movingApp, event.angleDelta.y, -1, appModel.count);
                    }
                }
            }

            Repeater {
                model: appModel
                delegate: PlasmaComponents3.ItemDelegate {
                    id: tile
                    required property string appId
                    required property int index
                    readonly property string modelData: appId
                    readonly property var info: { popup.core.rev; return popup.core.appInfo(appId); }

                    x: (index % popup.columns) * popup.tile
                    y: Math.floor(index / popup.columns) * popup.tile
                    Behavior on x {
                        NumberAnimation { duration: Kirigami.Units.shortDuration; easing.type: Easing.OutQuad }
                    }
                    Behavior on y {
                        NumberAnimation { duration: Kirigami.Units.shortDuration; easing.type: Easing.OutQuad }
                    }
                    width: popup.tile
                    height: popup.tile
                    focus: index === 0
                    highlighted: popup.core.movingApp === appId
                    z: highlighted ? 1 : 0   // the moving tile passes over the others

                    contentItem: ColumnLayout {
                        spacing: Kirigami.Units.smallSpacing
                        Kirigami.Icon {
                            Layout.alignment: Qt.AlignHCenter
                            Layout.preferredWidth: Kirigami.Units.iconSizes.large
                            Layout.preferredHeight: Kirigami.Units.iconSizes.large
                            source: tile.info.icon || "application-x-executable"
                            active: tile.hovered
                        }
                        PlasmaComponents3.Label {
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                            maximumLineCount: 2
                            wrapMode: Text.Wrap
                            text: tile.info.name || tile.appId
                            textFormat: Text.PlainText
                        }
                    }
                    onClicked: {
                        popup.dismiss();
                        popup.core.launch(appId);
                    }
                    TapHandler {   // middle-click: out of the stack
                        acceptedButtons: Qt.MiddleButton
                        onTapped: popup.core.removeFromStack(popup.sid, tile.appId)
                    }
                    Keys.onReturnPressed: clicked()
                    Keys.onEnterPressed: clicked()
                    // scroll moves the app earlier (up) or later (down) in the stack
                    WheelHandler {
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                        onWheel: event => popup.core.wheelMove(popup.sid, tile.appId, event.angleDelta.y, -1, appModel.count)
                    }
                }
            }
        }
    }

    Component.onCompleted: {
        syncModel();
        visible = true;
    }
}
