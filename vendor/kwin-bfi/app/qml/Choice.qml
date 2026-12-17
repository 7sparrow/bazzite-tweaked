import QtQuick
import QtQuick.Controls as QQC2

// a combo box for one setting: options = [{text, value}]
QQC2.ComboBox {
    id: box
    property var options: []
    property string current
    signal chosen(string value)
    model: options
    textRole: "text"
    valueRole: "value"
    implicitContentWidthPolicy: QQC2.ComboBox.WidestText
    currentIndex: Math.max(0, options.findIndex(o => o.value === current))
    onActivated: {
        chosen(currentValue)
        currentIndex = Qt.binding(() => Math.max(0, options.findIndex(o => o.value === current)))
    }
}
