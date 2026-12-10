import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Layouts
import "."

// Top bar: logo over the sidebar, the tabs, and what the remapper applies right now (profile, Live/Paused/Off).
Rectangle {
    property var mainWindow                 // the Main window; everything here reads and sets its state
    readonly property var win: mainWindow
    height: 54
    color: Theme.panel
    RowLayout {
        anchors.fill: parent
        anchors.rightMargin: 16
        spacing: 0
        Item {
            Layout.preferredWidth: win.sideWidth
            Layout.fillHeight: true
            Text { anchors.verticalCenter: parent.verticalCenter; x: 16
                   text: "⚡ Klutch"; color: Theme.accent; font.pixelSize: 20; font.bold: true }
        }
        Row {
            Layout.alignment: Qt.AlignBottom
            spacing: 0
            Repeater {
                // Defaults only while Global is picked (its settings apply to every profile)
                model: [{v: "controller", t: "Controller"}, {v: "keyboard", t: "Keyboard"},
                        {v: "mouse", t: "Mouse"}, {v: "combos", t: "Combos"}, {v: "timings", t: "Timings"}]
                       .concat(win.profile === "" ? [{v: "defaults", t: "Defaults"}] : [])
                delegate: AbstractButton {
                    required property var modelData
                    readonly property bool on: win.view === modelData.v
                    implicitWidth: tl.implicitWidth + 36
                    implicitHeight: 44
                    // switching tabs keeps a capture going (e.g. click Scroll ↑ on the Mouse tab for a combo)
                    onClicked: { win.view = modelData.v; win.selIndex = -1 }
                    contentItem: Text { id: tl; text: modelData.t; color: on ? Theme.accent : Theme.dim
                                        font.pixelSize: 15; font.bold: on
                                        horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter }
                    background: Rectangle {
                        color: parent.hovered && !on ? Theme.panel2 : "transparent"
                        Rectangle { visible: on; anchors.bottom: parent.bottom; width: parent.width; height: 3; color: Theme.accent }
                    }
                }
            }
        }
        Item { Layout.fillWidth: true }
        // what's applied right now: the game GameSir Konnect loaded, if it has a Klutch preset
        // (a Konnect game's preset while that game is loaded, else the profile switched on by hand, else Global)
        readonly property var applied: backend.appliedProfile
        // how it got applied: Konnect loaded the game / Klutch's window rules / switched on by hand / nothing
        Text { text: ({konnect: "Konnect Profile:  ", steam: "Steam game:  ", window: "Autoload:  ", manual: "Manual:  "})[parent.applied.source]
                     || "Profile:  "
               color: Theme.dim; font.pixelSize: 13 }
        Image { visible: parent.applied.source === "konnect"; source: "../assets/konnect.svg"; width: 16; height: 16
                sourceSize: Qt.size(16 * Screen.devicePixelRatio, 16 * Screen.devicePixelRatio) }
        Text { text: parent.applied.name ? (parent.applied.source === "konnect" ? " " : "") + parent.applied.name : "Global"
               color: parent.applied.name ? Theme.accent : Theme.text
               font.pixelSize: 13; font.bold: true; rightPadding: 14 }
        Rectangle {
            radius: 10
            implicitHeight: 22
            implicitWidth: liveText.implicitWidth + 20
            color: backend.testRunning ? (backend.paused ? "#3a331f" : "#1f3a24") : "#3a1f1f"
            Text {
                id: liveText
                anchors.centerIn: parent
                text: backend.testRunning ? (backend.paused ? "● Paused" : "● Live") : "● Off"
                color: backend.testRunning ? (backend.paused ? Theme.accent : Theme.good) : Theme.bad
                font.pixelSize: 12; font.bold: true
            }
        }
    }
}
