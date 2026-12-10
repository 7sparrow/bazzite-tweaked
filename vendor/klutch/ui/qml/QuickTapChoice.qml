import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "."

// "Quick tap of <button>": when the button's own press goes out while it also has a long press, double tap or combo.
// Each action has its own choice (short_press = on_release | instant), so changing one never changes another.
ColumnLayout {
    id: qt
    property var editor
    readonly property var b: editor ? editor.b : null
    property var options: []            // [{label, value}] for the Segmented
    property string help: ""            // explains the picked choice
    property bool styledHelp: false     // help is rich text
    // A button with several actions (e.g. Long Press + Double Tap) is handled as one: it always waits to see which
    // you meant, so this choice can't apply there. Say so instead of offering it (not for combos).
    property bool followsSharedButton: true
    readonly property bool shared: followsSharedButton && !!b && b.sharesButton

    Layout.fillWidth: true
    spacing: 6

    Label { text: "Quick tap of " + (qt.b ? qt.b.triggerPretty : ""); color: Theme.text; font.pixelSize: 11 }
    Text {
        visible: qt.shared
        Layout.fillWidth: true; wrapMode: Text.WordWrap; color: Theme.faint; font.pixelSize: 11
        text: !qt.b ? "" : qt.b.triggerPretty + " has more than one action, so a quick tap always waits until it's "
              + "clear which one you meant: only one of them is sent. This choice applies once " + qt.b.triggerPretty
              + " has just this action."
    }
    Segmented {
        Layout.fillWidth: true
        visible: !qt.shared
        options: qt.options
        value: qt.b ? qt.b.shortPress : ""
        onPicked: v => qt.editor.apply({short_press: v})
    }
    Text {
        visible: !qt.shared
        Layout.fillWidth: true; wrapMode: Text.WordWrap; color: Theme.faint; font.pixelSize: 11
        textFormat: qt.styledHelp ? Text.StyledText : Text.PlainText
        text: qt.help
    }
}
