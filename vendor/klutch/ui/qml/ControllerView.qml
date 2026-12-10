import QtQuick
import "."

// Picks the drawing for the detected (or chosen) controller.
Loader {
    id: cv
    property string drawing: "xbox360"   // g7pro | xbox360
    property string selected: ""
    property var labelsFor: function(code) { return [] }
    property var lit: ({})
    property var inputs: ({})         // the combo in focus: its other inputs
    property var sends: ({})         // green: what the selected binding sends
    property bool showAll: false     // "Visualize Mapping"
    // where the drawing's left grip ends (x < 0: the drawing doesn't say)
    readonly property point leftGrip: item && item.leftGrip !== undefined ? item.leftGrip : Qt.point(-1, -1)
    signal pick(string code)
    signal remap(string code)

    source: drawing === "g7pro" ? "G7ProView.qml" : "Xbox360View.qml"
    onLoaded: {
        item.selected = Qt.binding(() => cv.selected)
        if (item.hasOwnProperty("inputs")) item.inputs = Qt.binding(() => cv.inputs)
        item.labelsFor = Qt.binding(() => cv.labelsFor)
        item.lit = Qt.binding(() => cv.lit)
        if (item.hasOwnProperty("sends")) item.sends = Qt.binding(() => cv.sends)
        if (item.hasOwnProperty("showAll")) item.showAll = Qt.binding(() => cv.showAll)
        item.pick.connect(code => cv.pick(code))
        item.remap.connect(code => cv.remap(code))
    }
}
