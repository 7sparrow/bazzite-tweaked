/*
    kstacks: the "Also in this stack" row at the bottom of a stack's tooltip (Plasma's own
    tooltip, so it shows, follows and hides with it). Each app is clickable; past 8, a "more"
    tile opens the stack.

    SPDX-License-Identifier: GPL-2.0-or-later
*/
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras
import org.kde.kirigami as Kirigami

ColumnLayout {
    id: row

    required property var core       // null while the tooltip switches tasks
    required property string sid
    required property Item task       // the stack's task button

    readonly property var all: { if (!core) return []; core.rev; core.orderRev; return core.members(sid); }
    readonly property int maxTiles: 8
    readonly property var shown: all.length > maxTiles ? all.slice(0, maxTiles - 1) : all
    readonly property int more: all.length - shown.length

    spacing: Kirigami.Units.smallSpacing
    visible: all.length > 0

    PlasmaComponents3.Label {
        Layout.fillWidth: true          // lets the row take the tooltip's whole width, so it centres
        horizontalAlignment: Text.AlignHCenter
        opacity: 0.7
        font: Kirigami.Theme.smallFont
        text: i18nc("@label kstacks tooltip", "Also in this stack")
    }

    GridLayout {
        Layout.alignment: Qt.AlignHCenter
        columns: Math.min(4, row.shown.length + (row.more ? 1 : 0))
        rowSpacing: 0
        columnSpacing: 0

        Repeater {
            model: row.shown
            delegate: Tile {
                required property string modelData
                readonly property var info: { if (!row.core) return {}; row.core.rev; return row.core.appInfo(modelData); }
                name: info.name || modelData
                iconName: info.icon || "application-x-executable"
                onActivated: {
                    row.task.hideImmediately();
                    row.core.launch(modelData);
                }
                TapHandler {   // middle-click: out of the stack
                    acceptedButtons: Qt.MiddleButton
                    onTapped: row.core.removeFromStack(row.sid, parent.modelData)
                }
            }
        }
        Tile {
            visible: row.more > 0
            name: i18nc("@action kstacks tooltip", "%1 more…", row.more)
            iconName: "view-more-horizontal"
            onActivated: {
                row.task.hideImmediately();
                row.core.open(row.sid, row.task);
            }
        }
    }

    component Tile: PlasmaComponents3.ItemDelegate {
        id: tile
        property string name
        property string iconName
        signal activated()

        // as wide as the name needs (within limits), so short names never get cut
        Layout.preferredWidth: Math.max(Kirigami.Units.gridUnit * 4,
                                        Math.min(Kirigami.Units.gridUnit * 8, nameMetrics.advanceWidth + 2 * padding + Kirigami.Units.smallSpacing))
        padding: Kirigami.Units.smallSpacing
        TextMetrics {
            id: nameMetrics
            font: Kirigami.Theme.smallFont
            text: tile.name
        }
        hoverEnabled: true

        contentItem: ColumnLayout {
            spacing: Kirigami.Units.smallSpacing
            Kirigami.Icon {
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredWidth: Kirigami.Units.iconSizes.medium
                Layout.preferredHeight: Kirigami.Units.iconSizes.medium
                source: tile.iconName
                active: tile.hovered
            }
            PlasmaComponents3.Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                font: Kirigami.Theme.smallFont
                textFormat: Text.PlainText
                text: tile.name
            }
        }
        onClicked: activated()
    }
}
