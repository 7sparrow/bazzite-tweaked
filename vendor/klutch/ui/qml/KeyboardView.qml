import QtQuick
import QtQuick.Controls
import "."

// Clickable 108-key board. Keys with bindings get an amber outline and a short label; keys light up as they're sent.
Item {
    id: kb
    property string selected: ""
    property var inputs: ({})         // the other inputs of the combo in focus: shown like the selected button
    function isIn(code) { return selected === code || !!inputs[code] }
    property bool capturing: false   // waiting for the key to send: the board blinks green, clicking a key picks it
    property var sends: ({})         // keys the selected binding sends (and the key just captured): green
    // a binding is in focus (its button selected, or picked from the cards): only it is coloured (green),
    // every other Klutch mapping goes neutral
    readonly property bool focusing: (selected !== "" && labelsFor(selected).length > 0) || Object.keys(sends).length > 0
    property var labelsFor: function(code) { return [] }
    property var lit: ({})
    signal pick(string code)
    signal remap(string code)   // double-click: straight into Remap

    readonly property var keys: backend.keyboardLayout
    readonly property real u: Math.min(width / 22.5, height / 6.25)   // one key unit in pixels
    readonly property real ox: (width - 22.5 * u) / 2
    readonly property real oy: (height - 6.25 * u) / 2

    // blinking green frame while waiting for the key to send
    Rectangle {
        visible: kb.capturing
        x: kb.ox - 8; y: kb.oy - 8
        width: 22.5 * kb.u + 16; height: 6.25 * kb.u + 16
        radius: 8
        color: "transparent"
        border.width: 2
        border.color: Theme.good
        SequentialAnimation on opacity {
            running: kb.capturing
            loops: Animation.Infinite
            NumberAnimation { to: 0.25; duration: 450 }
            NumberAnimation { to: 1; duration: 450 }
        }
    }

    Repeater {
        model: kb.keys
        delegate: Rectangle {
            id: key
            required property var modelData
            readonly property var texts: modelData.code ? kb.labelsFor(modelData.code) : []
            readonly property bool bound: texts.length > 0
            readonly property bool sel: (kb.selected !== "" && kb.selected === modelData.code) || !!kb.inputs[modelData.code]
            readonly property bool on: !!kb.lit[modelData.code]
            readonly property bool usable: modelData.code !== "" && modelData.note === ""
            x: kb.ox + modelData.x * kb.u + 2
            y: kb.oy + modelData.y * kb.u + 2
            width: modelData.w * kb.u - 4
            height: modelData.h * kb.u - 4
            radius: Math.max(3, kb.u * 0.1)
            readonly property bool justCaptured: !!kb.sends[modelData.code]
            readonly property bool selBound: sel && bound            // the binding in focus: green
            color: on ? Theme.accent : selBound ? "#1f5a2c" : sel ? Theme.accentSoft : justCaptured ? "#1f5a2c"
                 : area.containsMouse && usable ? (kb.capturing ? "#1c3322" : Theme.panel2) : Theme.panel
            border.color: selBound || justCaptured ? Theme.good : sel ? Theme.accent
                        : bound && !kb.focusing ? Qt.rgba(0.94, 0.70, 0.24, 0.85) : Theme.line
            border.width: sel || justCaptured ? 2 : 1
            opacity: usable ? 1 : 0.45

            Text {
                anchors { left: parent.left; top: parent.top; leftMargin: kb.u * 0.12; topMargin: kb.u * 0.06 }
                text: key.modelData.label
                color: key.on ? "#1a1a1a" : Theme.text
                font.pixelSize: Math.max(10, kb.u * (key.modelData.label.length > 3 ? 0.24 : 0.32))
            }
            Icon {
                visible: key.bound && key.texts.length === 1 && key.texts[0] === "⇄"
                anchors { left: parent.left; bottom: parent.bottom; leftMargin: kb.u * 0.1; bottomMargin: kb.u * 0.08 }
                name: "cycle"; size: Math.max(10, kb.u * 0.3); weight: 1.6
                color: key.on ? "#1a1a1a" : key.selBound ? Theme.good : kb.focusing ? Theme.dim : Theme.accent
            }
            Text {
                visible: key.bound && !(key.texts.length === 1 && key.texts[0] === "⇄")
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom
                          leftMargin: kb.u * 0.08; rightMargin: kb.u * 0.06; bottomMargin: kb.u * 0.05 }
                text: key.texts.join(" · ")
                color: key.on ? "#1a1a1a" : key.selBound ? Theme.good : kb.focusing ? Theme.dim : Theme.accent
                font.pixelSize: Math.max(9, kb.u * 0.21)
                font.bold: true
                // never cut off with …: wrap to two lines and shrink until it fits the key
                height: key.height * 0.5
                wrapMode: Text.Wrap
                maximumLineCount: 2
                fontSizeMode: Text.Fit
                minimumPixelSize: 6
                verticalAlignment: Text.AlignBottom
            }
            MouseArea {
                id: area
                anchors.fill: parent
                hoverEnabled: true
                enabled: key.usable
                cursorShape: key.usable ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: kb.pick(key.modelData.code)
                    onDoubleClicked: kb.remap(key.modelData.code)
                ToolTip.visible: containsMouse && (key.bound || key.modelData.note !== "")
                ToolTip.text: key.modelData.note || key.texts.join("\n")
            }
            // unusable keys still explain themselves on hover
            MouseArea {
                anchors.fill: parent
                visible: !key.usable
                hoverEnabled: true
                ToolTip.visible: containsMouse
                ToolTip.text: key.modelData.note || "Not a key Linux sees"
            }
        }
    }
}
