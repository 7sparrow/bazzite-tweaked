import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "."

// Combo settings: how soon the second input must come, how long both must be held, and what a quick tap of the
// held button does.
ColumnLayout {
    id: co
    property var editor
    readonly property var b: editor ? editor.b : null
    readonly property string button: b ? b.triggerPretty : ""
    readonly property string sends: editor ? editor.sendText() : ""

    Layout.fillWidth: true
    spacing: 10

    TimingSlider {
        label: "Second input within"
        from: 0; to: 2000
        zeroText: "any time"
        value: co.b ? co.b.ms : 0
        isDefault: !co.b || co.b.msDefault
        onPicked: ms => co.editor.apply({ms: ms})
        onUseGlobal: co.editor.apply({ms: null})
    }

    ColumnLayout {
        Layout.fillWidth: true
        spacing: 4
        TimingSlider {
            id: holdBoth
            label: "Fire after both held for"
            from: 0; to: 3000; stepSize: 50
            zeroText: "at once"
            value: co.b && co.b.holdMs !== undefined ? co.b.holdMs : 0
            isDefault: !co.b || co.b.holdMsDefault
            onPicked: ms => co.editor.apply({hold_ms: ms})
            onUseGlobal: co.editor.apply({hold_ms: null})
        }
        Text {
            visible: holdBoth.current > 0
            Layout.fillWidth: true; wrapMode: Text.WordWrap
            color: Theme.faint; font.pixelSize: 11
            text: "Sends a tap once both are held that long. Let go of either sooner and nothing fires: each "
                  + "button acts as itself. Not used for the scroll wheel."
        }
    }

    // the held-back first input is sent if the combo isn't used, or goes out at once (K, and N with combo)
    QuickTapChoice {
        editor: co.editor
        followsSharedButton: false
        options: [{label: "After release · " + co.button + " or " + co.sends, value: "on_release"},
                  {label: "Instantly · " + co.button + ", and " + co.sends + " with combo", value: "instant"}]
        styledHelp: true
        help: co.help()   // both choices with this combo's own names; the picked one stands out
    }

    function help() {
        if (!b) return ""
        const hold = button, send = sends || "the combo's keys"
        const instant = b.shortPress === "instant"
        const pick = (on, t) => on ? "<font color=\"" + Theme.text + "\">" + t + "</font>" : t
        return "When a quick tap of " + hold + " goes out.<br><br>"
             + pick(!instant, "<b>After release:</b> " + hold + " is held back while you hold it. Use the combo and only "
                    + send + " is sent, never " + hold + ". Let go without using it and " + hold + " is sent then, as a "
                    + "quick click. Pick this when " + hold + " does something on its own, e.g. right click opening a "
                    + "menu that would get in the way.")
             + "<br><br>"
             + pick(instant, "<b>Instantly:</b> " + hold + " goes out the moment you press it, like normal, and "
                    + send + " is added on top when you use the combo. The app gets both, so " + hold + "'s own action "
                    + "happens too, e.g. a right click opens its menu, which then takes " + send + ". Only for a hold "
                    + "input that's harmless on its own: a modifier like Ctrl, or aiming in a game.")
    }
}
