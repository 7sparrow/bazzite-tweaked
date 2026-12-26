import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "."

// One timing setting of a binding: its name, the value, a "use global" link (shown while the binding sets its own
// value), and a slider. Saves when the slider is let go.
ColumnLayout {
    id: ts
    property string label: ""
    property real value: 0              // the binding's value (ms)
    property bool isDefault: true       // following the profile's / Global's value
    property real from: 0
    property real to: 1000
    property real stepSize: 10
    property bool hasGlobal: true       // false: a setting with no global value, so no "use global"
    property string zeroText: ""        // shown for 0 instead of "0 ms" ("any time", "never", "at once")
    property bool saveUnchanged: false  // let go without moving: still save it as this binding's own value
    readonly property real current: slider.value   // live while dragging
    signal picked(int ms)
    signal useGlobal()

    Layout.fillWidth: true
    spacing: 4

    RowLayout {
        Label { text: ts.label; color: Theme.text; font.pixelSize: 11 }
        Item { Layout.fillWidth: true }
        Text {
            text: slider.value || !ts.zeroText ? Math.round(slider.value) + " ms" : ts.zeroText
            color: Theme.accent; font.pixelSize: 13; font.bold: true
        }
        Text {
            visible: ts.hasGlobal
            text: ts.isDefault ? "(global)" : "use global"
            color: ts.isDefault ? Theme.faint : Theme.accent
            font.pixelSize: 11
            font.underline: !ts.isDefault
            MouseArea { anchors.fill: parent; enabled: !ts.isDefault; cursorShape: Qt.PointingHandCursor
                        onClicked: ts.useGlobal() }
        }
    }
    Slider {
        id: slider
        Layout.fillWidth: true
        from: ts.from; to: ts.to; stepSize: ts.stepSize
        value: ts.value
        onPressedChanged: if (!pressed && (ts.saveUnchanged || Math.round(value) !== Math.round(ts.value)))
                              ts.picked(Math.round(value))
    }
}
