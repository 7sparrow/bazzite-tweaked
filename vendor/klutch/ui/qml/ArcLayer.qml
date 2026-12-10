import QtQuick
import QtQuick.Shapes
import "."

// Green connection arcs from a button to the button it sends (in the drawing's own coordinates): a soft glow, dashes
// flowing towards the destination, and an arrowhead. arcs: [{x1, y1, r1, x2, y2, r2}] (centres and radii).
Item {
    id: arcLayer
    property var arcs: []
    property real width2: 3        // line width in drawing units
    property color padColor: Theme.pad   // the pad mapping's colour (GameSir red, or Steam blue)

    Repeater {
        model: arcLayer.arcs
        delegate: Item {
            id: arc
            required property var modelData
            // the bend: from the midpoint between the button centres, bowing upwards; neighbours (A -> X) get a
            // wide loop so the arc stays readable, far buttons a gentle curve
            readonly property real dx: modelData.x2 - modelData.x1
            readonly property real dy: modelData.y2 - modelData.y1
            readonly property real len: Math.max(1, Math.sqrt(dx * dx + dy * dy))
            readonly property real bend: Math.max(55, Math.min(160, len * 0.35))
            readonly property real px: -dy / len
            readonly property real py: dx / len
            readonly property real up: py <= 0 ? 1 : -1              // pick the perpendicular that points up
            readonly property real cx: (modelData.x1 + modelData.x2) / 2 + px * up * bend
            readonly property real cy: (modelData.y1 + modelData.y2) / 2 + py * up * bend
            // trim each end towards the bend, so the arc leaves one button's edge and arrives at the other's
            function toward(x, y, d) {
                const vx = cx - x, vy = cy - y, l = Math.max(1, Math.sqrt(vx * vx + vy * vy))
                return [x + vx / l * d, y + vy / l * d]
            }
            readonly property var s: toward(modelData.x1, modelData.y1, modelData.r1 + 4)
            readonly property var e: toward(modelData.x2, modelData.y2, modelData.r2 + 8)
            readonly property real sx: s[0]
            readonly property real sy: s[1]
            readonly property real ex: e[0]
            readonly property real ey: e[1]
            // arrowhead along the curve's direction at its end
            readonly property real tx: ex - cx
            readonly property real ty: ey - cy
            readonly property real tl: Math.max(1, Math.sqrt(tx * tx + ty * ty))
            readonly property real ax: tx / tl
            readonly property real ay: ty / tl
            readonly property real head: 7 * arcLayer.width2

            Shape {
                preferredRendererType: Shape.CurveRenderer
                // glow
                ShapePath {
                    strokeColor: arc.modelData.pad ? Qt.rgba(0.90, 0.28, 0.31, 0.22) : Qt.rgba(0.44, 0.81, 0.50, 0.22)
                    strokeWidth: arcLayer.width2 * 4
                    fillColor: "transparent"
                    capStyle: ShapePath.RoundCap
                    startX: arc.sx; startY: arc.sy
                    PathQuad { x: arc.ex; y: arc.ey; controlX: arc.cx; controlY: arc.cy }
                }
                // flowing dashes
                ShapePath {
                    id: dashes
                    strokeColor: arc.modelData.pad ? arcLayer.padColor : Theme.good
                    strokeWidth: arcLayer.width2
                    fillColor: "transparent"
                    capStyle: ShapePath.RoundCap
                    strokeStyle: ShapePath.DashLine
                    dashPattern: [2.2, 1.6]
                    startX: arc.sx; startY: arc.sy
                    PathQuad { x: arc.ex; y: arc.ey; controlX: arc.cx; controlY: arc.cy }
                    NumberAnimation on dashOffset { from: 3.8; to: 0; duration: 500; loops: Animation.Infinite }
                }
                // arrowhead
                ShapePath {
                    strokeColor: arc.modelData.pad ? arcLayer.padColor : Theme.good
                    strokeWidth: 1
                    fillColor: arc.modelData.pad ? arcLayer.padColor : Theme.good
                    joinStyle: ShapePath.RoundJoin
                    startX: arc.ex + arc.ax * arc.head * 0.6; startY: arc.ey + arc.ay * arc.head * 0.6
                    PathLine { x: arc.ex - arc.ax * arc.head * 0.6 - arc.ay * arc.head * 0.55
                               y: arc.ey - arc.ay * arc.head * 0.6 + arc.ax * arc.head * 0.55 }
                    PathLine { x: arc.ex - arc.ax * arc.head * 0.6 + arc.ay * arc.head * 0.55
                               y: arc.ey - arc.ay * arc.head * 0.6 - arc.ax * arc.head * 0.55 }
                    PathLine { x: arc.ex + arc.ax * arc.head * 0.6; y: arc.ey + arc.ay * arc.head * 0.6 }
                }
            }
        }
    }
}
