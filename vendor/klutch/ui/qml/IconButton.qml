import QtQuick
import QtQuick.Controls
import "."

// A square button with one big glyph (+, ✕) and a visible frame, so it reads as a button next to a text field.
// tint: the glyph's and frame's colour (accent for add, bad for clear).
AbstractButton {
    id: ib
    property color tint: Theme.accent
    property int glyphSize: 20
    implicitWidth: 34
    implicitHeight: 34
    hoverEnabled: true
    opacity: enabled ? 1 : 0.35
    contentItem: Text {
        text: ib.text
        color: ib.tint
        font.pixelSize: ib.glyphSize
        font.bold: true
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
    }
    background: Rectangle {
        radius: 4
        color: ib.down ? Qt.darker(Theme.panel2, 1.2) : ib.hovered ? Theme.panel2 : Theme.panel
        border.width: ib.hovered ? 2 : 1
        border.color: ib.hovered ? ib.tint : Theme.line
    }
}
