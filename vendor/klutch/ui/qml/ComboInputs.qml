import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "."

// Combo inputs: the button to hold and the input to press while it's held. Each can be on its own device.
ColumnLayout {
    id: ci
    property var editor
    readonly property var b: editor ? editor.b : null
    readonly property var raw: editor ? editor.raw : ({})
    // plain kinds, since one physical device can be several kinds (a keyboard with a mouse part)
    readonly property var kindChoices: [{k: "keyboard", t: "Keyboard"}, {k: "mouse", t: "Mouse"}, {k: "controller", t: "Controller"}]
    readonly property var kinds: ["keyboard", "mouse", "controller"]

    Layout.fillWidth: true
    spacing: 10

    Text {
        Layout.fillWidth: true; wrapMode: Text.WordWrap
        color: Theme.faint; font.pixelSize: 11
        text: "Hold the first input down, then press the second: Klutch sends the key below instead of the second "
              + "input's normal action. The two can be on different devices."
    }
    Label { text: "Hold"; color: Theme.text; font.pixelSize: 11 }
    RowLayout {
        Layout.fillWidth: true
        ComboBox {
            model: ci.kindChoices
            textRole: "t"; valueRole: "k"
            implicitWidth: 115  // fits "Controller"; the rest goes to the input field
            currentIndex: Math.max(0, ci.kinds.indexOf(ci.b && ci.b.holdDevice ? ci.b.holdDevice : "keyboard"))
            onActivated: ci.editor.apply({hold_device: currentValue === ci.b.device ? null : currentValue})
        }
        KeyField {
            editor: ci.editor
            field: "hold"
            kind: ci.b && ci.b.holdDevice ? ci.b.holdDevice : "keyboard"
            shown: ci.b && ci.b.holdDevice ? backend.prettyName(ci.raw.hold || "", ci.b.holdDevice) : ""
        }
    }
    Label { text: "Then press"; color: Theme.text; font.pixelSize: 11 }
    RowLayout {
        Layout.fillWidth: true
        ComboBox {
            model: ci.kindChoices
            textRole: "t"; valueRole: "k"
            implicitWidth: 115
            currentIndex: Math.max(0, ci.kinds.indexOf(ci.b ? ci.b.device : "keyboard"))
            // the binding's own device is where the second input comes from
            onActivated: ci.editor.apply({device: currentValue,
                                          hold_device: ci.b.holdDevice === currentValue ? null : ci.b.holdDevice})
        }
        KeyField {
            editor: ci.editor
            field: "with"
            kind: ci.b ? ci.b.device : "keyboard"
            list: true
            shown: ci.b ? ci.editor.prettyList(ci.raw.with) : ""
            placeholder: "e.g. WHEEL_UP, WHEEL_DOWN"
        }
    }
}
