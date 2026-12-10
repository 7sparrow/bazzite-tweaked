import QtQuick
import QtQuick.Controls
import QtQuick.Shapes
import QtQuick.Window
import "."

// A detected mouse drawn from Piper's artwork (ui/tools/import_piper_mouse.py), with gold leader lines to one label
// per button like the controller view. Button boxes come from the drawing itself, so any imported model works.
Item {
    id: view
    property string selected: ""
    property var inputs: ({})         // the other inputs of the combo in focus: shown like the selected button
    function isIn(code) { return selected === code || !!inputs[code] }
    property var labelsFor: function(code) { return [] }
    property var lit: ({})
    property var sends: ({})
    property var info: ({})               // backend.mouse
    // a binding is in focus (its button selected, or picked from the cards): only it is coloured (green),
    // every other Klutch mapping goes neutral
    readonly property bool focusing: (selected !== "" && labelsFor(selected).length > 0) || Object.keys(sends).length > 0
    signal pick(string code)
    signal remap(string code)   // double-click: straight into Remap
    property string hover: ""   // the button under the pointer (drawn lightly, so you see what you'll click)

    readonly property var drawing: info.drawing || ({size: [100, 100], buttons: [], url: ""})
    readonly property real k: 1.3                         // drawing units -> design units
    readonly property real svgW: drawing.size[0] * k
    readonly property real svgH: drawing.size[1] * k
    // where the mouse body is: from the leftmost button to the drawing's right edge
    readonly property real bodyLeft: drawing.buttons.length ? Math.min(...drawing.buttons.map(b => b.box[0])) * k : 0
    // the seam between left and right click splits the label columns (the thumb rest would skew a plain centre)
    readonly property real mid: {
        const l = drawing.buttons.find(b => b.code === "BTN_LEFT"), r = drawing.buttons.find(b => b.code === "BTN_RIGHT")
        return l && r ? (l.box[0] + l.box[2] + r.box[0]) / 2 * k : (bodyLeft + svgW) / 2
    }
    readonly property real lx: bodyLeft - 40              // left labels end here
    readonly property real rx: svgW + 30                  // right labels start here
    readonly property real dx: lx - 250
    readonly property real dw: rx + 250 - dx
    readonly property real dh: svgH + 40
    readonly property real s: Math.min(width / dw, height / dh)

    // physical buttons plus scroll up/down on the wheel; side decides the label column
    readonly property var items: {
        const out = []
        for (const b of drawing.buttons) {
            const [x, y, w, h] = b.box.map(v => v * view.k)
            // where the button really is, row by row (from its shape): [y, first x, last x]
            const rows = (b.rows || []).map(r => r.map(v => v * view.k))
            // what the mouse itself sends for it (its onboard profile, from ratbag): G8 -> F8 means bindings for G8
            // are on the mouse's F8 (like a pad button remapped in GameSir Konnect)
            const ob = (view.info.onboard || {})[String(b.index)]
            const remapped = !!ob && !(ob.kind === "button" && ob.button === b.index + 1)
            const code = remapped && ob.toCode ? ob.toCode : (b.code || "ONBOARD_" + b.index)
            out.push({code: code, name: b.name, note: remapped ? ob.to : "",
                      usable: !code.startsWith("ONBOARD_") && !code.startsWith("TILT"),
                      // a macro can't be bound, but it can be picked to see what the mouse does with it
                      selectable: !code.startsWith("TILT") && (!code.startsWith("ONBOARD_") || remapped),
                      box: [x, y, w, h], cx: x + w / 2, cy: y + h / 2, highlight: b.highlight,
                      highlightSend: b.highlightSend, rows: rows})
            if (b.code === "BTN_MIDDLE" && rows.length) {
                out.push({code: "WHEEL_UP", name: "Scroll ↑", box: [x, y, w, 4], cx: x + w / 2, cy: y, wheel: true,
                          rows: [rows[0]], note: "", usable: true, selectable: true})
                out.push({code: "WHEEL_DOWN", name: "Scroll ↓", box: [x, y + h - 4, w, 4], cx: x + w / 2, cy: y + h,
                          wheel: true, rows: [rows[rows.length - 1]], note: "", usable: true, selectable: true})
            }
        }
        // Each label gets one straight horizontal line that ends just inside its button's edge, at a height where the
        // line crosses no other button (or the fewest), keeping labels at least `gap` apart.
        const solid = out.filter(i => !i.wheel && i.box[2] * i.box[3] > 100)   // tiny tilt arrows don't need a clear path
        const gap = 32
        function crossings(i, side, ly, tx) {
            let n = 0
            for (const o of solid) {
                if (o === i || (i.wheel && o.code === "BTN_MIDDLE")) continue
                for (const r of o.rows)
                    if (Math.abs(r[0] - ly) <= 2.7 && (side === "left" ? r[1] < tx : r[2] > tx)) { n++; break }
            }
            return n
        }
        for (const side of ["left", "right"]) {
            // top to bottom; on a tie the wheel's scroll-up goes before middle click (they share the wheel's top)
            // the wheel's three labels stay together: scroll up, middle click, scroll down
            const mid = out.find(i => i.code === "BTN_MIDDLE")
            const key = i => i.code === "WHEEL_UP" ? mid.box[1] - 0.2 : i.code === "WHEEL_DOWN" ? mid.box[1] + 0.2 : i.box[1]
            const col = out.filter(i => (i.cx < view.mid) === (side === "left")).sort((a, b) => key(a) - key(b))
            const colX = side === "left" ? view.lx : view.rx
            let last = -1e9
            for (const i of col) {
                i.side = side
                let best = null
                // right click: not on its very tip, a little way down the button
                const minY = i.code === "BTN_RIGHT" ? i.box[1] + i.box[3] * 0.12 : -1e9
                for (const r of i.rows) {
                    if (r[0] < last + gap || r[0] < minY) continue
                    const tx = side === "left" ? r[1] + 3 : r[2] - 3
                    // fewest crossings first, then the highest free height (leaves room for the buttons below)
                    const score = crossings(i, side, r[0], tx) * 1000 + (r[0] - last) * 0.1
                    if (!best || score < best.score) best = {score: score, y: r[0], tx: tx}
                }
                if (!best) {  // every row is too close to the label above: the label goes below, the line bends up to it
                    const r = i.rows[Math.floor(i.rows.length / 2)] || [i.cy, i.box[0], i.box[0] + i.box[2]]
                    const y = Math.max(last + gap, r[0])
                    const bottom = i.box[1] + i.box[3]
                    if (y > bottom + 4) {
                        i.ly = y
                        i.line = [[colX, y], [i.cx, y], [i.cx, bottom + 3]]
                        last = y
                        continue
                    }
                    best = {y: y, tx: side === "left" ? r[1] + 3 : r[2] - 3}
                }
                i.ly = best.y
                i.line = [[colX, best.y], [best.tx, best.y]]
                last = i.ly
            }
        }
        return out
    }
    readonly property var standard: drawing.buttons.map(b => b.code).filter(c => c)
    // buttons the mouse sent that the drawing doesn't place (e.g. G-keys reprogrammed as mouse buttons)
    readonly property var others: (info.seen || []).filter(c => standard.indexOf(c) < 0)

    Item {
        width: view.dw; height: view.dh
        x: (view.width - view.dw * view.s) / 2
        y: (view.height - view.dh * view.s) / 2
        scale: view.s
        transformOrigin: Item.TopLeft

        Item {
            x: -view.dx
            y: 10

            Image {
                source: view.drawing.url
                width: view.svgW; height: view.svgH
                sourceSize: Qt.size(view.svgW * view.s * Screen.devicePixelRatio, view.svgH * view.s * Screen.devicePixelRatio)
                smooth: true
            }

            // sent by the selected binding: that button's own shape, in green
            Repeater {
                model: view.items.filter(i => i.highlightSend)
                delegate: Image {
                    required property var modelData
                    // also the selected button when it has a binding (the binding in focus is green)
                    visible: (!!view.sends[modelData.code] && view.selected !== modelData.code)
                             || (view.isIn(modelData.code) && view.labelsFor(modelData.code).length > 0)
                    source: view.drawing.base + modelData.highlightSend
                    width: view.svgW; height: view.svgH
                    sourceSize: Qt.size(view.svgW * view.s * Screen.devicePixelRatio, view.svgH * view.s * Screen.devicePixelRatio)
                }
            }

            // selected / pressed: that button's own shape lights up (not its bounding box)
            Repeater {
                model: view.items.filter(i => i.highlight)
                delegate: Image {
                    required property var modelData
                    readonly property bool sel: view.isIn(modelData.code)
                    readonly property bool on: !!view.lit[modelData.code]
                    readonly property bool hov: view.hover === modelData.code && modelData.selectable
                    visible: (sel && view.labelsFor(modelData.code).length === 0) || on || hov
                    opacity: on ? 1 : 0.85
                    source: view.drawing.base + modelData.highlight
                    width: view.svgW; height: view.svgH
                    sourceSize: Qt.size(view.svgW * view.s * Screen.devicePixelRatio, view.svgH * view.s * Screen.devicePixelRatio)
                }
            }

            // leader lines ending in a dot on the button
            Repeater {
                model: view.items
                delegate: Item {
                    id: leader
                    required property var modelData
                    readonly property bool bound: view.labelsFor(modelData.code).length > 0
                    readonly property color c: !modelData.usable && !modelData.note ? Qt.rgba(0.6, 0.6, 0.6, 0.35)
                                             : view.isIn(modelData.code) ? (bound ? Theme.good : Theme.accent)
                                             : bound && !view.focusing ? Theme.accent
                                             : modelData.note ? Theme.pad : Qt.rgba(0.62, 0.62, 0.66, 0.55)
                    Shape {
                        preferredRendererType: Shape.CurveRenderer
                        ShapePath {
                            strokeColor: leader.c
                            strokeWidth: view.isIn(leader.modelData.code) ? 2.2 : 1.4
                            fillColor: "transparent"
                            // remapped by the mouse itself: dashed, like the pad's own (GameSir) mappings
                            strokeStyle: leader.modelData.note && !leader.bound && view.selected !== leader.modelData.code
                                         ? ShapePath.DashLine : ShapePath.SolidLine
                            dashPattern: [4, 3]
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
                model: view.items
                delegate: Item {
                    id: lab
                    required property var modelData
                    readonly property var texts: view.labelsFor(modelData.code)
                    readonly property bool sel: view.isIn(modelData.code)
                    readonly property bool rtl: modelData.side === "left"
                    readonly property bool usable: modelData.usable
                    width: row.implicitWidth; height: row.implicitHeight
                    x: rtl ? view.lx - width - 8 : view.rx + 8
                    y: modelData.ly - height / 2
                    Row {
                        id: row
                        spacing: 7
                        layoutDirection: lab.rtl ? Qt.RightToLeft : Qt.LeftToRight
                        // the name, then what the mouse itself turns it into (onboard profile): always read left to right
                        Row {
                            anchors.verticalCenter: mapping.verticalCenter
                            layoutDirection: Qt.LeftToRight
                            spacing: 7
                            Text {
                                id: nameText
                                text: lab.modelData.name
                                color: lab.sel ? (lab.texts.length > 0 ? Theme.good : Theme.accent)
                                     : view.hover === lab.modelData.code && lab.modelData.selectable ? Theme.text
                                     : lab.modelData.note ? Theme.pad : Theme.dim
                                font.pixelSize: 18
                            }
                            Text {
                                visible: lab.modelData.note !== ""
                                anchors.baseline: nameText.baseline
                                text: "\u2192 " + lab.modelData.note
                                color: Theme.pad; font.pixelSize: 18
                                width: Math.min(implicitWidth, 200); elide: Text.ElideRight
                            }
                        }
                        // cycle: a drawn icon instead of a font symbol
                        Icon {
                            visible: lab.texts.indexOf("⇄") >= 0
                            anchors.verticalCenter: mapping.verticalCenter
                            name: "cycle"; size: 18; weight: 1.8
                            color: Theme.accent
                        }
                        Text {
                            id: mapping
                            text: lab.texts.filter(t => t !== "⇄").join("  ·  ")
                            color: lab.sel ? Theme.good : view.focusing ? Theme.dim : Theme.accent
                            font.pixelSize: 18
                            width: Math.min(implicitWidth, 190)
                            // too long: shrink to fit, never cut off with …
                            fontSizeMode: Text.HorizontalFit
                            minimumPixelSize: 9
                        }
                    }
                    MouseArea {
                        anchors.fill: parent; anchors.margins: -5
                        hoverEnabled: true
                        cursorShape: lab.modelData.selectable ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: if (lab.modelData.selectable) view.pick(lab.modelData.code)
                        onDoubleClicked: if (lab.usable) view.remap(lab.modelData.code)
                        onContainsMouseChanged: view.hover = containsMouse ? lab.modelData.code
                                                           : (view.hover === lab.modelData.code ? "" : view.hover)
                        ToolTip.visible: containsMouse && (lab.texts.length > 0 || !lab.usable || lab.modelData.note !== "")
                        ToolTip.text: (lab.modelData.note ? lab.modelData.name + " is remapped to " + lab.modelData.note + " on the mouse"
                                                            + (lab.usable ? "" : "\nA macro can't be bound here: set it to a single key in Piper")
                                       : !lab.usable && view.info.onboardWarning ? view.info.onboardWarning
                                       : !lab.usable ? "The mouse runs this itself and doesn't tell Linux: set it to a key in Piper to use it"
                                       : "") + (lab.texts.length ? (lab.modelData.note || !lab.usable ? "\n" : "") + lab.texts.join("\n") : "")
                    }
                }
            }

            // clicks and hover go by each button's real shape (its rows), not its box; the smallest shape under
            // the pointer wins, so small buttons on top of bigger ones (G7/G8 over left click) are reachable
            MouseArea {
                width: view.svgW; height: view.svgH
                // underneath the labels: the drawing's empty left margin lies under the left-hand labels
                z: -1
                hoverEnabled: true
                readonly property var shapes: view.items.filter(i => !i.wheel)
                                                        .sort((a, b) => a.box[2] * a.box[3] - b.box[2] * b.box[3])
                function at(x, y) {
                    for (const i of shapes)
                        for (const r of i.rows)
                            if (Math.abs(r[0] - y) <= 1.6 && x >= r[1] - 2 && x <= r[2] + 2) return i
                    return null
                }
                property var under: null
                onPositionChanged: mouse => {
                    under = at(mouse.x, mouse.y)
                    view.hover = under ? under.code : ""
                }
                onExited: { under = null; view.hover = "" }
                cursorShape: under && under.selectable ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: mouse => { const i = at(mouse.x, mouse.y); if (i && i.selectable) view.pick(i.code); else if (!i) view.pick("") }
                onDoubleClicked: mouse => { const i = at(mouse.x, mouse.y); if (i && i.usable) view.remap(i.code) }
                ToolTip.visible: !!under && under.note !== ""
                ToolTip.text: under && under.note ? under.name + " is remapped to " + under.note + " on the mouse" : ""
            }

            Row {
                x: view.mid - width / 2
                y: view.svgH + 6
                spacing: 8
                Text { text: view.info.name || ""; color: Theme.faint; font.pixelSize: 12 }
                Repeater {
                    model: view.others
                    delegate: Text {
                        required property string modelData
                        text: "button " + modelData.replace(/^BTN_/, "").toLowerCase()
                        color: view.isIn(modelData) ? Theme.accent : Theme.dim
                        font.pixelSize: 12; font.underline: true
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: view.pick(modelData)
                    onDoubleClicked: view.remap(modelData) }
                    }
                }
            }
        }
    }
}
