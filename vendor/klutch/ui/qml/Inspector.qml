import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "."

// Right-hand panel: everything is edited here (no dialogs).
Rectangle {
    id: insp
    property string mode: "button"    // button | binding | timings
    property string device: "controller"
    property string code: ""
    property string title: ""
    property int index: -1
    property var capture: null        // set while waiting for the key/button to send
    property var padInfo: null        // the pad's own mapping of the selected button (GameSir Konnect), or null
    property string captureError: ""
    signal captureRequested(string action)
    // Combo: the New Combo steps (hold, second input, send); with a button selected it's already the hold (or, for
    // the scroll wheel, the second input). Nothing is saved until the last press.
    signal comboRequested(string device, string code)
    signal captureCancelled()
    signal captureConfirmed()
    signal macroPicked(string send)  // instead of pressing the key to send
    signal pickCode(string code)      // the D-pad: a direction chosen here

    color: Theme.panel

    readonly property var shown: {
        const bs = backend.bindings
        if (mode === "binding") return bs.filter(b => b.index === index)
        if (mode === "button" && code === "DPAD")
            return bs.filter(b => b.device === device && b.action !== "combo" && b.trigger.indexOf("BTN_DPAD_") === 0)
        // a clicked button: only its own bindings. Combos it's part of aren't opened from here (they took over the
        // panel: clicking P showed the P + Space combo); they're on their cards below the drawing and the Combos tab.
        if (mode === "button" && code)
            return bs.filter(b => b.action !== "combo" && b.device === device && b.trigger === code)
        return []
    }
    readonly property bool isWheel: code.startsWith("WHEEL_")
    readonly property var actionNames: ({remap: "Remap", long: "Long Press", double: "Double Tap", cycle: "Cycle", combo: "Combo", macro: "Macro"})

    function add(action) {
        if (!code) {
            // nothing selected: first press the button to change, then (as usual) what it sends
            if (action === "combo") comboRequested("", "")
            else captureRequested(action)
            return
        }
        if (action === "combo" || isWheel) {
            // record the rest of the combo
            comboRequested(device, code)
            return
        }
        captureRequested(action)   // remap / long / double / cycle: press the key to send next
    }

    ScrollView {
        anchors.fill: parent
        contentWidth: availableWidth
        clip: true

        ColumnLayout {
            width: insp.width
            spacing: 12

            Item { implicitHeight: 6 }
            Text {
                Layout.leftMargin: 16; Layout.rightMargin: 16; Layout.fillWidth: true
                text: insp.mode === "timings" ? "Timings" : insp.title
                color: Theme.text; font.pixelSize: 18; font.bold: true
                wrapMode: Text.WordWrap
            }
            Text {
                Layout.leftMargin: 16; Layout.rightMargin: 16; Layout.fillWidth: true
                wrapMode: Text.WordWrap
                color: Theme.faint; font.pixelSize: 11
                text: insp.mode === "timings"
                      ? "Timings for the profile picked in the sidebar. Each profile follows Global unless it overrides a value."
                      : insp.mode === "button" && !insp.code ? "Click a button or key on the drawing to see and edit what it does, or pick an action below and then press the button to change."
                      : ""
            }

            // the D-pad: four buttons, one per direction
            ColumnLayout {
                visible: insp.code === "DPAD" && insp.capture === null
                Layout.fillWidth: true
                Layout.leftMargin: 12; Layout.rightMargin: 12
                spacing: 6
                Text { Layout.fillWidth: true; wrapMode: Text.WordWrap; leftPadding: 4
                       text: "Pick a direction to bind (or click that arm of the D-pad):"; color: Theme.dim; font.pixelSize: 12 }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6
                    Repeater {
                        model: [{t: "\u2191 Up", c: "BTN_DPAD_UP"}, {t: "\u2193 Down", c: "BTN_DPAD_DOWN"},
                                {t: "\u2190 Left", c: "BTN_DPAD_LEFT"}, {t: "\u2192 Right", c: "BTN_DPAD_RIGHT"}]
                        delegate: Button { required property var modelData; text: modelData.t
                                           Layout.fillWidth: true; Layout.preferredWidth: 1
                                           leftPadding: 4; rightPadding: 4
                                           onClicked: insp.pickCode(modelData.c) }
                    }
                }
            }

            // what the pad itself does with this button (set in GameSir Konnect; Klutch only reads it)
            Rectangle {
                visible: !!insp.padInfo
                Layout.fillWidth: true
                Layout.leftMargin: 12; Layout.rightMargin: 12
                implicitHeight: padCol.implicitHeight + 20
                radius: Theme.radius
                readonly property bool steam: !!insp.padInfo && insp.padInfo.source === "steam"
                color: steam ? Qt.rgba(0.40, 0.75, 0.96, 0.10) : Qt.rgba(0.90, 0.28, 0.31, 0.10)
                border.color: steam ? Theme.steam : Theme.pad
                ColumnLayout {
                    id: padCol
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 10 }
                    spacing: 6
                    RowLayout {
                        spacing: 8
                        Image { visible: !!insp.padInfo && !insp.padInfo.mouse
                                source: insp.padInfo && insp.padInfo.source === "steam" ? backend.steamIcon : "../assets/konnect.svg"
                                Layout.preferredWidth: 18; Layout.preferredHeight: 18
                                sourceSize: Qt.size(36, 36) }
                        Text { text: insp.padInfo ? insp.padInfo.name + " → " + insp.padInfo.to : ""
                               color: insp.padInfo && insp.padInfo.source === "steam" ? Theme.steam : Theme.pad
                               font.pixelSize: 15; font.bold: true }
                    }
                    Text {
                        Layout.fillWidth: true; wrapMode: Text.WordWrap
                        color: Theme.dim; font.pixelSize: 12
                        text: !insp.padInfo ? ""
                              : insp.padInfo.mouse
                              ? insp.padInfo.name + " is remapped to " + insp.padInfo.to + " on the mouse itself (set in Piper). "
                                + (insp.padInfo.toCode ? "Bindings here react to the mouse's " + insp.padInfo.to + " only, not your keyboard's."
                                                       : "A macro can't be bound: set it to a single key in Piper to use it here.")
                              : insp.padInfo.source === "steam"
                              ? "In this game, Steam Input turns " + insp.padInfo.name + " into " + insp.padInfo.to
                                + " (" + (insp.padInfo.detail || "Steam Input layout") + "; change it in Steam's controller"
                                + " settings for the game). A Klutch binding on " + insp.padInfo.name + " replaces it."
                              : "The pad itself sends " + insp.padInfo.to + " when you press " + insp.padInfo.name
                                + (insp.padInfo.mapping
                                   ? " (GameSir Konnect mapping \u201c" + insp.padInfo.mapping + "\u201d, loaded while that game is active)."
                                   : " (GameSir profile " + insp.padInfo.slot + ", set in GameSir Konnect).")
                                + (insp.padInfo.toCode
                                   ? " Klutch only ever sees " + insp.padInfo.to + ", so bindings here are made on "
                                     + insp.padInfo.to + " and apply to the real " + insp.padInfo.to + " button too."
                                   : " Klutch can't see this button, so it can't remap it.")
                    }
                }
            }

            // waiting for the key/button to send: blinking green
            Rectangle {
                visible: insp.capture !== null
                Layout.fillWidth: true
                Layout.leftMargin: 12; Layout.rightMargin: 12
                implicitHeight: capCol.implicitHeight + 20
                radius: Theme.radius
                color: "#1c3322"
                border.color: Theme.good
                border.width: 2
                SequentialAnimation on border.color {
                    running: insp.capture !== null
                    loops: Animation.Infinite
                    ColorAnimation { to: "#2a5a33"; duration: 450 }
                    ColorAnimation { to: Theme.good; duration: 450 }
                }
                ColumnLayout {
                    id: capCol
                    readonly property bool macroOk: !!insp.capture && !insp.capture.confirm && insp.capture.action !== "cycle"
                                                    && (!insp.capture.step || insp.capture.step === "send")
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 10 }
                    spacing: 6
                    Text {
                        Layout.fillWidth: true; wrapMode: Text.WordWrap
                        text: !insp.capture ? ""
                              : insp.capture.confirm ? "Remap left click?"
                              : insp.capture.step === "source" ? insp.actionNames[insp.capture.action] + " 1/2: press the "
                                                                 + (insp.capture.device === "keyboard" ? "key" : "button") + " to change"
                              : insp.capture.step === "hold" ? (insp.capture.with
                                    ? "Combo with " + backend.pretty(insp.capture.with) + " 1/2: press the button to hold"
                                    : "New Combo 1/3: press the button to hold")
                              : insp.capture.step === "with" ? (insp.capture.preset
                                    ? "Combo with " + backend.pretty(insp.capture.hold) + " 1/2: press the second input"
                                    : "New Combo 2/3: press the second input")
                              : insp.capture.step === "send" ? (insp.capture.preset ? "Combo 2/2: press the key to send"
                                                                                   : "New Combo 3/3: press the key to send")
                              : insp.capture.action === "macro" ? "Macro" + (insp.capture.fromSource ? " 2/2" : "") + ": record the presses to send"
                              : insp.actionNames[insp.capture.action] + (insp.capture.fromSource ? " 2/2" : "")
                                + ": press the key or button to send"
                        color: insp.capture && insp.capture.confirm ? Theme.accent : Theme.good
                        font.pixelSize: 14; font.bold: true
                    }
                    Text {
                        Layout.fillWidth: true; wrapMode: Text.WordWrap
                        text: insp.capture && insp.capture.confirm
                              ? "Left click would then do something else everywhere, including in this window. "
                                + "If that goes wrong: Pause/Break on the keyboard turns all remapping off instantly."
                              : insp.capture && insp.capture.step === "source"
                              ? "On the " + insp.capture.device + ", or click it on the drawing."
                              : insp.capture && insp.capture.action === "macro"
                              ? "Click Record a macro, play the presses, then click Stop. It plays when you press the button; for a "
                                + "double tap or a long press, cancel, pick that action and record there."
                              : "On the keyboard, mouse or controller, or click it on the drawing. "
                                + "(Left clicks are ignored here: to send left click, click it on the mouse drawing or type it.)"
                        color: Theme.dim; font.pixelSize: 11
                    }
                    Flow {
                        Layout.fillWidth: true
                        spacing: 6
                        Button { visible: !!insp.capture && insp.capture.confirm === true; text: "Remap left click anyway"
                                 onClicked: insp.captureConfirmed() }
                        Button { text: "Cancel"; onClicked: insp.captureCancelled() }
                        // only where the key to send is asked for; a cycle's steps can't be macros
                        MacroRecorder {
                            visible: capCol.macroOk
                            width: mine ? parent.width : implicitWidth
                            onRecorded: send => insp.macroPicked(send)
                        }
                        MacroPicker {
                            wanted: capCol.macroOk
                            onPicked: send => insp.macroPicked(send)
                        }
                    }
                }
            }
            Text {
                visible: insp.captureError !== "" && insp.capture === null
                Layout.leftMargin: 16; Layout.rightMargin: 16; Layout.fillWidth: true
                wrapMode: Text.WordWrap
                text: insp.captureError; color: Theme.bad; font.pixelSize: 12
            }

            // --- bindings ---
            Repeater {
                model: insp.shown
                delegate: BindingEditor {
                    required property var modelData
                    b: modelData
                    Layout.fillWidth: true
                    Layout.leftMargin: 12; Layout.rightMargin: 12
                }
            }
            Text {
                visible: insp.mode === "button" && insp.code !== "" && insp.code !== "DPAD" && insp.shown.length === 0
                         && insp.capture === null && !(insp.padInfo && !insp.padInfo.toCode)
                Layout.leftMargin: 16
                text: insp.isWheel ? "Scrolling works as normal. It can be the second input of a combo."
                                   : "Nothing bound. It works as a normal button."
                color: Theme.dim; font.pixelSize: 12
            }
            Flow {
                // a button the pad turns into something Klutch can't see (a keyboard key, a macro) can't be bound
                visible: insp.mode === "button" && insp.code !== "DPAD" && insp.capture === null
                         && !(insp.padInfo && !insp.padInfo.toCode)
                Layout.fillWidth: true
                Layout.leftMargin: 12; Layout.rightMargin: 12
                spacing: 6
                Repeater {
                    model: insp.isWheel ? [{t: "Combo", v: "combo"}]
                         : [{t: "Remap", v: "remap"}, {t: "Long Press", v: "long"}, {t: "Double Tap", v: "double"},
                            {t: "Cycle", v: "cycle"}, {t: "Combo", v: "combo"}, {t: "Macro", v: "macro"}]
                    delegate: Button {
                        required property var modelData
                        // one single press (remap or cycle), one double tap and one long press per button
                        readonly property string slot: modelData.v === "remap" || modelData.v === "cycle" || modelData.v === "macro" ? "single" : modelData.v
                        readonly property bool taken: slot !== "combo" && insp.shown.some(b =>
                            b.enabled && b.action !== "combo" && b.trigger === insp.code
                            && (b.action === "remap" || b.action === "cycle" ? "single" : b.action) === slot)
                        text: modelData.t
                        enabled: !taken
                        ToolTip.visible: hovered && taken
                        ToolTip.text: "This button already has a " + ({single: "single press (Remap, Macro or Cycle)",
                                      double: "Double Tap", long: "Long Press"})[slot] + ". Edit that one, or switch it off first."
                        hoverEnabled: true
                        onClicked: insp.add(modelData.v)
                    }
                }
            }
            Item { implicitHeight: 16 }
        }
    }
}
