import QtQuick
import QtQuick.Controls
import "."

// "Use a macro from Konnect": the back button macros in GameSir Konnect, the edited game's first. Hidden if none.
Button {
    id: mp
    property bool wanted: true
    property var found: []
    signal picked(string send)
    visible: wanted && found.length > 0
    text: "Use a macro from Konnect"
    function refresh() { found = backend.konnectMacros() }
    onWantedChanged: if (wanted) refresh()
    Component.onCompleted: refresh()
    Timer { interval: 2000; repeat: true; running: mp.wanted; onTriggered: mp.refresh() }
    onClicked: menu.popup(mp, 0, mp.height)
    Menu {
        id: menu
        width: 400
        Repeater {
            model: mp.found
            MenuItem {
                required property var modelData
                text: modelData.game + " · " + modelData.button + ": " + modelData.text
                ToolTip.visible: hovered; ToolTip.delay: 500; ToolTip.text: text
                onTriggered: mp.picked(modelData.send)
            }
        }
    }
}
