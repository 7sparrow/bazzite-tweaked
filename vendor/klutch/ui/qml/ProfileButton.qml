import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "."

// One profile in the sidebar: Global (centred), a GameSir Konnect game (its logo), a game/app from Steam's library
// (Steam icon), or Klutch's own profile (a dot, green while it's switched on). Clicking it edits that profile.
AbstractButton {
    id: pb
    property var entry: ({})
    property string current: ""        // the profile being edited
    signal picked(string id)
    readonly property bool on: current === entry.id
    readonly property bool global: entry.id === ""
    Layout.fillWidth: true
    implicitHeight: 34
    onClicked: picked(entry.id)
    contentItem: Item { Row {
        anchors.verticalCenter: parent.verticalCenter
        anchors.horizontalCenter: pb.global ? parent.horizontalCenter : undefined
        x: pb.global ? 0 : 10
        spacing: 6
        Image {
            visible: pb.entry.konnect === true
            anchors.verticalCenter: parent.verticalCenter
            source: "../assets/konnect.svg"
            sourceSize: Qt.size(18 * Screen.devicePixelRatio, 18 * Screen.devicePixelRatio)
            width: 18; height: 18
            smooth: true
        }
        Image {      // imported from Steam
            visible: pb.entry.steam === true
            anchors.verticalCenter: parent.verticalCenter
            source: backend.steamIcon
            sourceSize: Qt.size(16 * Screen.devicePixelRatio, 16 * Screen.devicePixelRatio)
            width: 16; height: 16
            smooth: true
        }
        Rectangle {   // own profile: switched on = green dot
            visible: !pb.global && pb.entry.konnect !== true && pb.entry.steam !== true
            anchors.verticalCenter: parent.verticalCenter
            width: 8; height: 8; radius: 4
            color: pb.entry.active ? Theme.good : "transparent"
            border.color: pb.entry.active ? Theme.good : Theme.faint
        }
        Text { anchors.verticalCenter: parent.verticalCenter
               text: (pb.global ? "● " : "") + pb.entry.name
               // Steam entries look like added ones (a preset is made on first edit anyway)
               color: pb.on ? Theme.accent : pb.entry.hasPreset || pb.entry.steam === true ? Theme.text : Theme.dim
               font.pixelSize: 14; font.bold: pb.on
               width: Math.min(implicitWidth, pb.width - 40); elide: Text.ElideRight }
        Text { anchors.verticalCenter: parent.verticalCenter
               visible: pb.entry.konnect === true && !pb.entry.hasPreset
               text: "no preset"; color: Theme.faint; font.pixelSize: 11 }
    } }
    background: Rectangle { radius: 4; color: pb.on ? Theme.accentSoft : (pb.hovered ? Theme.panel2 : "transparent") }
}
