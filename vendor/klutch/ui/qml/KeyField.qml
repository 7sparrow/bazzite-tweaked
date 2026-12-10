import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "."

// A key/button input of a binding: type a name, or Record Input and press it. Saves once the typed name is valid.
RowLayout {
    id: fld
    property var editor                 // the BindingEditor this field belongs to
    property string field: "send"       // the binding's field it edits
    property string kind: "keyboard"
    property string shown: ""
    property string placeholder: ""
    property bool list: false
    property bool chord: false     // several keys sent together, shown and typed as "KP5 + B"
    property bool steps: false     // cycle: steps split by ",", each step a key or keys joined by "+"
    property bool clearable: false // ✕ empties the field in one go; nothing is saved until a new key is typed/pressed
    Layout.fillWidth: true
    spacing: 6
    // back to showing the saved value (after a clear that wasn't followed by a new key)
    function restore() { tf.text = Qt.binding(() => fld.shown) }
    readonly property bool waitingHere: editor.capturing === fld.field || editor.capturing === fld.field + "+"
    // a new saved value (Record Input, +, another binding picked): show it, unless a key is being typed
    onShownChanged: if (!tf.activeFocus || tf.text.trim() === "" || /[+,]\s*$/.test(tf.text)) restore()
    Connections {
        target: fld.editor
        function onCapturingChanged() { if (!fld.waitingHere && !tf.activeFocus && tf.text.trim() === "") fld.restore() }
    }
    // add another key sent together with the others (Sends KP5 + B)
    IconButton {
        visible: fld.chord
        text: fld.editor.capturing === fld.field + "+" ? "✕" : "+"
        tint: fld.editor.capturing === fld.field + "+" ? Theme.bad : Theme.accent
        glyphSize: fld.editor.capturing === fld.field + "+" ? 16 : 22
        ToolTip.visible: hovered
        ToolTip.text: fld.editor.capturing === fld.field + "+" ? "Stop recording"
                      : fld.steps ? "Record keys sent together with the last step (until you stop)"
                      : "Record keys sent together with these (until you stop)"
        onClicked: fld.editor.capturing = fld.editor.capturing === fld.field + "+" ? "" : fld.field + "+"
    }
    TextField {
        id: tf
        Layout.fillWidth: true
        text: fld.shown
        placeholderText: fld.placeholder
        // apply as you type, once the name is valid (short pause so half-typed names don't flash errors)
        onTextEdited: typing.restart()
        onAccepted: typing.triggered()
        // Tab can't be typed (Qt moves focus with it): while the field waits for a key ("", "A + ", "A, "),
        // pressing Tab enters Tab. A field with a finished key still lets Tab move on.
        Keys.onPressed: (event) => {
            if ((event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) && /^\s*$|[+,]\s*$/.test(text)) {
                text = text + "Tab"
                cursorPosition = text.length
                typing.restart()
                event.accepted = true
            }
        }
        // clicking into a field that already has keys adds the separator, ready for the next key
        // ("D" -> "D + ", a cycle "Y, T" -> "Y, T, "); leaving without typing one takes it off again
        readonly property string sep: fld.steps ? ", " : " + "
        onActiveFocusChanged: {
            if (activeFocus) {
                if (fld.chord && text.trim() !== "" && text === fld.shown) {
                    text = fld.shown + sep
                    cursorPosition = text.length
                }
                return
            }
            const bare = text.replace(/\s*[+,]\s*$/, "")
            if (bare !== text)
                bare === fld.shown || bare.trim() === "" ? fld.restore() : text = bare
            else if (!fld.waitingHere && text.trim() === "")
                fld.restore()
        }
        Timer {
            id: typing
            interval: 500
            onTriggered: {
                if (tf.text.trim() === "" || tf.text === fld.shown) return
                const ed = fld.editor
                const names = fld.list || fld.chord || fld.steps ? ed.parseList(tf.text) : [tf.text.trim()]
                const value = fld.steps ? ed.parseSteps(tf.text)
                            : fld.list || fld.chord ? (names.length === 1 ? names[0] : names) : names[0]
                ed.tryApply(names, fld.kind, {[fld.field]: ed.toCodes(value, fld.kind)})
            }
        }
        // yellow outline; green while waiting for a press; plain when the binding is switched off
        background: Rectangle {
            id: fieldBg
            readonly property bool waiting: fld.waitingHere
            readonly property bool live: !!(fld.editor.b && fld.editor.b.enabled)
            color: waiting ? "#1c3322" : Theme.panel
            radius: 4
            border.width: waiting || live ? 2 : 1
            border.color: waiting ? Theme.good : live ? Theme.accent : Theme.line
            // the blinking green sits on top, so the normal outline's colour is never touched
            Rectangle {
                anchors.fill: parent
                radius: 4
                color: "transparent"
                border.width: 3
                border.color: "#9ef0ad"
                visible: fieldBg.waiting
                SequentialAnimation on opacity {
                    running: fieldBg.waiting
                    loops: Animation.Infinite
                    NumberAnimation { to: 0.3; duration: 450 }
                    NumberAnimation { to: 1; duration: 450 }
                }
            }
        }
    }
    IconButton {
        visible: fld.clearable
        text: "✕"
        tint: Theme.bad
        glyphSize: 16
        enabled: tf.text !== ""
        ToolTip.visible: hovered
        ToolTip.text: "Clear, then type the new key or use Record Input (the old one stays until you do)"
        onClicked: { if (fld.editor.capturing !== "") fld.editor.capturing = ""; tf.text = ""; tf.forceActiveFocus() }
    }
    Button {
        // Sends fields record until Stop; hold/with stop by themselves after one press
        readonly property bool multi: fld.field.startsWith("send")
        text: fld.editor.capturing === fld.field ? "Stop" : "Record Input"
        hoverEnabled: multi
        ToolTip.visible: multi && hovered
        ToolTip.text: fld.editor.capturing === fld.field ? "Stop recording (the keys pressed are already saved)"
                      : fld.steps ? "Press keys: each starts the next step, keys held together make one step. Click Stop when done."
                      : "Press keys one after another: each joins this field. Click Stop when done."
        onClicked: fld.editor.capturing = fld.editor.capturing === fld.field ? "" : fld.field
    }
}
