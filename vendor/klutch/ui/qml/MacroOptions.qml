import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "."

// Under a binding's Sends: record a macro or copy one from GameSir Konnect, then edit its steps and how it plays.
// Changes to the steps are a draft until Save: every save rebuilds this panel, which would end the typing.
ColumnLayout {
    id: mo
    property var editor
    readonly property var b: editor ? editor.b : null
    readonly property string macro: {   // the macro this binding sends, "" if none
        if (!editor || !b) return ""
        for (const g of editor.sendGroups(editor.raw.send))
            for (const k of g) if (String(k).startsWith("MACRO ")) return String(k)
        return ""
    }
    // the controller plays its own copy whenever this button is pressed, whatever Klutch does
    readonly property bool onPad: macro !== "" && !!b && picker.found.some(m => m.own && m.button === b.triggerPretty)
    readonly property string kind: b ? b.device : "controller"   // whose buttons a typed name means first
    property string mode: ""
    property bool dirty: false
    Layout.fillWidth: true
    spacing: 8

    function load() {
        const m = backend.macroParts(macro, kind)
        mode = m.mode
        steps.clear()
        for (const s of m.steps) steps.append({name: s.name, held: s.held, pause: s.pause})
        dirty = false
    }
    onMacroChanged: load()
    Component.onCompleted: load()

    // the draft as the file's text; "" (with an error shown) if a button's name isn't known
    function draftText(newMode) {
        const out = []
        for (let i = 0; i < steps.count; i++) {
            const s = steps.get(i)
            const err = backend.checkName(s.name, kind)
            const code = err ? "" : backend.codeFor(s.name, kind)
            if (!/^(BTN|KEY)_/.test(code)) {
                editor.error = "Step " + (i + 1) + ": " + (err || "a macro can only press keys and buttons")
                return ""
            }
            out.push({code: code, held: s.held, pause: s.pause})
        }
        return backend.macroText(newMode, out)
    }
    // swap the old macro for the new one; other keys of the binding stay
    function save(newMode) {
        const text = draftText(newMode)
        if (!text) return
        if (macro) editor.setSendGroups(editor.sendGroups(editor.raw.send).map(g => g.map(k => String(k) === macro ? text : k)))
        else editor.apply({send: text})
    }
    ListModel { id: steps }

    Flow {
        Layout.fillWidth: true
        spacing: 6
        MacroRecorder {
            width: mine ? parent.width : implicitWidth
            label: mo.macro ? "Record again" : "Record a macro"
            onRecorded: send => {
                const text = backend.macroText(mo.mode, backend.macroParts(send, mo.kind).steps)   // keeps how it plays
                mo.editor.apply({send: text})
            }
        }
        MacroPicker {
            id: picker
            wanted: mo.visible
            onPicked: send => mo.editor.apply({send: send})
        }
    }

    Label { visible: mo.macro !== ""; text: "Plays"; color: Theme.text; font.pixelSize: 11 }
    Segmented {
        visible: mo.macro !== ""
        Layout.fillWidth: true
        options: [{label: "Once", value: ""}, {label: "While held", value: "HOLD"}, {label: "On / off", value: "TOGGLE"}]
        value: mo.mode
        onPicked: v => mo.save(v)
    }
    Text {
        visible: mo.macro !== ""
        Layout.fillWidth: true; wrapMode: Text.WordWrap
        color: Theme.faint; font.pixelSize: 11
        text: mo.mode === "HOLD" ? "Repeats while you hold the button. Let go and it finishes the round it's in."
            : mo.mode === "TOGGLE" ? "Repeats until you do the same press again. Switching to another window also stops it."
            : "Plays start to end each time, even after a short press."
    }

    // --- the steps ---
    RowLayout {
        visible: mo.macro !== ""
        spacing: 4
        Label { text: "Button"; color: Theme.dim; font.pixelSize: 11; Layout.fillWidth: true }
        Label { text: "Held ms"; color: Theme.dim; font.pixelSize: 11; Layout.preferredWidth: 58 }
        Label { text: "Then wait"; color: Theme.dim; font.pixelSize: 11; Layout.preferredWidth: 58 }
        Item { implicitWidth: 86 }
    }
    Repeater {
        model: mo.macro !== "" ? steps : null
        delegate: RowLayout {
            id: st
            required property int index
            required property string name
            required property int held
            required property int pause
            readonly property bool last: index === steps.count - 1
            Layout.fillWidth: true
            spacing: 4
            function change(key, value) {
                if (steps.get(index)[key] === value) return
                steps.setProperty(index, key, value)
                mo.dirty = true
            }
            TextField {
                Layout.fillWidth: true; Layout.minimumWidth: 40
                implicitHeight: 28; font.pixelSize: 12
                text: st.name
                selectByMouse: true
                onTextEdited: st.change("name", text.trim())
            }
            MsField { value: st.held; from: 1; onEdited: v => st.change("held", v) }
            // the last step has nothing to wait for, unless the macro repeats
            MsField { value: st.pause; from: -st.held; opacity: st.last && !mo.mode ? 0 : 1; enabled: opacity > 0
                      hint: st.last ? "Pause before it starts over" : "Pause after letting go. Below 0: the next step starts that much before this one is let go"
                      onEdited: v => st.change("pause", v) }
            StepButton { text: "↑"; enabled: st.index > 0
                         onClicked: { steps.move(st.index, st.index - 1, 1); mo.dirty = true } }
            StepButton { text: "↓"; enabled: !st.last
                         onClicked: { steps.move(st.index, st.index + 1, 1); mo.dirty = true } }
            StepButton { text: "✕"; tint: Theme.bad; enabled: steps.count > 1
                         onClicked: { mo.dirty = true; steps.remove(st.index) } }
        }
    }
    RowLayout {
        visible: mo.macro !== ""
        spacing: 6
        Button {
            text: "Add step"
            onClicked: {
                const n = steps.count
                if (n && steps.get(n - 1).pause === 0) steps.setProperty(n - 1, "pause", 100)
                steps.append({name: "A", held: 100, pause: 0})
                mo.dirty = true
            }
        }
        Item { Layout.fillWidth: true }
        Button { visible: mo.dirty; text: "Undo"; onClicked: { mo.load(); mo.editor.error = "" } }
        Button { visible: mo.dirty; text: "Save steps"; highlighted: true; onClicked: mo.save(mo.mode) }
    }
    Text {
        visible: mo.onPad
        Layout.fillWidth: true; wrapMode: Text.WordWrap
        color: Theme.bad; font.pixelSize: 11
        text: mo.b ? "The controller still has its own macro on " + mo.b.triggerPretty + ", so it plays too. "
                     + "Remove the macro from " + mo.b.triggerPretty + " in Konnect." : ""
    }
}
