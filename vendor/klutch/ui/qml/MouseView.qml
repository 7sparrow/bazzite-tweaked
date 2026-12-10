import QtQuick
import "."

// Picks the mouse drawing: the detected model's Piper drawing if it's been imported, else a generic mouse.
Loader {
    id: mv
    property string selected: ""
    property var labelsFor: function(code) { return [] }
    property var lit: ({})
    property var inputs: ({})         // the combo in focus: its other inputs
    property var sends: ({})         // green: what the selected binding sends
    signal pick(string code)
    signal remap(string code)

    readonly property var info: backend.mouse
    source: info.drawing ? "PiperMouseView.qml" : "GenericMouseView.qml"
    onLoaded: {
        item.selected = Qt.binding(() => mv.selected)
        if (item.hasOwnProperty("inputs")) item.inputs = Qt.binding(() => mv.inputs)
        item.labelsFor = Qt.binding(() => mv.labelsFor)
        item.lit = Qt.binding(() => mv.lit)
        if (item.hasOwnProperty("sends")) item.sends = Qt.binding(() => mv.sends)
        if (item.hasOwnProperty("info")) item.info = Qt.binding(() => mv.info)
        item.pick.connect(code => mv.pick(code))
        item.remap.connect(code => mv.remap(code))
    }
}
