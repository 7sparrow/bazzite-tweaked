/*
    kstacks: small icons on a stack's task button showing what else is in the stack.
    Part of the task button itself, so it moves, fades and highlights with it. Sized so the
    whole column always fits the button's height.

    SPDX-License-Identifier: GPL-2.0-or-later
*/
import QtQuick

import org.kde.kirigami as Kirigami

Item {
    id: badges

    required property var icons
    // what's drawn: only replaced when the icons really change, so a save or refresh elsewhere
    // never rebuilds (flickers) them
    property var shown: []
    function sync(): void {
        if (JSON.stringify(icons) !== JSON.stringify(shown)) {
            shown = icons.slice();
        }
    }
    onIconsChanged: sync()
    // a rebuilt stack button's old mini icons: shown first, then cross-faded to the current ones
    property var startFrom: null
    property bool ready: false   // after the first fill: later new slots fade in
    Component.onCompleted: {
        if (startFrom && startFrom.length) {
            shown = startFrom.slice();
            Qt.callLater(sync);
        } else {
            sync();
        }
        ready = true;
    }
    required property real cell    // height available (the task button's icon box)
    required property real iconSize    // the stack icon as drawn (often smaller than its box)

    readonly property int count: Math.max(1, shown.length)
    readonly property int gap: Math.max(1, Math.round(cell * 0.04))
    // relative to the drawn icon, so the look is the same at every panel thickness; more icons,
    // smaller icons
    readonly property real share: count >= 3 ? 0.32 : count === 2 ? 0.4 : 0.44
    readonly property int size: Math.max(6, Math.floor(Math.min(iconSize * share, (cell - gap * (count - 1)) / count)))
    // beside the icon, never on it: this far from the drawn icon's edge (scales with the panel)
    readonly property real overlap: -gap

    implicitWidth: size
    implicitHeight: cell

    Column {
        anchors.verticalCenter: parent.verticalCenter
        spacing: badges.gap

        Repeater {
            // by slot, not by icon: a slot whose icon changes (a reorder) cross-fades instead of being rebuilt
            model: badges.shown.length
            // Drawn at 48 px and scaled down: at their real (tiny) size icon themes hand out their
            // small, often monochrome variant (Dolphin became a plain folder outline).
            delegate: Item {
                id: badge
                required property int index
                readonly property string modelData: badges.shown[index] ?? ""
                width: badges.size
                height: badges.size
                // a slot added later (an app joined the stack) fades in. Decided once, when the slot is made:
                // tied to `ready` itself, every slot of every rebuilt stack button faded in as ready turned
                // true (a base-app swap rebuilds all buttons, so all mini icons flickered)
                NumberAnimation {
                    id: slotFade
                    target: badge
                    property: "opacity"
                    from: 0
                    to: 1
                    duration: Kirigami.Units.longDuration
                    easing.type: Easing.OutQuad
                }
                Component.onCompleted: if (badges.ready) slotFade.start()
                Kirigami.Icon {
                    width: 48
                    height: 48
                    transformOrigin: Item.TopLeft
                    scale: badge.width / 48
                    smooth: true
                    source: badge.modelData
                    animated: true   // kstacks: a changed icon cross-fades
                    fallback: "application-x-executable"
                }
            }
        }
    }
}
