import QtQuick
import "."

// Your own measured presses from the test logs, with the current setting as an amber line.
Item {
    id: hist
    property var stats: ({bins: [], binMs: 20, top: 800, count: 0, median: 0, p95: 0})
    property real marker: 0
    property string what: "hold"   // hold | gap
    implicitHeight: col.implicitHeight

    Column {
        id: col
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: 4

        Canvas {
            id: canvas
            width: parent.width
            height: 46
            onPaint: {
                const ctx = getContext("2d")
                ctx.reset()
                const bins = hist.stats.bins || []
                if (!bins.length) return
                const max = Math.max(1, ...bins)
                const bw = width / bins.length
                for (let i = 0; i < bins.length; i++) {
                    const h = bins[i] / max * (height - 4)
                    const mid = (i + 0.5) * hist.stats.binMs
                    ctx.fillStyle = mid <= hist.marker ? Qt.rgba(0.94, 0.70, 0.24, 0.55) : Qt.rgba(0.6, 0.6, 0.65, 0.45)
                    ctx.fillRect(i * bw + 1, height - h, bw - 2, h)
                }
                const x = hist.marker / hist.stats.top * width
                ctx.fillStyle = Theme.accent
                ctx.fillRect(Math.min(width - 2, x), 0, 2, height)
            }
            Connections {
                target: hist
                function onStatsChanged() { canvas.requestPaint() }
                function onMarkerChanged() { canvas.requestPaint() }
            }
        }
        Text {
            width: parent.width
            wrapMode: Text.WordWrap
            color: Theme.dim
            font.pixelSize: 11
            text: hist.stats.count
                  ? (hist.what === "hold" ? "Your presses: held " : "Your taps: gap ")
                    + Math.round(hist.stats.median) + " ms typically, 95% under " + Math.round(hist.stats.p95)
                    + " ms (" + hist.stats.count + " logged). Amber = counts as " + (hist.what === "hold" ? "a quick press." : "a double.")
                  : "No logged presses yet for this device."
        }
    }
}
