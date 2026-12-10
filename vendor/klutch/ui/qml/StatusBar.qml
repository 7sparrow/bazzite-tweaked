import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Layouts
import "."

// Status bar: start/pause the remapper, the devices (switch each on/off), and the last key sent.
Rectangle {
    property var mainWindow                 // the Main window; everything here reads and sets its state
    readonly property var win: mainWindow
    height: 44
    color: Theme.panel
    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 16
        anchors.rightMargin: 16
        spacing: 10
        Button {
            visible: !backend.testRunning
            text: "Start remapper"
            onClicked: backend.startTest()
        }
        Button {
            visible: backend.testRunning
            text: backend.paused ? "▶ Resume" : "⏸ Pause"
            onClicked: backend.togglePause()
        }
        Rectangle { width: 1; height: 22; color: Theme.line }
        Text {
            text: "DEVICES" + (win.profile ? " · " + win.profileName : "")
            color: Theme.faint; font.pixelSize: 11; font.letterSpacing: 1.2
        }
        Repeater {
            model: backend.devices
            delegate: DeviceChip {
                required property var modelData
                dev: modelData
                profile: win.profile
            }
        }
        Item { Layout.fillWidth: true }
        Text { text: win.lastOut ? "Last output: " + win.lastOut : ""
               color: Theme.faint; font.pixelSize: 12 }
    }
}
