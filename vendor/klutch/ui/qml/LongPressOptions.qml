import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "."

// Long Press settings: how long to hold, what a quick tap does, and whether the output is tapped once or held.
ColumnLayout {
    id: lp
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
            id: hold
            label: "Hold for"
            from: 100; to: 1000
            value: lp.b ? lp.b.ms : 300
            isDefault: !lp.b || lp.b.msDefault
            onPicked: ms => lp.editor.apply({ms: ms})
            onUseGlobal: lp.editor.apply({ms: null})
        }
        // how long you usually hold a press, with the hold time marked
        Histogram {
            Layout.fillWidth: true
            what: "hold"
            stats: lp.b ? backend.histogram(lp.b.device, what) : ({})
            marker: hold.current
        }
    }

    // a quick tap waits for release (P or K), or goes out at once (P, and K on hold)
    QuickTapChoice {
        editor: lp.editor
        options: [{label: "After release · " + lp.button + " or " + lp.sends, value: "on_release"},
                  {label: "Instantly · " + lp.button + ", and " + lp.sends + " on hold", value: "instant"}]
        help: !lp.b ? "" : lp.b.shortPress === "instant"
              ? lp.button + " goes out the moment you press. A long press then sends " + lp.sends + " as well."
              : lp.button + " waits until you let go, then it's " + lp.button + " or " + lp.sends
                + ", never both. " + lp.button + " arrives as late as you held it."
    }

    RowLayout {
        visible: lp.sends !== "the macro"   // a macro has its own Once / While held / On / off
        Label { text: "Output"; color: Theme.text; font.pixelSize: 11; Layout.preferredWidth: 80 }
        Segmented {
            Layout.fillWidth: true
            // Once: pressed at the hold time, released 50 ms later (short_press_ms). Repeat: held until you let go,
            // so the key repeats like a held key (stored as output = tap | hold)
            options: [{label: "Once at " + Math.round(hold.current) + " ms", value: "tap"}, {label: "Repeat", value: "hold"}]
            value: lp.b ? lp.b.output : ""
            onPicked: v => lp.editor.apply({output: v})
        }
    }
}
