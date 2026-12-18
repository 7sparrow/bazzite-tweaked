import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

QQC2.ScrollView {
    id: view
    property string app         // "" = global
    property string gameName
    readonly property bool global: app === ""
    contentWidth: availableWidth
    QQC2.ScrollBar.horizontal.policy: QQC2.ScrollBar.AlwaysOff

    // strobe rate changes in Custom mode switch the display mode (black for a moment), so they wait here until
    // "Apply changes" unless backend.autoApply. key -> new value, or null = back to the global setting
    property var staged: ({})
    readonly property bool hasStaged: Object.keys(staged).length > 0
    readonly property var stagedKeys: ["fps", "multiplier"]
    onAppChanged: staged = {}

    function saved(key) { return backend.revision >= 0 ? backend.value(app, key) : "" }
    function v(key) {
        if (key in staged)
            return staged[key] !== null ? staged[key] : (backend.revision >= 0 ? backend.value("", key) : "")
        return saved(key)
    }
    function n(key) { const x = parseFloat(v(key)); return isNaN(x) ? 0 : x }
    function on(key) { return n(key) !== 0 }
    function num0(text) { const x = parseFloat(text); return isNaN(x) ? 0 : x }
    // value null = use the global setting again
    function stage(key, value) {
        const next = Object.assign({}, staged)
        const own = backend.isOwn(app, key)
        if (value === null ? !own : (own && String(value) === saved(key)))
            delete next[key]   // the same as what KWin has already
        else
            next[key] = value === null ? null : String(value)
        staged = next
    }
    // only while a game that these settings reach is running: otherwise nothing goes black, just save it
    readonly property bool gameRunning: {
        const running = backend.status.running ?? []
        return global ? running.length > 0 : running.includes(app)
    }
    onGameRunningChanged: if (!gameRunning) applyStaged()
    function needsApply(key, value) {
        if (backend.autoApply || !gameRunning || !stagedKeys.includes(key))
            return false
        const fpsNow = num0(saved("fps"))
        const fpsNext = key === "fps" ? (value === null ? num0(backend.value("", "fps")) : num0(value)) : n("fps")
        return fpsNow > 0 || fpsNext > 0 || ("fps" in staged)
    }
    function set(key, value) {
        if (needsApply(key, value))
            stage(key, value)
        else
            backend.set(app, key, String(value))
    }
    function reset(key) {
        if (needsApply(key, null))
            stage(key, null)
        else
            backend.reset(app, key)
    }
    function applyStaged() {
        for (const key in staged)
            staged[key] === null ? backend.reset(app, key) : backend.set(app, key, staged[key])
        staged = {}
    }
    function discardStaged() { staged = {} }
    Connections {
        target: backend
        function onAutoApplyChanged() { if (backend.autoApply) view.applyStaged() }
    }
    function num(x, digits) { return String(parseFloat(x.toFixed(digits))) }

    readonly property var screen: {
        const name = v("output"), all = backend.screens
        return all.find(s => s.name === name) ?? all.find(s => s.enabled) ?? { name: "", hz: 0, maxHz: 0 }
    }
    readonly property int multiplier: Math.max(2, Math.min(4, n("multiplier")))
    readonly property real strobe: n("fps") > 0 ? n("fps") * multiplier : n("strobe_hz") > 0 ? n("strobe_hz") : screen.hz
    // the frame rate cap can't usefully be above one frame per lit refresh
    readonly property int capMax: Math.floor(strobe / multiplier + 0.01)
    readonly property bool capOver: !hasStaged && capMax >= 10 && n("fps") <= 0 && n("fps_cap") > capMax
    onCapOverChanged: if (capOver) Qt.callLater(fixCap)
    Component.onCompleted: if (capOver) Qt.callLater(fixCap)
    function fixCap() { if (capOver) set("fps_cap", capMax) }
    readonly property bool tooFast: screen.maxHz > 0 && strobe > screen.maxHz + 0.5
    // KWin refuses a BFI mode below the screen's EDID range and stays at the desktop's rate
    // one of the screen's own modes (EDID): kwin-bfi uses it as it is, even below the range
    function ownMode(hz) { return (screen.modesHz ?? []).some(m => Math.abs(m - hz) <= hz * 0.001) }
    function fits(hz) { return ownMode(hz) || (hz >= (screen.minHz ?? 0) - 0.5 && (screen.maxHz <= 0 || hz <= screen.maxHz + 0.5)) }
    readonly property bool tooSlow: (screen.minHz ?? 0) > 0 && strobe > 0 && strobe < screen.minHz - 0.5 && !ownMode(strobe)
    // the lowest multiplier that puts this frame rate inside the screen's range or on one of its modes, 0 = none
    function fitMultiplier(fps) {
        for (let m = 2; m <= 4; m++)
            if (fits(fps * m))
                return m
        return 0
    }
    function smoothHint(fps) {
        const m = fitMultiplier(fps)
        return m === 0 ? "no multiplier fits " + fps + " fps on this screen"
            : "strobe rate Custom " + num(fps * m, 1) + " Hz" + (m !== multiplier ? " at " + m + "x" : "") + " (" + fps + " fps)"
    }
    // "84 fps × 2 = 168 Hz": in its own row only with a warning, else on the line of the cap (or multiplier) row
    readonly property bool resultCapBelow: n("fps") <= 0 && n("fps_cap") > 0 && n("fps_cap") < capMax - 0.5
    readonly property string resultWarning: tooFast ? "Too fast: " + (screen.name || "the screen") + " can do " + Math.round(screen.maxHz) + " Hz at most. Lower the frame rate or the multiplier"
        : tooSlow ? "Too slow: " + (screen.name || "the screen") + " needs at least " + Math.round(screen.minHz) + " Hz" + ((screen.modesHz ?? []).some(m => m < screen.minHz - 0.5) ? " (or " + screen.modesHz.filter(m => m < screen.minHz - 0.5).map(m => Math.round(m)).join("/") + ")" : "") + ", so it stays at " + Math.round(screen.hz) + " Hz. Try: " + smoothHint(Math.round(strobe / multiplier))
        : n("fps") > 0 && strobe < (screen.minHz ?? 0) - 0.5 ? "Your monitor on " + (screen.name || "this output") + " has this mode"
        : screen.hz > 0 && strobe > screen.hz + 0.5 ? "Above the screen's current " + Math.round(screen.hz) + " Hz. A faster mode is used, which may have 8 bit colour" : ""
    // 0 = cap row, 1 = multiplier row, 2 = its own Result row
    readonly property int resultPlace: resultWarning !== "" ? 2 : n("fps") <= 0 ? 0 : 1
    component ResultLabel: QQC2.Label {
        text: view.resultCapBelow ? view.n("fps_cap") + " fps game, " + view.capMax + " lit × " + view.multiplier + " = " + view.num(view.strobe, 1) + " Hz"
            : view.num(view.strobe / view.multiplier, 1) + " fps × " + view.multiplier + " = " + view.num(view.strobe, 1) + " Hz"
        font.bold: true
        rightPadding: Kirigami.Units.largeSpacing
        color: view.tooFast || view.tooSlow ? Kirigami.Theme.negativeTextColor : view.resultCapBelow ? Kirigami.Theme.neutralTextColor : Kirigami.Theme.textColor
    }
    readonly property bool autoBrightness: v("brightness") === "auto"
    // brightness of the lit refreshes that keeps the average, see darkLight in drm_bfi.cpp
    readonly property real autoLit: multiplier - (multiplier - 1) * (backend.darkLevelReady ? n("dark_level") : 0)

    ColumnLayout {
        width: view.availableWidth
        spacing: Kirigami.Units.smallSpacing

        Group {
            title: view.global ? "Global Settings" : view.gameName
            SettingRow {
                id: enabledRow
                app: view.app; keys: ["enabled"]
                title: "Black frame insertion"
                // the global switch is the master: off = no BFI for any game, on = each game's own switch decides
                readonly property bool globalOn: backend.revision >= 0 && parseFloat(backend.value("", "enabled")) > 0
                readonly property bool ownOn: backend.revision >= 0 && (!backend.isOwn(view.app, "enabled") || view.on("enabled"))
                description: view.global ? "Master switch for every game. Off: no BFI anywhere. On: each game's own switch decides"
                    : !globalOn ? "Global BFI is off, so this game gets none either. Its own switch is kept for when global is on"
                    : "Off: nothing of kwin-bfi applies to this game (no black frames, no frame rate cap, its own present mode)"
                QQC2.Switch { checked: view.global ? view.on("enabled") : enabledRow.ownOn; onToggled: view.set("enabled", checked ? 1 : 0) }
            }
            SettingRow {
                visible: view.global
                title: "Screen"
                description: "The only screen that BFI is used on"
                Choice {
                    options: {
                        const list = [{ text: "Any screen", value: "" }].concat(backend.screens.map(s => ({ text: s.name + (s.enabled ? "" : " (off)"), value: s.name })))
                        const now = view.v("output")
                        return list.some(o => o.value === now) ? list : list.concat([{ text: now + (backend.screens.length > 0 ? " (not connected)" : ""), value: now }])
                    }
                    current: view.v("output")
                    onChosen: value => view.set("output", value)
                }
            }
            SettingRow {
                visible: !view.global
                title: "Steam launch option"
                description: "Not needed: BFI finds the games in this list by itself (Steam and non-Steam). Only for a game started outside Steam, at the end of its command"
                QQC2.Button {
                    text: "kwin-bfi %command%"
                    icon.name: "edit-copy-symbolic"
                    onClicked: { backend.copy("kwin-bfi %command%"); window.showPassiveNotification("Copied") }
                }
            }
        }

        Group {
            title: "Frame Rate"
            SettingRow {
                title: "Automatically apply changes"
                description: "While a game is running: strobe rate and multiplier changes in Custom mode are used right away, without asking"
                QQC2.CheckBox {
                    checked: backend.autoApply
                    onToggled: backend.autoApply = checked
                }
            }
            SettingRow {
                app: view.app; keys: ["fps"]
                customUndo: true
                onUndoRequested: view.reset("fps")
                title: "Strobe rate"
                description: view.n("fps") > 0
                    ? "Refreshes per second, lit and black. The game runs at " + view.num(view.n("fps"), 1) + " fps (÷ " + view.multiplier + "). The screen goes black for a moment when it changes"
                    : "Refreshes per second, lit and black. Custom sets the screen to exactly that rate; it goes black for a moment when it changes"
                // in Hz, in steps of the multiplier, so the game always gets a whole number of frames per second
                NumberBox {
                    id: fpsBox
                    visible: view.n("fps") > 0
                    stepSize: view.multiplier
                    from: 20 * view.multiplier
                    to: Math.max(from, view.screen.maxHz > 0 ? Math.floor(view.screen.maxHz / view.multiplier + 0.01) * view.multiplier : 250 * view.multiplier)
                    editable: true
                    value: Math.round(view.n("fps") * view.multiplier)
                    onValueModified: { view.set("fps", Math.max(20, Math.round(value / view.multiplier))); value = Qt.binding(() => Math.round(view.n("fps") * view.multiplier)) }
                }
                Choice {
                    options: [{ text: "Match KDE", value: "0" }, { text: "Custom", value: "1" }]
                    current: view.n("fps") > 0 ? "1" : "0"
                    onChosen: value => view.set("fps", value === "0" ? 0 : Math.max(20, Math.floor(view.strobe / view.multiplier + 0.01)))
                }
            }
            SettingRow {
                app: view.app; keys: ["multiplier"]
                customUndo: true
                onUndoRequested: view.reset("multiplier")
                title: "Multiplier"
                description: "Refreshes per game frame: one lit, the others black. Higher is sharper, but darker"
                ResultLabel { visible: view.resultPlace === 1 }
                Choice {
                    options: [{ text: "2x  (1 black)", value: "2" }, { text: "3x  (2 black)", value: "3" }, { text: "4x  (3 black)", value: "4" }]
                    current: String(view.multiplier)
                    // with a Custom strobe rate the rate stays and the game's frame rate follows
                    onChosen: value => {
                        if (view.n("fps") > 0)
                            view.set("fps", Math.max(20, Math.round(view.strobe / Number(value))))
                        view.set("multiplier", value)
                    }
                }
            }
            SettingRow {
                visible: view.hasStaged
                title: "Apply changes?"
                description: "The screen goes black for a moment when the new refresh rate is set"
                QQC2.Button {
                    text: "Yes"
                    icon.name: "dialog-ok-apply-symbolic"
                    onClicked: view.applyStaged()
                }
                QQC2.Button {
                    text: "No"
                    icon.name: "dialog-cancel-symbolic"
                    onClicked: view.discardStaged()
                }
            }
            SettingRow {
                app: view.app; keys: ["fps_cap"]
                visible: view.n("fps") <= 0
                title: "Frame rate cap"
                description: view.n("fps_cap") > 0 && view.capMax >= 10
                    ? "Best at " + view.capMax + " fps here: one frame per lit refresh (" + view.num(view.strobe, 1) + " Hz ÷ " + view.multiplier + "). Lower repeats frames"
                    : "Automatic keeps the game at one frame per lit refresh" + (view.capMax >= 10 ? " (" + view.capMax + " fps here)" : "")
                ResultLabel { visible: view.resultPlace === 0 }
                NumberBox {
                    visible: view.n("fps_cap") > 0
                    from: 10; to: Math.max(from, view.capMax >= 10 ? view.capMax : 500); editable: true
                    value: view.n("fps_cap")
                    onValueModified: { view.set("fps_cap", value); value = Qt.binding(() => view.n("fps_cap")) }
                }
                Choice {
                    options: [{ text: "Automatic", value: "auto" }, { text: "None", value: "0" }, { text: "Fixed", value: "1" }]
                    current: view.v("fps_cap") === "auto" ? "auto" : view.n("fps_cap") > 0 ? "1" : "0"
                    onChosen: value => view.set("fps_cap", value === "1" ? Math.max(10, Math.floor(view.strobe / view.multiplier + 0.01)) : value)
                }
            }
            SettingRow {
                id: resultRow
                // a frame rate cap below one frame per lit refresh: the lit refreshes repeat game frames
                readonly property bool capBelow: view.resultCapBelow
                visible: view.resultPlace === 2
                title: "Result"
                description: view.resultWarning
                ResultLabel {}
            }
            Kirigami.InlineMessage {
                id: mismatch
                // the game's frames and the lit refreshes don't match: frames get shown 2 or 3 times
                readonly property int fps: view.n("fps_cap")
                readonly property int fit: view.fitMultiplier(fps)
                visible: resultRow.capBelow
                type: Kirigami.MessageType.Warning
                Layout.fillWidth: true
                Layout.leftMargin: Kirigami.Units.largeSpacing
                Layout.rightMargin: Kirigami.Units.largeSpacing
                Layout.bottomMargin: Kirigami.Units.smallSpacing
                text: "Strobe and game don't match: " + fps + " fps on " + view.capMax + " lit refreshes shows frames twice or more (judder)." + (fit > 0 ? "" : " No multiplier fits " + fps + " fps on this screen")
                actions: [
                    Kirigami.Action {
                        enabled: mismatch.fit > 0
                        displayHint: Kirigami.DisplayHint.KeepVisible
                        text: "Custom " + view.num(mismatch.fps * Math.max(2, mismatch.fit), 1) + " Hz" + (mismatch.fit !== view.multiplier ? " at " + mismatch.fit + "x" : "") + " (" + mismatch.fps + " fps)"
                        icon.name: "dialog-ok-apply-symbolic"
                        onTriggered: {
                            const fps = view.n("fps_cap"), m = view.fitMultiplier(fps)
                            if (m !== view.multiplier)
                                view.set("multiplier", m)
                            view.set("fps", fps)
                        }
                    }
                ]
            }
        }

        Group {
            title: "Brightness"
            SettingRow {
                app: view.app; keys: ["brightness"]
                title: "Mode"
                description: view.autoBrightness ? (view.v("method") === "mprt" ? "Follows the multiplier and dark level; highlights go into the dark refresh (Highlight method)" : "Follows the multiplier and compresses bright highlights smoothly") : "Exactly this boost. Highlights above the screen's peak are cut off"
                Choice {
                    options: [{ text: "Automatic", value: "auto" }, { text: "Fixed", value: "fixed" }]
                    current: view.autoBrightness ? "auto" : "fixed"
                    onChosen: value => view.set("brightness", value === "auto" ? "auto" : view.num(Math.min(backend.maxBrightness, view.autoLit * view.n("panel_boost")), 2))
                }
            }
            SettingRow {
                id: boost
                readonly property string key: view.autoBrightness ? "panel_boost" : "brightness"
                readonly property real result: Math.min(backend.maxBrightness, view.autoBrightness ? view.autoLit * view.n("panel_boost") : view.n("brightness"))
                app: view.app; keys: view.autoBrightness ? ["panel_boost"] : []
                title: view.autoBrightness ? "Extra boost" : "Boost"
                description: view.autoBrightness ? "If the picture still looks darker than without BFI" : "1x = the game's own brightness in each lit refresh"
                QQC2.Slider {
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 11
                    from: 0.5
                    to: view.autoBrightness ? 2 : backend.maxBrightness
                    stepSize: 0.05
                    snapMode: QQC2.Slider.SnapAlways
                    value: view.n(boost.key)
                    onMoved: { view.set(boost.key, view.num(value, 2)); value = Qt.binding(() => view.n(boost.key)) }
                }
                QQC2.Label {
                    text: view.autoBrightness ? Math.round(view.n("panel_boost") * 100) + "%  (" + boost.result.toFixed(2) + "x)" : boost.result.toFixed(2) + "x"
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 6
                    horizontalAlignment: Text.AlignRight
                }
            }
            SettingRow {
                app: view.app; keys: ["dark_level"]
                visible: backend.darkLevelReady
                title: "Dark level"
                description: "What the dark refreshes keep of the game's own brightness. Higher = less flicker and dark green tint, but less sharp in motion. 0% = black"
                QQC2.Slider {
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 11
                    from: 0; to: 1; stepSize: 0.05
                    snapMode: QQC2.Slider.SnapAlways
                    value: view.n("dark_level")
                    onMoved: { view.set("dark_level", view.num(value, 2)); value = Qt.binding(() => view.n("dark_level")) }
                }
                QQC2.Label { text: Math.round(view.n("dark_level") * 100) + "%"; Layout.preferredWidth: Kirigami.Units.gridUnit * 6; horizontalAlignment: Text.AlignRight }
            }
            SettingRow {
                app: view.app; keys: ["method"]
                title: "Highlight method"
                description: view.v("method") === "mprt"
                    ? "Variable MPRT: bright spots keep their colour; light the screen can't show in the lit refresh goes into the dark one (a bit softer there only)"
                    : "BFI: everything flashes; spots above the peak are compressed or cut off (below)"
                Choice {
                    options: [{ text: "BFI", value: "bfi" }, { text: "Variable MPRT", value: "mprt" }]
                    current: view.v("method") === "mprt" ? "mprt" : "bfi"
                    onChosen: value => view.set("method", value)
                }
            }
            SettingRow {
                // lit_curve: per-channel gains measured with the colorimeter (colorimeter/calib*.py), written to the file
                // by the calibration only; here just on/off
                readonly property bool loaded: view.v("lit_curve").split(/[,\/]/).some(x => Math.abs(parseFloat(x) - 1) > 0.001)
                app: view.app; keys: ["lit_curve_on"]
                title: "Colour correction"
                description: !loaded ? "No colorimeter calibration in kwin-bfi.conf yet"
                    : view.v("method") === "mprt" ? "Colorimeter-calibrated curve, applied before MPRT's lit/dark split (needs the KWin build from 12-17; calibrated with plain BFI)"
                    : "Colorimeter-calibrated curve: dark and mid tones with BFI get the brightness and colour of the picture without it (calibrated at dark level 0)"
                Choice {
                    options: [{ text: "Off", value: "0" }, { text: "On", value: "1" }]
                    current: view.on("lit_curve_on") ? "1" : "0"
                    onChosen: value => view.set("lit_curve_on", value)
                }
            }
            SettingRow {
                // R/G/B trim: scales one channel of this game's colour curve (all levels), live. Steps of ~1.7 % (KWin's resolution)
                id: trimRow
                readonly property var steps: backend.revision >= 0 ? backend.trimSteps(view.app) : [0, 0, 0]
                visible: !view.global
                enabled: view.on("lit_curve_on")
                app: view.app; keys: ["rgb_trim"]
                customUndo: true
                onUndoRequested: backend.resetTrim(view.app)
                title: "Colour trim (R / G / B)"
                description: !view.on("lit_curve_on") ? "Needs Colour correction on"
                    : "More or less red, green or blue on top of the calibration, at every brightness. Live, steps of 1.7 %"
                Repeater {
                    model: [{ name: "R", color: "#e5534b" }, { name: "G", color: "#57ab5a" }, { name: "B", color: "#539bf5" }]
                    delegate: RowLayout {
                        required property var modelData
                        required property int index
                        spacing: Kirigami.Units.smallSpacing
                        QQC2.Label { text: modelData.name; color: modelData.color; font.bold: true }
                        NumberBox {
                            Layout.preferredWidth: Kirigami.Units.gridUnit * 5.5
                            from: -20; to: 20; stepSize: 1
                            value: trimRow.steps[index]
                            textFromValue: (v, locale) => {
                                const pct = Math.round((Math.pow(2, v / 40) - 1) * 1000) / 10
                                return (pct > 0 ? "+" : "") + pct.toFixed(1) + "%"
                            }
                            valueFromText: (text, locale) => {
                                const pct = parseFloat(text.replace("%", "").replace("+", ""))
                                return isNaN(pct) ? 0 : Math.round(40 * Math.log2(1 + pct / 100))
                            }
                            onValueModified: { backend.setTrimSteps(view.app, index, value); value = Qt.binding(() => trimRow.steps[index]) }
                        }
                    }
                }
            }
            SettingRow {
                app: view.app; keys: ["mprt_peak"]
                visible: view.v("method") === "mprt"
                title: "Peak of one refresh"
                description: "Lower = more of the bright light moves into the dark refresh (brighter highlights, softer there). 0 = the peak set in KDE"
                NumberBox {
                    from: 0; to: 4000; stepSize: 50
                    value: view.n("mprt_peak")
                    onValueModified: { view.set("mprt_peak", value); value = Qt.binding(() => view.n("mprt_peak")) }
                }
                QQC2.Label { text: view.n("mprt_peak") > 0 ? "nits" : "KDE's peak"; Layout.preferredWidth: Kirigami.Units.gridUnit * 6; horizontalAlignment: Text.AlignRight }
            }
            SettingRow {
                app: view.app; keys: ["mprt_smooth"]
                visible: view.v("method") === "mprt"
                title: "Highlight smoothing"
                description: "Spreads the move into the dark refresh over nearby pixels, so grainy bright areas don't sparkle. 0 = per pixel"
                QQC2.Slider {
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 11
                    from: 0; to: 4; stepSize: 1
                    snapMode: QQC2.Slider.SnapAlways
                    value: view.n("mprt_smooth")
                    onMoved: { view.set("mprt_smooth", String(Math.round(value))); value = Qt.binding(() => view.n("mprt_smooth")) }
                }
                QQC2.Label { text: view.n("mprt_smooth") > 0 ? String(view.n("mprt_smooth")) : "Off"; Layout.preferredWidth: Kirigami.Units.gridUnit * 6; horizontalAlignment: Text.AlignRight }
            }
            SettingRow {
                // highlights (12-17): compressed in the lit picture, one factor for R/G/B, nothing clipped; live
                app: view.app; keys: ["highlights"]
                visible: view.v("method") !== "mprt"
                title: "Bright highlights"
                description: view.v("highlights") === "clip"
                    ? "Old way: each colour is rounded off near the peak by itself, the brightest parts go flat and can change colour"
                    : "What doesn't fit in the lit refresh is squeezed into the room left, keeping clouds, edges and colours. Darker parts stay exactly as they are"
                Choice {
                    options: [{ text: "Keep detail", value: "compress" }, { text: "Old roll-off", value: "clip" }]
                    current: view.v("highlights") === "clip" ? "clip" : "compress"
                    onChosen: value => view.set("highlights", value)
                }
            }
            SettingRow {
                id: kneeRow
                app: view.app; keys: ["highlight_knee"]
                visible: view.v("method") !== "mprt" && view.v("highlights") !== "clip"
                // panel nits without BFI up to which nothing changes: knee x peak / (boost x the curve's top gain)
                readonly property real peak: view.screen.peak > 0 ? view.screen.peak : 0
                readonly property real topGain: {
                    if (!view.on("lit_curve_on"))
                        return 1
                    const ch = view.v("lit_curve").split("/").map(c => c.split(",").map(parseFloat))
                    return Math.max(...ch.map(c => c[c.length - 1] || 1))
                }
                readonly property real litBoost: Math.min(backend.maxBrightness, view.autoBrightness ? view.autoLit * view.n("panel_boost") : view.n("brightness"))
                readonly property real exact: peak > 0 && litBoost > 1 ? view.n("highlight_knee") * peak / (litBoost * topGain) : 0
                title: "Highlight detail vs brightness"
                description: (exact > 0 ? "Exactly as without BFI up to about " + Math.round(exact) + " nits, brighter parts are compressed. " : "")
                    + "Left: compression starts earlier, more detail in clouds and around white objects. Right: brighter, less detail"
                QQC2.Slider {
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 11
                    from: 0.3; to: 0.95; stepSize: 0.05
                    snapMode: QQC2.Slider.SnapAlways
                    value: view.n("highlight_knee")
                    onMoved: { view.set("highlight_knee", view.num(value, 2)); value = Qt.binding(() => view.n("highlight_knee")) }
                }
                QQC2.Label { text: Math.round(view.n("highlight_knee") * 100) + "%"; Layout.preferredWidth: Kirigami.Units.gridUnit * 6; horizontalAlignment: Text.AlignRight }
            }
            SettingRow {
                app: view.app; keys: ["highlight_source"]
                visible: view.v("method") !== "mprt" && view.v("highlights") !== "clip"
                title: "Game's brightest highlight"
                description: "The most the game sends. Automatic = the peak set in KDE" + (kneeRow.peak > 0 ? " (" + Math.round(kneeRow.peak) + " nits)" : "")
                    + ", which games normally use. Set it if the game has its own peak setting higher than that"
                NumberBox {
                    visible: view.n("highlight_source") > 0
                    from: 100; to: 10000; stepSize: 50
                    value: view.n("highlight_source")
                    onValueModified: { view.set("highlight_source", value); value = Qt.binding(() => view.n("highlight_source")) }
                }
                Choice {
                    options: [{ text: "Automatic", value: "0" }, { text: "Set", value: "1" }]
                    current: view.n("highlight_source") > 0 ? "1" : "0"
                    onChosen: value => view.set("highlight_source", value === "1" ? String(Math.round(kneeRow.peak > 0 ? kneeRow.peak : 1000)) : "0")
                }
            }
            SettingRow {
                app: view.app; keys: ["smooth_highlights"]
                visible: view.v("method") !== "mprt" && view.v("highlights") === "clip"
                title: "Highlights above the peak"
                description: "What happens to spots that the boost makes brighter than the screen can show"
                Choice {
                    options: [{ text: "Follow the mode", value: "auto" }, { text: "Compress", value: "1" }, { text: "Cut off", value: "0" }]
                    current: view.v("smooth_highlights")
                    onChosen: value => view.set("smooth_highlights", value)
                }
            }
        }

        Group {
            title: "Timing"
            SettingRow {
                app: view.app; keys: ["present_mode"]
                title: "Present mode"
                description: "Mailbox has less delay. FIFO lets the game wait for the screen. Applies at the next game start"
                Choice {
                    options: [{ text: "Mailbox", value: "mailbox" }, { text: "FIFO (V-Sync)", value: "fifo" }]
                    current: view.v("present_mode")
                    onChosen: value => view.set("present_mode", value)
                }
            }
            SettingRow {
                app: view.app; keys: ["frame_sync"]
                title: "Frame sync"
                description: "Times each game frame to be ready right before its lit refresh, for less delay"
                QQC2.Switch { checked: view.on("frame_sync"); onToggled: view.set("frame_sync", checked ? 1 : 0) }
            }
            Kirigami.InlineMessage {
                Layout.fillWidth: true
                Layout.margins: Kirigami.Units.smallSpacing
                visible: view.on("frame_sync") && (!backend.frameSyncFixed || view.v("present_mode") === "fifo")
                type: Kirigami.MessageType.Warning
                text: !backend.frameSyncFixed ? "Frame sync causes judder in the installed version. Leave it off until the fixed version is installed."
                    : "Frame sync is meant for Mailbox. With FIFO, leave it off."
            }
            SettingRow {
                app: view.app; keys: ["lit_lead_us"]
                title: "Safety margin"
                description: "How long before the refresh the newest frame is picked. Lower = less latency, higher = safer"
                QQC2.Slider {
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 11
                    from: 1; to: 6; stepSize: 0.1; snapMode: QQC2.Slider.SnapAlways
                    value: view.n("lit_lead_us") / 1000
                    onMoved: { view.set("lit_lead_us", Math.round(value * 1000)); value = Qt.binding(() => view.n("lit_lead_us") / 1000) }
                }
                QQC2.Label {
                    text: (view.n("lit_lead_us") / 1000).toFixed(1) + " ms"
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 6
                    horizontalAlignment: Text.AlignRight
                }
            }
        }

        Group {
            title: "Screen Protection and Testing"
            SettingRow {
                app: view.app; keys: ["lcd_swap_s"]
                title: "Image retention protection"
                description: "One extra black refresh every so many seconds. You may see it as a short dark flash. 0 = off"
                NumberBox {
                    from: 0; to: 3600; stepSize: 5; editable: true
                    value: view.n("lcd_swap_s")
                    textFromValue: value => value === 0 ? "Off" : value + " s"
                    valueFromText: text => parseInt(text) || 0
                    onValueModified: { view.set("lcd_swap_s", value); value = Qt.binding(() => view.n("lcd_swap_s")) }
                }
            }
            SettingRow {
                app: view.app; keys: ["split"]
                title: "Split screen comparison"
                description: "Left side without BFI, right side with it. Costs some GPU time"
                QQC2.Switch { checked: view.on("split"); onToggled: view.set("split", checked ? 1 : 0) }
            }
            SettingRow {
                app: view.app; keys: ["split_pos"]
                visible: view.on("split")
                title: "Split position"
                QQC2.Slider {
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 11
                    from: 5; to: 95; stepSize: 1
                    value: view.n("split_pos")
                    onMoved: { view.set("split_pos", Math.round(value)); value = Qt.binding(() => view.n("split_pos")) }
                }
                QQC2.Label { text: Math.round(view.n("split_pos")) + "%"; Layout.preferredWidth: Kirigami.Units.gridUnit * 6; horizontalAlignment: Text.AlignRight }
            }
            SettingRow {
                visible: view.global
                title: "Statistics log"
                description: "Written every 5 seconds while a game runs. The status line in this window needs it"
                QQC2.Switch { checked: view.on("log"); onToggled: view.set("log", checked ? 1 : 0) }
            }
        }
        Item { implicitHeight: Kirigami.Units.smallSpacing }
    }
}
