import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Layouts
import "."

// The Defaults tab (only while Global is picked: these apply to every profile, presets don't override them):
// how bindings behave unless they set their own, starting at login, the GameSir Konnect link and what's listed from
// Steam.
Item {
    property string autostartError: ""

    ScrollView {
        anchors.fill: parent
        anchors.margins: 24
        contentWidth: availableWidth
        clip: true

        ColumnLayout {
            width: parent.width
            spacing: 18

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 18
                Text { text: "Defaults"; color: Theme.text; font.pixelSize: 20; font.bold: true }
                Text {
                    Layout.fillWidth: true; wrapMode: Text.WordWrap
                    color: Theme.dim; font.pixelSize: 13
                    text: "How bindings behave unless a binding sets its own."
                }
                RowLayout {
                    spacing: 16
                    Column {
                        Layout.preferredWidth: 270
                        spacing: 2
                        Text { text: "Long Press: quick tap"; color: Theme.text; font.pixelSize: 13 }
                        Text { width: 260; wrapMode: Text.WordWrap; color: Theme.faint; font.pixelSize: 11
                               text: "After release: the button is sent when you let go, only if it wasn't a long press. Instantly: sent straight away; a long press adds its output too." }
                    }
                    Segmented {
                        options: [{label: "After release · one or the other", value: "on_release"}, {label: "Instantly · both on hold", value: "instant"}]
                        value: backend.defaults.short_press
                        onPicked: v => backend.setGlobal("defaults", "short_press", v)
                    }
                }
                RowLayout {
                    spacing: 16
                    Column {
                        Layout.preferredWidth: 270
                        spacing: 2
                        Text { text: "Double Tap: quick tap"; color: Theme.text; font.pixelSize: 13 }
                        Text { width: 260; wrapMode: Text.WordWrap; color: Theme.faint; font.pixelSize: 11
                               text: "After the window: a single tap waits out the double-tap time, so a double sends only its output. Instantly: sent straight away; a double adds its output too." }
                    }
                    Segmented {
                        options: [{label: "After the window · one or the other", value: "on_release"}, {label: "Instantly · both on x2", value: "instant"}]
                        value: backend.defaults.double_short_press
                        onPicked: v => backend.setGlobal("defaults", "double_short_press", v)
                    }
                }
                RowLayout {
                    spacing: 16
                    Column {
                        Layout.preferredWidth: 270
                        spacing: 2
                        Text { text: "Combo: quick tap of the first input"; color: Theme.text; font.pixelSize: 13 }
                        Text { width: 260; wrapMode: Text.WordWrap; color: Theme.faint; font.pixelSize: 11
                               text: "After release: the first input is held back and sent when you let go, only if the combo wasn't used. Instantly: sent straight away; the combo adds its output too." }
                    }
                    Segmented {
                        options: [{label: "After release · one or the other", value: "on_release"}, {label: "Instantly · both with combo", value: "instant"}]
                        value: backend.defaults.combo_short_press
                        onPicked: v => backend.setGlobal("defaults", "combo_short_press", v)
                    }
                }
                RowLayout {
                    spacing: 16
                    Text { text: "Long Press output"; color: Theme.text; font.pixelSize: 13; Layout.preferredWidth: 270 }
                    Segmented {
                        options: [{label: "Once", value: "tap"}, {label: "Repeat", value: "hold"}]
                        value: backend.defaults.output
                        onPicked: v => backend.setGlobal("defaults", "output", v)
                    }
                }
                RowLayout {
                    spacing: 16
                    Column {
                        Layout.preferredWidth: 270
                        spacing: 2
                        Text { text: "Run at startup"; color: Theme.text; font.pixelSize: 13 }
                        Text { width: 260; wrapMode: Text.WordWrap; color: Theme.faint; font.pixelSize: 11
                               text: "Start Klutch and its remapper when you log in." }
                    }
                    Segmented {
                        options: [{label: "On", value: true}, {label: "Off", value: false}]
                        value: backend.runAtStartup
                        onPicked: v => autostartError = backend.setRunAtStartup(v)
                    }
                    Text { visible: !!autostartError; text: autostartError; color: Theme.dim; font.pixelSize: 12 }
                }
                RowLayout {
                    spacing: 16
                    Column {
                        Layout.preferredWidth: 270
                        spacing: 2
                        Text { text: "Minimize to tray"; color: Theme.text; font.pixelSize: 13 }
                        Text { width: 260; wrapMode: Text.WordWrap; color: Theme.faint; font.pixelSize: 11
                               text: "Closing the window keeps Klutch in the tray instead of quitting. Run at startup then starts it there, with no window." }
                    }
                    Segmented {
                        options: [{label: "On", value: true}, {label: "Off", value: false}]
                        value: backend.minimizeToTray
                        onPicked: v => backend.setMinimizeToTray(v)
                    }
                }
                RowLayout {
                    spacing: 16
                    Column {
                        Layout.preferredWidth: 270
                        spacing: 2
                        Text { text: "GameSir Konnect link"; color: Theme.text; font.pixelSize: 13 }
                        Text { width: 260; wrapMode: Text.WordWrap; color: Theme.faint; font.pixelSize: 11
                               text: "Game presets follow the game GameSir Konnect detects. Klutch only reads from Konnect, never writes to it or the controller." }
                    }
                    Segmented {
                        options: [{label: "On", value: true}, {label: "Off", value: false}]
                        value: backend.konnectEnabled
                        onPicked: v => backend.setGlobal("integrations", "gamesir_konnect", v)
                    }
                    Text {
                        visible: !backend.konnectEnabled
                        text: "Off: Klutch doesn't talk to GameSir Konnect at all (no games, presets don't switch)."
                        color: Theme.dim; font.pixelSize: 12
                    }
                }
                RowLayout {
                    spacing: 16
                    Column {
                        Layout.preferredWidth: 270
                        spacing: 2
                        Text { text: "G7 Extra Buttons"; color: Theme.text; font.pixelSize: 13 }
                        Text { width: 260; wrapMode: Text.WordWrap; color: Theme.faint; font.pixelSize: 11
                               text: "Show what Steam does with L4, R4, L5 and R5 in each game, on the controller drawing." }
                    }
                    Segmented {
                        options: [{label: "Show", value: true}, {label: "Hide", value: false}]
                        value: backend.g7ExtrasShown
                        onPicked: v => backend.setGlobal("integrations", "g7_extra_buttons", v)
                    }
                }
                RowLayout {
                    spacing: 16
                    Column {
                        Layout.preferredWidth: 270
                        spacing: 2
                        Text { text: "Hide controller from Steam"; color: Theme.text; font.pixelSize: 13 }
                        Text { width: 260; wrapMode: Text.WordWrap; color: Theme.faint; font.pixelSize: 11
                               text: "While Klutch has the G7, Steam and games only see Klutch's own controller, not the real pad as well. The pad drops out for a moment when Klutch starts. Off, or Klutch stopped: Steam sees the G7 as usual." }
                    }
                    Segmented {
                        options: [{label: "On", value: true}, {label: "Off", value: false}]
                        value: backend.hidePadFromSteam
                        onPicked: v => backend.setGlobal("integrations", "hide_pad_from_steam", v)
                    }
                    Text {
                        visible: !backend.hidePadInstalled
                        text: "Needs Klutch's system part: run sudo packaging/install-root.sh once."
                        color: Theme.dim; font.pixelSize: 12
                    }
                }
                // Steam's library: which entries the sidebar lists (games -> Games, tools/apps -> Apps).
                // Read every time Klutch starts and whenever Steam's files change.
                Repeater {
                    model: [
                        {key: "steam_shortcuts", prop: "shortcuts", title: "Non-Steam games",
                         note: "Games and apps you added to Steam (shortcuts). Klutch guesses which are games; move one if it's wrong."},
                        {key: "steam_games", prop: "games", title: "Steam games",
                         note: "Installed games (and applications like 3DMark) from your Steam library."},
                        {key: "steam_tools", prop: "tools", title: "Steam tools",
                         note: "Proton, Steam Linux Runtimes, redistributables. Listed under Apps."}]
                    delegate: RowLayout {
                        required property var modelData
                        spacing: 16
                        Column {
                            Layout.preferredWidth: 270
                            spacing: 2
                            Text { text: modelData.title; color: Theme.text; font.pixelSize: 13 }
                            Text { width: 260; wrapMode: Text.WordWrap; color: Theme.faint; font.pixelSize: 11
                                   text: modelData.note }
                        }
                        Segmented {
                            options: [{label: "Show", value: true}, {label: "Hide", value: false}]
                            value: backend.steamSettings[modelData.prop]
                            onPicked: v => backend.setGlobal("integrations", modelData.key, v)
                        }
                    }
                }
            }
            Item { implicitHeight: 12 }
        }
    }
}
