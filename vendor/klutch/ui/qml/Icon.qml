import QtQuick
import QtQuick.Shapes
import "."

// Small line icons drawn as vectors in the same 16x16 box, so they always match in size and take any colour.
Item {
    id: icon
    property string name: "delete"     // delete | duplicate | cycle
    property color color: Theme.dim
    property real size: 16
    property real weight: 1.4
    implicitWidth: size
    implicitHeight: size
    readonly property var paths: ({
        "delete": "M2.5 4 H13.5 M6 4 V2.5 H10 V4 M4 4 L4.8 14 H11.2 L12 4 M6.8 6.5 V11.8 M9.2 6.5 V11.8",
        "duplicate": "M5.5 5.5 V2.5 H13.5 V10.5 H10.5 M2.5 5.5 H10.5 V13.5 H2.5 Z",
        // two arrows chasing each other round a loop
        "cycle": "M2.8 8 A5.2 5.2 0 0 1 12.1 4.6 M12.9 1.8 V5.2 H9.5 M13.2 8 A5.2 5.2 0 0 1 3.9 11.4 M3.1 14.2 V10.8 H6.5"
    })
    Shape {
        scale: icon.size / 16
        transformOrigin: Item.TopLeft
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeColor: icon.color
            strokeWidth: icon.weight
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin
            PathSvg { path: icon.paths[icon.name] }
        }
    }
}
