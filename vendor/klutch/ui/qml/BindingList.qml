import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "."

// Keyboard / mouse / combos: cards for each binding, plus a row to add one.
Item {
    id: list
    property string device: "keyboard"   // keyboard | mouse | combos
    property bool showAdd: true          // keyboard/mouse add by clicking the drawing instead
    property string heading: ""
    property int selectedIndex: -1
    property var lit: ({})
    signal pick(int index)
    signal added(int index)

    // a cycle's card: the keys it takes turns with. Two: "⇄ T" (the button itself first) or "A ⇄ B";
    // more: "→ B → C ↻" / "A → B → C ↻"
    function cycleText(r) {
        const steps = r.cycleSteps
        const own = steps[0] === r.triggerPretty
        if (steps.length === 2)
            return own ? "⇄ " + steps[1] : steps[0] + " ⇄ " + steps[1]
        return (own ? "→ " + steps.slice(1).join(" → ") : steps.join(" → ")) + " ↻"
    }

    // a device's list shows everything that uses it, combos included (hold on this device, or its second input)
    readonly property var rows: backend.bindings.filter(b => list.device === "combos"
                                                        ? b.action === "combo"
                                                        : b.action === "combo"
                                                          ? b.device === list.device || b.holdDevice === list.device
                                                          : b.device === list.device)
    property string addError: ""

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        anchors.leftMargin: 20; anchors.rightMargin: 20
        spacing: 8

        Text {
            text: list.heading || (list.device === "combos" ? "Combos: hold one button, then another (any devices)"
                : list.device === "mouse" ? "Mouse" : "Keyboard")
            color: Theme.text; font.pixelSize: list.heading ? 14 : 18; font.bold: true
        }

        // add a binding
        Rectangle {
            visible: list.showAdd
            Layout.fillWidth: true
            color: Theme.panel
            radius: Theme.radius
            implicitHeight: addRow.implicitHeight + 20
            RowLayout {
                id: addRow
                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: 10 }
                spacing: 8
                ComboBox {
                    id: holdDev
                    visible: list.device === "combos"
                    model: ["keyboard", "mouse", "controller"]
                    implicitWidth: 110
                }
                TextField {
                    id: keyField
                    Layout.preferredWidth: 150
                    placeholderText: list.device === "combos" ? "Hold, e.g. RIGHTCTRL" : list.device === "mouse" ? "Button, e.g. BACK" : "Key, e.g. G"
                }
                ComboBox {
                    id: withDev
                    visible: list.device === "combos"
                    model: ["mouse", "keyboard", "controller"]
                    implicitWidth: 110
                }
                TextField {
                    id: withField
                    visible: list.device === "combos"
                    Layout.preferredWidth: 150
                    placeholderText: "With, e.g. WHEEL_UP"
                }
                ComboBox {
                    id: actionBox
                    visible: list.device !== "combos"
                    model: [{t: "Remap", v: "remap"}, {t: "Long Press", v: "long"}, {t: "Double Tap", v: "double"}, {t: "Cycle", v: "cycle"}, {t: "Macro", v: "macro"}]
                    textRole: "t"; valueRole: "v"
                    implicitWidth: 130
                }
                Button {
                    text: "Add"
                    onClicked: {
                        const dev = list.device === "combos" ? withDev.currentText : list.device
                        const holdKind = list.device === "combos" ? holdDev.currentText : dev
                        let err = backend.checkName(keyField.text, holdKind)
                        if (!err && list.device === "combos") err = backend.checkName(withField.text, dev)
                        if (!keyField.text.trim() || err) { list.addError = err || "Type a key or button first."; return }
                        const f = list.device === "combos"
                            ? {enabled: false, device: dev, action: "combo", hold_device: holdKind === dev ? "" : holdKind,
                               hold: keyField.text.trim(), with: withField.text.trim(), send: "F13"}
                            : {enabled: false, device: dev, action: actionBox.currentValue === "macro" ? "remap" : actionBox.currentValue, tap: keyField.text.trim(),
                               send: actionBox.currentValue === "macro" ? "MACRO BTN_A:100:0" : actionBox.currentValue === "cycle" ? [keyField.text.trim(), "F13"] : "F13"}
                        const i = backend.addBinding(f)
                        list.addError = i < 0 ? backend.fileError : ""
                        if (i >= 0) { keyField.text = ""; withField.text = ""; list.added(i) }
                    }
                }
                Item { Layout.fillWidth: true }
            }
        }
        Text {
            visible: list.addError !== ""
            text: list.addError
            color: Theme.bad
            font.pixelSize: 12
        }
        Text {
            visible: list.showAdd
            text: "New bindings start switched off and send F13 (does nothing) until you set them up on the right."
            color: Theme.faint; font.pixelSize: 11
        }

        ScrollView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            Flow {
                id: flow
                width: list.width - 52
                spacing: 10
                // as many columns as fit (cards at least 220 wide), stretched to use the whole row
                readonly property int cols: Math.max(1, Math.floor((width + spacing) / (220 + spacing)))
                readonly property real cardWidth: (width - (cols - 1) * spacing) / cols
                Repeater {
                    model: list.rows
                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool sel: list.selectedIndex === modelData.index
                        readonly property bool isLit: !!list.lit[(modelData.holdDevice || modelData.device) + ":" + modelData.trigger]
                        id: card
                        width: flow.cardWidth
                        height: Math.max(58, cardText.implicitHeight + 18)  // grows when the summary wraps
                        radius: Theme.radius
                        color: isLit ? Theme.accentSoft : Theme.panel
                        border.color: sel ? Theme.accent : Theme.line
                        border.width: sel ? 2 : 1
                        opacity: modelData.enabled ? 1 : 0.55
                        // one line: the button and what it does; under it the action (and where it comes from)
                        Column {
                            id: cardText
                            anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: 12; topMargin: 9; rightMargin: 12 }   // full width: the buttons sit bottom right
                            spacing: 3
                            Row {
                                width: parent.width
                                spacing: 8
                                Text {
                                    id: trig
                                    // combo: both inputs in white (L4 + R4), only what it sends in yellow
                                    text: (modelData.action === "combo" && modelData.withPretty
                                           ? (modelData.holdDevice !== modelData.device ? modelData.holdDevice + " " : "") + modelData.triggerPretty
                                             + " + " + (modelData.holdDevice !== modelData.device ? modelData.device + " " : "") + modelData.withPretty
                                           : modelData.action === "double" ? modelData.triggerPretty + " x 2"   // the input: white
                                           : modelData.triggerPretty)
                                          + (modelData.enabled ? "" : " (off)")
                                    color: Theme.text; font.pixelSize: 14; font.bold: true
                                    width: Math.min(implicitWidth, parent.width * 0.6); elide: Text.ElideRight
                                }
                                Text {
                                    anchors.baseline: trig.baseline
                                    width: parent.width - trig.width - 8
                                    wrapMode: Text.Wrap  // never cut off (e.g. a combo sending Left Ctrl + C)
                                    text: modelData.problem || (modelData.action === "combo" && modelData.withPretty
                                                                ? "→ " + modelData.sendPretty
                                                                : modelData.action === "double" && modelData.summary.startsWith("x2 ")
                                                                ? modelData.summary.slice(3)
                                                                : modelData.action === "cycle" && modelData.cycleSteps
                                                                ? list.cycleText(modelData) : modelData.summary)
                                    color: modelData.problem ? Theme.bad : Theme.accent
                                    font.pixelSize: 14   // same size as the input before it
                                }
                            }
                            Text {
                                width: parent.width - 58; elide: Text.ElideRight   // leaves room for the buttons
                                text: ({remap: "Remap", long: "Long Press", double: "Double Tap", cycle: "Cycle", combo: "Combo", macro: "Macro"})[modelData.type]
                                      // every Global binding says so (also on the Global profile itself), in colour
                                      + (modelData.scope === "" ? "  ·  <font color=\"" + Theme.accent + "\"><b>Global</b></font>"
                                         : modelData.overrides ? "  ·  replaces Global" : "")
                                textFormat: Text.StyledText
                                color: Theme.faint; font.pixelSize: 11
                            }
                        }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: list.pick(modelData.index) }
                        // duplicate / delete, inside the card's frame
                        Row {
                            // duplicate / delete: bottom right, beside the "Combo · Global" line, so the mapping
                            // itself gets the whole top line
                            anchors { bottom: parent.bottom; right: parent.right; rightMargin: 6; bottomMargin: 3 }
                            spacing: 2
                            Repeater {
                                model: [{icon: "duplicate", tip: "Duplicate (the copy starts switched off)", act: "dup"},
                                        {icon: "delete", tip: card.modelData.inherited || card.modelData.overrides
                                                              ? "Switch off for this profile (Global keeps it)" : "Delete", act: "del"}]
                                delegate: AbstractButton {
                                    required property var modelData
                                    implicitWidth: 26; implicitHeight: 26
                                    hoverEnabled: true
                                    ToolTip.visible: hovered
                                    ToolTip.text: modelData.tip
                                    onClicked: {
                                        if (modelData.act === "dup") {
                                            const i = backend.duplicateBinding(card.modelData.index)
                                            list.addError = i < 0 ? backend.fileError : ""
                                            if (i >= 0) list.pick(i)
                                        } else {
                                            list.addError = backend.removeBinding(card.modelData.index)
                                            if (list.selectedIndex === card.modelData.index) list.pick(-1)
                                        }
                                    }
                                    contentItem: Item {
                                        Icon {
                                            anchors.centerIn: parent
                                            name: modelData.icon
                                            color: parent.parent.hovered ? (modelData.act === "del" ? Theme.bad : Theme.accent) : Theme.dim
                                        }
                                    }
                                    background: Rectangle { radius: 4; color: parent.hovered ? Theme.panel2 : "transparent" }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
