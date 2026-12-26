import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "."

// Edits one binding: the frame (header, where it comes from, what it sends, errors) plus the options of its action
// (DoubleTapOptions, LongPressOptions, ComboInputs/ComboOptions, CycleOptions). Every change is written to the
// bindings file straight away, so it applies live. The other editor files call back into this one (editor.apply...).
Rectangle {
    id: ed
    property var b
    property string error: ""
    // which field is waiting for a key/button press ("" = none): send | hold | with | send#<row> | send#new
    property string capturing: ""
    // Sends (not cycle): + opened an empty row for one more key
    property bool addingSend: false
    onBChanged: addingSend = false
    // Sends fields (not cycle): each field holds one or more keys ("D + U"); + adds another field. All keys of all
    // fields go out together. Saved as: one field -> a key or a list of keys; several -> a list of lists.
    function sendGroups(v) {
        const l = asList(v)
        if (!l.length) return []
        return l.some(x => typeof x === "object") ? l.map(g => asList(g)) : [l]
    }
    function setSendGroups(groups) {
        groups = groups.filter(g => g.length)
        if (!groups.length) return
        apply({send: groups.length > 1 ? groups : groups[0].length === 1 ? groups[0][0] : groups[0]})
    }
    // Record Input on a Sends field keeps recording until Stop: every key pressed joins the field ("Left Shift + A").
    // Cycle: a key pressed while another recorded key is still held joins that step, otherwise it starts the next.
    property bool recFresh: true    // this recording hasn't saved a key yet (its first key replaces the field's keys)
    property var recHeld: []        // keys of this recording still held down
    property bool recMoving: false  // capturing renamed mid-recording (send#new -> send#<row>): the same recording
    // tell the window, so it stops the wheel scrolling the page while we wait (a scroll can be the answer)
    onCapturingChanged: {
        if (!recMoving) { recFresh = true; recHeld = [] }
        if (Window.window) Window.window.editorCapturing = capturing !== ""
    }
    Component.onDestruction: if (capturing !== "" && Window.window) Window.window.editorCapturing = false
    readonly property var raw: b ? b.raw : ({})
    readonly property string action: b ? b.action : ""
    readonly property var actionNames: ({remap: "Remap", long: "Long Press", double: "Double Tap", cycle: "Cycle", combo: "Combo", macro: "Macro"})
    readonly property bool isMacro: !!b && b.type === "macro"   // a macro on a single press: only its steps are edited

    color: Theme.panel2
    radius: Theme.radius
    border.color: b && b.enabled ? Theme.line : Theme.panel2
    implicitHeight: body.implicitHeight + 24
    opacity: b && b.enabled ? 1 : 0.8

    function apply(fields) { error = backend.updateBinding(b.index, fields) }
    // Lists from Python arrive as Qt sequence objects, not JS arrays.
    function asList(v) { return v && typeof v === "object" && v.length !== undefined ? Array.from(v) : (v ? [v] : []) }
    function prettyList(v) { return asList(v).map(x => backend.prettyName(x, b.device)).join(", ") }
    function parseList(t) { return t.split(/[,+]/).map(s => s.trim()).filter(s => s.length) }
    // cycle steps: each step is a key or several keys together (a nested list); shown/typed "A, Left Shift + B"
    function cycleSteps(v) {
        const steps = asList(v).map(s => asList(s).length > 1 ? asList(s) : asList(s)[0])
        // a single key in send means [the button itself, that key]
        return steps.length === 1 && b ? [raw.tap, steps[0]] : steps
    }
    function prettySteps(v) {
        return cycleSteps(v).map(s => asList(s).map(x => backend.prettyName(x, b.device)).join(" + ")).join(", ")
    }
    function parseSteps(t) {
        const steps = t.split(",").map(s => parseList(s)).filter(s => s.length).map(s => s.length > 1 ? s : s[0])
        return steps.length === 1 ? [raw.tap, steps[0]] : steps   // one step: the button itself, then that step
    }
    // typed names -> the codes saved in the file ("Left Ctrl" -> "KEY_LEFTCTRL"), also inside lists (cycle steps)
    function toCodes(v, kind) {
        if (v && typeof v === "object") return asList(v).map(x => toCodes(x, kind))
        return backend.codeFor(v, kind) || v
    }
    // what the binding sends, as shown ("P", "Left Ctrl + D"); combos have it ready as sendPretty
    function sendText() {
        if (!b) return ""
        if (sendGroups(raw.send).some(g => g.some(k => String(k).startsWith("MACRO ")))) return "the macro"
        if (b.sendPretty) return b.sendPretty
        return sendGroups(raw.send).map(g => g.map(x => backend.prettyName(x, b.device)).join(" + ")).join(" + ")
    }
    function tryApply(names, kind, fields) {
        for (const n of names) {
            const err = backend.checkName(n, kind)
            if (err) { error = err; return false }
        }
        apply(fields)
        return true
    }

    // Record Input: Sends fields take every key pressed until Stop; the other fields (hold, with) take one press
    Connections {
        target: backend
        enabled: ed.capturing !== ""
        function onCaptureEvent(kind, code, value) {
            // a left click is you using this window (e.g. the Stop button), never the answer
            if (kind === "mouse" && code === "BTN_LEFT") return
            if (!value) { ed.recHeld = ed.recHeld.filter(c => c !== code); return }
            const field = ed.capturing
            // scrolling only answers a combo's second input ("Then press"); anywhere else keep waiting
            if (code.startsWith("WHEEL_") && field !== "with") return
            if (!field.startsWith("send")) { ed.capturing = ""; ed.apply({[field]: code}); return }
            const fresh = ed.recFresh
            const joins = ed.recHeld.length > 0
            ed.recFresh = false
            if (!code.startsWith("WHEEL_") && !ed.recHeld.includes(code)) ed.recHeld = ed.recHeld.concat([code])
            const add = (keys) => keys.includes(code) ? keys : keys.concat([code])
            if (ed.action === "cycle") {
                const steps = ed.cycleSteps(ed.raw.send)
                // + (send+), or a key pressed with another still held: joins the last step; else the next step
                if ((field === "send+" || joins) && steps.length)
                    steps[steps.length - 1] = add(ed.asList(steps[steps.length - 1]))
                else steps.push(code)
                ed.apply({send: steps})
            } else if (field === "send#new") {
                // the new field's first key: it becomes a real field, and recording carries on in it
                const groups = ed.sendGroups(ed.raw.send).concat([[code]])
                ed.addingSend = false
                ed.setSendGroups(groups)
                ed.recMoving = true
                ed.capturing = "send#" + (groups.length - 1)
                ed.recMoving = false
            } else if (field.startsWith("send#")) {
                const groups = ed.sendGroups(ed.raw.send)
                const i = parseInt(field.slice(5))
                groups[i] = fresh || !groups[i] ? [code] : add(groups[i])   // the first key replaces the old ones
                ed.setSendGroups(groups)
            } else
                ed.apply({send: add(fresh && field === "send" ? [] : ed.asList(ed.raw.send))})
        }
    }

    ColumnLayout {
        id: body
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            Rectangle {
                color: Theme.accentSoft
                radius: 3
                implicitWidth: badge.implicitWidth + 12
                implicitHeight: badge.implicitHeight + 4
                Text { id: badge; anchors.centerIn: parent; text: ed.b ? ed.actionNames[ed.b.type] || ed.action : ""
                       color: Theme.accent; font.pixelSize: 11; font.bold: true }
            }
            Text {
                Layout.fillWidth: true
                // a combo: both inputs (J + K -> H); summary alone is only the second input -> what it sends
                text: !b ? "" : b.problem ? b.problem
                      : b.action === "combo" && b.withPretty ? b.triggerPretty + " + " + b.withPretty + " → " + b.sendPretty
                      : b.summary
                color: b && b.problem ? Theme.bad : Theme.text
                font.pixelSize: 13
                wrapMode: Text.WordWrap
            }
            Switch {
                id: onSwitch
                indicator: Rectangle {
                    implicitWidth: 38; implicitHeight: 20; radius: 10
                    x: onSwitch.leftPadding; y: (onSwitch.height - height) / 2
                    color: onSwitch.checked ? Theme.accent : Theme.line
                    Rectangle {
                        width: 16; height: 16; radius: 8; y: 2
                        x: onSwitch.checked ? parent.width - width - 2 : 2
                        color: onSwitch.checked ? "#1a1a1a" : Theme.dim
                        Behavior on x { NumberAnimation { duration: 120 } }
                    }
                }
                checked: b ? b.enabled : false
                onToggled: ed.apply({enabled: checked})
                ToolTip.visible: hovered
                ToolTip.text: checked ? "On" : "Off"
            }
            ToolButton {
                id: dup
                implicitWidth: 30; implicitHeight: 30
                contentItem: Item { Icon { anchors.centerIn: parent; name: "duplicate"; color: dup.hovered ? Theme.text : Theme.dim } }
                onClicked: {
                    const i = backend.duplicateBinding(b.index)
                    ed.error = i < 0 ? backend.fileError : ""
                    // a single binding on show (Combos tab, or a picked card): show the copy instead
                    const w = Window.window
                    if (i >= 0 && w && w.selIndex >= 0) w.selIndex = i
                }
                ToolTip.visible: hovered
                ToolTip.text: "Duplicate (the copy starts switched off)"
            }
            ToolButton {
                id: del
                implicitWidth: 30; implicitHeight: 30
                contentItem: Item { Icon { anchors.centerIn: parent; name: "delete"; color: del.hovered ? Theme.bad : Theme.dim } }
                onClicked: ed.error = backend.removeBinding(b.index)
                ToolTip.visible: hovered
                ToolTip.text: b && (b.inherited || b.overrides) ? "Switch off for this profile (Global keeps it)"
                                                                : "Delete this binding"
            }
        }

        // --- editing a profile: where this binding comes from ---
        RowLayout {
            visible: !!b && (b.inherited || b.overrides)
            Layout.fillWidth: true
            spacing: 8
            Text {
                Layout.fillWidth: true; wrapMode: Text.WordWrap
                color: Theme.dim; font.pixelSize: 11
                readonly property string profileName:
                    (backend.allProfiles.find(p => p.id === backend.editingProfile) || {name: "this profile"}).name
                text: !b ? "" : b.inherited
                      ? "From Global. Changing it here gives " + profileName + " its own copy; Global stays as it is."
                      : profileName + "'s own version: it replaces the Global binding on this button."
            }
            Button {
                visible: !!b && b.overrides
                text: "Use Global"
                onClicked: ed.error = backend.useGlobalBinding(b.index)
            }
        }

        // --- combo: the button to hold, then the input to press ---
        ComboInputs { visible: action === "combo"; editor: ed }

        // --- what it sends ---
        Label { visible: !ed.isMacro; text: action === "cycle" ? "Keys, in order" : "Sends"; color: Theme.text  /* section heading: white */; font.pixelSize: 11 }
        // remap / combo / long / double: one row per Sends field (each "D + U"); + adds a field
        Repeater {
            model: action !== "" && action !== "cycle" && !ed.isMacro ? ed.sendGroups(raw.send) : []
            delegate: SendRow {
                editor: ed
                required property var modelData
                required property int index
                row: index
                shown: ed.b ? ed.asList(modelData).map(x => backend.prettyName(x, ed.b.device)).join(" + ") : ""
            }
        }
        // the + row (or the only row while nothing is sent yet). A Loader, so it only exists while shown: a hidden
        // row kept keyboard focus and typed the key you were mapping into itself (I -> C became C + C).
        Loader {
            Layout.fillWidth: true
            active: action !== "" && action !== "cycle" && (ed.addingSend || ed.sendGroups(raw.send).length === 0)
            sourceComponent: SendRow { editor: ed; row: ed.sendGroups(ed.raw.send).length === 0 ? 0 : -1 }
        }
        MacroOptions { visible: action !== "" && action !== "cycle"; editor: ed }
        // cycle: one field with the steps in order ("A, Left Shift + B")
        KeyField {
            editor: ed
            visible: action === "cycle"
            field: "send"
            kind: b ? b.device : "keyboard"
            steps: action === "cycle"
            // "+" adds a key sent together with the others (cycle: with the last step)
            chord: action !== ""
            shown: !b ? "" : action === "cycle" ? ed.prettySteps(raw.send)
                 : ed.asList(raw.send).map(x => backend.prettyName(x, b.device)).join(" + ")
            placeholder: action === "cycle" ? "e.g. LEFTSHIFT, LEFTCTRL + C" : "e.g. M, F1, START"
            clearable: true
        }

        // --- the action's own settings ---
        DoubleTapOptions { visible: action === "double"; editor: ed }
        LongPressOptions { visible: action === "long"; editor: ed }
        ComboOptions { visible: action === "combo"; editor: ed }
        CycleOptions { visible: action === "cycle"; editor: ed }

        Rectangle {
            visible: ed.error !== ""
            Layout.fillWidth: true
            color: "#3a1f1f"
            radius: 4
            implicitHeight: errText.implicitHeight + 12
            Text { id: errText; anchors.fill: parent; anchors.margins: 6; wrapMode: Text.WordWrap
                   text: ed.error; color: Theme.bad; font.pixelSize: 12 }
        }
    }
}
