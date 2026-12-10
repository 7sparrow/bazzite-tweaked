import QtQuick
import QtQuick.Controls
import QtQuick.Shapes
import "."

// Top-down mouse with gold leader lines, like the controller view. Which buttons are drawn comes from the mouse
// itself: what it declares, confirmed by what's been seen pressed (mice declare more than they have).
Item {
    id: view
    property string selected: ""
    property var inputs: ({})         // the other inputs of the combo in focus: shown like the selected button
    function isIn(code) { return selected === code || !!inputs[code] }
    property var labelsFor: function(code) { return [] }
    property var lit: ({})
    // a binding is in focus (its button selected, or picked from the cards): only it is coloured (green),
    // every other Klutch mapping goes neutral
    readonly property bool focusing: (selected !== "" && labelsFor(selected).length > 0) || Object.keys(sends).length > 0
    signal pick(string code)
    signal remap(string code)   // double-click: straight into Remap

    property var info: backend.mouse
    readonly property var declared: info.declared || []
    readonly property var seen: info.seen || []
    readonly property real dw: 900
    readonly property real dh: 500
    readonly property real s: Math.min(width / dw, height / dh)

    function has(code) { return declared.indexOf(code) >= 0 }
    function found(code) { return seen.indexOf(code) >= 0 }
    readonly property var standard: ["BTN_LEFT", "BTN_RIGHT", "BTN_MIDDLE", "BTN_SIDE", "BTN_EXTRA"]
    // extra buttons (G502: up to 11 more): only ones that have been pressed get drawn
    readonly property var extras: declared.filter(c => standard.indexOf(c) < 0 && found(c)).slice(0, 6)
    readonly property int unseenExtras: declared.filter(c => standard.indexOf(c) < 0 && !found(c)).length

    readonly property var buttons: {
        const b = [
            {code: "WHEEL_UP", name: "Scroll ↑", side: "right", y: 40, line: [[670, 40], [462, 40], [452, 64]], spot: [450, 64, 10]},
            {code: "BTN_LEFT", name: "Left click", side: "left", y: 80, line: [[230, 80], [330, 80], [385, 118]], spot: [385, 130, 34]},
            {code: "BTN_RIGHT", name: "Right click", side: "right", y: 80, line: [[670, 80], [570, 80], [515, 118]], spot: [515, 130, 34]},
            {code: "BTN_MIDDLE", name: "Middle click", side: "right", y: 140, line: [[670, 140], [465, 140]], spot: [450, 120, 14]},
            {code: "WHEEL_DOWN", name: "Scroll ↓", side: "right", y: 200, line: [[670, 200], [470, 200], [452, 178]], spot: [450, 178, 10]}
        ]
        if (info.tilt)
            b.push({code: "TILT", name: "Tilt ← →", side: "right", y: 260, line: [[670, 260], [560, 260], [478, 124]], spot: [478, 120, 8], soon: true})
        if (has("BTN_EXTRA"))
            b.push({code: "BTN_EXTRA", name: "Forward", side: "left", y: 222, line: [[230, 222], [288, 222]], spot: [298, 222, 16], dim: !found("BTN_EXTRA")})
        if (has("BTN_SIDE"))
            b.push({code: "BTN_SIDE", name: "Back", side: "left", y: 288, line: [[230, 288], [288, 288]], spot: [298, 288, 16], dim: !found("BTN_SIDE")})
        for (let i = 0; i < extras.length; i++) {
            const y = 340 + i * 30
            b.push({code: extras[i], name: "Button " + extras[i].replace(/^BTN_/, "").toLowerCase(), side: "left", y: y,
                    line: [[230, y], [352, y]], spot: [362, y, 9], extra: true})
        }
        return b
    }

    Item {
        width: view.dw; height: view.dh
        x: (view.width - view.dw * view.s) / 2
        y: (view.height - view.dh * view.s) / 2
        scale: view.s
        transformOrigin: Item.TopLeft

        Shape {
            preferredRendererType: Shape.CurveRenderer
            ShapePath {   // body
                strokeColor: Theme.outline; strokeWidth: 2; fillColor: "transparent"; joinStyle: ShapePath.RoundJoin
                PathSvg { path: "M 450 40 C 545 40 595 95 598 180 C 602 270 590 380 562 440 C 535 492 365 492 338 440 C 310 380 298 270 302 180 C 305 95 355 40 450 40 Z" }
            }
            ShapePath {   // button split and centre line (broken around the wheel)
                strokeColor: Theme.outline; strokeWidth: 1.6; fillColor: "transparent"
                PathSvg { path: "M 304 205 C 380 224 520 224 596 205 M 450 40 L 450 76 M 450 166 L 450 216" }
            }
        }
        // left / right click highlight
        Repeater {
            model: [{code: "BTN_LEFT", d: "M 450 40 L 450 216 C 400 214 350 212 304 205 C 305 110 360 42 450 40 Z"},
                    {code: "BTN_RIGHT", d: "M 450 40 L 450 216 C 500 214 550 212 596 205 C 595 110 540 42 450 40 Z"}]
            delegate: Shape {
                required property var modelData
                visible: view.isIn(modelData.code) || !!view.lit[modelData.code]
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    strokeColor: Theme.accent; strokeWidth: 2.6
                    fillColor: view.lit[modelData.code] ? Qt.rgba(0.94, 0.70, 0.24, 0.45) : Qt.rgba(0.94, 0.70, 0.24, 0.12)
                    PathSvg { path: modelData.d }
                }
            }
        }
        // wheel
        Rectangle {
            x: 438; y: 80; width: 24; height: 82; radius: 12
            color: view.lit["BTN_MIDDLE"] ? Theme.accent : "transparent"
            border.color: view.isIn("BTN_MIDDLE") ? Theme.accent : Theme.outline
            border.width: view.isIn("BTN_MIDDLE") ? 2.6 : 1.6
            Repeater {
                model: 5
                delegate: Rectangle { required property int index; x: 5; width: 14; height: 1.4; y: 16 + index * 12; color: Theme.faint }
            }
        }
        Text { x: 443; y: 58; text: "▲"; color: view.isIn("WHEEL_UP") ? Theme.accent : Theme.faint; font.pixelSize: 12 }
        Text { x: 443; y: 166; text: "▼"; color: view.isIn("WHEEL_DOWN") ? Theme.accent : Theme.faint; font.pixelSize: 12 }
        // side buttons
        Repeater {
            model: [{code: "BTN_EXTRA", y: 196}, {code: "BTN_SIDE", y: 262}]
            delegate: Rectangle {
                required property var modelData
                visible: view.has(modelData.code)
                x: 288; y: modelData.y; width: 20; height: 52; radius: 8
                color: view.lit[modelData.code] ? Theme.accent : Theme.bg
                border.color: view.isIn(modelData.code) ? Theme.accent : Theme.outline
                border.width: view.isIn(modelData.code) ? 2.6 : 1.6
                opacity: view.found(modelData.code) ? 1 : 0.45
            }
        }
        // extra buttons that have been seen
        Repeater {
            model: view.extras
            delegate: Rectangle {
                required property var modelData
                required property int index
                x: 362 - 9; y: 340 + index * 30 - 9; width: 18; height: 18; radius: 9
                color: view.lit[modelData] ? Theme.accent : "transparent"
                border.color: view.isIn(modelData) ? Theme.accent : Theme.outline
                border.width: 1.6
            }
        }

        // leader lines
        Repeater {
            model: view.buttons
            delegate: Item {
                id: leader
                required property var modelData
                readonly property bool bound: view.labelsFor(modelData.code).length > 0
                readonly property color c: modelData.soon || modelData.dim ? Qt.rgba(0.6, 0.6, 0.6, 0.35)
                                         : view.isIn(modelData.code) ? (bound ? Theme.good : Theme.accent)
                                         : bound && !view.focusing ? Theme.accent : Qt.rgba(0.62, 0.62, 0.66, 0.55)
                Shape {
                    preferredRendererType: Shape.CurveRenderer
                    ShapePath {
                        strokeColor: leader.c
                        strokeWidth: view.isIn(leader.modelData.code) ? 2.2 : 1.4
                        fillColor: "transparent"
                        PathPolyline { path: leader.modelData.line.map(p => Qt.point(p[0], p[1])) }
                    }
                }
                Rectangle {
                    readonly property var end: leader.modelData.line[leader.modelData.line.length - 1]
                    x: end[0] - 3.5; y: end[1] - 3.5; width: 7; height: 7; radius: 3.5
                    color: leader.c
                }
            }
        }

        // labels
        Repeater {
            model: view.buttons
            delegate: Item {
                id: lab
                required property var modelData
                readonly property var texts: view.labelsFor(modelData.code)
                readonly property bool sel: view.isIn(modelData.code)
                readonly property bool rtl: modelData.side === "left"
                width: row.implicitWidth; height: row.implicitHeight
                x: rtl ? 230 - width - 8 : 670 + 8
                y: modelData.y - height / 2
                Row {
                    id: row
                    spacing: 7
                    layoutDirection: lab.rtl ? Qt.RightToLeft : Qt.LeftToRight
                    Text {
                        anchors.baseline: mapping.baseline
                        text: lab.modelData.name + (lab.modelData.dim ? " · press it once" : "")
                        color: lab.sel ? (lab.texts.length > 0 ? Theme.good : Theme.accent) : Theme.dim
                        font.pixelSize: 16
                    }
                    // cycle: a drawn icon instead of a font symbol
                    Icon {
                        visible: lab.texts.indexOf("⇄") >= 0
                        anchors.verticalCenter: mapping.verticalCenter
                        name: "cycle"; size: 16; weight: 1.8
                        color: Theme.accent
                    }
                    Text {
                        id: mapping
                        text: lab.texts.filter(t => t !== "⇄").join("  ·  ")
                        color: lab.sel ? Theme.good : view.focusing ? Theme.dim : Theme.accent
                        font.pixelSize: 16
                        width: Math.min(implicitWidth, 170)
                        // too long: shrink to fit, never cut off with …
                        fontSizeMode: Text.HorizontalFit
                        minimumPixelSize: 9
                    }
                }
                MouseArea {
                    anchors.fill: parent; anchors.margins: -5
                    enabled: !lab.modelData.soon
                    cursorShape: Qt.PointingHandCursor
                    hoverEnabled: true
                    onClicked: view.pick(lab.modelData.code)
                    onDoubleClicked: view.remap(lab.modelData.code)
                    ToolTip.visible: containsMouse && lab.texts.length > 0
                    ToolTip.text: lab.texts.join("\n")
                }
            }
        }
        // click targets on the drawing
        Repeater {
            model: view.buttons.filter(b => !b.soon)
            delegate: MouseArea {
                required property var modelData
                x: modelData.spot[0] - modelData.spot[2]; y: modelData.spot[1] - modelData.spot[2]
                width: modelData.spot[2] * 2; height: width
                cursorShape: Qt.PointingHandCursor
                onClicked: view.pick(modelData.code)
                    onDoubleClicked: view.remap(modelData.code)
            }
        }

        Text {
            x: 450 - width / 2; y: 478
            text: (view.info.name || "No mouse found")
                  + (view.unseenExtras ? "  ·  declares " + view.unseenExtras + " more button" + (view.unseenExtras > 1 ? "s" : "")
                     + ": press them once to add them here" : "")
            color: Theme.faint; font.pixelSize: 12
        }
    }
}
