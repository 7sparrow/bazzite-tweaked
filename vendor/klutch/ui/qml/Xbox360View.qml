import QtQuick
import QtQuick.Window
import QtQuick.Shapes
import QtQuick.Controls
import "."

// Generic Xbox pad (any pad that isn't a GameSir): Steam's Xbox One configurator art traced to line art
// (ui/assets/xboxone-line.svg, made by ui/tools/png_to_line_svg.py from assets/xboxone-steam.png),
// like G7ProView does with GameSir's art. Design space = the PNG's pixels (1001 x 703); every button position
// below was measured on it. On top: highlights, leader lines to one label per button, click targets.
Item {
    id: view
    property string selected: ""
    property var inputs: ({})         // the other inputs of the combo in focus: shown like the selected button
    function isIn(code) { return selected === code || !!inputs[code] }
    property var labelsFor: function(code) { return [] }
    property var lit: ({})
    property var sends: ({})
    signal pick(string code)
    signal remap(string code)   // double-click: straight into Remap

    // design space: the art at (0, 0) - (1001, 703). Every layout number is G7ProView's x k (art width 1001 vs
    // its 861), so both pads fill the same place at the same size and nothing jumps when the drawing switches.
    readonly property real k: 1001 / 861
    readonly property real dx: -300 * k
    readonly property real dy: -170 * k
    readonly property real dw: 1480 * k
    readonly property real dh: 950 * k
    readonly property real s: Math.min(width / dw, height / dh)

    readonly property real lx: -25 * k     // left labels end here
    readonly property real rx: 885 * k     // right labels start here
    readonly property real fontSize: 24 * k   // = the G7's 24 on screen

    function col(code) {
        return view.isIn(code) ? (view.labelsFor(code).length > 0 ? Theme.good : Theme.accent)
             : view.sends[code] || view.arcs.some(a => a.to === code) ? Theme.good
             : view.labelsFor(code).length > 0 && !view.focusing ? Theme.accent : "transparent"
    }

    // Leader lines: straight horizontal/vertical segments only, ending just outside the button (see G7ProView).
    function route(b) {
        const g = 9, colX = b.side === "left" ? lx : rx
        if (b.route === "top") return [[b.x, b.ly + 12], [b.x, b.y - b.r - g]]
        if (b.route === "up" || b.route === "down")
            return [[colX, b.ly], [b.x, b.ly], [b.x, b.route === "up" ? b.y - b.r - g : b.y + b.r + g]]
        return [[colX, b.y], [b.side === "left" ? b.x - b.r - g : b.x + b.r + g, b.y]]
    }
    // the D-pad label stands for its four directions
    function isSel(code) { return isIn(code) || (code === "DPAD" && selected.indexOf("BTN_DPAD_") === 0) }
    readonly property var buttons: [
        {code: "BTN_TL2", name: "LT", side: "left", route: "h", x: 290, y: 10, r: 4},
        {code: "BTN_TL", name: "LB", side: "left", route: "h", x: 182, y: 66, r: 4},
        {code: "BTN_THUMBL", name: "Left stick", side: "left", route: "h", x: 245, y: 193, r: 72},
        {code: "DPAD", name: "D-pad", side: "left", route: "h", x: 367, y: 356, r: 83},
        {code: "BTN_TR2", name: "RT", side: "right", route: "h", x: 711, y: 10, r: 4},
        {code: "BTN_TR", name: "RB", side: "right", route: "h", x: 819, y: 66, r: 4},
        {code: "BTN_Y", name: "Y", side: "right", route: "h", x: 761, y: 128, r: 34},
        {code: "BTN_B", name: "B", side: "right", route: "h", x: 829, y: 196, r: 34},
        {code: "BTN_A", name: "A", side: "right", route: "h", x: 761, y: 263, r: 34},
        {code: "BTN_X", name: "X", side: "right", route: "down", ly: 316, x: 691, y: 196, r: 34},
        {code: "BTN_THUMBR", name: "Right stick", side: "right", route: "down", ly: 452, x: 634, y: 346, r: 72},
        {code: "BTN_SELECT", name: "View", side: "topleft", route: "top", ly: -36, x: 428, y: 193, r: 22},
        {code: "BTN_MODE", name: "Guide", side: "top", route: "top", ly: -80, x: 500, y: 95, r: 38},
        {code: "BTN_START", name: "Menu", side: "topright", route: "top", ly: -36, x: 573, y: 193, r: 22}
    ].map(b => Object.assign(b, {y0: b.route === "h" ? b.y : b.ly, line: route(b)}))

    // a binding is in focus (its button selected, or picked from the cards): only it is coloured (green),
    // every other Klutch mapping goes neutral
    readonly property bool focusing: (selected !== "" && labelsFor(selected).length > 0) || Object.keys(sends).length > 0
    // green connection arcs from the hovered or selected button to the controller buttons it sends (see ArcLayer)
    property string hover: ""
    property bool showAll: false
    readonly property var arcs: {
        const out = []
        for (const code of (showAll ? rounds.map(r => r.code) : [selected])) {
            if (!code || out.some(a => a.from === code)) continue
            const src = rounds.find(r => r.code === code)
            if (!src) continue
            for (const k of backend.bindings.filter(k => k.enabled && k.device === "controller" && k.trigger === code && k.action !== "combo"))
                for (const snd of (k.sends || []).filter(x => x.kind === "controller")) {
                    const d = rounds.find(r => r.code === snd.code)
                    if (d) out.push({from: code, to: d.code, x1: src.x, y1: src.y, r1: src.r, x2: d.x, y2: d.y, r2: d.r})
                }
        }
        return out
    }

    // round buttons on the art (highlight rings and arc ends): code, centre, radius
    readonly property var rounds: [
        {code: "BTN_Y", x: 761, y: 128, r: 34},
        {code: "BTN_X", x: 691, y: 196, r: 34},
        {code: "BTN_B", x: 829, y: 196, r: 34},
        {code: "BTN_A", x: 761, y: 263, r: 34},
        {code: "BTN_SELECT", x: 428, y: 193, r: 22},
        {code: "BTN_START", x: 573, y: 193, r: 22},
        {code: "BTN_THUMBL", x: 245, y: 193, r: 38},
        {code: "BTN_THUMBR", x: 634, y: 346, r: 38},
        {code: "BTN_MODE", x: 500, y: 95, r: 40},
        {code: "DPAD", x: 367, y: 356, r: 83}
    ]

    Item {
        id: art
        width: view.dw
        height: view.dh
        x: (view.width - view.dw * view.s) / 2
        y: (view.height - view.dh * view.s) / 2
        scale: view.s
        transformOrigin: Item.TopLeft

        Item {
            x: -view.dx
            y: -view.dy

            Image {
                source: "../assets/xboxone-line.svg"
                width: 1001; height: 703
                // render the SVG at the on-screen size so lines stay crisp
                sourceSize: Qt.size(1001 * view.s * Screen.devicePixelRatio, 703 * view.s * Screen.devicePixelRatio)
                smooth: true
            }

            // highlights on the buttons: coloured ring (mapped / selected / sent to), filled while pressed
            Repeater {
                model: view.rounds
                delegate: Shape {
                    id: hl
                    required property var modelData
                    readonly property bool on: !!view.lit[modelData.code] || (modelData.code === "DPAD"
                                               && Object.keys(view.lit).some(k => k.indexOf("BTN_DPAD_") === 0))
                    x: modelData.x; y: modelData.y
                    preferredRendererType: Shape.CurveRenderer
                    ShapePath {
                        strokeColor: view.col(hl.modelData.code === "DPAD" && view.isSel("DPAD") ? view.selected : hl.modelData.code)
                        strokeWidth: view.isSel(hl.modelData.code) ? 4.5 : 3.2
                        fillColor: hl.on ? Qt.rgba(0.96, 0.69, 0.20, 0.55)
                                 : view.sends[hl.modelData.code] ? Qt.rgba(0.44, 0.81, 0.50, 0.30) : "transparent"
                        PathAngleArc { radiusX: hl.modelData.r; radiusY: hl.modelData.r; startAngle: 0; sweepAngle: 360 }
                    }
                }
            }
            // bumpers and triggers: a short coloured arc along the shoulder when mapped/selected/pressed
            Repeater {
                model: [{code: "BTN_TL", d: "M 162 82 C 190 52 240 34 300 26"}, {code: "BTN_TR", d: "M 839 82 C 811 52 761 34 701 26"},
                        {code: "BTN_TL2", d: "M 236 14 C 262 6 300 4 330 8"}, {code: "BTN_TR2", d: "M 765 14 C 739 6 701 4 671 8"}]
                delegate: Shape {
                    required property var modelData
                    preferredRendererType: Shape.CurveRenderer
                    ShapePath {
                        strokeColor: view.lit[modelData.code] ? Theme.accent : view.col(modelData.code)
                        strokeWidth: view.isIn(modelData.code) || view.lit[modelData.code] ? 7 : 5
                        fillColor: "transparent"
                        capStyle: ShapePath.RoundCap
                        PathSvg { path: modelData.d }
                    }
                }
            }

            // leader lines, ending in a dot just outside the button
            Repeater {
                model: view.buttons
                delegate: Item {
                    id: leader
                    required property var modelData
                    readonly property bool bound: view.labelsFor(modelData.code).length > 0
                    readonly property color c: view.isSel(modelData.code) ? (bound ? Theme.good : Theme.accent)
                                             : bound && !view.focusing ? Theme.accent : Qt.rgba(0.62, 0.62, 0.66, 0.55)
                    Shape {
                        preferredRendererType: Shape.CurveRenderer
                        ShapePath {
                            strokeColor: leader.c
                            strokeWidth: view.isIn(leader.modelData.code) ? 3 : 2
                            fillColor: "transparent"
                            PathPolyline { path: leader.modelData.line.map(p => Qt.point(p[0], p[1])) }
                        }
                    }
                    Rectangle {
                        readonly property var end: leader.modelData.line[leader.modelData.line.length - 1]
                        x: end[0] - 5; y: end[1] - 5; width: 10; height: 10; radius: 5
                        color: leader.c
                    }
                }
            }

            // labels: the button's name, then what it does
            Repeater {
                model: view.buttons
                delegate: Item {
                    id: lab
                    required property var modelData
                    readonly property var texts: view.labelsFor(modelData.code)
                    readonly property bool sel: view.isSel(modelData.code)
                    readonly property bool rtl: modelData.side === "left" || modelData.side === "topleft"
                    width: row.implicitWidth
                    height: row.implicitHeight
                    x: modelData.side === "left" ? view.lx - width - 10
                     : modelData.side === "right" ? view.rx + 10
                     : modelData.side === "topleft" ? modelData.x - width + 16
                     : modelData.side === "topright" ? modelData.x - 16
                     : modelData.x - width / 2
                    y: modelData.y0 - (modelData.side.startsWith("top") ? height - 6 : height / 2)

                    Row {
                        id: row
                        spacing: 10
                        layoutDirection: lab.rtl ? Qt.RightToLeft : Qt.LeftToRight
                        Text {
                            anchors.baseline: mapping.baseline
                            text: lab.modelData.name
                            color: lab.sel ? (lab.texts.length > 0 ? Theme.good : Theme.accent)
                                 : lab.texts.length > 0 && !view.focusing ? Theme.accent : Theme.text
                            font.pixelSize: view.fontSize
                        }
                        // cycle: a drawn icon instead of a font symbol
                        Icon {
                            visible: lab.texts.indexOf("⇄") >= 0
                            anchors.verticalCenter: mapping.verticalCenter
                            name: "cycle"; size: view.fontSize; weight: 1.8
                            color: Theme.accent
                        }
                        Text {
                            id: mapping
                            text: lab.texts.filter(t => t !== "⇄").join("  ·  ")
                            color: lab.sel ? Theme.good : view.focusing ? Theme.text : Theme.accent
                            font.pixelSize: view.fontSize
                            width: Math.min(implicitWidth, 280)
                            // too long: shrink to fit, never cut off with …
                            fontSizeMode: Text.HorizontalFit
                            minimumPixelSize: 14
                        }
                    }
                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -6
                        cursorShape: Qt.PointingHandCursor
                        onClicked: view.pick(lab.modelData.code)
                        onDoubleClicked: view.remap(lab.modelData.code)
                        hoverEnabled: true
                        ToolTip.visible: containsMouse && lab.texts.length > 0
                        ToolTip.text: lab.texts.join("\n")
                    }
                }
            }

            // click targets on the drawing
            Repeater {
                model: view.rounds.filter(r => r.code !== "DPAD").concat([
                    {code: "BTN_THUMBL", x: 245, y: 193, r: 60}, {code: "BTN_THUMBR", x: 634, y: 346, r: 60},
                    {code: "BTN_TL", x: 215, y: 58, r: 34}, {code: "BTN_TR", x: 786, y: 58, r: 34},
                    {code: "BTN_TL2", x: 290, y: 14, r: 26}, {code: "BTN_TR2", x: 711, y: 14, r: 26},
                    {code: "BTN_DPAD_UP", x: 367, y: 304, r: 28}, {code: "BTN_DPAD_DOWN", x: 367, y: 408, r: 28},
                    {code: "BTN_DPAD_LEFT", x: 315, y: 356, r: 28}, {code: "BTN_DPAD_RIGHT", x: 419, y: 356, r: 28}])
                delegate: MouseArea {
                    required property var modelData
                    x: modelData.x - Math.max(modelData.r, 20)
                    y: modelData.y - Math.max(modelData.r, 20)
                    width: Math.max(modelData.r, 20) * 2
                    height: width
                    hoverEnabled: true
                    onContainsMouseChanged: view.hover = containsMouse ? modelData.code
                                                       : (view.hover === modelData.code ? "" : view.hover)
                    cursorShape: Qt.PointingHandCursor
                    onClicked: view.pick(modelData.code)
                    onDoubleClicked: view.remap(modelData.code)
                }
            }
            ArcLayer { arcs: view.arcs; width2: 3 }
        }
    }
}
