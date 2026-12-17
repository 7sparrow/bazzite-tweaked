/*
    kstacks core.

    A stack is one icon in the Task Manager that stands for several apps. It lives entirely in
    this widget's own configuration:
      - `stacks`    JSON { id: { name, icon, view, sort, order, baseapp, apps } }
      - `launchers` the normal launcher list. Each stack has its anchor launcher (its base app,
                    or applications:kstacks-stack-<id>.desktop, which needs no file) followed by
                    the launchers of its other apps.
    The other apps' launchers are hidden while they're only launchers. When one starts, Plasma's
    own launch-in-place puts the launch feedback and then its window into that launcher's slot,
    so it opens right beside its stack from the first frame: nothing moves.

    SPDX-License-Identifier: GPL-2.0-or-later
*/
pragma ComponentBehavior: Bound

import QtQuick

import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.kirigami as Kirigami
import org.kde.taskmanager as TaskManager
import plasma.applet.org.kde.plasma.icontasks.kstacks2 as TaskManagerApplet

Item {
    id: core
    visible: false

    required property TaskManager.TasksModel tasksModel
    required property Item tasksRoot

    readonly property var helper: TaskManagerApplet.StackHelper
    readonly property var views: ["auto", "fan", "grid"]
    readonly property var sorts: ["custom", "name", "added"]
    readonly property string anchorPrefix: "applications:kstacks-stack-"

    property var stacks: ({})       // id -> normalized config
    property var byApp: ({})        // desktop id -> { sid, role: "base" | "member" }
    property var byClass: ({})      // learned window class (lower case) -> desktop id
    property var byProgram: ({})    // program file name (from Exec) -> desktop id, unambiguous ones only
    readonly property var sharedRunners: ["flatpak", "env", "sh", "bash", "wine", "wine64", "proton", "python", "python3",
        "java", "mono", "dotnet", "electron", "chromium", "chromium-browser", "google-chrome", "steam", "gamescope",
        "xdg-open", "kioclient", "kioclient5", "kde-open", "gtk-launch", "distrobox", "distrobox-enter", "toolbox", "snap", "appimagelauncher"]
    property int rev: 0             // bumped on every change (plain objects aren't observable)
    property bool loaded: false
    property var infoCache: ({})

    // ------------------------------------------------------------------ config

    function bare(id: var): string {
        let s = String(id || "");
        if (s.startsWith("applications:")) s = s.substring(13);
        if (s.startsWith("app:")) s = s.substring(4);    // order keys of the old KWin-script version
        return s;
    }

    function normalize(d: var): var {
        d = d || {};
        const base = bare(d.baseapp);
        let apps = (Array.isArray(d.apps) ? d.apps : []).map(bare).filter(a => a && !a.startsWith("kstacks-"));
        if (base && apps.indexOf(base) < 0) {
            apps.unshift(base);
        }
        apps = apps.filter((a, i) => apps.indexOf(a) === i);
        // window class per app, for apps whose windows Plasma can't match to their launcher
        // (their .desktop declares the wrong StartupWMClass); learned when launched from the stack
        const classes = {};
        const c = (d.classes && typeof d.classes === "object") ? d.classes : {};
        for (const a in c) {
            if (apps.indexOf(bare(a)) >= 0 && c[a]) {
                classes[bare(a)] = String(c[a]);
            }
        }
        return {
            name: String(d.name || ""),
            icon: String(d.icon || ""),
            view: views.indexOf(d.view) >= 0 ? d.view : "auto",
            sort: sorts.indexOf(d.sort) >= 0 ? d.sort : "custom",
            order: (Array.isArray(d.order) ? d.order : []).map(bare).filter((a, i, o) => a && o.indexOf(a) === i),
            baseapp: base,
            apps: apps,
            classes: classes,
        };
    }

    // ------------------------------------------------------------------ config, kept safe
    // The format this build writes. A config written by a newer build is read but never written.
    readonly property int formatVersion: 1
    property bool readOnly: false
    function parseStacks(text: string): var {
        try {
            const v = JSON.parse(text || "{}");
            return v && typeof v === "object" && !Array.isArray(v) ? v : null;
        } catch (e) {
            return null;
        }
    }
    function load(): void {
        const C = Plasmoid.configuration;
        readOnly = C.stacksVersion > formatVersion;
        if (readOnly) {
            console.warn("kstacks: stacks were saved by a newer kstacks (format", C.stacksVersion, "); not changing them");
        }
        let raw = parseStacks(C.stacks);
        if (raw === null) {
            // Unreadable: keep the text aside (never overwritten), carry on from the last good copy.
            console.warn("kstacks: saved stacks are unreadable; kept in stacksBroken, using the last good copy");
            if (C.stacksBroken !== C.stacks) {
                C.stacksBroken = C.stacks;
            }
            raw = parseStacks(C.stacksBackup);
            if (raw === null) {
                raw = {};
                readOnly = true;   // nothing good to go on: change nothing
            }
        } else if (!readOnly && C.stacks && C.stacksBackup !== C.stacks) {
            C.stacksBackup = C.stacks;   // the last good copy
        }
        const out = {};
        const seen = {};   // each app in one stack only: base apps first, then the first stack listing it
        for (const sid in raw) {
            const d = normalize(raw[sid]);
            if (d.baseapp) {
                seen[d.baseapp] = sid;
            }
            out[sid] = d;
        }
        for (const sid in out) {
            const d = out[sid];
            const apps = d.apps.filter(a => a === d.baseapp || !seen[a] || seen[a] === sid);
            apps.forEach(a => { if (!seen[a]) seen[a] = sid; });
            if (apps.length !== d.apps.length) {
                out[sid] = Object.assign({}, d, { apps: apps, order: d.order.filter(a => apps.indexOf(a) >= 0) });
            }
        }
        stacks = out;
        if (!loaded) {
            tidyTimer.start();
        }
        loaded = true;
        rebuild();
    }
    // The only place stacks are written.
    function save(next: var): void {
        if (readOnly) {
            return;
        }
        const s = JSON.stringify(next);
        if (s !== Plasmoid.configuration.stacks) {
            Plasmoid.configuration.stacksVersion = formatVersion;
            Plasmoid.configuration.stacks = s;
        }
    }

    // Store, then let the configuration change re-run load() + applyLaunchers().
    function commit(next: var): void {
        if (readOnly) {
            return;   // see load()
        }
        stacks = next;
        rebuild();
        save(next);
        applyLaunchers();
    }

    function rebuild(): void {
        const m = {};
        for (const sid in stacks) {
            if (stacks[sid].baseapp) {
                m[stacks[sid].baseapp] = { sid: sid, role: "base" };
            }
        }
        for (const sid in stacks) {
            members(sid).forEach(a => {
                if (!m[a]) {
                    m[a] = { sid: sid, role: "member" };
                }
            });
        }
        byApp = m;
        infoCache = ({});
        const c = {};
        for (const sid in stacks) {
            for (const a in stacks[sid].classes) {
                c[stacks[sid].classes[a].toLowerCase()] = a;
            }
        }
        byClass = c;
        // Program names identify an app only when no other stack app shares them, and never for
        // shared runners (every Flatpak's Exec is "flatpak run …", Wine apps run "wine", …).
        const prog = {};
        for (const a in m) {
            const pr = String(appInfo(a).program || "");
            if (pr && sharedRunners.indexOf(pr) < 0) {
                prog[pr] = pr in prog ? "" : a;   // "" = ambiguous
            }
        }
        for (const pr in prog) {
            if (!prog[pr]) {
                delete prog[pr];
            }
        }
        byProgram = prog;
        rev++;
    }

    Connections {   // TEMP test hook
        target: Plasmoid.configuration
        function onKstacksDebugChanged(): void {
            const v = String(Plasmoid.configuration.kstacksDebug);
            console.info("kstacks-debug", v);
            if (v.startsWith("launch:")) core.launch(v.substring(7).split("#")[0]);
            const anchorOf = sid => {
                for (let i = 0; i < tasksRoot.kstacksRepeater.count; ++i) {
                    const t = tasksRoot.kstacksRepeater.itemAt(i);
                    if (t && t.kstackAnchor && t.kstack.sid === sid && t.visible) return t;
                }
                return null;
            };
            if (v.startsWith("perftype:")) core.perfType = Number(v.substring(9).split("#")[0]);
            if (v.startsWith("perfoff:")) core.perfOff = v.substring(8).split("#")[0];
            if (v.startsWith("perf:") || v.startsWith("perfgrid:")) {
                const a = v.substring(v.indexOf(":") + 1).split("#")[0].split("|");
                const t = anchorOf(a[0]);
                if (t) {
                    if (v.startsWith("perfgrid:")) {
                        if (core.popup) core.popup.dismiss();
                        core.popup = core.popupComponent.createObject(tasksRoot, { core: core, sid: a[0], task: t, view: "grid" });
                    } else {
                        core.perfLog = true;   // log the open animation's frames too
                        core.open(a[0], t);
                    }
                    perfTimer.sid = a[0]; perfTimer.n = 0; perfTimer.start();
                }
            }
            if (v.startsWith("tip:")) { const t = anchorOf(v.substring(4).split("#")[0]); if (t) { t.updateMainItemBindings(); t.showToolTip(); } }
            if (v.startsWith("over:") || v.startsWith("drop:")) {
                const a = v.substring(5).split("#")[0].split("|");
                const t = a[0] ? anchorOf(a[0]) : null;
                core.dropTask = t; core.dropSid = t ? a[0] : ""; core.dropApp = t ? (a[1] || "") : "";
                if (v.startsWith("drop:")) console.info("kstacks-debug dropInto", core.dropInto());
            }
            if (v.startsWith("wheel:")) { const a = v.substring(6).split("#")[0].split("|"); core.wheelMove(a[0], a[1], Number(a[2]), 1, 99); }
            if (v.startsWith("rawrows")) { for (let i = 2; i < 9; ++i) { const ix = tasksModel.makeModelIndex(i); console.info("kstacks-dump row", i, String(tasksModel.data(ix, TaskManager.AbstractTasksModel.LauncherUrl)), "|", String(tasksModel.data(ix, TaskManager.AbstractTasksModel.LauncherUrlWithoutIcon))); } }
            if (v.startsWith("launchers")) console.info("kstacks-dump launchers", tasksModel.launcherList.map(String).slice(0, 9).join(" "));
            if (v.startsWith("dump:")) { const sid = v.substring(5).split("#")[0]; console.info("kstacks-dump mem", JSON.stringify(core.stacks[sid].apps), "cfg", JSON.stringify((JSON.parse(Plasmoid.configuration.stacks)[sid] || {}).apps)); }
            if (v.startsWith("stackapp:")) {   // TEMP: make a stack: base app | member (as a drop onto the base app's task)
                const a = v.substring(9).split("#")[0].split("|");
                for (let i = 0; i < tasksRoot.kstacksRepeater.count; ++i) {
                    const t = tasksRoot.kstacksRepeater.itemAt(i);
                    if (t && t.visible && !t.kstack && core.appOfTask(t) === a[0]) {
                        core.dropTask = t; core.dropSid = ""; core.dropApp = a[1];
                        console.info("kstacks-debug dropInto", core.dropInto());
                        break;
                    }
                }
            }
            if (v.startsWith("isizes")) { for (let i = 0; i < tasksRoot.kstacksRepeater.count; ++i) { const t = tasksRoot.kstacksRepeater.itemAt(i); if (t && t.visible) { const ic = t.kdbgIcon; console.info("kstacks-isz", core.appOfTask(t) || String(t.model.AppId), "box", ic.parent.width.toFixed(1) + "x" + ic.parent.height.toFixed(1), "icon", ic.width.toFixed(1) + "x" + ic.height.toFixed(1), "painted", ic.paintedWidth.toFixed(1) + "x" + ic.paintedHeight.toFixed(1), "fix", t.kvisualFix.toFixed(3), "badge", t.smartLauncherItem ? t.smartLauncherItem.countVisible + "/" + t.smartLauncherItem.count : "-", "src", String(ic.source).slice(0, 30)); } } console.info("kstacks-isz panel", tasksRoot.height, "drawn", tasksRoot.kstacksDrawn.toFixed(1)); }   // TEMP
            if (v.startsWith("widths")) { for (let i = 0; i < tasksRoot.kstacksRepeater.count; ++i) { const t = tasksRoot.kstacksRepeater.itemAt(i); if (t && t.visible) console.info("kstacks-w", i, core.appOfTask(t) || "-", "x", Math.round(t.x), "w", Math.round(t.width), "res", t.kreserve, "ttx", Math.round(t.mapToItem(null,0,0).x), "anchor", t.kstackAnchor, "launcher", t.model.IsLauncher); } console.info("kstacks-w list", Math.round(tasksRoot.taskList.width), "total", core.totalReserve()); }
            if (v.startsWith("pin:")) { const u = "applications:" + v.substring(4).split("#")[0]; const l = tasksModel.launcherList.map(String); if (l.indexOf(u) < 0) { l.push(u); tasksModel.launcherList = l; } }
            if (v.startsWith("state")) console.info("kstacks-state readOnly", core.readOnly, "programs", JSON.stringify(core.byProgram), "pending", JSON.stringify(core.pendingLaunches), "nstacks", Object.keys(core.stacks).length);
            if (v.startsWith("fills")) { for (let i = 0; i < tasksRoot.kstacksRepeater.count; ++i) { const k = tasksRoot.kstacksRepeater.itemAt(i); if (k && k.visible) console.info("kstacks-fill", core.appOfTask(k) || String(k.model.AppId), helper.iconFill(k.model.decoration).toFixed(3), "fix", k.kvisualFix.toFixed(3)); } }
            if (v.startsWith("mclick:")) { const a = v.substring(7).split("#")[0].split("|"); core.removeFromStack(a[0], a[1]); }
            if (v.startsWith("unstack:")) { const a = v.substring(8).split("#")[0].split("|"); core.removeApp(a[0], a[1]); }
            if (v.startsWith("open:")) {
                const sid = v.substring(5).split("#")[0];
                for (let i = 0; i < tasksRoot.kstacksRepeater.count; ++i) {
                    const t = tasksRoot.kstacksRepeater.itemAt(i);
                    if (t && t.kstackAnchor && t.kstack.sid === sid && t.visible) {
                        core.open(sid, t);
                        return;
                    }
                }
                console.info("kstacks-debug no anchor for", sid);
            }
        }
    }
    Connections {
        target: Plasmoid.configuration
        function onStacksChanged(): void {
            if (Plasmoid.configuration.stacks !== JSON.stringify(core.stacks)) {
                core.load();
                core.applyLaunchers();
            }
        }
        function onStacksVersionChanged(): void {
            if (core.readOnly !== (Plasmoid.configuration.stacksVersion > core.formatVersion)) {
                core.load();
            }
        }
    }

    // ------------------------------------------------------------------ lookups

    function appInfo(id: string): var {
        if (!(id in infoCache)) {
            infoCache[id] = helper.appInfo(id);
        }
        return infoCache[id];
    }
    function exists(id: string): bool {
        return !!appInfo(id).exists;
    }

    // The stack's apps other than its base app, in stack order, installed ones only.
    function members(sid: string): var {
        const d = stacks[sid];
        return d ? items(sid).filter(a => a !== d.baseapp) : [];
    }

    // Everything the stack shows, base app included, in its order.
    function items(sid: string): var {
        const d = stacks[sid];
        if (!d) {
            return [];
        }
        if (liveOrder && liveOrder.sid === sid) {
            return liveOrder.order.slice();   // a scroll-reorder not saved yet
        }
        let all = d.apps.filter(a => exists(a));
        if (d.sort === "name") {
            all.sort((a, b) => String(appInfo(a).name).localeCompare(String(appInfo(b).name)));
        } else if (d.sort === "custom" && d.order.length) {
            // items not in the saved order (newly added) come first, the rest keep their order
            const fresh = all.filter(a => d.order.indexOf(a) < 0);
            const known = d.order.filter(a => all.indexOf(a) >= 0);
            all = fresh.concat(known);
        }
        // the first place is the stack itself: its base app (scroll another app there to change it)
        if (d.baseapp && all.indexOf(d.baseapp) > 0) {
            all.splice(all.indexOf(d.baseapp), 1);
            all.unshift(d.baseapp);
        }
        return all;
    }

    function anchorUrl(sid: string): string {
        const d = stacks[sid];
        return d && d.baseapp ? "applications:" + d.baseapp : anchorPrefix + sid + ".desktop";
    }

    // Which stack app a task is. Plasma's own match first (its launcher url); for a window it
    // couldn't match, Plasma reports the executable instead: compare that with the program each
    // stack app's Exec runs; last, a window class learned when the app was launched.
    function appFor(url: var, windowAppId: var): string {
        const id = helper.desktopId(url);
        if (byApp[id] || !windowAppId) {
            return id;
        }
        const prog = helper.fileName(url);
        if (prog && byProgram[prog]) {
            return byProgram[prog];
        }
        return byClass[String(windowAppId).toLowerCase()] || id;
    }

    // { sid, role: "anchor" | "member", app } for a launcher/task url, or null. For a window,
    // pass its AppId too (see appFor).
    function roleOf(url: var, windowAppId: var): var {
        const s = helper.stackIdForUrl(url);
        if (s) {
            return stacks[s] ? { sid: s, role: "anchor", app: "" } : null;
        }
        const id = appFor(url, windowAppId);
        const r = byApp[id];
        if (!r) {
            return null;
        }
        return { sid: r.sid, role: r.role === "base" ? "anchor" : "member", app: id };
    }

    // Window rows whose app is `appId` only by learned class (Plasma left them unmatched).
    function unmatchedRows(appId: string): var {
        const rows = [];
        if (!appId) {
            return rows;
        }
        const A = TaskManager.AbstractTasksModel;
        for (let i = 0; i < tasksModel.count; ++i) {
            const idx = tasksModel.makeModelIndex(i);
            if (tasksModel.data(idx, A.IsLauncher) || tasksModel.data(idx, A.IsStartup)) {
                continue;
            }
            const url = tasksModel.data(idx, A.LauncherUrlWithoutIcon);
            if (helper.desktopId(url) !== appId && appFor(url, tasksModel.data(idx, A.AppId)) === appId) {
                rows.push(i);
            }
        }
        return rows;
    }
    property int windowsRev: 0      // bumped when windows come and go
    function runsUnmatched(appId: string): bool {
        windowsRev;
        return unmatchedRows(appId).length > 0;
    }

    function title(sid: string): string {
        const d = stacks[sid];
        if (!d) {
            return "";
        }
        return d.name || (d.baseapp ? String(appInfo(d.baseapp).name || "") : "") || i18nc("@label default name of a stack", "Stack");
    }

    function icon(sid: string, fallback: var): var {
        const d = stacks[sid];
        if (!d) {
            return fallback;
        }
        if (d.icon) {
            return d.icon;
        }
        if (d.baseapp && exists(d.baseapp)) {
            return fallback;   // the base app's own icon, as the Task Manager resolves it
        }
        return "folder-favorites";
    }

    // Extra width a stack's button gets for its mini icons, from the panel's thickness and how
    // many mini icons it shows only (no measurements from the buttons themselves: those depend
    // on the widths this sets). Mirrors StackBadges' sizes: share of the drawn icon, plus the
    // gap between it and the icon.
    function badgeReserve(sid: string): int {
        if (tasksRoot.vertical) {
            return 0;
        }
        const n = Math.min(3, members(sid).length);
        if (!n) {
            return 0;
        }
        const cell = tasksRoot.kstacksCell;
        if (cell <= 0) {
            return 0;
        }
        const drawn = tasksRoot.kstacksDrawn;
        const share = n >= 3 ? 0.32 : n === 2 ? 0.4 : 0.44;
        const gap = Math.max(1, Math.round(cell * 0.04));
        const size = Math.max(6, Math.floor(Math.min(drawn * share, (cell - gap * (n - 1)) / n)));
        return size + gap;   // the mini icons sit wholly beside the icon, a gap from it
    }
    // all shown stacks together (the taskbar's width)
    function totalReserve(): int {
        rev;
        orderRev;
        let t = 0;
        for (const sid in stacks) {
            t += badgeReserve(sid);
        }
        return t;
    }

    // Icons for the badges beside a stack: what it holds besides its base app (max 3).
    function badgeIcons(sid: string): var {
        return members(sid).slice(0, 3).map(a => appInfo(a).icon || "application-x-executable");
    }

    // ------------------------------------------------------------------ launcher list

    // Each stack's anchor followed by its members, wherever the anchor sits; stacks whose
    // anchor isn't pinned yet go at the end. Pins of other apps are left as they are.
    function arrange(list: var): var {
        if (!loaded) {
            load();
        }
        const out = [];
        const placed = {};
        const push = u => {
            if (out.indexOf(u) < 0) {
                out.push(u);
            }
        };
        // The anchor is always written as its own entry (applications:<base>): a base app pinned
        // as preferred://filemanager etc. gets that form, because Plasma can't place a
        // preferred:// row among the stack's apps (it sorts it after them).
        const place = sid => {
            if (placed[sid]) {
                return;
            }
            placed[sid] = true;
            push(anchorUrl(sid));
            // in the stack's fixed app order, not its display order: reordering a stack mustn't
            // move rows in Plasma's model (that re-evaluates every task on the panel)
            const d = stacks[sid];
            d.apps.filter(a => a !== d.baseapp && exists(a)).forEach(a => push("applications:" + a));
        };
        for (let i = 0; i < list.length; ++i) {
            const u = String(list[i]);
            const r = roleOf(u);
            if (!r) {
                push(u);
            } else if (r.role === "anchor") {
                place(r.sid);
            }
            // members are placed right after their stack's anchor
        }
        for (const sid in stacks) {
            place(sid);
        }
        return out;
    }

    // Returns true when it changed the list (the caller then waits for the next change).
    function applyLaunchers(): bool {
        if (tasksRoot.dragSource) {
            return false;   // mid-drag; the drop syncs the list and we come back here
        }
        const cur = tasksModel.launcherList.map(String);
        const next = arrange(cur);
        if (JSON.stringify(next) === JSON.stringify(cur)) {
            return false;
        }
        tasksModel.launcherList = next;
        return true;
    }

    // Is this delegate a stack member that is only a launcher (hidden)?
    function hidden(model: var): bool {
        if (!model || !model.IsLauncher) {
            return false;
        }
        const r = roleOf(model.LauncherUrlWithoutIcon);
        return !!r && r.role === "member";
    }

    // ------------------------------------------------------------------ actions

    // Model row of an app: its window (or group) when running, else its launcher.
    function rowFor(appId: string): int {
        let launcherRow = -1;
        for (let i = 0; i < tasksModel.count; ++i) {
            const idx = tasksModel.makeModelIndex(i);
            if (helper.desktopId(tasksModel.data(idx, TaskManager.AbstractTasksModel.LauncherUrlWithoutIcon)) !== appId) {
                continue;
            }
            if (tasksModel.data(idx, TaskManager.AbstractTasksModel.IsLauncher)) {
                launcherRow = i;
            } else {
                return i;
            }
        }
        return launcherRow;
    }

    function isRunning(appId: string): bool {
        const r = rowFor(appId);
        return r >= 0 && !tasksModel.data(tasksModel.makeModelIndex(r), TaskManager.AbstractTasksModel.IsLauncher);
    }

    // Start an app from a stack, through its launcher row so the launch lands in place;
    // a running app comes to the front instead.
    // Apps started from a stack (or any launch of a stack app) that have no window yet:
    // [{ app, until }]. A window nothing identifies is learned as an app's only when exactly one
    // such launch is waiting, so two apps starting together can't be mixed up.
    property var pendingLaunches: []
    function addPending(appId: string): void {
        const now = Date.now();
        pendingLaunches = pendingLaunches.filter(p => p.until > now && p.app !== appId).concat([{ app: appId, until: now + 20000 }]);
    }
    function settledPending(appId: string): void {
        if (pendingLaunches.some(p => p.app === appId)) {
            pendingLaunches = pendingLaunches.filter(p => p.app !== appId);
        }
    }
    function launch(appId: string): void {
        if (!isRunning(appId)) {
            addPending(appId);
        }
        const r = rowFor(appId);
        if (r < 0) {
            helper.launch(appId);
            return;
        }
        let idx = tasksModel.makeModelIndex(r);
        if (tasksModel.data(idx, TaskManager.AbstractTasksModel.IsGroupParent)) {
            idx = tasksModel.makeModelIndex(r, 0);
        }
        tasksModel.requestActivate(idx);
    }

    // Launch feedback appeared (any route: the stack, Kickoff, KRunner…). Plasma knows which
    // app it is from the launch itself, so if it's a stack app, the next window nothing
    // matches is that app's.
    function startupAdded(row: int): void {
        const id = helper.desktopId(tasksModel.data(tasksModel.makeModelIndex(row), TaskManager.AbstractTasksModel.LauncherUrlWithoutIcon));
        if (byApp[id] && !isRunning(id)) {
            addPending(id);
        }
    }

    // A window task appeared (Task.qml). If an app launched from a stack shows a window that
    // nothing identifies (not Plasma, not its program), that's its window: remember its class.
    function windowAdded(row: int): void {
        const A = TaskManager.AbstractTasksModel;
        const idx = tasksModel.makeModelIndex(row);
        const cls = String(tasksModel.data(idx, A.AppId) || "");
        const id = helper.desktopId(tasksModel.data(idx, A.LauncherUrlWithoutIcon));
        const knownApp = appFor(tasksModel.data(idx, A.LauncherUrlWithoutIcon), cls);
        const known = byApp[knownApp];
        if (known) {
            settledPending(knownApp);   // its window is here: no longer waiting
        }
        const now = Date.now();
        const waiting = pendingLaunches.filter(p => p.until > now);
        if (waiting.length === 1 && cls && !known && !exists(id)) {
            const p = waiting[0];
            const r = byApp[p.app];
            if (r) {
                settledPending(p.app);
                const classes = Object.assign({}, stacks[r.sid].classes);
                classes[p.app] = cls;
                edit(r.sid, { classes: classes });
                console.info("kstacks: learned window class", cls, "for", p.app);
            }
        }
        computeSlots();
    }
    // Where each model row is drawn, and which rows are hidden. Plasma's model decides the
    // order of tasks; for stack apps the widget doesn't rely on it: every launch feedback or
    // window of a stack app is drawn right behind its app's launcher (or behind its stack's
    // icon), whatever row Plasma gave it. One icon per app: a launcher hides while its app
    // starts or runs, launch feedback hides once the app's window is there. The TasksModel
    // can't do this itself (it won't move windows into the launcher area, TasksModel::move),
    // so it's done in the layout (Task.qml sets Layout.row/column and visible from here),
    // before the frame is drawn: nothing is seen moving.
    property bool debugRows: false   // TEMP: true logs every placement (kstacks-rows / kstacks-x)
    property var slots: []
    property var hiddenRows: ({})
    property int visibleCount: -1   // buttons shown (TaskList sizes its cells from it)
    property int slotsRev: 0
    function slotOf(row: int): int {
        return row < slots.length ? slots[row] : row;
    }
    function rowHidden(row: int): bool {
        return !!hiddenRows[row];
    }
    function computeSlots(): void {
        const A = TaskManager.AbstractTasksModel;
        const n = tasksModel.count;
        const info = [];
        const launcherRow = {};     // app -> its launcher row
        const anchorRow = {};       // sid -> row of the stack's icon (launcher or base app task)
        const live = {};            // app -> { S: bool, W: bool }
        for (let i = 0; i < n; ++i) {
            const idx = tasksModel.makeModelIndex(i);
            const url = tasksModel.data(idx, A.LauncherUrlWithoutIcon);
            const isL = !!tasksModel.data(idx, A.IsLauncher);
            const isS = !isL && !!tasksModel.data(idx, A.IsStartup);
            const sidOwn = helper.stackIdForUrl(url);
            const app = sidOwn ? "" : (isL ? helper.desktopId(url) : appFor(url, tasksModel.data(idx, A.AppId)));
            const r = sidOwn ? { sid: sidOwn, role: "base" } : byApp[app];
            info.push({ isL: isL, isS: isS, app: app, sid: r ? r.sid : "", base: !!r && r.role === "base" });
            if (!r) {
                continue;
            }
            if (isL) {
                launcherRow[app || ("#" + r.sid)] = i;
            } else {
                const l = live[app] = live[app] || { S: false, W: false };
                l[isS ? "S" : "W"] = true;
            }
            if (sidOwn || r.role === "base") {
                if (!(r.sid in anchorRow) || isL) {
                    anchorRow[r.sid] = i;
                }
            }
        }
        // hidden rows
        const hidden = {};
        for (let i = 0; i < n; ++i) {
            const t = info[i];
            if (!t.sid) {
                continue;
            }
            const l = live[t.app];
            if (t.isL) {
                if (!t.base || (l && (l.S || l.W))) {
                    hidden[i] = true;   // members are hidden launchers; any launcher hides while its app starts/runs
                }
            } else if (t.isS && l && l.W) {
                hidden[i] = true;       // launch feedback gives way to the window
            }
        }
        // order: stack apps' live rows right behind their launcher (or the stack's icon)
        const after = {};
        const before = {};
        const moved = {};
        for (let i = 0; i < n; ++i) {
            const t = info[i];
            if (!t.sid || t.isL) {
                continue;
            }
            let target = t.app in launcherRow ? launcherRow[t.app] : -1;
            if (target < 0) {
                // No launcher row for it (Plasma replaced it with this task, or briefly drops it
                // while a launch settles): fine where it is if it's inside its stack's block
                const prev = i > 0 ? info[i - 1] : null;
                const next = i + 1 < n ? info[i + 1] : null;
                if ((prev && prev.sid === t.sid) || (t.base && next && next.sid === t.sid)) {
                    continue;
                }
                if (t.base) {
                    // the stack's icon itself: in front of the rest of its stack (its members'
                    // hidden launchers follow it)
                    let first = -1;
                    for (let j = 0; j < n && first < 0; ++j) {
                        if (j !== i && info[j].sid === t.sid) {
                            first = j;
                        }
                    }
                    if (first >= 0) {
                        (before[first] = before[first] || []).push(i);
                        moved[i] = true;
                    }
                    continue;
                }
                target = t.sid in anchorRow ? anchorRow[t.sid] : -1;
            }
            if (target < 0 || target === i) {
                continue;
            }
            (after[target] = after[target] || []).push(i);
            moved[i] = true;
        }
        const order = [];
        const emit = r => {
            (before[r] || []).forEach(emit);
            order.push(r);
            (after[r] || []).forEach(emit);
        };
        for (let i = 0; i < n; ++i) {
            if (!moved[i]) {
                emit(i);
            }
        }
        // slots count visible buttons only: rows hidden while an app starts don't take a cell,
        // so the number of cells (and every button's size and place) stays put
        const out = new Array(n);
        let k = 0;
        order.forEach(r => out[r] = hidden[r] ? k : k++);
        if (debugRows) {
            const rows = [];
            for (let i = 0; i < n; ++i) {
                const t = info[i];
                rows.push(i + (t.isL ? "L" : t.isS ? "S" : "W") + ":" + (t.app || "-").replace(".desktop", "") + (t.sid ? "[" + t.sid + "]" : "") + "@" + out[i] + (hidden[i] ? "h" : ""));
            }
            console.info("kstacks-rows", rows.join("  "));
        }
        const changed = JSON.stringify(out) !== JSON.stringify(slots) || JSON.stringify(hidden) !== JSON.stringify(hiddenRows);
        slots = out;
        hiddenRows = hidden;
        visibleCount = k;
        if (changed) {
            slotsRev++;
        }
        windowsRev++;
    }
    onRevChanged: computeSlots()
    Connections {
        target: core.tasksModel
        function onRowsInserted(): void { core.computeSlots(); }
        function onRowsRemoved(): void { core.computeSlots(); }
        function onRowsMoved(): void { core.computeSlots(); }
        function onModelReset(): void { core.computeSlots(); }
        function onLayoutChanged(): void { core.computeSlots(); }
    }

    property var popup: null   // StackPopup (grid) or StackFan
    property double popupClosedAt: 0
    property string popupClosedSid: ""
    readonly property Component popupComponent: Qt.createComponent("StackPopup.qml")
    readonly property Component fanComponent: Qt.createComponent("StackFan.qml")

    // How many items a fan can show: the arc runs from the panel to the far screen edge.
    readonly property int fanIcon: Kirigami.Units.iconSizes.huge
    readonly property int fanStep: fanIcon + Kirigami.Units.gridUnit
    function fanCapacity(): int {
        const span = tasksRoot.kstacksScreenHeight - Math.max(tasksRoot.height, Kirigami.Units.gridUnit * 2) - Kirigami.Units.gridUnit * 2;
        return Math.max(0, Math.min(15, Math.floor((span - fanIcon) / fanStep) + 1));
    }

    function viewFor(sid: string): string {
        const d = stacks[sid];
        const v = d ? d.view : "auto";
        const edge = Plasmoid.location;
        const horizontal = edge === PlasmaCore.Types.BottomEdge || edge === PlasmaCore.Types.TopEdge;
        if (v === "fan" && horizontal) {
            return "fan";
        }
        if (v === "grid" || !horizontal) {
            return "grid";
        }
        const n = items(sid).length;
        return n > 0 && n <= fanCapacity() ? "fan" : "grid";   // auto
    }

    function open(sid: string, task: Item): void {
        if (!stacks[sid]) {
            return;
        }
        if (popup) {
            const same = popup.sid === sid;
            popup.dismiss();
            if (same) {
                return;   // a click on the open stack's icon folds it away
            }
        }
        // The click that took focus from the open popup already closed it: don't reopen.
        if (popupClosedSid === sid && Date.now() - popupClosedAt < 300) {
            return;
        }
        tasksRoot.toolTipAreaItem?.hideImmediately?.();
        const v = viewFor(sid);
        const comp = v === "fan" ? fanComponent : popupComponent;
        popup = comp.createObject(tasksRoot, { core: core, sid: sid, task: task, view: v });
        if (!popup) {
            console.warn("kstacks: popup:", comp.errorString());
        }
    }
    function popupClosed(p: var): void {
        if (popup === p) {
            popupClosedSid = p.sid;
            popupClosedAt = Date.now();
            popup = null;
        }
    }

    function configure(): void {
        Plasmoid.internalAction("configure").trigger();
    }

    function newId(): string {
        let id;
        do {
            id = Math.floor(Math.random() * 0xffffff).toString(16).padStart(6, "0");
        } while (stacks[id]);
        return id;
    }

    // Order-only changes (scroll-reorder): no lookups to rebuild and nothing for the taskbar to
    // redo, just the new order and the saved config. Views bind to orderRev for it.
    property int orderRev: 0
    function editOrder(sid: string, change: var): void {
        if (readOnly) {
            return;   // see load()
        }
        if (!stacks[sid]) {
            return;
        }
        const next = Object.assign({}, stacks);
        next[sid] = normalize(Object.assign({}, stacks[sid], change));
        stacks = next;
        orderRev++;
        save(next);
    }
    function edit(sid: string, change: var): void {
        if (!stacks[sid]) {
            return;
        }
        const next = Object.assign({}, stacks);
        next[sid] = normalize(Object.assign({}, stacks[sid], change));
        commit(next);
    }

    function setView(sid: string, v: string): void { edit(sid, { view: v }); }

    function addApp(sid: string, appId: string): void {
        const d = stacks[sid];
        if (!d || !appId || d.apps.indexOf(appId) >= 0) {
            return;
        }
        // an app belongs to one stack
        const next = Object.assign({}, stacks);
        for (const other in next) {
            if (other !== sid && next[other].apps.indexOf(appId) >= 0 && next[other].baseapp !== appId) {
                next[other] = normalize(Object.assign({}, next[other], { apps: next[other].apps.filter(a => a !== appId) }));
            }
        }
        next[sid] = normalize(Object.assign({}, d, { apps: d.apps.concat([appId]) }));
        commit(next);
        for (const other in stacks) {
            if (other !== sid) {
                dissolveIfSingle(other, true);
            }
        }
    }

    function removeApp(sid: string, appId: string): void {
        const d = stacks[sid];
        if (!d) {
            return;
        }
        if (d.baseapp === appId) {
            // the stack keeps its place: its anchor becomes the stack's own launcher entry
            replaceAnchor(sid, anchorPrefix + sid + ".desktop", () => edit(sid, { baseapp: "", apps: d.apps.filter(a => a !== appId) }));
            return;
        }
        // it stays pinned, right after the stack (its launcher is already there): out of the
        // stack isn't off the taskbar; unpinning is the usual right-click
        edit(sid, { apps: d.apps.filter(a => a !== appId), order: d.order.filter(a => a !== appId) });
        dissolveIfSingle(sid, true);
    }

    // Stacks left with one app (or none) from before this rule: tidied once the panel is set up.
    Timer {
        id: tidyTimer
        interval: 1500
        onTriggered: {
            for (const sid in core.stacks) {
                core.dissolveIfSingle(sid, false);
            }
        }
    }

    // A stack down to one app is no longer a stack: that app stays pinned in the stack's place as
    // a regular task (its own icon, no mini icons, a click starts it).
    // byUser: right after the user took an app out (or moved it to another stack). Only then do
    // apps that aren't installed count as gone (that's how a leftover from another system goes);
    // on load they still count, so a Flatpak mid-update or an app list not ready yet at login
    // can never dissolve a stack.
    function dissolveIfSingle(sid: string, byUser: bool): void {
        if (readOnly) {
            return;   // see load()
        }
        const d = stacks[sid];
        if (!d) {
            return;
        }
        const shown = byUser ? d.apps.filter(a => exists(a)) : d.apps.slice();
        if (d.baseapp && (!byUser || exists(d.baseapp)) && shown.every(a => a === d.baseapp)) {
            removeStack(sid);   // keeps the base app's own pin
            return;
        }
        if (!d.baseapp && d.apps.length === 0) {
            removeStack(sid);   // an empty folder stack
            return;
        }
        if (!d.baseapp && shown.length === 1) {
            if (popup && popup.sid === sid) {
                popup.dismiss();
            }
            const url = anchorUrl(sid);
            const appUrl = "applications:" + shown[0];
            const list = tasksModel.launcherList.map(String).map(u => u === url ? appUrl : u);
            const next = Object.assign({}, stacks);
            delete next[sid];
            stacks = next;
            rebuild();
            save(next);
            tasksModel.launcherList = list.filter((u, i) => list.indexOf(u) === i);
        }
    }

    function setBaseApp(sid: string, appId: string): void {
        const d = stacks[sid];
        if (!d || d.baseapp === appId) {
            return;
        }
        replaceAnchor(sid, appId ? "applications:" + appId : anchorPrefix + sid + ".desktop",
                      () => edit(sid, { baseapp: appId, apps: appId && d.apps.indexOf(appId) < 0 ? [appId].concat(d.apps) : d.apps }));
    }

    // Swap a stack's anchor in the launcher list (same slot), then apply `then`.
    function replaceAnchor(sid: string, newUrl: string, then: var): void {
        if (readOnly) {
            return;   // see load()
        }
        const old = anchorUrl(sid);
        const list = tasksModel.launcherList.map(String).map(u => roleOf(u)?.sid === sid && roleOf(u)?.role === "anchor" ? newUrl : u);
        if (list.indexOf(newUrl) < 0) {
            list.push(newUrl);
        }
        then();
        tasksModel.launcherList = arrange(list.filter((u, i) => list.indexOf(u) === i));
    }

    // Middle-click on an app in an open stack. Not the base app: its icon is the stack itself.
    function removeFromStack(sid: string, appId: string): void {
        const d = stacks[sid];
        if (!d || !appId || d.baseapp === appId) {
            return;
        }
        if (liveOrder) {
            saveOrder();   // a reorder in progress first
        }
        removeApp(sid, appId);
    }
    function dropLauncher(url: string): void {
        const list = tasksModel.launcherList.map(String);
        const id = helper.desktopId(url);
        const next = list.filter(u => helper.desktopId(u) !== id || roleOf(u));
        if (next.length !== list.length) {
            tasksModel.launcherList = next;
        }
    }

    // Move an item one slot in the stack's custom order (scroll in the open stack).
    function moveItem(sid: string, appId: string, delta: int): void {
        const d = stacks[sid];
        if (!d) {
            return;
        }
        const order = items(sid);
        const i = order.indexOf(appId);
        const j = i + delta;
        if (i < 0 || j < 0 || j >= order.length) {
            return;
        }
        order.splice(j, 0, order.splice(i, 1)[0]);
        editOrder(sid, { sort: "custom", order: order });
    }

    // Drag an app onto another icon: onto a stack, the app joins it; onto a plain app, the two
    // become a new stack with that app as its base. While a drag hovers the middle of a
    // possible target, dropTask/dropSid/dropApp say what would happen (Task.qml shows it).
    property Item dropTask: null
    property string dropSid: ""     // the target stack ("" = a new stack on dropTask's app)
    property string dropApp: ""
    // The app a task (or a dragged url) stands for, if it can join a stack ("" if not).
    function appOfTask(t: Item): string {
        if (!t || t.kstackAnchor) {
            return "";   // a stack doesn't go into a stack
        }
        const url = t.model.LauncherUrlWithoutIcon;
        const app = t.model.IsLauncher ? helper.desktopId(url) : appFor(url, t.model.AppId);
        return exists(app) ? app : "";
    }
    function appOfUrls(urls: var): string {
        if (!urls || urls.length !== 1) {
            return "";
        }
        const app = helper.desktopId(urls[0]);
        return exists(app) ? app : "";
    }
    // Where a drag at `pos` (in `above`'s coordinates) over task `above` is:
    // "into" (middle of a possible target), "wait" (its edge facing the dragged task) or
    // "move" (anything else: the Task Manager's own reordering).
    function dragOver(above: Item, pos: point, app: string, source: Item): string {
        let target = false;
        if (app && above && above !== source && !above.inPopup) {
            if (above.kstackAnchor) {
                const d = stacks[above.kstack.sid];
                target = !!d && d.apps.indexOf(app) < 0;
            } else if (!above.kstack) {
                const own = appOfTask(above);
                target = !!own && own !== app;
            }
        }
        if (!target) {
            dragEnd();
            return "move";
        }
        const along = tasksRoot.vertical ? pos.y / above.height : pos.x / above.width;
        if (along > 0.25 && along < 0.75) {
            dropTask = above;
            dropSid = above.kstackAnchor ? above.kstack.sid : "";
            dropApp = app;
            return "into";
        }
        dragEnd();
        if (!source) {
            return "move";
        }
        // the edge facing the dragged task waits; crossing to the far edge reorders
        const before = source.kslot < above.kslot;
        return (before ? along <= 0.25 : along >= 0.75) ? "wait" : "move";
    }
    function dragEnd(): void {
        dropTask = null;
        dropSid = "";
        dropApp = "";
    }
    // Drop. The change is made once the drag is over (the Task Manager tidies up after a drag).
    property var pendingDrop: null
    function dropInto(): bool {
        if (!dropTask || !dropApp) {
            dragEnd();
            return false;
        }
        pendingDrop = { sid: dropSid, app: dropApp, base: dropSid ? "" : appOfTask(dropTask),
                        baseUrl: dropSid ? "" : String(dropTask.model.IsLauncher ? dropTask.model.LauncherUrlWithoutIcon : "") };
        dragEnd();
        dropTimer.restart();
        return true;
    }
    Timer {
        id: dropTimer
        interval: 50
        onTriggered: {
            const p = core.pendingDrop;
            if (!p) {
                return;
            }
            if (tasksRoot.dragSource) {
                restart();   // the drag hasn't finished yet
                return;
            }
            core.pendingDrop = null;
            let sid = p.sid;
            if (!sid) {
                sid = core.newStack(p.base, p.baseUrl);
            }
            core.addApp(sid, p.app);
            core.applyLaunchers();
        }
    }

    Timer {   // TEMP perf test: after the fan has opened, 6 notches 150 ms apart
        id: perfTimer
        property string sid
        property int n: 0
        interval: 1200
        repeat: true
        onTriggered: {
            interval = 150;
            n++;
            if (n > 6) { stop(); n = 0; interval = 1200; perfEnd.start(); console.info("kstacks-perf done"); return; }
            core.perfLog = true;
            const order = core.items(sid);
            const app = core.movingApp || order[0];
            const t0 = Date.now();
            core.wheelMove(sid, app, (n <= 2 || n >= 5) ? -120 : 120, 1, order.length);
            console.info("kstacks-perf", Date.now() % 100000, "notch", n, "took", Date.now() - t0, "ms");
        }
    }
    property bool perfLog: false
    Timer {   // TEMP: main-thread heartbeat during perf
        interval: 2; repeat: true; running: core.perfLog
        property double last: 0
        onTriggered: { const t = Date.now(); if (last && t - last > 12) console.info("kstacks-perf", t % 100000, "MAIN THREAD late by", t - last, "ms"); last = t; }
        onRunningChanged: last = 0
    }
    property string perfOff: ""
    property int perfType: -1     // TEMP: Dialog type override   // TEMP: "rot", "pill", "icon"
    Timer { id: perfEnd; interval: 2500; onTriggered: core.perfLog = false }

    // Scroll-to-reorder in an open stack (as the KWin version did it): the open view moves the
    // app at once (itemMoved), the order is saved once the wheel rests. The first notch grabs
    // the app under the pointer; further notches keep moving that same app (it slides away from
    // the pointer). upStep: index change for one notch "up"; limit: how many the view shows.
    signal itemMoved(string sid, int from, int to)
    property string movingApp: ""
    property real wheelAccum: 0
    property var liveOrder: null      // { sid, order } while a reorder isn't saved yet
    function wheelMove(sid: string, appId: string, angleDelta: real, upStep: int, limit: int): void {
        if (liveOrder && liveOrder.sid !== sid) {
            saveOrder();
        }
        if (!movingApp) {
            movingApp = appId;
            wheelAccum = 0;
        }
        moveReset.restart();
        wheelAccum += angleDelta;
        while (Math.abs(wheelAccum) >= 120) {   // one notch; touchpads add up small deltas
            const up = wheelAccum > 0;
            wheelAccum -= up ? 120 : -120;
            const order = liveOrder ? liveOrder.order : items(sid);
            const i = order.indexOf(movingApp);
            const j = i + (up ? upStep : -upStep);
            if (i < 0 || j < 0 || j >= Math.min(limit, order.length)) {
                continue;
            }
            order.splice(j, 0, order.splice(i, 1)[0]);   // in place: no bindings re-run per notch
            if (!liveOrder) {
                liveOrder = { sid: sid, order: order };
            }
            itemMoved(sid, i, j);
            // 12-17: a new app in the first place becomes the base app 0.5 s after the wheel
            // rests (baseTimer), or on save/close, not mid-scroll: swapping the taskbar anchor
            // while the fan moves cost smoothness
        }
        baseTimer.restart();
    }
    function saveOrder(): void {
        const l = liveOrder;
        liveOrder = null;
        if (l) {
            if (perfLog) console.info("kstacks-perf", Date.now() % 100000, "SAVE");
            editOrder(l.sid, { sort: "custom", order: l.order });
            const d = stacks[l.sid];
            if (d && d.baseapp && l.order.length && l.order[0] !== d.baseapp) {
                setBaseApp(l.sid, l.order[0]);   // a new app in the first place: the new base app
            }
        }
    }
    Timer {   // the base app follows the first place 0.2 s after the wheel rests
        id: baseTimer
        interval: 200
        onTriggered: {
            const l = core.liveOrder;
            const d = l ? core.stacks[l.sid] : null;
            if (d && d.baseapp && l.order.length && l.order[0] !== d.baseapp) {
                core.setBaseApp(l.sid, l.order[0]);
            }
        }
    }
    Timer {
        id: moveReset
        interval: 1000
        onTriggered: {
            core.movingApp = "";
            core.saveOrder();
        }
    }
    // the open stack closed: save at once
    function viewClosed(): void {
        moveReset.stop();
        movingApp = "";
        saveOrder();
    }

    // A new stack. With an app: that app is its base app and it takes the app's place.
    function newStack(baseApp: string, afterUrl: string): string {
        if (readOnly) {
            return "";   // see load()
        }
        const sid = newId();
        const next = Object.assign({}, stacks);
        next[sid] = normalize({ baseapp: baseApp || "", apps: baseApp ? [baseApp] : [] });
        stacks = next;
        rebuild();
        const list = tasksModel.launcherList.map(String);
        const url = anchorUrl(sid);
        // the base app may be pinned in another form (preferred://filemanager, a .desktop path)
        if (list.indexOf(url) < 0 && !(baseApp && list.some(u => helper.desktopId(u) === baseApp))) {
            const at = afterUrl ? list.indexOf(afterUrl) : -1;
            list.splice(at >= 0 ? at + 1 : list.length, 0, url);
        }
        commit(next);
        tasksModel.launcherList = arrange(list);
        return sid;
    }

    // Remove a stack. Its base app stays pinned as a normal launcher; its other apps' hidden
    // launchers go (running ones keep running).
    function removeStack(sid: string): void {
        if (readOnly) {
            return;   // see load()
        }
        const d = stacks[sid];
        if (!d) {
            return;
        }
        if (popup && popup.sid === sid) {
            popup.dismiss();
        }
        const gone = members(sid).map(a => "applications:" + a).concat([anchorPrefix + sid + ".desktop"]);
        const next = Object.assign({}, stacks);
        delete next[sid];
        stacks = next;
        rebuild();
        save(next);
        tasksModel.launcherList = tasksModel.launcherList.map(String).filter(u => gone.indexOf(u) < 0);
    }

    // ------------------------------------------------------------------ one-off import

    // Stacks of the earlier KWin-script version (data/kstacks.conf), given as its JSON text:
    // imported when this widget has none yet.
    function importJson(text: string): int {
        let raw = {};
        try {
            raw = JSON.parse(text) || {};
        } catch (e) {
            return 0;
        }
        const next = Object.assign({}, stacks);
        let n = 0;
        for (const sid in raw) {
            if (!next[sid]) {
                next[sid] = normalize(raw[sid]);
                n++;
            }
        }
        commit(next);
        return n;
    }
}
