import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

// title + explanation on the left, the control on the right, like lsfg-vk's window.
// On a game's page: a button to follow the global setting again
Item {
    id: row
    property string title
    property string description
    property var keys: []       // the settings this row changes
    property string app
    // set by a row whose changes wait for "Apply changes": the undo button then asks the view instead
    property bool customUndo: false
    signal undoRequested()
    default property alias control: controls.data
    readonly property bool own: backend.revision >= 0 && keys.some(k => backend.isOwn(app, k))

    Layout.fillWidth: true
    implicitHeight: Math.max(texts.implicitHeight, controls.implicitHeight) + Kirigami.Units.largeSpacing * 2
    implicitWidth: texts.implicitWidth + controls.implicitWidth
    opacity: enabled ? 1 : 0.5

    ColumnLayout {
        id: texts
        anchors { left: parent.left; right: controls.left; verticalCenter: parent.verticalCenter; leftMargin: Kirigami.Units.largeSpacing * 1.5; rightMargin: Kirigami.Units.largeSpacing }
        spacing: 0
        QQC2.Label { text: row.title; font.bold: true; elide: Text.ElideRight; Layout.fillWidth: true }
        QQC2.Label { text: row.description; visible: text !== ""; wrapMode: Text.WordWrap; opacity: 0.75; Layout.fillWidth: true }
    }
    RowLayout {
        id: controls
        anchors { right: undo.left; verticalCenter: parent.verticalCenter; rightMargin: undo.visible ? Kirigami.Units.smallSpacing : 0 }
        spacing: Kirigami.Units.smallSpacing
    }
    QQC2.ToolButton {
        id: undo
        visible: row.app !== ""
        width: visible ? implicitWidth : Kirigami.Units.largeSpacing * 1.5
        anchors { right: parent.right; verticalCenter: parent.verticalCenter; rightMargin: visible ? Kirigami.Units.smallSpacing : 0 }
        enabled: row.own
        opacity: row.own ? 1 : 0
        icon.name: "edit-undo-symbolic"
        display: QQC2.AbstractButton.IconOnly
        text: "Use the global setting"
        QQC2.ToolTip.text: text
        QQC2.ToolTip.visible: hovered
        QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
        onClicked: row.customUndo ? row.undoRequested() : row.keys.forEach(k => backend.reset(row.app, k))
    }
}
