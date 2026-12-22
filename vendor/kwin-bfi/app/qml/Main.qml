import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

Kirigami.ApplicationWindow {
    id: window
    title: "KWin BFI"
    width: Kirigami.Units.gridUnit * 50
    height: Kirigami.Units.gridUnit * 46
    minimumWidth: Kirigami.Units.gridUnit * 40
    minimumHeight: Kirigami.Units.gridUnit * 20
    pageStack.globalToolBar.style: Kirigami.ApplicationHeaderStyle.None

    property string app: startGame     // the selected game, "" = global
    onAppChanged: backend.setLastGame(app)
    property real testScroll: 0
    onTestScrollChanged: settings.contentItem.contentY = testScroll
    readonly property var entries: [{ app: "", name: "Global" }].concat(backend.games)
    readonly property string gameName: entries.find(e => e.app === app)?.name ?? ""
    onEntriesChanged: if (!entries.some(e => e.app === app)) app = ""
    onActiveChanged: if (active) { backend.readScreens(); backend.refresh() }
    onClosing: backend.flush()

    Connections {
        target: backend
        function onFailed(message) { window.showPassiveNotification("Couldn't save: " + message, "long") }
    }

    pageStack.initialPage: Kirigami.Page {
        padding: Kirigami.Units.largeSpacing
        RowLayout {
            anchors.fill: parent
            spacing: Kirigami.Units.largeSpacing

            ColumnLayout {
                Layout.fillHeight: true
                Layout.preferredWidth: Kirigami.Units.gridUnit * 13
                Layout.maximumWidth: Layout.preferredWidth
                spacing: Kirigami.Units.smallSpacing
                QQC2.Label { text: "Games"; font.bold: true; Layout.alignment: Qt.AlignHCenter }
                QQC2.ScrollView {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    background: Rectangle {
                        Kirigami.Theme.inherit: false
                        Kirigami.Theme.colorSet: Kirigami.Theme.View
                        color: Kirigami.Theme.backgroundColor
                        radius: Kirigami.Units.cornerRadius
                        border { width: 1; color: Kirigami.ColorUtils.linearInterpolation(Kirigami.Theme.backgroundColor, Kirigami.Theme.textColor, Kirigami.Theme.frameContrast) }
                    }
                    padding: 1   // just inside the border, like lsfg-vk
                    ListView {
                        clip: true
                        model: window.entries
                        currentIndex: window.entries.findIndex(e => e.app === window.app)
                        delegate: QQC2.ItemDelegate {
                            id: entry
                            required property var modelData
                            readonly property bool running: modelData.app !== "" && (backend.status.running ?? []).includes(modelData.app)
                            // 12-18 (user): rows like lsfg-vk's profile list (widgets/List.qml): 32 px, highlight over the full
                            // width with radius 4, text 10 px in, no icons
                            width: ListView.view.width
                            height: 32
                            leftInset: 0; rightInset: 0; topInset: 0; bottomInset: 0
                            leftPadding: 10; rightPadding: 10; topPadding: 0; bottomPadding: 0
                            highlighted: ListView.isCurrentItem
                            onClicked: window.app = modelData.app
                            background: Rectangle {
                                radius: 4
                                color: entry.highlighted ? Kirigami.Theme.highlightColor
                                     : entry.hovered ? Qt.alpha(Kirigami.Theme.highlightColor, 0.25) : "transparent"
                            }
                            contentItem: RowLayout {
                                QQC2.Label { text: entry.modelData.name; elide: Text.ElideRight; Layout.fillWidth: true; color: entry.highlighted ? Kirigami.Theme.highlightedTextColor : Kirigami.Theme.textColor }
                                Rectangle { visible: entry.running; implicitWidth: Kirigami.Units.smallSpacing * 2; implicitHeight: implicitWidth; radius: width / 2; color: Kirigami.Theme.positiveTextColor }
                            }
                        }
                    }
                }
                QQC2.Button { text: "Add Game…"; icon.name: "list-add-symbolic"; Layout.fillWidth: true; onClicked: addDialog.open() }
                QQC2.Button { text: "Reset to Global"; icon.name: "edit-undo-symbolic"; Layout.fillWidth: true; enabled: window.app !== ""; onClicked: backend.resetAll(window.app) }
                QQC2.Button { text: "KDE Display Settings"; icon.name: "preferences-desktop-display"; Layout.fillWidth: true; onClicked: backend.openDisplaySettings() }
                QQC2.Button { text: "Remove Game"; icon.name: "edit-delete-remove"; Layout.fillWidth: true; enabled: window.app !== ""; onClicked: removeDialog.open() }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: Kirigami.Units.smallSpacing
                Kirigami.InlineMessage {
                    id: message
                    readonly property var s: backend.status
                    Layout.fillWidth: true
                    visible: true
                    type: !s.patched ? Kirigami.MessageType.Warning : s.hz > 0 ? Kirigami.MessageType.Positive : Kirigami.MessageType.Information
                    text: {
                        if (!s.patched)
                            return "This desktop runs the normal KWin. In the desktop, BFI works only after \"kwin-bfi on\" and a new login."
                        const games = (s.running ?? []).map(a => window.entries.find(e => e.app === a)?.name ?? "Steam app " + a).join(", ")
                        if (s.hz > 0)
                            return games + ": " + s.hz.toFixed(0) + " Hz, " + s.fps.toFixed(1) + " fps, " + (s.repeated === 0 ? "no repeated frames" : s.repeated + " repeated frames in the last 5 seconds")
                        return games !== "" ? games + " is running, BFI is not active right now." : "No game is running with BFI. Changes are saved right away."
                    }
                }
                SettingsView {
                    id: settings
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    app: window.app
                    gameName: window.gameName
                }
            }
        }
    }

    Kirigami.Dialog {
        id: addDialog
        title: "Add a Game"
        preferredWidth: Kirigami.Units.gridUnit * 24
        preferredHeight: Kirigami.Units.gridUnit * 26
        standardButtons: Kirigami.Dialog.Cancel
        function add(app, name) {
            if (backend.addGame(app, name)) { window.app = app; close() }
        }
        onOpened: { search.text = ""; search.forceActiveFocus() }
        ColumnLayout {
            spacing: 0
            Kirigami.SearchField {
                id: search
                placeholderText: "Search, or type a Steam app ID"
                Layout.fillWidth: true
                Layout.margins: Kirigami.Units.largeSpacing
                onAccepted: if (found.count > 0) addDialog.add(found.model[0].app, found.model[0].name)
            }
            ListView {
                id: found
                Layout.fillWidth: true
                Layout.fillHeight: true
                implicitHeight: Kirigami.Units.gridUnit * 20
                clip: true
                model: {
                    const t = search.text.trim().toLowerCase()
                    const list = backend.installedGames.filter(g => g.name.toLowerCase().includes(t) || g.app === t)
                    const known = backend.games.some(g => g.app === t) || list.some(g => g.app === t)
                    return /^\d{1,10}$/.test(t) && !known ? list.concat([{ app: t, name: "Steam app " + t }]) : list
                }
                delegate: QQC2.ItemDelegate {
                    required property var modelData
                    width: ListView.view.width
                    text: modelData.name
                    onClicked: addDialog.add(modelData.app, modelData.name)
                }
                Kirigami.PlaceholderMessage { anchors.centerIn: parent; visible: found.count === 0; text: "No game found"; width: parent.width - Kirigami.Units.gridUnit * 4 }
            }
        }
    }

    Kirigami.PromptDialog {
        id: removeDialog
        title: "Remove " + window.gameName + "?"
        subtitle: "Its own settings are deleted and BFI no longer finds it by itself. If it's started with kwin-bfi, it uses the global settings."
        standardButtons: Kirigami.Dialog.Cancel
        customFooterActions: Kirigami.Action {
            text: "Remove"
            icon.name: "edit-delete-remove"
            onTriggered: { const app = window.app; removeDialog.close(); window.app = ""; backend.removeGame(app) }
        }
    }
}
