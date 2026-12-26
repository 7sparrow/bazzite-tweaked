import QtQuick
import QtQuick.Controls
import "."

// A small field for a time in ms, in a macro's step.
TextField {
    id: mf
    property int value: 0
    property int from: 0
    property string hint: ""
    signal edited(int v)
    implicitWidth: 58; implicitHeight: 28
    font.pixelSize: 12
    selectByMouse: true
    text: value
    validator: IntValidator { bottom: mf.from; top: 10000 }
    onTextEdited: if (acceptableInput) edited(parseInt(text))
    color: acceptableInput ? Theme.text : Theme.bad
    ToolTip.visible: hovered && hint !== ""
    ToolTip.delay: 500
    ToolTip.text: hint
}
