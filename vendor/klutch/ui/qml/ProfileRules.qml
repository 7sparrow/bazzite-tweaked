import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "."

// When one of Klutch's own profiles applies by itself: rules on the focused window, the same matching as GameSir
// Konnect (case-insensitive, part of a name is enough, regular expressions work). All rules must hold.
Rectangle {
    id: pr
    property var profile: null          // an entry of backend.profiles
    color: Theme.panel
    implicitHeight: col.implicitHeight + 20
    Rectangle { anchors { left: parent.left; right: parent.right; top: parent.top } height: 1; color: Theme.line }

    readonly property var choices: [
        {text: "App =", field: "application", op: "is"},
        {text: "App !=", field: "application", op: "is_not"},
        {text: "Title =", field: "title", op: "is"},
        {text: "Title !=", field: "title", op: "is_not"},
        {text: "Process =", field: "process", op: "is"},
        {text: "Process !=", field: "process", op: "is_not"}]
    // shown rows: the saved rules, or one empty "Application is" to start with
    property var rows: []
    function reset() {
        const saved = profile ? Array.from(profile.rules || []).map(r => ({field: r.field, op: r.op, value: r.value})) : []
        // nothing saved yet: a Steam game/app without a preset suggests its exe from Steam (saved with its preset);
        // with a preset (e.g. its rule was just deleted) or for others: one empty row
        const starter = profile && profile.steam && profile.exeName && !profile.hasPreset
                        ? {field: "process", op: "is", value: profile.exeName} : {field: "application", op: "is", value: ""}
        // nothing saved but rows still empty on this same profile (e.g. the type was just changed to "Process ="
        // before typing a value): keep them. Empty rows aren't saved, so resetting snapped the type back to "App =".
        const same = profile && rowsFor === profile.id
        if (!saved.length && same && rows.length && rows.every(r => !r.value.trim())) return
        rowsFor = profile ? profile.id : ""
        const next = saved.length ? saved : [starter]
        // unchanged (e.g. our own save coming back): keep the rows, so the field being typed in keeps its focus
        if (JSON.stringify(next) !== JSON.stringify(rows)) rows = next
    }
    property string rowsFor: ""   // the profile the rows belong to
    onProfileChanged: reset()
    Connections { target: backend; function onBindingsChanged() { pr.reset() } }
    function save(list) {
        rows = list
        // a lone empty starter row isn't worth saving
        pr.error = backend.setProfileRules(profile.id, list.length === 1 && !list[0].value.trim() ? [] : list)
    }
    function setRow(i, fields) {
        const list = rows.map(r => Object.assign({}, r))
        Object.assign(list[i], fields)
        save(list)
    }
    property string error: ""
    function generic(w) { return /^steam_app_default$|wine|\.exe$/i.test(w.class || "") || /wine/i.test(w.name || "") }
    // a recent window clicked: fills the first empty rule of that kind (or the lone starter row), else adds one
    function useWindow(field, value) {
        const i = rows.findIndex(r => r.field === field && r.value.trim() === "")
        if (i >= 0) setRow(i, {value: value, op: "is"})
        else if (rows.length === 1 && !rows[0].value.trim()) setRow(0, {field: field, op: "is", value: value})
        else save(rows.concat([{field: field, op: "is", value: value}]))
    }
    // a Steam game/app without a preset: the row is only Steam's exe, suggested, not saved (Create preset saves it)
    readonly property bool suggested: !!profile && profile.steam === true && !profile.hasPreset
    readonly property bool hasRule: !suggested && rows.some(r => r.value.trim() !== "" && r.op === "is")
    // collapsed to one line (the binding editor above gets the room); click the header to edit the rules
    property bool expanded: false
    readonly property string summary: {
        const set = rows.filter(r => r.value.trim() !== "")
        if (!set.length) return "No rules"
        const first = choices.find(c => c.field === set[0].field && c.op === set[0].op)
        const text = (first ? first.text : set[0].field) + " " + set[0].value + (set.length > 1 ? "  +" + (set.length - 1) : "")
        return suggested ? "Not set up" : text
    }

    ColumnLayout {
        id: col
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 10; leftMargin: 14; rightMargin: 14 }
        spacing: 8

        // header: click to open/close; closed it shows what the rules are in one line
        AbstractButton {
            Layout.fillWidth: true
            implicitHeight: hdr.implicitHeight
            onClicked: pr.expanded = !pr.expanded
            contentItem: ColumnLayout {
              id: hdr
              spacing: 2
              RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Text { text: pr.expanded ? "\u25BE" : "\u25B8"; color: Theme.dim; font.pixelSize: 13 }
                Text { text: "Switch on automatically"; color: Theme.text; font.pixelSize: 14; font.bold: true }
                Item { Layout.fillWidth: true }
                // no rules yet: + up here; once there is one, it sits in front of the first rule (like Sends' +)
                IconButton {
                    visible: pr.expanded && pr.rows.length === 0
                    text: "+"; glyphSize: 22
                    ToolTip.visible: hovered; ToolTip.text: "Add a rule"
                    onClicked: pr.save(pr.rows.concat([{field: "process", op: "is", value: ""}]))
                }
              }
              // closed: what the rules are, on their own line so the whole value shows
              Text { visible: !pr.expanded; text: pr.summary; color: pr.hasRule || pr.suggested ? Theme.accent : Theme.faint
                     font.pixelSize: 12; wrapMode: Text.WrapAnywhere; Layout.fillWidth: true; Layout.leftMargin: 21 }
            }
        }
        ColumnLayout {
        id: body
        visible: pr.expanded
        Layout.fillWidth: true
        spacing: 8
        Text {
            Layout.fillWidth: true; wrapMode: Text.WordWrap
            color: Theme.faint; font.pixelSize: 11
            text: pr.suggested ? "Suggested from Steam, not saved yet: Create preset (or change the rule) to use it."
                               : "Every rule must match. Part of a name is enough."
        }

        // detection isn't running: the rules can't do anything
        Rectangle {
            visible: backend.detectionError !== ""
            Layout.fillWidth: true
            implicitHeight: warn.implicitHeight + 16
            radius: Theme.radius
            color: Qt.rgba(0.90, 0.33, 0.29, 0.12)
            border.color: Theme.bad
            Text {
                id: warn
                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: 8 }
                wrapMode: Text.WordWrap
                color: Theme.bad; font.pixelSize: 12
                text: "Window detection isn't working: " + backend.detectionError
                      + ". These rules won't switch anything until it is."
            }
        }

        Repeater {
            model: pr.rows
            // one line per rule: [+] type value [✕] [delete] (short type names so the value keeps room)
            delegate: RowLayout {
                id: rowItem
                required property var modelData
                required property int index
                Layout.fillWidth: true
                spacing: 6
                IconButton {
                    visible: rowItem.index === 0
                    text: "+"; glyphSize: 22
                    ToolTip.visible: hovered; ToolTip.text: "Add a rule"
                    onClicked: pr.save(pr.rows.concat([{field: "process", op: "is", value: ""}]))
                }
                Item { visible: rowItem.index > 0; implicitWidth: 34 }   // keeps the rules lined up under the first
                ComboBox {
                    id: ruleType
                    Layout.preferredWidth: 100
                    // own label and arrows: the arrows sit right at the edge, so "Process !=" fits
                    leftPadding: 8
                    rightPadding: 20
                    // "Process" then the "=" / "!=" a little apart from it
                    contentItem: Row {
                        spacing: 7
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: ruleType.displayText.replace(/ (!?=)$/, "")
                            color: Theme.text; font.pixelSize: 13
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: (ruleType.displayText.match(/(!?=)$/) || [""])[0]
                            color: Theme.text; font.pixelSize: 13
                        }
                    }
                    indicator: Text {
                        x: ruleType.width - width - 8   // a small gap from the edge
                        anchors.verticalCenter: parent.verticalCenter
                        text: "\u25B4\n\u25BE"; lineHeight: 0.6
                        color: Theme.dim; font.pixelSize: 10
                    }
                    model: pr.choices.map(c => c.text)
                    currentIndex: Math.max(0, pr.choices.findIndex(c => c.field === rowItem.modelData.field
                                                                         && c.op === rowItem.modelData.op))
                    onActivated: i => pr.setRow(rowItem.index, {field: pr.choices[i].field, op: pr.choices[i].op})
                }
                TextField {
                    id: valueField
                    Layout.fillWidth: true
                    Layout.minimumWidth: 60
                    text: rowItem.modelData.value
                    placeholderText: rowItem.modelData.field === "application" ? "e.g. firefox"
                                     : rowItem.modelData.field === "process" ? "e.g. game.exe" : "e.g. YouTube"
                    // saved when you click or tab away (or press Enter)
                    function commit() { if (text !== rowItem.modelData.value) pr.setRow(rowItem.index, {value: text}) }
                    onEditingFinished: commit()
                    // not editing: show the start of a long name, not its end
                    onActiveFocusChanged: if (!activeFocus) { commit(); cursorPosition = 0 }
                    Component.onCompleted: cursorPosition = 0
                }
                // clear: the same ✕ as the mapping fields (Sends); empties the field to type something else
                IconButton {
                    text: "✕"
                    tint: Theme.bad
                    glyphSize: 16
                    enabled: valueField.text !== ""
                    focusPolicy: Qt.NoFocus
                    ToolTip.visible: hovered; ToolTip.text: "Clear"
                    onClicked: { valueField.text = ""; valueField.forceActiveFocus() }
                }
                ToolButton {
                    id: delRule
                    implicitWidth: 28; implicitHeight: 28
                    contentItem: Item { Icon { anchors.centerIn: parent; name: "delete"
                                               color: delRule.hovered ? Theme.bad : Theme.dim } }
                    ToolTip.visible: hovered; ToolTip.text: "Remove this rule"
                    onClicked: pr.save(pr.rows.filter((r, i) => i !== rowItem.index))
                }
            }
        }

        Text {
            visible: pr.error !== ""
            Layout.fillWidth: true; wrapMode: Text.WordWrap
            text: pr.error; color: Theme.bad; font.pixelSize: 11
        }

        // fill a rule from a window you've used lately
        Text { visible: backend.recentWindows.length > 0; text: "Recent windows"
               color: Theme.text; font.pixelSize: 11; Layout.topMargin: 4 }   // section heading: white
        Flow {
            Layout.fillWidth: true
            spacing: 6
            Repeater {
                // Wine/Proton games (Lutris, non-Steam) all share a class like steam_app_default, so they're
                // offered by window title instead
                model: {
                    const seen = {}
                    return backend.recentWindows
                        .filter(w => w.class && w.class.toLowerCase().indexOf("klutch") < 0)
                        .map(w => pr.generic(w) ? {class: w.class, title: true,
                                                   value: (w.caption || "").replace(/\s*\(Not Responding\)$/, "").trim()}
                                                : {class: w.class, title: false, value: w.class, caption: w.caption})
                        .filter(c => c.value && !seen[(c.title ? "t:" : "a:") + c.value]
                                     && (seen[(c.title ? "t:" : "a:") + c.value] = true))
                        .slice(0, 8)
                }
                delegate: AbstractButton {
                    required property var modelData
                    implicitHeight: 24
                    implicitWidth: Math.min(lbl.implicitWidth + 16, pr.width - 40)
                    hoverEnabled: true
                    ToolTip.visible: hovered
                    ToolTip.text: modelData.title
                                  ? "Window title is \u201c" + modelData.value + "\u201d (application: " + modelData.class + ")"
                                  : "Application is \u201c" + modelData.value + "\u201d" + (modelData.caption ? " \u2014 " + modelData.caption : "")
                    onClicked: pr.useWindow(modelData.title ? "title" : "application", modelData.value)
                    contentItem: Text { id: lbl
                                        text: modelData.title ? "\u201c" + modelData.value + "\u201d" : modelData.value
                                        color: Theme.text; font.pixelSize: 12
                                        elide: Text.ElideRight; horizontalAlignment: Text.AlignHCenter
                                        verticalAlignment: Text.AlignVCenter }
                    background: Rectangle { radius: 12; color: parent.hovered ? Theme.panel2 : "transparent"
                                            border.color: Theme.line }
                }
            }
        }
        }   // body
    }
}
