import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

// a number field for one setting: as tall as the combo boxes next to it, with room left of the text
QQC2.SpinBox {
    id: box
    editable: true
    // the style's own edit area leaves the text against the frame on some themes
    leftPadding: Math.max(Math.round(Kirigami.Units.smallSpacing * 2), styleLeft)
    readonly property real styleLeft: background && background.editRect ? Math.round(background.editRect.left - background.x) : 0
    Layout.preferredWidth: Kirigami.Units.gridUnit * 5
    Layout.preferredHeight: Math.max(implicitHeight, probe.implicitHeight)
    QQC2.ComboBox {
        id: probe
        visible: false
        model: ["0"]
    }
}
