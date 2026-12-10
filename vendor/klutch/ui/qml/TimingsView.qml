import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Layouts
import "."

// Global timings, and each game preset's overrides. A game uses Global unless it overrides a value; overrides
// are written to that game's [preset.timing] in bindings.toml.
Item {
    id: tv
    property string profile: ""
    readonly property var rows: [
        {key: "long_ms", label: "Long Press: hold for", from: 100, to: 1000, note: "reWASD default 300 ms"},
        {key: "double_ms", label: "Double Tap: second tap within", from: 50, to: 600, note: "reWASD's default isn't published"},
        {key: "triple_ms", label: "Triple Tap: taps within", from: 50, to: 600, note: "not built yet"},
        {key: "combo_ms", label: "Combo: second input within", from: 0, to: 2000, note: "0 = any time while held"},
        {key: "combo_hold_ms", label: "Combo: fire after both held for", from: 0, to: 3000, note: "0 = at once; buttons only, not the wheel"},
        {key: "cycle_ms", label: "Cycle: back to the first key after", from: 0, to: 3000, note: "0 = never"}
    ]
    readonly property var presets: backend.games.filter(g => g.hasPreset)

    ScrollView {
        anchors.fill: parent
        anchors.margins: 24
        contentWidth: availableWidth
        clip: true

        ColumnLayout {
            width: parent.width
            spacing: 18

            Text { text: "Timings"; color: Theme.text; font.pixelSize: 20; font.bold: true }
            Text {
                Layout.fillWidth: true; wrapMode: Text.WordWrap
                color: Theme.dim; font.pixelSize: 13
                text: "Showing the profile picked on the left. A profile uses the global value unless it overrides it; "
                      + "while that profile is applied its values win. A single binding can still set its own time in its panel."
            }

            // The profile picked in the sidebar: Global, or a game preset whose own values override Global.
            readonly property var game: backend.allProfiles.find(g => g.id === tv.profile) || null
            Row {
                spacing: 8
                Image { visible: !!parent.parent.game && parent.parent.game.konnect === true; source: "../assets/konnect.svg"; width: 20; height: 20
                        sourceSize: Qt.size(20 * Screen.devicePixelRatio, 20 * Screen.devicePixelRatio)
                        anchors.verticalCenter: parent.verticalCenter }
                Text { text: tv.profile === "" ? "Global" : (parent.parent.game ? parent.parent.game.name : "Game")
                       color: Theme.accent; font.bold: true; font.pixelSize: 16 }
                Text { visible: tv.profile !== ""
                       text: parent.parent.game && parent.parent.game.hasPreset
                             ? "Uses Global unless you override a value here. Applied while this "
                               + (parent.parent.game.konnect ? "game is active." : "profile is switched on.")
                             : "No preset yet: create one in the sidebar to override timings for this game."
                       color: Theme.faint; font.pixelSize: 12; anchors.verticalCenter: parent.verticalCenter }
            }
            Repeater {
                model: tv.rows
                delegate: Row {
                    id: rowItem
                    required property var modelData
                    readonly property var game: backend.allProfiles.find(g => g.id === tv.profile) || null
                    readonly property real globalValue: backend.timing[modelData.key] || 0
                    readonly property var own: game ? game.timing[modelData.key] : undefined
                    readonly property bool overridden: own !== undefined
                    spacing: 0
                    Column {
                        width: 270
                        spacing: 2
                        Text { text: rowItem.modelData.label; color: Theme.text; font.pixelSize: 13 }
                        Text { text: rowItem.modelData.note; color: Theme.faint; font.pixelSize: 11 }
                    }
                    // Global: a slider
                    Row {
                        visible: tv.profile === ""
                        spacing: 8
                        Slider {
                            id: gs
                            width: 220
                            from: rowItem.modelData.from; to: rowItem.modelData.to; stepSize: 10
                            value: rowItem.globalValue
                            onPressedChanged: if (!pressed) backend.setGlobal("timing", rowItem.modelData.key, Math.round(value))
                        }
                        Text { anchors.verticalCenter: parent.verticalCenter
                               text: Math.round(gs.value) + " ms"; color: Theme.accent; font.bold: true; font.pixelSize: 13 }
                    }
                    // a game: its own value (amber) or the global one, with Override / back to Global
                    Row {
                        visible: tv.profile !== "" && !!rowItem.game && rowItem.game.hasPreset
                        spacing: 8
                        Slider {
                            id: ps
                            visible: rowItem.overridden
                            width: 220
                            from: rowItem.modelData.from; to: rowItem.modelData.to; stepSize: 10
                            value: rowItem.overridden ? rowItem.own : rowItem.globalValue
                            onPressedChanged: if (!pressed) backend.setPresetTiming(tv.profile, rowItem.modelData.key, Math.round(value))
                        }
                        Text { visible: rowItem.overridden; anchors.verticalCenter: parent.verticalCenter
                               text: Math.round(ps.value) + " ms"; color: Theme.accent; font.bold: true; font.pixelSize: 13 }
                        Text { visible: rowItem.overridden; anchors.verticalCenter: parent.verticalCenter
                               text: "✕ use Global (" + Math.round(rowItem.globalValue) + " ms)"; color: Theme.dim; font.pixelSize: 12
                               MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                           onClicked: backend.setPresetTiming(tv.profile, rowItem.modelData.key, null) } }
                        Text { visible: !rowItem.overridden; anchors.verticalCenter: parent.verticalCenter
                               text: Math.round(rowItem.globalValue) + " ms · Global"; color: Theme.faint; font.pixelSize: 13 }
                        Text { visible: !rowItem.overridden; anchors.verticalCenter: parent.verticalCenter
                               text: "Override"; color: Theme.accent; font.pixelSize: 12; font.underline: true
                               MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                           onClicked: backend.setPresetTiming(tv.profile, rowItem.modelData.key, Math.round(rowItem.globalValue)) } }
                    }
                }
            }

            Text {
                visible: false
                Layout.fillWidth: true; wrapMode: Text.WordWrap
                color: Theme.faint; font.pixelSize: 12
                text: "No game presets yet. Pick a game under Profiles and create one; its column appears here."
            }

            Item { implicitHeight: 12 }
        }
    }
}
