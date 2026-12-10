// Keeps Steam Big Picture, and games started while it is open, on one display, makes that display
// the primary one (contents/code/primary.sh) so games pick it as their main monitor, routes
// audio to its speakers (contents/code/audio.sh) and powers the other displays off
// (contents/code/sleep.sh) while Big Picture is open. Keyboard/mouse switches to the desk display: everything
// on the TV, Big Picture included (kept open: Steam only gives the game the controller and the overlay while it's
// open) moves there and the TV is disabled (KWin moves anything left over). If the TV is disabled
// in Display Settings, it is enabled for Big Picture (contents/code/tv.sh) and disabled again after.
// When Big Picture closes, Steam's windows are sent back from the TV to the other display.
// Steam's "Sign in to Steam" window (shown black for a moment at every start while it logs in by
// itself) is minimised as it appears; if Steam ever really needs the password it's in the taskbar.
// Steam's new windows start invisible (opacity 0) for a moment, until their title says what they are,
// so the login window never flashes. Steam's "Special Offers" ad window is closed before it's ever shown.
import QtQuick
import org.kde.kwin
import org.kde.plasma.plasma5support as P5

Item {
    id: root
    readonly property string targetOutput: "HDMI-A-1"
    readonly property string bpTitle: "Steam Big Picture Mode"  // Steam's SP_WindowTitle_BigPicture (English)
    readonly property int maxMoves: 5                           // never fight another program forever
    readonly property string codeDir: Qt.resolvedUrl("../code/").toString().replace("file://", "")

    property var bigPicture: null
    property bool audioOnTv: false
    property var hooked: []
    property var moves: []       // [{w, n}]
    property var pending: []
    property bool tvAsked: false     // tv.sh on has been run for this Big Picture session
    property string homeName: ""     // the display Steam was on before Big Picture
    property double returnUntil: 0   // after Big Picture closes, send Steam windows home until then (ms)
    property var returned: []        // windows already sent home (each only once)
    property var deskNames: []       // the other displays when Big Picture opened (DP-1, ...)
    property bool homeGone: false    // the desk display was switched off during this Big Picture session
    property bool atDesk: false      // ... and came back (sleep.sh desk): the TV's windows moved there

    function log(...a) { console.info("bigpicture-display:", a.join(" ")); }
    function target() { return Workspace.screens.find(o => o.name === targetOutput) || null; }
    function isSteam(w) { return w.resourceClass === "steam"; }
    function isBigPicture(w) { return isSteam(w) && w.caption === bpTitle; }
    readonly property string loginTitle: "Sign in to Steam"      // Steam's login window (English)
    readonly property string adTitle: "Special Offers"           // Steam's ad window at startup (English)
    property var veiled: []          // new Steam windows kept invisible until their title says what they are
    function veil(w) {
        if (!isSteam(w) || !w.normalWindow) return;
        w.opacity = 0;
        veiled.push(w);
        veilCheck.restart();
        unveilTimer.restart();
        log("new Steam window, first title '" + w.caption + "'");
    }
    function unveil(w) {
        if (veiled.indexOf(w) < 0) return;
        veiled = veiled.filter(x => x !== w);
        if (!w.deleted) w.opacity = 1;
    }
    function hideLogin(w) {
        if (!isSteam(w)) return;
        if (w.caption === adTitle) {
            Qt.callLater(() => { if (!w.deleted && w.caption === adTitle) { w.closeWindow(); root.log("'" + adTitle + "' closed"); } });
            return;
        }
        if (w.caption !== loginTitle) return;  // others are shown by veilCheck
        if (w.minimized) return;
        // Not from inside the KWin signal (see schedule()); the next event-loop turn is soon enough.
        Qt.callLater(() => {
            if (w.deleted || w.caption !== loginTitle) return;
            w.minimized = true;
            unveil(w);                         // visible again if it's ever restored from the taskbar
            log("'" + loginTitle + "' minimised");
        });
    }
    function isGame(w) {
        if (!w.normalWindow || isSteam(w)) return false;
        if (/^org\.kde\./.test(String(w.resourceClass))) return false;  // Spectacle goes fullscreen for screenshots
        const cls = String(w.resourceClass).toLowerCase();
        return /^steam_app_|^steam_proton$|\.exe$|^gamescope/.test(cls) || w.fullScreen;
    }
    function entry(list, w) { return list.find(e => e.w === w); }

    function setAudio(on) {
        if (audioOnTv === on) return;
        audioOnTv = on;
        runAudio(on);
    }
    // Primary first: a game launched right after Big Picture opens should already see the TV as main.
    // Other displays sleep last and wake first, so nothing is ever moved onto a dark screen.
    function runAudio(on, restoreMode) {
        const sh = s => "sh '" + codeDir + s + "' " + (on ? "on" : "off");
        // tv.sh off goes last: the TV stays enabled until the other display is back and primary again.
        // restore.sh close last: whatever the state files said, the desk display ends up on and primary.
        const steps = on ? ["primary.sh", "audio.sh", "sleep.sh"] : ["sleep.sh", "primary.sh", "audio.sh", "tv.sh"];
        let cmd = steps.map(sh).join("; ");
        if (!on) cmd += "; sh '" + codeDir + "restore.sh' " + (restoreMode || "close");
        exec.connectSource(cmd);
    }

    function moveToTarget(w, fullscreen) {
        if (atDesk) return;                  // at the desk everything belongs on the desk display
        const out = target();
        if (!out) return;                    // display off/unplugged: leave it where Steam put it
        if (w.output !== out) {
            let e = entry(moves, w);
            if (!e) { e = { w: w, n: 0 }; moves.push(e); }
            if (e.n >= maxMoves) return;
            e.n++;
            log("moving", w.resourceClass, "'" + w.caption + "' from", w.output && w.output.name);
            Workspace.sendClientToScreen(w, out);
        }
        if (fullscreen && !w.fullScreen) w.fullScreen = true;
    }

    function update(w) {
        if (isBigPicture(w)) {
            if (bigPicture !== w) {
                if (w.output && w.output.name !== targetOutput) homeName = w.output.name;
                moves = moves.filter(e => e.w !== w);
                bigPicture = w;
                atDesk = false;
                // By name: when the TV reconnects, KWin can briefly add a placeholder output, which
                // must not count as the desk display coming back.
                deskNames = Workspace.screens.map(o => o.name).filter(n => n !== targetOutput);
                homeGone = !deskBack();
                returnTimer.stop();
                log("Big Picture opened");
                // TV disabled in Display Settings: enable it. Moving, primary, audio and sleep follow
                // from onScreensChanged once KWin actually has the new output. Only when Big Picture
                // opens: later the TV is disabled on purpose while it's at the desk (sleep.sh desk).
                if (!target() && !tvAsked) {
                    tvAsked = true;
                    exec.connectSource("sh '" + codeDir + "tv.sh' on");
                }
            }
            moveToTarget(w, true);
            // Only ever switched on here; off when Big Picture closes. A TV that goes away meanwhile is
            // the desk mode (sleep.sh desk/tv handle primary and audio then), not a reason to restore.
            if (target()) setAudio(true);
        } else if (bigPicture === w) {
            leaveBigPicture(w);
        } else if (bigPicture && isGame(w)) {
            moveToTarget(w, false);
        }
    }

    function closedBigPicture() {
        bigPicture = null;
        tvAsked = false;
        // Always the whole restore: each step only undoes what it did itself (state files), so this is safe
        // even if this script never switched anything on (e.g. it was loaded while at the desk, and a stale
        // desk marker would otherwise keep the TV off the next time Big Picture opens).
        audioOnTv = false;
        runAudio(false);
        returned = [];
        returnUntil = Date.now() + 20000;
        returnTimer.restart();
        log("Big Picture closed");
    }

    // Steam renamed its window back instead of closing it.
    function leaveBigPicture(w) {
        closedBigPicture();
        if (!w.deleted) w.fullScreen = false;
    }

    function deskBack() { return Workspace.screens.some(o => deskNames.indexOf(o.name) >= 0); }
    function homeScreen() {
        const s = Workspace.screens;
        return s.find(o => o.name === homeName && o.name !== targetOutput) || s.find(o => o.name !== targetOutput) || null;
    }
    // After Big Picture: move Steam's windows from the TV to the other display. That display was
    // disabled during Big Picture and only comes back once sleep.sh off has run, so keep looking
    // for a while (each window only once, so a window dragged back to the TV stays there).
    function sendHome() {
        if (bigPicture || Date.now() > returnUntil) { returnTimer.stop(); return; }
        const home = homeScreen(), tv = target();
        if (!home || !tv) return;            // not back yet, or the TV is gone (KWin moved everything)
        Workspace.stackingOrder.forEach(w => {
            if (w.deleted || !isSteam(w) || !w.normalWindow || w.output !== tv || returned.indexOf(w) >= 0) return;
            returned.push(w);
            if (w.fullScreen) w.fullScreen = false;
            log("sending", "'" + w.caption + "'", "back to", home.name);
            Workspace.sendClientToScreen(w, home);
        });
    }

    // Never move a window from inside a KWin signal. Moving an X11 window during windowAdded,
    // before its decoration is wired up, segfaults KWin 6.7.5 (createX11Window -> windowAdded ->
    // sendToOutput -> Decoration::currentStateChanged). Always get back to the event loop first.
    function schedule(w) {
        if (pending.indexOf(w) < 0) pending.push(w);
        settle.restart();
    }

    function hook(w, fresh) {
        if (hooked.indexOf(w) >= 0) return;
        hooked.push(w);
        if (fresh) veil(w);
        hideLogin(w);
        w.captionChanged.connect(() => { hideLogin(w); schedule(w); });
        w.fullScreenChanged.connect(() => schedule(w));
        w.outputChanged.connect(() => { if (bigPicture === w || (bigPicture && isGame(w))) schedule(w); });
        w.closed.connect(() => {
            hooked = hooked.filter(x => x !== w);
            moves = moves.filter(e => e.w !== w);
            returned = returned.filter(x => x !== w);
            pending = pending.filter(x => x !== w);
            veiled = veiled.filter(x => x !== w);
            if (bigPicture === w) closedBigPicture();
        });
        schedule(w);
    }

    Timer {
        id: settle
        interval: 150
        onTriggered: {
            const batch = root.pending;
            root.pending = [];
            batch.forEach(w => { if (!w.deleted) root.update(w); });
        }
    }

    // A moment after a Steam window appears, show it unless it turned out to be the login window.
    Timer {
        id: veilCheck
        interval: 400
        onTriggered: root.veiled.slice().forEach(w => { if (w.caption !== root.loginTitle && w.caption !== root.adTitle) root.unveil(w); })
    }

    // Safety net: never leave a Steam window invisible for long, whatever its title turns out to be.
    Timer {
        id: unveilTimer
        interval: 2000
        onTriggered: root.veiled.slice().forEach(w => root.unveil(w))
    }

    // At the desk: send every window on the TV to the desk display. Run a few times, since the desk
    // output can take a moment to settle after it's re-enabled; each window goes only once per run.
    property var deskMoved: []
    function moveAllToDesk() {
        const home = homeScreen(), tv = target();
        if (!home || !tv) return;            // desk not back yet, or TV already gone (KWin moved what was left)
        Workspace.stackingOrder.forEach(w => {
            if (w.deleted || !w.normalWindow || w.output !== tv || deskMoved.indexOf(w) >= 0) return;
            deskMoved.push(w);
            log("at the desk: moving", w.resourceClass, "'" + w.caption + "' to", home.name);
            Workspace.sendClientToScreen(w, home);
        });
    }
    Timer {
        id: deskMove
        interval: 150
        repeat: true
        property int runs: 0
        onRunningChanged: if (running) { runs = 0; root.deskMoved = []; }
        onTriggered: {
            root.moveAllToDesk();
            if (++runs >= 10) stop();        // ~1.5 s; sleep.sh disables the TV after 2 s
        }
    }

    Timer {
        id: returnTimer
        interval: 500
        repeat: true
        onTriggered: root.sendHome()
    }

    P5.DataSource {
        id: exec
        engine: "executable"
        onNewData: (src, data) => {
            const out = String(data["stdout"] || "").trim(), err = String(data["stderr"] || "").trim();
            if (out || err) root.log(out, err);
            disconnectSource(src);
        }
    }

    Connections {
        target: Workspace
        function onWindowAdded(w) { root.hook(w, true); }
        // The display came or went while Big Picture is open (e.g. back from the desk: the TV is
        // enabled again): Big Picture and the games go (back) to the TV. Each switch starts a fresh
        // move budget.
        function onScreensChanged() {
            if (!root.bigPicture) return;
            // The desk display came back while Big Picture is open: that's sleep.sh desk (keyboard/mouse).
            // Everything on the TV (Big Picture, the game, other windows) moves to the desk display
            // before the TV goes off. Also after the rescue hotkey, once restore.sh has the desk display on.
            if (!root.deskBack()) root.homeGone = true;
            else if (root.homeGone && !root.atDesk) root.atDesk = true;
            if (root.atDesk) {
                if (root.deskBack()) deskMove.restart();   // not from inside the KWin signal (see schedule())
                return;
            }
            root.moves = [];
            root.schedule(root.bigPicture);
            Workspace.stackingOrder.forEach(w => { if (!w.deleted && root.isGame(w)) root.schedule(w); });
        }
    }

    // Escape hatch, works blind: the desk display on + primary right now (TV left on), the TV's windows moved there.
    ShortcutHandler {
        name: "bigpicture-display-rescue"
        text: "Big Picture Display: bring the desk display back"
        sequence: "Meta+Ctrl+Shift+D"
        onActivated: {
            root.log("rescue hotkey");
            exec.connectSource("sh '" + root.codeDir + "restore.sh' rescue");
            const bp = root.bigPicture;
            if (bp && !bp.deleted) { root.atDesk = true; root.homeGone = true; deskMove.restart(); }
        }
    }

    Component.onCompleted: {
        Workspace.stackingOrder.forEach(w => hook(w, false));   // already there: never veiled
        // Restores displays and audio if a crash or power loss happened during Big Picture; no-op otherwise.
        // (Also disables the TV again if tv.sh enabled it.)
        if (!Workspace.stackingOrder.some(isBigPicture)) {
            // ... then never log in to a dark desktop: desk display off or not primary -> fix it (TV off).
            runAudio(false, "login");
        }
        log("loaded, target", targetOutput, target() ? "(connected)" : "(not connected)");
    }
}
