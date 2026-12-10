import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "."

// Under the selected Steam game/app in the sidebar: how it switches on, then four buttons in a 2 x 2 grid:
// Create preset / Move to Games/Apps (Klutch's guess can be wrong for non-Steam shortcuts) / Ignore / Delete preset.
// In the Ignored section: Restore (back to Games or Apps) and Delete preset. Shown in the section the entry is in.
ColumnLayout {
    id: sp
    property string kind: "game"           // the sidebar section this panel sits in: "game", "app" or "ignored"
    property string current: ""            // the profile being edited (Main.profile)
    readonly property bool ignored: kind === "ignored"
    readonly property var entry: current.startsWith("s:")
                                 ? (kind === "game" ? backend.steamGames.concat(backend.steamGamescope) : kind === "app" ? backend.steamApps
                                                                                       : backend.steamIgnored)
                                   .find(x => x.id === current) || null
                                 : null
    visible: !!entry
    Layout.fillWidth: true
    Layout.topMargin: 6
    Layout.bottomMargin: 6
    spacing: 4

    Text {   // only in Ignored: what that means
        visible: sp.ignored
        Layout.fillWidth: true; wrapMode: Text.WordWrap
        color: Theme.faint; font.pixelSize: 11
        text: "Ignored: its preset never switches on. Restore puts it back in "
              + (sp.entry && sp.entry.kind === "game" ? "Games." : "Apps.")
    }
    GridLayout {
        visible: !confirm.visible
        Layout.fillWidth: true
        columns: 2
        columnSpacing: 4
        rowSpacing: 4
        Button {
            Layout.fillWidth: true; Layout.preferredWidth: 1; leftPadding: 4; rightPadding: 4
            text: "Create preset"
            highlighted: true
            visible: !sp.ignored && !!sp.entry && !sp.entry.hasPreset   // has one (rules make one too): Delete instead
            onClicked: backend.createPreset(sp.current)
        }
        Button {
            visible: !sp.ignored
            Layout.fillWidth: true; Layout.preferredWidth: 1; leftPadding: 4; rightPadding: 4
            text: sp.kind === "game" ? "Move to Apps" : "Move to Games"
            onClicked: backend.setSteamKind(sp.current, sp.kind === "game" ? "app" : "game")
        }
        Button {
            visible: sp.ignored
            Layout.fillWidth: true; Layout.preferredWidth: 1; leftPadding: 4; rightPadding: 4
            text: "Restore"
            highlighted: true
            onClicked: backend.setSteamIgnored(sp.current, false)
        }
        Button {
            visible: !sp.ignored
            Layout.fillWidth: true; Layout.preferredWidth: 1; leftPadding: 4; rightPadding: 4
            text: "Ignore"
            ToolTip.visible: hovered; ToolTip.delay: 500
            ToolTip.text: "Move it to Ignored at the bottom. Its preset is kept but never switches on."
            onClicked: backend.setSteamIgnored(sp.current, true)
        }
        Button {
            Layout.fillWidth: true; Layout.preferredWidth: 1; leftPadding: 4; rightPadding: 4
            text: "Delete preset"
            visible: !!sp.entry && sp.entry.hasPreset   // nothing to delete: Create preset shows instead
            onClicked: confirm.visible = true
        }
    }
    Text { visible: confirm.visible; text: "Delete this preset?"; color: Theme.bad
           font.pixelSize: 12; Layout.fillWidth: true; wrapMode: Text.WordWrap }
    RowLayout {
        id: confirm
        visible: false
        Layout.fillWidth: true
        Button { text: "Delete"; Layout.fillWidth: true; Layout.preferredWidth: 1; leftPadding: 4; rightPadding: 4
                 onClicked: { const id = sp.current; confirm.visible = false; backend.deletePreset(id) } }
        Button { text: "Keep"; Layout.fillWidth: true; Layout.preferredWidth: 1; leftPadding: 4; rightPadding: 4
                 onClicked: confirm.visible = false }
    }
    onCurrentChanged: confirm.visible = false
}
