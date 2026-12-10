import QtQuick
import QtQuick.Controls
import "."

// One device in the bottom bar. Click: switch it on/off for the current profile (Global or a game preset).
// Double-click the name to rename it (the name is used everywhere in Klutch).
Rectangle {
    id: chip
    property var dev: ({})
    property string profile: ""
    // for a game: its own setting if it has one, else it follows Global
    readonly property var game: profile ? backend.allProfiles.find(g => g.id === profile) : null
    readonly property bool gameOff: !!game && (game.disabled || []).map(x => x.toLowerCase()).indexOf(dev.id) >= 0
    readonly property bool active: profile ? dev.active && !gameOff : dev.active
    readonly property string icon: (dev.kinds || []).indexOf("controller") >= 0 ? "🎮"
                                 : (dev.kinds || []).indexOf("keyboard") >= 0 ? "⌨" : "🖱"
    property bool editing: false

    implicitHeight: 28
    implicitWidth: row.implicitWidth + 20
    radius: 14
    color: active ? Theme.accentSoft : "transparent"
    border.color: active ? Theme.accent : Theme.line

    Row {
        id: row
        anchors.centerIn: parent
        spacing: 6
        Text { text: chip.icon; font.pixelSize: 13; anchors.verticalCenter: parent.verticalCenter; opacity: chip.active ? 1 : 0.5 }
        Text {
            visible: !chip.editing
            anchors.verticalCenter: parent.verticalCenter
            text: chip.dev.name
            color: chip.active ? Theme.text : Theme.faint
            font.pixelSize: 12
            font.strikeout: !chip.active
        }
        TextField {
            visible: chip.editing
            width: 170; height: 24
            text: chip.dev.name
            font.pixelSize: 12
            onVisibleChanged: if (visible) { forceActiveFocus(); selectAll() }
            onAccepted: { backend.renameDevice(chip.dev.id, text === chip.dev.defaultName ? "" : text); chip.editing = false }
            onActiveFocusChanged: if (!activeFocus) chip.editing = false
        }
    }
    MouseArea {
        anchors.fill: parent
        enabled: !chip.editing
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: backend.setDeviceActive(chip.dev.id, !chip.active, chip.profile)
        onDoubleClicked: chip.editing = true
        ToolTip.visible: containsMouse
        ToolTip.text: (chip.active ? "On: Klutch remaps it. Click to switch off" : "Off: Klutch leaves it alone. Click to switch on")
                      + (chip.profile ? " for " + (chip.game ? chip.game.name : "this game") : " (Global)")
                      + ".\nDouble-click to rename.\n" + chip.dev.defaultName + " · " + chip.dev.id
    }
}
