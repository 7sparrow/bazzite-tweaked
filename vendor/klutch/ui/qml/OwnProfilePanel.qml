import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "."

// Under the selected one of Klutch's own profiles in the sidebar, the same 2 x 2 grid as SteamEntryPanel:
// Force On/Off · Rename / Ignore · Delete. In the Ignored section: Restore · Delete.
// Rename turns the grid into a name field; Delete asks first, in the grid's place.
ColumnLayout {
    id: op
    property string current: ""            // the profile being edited (Main.profile)
    property string pid: ""                // the profile this panel sits under
    property bool ignored: false           // this panel sits in the Ignored section
    readonly property var p: current === pid
                             ? (ignored ? backend.profilesIgnored : backend.profiles).find(x => x.id === pid) || null : null
    visible: !!p
    Layout.fillWidth: true
    Layout.topMargin: 6
    Layout.bottomMargin: 6
    spacing: 4
    signal deleted()

    GridLayout {
        visible: !deleteConfirm.visible && !renameField.visible
        Layout.fillWidth: true
        columns: 2
        columnSpacing: 4
        rowSpacing: 4
        Button {
            visible: !op.ignored
            Layout.fillWidth: true; Layout.preferredWidth: 1; leftPadding: 4; rightPadding: 4
            text: op.p && op.p.active ? "Force Off" : "Force On"
            highlighted: !(op.p && op.p.active)
            onClicked: backend.setActiveProfile(op.p.active ? "" : op.p.id)
        }
        Button {
            visible: op.ignored
            Layout.fillWidth: true; Layout.preferredWidth: 1; leftPadding: 4; rightPadding: 4
            text: "Restore"
            highlighted: true
            onClicked: backend.setProfileIgnored(op.pid, false)
        }
        Button {
            Layout.fillWidth: true; Layout.preferredWidth: 1; leftPadding: 4; rightPadding: 4
            text: "Rename"
            onClicked: { renameField.text = op.p.name; renameField.visible = true; renameField.forceActiveFocus() }
        }
        Button {
            visible: !op.ignored
            Layout.fillWidth: true; Layout.preferredWidth: 1; leftPadding: 4; rightPadding: 4
            text: "Ignore"
            ToolTip.visible: hovered; ToolTip.delay: 500
            ToolTip.text: "Move it to Ignored at the bottom. It's kept, but never switches on."
            onClicked: backend.setProfileIgnored(op.pid, true)
        }
        Button {
            Layout.fillWidth: true; Layout.preferredWidth: 1; leftPadding: 4; rightPadding: 4
            text: "Delete"
            onClicked: deleteConfirm.visible = true
        }
    }
    TextField {
        id: renameField
        visible: false
        Layout.fillWidth: true
        onAccepted: { backend.renameProfile(op.pid, text); visible = false }
        Keys.onEscapePressed: visible = false
    }
    Text { visible: deleteConfirm.visible; text: "Delete this profile?"; color: Theme.bad; font.pixelSize: 12 }
    RowLayout {
        id: deleteConfirm
        visible: false
        Layout.fillWidth: true
        Button { text: "Delete"; Layout.fillWidth: true; Layout.preferredWidth: 1; leftPadding: 4; rightPadding: 4
                 onClicked: { const id = op.pid; deleteConfirm.visible = false; op.deleted(); backend.deletePreset(id) } }
        Button { text: "Keep"; Layout.fillWidth: true; Layout.preferredWidth: 1; leftPadding: 4; rightPadding: 4
                 onClicked: deleteConfirm.visible = false }
    }
    onCurrentChanged: { deleteConfirm.visible = false; renameField.visible = false }
    onVisibleChanged: if (!visible) { deleteConfirm.visible = false; renameField.visible = false }
}
