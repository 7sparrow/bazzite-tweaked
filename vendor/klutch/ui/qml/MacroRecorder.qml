import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "."

// "Record a macro": play the presses with their timing, then click Stop. recorded(send) has the macro's text.
ColumnLayout {
    id: mr
    property bool mine: false          // the recording under way was started here
    property string label: "Record a macro"
    signal recorded(string send)
    spacing: 6

    function finish(keep) {
        if (!mine) return
        mine = false
        const send = backend.stopRecording()
        if (keep && send) recorded(send)
    }
    onVisibleChanged: if (!visible) finish(false)

    Button {
        focusPolicy: Qt.NoFocus        // or a recorded Space / Enter would press it
        enabled: mr.mine || !backend.recording
        text: mr.mine ? "Stop recording" : mr.label
        onClicked: {
            if (mr.mine) { mr.finish(true); return }
            mr.mine = true
            sink.forceActiveFocus()
            backend.startRecording(mr)
        }
    }
    // keys pressed while recording end here instead of in a text field or on a button
    Item {
        id: sink
        Keys.onPressed: event => event.accepted = mr.mine
        Keys.onReleased: event => event.accepted = mr.mine
        Keys.onShortcutOverride: event => event.accepted = mr.mine
    }
    Text {
        visible: mr.mine
        Layout.fillWidth: true; wrapMode: Text.WordWrap
        color: Theme.good; font.pixelSize: 12
        text: backend.recordedText ? "Recording: " + backend.recordedText
                                   : "Recording. Play the presses on any device, then click Stop. "
                                     + "Left clicks and stick movement aren't recorded."
    }
}
