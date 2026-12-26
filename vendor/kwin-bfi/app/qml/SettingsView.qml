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
                // 12-19: the most important timing setting. Too low = a frame now and then just misses its lit refresh,
                // the next one replaces it = a repeat + a skip = judder. 0 = automatic (steering)
                app: view.app; keys: ["lead_us"]
                title: "Frame timing headroom"
                description: view.n("lead_us") > 0
                    ? "Release frames this early. Too low = judder, higher = more delay" + (view.on("frame_sync") ? "" : ". Needs Frame sync (Frame Rate section)")
                    : "0 = KWin adjusts it while playing. A fixed value is usually smoother"
                QQC2.Slider {
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 11
                    from: 0; to: 14; stepSize: 0.5; snapMode: QQC2.Slider.SnapAlways
                    value: view.n("lead_us") / 1000
                    onMoved: { view.set("lead_us", Math.round(value * 1000)); value = Qt.binding(() => view.n("lead_us") / 1000) }
                }
                QQC2.Label {
                    text: view.n("lead_us") > 0 ? (view.n("lead_us") / 1000).toFixed(1) + " ms" : "Automatic"
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 6
                    horizontalAlignment: Text.AlignRight
                }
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
                    // 12-18 (user): "None" removed - an uncapped game can't be strobed (frames would never line up with the lit refreshes)
                    options: [{ text: "Automatic", value: "auto" }, { text: "Fixed", value: "1" }]
                    current: view.n("fps_cap") > 0 && view.v("fps_cap") !== "auto" ? "1" : "auto"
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
                id: boost
                readonly property string key: view.autoBrightness ? "panel_boost" : "brightness"
                readonly property real result: Math.min(backend.maxBrightness, view.autoBrightness ? view.autoLit * view.n("panel_boost") : view.n("brightness"))
                app: view.app; keys: view.autoBrightness ? ["panel_boost"] : []
                title: view.autoBrightness ? "Extra boost" : "Boost"
                // 12-18 (user): Mode row cut, brightness is always automatic (a hand-set fixed value still works from the file)
                description: view.autoBrightness ? "85% = calibrated, as bright as without BFI. Lower if BFI looks brighter, higher if darker"
                    : "1x = the game's own brightness in each lit refresh (set by hand in kwin-bfi.conf)"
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
                // 12-18 (user): gamma per game only, steps of 5 %. KWin: gamma below KDE's SDR white, per channel, before the curve
                visible: !view.global
                app: view.app; keys: ["gamma"]
                title: "Gamma"
                description: "100% = as the game sends it. Lower = brighter overall, darks lifted most. Black, white and highlights stay"
                NumberBox {
                    // 12-18 (user): shown as the gamma itself, 100% = 1.0 (default); lower = brighter shadows. KWin minimum 0.5 = 50%
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 5.5
                    from: 50; to: 100; stepSize: 5
                    value: Math.round((view.n("gamma") || 1) * 100)
                    textFromValue: (v, locale) => v + "%"
                    valueFromText: (text, locale) => { const x = parseInt(text.replace("+", "")); return isNaN(x) ? 100 : Math.round(x / 5) * 5 }
                    onValueModified: { view.set("gamma", view.num(value / 100, 2)); value = Qt.binding(() => Math.round((view.n("gamma") || 1) * 100)) }
                }
            }
            SettingRow {
                app: view.app; keys: ["dark_level"]
                visible: backend.darkLevelReady
                title: "Dark level"
                readonly property string floor: { backend.revision; return backend.calibratedFloor(view.app) }
                description: "Light kept in the dark refresh. Higher = less flicker, less sharp"
                    + (floor === "" ? "" : ". Changing it loads the colours measured at " + floor + "%")
                Choice {
                    // 12-22: only the two measured levels; another value set earlier stays in the list until 0 % or 5 % is picked
                    readonly property string level: view.num(view.n("dark_level"), 2)
                    options: [{ text: "0%", value: "0" }, { text: "5%", value: "0.05" }].concat(level === "0" || level === "0.05" ? [] : [{ text: Math.round(Number(level) * 100) + "% (not measured)", value: level }])
                    current: level
                    onChosen: value => view.set("dark_level", value)
                }
            }
            SettingRow {
                app: view.app; keys: ["method"]
                title: "Highlight method"
                description: view.v("method") === "mprt"
                    ? "Variable MPRT: bright spots keep their colour; light the screen can't show in the lit refresh goes into the dark one (a bit softer there only)"
                    : "BFI: the whole picture flashes"
                Choice {
                    options: [{ text: "BFI", value: "bfi" }, { text: "Variable MPRT", value: "mprt" }]
                    current: view.v("method") === "mprt" ? "mprt" : "bfi"
                    onChosen: value => view.set("method", value)
                }
            }
            SettingRow {
                // lit_curve: per-channel gains measured with the colorimeter (colorimeter/calib*.py), written to the file
                // by the calibration only; here just on/off
                // 12-18 (user): the 3D LUT (lut, lut_strength) is shown here in the text, not as its own control
                readonly property string lutName: view.v("lut").split("/").pop()
                readonly property bool loaded: view.v("lit_curve").split(/[,\/]/).some(x => Math.abs(parseFloat(x) - 1) > 0.001)
                app: view.app; keys: ["lit_curve_on"]
                title: "Colour correction"
                description: !loaded ? "No colorimeter calibration in kwin-bfi.conf yet"
                    : "Colorimeter-measured: colours match BFI off. "
                      + (lutName === "" || lutName === "identity.cube" ? "Colour table: none" : "Colour table: " + lutName.replace(".cube", "")
                         + (view.n("lut_strength") > 0 && view.n("lut_strength") < 1 ? " at " + Math.round(view.n("lut_strength") * 100) + "%" : ""))
                      + (view.v("method") === "mprt" ? ". Measured with plain BFI" : "")
                Choice {
                    options: [{ text: "Off", value: "0" }, { text: "On", value: "1" }]
                    current: view.on("lit_curve_on") ? "1" : "0"
                    onChosen: value => view.set("lit_curve_on", value)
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
                description: (exact > 0 ? "Exact up to " + Math.round(exact) + " nits, then compressed. " : "")
                    + "Left = more cloud detail, right = brighter"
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
                description: "Automatic = KDE's peak" + (kneeRow.peak > 0 ? " (" + Math.round(kneeRow.peak) + " nits)" : "")
                    + ". Set it only if the game's own peak is higher"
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
                    // 12-18 (user): frame sync does nothing useful with FIFO -> choosing FIFO also switches it off, and the row hides
                    onChosen: value => { view.set("present_mode", value); if (value === "fifo" && view.on("frame_sync")) view.set("frame_sync", 0) }
                }
            }
            SettingRow {
                visible: view.v("present_mode") !== "fifo"
                app: view.app; keys: ["frame_sync"]
                title: "Frame sync"
                description: "Times each game frame to be ready right before its lit refresh, for less delay"
                QQC2.Switch { checked: view.on("frame_sync"); onToggled: view.set("frame_sync", checked ? 1 : 0) }
            }
            Kirigami.InlineMessage {
                Layout.fillWidth: true
                Layout.margins: Kirigami.Units.smallSpacing
                visible: view.on("frame_sync") && !backend.frameSyncFixed && view.v("present_mode") !== "fifo"
                type: Kirigami.MessageType.Warning
                text: "Frame sync causes judder in the installed version. Leave it off until the fixed version is installed."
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
            SettingRow {
                // 12-19 late pick (drm_commit_thread.cpp bfiLatePick): a new frame whose corrected picture is almost done gets a
                // bounded extra wait instead of waiting a whole cycle. 2 = shadow: only logs how many it would have caught
                id: latePickRow
                app: view.app; keys: ["late_pick"]
                readonly property int mode: Math.round(view.n("late_pick"))
                title: "Late pick"
                description: mode === 1
                    ? "When a new frame's colour-corrected picture isn't quite done at the normal pick time, wait for it until the cutoff below instead of showing it a whole cycle later. Never shows an unfinished picture"
                    : mode === 2
                    ? "Test: nothing changes on screen, the statistics log counts how many late pictures it would have caught"
                    : "Off: a picture that isn't done at the normal pick time waits for the next lit refresh"
                Choice {
                    options: [{ text: "Off", value: "0" }, { text: "Test only", value: "2" }, { text: "On", value: "1" }]
                    current: String(latePickRow.mode)
                    onChosen: value => view.set("late_pick", value)
                }
            }
            SettingRow {
                visible: latePickRow.mode !== 0
                app: view.app; keys: ["late_pick_margin_us"]
                title: "Late pick cutoff"
                description: "The last moment before the lit refresh to still take the picture. Lower = catches more, too low = the display can miss the refresh (then it pauses itself for 30 s). Never below KWin's own minimum"
                QQC2.Slider {
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 11
                    from: 0.5; to: Math.max(1, view.n("lit_lead_us") / 1000 - 0.1); stepSize: 0.05; snapMode: QQC2.Slider.SnapAlways
                    value: view.n("late_pick_margin_us") / 1000
                    onMoved: { view.set("late_pick_margin_us", Math.round(value * 1000)); value = Qt.binding(() => view.n("late_pick_margin_us") / 1000) }
                }
                QQC2.Label {
                    text: (view.n("late_pick_margin_us") / 1000).toFixed(2) + " ms"
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 6
                    horizontalAlignment: Text.AlignRight
                }
            }
            SettingRow {
                // 12-19: frame warp (drm_bfi_warp.h): a lit refresh without a new game frame shows the last picture moved
                // ahead along the motion instead of the same picture again. 2 = make the pictures but never show them (cost test)
                id: warpRow
                app: view.app; keys: ["frame_warp"]
                readonly property int mode: Math.round(view.n("frame_warp"))
                title: "Fill missed frames (frame warp)"
                description: mode === 1
                    ? "When the game misses a lit refresh, show its last frame moved ahead along the motion instead of repeating it. Costs a little GPU time while it is active"
                    : mode === 2
                    ? "Test: the moved frames are made (GPU cost) but never shown. The statistics log shows how many would have been used"
                    : "Off: a missed lit refresh repeats the last frame"
                Choice {
                    options: [{ text: "Off", value: "0" }, { text: "Test only", value: "2" }, { text: "On", value: "1" }]
                    current: String(warpRow.mode)
                    onChosen: value => view.set("frame_warp", value)
                }
            }
            SettingRow {
                visible: warpRow.mode !== 0 && !view.on("warp_force")
                app: view.app; keys: ["warp_min_rate"]
                title: "Frame warp starts at"
                description: "Turns on when the game makes at least this share of the frame rate and frames go missing. Off again 5 % below it, or after 2 s without missing frames"
                QQC2.Slider {
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 11
                    from: 50; to: 95; stepSize: 1; snapMode: QQC2.Slider.SnapAlways
                    value: view.n("warp_min_rate")
                    onMoved: { view.set("warp_min_rate", Math.round(value)); value = Qt.binding(() => view.n("warp_min_rate")) }
                }
                QQC2.Label {
                    text: Math.round(view.n("warp_min_rate")) + " %" + (view.n("fps") > 0 ? " (" + view.num(view.n("fps") * view.n("warp_min_rate") / 100, 1) + " fps)" : "")
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 6
                    horizontalAlignment: Text.AlignRight
                }
            }
            SettingRow {
                visible: warpRow.mode !== 0
                app: view.app; keys: ["warp_ahead"]
                title: "Frame warp look-ahead"
                description: "How far the filled frame is moved, in game frames. 0.5 = halfway to where the next frame would be"
                QQC2.Slider {
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 11
                    from: 0.25; to: 1; stepSize: 0.05; snapMode: QQC2.Slider.SnapAlways
                    value: view.n("warp_ahead")
                    onMoved: { view.set("warp_ahead", view.num(value, 2)); value = Qt.binding(() => view.n("warp_ahead")) }
                }
                QQC2.Label {
                    text: view.n("warp_ahead").toFixed(2) + " frame"
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 6
                    horizontalAlignment: Text.AlignRight
                }
            }
            SettingRow {
                visible: warpRow.mode !== 0
                app: view.app; keys: ["warp_max_shift"]
                title: "Frame warp largest move"
                description: "The most any part of the picture may move, as a share of the screen width/height. Limits tearing-like errors on fast motion"
                QQC2.Slider {
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 11
                    from: 0; to: 10; stepSize: 0.5; snapMode: QQC2.Slider.SnapAlways
                    value: view.n("warp_max_shift") * 100
                    onMoved: { view.set("warp_max_shift", view.num(value / 100, 3)); value = Qt.binding(() => view.n("warp_max_shift") * 100) }
                }
                QQC2.Label {
                    text: view.num(view.n("warp_max_shift") * 100, 1) + " %"
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 6
                    horizontalAlignment: Text.AlignRight
                }
            }
            SettingRow {
                visible: warpRow.mode !== 0
                app: view.app; keys: ["warp_force"]
                title: "Frame warp always active (testing)"
                description: "Ignores the start rule: every missed lit refresh is filled, at any frame rate. Costs GPU time all the time"
                QQC2.Switch { checked: view.on("warp_force"); onToggled: view.set("warp_force", checked ? 1 : 0) }
            }
        }

        Group {
            title: "Screen Protection and Testing"
            SettingRow {
                app: view.app; keys: ["lcd_swap_s"]
                title: "Image retention protection"
                description: "Every so many seconds the lit refreshes move to the other LCD polarity, against a ghost image. 0 = off"
                NumberBox {
                    from: 0; to: 3600; stepSize: 5; editable: true
                    value: view.n("lcd_swap_s")
                    textFromValue: value => value === 0 ? "Off" : value + " s"
                    valueFromText: text => parseInt(text) || 0
                    onValueModified: { view.set("lcd_swap_s", value); value = Qt.binding(() => view.n("lcd_swap_s")) }
                }
            }
            SettingRow {
                // 12-19 LCD swap fade (drm_commit_thread.cpp bfiSwapStep, after BFI Presenter's Immediate saver)
                id: lcdModeRow
                visible: view.n("lcd_swap_s") > 0
                app: view.app; keys: ["lcd_swap_mode"]
                readonly property int mode: Math.round(view.n("lcd_swap_mode"))
                title: "How it moves"
                description: mode === 1
                    ? "Fade: BFI fades to a steady picture for a moment, moves there, and fades back. No dark flash; motion is a little softer for a fraction of a second. BFI method only (Variable MPRT and the split use the black refresh)"
                    : "Black refresh: one extra black refresh. Quick, but visible as a short dark flash"
                Choice {
                    options: [{ text: "Black refresh", value: "0" }, { text: "Fade", value: "1" }]
                    current: String(lcdModeRow.mode)
                    onChosen: value => view.set("lcd_swap_mode", value)
                }
            }
            SettingRow {
                visible: view.n("lcd_swap_s") > 0 && lcdModeRow.mode === 1
                app: view.app; keys: ["lcd_swap_fade_ms"]
                title: "Fade length"
                description: "Each half of the fade (out, then back). Longer = gentler but softer for longer, shorter = quicker but easier to notice"
                QQC2.Slider {
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 11
                    from: 40; to: 400; stepSize: 10; snapMode: QQC2.Slider.SnapAlways
                    value: view.n("lcd_swap_fade_ms")
                    onMoved: { view.set("lcd_swap_fade_ms", Math.round(value)); value = Qt.binding(() => view.n("lcd_swap_fade_ms")) }
                }
                QQC2.Label {
                    text: Math.round(view.n("lcd_swap_fade_ms")) + " ms"
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 6
                    horizontalAlignment: Text.AlignRight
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
