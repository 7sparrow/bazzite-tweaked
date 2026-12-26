import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "."

// One field of a binding's Sends (remap, long press, double tap, combo): [+ on the first row] keys [✕] [Record Input].
// All keys of all fields go out together. The new row (row -1) waits for a key to add.
RowLayout {
    id: sr
    property var editor
    property int row: 0                 // which Sends field; -1: the new, empty one
    property string shown: ""
    readonly property string capKey: sr.row < 0 ? "send#new" : "send#" + sr.row
    // a macro is copied from Konnect, not typed: its text only shows what it presses
    readonly property bool isMacro: sr.shown.startsWith("Macro (")
    readonly property var groups: editor.sendGroups(editor.raw.send)
    Layout.fillWidth: true
    spacing: 6
    IconButton {
        visible: sr.row === 0
        text: "+"; glyphSize: 22
        enabled: !sr.editor.addingSend
        ToolTip.visible: hovered; ToolTip.text: "Add another field (its keys are sent together with these)"
        onClicked: { sr.editor.capturing = ""; sr.editor.addingSend = true }
    }
    Item { visible: sr.row !== 0; implicitWidth: 34 }   // lined up under the first row's +
    TextField {
        id: stf
        Layout.fillWidth: true
        readOnly: sr.isMacro && text === sr.shown
        // show its start
        onTextChanged: if (sr.isMacro) Qt.callLater(() => { if (sr.isMacro && !stf.activeFocus) stf.ensureVisible(0) })
        onWidthChanged: if (sr.isMacro && !activeFocus) ensureVisible(0)
        text: sr.shown
        placeholderText: sr.row < 0 ? "type a key, or Record Input" : "e.g. M, F1, START"
        Component.onCompleted: if (sr.row < 0) forceActiveFocus()
        onTextEdited: srTyping.restart()
        onAccepted: srTyping.triggered()
        // Tab can't be typed (Qt moves focus with it): while the field waits for a key ("" or "Left Shift + "),
        // pressing Tab enters Tab. A field with a finished key still lets Tab move on.
        Keys.onPressed: (event) => {
            if ((event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) && /^\s*$|\+\s*$/.test(text)) {
                text = text + "Tab"
                cursorPosition = text.length
                srTyping.restart()
                event.accepted = true
            }
        }
        // clicking into a field that has a key adds " + ", ready to type the next key ("D" -> "D + "); it stays
        // in this field ("D + U"). Leaving without typing one takes the " + " off again.
        onActiveFocusChanged: {
            if (activeFocus) {
                if (sr.row >= 0 && !sr.isMacro && text.trim() !== "" && text === sr.shown) {
                    text = sr.shown + " + "
                    cursorPosition = text.length
                }
                return
            }
            if (sr.editor.capturing === sr.capKey) return
            const bare = text.replace(/\s*\+\s*$/, "")
            if (sr.row >= 0 && (bare.trim() === "" || bare === sr.shown))
                text = Qt.binding(() => sr.shown)
        }
        Timer {
            id: srTyping
            interval: 500
            onTriggered: {
                const ed = sr.editor
                const names = ed.parseList(stf.text)
                if (!names.length || names.join(" + ") === sr.shown) return
                for (const n of names) {
                    const err = backend.checkName(n, ed.b.device)
                    if (err) { ed.error = err; return }
                }
                ed.error = ""
                const codes = ed.toCodes(names, ed.b.device)
                const groups = sr.groups.slice()
                if (sr.row < 0) { groups.push(codes); ed.addingSend = false }
                else groups[sr.row] = codes
                ed.setSendGroups(groups)
            }
        }
        background: Rectangle {
            readonly property bool waiting: sr.editor.capturing === sr.capKey
            color: waiting ? "#1c3322" : Theme.panel
            radius: 4
            border.width: waiting || (sr.editor.b && sr.editor.b.enabled) ? 2 : 1
            border.color: waiting ? Theme.good : sr.editor.b && sr.editor.b.enabled ? Theme.accent : Theme.line
        }
    }
    // ✕: several fields: remove this one. The only one: empty it to type/record a new key. The new row: close it.
    IconButton {
        text: "✕"; tint: Theme.bad; glyphSize: 16
        enabled: sr.row < 0 || stf.text !== "" || sr.groups.length > 1
        ToolTip.visible: hovered
        ToolTip.text: sr.row < 0 ? "Don't add a field" : sr.groups.length > 1 ? "Remove this field"
                      : "Clear, then type the new key or use Record Input (the old one stays until you do)"
        onClicked: {
            if (sr.editor.capturing === sr.capKey) sr.editor.capturing = ""
            if (sr.row < 0) sr.editor.addingSend = false
            else if (sr.groups.length > 1) sr.editor.setSendGroups(sr.groups.filter((g, i) => i !== sr.row))
            else { stf.text = ""; stf.forceActiveFocus() }
        }
    }
    Button {
        text: sr.editor.capturing === sr.capKey ? "Stop" : "Record Input"
        ToolTip.visible: hovered
        ToolTip.text: sr.editor.capturing === sr.capKey ? "Stop recording (the keys pressed are already saved)"
                      : "Press keys one after another: each joins this field. Click Stop when done."
        onClicked: sr.editor.capturing = sr.editor.capturing === sr.capKey ? "" : sr.capKey
    }
}
