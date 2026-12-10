import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "."

// Double Tap settings: the window for the second tap, what a single tap does meanwhile, and the single press speed.
ColumnLayout {
    id: dt
    property var editor
    readonly property var b: editor ? editor.b : null
    readonly property string button: b ? b.triggerPretty : ""
    readonly property string sends: editor ? editor.sendText() : ""

    Layout.fillWidth: true
    spacing: 10

    ColumnLayout {
        Layout.fillWidth: true
        spacing: 4
        TimingSlider {
            id: window
            label: "Second tap within"
            from: 50; to: 600
            value: dt.b ? dt.b.ms : 300
            isDefault: !dt.b || dt.b.msDefault
            onPicked: ms => dt.editor.apply({ms: ms})
            onUseGlobal: dt.editor.apply({ms: null})
        }
        // your own gaps between the two taps, with the window marked
        Histogram {
            Layout.fillWidth: true
            what: "gap"
            stats: dt.b ? backend.histogram(dt.b.device, what) : ({})
            marker: window.current
        }
    }

    // a single tap waits out the window (M or L), or goes out at once (M, and L on x2)
    QuickTapChoice {
        editor: dt.editor
        options: [{label: "After " + Math.round(window.current) + " ms · " + dt.button + " or " + dt.sends, value: "on_release"},
                  {label: "Instantly · " + dt.button + ", and " + dt.sends + " on x2", value: "instant"}]
        help: !dt.b ? "" : dt.b.shortPress === "instant"
              ? dt.button + " goes out the moment you press. A double tap then sends " + dt.sends
                + " as well (" + dt.button + " + " + dt.sends + ")."
              : dt.button + " waits " + Math.round(dt.b.effectiveMs) + " ms after you let go to see if a second tap "
                + "comes: one tap = " + dt.button + ", two = " + dt.sends + ", never both."
    }

    // Single press speed (only when a single tap waits): a tap held longer than this is a single, sent on release.
    // "use auto" learns it (and the window) from your own double taps; the slider sets it by hand.
    ColumnLayout {
        visible: !!dt.b && dt.b.shortPress === "on_release" && !dt.b.sharesButton
        Layout.fillWidth: true
        spacing: 4
        RowLayout {
            Label { text: "Single press speed"; color: Theme.text; font.pixelSize: 11 }
            Item { Layout.fillWidth: true }
            Text { text: dt.b && dt.b.singleAfter > 0 ? Math.round(dt.b.singleAfter) + " ms" : "off"
                   color: Theme.accent; font.pixelSize: 13; font.bold: true }
            Text {
                visible: !!dt.b && (dt.b.singleAfterSet || !dt.b.auto)
                text: "use auto"
                color: Theme.accent; font.pixelSize: 11; font.underline: true
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: dt.editor.apply({single_after_ms: null, auto: true}) }
            }
            Text { visible: !!dt.b && dt.b.auto && !dt.b.singleAfterSet; text: "(auto)"; color: Theme.faint; font.pixelSize: 11 }
        }
        Slider {
            Layout.fillWidth: true
            from: 60; to: 400; stepSize: 5
            value: dt.b && dt.b.singleAfter > 0 ? dt.b.singleAfter : 400
            onPressedChanged: if (!pressed) dt.editor.apply({single_after_ms: Math.round(value)})
            ToolTip.visible: hovered; ToolTip.delay: 600
            ToolTip.text: "A tap held longer than this is sent the moment you let go (no wait for a second tap)."
        }
    }
}
