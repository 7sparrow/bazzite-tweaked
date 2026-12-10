import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "."

// A row of joined buttons; one is picked. Long labels wrap instead of pushing the row wider than its space
// (give it Layout.fillWidth: true inside a narrow panel).
RowLayout {
    id: seg
    property var options: []   // [{label, value}]
    property var value
    signal picked(var value)
    spacing: 0
    Layout.fillWidth: false   // stay compact unless the user of this component asks for the full width
    Layout.fillHeight: false

    Repeater {
        model: seg.options
        delegate: AbstractButton {
            required property var modelData
            required property int index
            readonly property bool on: seg.value === modelData.value
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredWidth: label.implicitWidth + 22
            Layout.minimumWidth: 40
            implicitHeight: Math.max(28, label.implicitHeight + 10)
            leftPadding: 11; rightPadding: 11
            onClicked: if (!on) seg.picked(modelData.value)
            contentItem: Text {
                id: label
                text: modelData.label
                color: on ? "#1a1a1a" : Theme.text
                font.pixelSize: 12
                font.bold: on
                wrapMode: Text.WordWrap
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
            }
            background: Rectangle {
                color: on ? Theme.accent : (parent.hovered ? Theme.line : Theme.panel2)
                border.color: Theme.line
                radius: 4
            }
        }
    }
}
