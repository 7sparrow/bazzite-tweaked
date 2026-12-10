import QtQuick
import QtQuick.Shapes
import QtQuick.Controls
import QtQuick.Window
import "."

// GameSir G7 Pro line art (outline taken from GameSir Connect's own cover art, see ui/tools/make_line_svg.py),
// with gold elbow leader lines to one label per button. Design space = SVG units x 2.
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

    readonly property real dx: -300
    readonly property real dy: -170
    readonly property real dw: 1480
    readonly property real dh: 950   // room for up to 3 wrapped label lines under L4/R4
    readonly property real s: Math.min(width / dw, height / dh)
    // the bottom of the left grip, in this view's coordinates (Main puts the Visualize Mapping switch beside it)
    readonly property point leftGrip: Qt.point((width - dw * s) / 2 + (20 - dx) * s, (height - dh * s) / 2 + (574 - dy) * s)
    readonly property real lx: -25    // left labels end here
    readonly property real rx: 885    // right labels start here

    // Buttons xpad reports on this pad. Positions from the SVG (circle centres x 2). Leader lines like GameSir
    // Connect's: labels in evenly spaced columns (ly), a straight run out of the column to the bend (bx),
    // a rounded corner, then a diagonal onto a dot on the button.
    //   side: left/right columns; top: a row above the pad (Guide higher, View's text to the left, Menu's to the
    //   right, so they never bunch); below: L4/R4 under the paddles.
    function dotAt(b, fx, fy) {   // the dot: on the button, 60 % of the way from its centre toward the line
        if (b.dot) return b.dot
        const vx = fx - b.x, vy = fy - b.y, l = Math.hypot(vx, vy) || 1, k = Math.max(0, b.r) * 0.6
        return [b.x + vx / l * k, b.y + vy / l * k]
    }
    function route(b) {
        if (b.route === "top") return [[b.x, b.ly + 4], dotAt(b, b.x, b.ly)]
        if (b.route === "below") return [[b.x, b.y + b.r + 8], [b.x, b.ly - 4]]
        return [[b.side === "left" ? lx : rx, b.ly], [b.bx, b.ly], dotAt(b, b.bx, b.ly)]
    }
    // a polyline as an SVG path with each corner rounded
    function roundedPath(pts) {
        let d = "M " + pts[0][0] + " " + pts[0][1]
        for (let i = 1; i < pts.length - 1; i++) {
            const p = pts[i - 1], c = pts[i], n = pts[i + 1]
            const l1 = Math.hypot(c[0] - p[0], c[1] - p[1]), l2 = Math.hypot(n[0] - c[0], n[1] - c[1])
            const r = Math.min(16, l1 / 2, l2 / 2)
            if (r < 1) { d += " L " + c[0] + " " + c[1]; continue }
            d += " L " + (c[0] - (c[0] - p[0]) / l1 * r) + " " + (c[1] - (c[1] - p[1]) / l1 * r)
               + " Q " + c[0] + " " + c[1] + " " + (c[0] + (n[0] - c[0]) / l2 * r) + " " + (c[1] + (n[1] - c[1]) / l2 * r)
        }
        const e = pts[pts.length - 1]
        return d + " L " + e[0] + " " + e[1]
    }
    readonly property var buttons: [
        // left column, top to bottom (same order as the buttons, so no lines cross)
        {code: "BTN_GRIPL2", name: "L5", side: "left", ly: -20, bx: 262, x: 296, y: 11, r: 13, extra: true},
        {code: "BTN_TL2", name: "LT", side: "left", ly: 50, bx: 112, x: 176, y: 8, r: 0},
        {code: "BTN_TL", name: "LB", side: "left", ly: 120, bx: 72, x: 140, y: 38, r: 0, dot: [138, 42]},
        {code: "BTN_THUMBL", name: "Left stick", side: "left", ly: 190, bx: 100, x: 210, y: 171, r: 70},
        {code: "DPAD", name: "D-pad", side: "left", ly: 330, bx: 150, x: 315, y: 310, r: 69},
        // right column
        {code: "BTN_GRIPR2", name: "R5", side: "right", ly: -20, bx: 600, x: 566, y: 11, r: 13, extra: true},
        {code: "BTN_TR2", name: "RT", side: "right", ly: 50, bx: 760, x: 685, y: 8, r: 0},
        {code: "BTN_TR", name: "RB", side: "right", ly: 120, bx: 800, x: 721, y: 38, r: 0, dot: [723, 42]},
        {code: "BTN_Y", name: "Y", side: "right", ly: 190, bx: 840, x: 650, y: 113, r: 30},
        {code: "BTN_B", name: "B", side: "right", ly: 260, bx: 850, x: 709, y: 172, r: 30},
        {code: "BTN_A", name: "A", side: "right", ly: 330, bx: 840, x: 650, y: 230, r: 30},
        // X: up between A and the right stick
        {code: "BTN_X", name: "X", side: "right", ly: 400, bx: 660, x: 593, y: 172, r: 30},
        {code: "BTN_THUMBR", name: "Right stick", side: "right", ly: 470, bx: 620, x: 543, y: 305, r: 70},
        // top row
        {code: "BTN_SELECT", name: "View", side: "topleft", route: "top", ly: -70, x: 327, y: 97, r: 18},
        {code: "BTN_MODE", name: "Guide", side: "top", route: "top", ly: -125, x: 431, y: 122, r: 28},
        {code: "BTN_START", name: "Menu", side: "topright", route: "top", ly: -70, x: 533, y: 97, r: 18},
        // the back paddles: down from the paddle, then the label below the pad
        {code: "BTN_GRIPL", name: "L4", side: "below", route: "below", ly: 648, x: 325, y: 570, r: 42, extra: true},
        {code: "BTN_GRIPR", name: "R4", side: "below", route: "below", ly: 648, x: 535, y: 570, r: 42, extra: true}
    ].map(b => Object.assign(b, {y0: b.ly, line: route(b)}))
    // What the pad itself does with its buttons, from the active GameSir profile (read from GameSir Connect's
    // saved state; nothing is sent to the pad). The extra buttons L4/R4/L5/R5 never reach Linux in XInput mode.
    readonly property var pad: backend.padMap
    // GameSir Konnect's mappings are GameSir red with its logo; Steam Input's layouts are Steam blue
    readonly property bool padSteam: pad.source === "steam"
    readonly property color padColor: padSteam ? Theme.steam : Theme.pad
    readonly property string padLogo: padSteam ? backend.steamIcon : "../assets/konnect.svg"
    readonly property string padIn: padSteam ? " in Steam" : " in Konnect"   // tooltips: where the mapping is set
    function padCode(name) {
        if (padSteam) return ""   // Steam remaps after Klutch (in its virtual pad): Klutch still sees the real button
        const b = pad.buttons ? pad.buttons[name] : null
        return b && b.remapped && b.toCode ? b.toCode : ""
    }
    function padNote(name) {
        const b = pad.buttons ? pad.buttons[name] : null
        return b && b.remapped ? b.to : ""
    }
    readonly property string padWhere: padSteam ? "Steam Input layout for \u201c" + pad.mapping + "\u201d"
                                     : pad.mapping ? "GameSir Konnect mapping \u201c" + pad.mapping + "\u201d"
                                     : pad.slot ? pad.device + ", GameSir profile " + pad.slot
                                                  + " (as of " + new Date(pad.updated * 1000).toLocaleString(Qt.locale(), "d MMM HH:mm") + ")" : ""
    // the extra buttons: L5/R5 above the shoulders, L4/R4 as the back paddles in the gap under the pad
    readonly property var extras: [
        {name: "L5", x: 296, y: 11, w: 62, h: 26, lx: 296, ly: -52},
        {name: "R5", x: 566, y: 11, w: 62, h: 26, lx: 566, ly: -52},
        {name: "L4", x: 325, y: 570, w: 64, h: 83, paddle: true, mirror: false},
        {name: "R4", x: 535, y: 570, w: 64, h: 83, paddle: true, mirror: true}
    ]

    // back paddle outline, traced from GameSir Connect's own L4.png (98 x 127 px); R4 is its mirror image
    readonly property string paddlePath: "M 96.8 63.6 C 97.3 65.0 97.5 66.4 97.6 67.8 C 97.8 69.3 97.6 70.7 97.6 72.2 C 97.6 73.6 97.7 75.2 97.6 76.6 C 97.5 78.1 97.2 79.6 96.7 81.0 C 96.2 82.4 95.2 83.6 94.6 84.9 C 94.0 86.3 93.8 87.8 93.0 89.1 C 92.2 90.3 90.8 91.2 89.8 92.3 C 88.7 93.3 87.7 94.3 86.7 95.4 C 85.7 96.4 84.8 97.5 83.8 98.6 C 82.9 99.7 82.0 100.8 81.0 101.9 C 79.9 102.9 78.9 104.0 77.8 104.9 C 76.7 105.9 75.5 106.8 74.3 107.7 C 73.1 108.7 71.9 109.5 70.8 110.7 C 69.6 111.9 68.7 113.5 67.5 114.8 C 66.2 116.1 65.0 117.5 63.6 118.6 C 62.2 119.8 60.6 120.6 59.1 121.7 C 57.5 122.7 55.9 124.2 54.2 124.8 C 52.5 125.5 50.6 125.4 48.8 125.6 C 47.0 125.7 45.2 126.0 43.4 125.8 C 41.6 125.7 39.8 125.1 38.0 124.6 C 36.3 124.2 34.6 123.6 32.9 123.0 C 31.2 122.4 29.5 121.7 27.9 120.9 C 26.4 120.1 24.9 119.0 23.5 118.0 C 22.0 116.9 20.6 115.9 19.3 114.7 C 18.0 113.5 17.0 112.0 15.8 110.7 C 14.7 109.4 13.5 108.2 12.5 106.9 C 11.5 105.5 10.5 104.2 9.6 102.8 C 8.7 101.4 7.8 100.1 7.1 98.6 C 6.4 97.1 6.0 95.4 5.4 94.0 C 4.8 92.5 3.9 91.3 3.3 89.8 C 2.8 88.4 2.5 86.8 2.1 85.3 C 1.8 83.8 1.5 82.4 1.4 80.8 C 1.2 79.3 1.5 77.7 1.5 76.3 C 1.4 74.8 1.0 73.4 1.1 72.0 C 1.1 70.6 1.3 69.1 1.5 67.7 C 1.7 66.3 2.0 64.9 2.3 63.6 C 2.6 62.2 3.2 60.9 3.5 59.6 C 3.8 58.3 3.6 56.9 4.0 55.7 C 4.4 54.4 5.3 53.2 5.8 52.1 C 6.4 50.9 6.9 49.7 7.5 48.5 C 8.1 47.4 8.7 46.3 9.4 45.2 C 10.1 44.1 10.9 43.2 11.6 42.1 C 12.2 41.0 12.6 39.8 13.2 38.6 C 13.8 37.5 14.4 36.4 15.1 35.3 C 15.8 34.2 16.7 33.3 17.3 32.1 C 18.0 30.9 18.5 29.5 19.2 28.3 C 20.0 27.2 21.1 26.3 21.9 25.1 C 22.7 23.8 23.2 22.1 24.1 20.7 C 24.9 19.3 25.8 17.9 26.8 16.4 C 27.8 15.0 28.9 13.5 30.0 11.9 C 31.1 10.3 32.3 8.3 33.7 7.1 C 35.1 5.8 36.8 5.3 38.4 4.5 C 40.0 3.7 41.7 2.9 43.5 2.3 C 45.2 1.7 47.0 1.4 48.8 1.1 C 50.6 0.7 52.5 0.4 54.3 0.3 C 56.2 0.2 58.1 0.4 59.9 0.5 C 61.8 0.7 63.7 0.8 65.5 1.3 C 67.3 1.8 69.0 2.6 70.7 3.4 C 72.4 4.2 74.2 4.9 75.6 6.0 C 77.1 7.2 78.5 8.6 79.6 10.3 C 80.6 12.1 81.1 14.6 81.8 16.5 C 82.5 18.4 83.3 20.0 83.8 21.8 C 84.4 23.6 84.7 25.5 85.2 27.2 C 85.7 28.8 86.3 30.2 86.7 31.8 C 87.1 33.3 87.3 34.9 87.7 36.3 C 88.2 37.7 89.1 38.8 89.5 40.1 C 90.0 41.4 90.2 42.8 90.5 44.1 C 90.8 45.5 91.2 46.7 91.6 48.0 C 91.9 49.3 92.4 50.5 92.8 51.8 C 93.1 53.1 93.3 54.4 93.6 55.7 C 93.9 57.0 94.1 58.2 94.6 59.6 C 95.2 60.9 96.3 62.2 96.8 63.6 Z"

    // a binding is in focus (its button selected, or picked from the cards): only it is coloured (green),
    // every other Klutch mapping goes neutral; the pad's own (GameSir red) stay as they are
    readonly property bool focusing: (selected !== "" && labelsFor(selected).length > 0) || Object.keys(sends).length > 0
    // --- green connection arcs: from the hovered or selected button to what it sends ---
    property string hover: ""
    property bool showAll: false      // "Visualize Mapping": every remap at once
    function where(key) {    // a button by code ("BTN_SELECT") or name ("View") -> {x, y, r}
        const d = spots.find(p => p.name && (p.code === key || p.name === key))   // a D-pad direction
        if (d) return {code: d.code, x: d.x, y: d.y, r: d.r}
        const b = buttons.find(b => b.code === key || b.name === key)
        if (!b) return null
        const sp = spots.find(p => p.code === b.code)
        return sp ? {code: b.code, x: sp.x, y: sp.y, r: sp.r} : {code: b.code, x: b.x, y: b.y, r: Math.max(8, b.r)}
    }
    readonly property var arcs: {
        const out = []
        const bs = backend.bindings
        for (const code of (showAll ? buttons.map(b => b.code) : [selected])) {
            if (!code || out.some(a => a.from === code)) continue
            const src = where(code)
            const b = buttons.find(b => b.code === code)
            if (!src || !b) continue
            // the pad's own remap (GameSir profile), e.g. LB -> View
            const note = padNote(b.name)
            const dst = note ? where(note) : null
            if (dst) out.push({from: code, to: dst.code, pad: true, x1: src.x, y1: src.y, r1: src.r, x2: dst.x, y2: dst.y, r2: dst.r})
            // Klutch's own bindings that send controller buttons, e.g. A -> X
            for (const k of bs.filter(k => k.enabled && k.device === "controller" && k.trigger === code && k.action !== "combo"))
                for (const snd of (k.sends || []).filter(x => x.kind === "controller")) {
                    const d = where(snd.code)
                    if (d) out.push({from: code, to: d.code, x1: src.x, y1: src.y, r1: src.r, x2: d.x, y2: d.y, r2: d.r})
                }
        }
        return out
    }

    readonly property var spots: [
        {code: "BTN_SELECT", x: 327, y: 97, r: 18}, {code: "BTN_MODE", x: 431, y: 122, r: 28},
        {code: "BTN_START", x: 533, y: 97, r: 18}, {code: "BTN_Y", x: 650, y: 113, r: 30},
        {code: "BTN_X", x: 593, y: 172, r: 30}, {code: "BTN_B", x: 709, y: 172, r: 30},
        {code: "BTN_A", x: 650, y: 230, r: 30}, {code: "BTN_THUMBL", x: 210, y: 171, r: 70},
        {code: "BTN_THUMBR", x: 543, y: 305, r: 70}, {code: "BTN_TL", x: 150, y: 38, r: 26},
        {code: "BTN_TR", x: 710, y: 38, r: 26},
        // triggers (on top of the pad) and the D-pad's four directions (click the arm you mean)
        {code: "BTN_TL2", x: 176, y: 18, r: 20}, {code: "BTN_TR2", x: 685, y: 18, r: 20},
        {code: "BTN_DPAD_UP", name: "D-pad \u2191", x: 315, y: 267, r: 22},
        {code: "BTN_DPAD_DOWN", name: "D-pad \u2193", x: 315, y: 353, r: 22},
        {code: "BTN_DPAD_LEFT", name: "D-pad \u2190", x: 272, y: 310, r: 22},
        {code: "BTN_DPAD_RIGHT", name: "D-pad \u2192", x: 358, y: 310, r: 22}
    ]
    // the D-pad label stands for its four directions
    function isSel(code) { return isIn(code) || (code === "DPAD" && selected.indexOf("BTN_DPAD_") === 0) }

    Item {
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
                source: "../assets/g7pro-line.svg"
                width: 861; height: 584
                // render the SVG at the on-screen size so lines stay crisp
                sourceSize: Qt.size(861 * view.s * Screen.devicePixelRatio, 584 * view.s * Screen.devicePixelRatio)
                smooth: true
            }

            // selected / pressed highlights
            Repeater {
                model: view.spots
                delegate: Shape {
                    id: hi
                    required property var modelData
                    readonly property bool sel: view.isIn(modelData.code)
                    readonly property bool mapped: view.labelsFor(modelData.code).length > 0   // a Klutch mapping
                    readonly property string padName: (view.buttons.find(b => b.code === modelData.code) || {}).name || ""
                    readonly property bool padMapped: !mapped && view.padNote(padName) !== ""   // the pad's own
                    readonly property bool padDest: view.arcs.some(a => a.to === modelData.code && a.pad)
                    readonly property bool on: !!view.lit[modelData.code]
                    // green: what the selected binding sends, or the end of a connection arc (incl. the pad's own remaps)
                    readonly property bool send: !!view.sends[modelData.code] || view.arcs.some(a => a.to === modelData.code && !a.pad)
                    // bumpers aren't round: no ring on them (their line and label show the state)
                    readonly property bool round: ["BTN_TL", "BTN_TR", "BTN_TL2", "BTN_TR2"].indexOf(modelData.code) < 0
                    visible: round && (sel || on || send || (mapped && !view.focusing) || padMapped || padDest)
                    x: modelData.x; y: modelData.y
                    preferredRendererType: Shape.CurveRenderer
                    ShapePath {
                        // (a ShapePath's `parent` isn't the Shape: use its id)
                        strokeColor: hi.send && !hi.sel ? Theme.good
                                   : (hi.padMapped || hi.padDest) && !hi.sel ? view.padColor
                                   : hi.sel && hi.mapped ? Theme.good : Theme.accent
                        strokeWidth: hi.sel || hi.send || hi.padDest ? 3 : 2
                        strokeStyle: hi.padMapped && !hi.sel && !hi.padDest ? ShapePath.DashLine : ShapePath.SolidLine
                        dashPattern: [3, 2]
                        fillColor: hi.on ? Qt.rgba(0.94, 0.70, 0.24, 0.45)
                                 : hi.send ? Qt.rgba(0.44, 0.81, 0.50, 0.30)
                                 : hi.padDest ? Qt.rgba(0.90, 0.28, 0.31, 0.25) : "transparent"
                        PathAngleArc { radiusX: modelData.r + 3; radiusY: modelData.r + 3; startAngle: 0; sweepAngle: 360 }
                    }
                }
            }

            // leader lines, ending in a dot on the button like GameSir Connect
            Repeater {
                model: view.buttons
                delegate: Item {
                    id: leader
                    required property var modelData
                    readonly property bool bound: view.labelsFor(modelData.code).length > 0            // Klutch
                    readonly property bool padBound: !bound && view.padNote(modelData.name) !== ""     // the pad itself
                    readonly property color c: modelData.soon ? Qt.rgba(0.6, 0.6, 0.6, 0.35)
                                             : view.isSel(modelData.code) ? (bound ? Theme.good : Theme.accent)
                                             : bound ? (view.focusing ? Qt.rgba(0.62, 0.62, 0.66, 0.55) : Theme.accent)
                                             : padBound ? view.padColor : Qt.rgba(0.62, 0.62, 0.66, 0.55)
                    Shape {
                        preferredRendererType: Shape.CurveRenderer
                        ShapePath {
                            strokeColor: leader.c
                            strokeWidth: view.isSel(modelData.code) ? 2.4 : 1.4
                            fillColor: "transparent"
                            strokeStyle: leader.padBound && view.selected !== leader.modelData.code ? ShapePath.DashLine : ShapePath.SolidLine
                            dashPattern: [4, 3]
                            PathSvg { path: view.roundedPath(modelData.line) }
                        }
                    }
                    Rectangle {   // white dot with a ring, sitting on the button (L4/R4: none, like GameSir Connect)
                        visible: leader.modelData.route !== "below"
                        readonly property var end: modelData.line[modelData.line.length - 1]
                        x: end[0] - 6; y: end[1] - 6; width: 12; height: 12; radius: 6
                        color: "#f4f4f4"
                        border.width: 2
                        border.color: leader.c
                    }
                }
            }

            // extra buttons (the pad handles these itself)
            Repeater {
                model: view.extras
                delegate: Item {
                    id: ex
                    required property var modelData
                    readonly property string note: view.padNote(modelData.name)
                    // selected, or an input of the combo in focus (L4 + R4): drawn green like any selected button
                    readonly property string code: (view.buttons.find(b => b.name === ex.modelData.name) || {}).code || ""
                    readonly property bool sel: code !== "" && view.isSel(code)
                    Shape {
                        visible: !!ex.modelData.paddle
                        x: ex.modelData.x - ex.modelData.w / 2; y: ex.modelData.y - ex.modelData.h / 2
                        preferredRendererType: Shape.CurveRenderer
                        transform: [
                            Scale { xScale: (ex.modelData.mirror ? -1 : 1) * ex.modelData.w / 98; yScale: ex.modelData.h / 127
                                    origin.x: 0; origin.y: 0 },
                            Translate { x: ex.modelData.mirror ? ex.modelData.w : 0 }
                        ]
                        ShapePath {
                            strokeColor: ex.sel ? Theme.good : ex.note ? view.padColor : Theme.outline
                            strokeStyle: ex.note && !ex.sel ? ShapePath.DashLine : ShapePath.SolidLine
                            dashPattern: [3, 2]
                            strokeWidth: (ex.sel ? 3 : 2) * 98 / ex.modelData.w
                            fillColor: view.lit[ex.code] ? Theme.accent : ex.sel ? Qt.rgba(0.44, 0.81, 0.50, 0.30) : "transparent"
                            PathSvg { path: view.paddlePath }
                        }
                    }
                    Rectangle {
                        visible: false   // L5/R5 are part of the outline already; only paddles need drawing
                        x: ex.modelData.x - ex.modelData.w / 2; y: ex.modelData.y - ex.modelData.h / 2
                        width: ex.modelData.w; height: ex.modelData.h
                        radius: Math.min(width, height) / 2
                        color: "transparent"
                        border.width: 2
                        border.color: ex.note ? Theme.accent : Theme.outline
                        opacity: view.pad.slot || view.pad.mapping ? 1 : 0.5
                    }
                }
            }

            // L4 / R4: two short lines under each paddle (name, then what the pad sends)
            Repeater {
                model: view.buttons.filter(b => b.side === "below")
                delegate: Item {
                  id: bl
                  required property var modelData
                  readonly property string note: view.padNote(modelData.name)
                  // Klutch's own binding on the paddle: it acts first, so it replaces Steam's mapping
                  readonly property var texts: view.labelsFor(modelData.code)
                  readonly property bool sel: view.isSel(modelData.code)
                  x: modelData.x - width / 2
                  y: modelData.ly
                  width: blCol.implicitWidth
                  height: blCol.implicitHeight
                  Column {
                    id: blCol
                    spacing: 2
                    Row {
                        anchors.horizontalCenter: parent.horizontalCenter
                        spacing: 6
                        Text { text: bl.modelData.name; font.pixelSize: 24
                               color: bl.sel ? Theme.good : bl.note ? view.padColor : Theme.text }
                        Image { visible: bl.note !== ""; anchors.verticalCenter: parent.verticalCenter
                                source: view.padLogo; width: 22; height: 22
                                sourceSize: Qt.size(22 * view.s * Screen.devicePixelRatio, 22 * view.s * Screen.devicePixelRatio) }
                    }
                    // Klutch's bindings (yellow), one block each. L4/R4 are 210 apart, so a combo breaks after
                    // its arrow ("then R4 →" / "Shift+Tab") instead of wrapping mid-key or running into the other
                    Repeater {
                        model: bl.texts
                        delegate: Text {
                            required property string modelData
                            required property int index
                            anchors.horizontalCenter: parent.horizontalCenter
                            topPadding: index > 0 ? 8 : 0
                            text: modelData.replace(/^(then .+?) → /, "$1 →\n")
                            color: bl.sel ? Theme.good : view.focusing ? Theme.text : Theme.accent
                            font.pixelSize: 22
                            lineHeight: 0.95
                            width: Math.min(implicitWidth, 196)
                            wrapMode: Text.WordWrap
                            horizontalAlignment: Text.AlignHCenter
                        }
                    }
                    Text {   // the pad's / Steam's mapping (hidden when Klutch's binding replaces it: see the tooltip)
                        anchors.horizontalCenter: parent.horizontalCenter
                        visible: bl.note !== "" && bl.texts.length === 0
                        text: "→ " + bl.note
                        color: view.padColor
                        font.pixelSize: 24
                    }
                  }
                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        ToolTip.visible: containsMouse
                        ToolTip.text: (bl.note ? bl.modelData.name + " is remapped to " + bl.note + view.padIn
                                               : bl.modelData.name + " isn't remapped" + view.padIn)
                                      + (bl.texts.length ? "\nKlutch: " + bl.texts.join(", ")
                                                           + (bl.note ? " (replaces " + bl.note + ")" : "") : "")
                    }
                }
            }

            // labels: name, then what it does
            Repeater {
                model: view.buttons.filter(b => b.side !== "below")
                delegate: Item {
                    id: lab
                    required property var modelData
                    readonly property var texts: view.labelsFor(modelData.code)
                    readonly property bool sel: view.isSel(modelData.code)
                    readonly property bool rtl: modelData.side === "left" || modelData.side === "topleft"
                    width: row.implicitWidth
                    height: row.implicitHeight
                    x: modelData.side === "left" ? view.lx - width - 8
                     : modelData.side === "right" ? view.rx + 8
                     : modelData.side === "topleft" ? modelData.x - width + 14     // View: text runs left
                     : modelData.side === "topright" ? modelData.x - 14            // Menu: text runs right
                     : modelData.x - width / 2
                    y: modelData.y0 - (modelData.side.startsWith("top") ? height - 4 : height / 2)
                    Row {
                        id: row
                        spacing: 8
                        layoutDirection: Qt.LeftToRight   // reads "LB [Konnect] → View" on both sides
                        Text {
                            anchors.baseline: mapping.baseline
                            text: lab.modelData.name
                            color: lab.sel ? (lab.texts.length > 0 ? Theme.good : Theme.accent)
                                 : lab.texts.length > 0 ? (view.focusing ? Theme.text : Theme.accent)
                                 : view.padNote(lab.modelData.name) !== "" ? view.padColor : Theme.text
                            font.pixelSize: 24
                        }
                        // remapped on the pad itself (GameSir profile): Konnect's logo and where it goes
                        Image {
                            readonly property string note: view.padNote(lab.modelData.name)
                            visible: note !== ""
                            anchors.verticalCenter: mapping.verticalCenter
                            source: view.padLogo; width: 22; height: 22
                            sourceSize: Qt.size(22 * view.s * Screen.devicePixelRatio, 22 * view.s * Screen.devicePixelRatio)
                        }
                        Text {
                            readonly property string note: view.padNote(lab.modelData.name)
                            visible: note !== ""
                            anchors.baseline: mapping.baseline
                            text: "→ " + note
                            color: view.padColor; font.pixelSize: 24
                        }
                        // cycle: a drawn icon instead of a font symbol
                        Icon {
                            visible: lab.texts.indexOf("⇄") >= 0
                            anchors.verticalCenter: mapping.verticalCenter
                            name: "cycle"; size: 24; weight: 1.8
                            color: Theme.accent
                        }
                        Text {
                            id: mapping
                            text: lab.texts.filter(t => t !== "⇄").join("  ·  ")
                            color: lab.sel ? Theme.good : view.focusing ? Theme.text : Theme.accent
                            font.pixelSize: 24
                            width: Math.min(implicitWidth, 165)
                            // too long: shrink to fit, never cut off with …
                            fontSizeMode: Text.HorizontalFit
                            minimumPixelSize: 9
                        }
                    }
                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -6
                        enabled: !lab.modelData.soon
                        cursorShape: pickable ? Qt.PointingHandCursor : Qt.ArrowCursor
                        // extra buttons (L5...) can be picked when the pad reports them (xpad-g7), or GameSir maps
                        // them to a button Klutch sees
                        readonly property bool pickable: !lab.modelData.extra || !!backend.controller.grips
                                                         || view.padCode(lab.modelData.name) !== ""
                        onClicked: if (pickable) view.pick(lab.modelData.code)
                        onDoubleClicked: if (pickable) view.remap(lab.modelData.code)
                        hoverEnabled: true
                        onContainsMouseChanged: view.hover = containsMouse ? lab.modelData.code
                                                           : (view.hover === lab.modelData.code ? "" : view.hover)
                        readonly property string note: view.padNote(lab.modelData.name)
                        ToolTip.visible: containsMouse && (lab.texts.length > 0 || note !== "" || !!lab.modelData.extra)
                        ToolTip.text: (note ? lab.modelData.name + " is remapped to " + note + view.padIn
                                            : lab.modelData.extra ? lab.modelData.name + " isn't remapped" + view.padIn : "")
                                      + (lab.modelData.extra && !pickable
                                         ? "\nLoad the xpad-g7 driver to bind it" : "")
                                      + (lab.texts.length ? (note || lab.modelData.extra ? "\n" : "") + "Klutch: " + lab.texts.join(", ") : "")
                    }
                }
            }

            Repeater {
                model: view.spots
                delegate: MouseArea {
                    required property var modelData
                    x: modelData.x - modelData.r; y: modelData.y - modelData.r
                    width: modelData.r * 2; height: width
                    cursorShape: Qt.PointingHandCursor
                    hoverEnabled: true
                    onContainsMouseChanged: view.hover = containsMouse ? modelData.code
                                                       : (view.hover === modelData.code ? "" : view.hover)
                    onClicked: view.pick(modelData.code)
                    onDoubleClicked: view.remap(modelData.code)
                }
            }

            ArcLayer { arcs: view.arcs; padColor: view.padColor; width2: 3
                       onArcsChanged: if (Qt.application.arguments.indexOf("--debug-arcs") >= 0) console.warn("arcs", JSON.stringify(arcs)) }
        }
    }
}
