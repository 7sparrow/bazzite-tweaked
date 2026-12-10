import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Layouts
import "."

// Sidebar: Global, then GameSir Konnect's games (only with that link on), Steam's games, apps and Klutch's own
// profiles, then the ignored ones. Clicking one edits it; double-clicking Global syncs from Steam. Drag the right
// edge to resize.
Rectangle {
    property var mainWindow                 // the Main window; everything here reads and sets its state
    readonly property var win: mainWindow
    Layout.preferredWidth: win.sideWidth
    Layout.fillHeight: true
    color: Theme.panel
    // resize handle on the right edge
    MouseArea {
        anchors { top: parent.top; bottom: parent.bottom; right: parent.right; rightMargin: -3 }
        width: 7
        z: 10
        hoverEnabled: true
        cursorShape: Qt.SplitHCursor
        property real startX: 0
        property int startW: 0
        onPressed: mouse => { startX = mapToItem(null, mouse.x, 0).x; startW = win.sideWidth }
        onPositionChanged: mouse => {
            if (pressed)
                win.sideWidth = Math.max(150, Math.min(450, startW + mapToItem(null, mouse.x, 0).x - startX))
        }
        Rectangle { anchors { top: parent.top; bottom: parent.bottom; horizontalCenter: parent.horizontalCenter }
                    width: 2; color: Theme.accent; visible: parent.containsMouse || parent.pressed; opacity: 0.6 }
    }
    ColumnLayout {
        anchors { fill: parent; margins: 12 }
        spacing: 4
        // double-click Global: sync from Steam (library + every profile's extra-button layout)
        ProfileButton { entry: ({id: "", name: "Global", hasPreset: true}); current: win.profile; onPicked: id => win.profile = id
                        onDoubleClicked: { syncNote.text = backend.syncSteam(); syncNote.visible = true; syncTimer.restart() } }
        Text { id: syncNote; visible: false; Layout.fillWidth: true; wrapMode: Text.WordWrap
               color: Theme.steam; font.pixelSize: 11; horizontalAlignment: Text.AlignHCenter }
        Timer { id: syncTimer; interval: 4000; onTriggered: syncNote.visible = false }

        ScrollView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.topMargin: 10
            contentWidth: availableWidth
            clip: true
            ColumnLayout {
                width: parent.width
                spacing: 4

                // --- GameSir Konnect's games (hidden with the link off) ---
                Text { visible: backend.konnectEnabled
                       text: "KONNECT PROFILES"; color: Theme.faint; font.pixelSize: 11; font.letterSpacing: 1.5
                       Layout.bottomMargin: 4 }
                Repeater {
                    model: backend.konnectEnabled ? backend.games : []
                    delegate: ProfileButton { required property var modelData; entry: modelData; current: win.profile
                                              onPicked: id => win.profile = id }
                }
                Button {
                    visible: backend.konnectEnabled && win.profile !== "" && !win.profile.startsWith("p:")
                             && !(backend.allProfiles.find(g => g.id === win.profile) || {}).hasPreset
                    Layout.fillWidth: true
                    Layout.topMargin: 4
                    // the whole label always shows: it wraps onto a second line for long game names
                    contentItem: Text {
                        text: "Create preset for " + win.profileName
                        color: Theme.text; font.pixelSize: 13
                        wrapMode: Text.WordWrap
                        horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                    }
                    topPadding: 8; bottomPadding: 8; leftPadding: 8; rightPadding: 8
                    onClicked: backend.createPreset(win.profile)
                }

                // --- Games: from Steam's library (Settings > Defaults picks which); each switches on by
                //     itself while its window (started by Steam: "steam_app_<id>") has focus ---
                Text { text: "GAMES"; color: Theme.faint; font.pixelSize: 11; font.letterSpacing: 1.5
                       Layout.topMargin: backend.konnectEnabled ? 16 : 0; Layout.bottomMargin: 4 }
                Repeater {
                    model: backend.steamGames
                    // the selected entry gets its panel (Create preset, Move, Delete) right under it
                    delegate: ColumnLayout {
                        id: dlg
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 0
                        // its panel is open: a press anywhere outside this entry closes it (windowPressed)
                        readonly property bool open: win.panelFor === modelData.id
                        onOpenChanged: if (open) win.openArea = dlg
                        ProfileButton { entry: parent.modelData; current: win.profile; onPicked: id => { win.profile = id; win.panelFor = id } }
                        SteamEntryPanel { kind: "game"; current: win.profile
                                           visible: !!entry && entry.id === parent.modelData.id && dlg.open }
                    }
                }
                Text {
                    visible: backend.steamGames.length === 0
                    Layout.fillWidth: true; wrapMode: Text.WordWrap
                    text: "No games from Steam (add them to Steam, or change what's listed in Settings > Defaults)."
                    color: Theme.faint; font.pixelSize: 11
                }

                // --- Gamescope: Steam games whose launch options run gamescope-watcher (own session on tty8) ---
                Text { visible: backend.steamGamescope.length > 0
                       text: "GAMESCOPE"; color: Theme.faint; font.pixelSize: 11; font.letterSpacing: 1.5
                       Layout.topMargin: 16; Layout.bottomMargin: 4
                       ToolTip.visible: gsHover.hovered; ToolTip.text: "Launched with gamescope-watcher: the game runs in its own gamescope session (tty8)"
                       HoverHandler { id: gsHover } }
                Repeater {
                    model: backend.steamGamescope
                    delegate: ColumnLayout {
                        id: gdlg
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 0
                        readonly property bool open: win.panelFor === modelData.id
                        onOpenChanged: if (open) win.openArea = gdlg
                        ProfileButton { entry: parent.modelData; current: win.profile; onPicked: id => { win.profile = id; win.panelFor = id } }
                        SteamEntryPanel { kind: "game"; current: win.profile
                                           visible: !!entry && entry.id === parent.modelData.id && gdlg.open }
                    }
                }

                // --- Apps: Steam's tools/apps, then Klutch's own profiles (switched on by hand or by rules) ---
                RowLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: 16
                    Layout.bottomMargin: 4
                    spacing: 6
                    Text { text: "APPS"; color: Theme.text; font.pixelSize: 11; font.letterSpacing: 1.5 }
                    // + right next to the heading (not at the far edge)
                    ToolButton {
                        text: "+"; font.pixelSize: 16
                        implicitWidth: 26; implicitHeight: 22
                        ToolTip.visible: hovered; ToolTip.text: "New app profile"
                        onClicked: { newName.text = ""; newProfile.visible = true; newName.forceActiveFocus() }
                    }
                    Item { Layout.fillWidth: true }
                }
                Repeater {
                    model: backend.steamApps
                    // the selected entry gets its panel (Create preset, Move, Delete) right under it
                    delegate: ColumnLayout {
                        id: dlg
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 0
                        // its panel is open: a press anywhere outside this entry closes it (windowPressed)
                        readonly property bool open: win.panelFor === modelData.id
                        onOpenChanged: if (open) win.openArea = dlg
                        ProfileButton { entry: parent.modelData; current: win.profile; onPicked: id => { win.profile = id; win.panelFor = id } }
                        SteamEntryPanel { kind: "app"; current: win.profile
                                           visible: !!entry && entry.id === parent.modelData.id && dlg.open }
                    }
                }
                Repeater {
                    model: backend.profiles
                    // the selected profile gets its panel (Switch on, Rename, Delete) right under it
                    delegate: ColumnLayout {
                        id: dlg
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 0
                        // its panel is open: a press anywhere outside this entry closes it (windowPressed)
                        readonly property bool open: win.panelFor === modelData.id
                        onOpenChanged: if (open) win.openArea = dlg
                        ProfileButton { entry: parent.modelData; current: win.profile; onPicked: id => { win.profile = id; win.panelFor = id } }
                        OwnProfilePanel { current: win.profile; pid: parent.modelData.id
                                          visible: !!p && !newProfile.visible && dlg.open; onDeleted: win.profile = "" }
                    }
                }
                Text {
                    visible: backend.profiles.length === 0 && backend.steamApps.length === 0 && !newProfile.visible
                    Layout.fillWidth: true; wrapMode: Text.WordWrap
                    text: "None yet. + makes one you switch on by hand."
                    color: Theme.faint; font.pixelSize: 11
                }
                // naming a new profile
                ColumnLayout {
                    id: newProfile
                    visible: false
                    Layout.fillWidth: true
                    spacing: 4
                    TextField {
                        id: newName
                        Layout.fillWidth: true
                        placeholderText: "Profile name"
                        onAccepted: create()
                        Keys.onEscapePressed: newProfile.visible = false
                        function create() {
                            const id = backend.createProfile(text)
                            if (id) { newProfile.visible = false; win.profile = id }
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        Button { text: "Create"; enabled: newName.text.trim() !== ""; onClicked: newName.create()
                                 Layout.fillWidth: true; Layout.preferredWidth: 1; leftPadding: 4; rightPadding: 4 }
                        Button { text: "Cancel"; onClicked: newProfile.visible = false
                                 Layout.fillWidth: true; Layout.preferredWidth: 1; leftPadding: 4; rightPadding: 4 }
                    }
                }

                // --- Ignored: Steam entries the user put away (Ignore); Restore brings them back ---
                Text { visible: backend.steamIgnored.length > 0 || backend.profilesIgnored.length > 0
                       text: "IGNORED"; color: Theme.faint; font.pixelSize: 11; font.letterSpacing: 1.5
                       Layout.topMargin: 16; Layout.bottomMargin: 4 }
                Repeater {
                    model: backend.steamIgnored
                    delegate: ColumnLayout {
                        id: dlg
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 0
                        // its panel is open: a press anywhere outside this entry closes it (windowPressed)
                        readonly property bool open: win.panelFor === modelData.id
                        onOpenChanged: if (open) win.openArea = dlg
                        ProfileButton { entry: parent.modelData; current: win.profile; onPicked: id => { win.profile = id; win.panelFor = id }
                                        opacity: on ? 1 : 0.6 }
                        SteamEntryPanel { kind: "ignored"; current: win.profile
                                           visible: !!entry && entry.id === parent.modelData.id && dlg.open }
                    }
                }
                Repeater {
                    model: backend.profilesIgnored
                    delegate: ColumnLayout {
                        id: dlg
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 0
                        readonly property bool open: win.panelFor === modelData.id
                        onOpenChanged: if (open) win.openArea = dlg
                        ProfileButton { entry: parent.modelData; current: win.profile; onPicked: id => { win.profile = id; win.panelFor = id }
                                        opacity: on ? 1 : 0.6 }
                        OwnProfilePanel { current: win.profile; pid: parent.modelData.id; ignored: true
                                          visible: !!p && dlg.open; onDeleted: win.profile = "" }
                    }
                }
            }
        }
        Text {
            Layout.fillWidth: true; wrapMode: Text.WordWrap
            visible: backend.fileError !== ""
            text: backend.fileError; color: Theme.bad; font.pixelSize: 11
        }
    }
}
