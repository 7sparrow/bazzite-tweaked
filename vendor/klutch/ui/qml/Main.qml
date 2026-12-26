import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Layouts
import QtCore
import "."

ApplicationWindow {
    id: win
    visible: !startHidden   // at login with Minimize to tray on: only the tray icon
    width: 1600
    height: 900
    minimumWidth: 1100
    minimumHeight: 640
    title: "Klutch"
    color: Theme.bg
    onClosing: close => {
        if (backend.closeToTray) {
            close.accepted = false
            win.hide()
        } else {
            Qt.quit()
        }
    }

    palette {
        window: Theme.bg; windowText: Theme.text; base: Theme.panel2; alternateBase: Theme.panel
        text: Theme.text; button: Theme.panel2; buttonText: Theme.text; brightText: Theme.text
        highlight: Theme.accent; highlightedText: "#1a1a1a"; placeholderText: Theme.faint
        light: Theme.line; midlight: Theme.line; mid: Theme.line; dark: Theme.line; shadow: "#000000"
        toolTipBase: Theme.panel2; toolTipText: Theme.text
    }

    // the profiles sidebar: drag its right edge to resize (150-450 px); remembered between starts
    property int sideWidth: 190
    Settings {
        location: StandardPaths.writableLocation(StandardPaths.GenericConfigLocation) + "/klutch-ui.conf"
        category: "layout"
        property alias sideWidth: win.sideWidth
    }
    property string view: "controller"          // controller | keyboard | mouse | combos | timings | defaults (Global only)
    property string profile: ""                  // "" = Global, "s:<steam id>" (Steam game/app), "p:<id>" (own), or a Konnect game id
    // the sidebar entry whose panel (Create preset / Force On ...) is open: opened by clicking the entry, closed by a
    // press anywhere else (windowPressed)
    property string panelFor: ""
    property Item openArea: null
    // every mouse press in the window, from klutch.py's event filter (before any button or drawing takes it):
    // a press outside the entry with the open panel closes that panel
    function windowPressed(x, y) {
        if (!panelFor || !openArea) return
        const p = openArea.mapFromItem(null, x, y)
        if (!openArea.contains(p)) panelFor = ""
    }
    onProfileChanged: {
        backend.setEditingProfile(profile)
        if (profile !== "" && view === "defaults") view = "timings"   // Defaults is Global's tab only
    }
    // with the Konnect link off its games aren't listed, so don't keep editing one
    Connections {
        target: backend
        function onBindingsChanged() {
            if (win.profile !== "" && !backend.allProfiles.some(g => g.id === win.profile)) win.profile = ""
        }
    }
    property string selCode: ""                  // controller view: selected button
    property string selKey: ""                   // keyboard view: selected key
    property string selMouse: ""                 // mouse view: selected button / wheel direction
    property int selIndex: -1                    // list views: selected binding
    property var lit: ({})                        // "kind:code" -> true while down
    property string lastOut: ""
    // Waiting for the key/button to send: {device, code, action}. The next press anywhere (or a click on the
    // drawing) becomes what the new binding sends.
    property var capture: null
    property bool editorCapturing: false         // an editor field is waiting for a press (set by BindingEditor)
    property string captureError: ""
    property string captured: ""                 // briefly shows the key just captured, in green
    property string capturedKind: ""
    property bool visualizeMapping: false         // controller view: show every remap at once

    // The bindings in focus (the selected binding, or those on the selected button) and what they send:
    // the drawings light those send keys green.
    // The last thing picked anywhere stays in focus across tabs, so e.g. X -> K + D + T shows K, D, T in green on
    // the Keyboard tab.
    property string focusView: ""
    property string focusCode: ""
    property int focusIndex: -1
    onSelIndexChanged: if (selIndex >= 0) { focusIndex = selIndex; focusCode = "" }
    readonly property var focusBindings: {
        const bs = backend.bindings
        if (focusIndex >= 0) return bs.filter(b => b.index === focusIndex)
        if (!focusCode) return []
        // a clicked button: its own bindings only (like the panel on the right); a combo is in focus when its card
        // is picked, and then all its inputs light up (inputsOn)
        return bs.filter(b => b.action !== "combo" && b.device === focusView && b.trigger === focusCode)
    }
    // where the binding in focus comes from, so its drawing can highlight the source button
    readonly property var focusSource: {
        const b = focusBindings.length ? focusBindings[0] : null
        return b ? {kind: b.action === "combo" ? b.holdDevice : b.device, code: b.trigger} : {kind: "", code: ""}
    }
    function selectedOn(kind, own) {
        return selIndex < 0 ? own : (focusSource.kind === kind ? focusSource.code : "")
    }
    // a combo in focus: all its inputs light up like the selected button (the hold is the source; the second
    // input(s) come from here), on whichever device each is on
    function inputsOn(kind) {
        const m = {}
        for (const b of focusBindings)
            if (b.action === "combo") {
                if (b.holdDevice === kind) m[b.trigger] = true
                if (b.device === kind) for (const w of (b.withs || [])) m[w] = true
            }
        return m
    }
    function sendsOn(kind) {
        const m = {}
        for (const b of focusBindings)
            if (b.enabled) for (const s of (b.sends || [])) if (s.kind === kind) m[s.code] = true
        return m
    }

    readonly property string selForView: view === "controller" ? selCode : view === "keyboard" ? selKey
                                        : view === "mouse" ? selMouse : ""
    readonly property string profileName: {
        const g = backend.allProfiles.find(g => g.id === profile)
        return g ? g.name : "Global"
    }
    readonly property var mouseNames: ({BTN_LEFT: "Left click", BTN_RIGHT: "Right click", BTN_MIDDLE: "Middle click",
                                        BTN_SIDE: "Back button", BTN_EXTRA: "Forward button",
                                        WHEEL_UP: "Scroll up", WHEEL_DOWN: "Scroll down"})

    // What each button/key does, as short labels for the drawings. Combos show on their hold button, and on the
    // second input (e.g. the scroll wheel) as "<hold> + …".
    function labelsFor(device) {
        const bs = backend.bindings
        const one = labelsOne(device)
        // the D-pad's label: each direction's bindings, marked with its arrow
        return code => code === "DPAD"
            ? [["BTN_DPAD_UP", "\u2191"], ["BTN_DPAD_DOWN", "\u2193"], ["BTN_DPAD_LEFT", "\u2190"], ["BTN_DPAD_RIGHT", "\u2192"]]
                .reduce((out, [c, arrow]) => out.concat(one(c).map(t => arrow + " " + t)), [])
            : one(code)
    }
    function labelsOne(device) {
        const bs = backend.bindings
        return code => bs.filter(b => b.enabled && (b.action === "combo"
                                        ? (b.holdDevice === device && b.trigger === code)
                                          // the second input only when the hold button is on another device
                                          // (Right Ctrl + mouse click) or it's the wheel: else it's on the hold button
                                          || (b.device === device && (b.withs || []).indexOf(code) >= 0
                                              && (b.holdDevice !== device || code.startsWith("WHEEL_")))
                                        : b.device === device && b.trigger === code))
                         // on the drawings the send key is shown by highlighting it, so these stay short
                         .map(b => b.problem ? b.problem : b.action === "long" ? "Hold" : b.action === "double" ? "x2"
                                   : b.action === "cycle" ? "⇄"
                                   : b.action !== "combo" ? b.summary
                                   : b.holdDevice === device && b.trigger === code
                                     ? "then " + shortKeys(b.withPretty) + " → " + shortKeys(b.sendPretty)
                                   : shortKeys(b.triggerPretty) + (code.startsWith("WHEEL_") ? " + scroll → " : " + this → ")
                                     + shortKeys(b.sendPretty))
    }
    // key names short enough for the drawings: "Left Shift + TAB" -> "Shift+Tab"
    function shortKeys(t) {
        return (t || "").replace(/\b(Left|Right) (Shift|Ctrl|Alt|Meta)\b/g, "$2")
                        .replace(/\b[A-Z]{3,}\b/g, w => w[0] + w.slice(1).toLowerCase())
                        .replace(/ \+ /g, "+")
    }
    // The pad's own mapping for a controller button (from GameSir Konnect), or null. When the pad turns LB into View,
    // Linux (and Klutch) only ever see View, so Klutch bindings for LB live on View: effectiveCode() gives that code.
    function padFor(code) {
        const name = backend.pretty(code)
        const pm = backend.padMap
        const b = pm.buttons ? pm.buttons[name] : null
        return b && b.remapped ? Object.assign({name: name, slot: pm.slot, mapping: pm.mapping || "", source: pm.source,
                                                detail: pm.detail || ""}, b) : null
    }
    // The mouse's own mapping (onboard profile, via ratbag) of the button whose code is this: G8 sends F8, so the
    // mouse's F8 is G8. Returns {name: "DPI up (G8)", to: "F8", toCode, mouse: true} or null.
    function mouseOnboard(code) {
        const m = backend.mouse, ob = m.onboard || {}
        for (const b of ((m.drawing || {}).buttons || [])) {
            const o = ob[String(b.index)]
            if (o && !(o.kind === "button" && o.button === b.index + 1) && (o.toCode === code || (!o.toCode && code === "ONBOARD_" + b.index)))
                return {name: b.name, to: o.to, toCode: o.toCode, mouse: true}
        }
        return null
    }
    function effectiveCode(which, code) {
        const p = which === "controller" && code ? padFor(code) : null
        // only GameSir's own remaps change what Linux receives; Steam remaps later (in its virtual pad), so a Klutch
        // binding on L4 stays on L4
        return p && p.toCode && p.source !== "steam" ? p.toCode : code
    }
    readonly property string inspCode: view === "controller" ? effectiveCode("controller", selCode) : selForView

    // clicking away from a text field ends editing there (fields save on losing focus)
    function dropFocus() {
        if (activeFocusItem && activeFocusItem !== contentItem) contentItem.forceActiveFocus()
    }
    function pick(which, code) {
        dropFocus()
        if (!code) {   // a click on an empty part of the drawing: nothing selected, no mapping shown
            if (!capture) { selCode = ""; selKey = ""; selMouse = ""; selIndex = -1; focusCode = ""; focusIndex = -1 }
            return
        }
        if (capture) { finishCapture(which, code); return }   // clicking the drawing while waiting picks the send
        if (which === "controller") selCode = code
        else if (which === "keyboard") selKey = code
        else selMouse = code
        selIndex = -1
        focusView = which; focusCode = effectiveCode(which, code); focusIndex = -1
    }
    // double-click on a drawing: select it and go straight into Remap (unless already waiting for a key)
    function quickRemap(which, code) {
        if (capture) return
        pick(which, code)
        beginCapture(which, effectiveCode(which, code), "remap")
    }
    function beginCapture(device, code, action) {
        captureError = ""
        // nothing selected yet: first press (or click on the drawing) the button to change
        if (!code) { capture = {device: device, action: action, step: "source"}; return }
        // Remapping left click takes away the click you use everywhere: ask first.
        capture = {device: device, code: code, action: action, confirm: device === "mouse" && code === "BTN_LEFT"}
    }
    // New Combo: three presses, each waiting in green: the button to hold, the second input, the key to send
    // With a button already picked: it's the hold, so only the second input and the key to send are left
    // (2 steps); a scroll direction is the second input, so the hold and the key are left.
    function beginComboCapture(device, code) {
        captureError = ""
        if (!code) capture = {action: "combo", step: "hold"}
        else if (code.startsWith("WHEEL_")) capture = {action: "combo", step: "hold", withKind: device, with: code, preset: true}
        else capture = {action: "combo", step: "with", holdKind: device, hold: code, preset: true}
    }
    function finishCapture(kind, code) {
        const c = capture
        if (c.step === "source") {
            // only the tab's own device answers (a keyboard key on the Mouse tab keeps it waiting)
            if (kind !== c.device) return
            capture = null
            pick(c.device, code)   // select it, as a click on the drawing would
            if (code === "DPAD") return   // the whole D-pad (a click on the drawing): pick a direction first
            beginCapture(c.device, inspCode, c.action)
            if (capture) capture = Object.assign({}, capture, {fromSource: true})
            return
        }
        if (c.action === "combo" && !c.device) {
            if (c.step === "hold") {
                capture = Object.assign({}, c, {step: c.with ? "send" : "with", holdKind: kind, hold: code}); return }
            if (c.step === "with") { capture = Object.assign({}, c, {step: "send", withKind: kind, with: code}); return }
            capture = null
            const f = {device: c.withKind, action: "combo", hold: c.hold, with: c.with, send: code}
            if (c.holdKind !== c.withKind) f.hold_device = c.holdKind
            const j = backend.addBinding(f)
            captureError = j < 0 ? backend.fileError : ""
            if (j >= 0) selIndex = j
            return
        }
        // "macro" is a remap that sends a macro: only a recorded or copied one answers, not a single press
        if (c.action === "macro" && !String(code).startsWith("MACRO ")) return
        capture = null
        const i = backend.addBinding({device: c.device, action: c.action === "macro" ? "remap" : c.action, tap: c.code, send: code})
        captureError = i < 0 ? backend.fileError : ""
        if (i >= 0) selIndex = i   // show the new binding on the right
        captured = code
        capturedKind = kind
        capturedTimer.restart()
    }
    Timer { id: capturedTimer; interval: 1500; onTriggered: win.captured = "" }

    Connections {
        target: backend
        function onCaptureEvent(kind, code, value) {
            // While waiting for the key to send: a left click is you using this window (the Cancel button, the
            // drawing), never the answer. To send left click, click it on the mouse drawing or type it.
            // scrolling only answers New Combo's second input; for anything else keep waiting for a real press
            const wheelOk = !code.startsWith("WHEEL_") || (win.capture && win.capture.action === "combo" && win.capture.step === "with")
            if (value && win.capture && !win.capture.confirm && wheelOk && !(kind === "mouse" && code === "BTN_LEFT")) {
                win.finishCapture(kind === "keys" ? "keyboard" : kind, code)
            }
        }
        function onLiveEvent(kind, code, value) {
            const l = Object.assign({}, win.lit)
            if (value) l[kind + ":" + code] = true; else delete l[kind + ":" + code]
            win.lit = l
            if (value) win.lastOut = kind + " → " + backend.pretty(code)
        }
    }

    // ---------------- top bar ----------------
    header: TopBar { mainWindow: win }

    // ---------------- body ----------------
    RowLayout {
        anchors.fill: parent
        spacing: 0
        // a click on empty space anywhere (not on a control) also ends editing in a text field
        TapHandler {
            onTapped: (point) => {
                const f = win.activeFocusItem
                if (!f || f === win.contentItem) return
                const p = f.mapFromItem(null, point.scenePosition.x, point.scenePosition.y)
                if (!f.contains(p)) win.dropFocus()
            }
        }

        Sidebar { mainWindow: win }

        // centre view, with the dark border the tabs line up with
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            color: Theme.bg
            border.color: "#181614"
            border.width: 1

            StackLayout {
                anchors.fill: parent
                anchors.margins: 1
                currentIndex: ["controller", "keyboard", "mouse", "combos", "timings", "defaults"].indexOf(win.view)

                ColumnLayout {
                    spacing: 0
                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        // clicks that miss every button land here: deselect
                        MouseArea { anchors.fill: parent; onClicked: win.pick("controller", "") }
                        ControllerView {
                            id: ctlView
                            showAll: win.visualizeMapping
                            anchors { fill: parent; margins: 8; topMargin: 46; bottomMargin: 20 }
                            drawing: backend.controller.drawing
                            selected: win.selIndex < 0 ? win.selCode : win.selectedOn("controller", "")
                            labelsFor: { backend.bindings; return win.labelsFor("controller") }
                            lit: {
                                const l = {}
                                for (const k in win.lit) if (k.startsWith("controller:")) l[k.slice(11)] = true
                                return l
                            }
                            inputs: win.inputsOn("controller")
                            sends: win.sendsOn("controller")
                            onPick: code => win.pick("controller", code)
                            onRemap: code => win.quickRemap("controller", code)
                        }
                        // beside the bottom of the left grip: show every remap at once (Klutch's and the pad's own
                        // from GameSir Konnect); bottom left if the drawing doesn't say where its grip is
                        Rectangle {
                            readonly property bool atGrip: ctlView.leftGrip.x >= 0
                            // at the page's left edge, lined up with "Controller bindings" below, level with the
                            // bottom of the grip; just under the grip if it would touch it (narrow windows)
                            readonly property bool fits: 20 + width + 20 <= ctlView.x + ctlView.leftGrip.x
                            x: 20
                            y: Math.min(parent.height - height - 30,
                                        !atGrip ? parent.height : fits ? ctlView.y + ctlView.leftGrip.y - height / 2 - 40
                                                                       : ctlView.y + ctlView.leftGrip.y + 12)
                            implicitWidth: vmRow.implicitWidth + 24
                            implicitHeight: 34
                            radius: 17
                            color: win.visualizeMapping ? Qt.rgba(0.44, 0.81, 0.50, 0.18) : Theme.panel
                            border.color: win.visualizeMapping ? Theme.good : Theme.line
                            Row {
                                id: vmRow
                                anchors.centerIn: parent
                                spacing: 8
                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 30; height: 16; radius: 8
                                    color: win.visualizeMapping ? Theme.good : Theme.line
                                    Rectangle { width: 12; height: 12; radius: 6; y: 2
                                                x: win.visualizeMapping ? parent.width - width - 2 : 2
                                                color: win.visualizeMapping ? "#1a1a1a" : Theme.dim
                                                Behavior on x { NumberAnimation { duration: 120 } } }
                                }
                                Text { anchors.verticalCenter: parent.verticalCenter
                                       text: "Visualize Mapping"
                                       color: win.visualizeMapping ? Theme.good : Theme.text; font.pixelSize: 13 }
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                        onClicked: win.visualizeMapping = !win.visualizeMapping }
                        }
                        // right side, level with Visualize Mapping: Steam's extra-button layout for this game changed
                        // since the profile saved it (only while Defaults > G7 Extra Buttons is set to Show)
                        Rectangle {
                            id: steamChanged
                            readonly property var pad: backend.steamPad
                            visible: win.profile.startsWith("s:") && backend.g7ExtrasShown && !!pad.changed
                            readonly property var live: pad.live || ({})
                            x: parent.width - width - 20
                            y: Math.min(parent.height - height - 30, ctlView.y + ctlView.leftGrip.y - height / 2 - 40)
                            width: 215
                            implicitHeight: scCol.implicitHeight + 20
                            radius: Theme.radius
                            color: Qt.rgba(0.40, 0.75, 0.96, 0.10)
                            border.color: Theme.steam
                            ColumnLayout {
                                id: scCol
                                anchors { left: parent.left; right: parent.right; top: parent.top; margins: 10 }
                                spacing: 6
                                RowLayout {
                                    spacing: 6
                                    Image { source: backend.steamIcon; Layout.preferredWidth: 16; Layout.preferredHeight: 16
                                            sourceSize: Qt.size(32, 32) }
                                    Text { text: "Steam layout changed"; color: Theme.steam; font.pixelSize: 13; font.bold: true }
                                }
                                Text {
                                    Layout.fillWidth: true; wrapMode: Text.WordWrap
                                    color: Theme.dim; font.pixelSize: 12
                                    text: Object.keys(steamChanged.live).length
                                          ? Object.keys(steamChanged.live).map(k => k + " \u2192 " + steamChanged.live[k]).join(",  ")
                                          : "Nothing is remapped in Steam now."
                                }
                                Button {
                                    Layout.fillWidth: true
                                    text: "Update from Steam"
                                    highlighted: true
                                    onClicked: backend.updateSteamPad(win.profile)
                                }
                            }
                        }
                        Text {
                            anchors { bottom: parent.bottom; horizontalCenter: parent.horizontalCenter; bottomMargin: 8 }
                            text: backend.controller.name
                                  ? backend.controller.name + (backend.controller.note ? "  ·  " + backend.controller.note : "")
                                  : backend.controller.note
                            color: Theme.faint; font.pixelSize: 12
                        }
                    }
                    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.line }
                    // only Klutch's own controller bindings (the pad's GameSir mappings aren't listed here)
                    BindingList {
                        Layout.fillWidth: true
                        Layout.fillHeight: false
                        Layout.preferredHeight: Math.max(190, (win.height - 92) * 0.32)
                        device: "controller"
                        showAdd: false
                        heading: "Controller bindings"
                        selectedIndex: win.selIndex
                        lit: win.lit
                        onPick: i => { win.selIndex = i }
                        onAdded: i => { win.selIndex = i }
                    }
                }
                // keyboard and mouse: a clickable drawing on top, their bindings as cards below
                Repeater {
                    model: ["keyboard", "mouse"]
                    delegate: ColumnLayout {
                        id: page
                        required property string modelData
                        spacing: 0
                        readonly property var litHere: {
                            const l = {}
                            for (const k in win.lit) if (k.startsWith(modelData + ":")) l[k.slice(modelData.length + 1)] = true
                            if (modelData === "keyboard") for (const k in win.lit) if (k.startsWith("keys:")) l[k.slice(5)] = true
                            return l
                        }
                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            MouseArea { anchors.fill: parent; onClicked: win.pick(page.modelData, "") }
                            Loader {
                                anchors.fill: parent
                                anchors.margins: 20
                                sourceComponent: page.modelData === "keyboard" ? kbComp : mouseComp
                            }
                        }
                        Component {
                            id: kbComp
                            KeyboardView {
                                selected: win.selectedOn("keyboard", win.selKey)
                                capturing: win.capture !== null
                                inputs: win.inputsOn("keyboard")
                            sends: win.sendsOn("keyboard")
                                labelsFor: { backend.bindings; return win.labelsFor("keyboard") }
                                lit: page.litHere
                                onPick: code => win.pick("keyboard", code)
                                onRemap: code => win.quickRemap("keyboard", code)
                            }
                        }
                        Component {
                            id: mouseComp
                            MouseView {
                                selected: win.selectedOn("mouse", win.selMouse)
                                labelsFor: { backend.bindings; return win.labelsFor("mouse") }
                                inputs: win.inputsOn("mouse")
                            sends: win.sendsOn("mouse")
                                lit: page.litHere
                                onPick: code => win.pick("mouse", code)
                                onRemap: code => win.quickRemap("mouse", code)
                            }
                        }
                        Rectangle { Layout.fillWidth: true; height: 1; color: Theme.line }
                        BindingList {
                            Layout.fillWidth: true
                            Layout.fillHeight: false
                            Layout.preferredHeight: Math.max(230, (win.height - 92) * 0.34)
                            device: page.modelData
                            showAdd: false
                            heading: page.modelData === "keyboard" ? "Keyboard bindings" : "Mouse bindings"
                            selectedIndex: win.selIndex
                            lit: win.lit
                            onPick: i => { win.selIndex = i; win.capture = null }
                            onAdded: i => { win.selIndex = i }
                        }
                    }
                }
                // combos: same style as the other pages; new ones are made by pressing the three inputs
                ColumnLayout {
                    spacing: 0
                    Item {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 190
                        Column {
                            anchors.centerIn: parent
                            spacing: 12
                            Text { anchors.horizontalCenter: parent.horizontalCenter
                                   text: "Combos"; color: Theme.text; font.pixelSize: 22; font.bold: true }
                            Text { anchors.horizontalCenter: parent.horizontalCenter
                                   text: "Hold one input, press another: Klutch sends a key instead. Any devices, e.g. Right Ctrl + scroll."
                                   color: Theme.dim; font.pixelSize: 13 }
                            Button {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "New Combo"
                                enabled: win.capture === null
                                onClicked: { win.selIndex = -1; win.beginComboCapture() }
                            }
                        }
                    }
                    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.line }
                    BindingList {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        device: "combos"
                        showAdd: false
                        heading: "Combo bindings"
                        selectedIndex: win.selIndex; lit: win.lit
                        onPick: i => { win.selIndex = i; win.capture = null }
                        onAdded: i => { win.selIndex = i }
                    }
                }
                TimingsView { profile: win.profile }
                DefaultsView {}
            }
        }

        ColumnLayout {
          Layout.preferredWidth: 370
          Layout.maximumWidth: 370
          Layout.fillHeight: true
          spacing: 0
          Inspector {
            Layout.fillWidth: true
            Layout.fillHeight: true
            mode: win.view === "timings" || win.view === "defaults" ? "timings" : win.view === "combos" || win.selIndex >= 0 ? "binding" : "button"
            device: win.view === "combos" ? "" : win.view
            code: win.inspCode
            padInfo: win.selIndex >= 0 ? null
                   : win.view === "controller" && win.selCode ? win.padFor(win.selCode)
                   : win.view === "mouse" && win.selMouse ? win.mouseOnboard(win.selMouse) : null
            title: win.selIndex >= 0 ? "Binding"
                 : win.view === "controller" ? (win.selCode ? backend.pretty(win.selCode) + " button" : "Controller")
                 : win.view === "keyboard" ? (win.selKey ? backend.pretty(win.selKey) + " key" : "Keyboard")
                 : win.view === "mouse" ? (win.selMouse ? (win.mouseNames[win.selMouse] || (win.mouseOnboard(win.selMouse) || {}).name
                                                           || backend.pretty(win.selMouse)) : "Mouse")
                 : "Pick a binding"
            index: win.selIndex
            capture: win.capture
            captureError: win.captureError
            onCaptureRequested: action => win.beginCapture(win.view, win.inspCode, action)
            onComboRequested: (device, code) => win.beginComboCapture(device, code)
            onCaptureCancelled: win.capture = null
            onMacroPicked: send => { if (win.capture) win.finishCapture("controller", send) }
            onCaptureConfirmed: win.capture = Object.assign({}, win.capture, {confirm: false})
            onPickCode: code => win.pick(win.view, code)
          }
          // one of Klutch's own profiles, or a Steam game/app, picked in the sidebar: its window rules
          ProfileRules {
            readonly property var p: win.profile.startsWith("p:") || win.profile.startsWith("s:")
                                     ? backend.allProfiles.find(x => x.id === win.profile) || null : null
            visible: !!p
            profile: p
            Layout.fillWidth: true
          }
        }
    }

    // ---------------- status bar ----------------
    footer: StatusBar { mainWindow: win }

    // While something waits for a press, scrolling is the answer (a combo's second input), not a page scroll:
    // swallow the wheel so the window stays put. Clicks pass through (no buttons accepted).
    MouseArea {
        anchors.fill: parent
        z: 1000
        enabled: win.capture !== null || win.editorCapturing
        acceptedButtons: Qt.NoButton
        onWheel: wheel => wheel.accepted = true
    }
}
