import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services
import "../Features.js" as Features

// Utilities daemon (target "vors-utilities"): clipboard tools, shelf, quick toggles, quit apps, keep awake,
// displays, bluetooth-on-sleep, plus the cleaning / dimming / radial overlays (utilities/*.qml).
Scope {
    id: root
    property var pluginService: null
    property string pluginId: "vorsShell"
    property var popoutService: null

    readonly property string rev: "?r=" + (PluginService._componentRevisions["vorsShell"] || 0)
    readonly property var bins: PluginService.globalVars["vorsShell"]?.bins ?? ({})
    property bool dry: false   // test hook: log destructive commands instead of running them

    // ---- helpers -------------------------------------------------------------------------------------------
    function cfg(k, d) {
        return pluginService ? pluginService.loadPluginData(pluginId, "utilities." + k, d) : d;
    }
    function put(k, v) {
        pluginService?.savePluginData(pluginId, "utilities." + k, v);
    }
    function on(id) {
        return Features.isEnabled(pluginService, id, bins);
    }
    function have(b) {
        return bins[b] === true;
    }
    function run(argv) {
        if (dry) {
            console.info("VorsShell utilities [dry]:", argv.join(" "));
            return;
        }
        Quickshell.execDetached(argv);
    }
    function dms(...args) {
        run(["dms", "ipc", "call"].concat(args));
    }
    function toast(msg, detail) {
        ToastService.showInfo(msg, detail || "");
    }
    function words(s) {
        return String(s || "").split(/[,\s]+/).map(x => x.toLowerCase()).filter(x => x);
    }

    // ---- clipboard: clean URL, auto clear, paste plain -------------------------------------------------------
    readonly property var tracked: ["fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "mc_cid", "mc_eid", "igshid", "twclid", "ttclid", "li_fat_id", "mkt_tok", "_hsenc", "_hsmi", "__twitter_impression", "fb_action_ids", "fb_action_types", "fb_source", "mibextid"]
    readonly property var hostTracked: ({
            "youtube.com": ["si", "pp", "feature", "kw"],
            "youtu.be": ["si", "pp", "feature", "kw"],
            "twitter.com": ["s", "t", "cn", "src", "refsrc", "ref_src", "ref_url"],
            "x.com": ["s", "t", "cn", "src", "refsrc", "ref_src", "ref_url"],
            "instagram.com": ["igsh"],
            "spotify.com": ["si"],
            "reddit.com": ["correlation_id", "ref_campaign", "ref_source", "rdt", "share_id", "_branch_match_id", "$deep_link", "$3p", "$original_url"],
            "tiktok.com": ["u_code", "preview_pb", "_d", "_t", "_r", "timestamp", "user_id", "share_app_name", "share_iid"],
            "bilibili.com": ["spm_id_from", "from_spmid", "from_source", "share_source", "share_from", "share_medium", "share_plat", "share_tag", "share_session_id", "msource", "refer_from", "seid", "unique_k", "vd_source", "plat_id", "buvid", "bbid", "up_id", "is_story_h5", "timestamp", "ts", "visit_id", "session_id", "broadcast_type", "is_room_feed"],
            "xiaohongshu.com": ["xhsshare", "author_share", "xsec_source", "share_from_user_hidden", "shareredid", "share_id", "exsource", "app_version", "app_platform", "apptime", "appuid"]
        })

    // -> {url, removed:[names]} or null when text is not a single http(s) URL.
    function cleanUrl(text) {
        const t = String(text).trim();
        const m = /^https?:\/\/(?:[^\/?#@]*@)?(\[[^\]]*\]|[^\/?#:]+)/i.exec(t);
        if (!m || /\s/.test(t))
            return null;
        const host = m[1].toLowerCase();
        const hashAt = t.indexOf("#");
        const body = hashAt < 0 ? t : t.slice(0, hashAt);
        const frag = hashAt < 0 ? "" : t.slice(hashAt);
        const q = body.indexOf("?");
        if (q < 0)
            return {
                url: t,
                removed: []
            };
        const extra = words(cfg("cleanUrl.extra", ""));
        const perHost = Object.keys(hostTracked).filter(h => host === h || host.endsWith("." + h)).reduce((a, h) => a.concat(hostTracked[h]), []);
        const removed = [];
        const kept = body.slice(q + 1).split("&").filter(pair => {
            let n = pair.split("=")[0];
            try {
                n = decodeURIComponent(n);
            } catch (e) {}
            const l = n.toLowerCase();
            if (!(l.startsWith("utm_") || tracked.includes(l) || extra.includes(l) || perHost.includes(l)))
                return true;
            if (!removed.includes(n))
                removed.push(n);
            return false;
        });
        if (!removed.length)
            return {
                url: t,
                removed: []
            };
        return {
            url: body.slice(0, q) + (kept.length ? "?" + kept.join("&") : "") + frag,
            removed: removed
        };
    }

    function copyText(s) {
        run(["dms", "cl", "copy", s]);
    }

    // Reads clipboard text (async) and hands it to cb.
    function readClipboard(cb) {
        Proc.runCommand("vors.util.paste", ["dms", "cl", "paste"], (out, code) => cb(code === 0 ? out : ""), 0, 3000);
    }

    function doCleanUrl(silent) {
        readClipboard(txt => {
            const r = cleanUrl(txt);
            if (!r) {
                if (!silent)
                    toast("Clipboard is not a URL");
            } else if (!r.removed.length) {
                if (!silent)
                    toast("URL already clean");
            } else {
                copyText(r.url);
                toast("URL cleaned", "Removed: " + r.removed.join(", "));
            }
        });
    }

    function pastePlain() {
        readClipboard(txt => {
            if (!txt || txt.length > 200000)
                return;
            copyText(txt);
            ClipboardService.sendPasteKeystroke();   // picks ctrl+shift+v for terminals
        });
    }

    function clearClipboard() {
        // ponytail: no wl-copy on this host; `dms cl copy " "` replaces the selection, history is untouched.
        run(["dms", "cl", "copy", " "]);
    }

    property bool watchSkipFirst: true
    readonly property bool wantWatch: _tick >= 0 && have("dms") && ((on("autoClear") && cfg("autoClear.delay", 0) > 0) || (on("cleanUrl") && cfg("cleanUrl.auto", false)))
    Process {
        id: watcher
        command: ["dms", "cl", "watch", "--json"]
        running: root.wantWatch
        onRunningChanged: if (running)
            root.watchSkipFirst = true
        onExited: if (root.wantWatch)
            watchRestart.start()
        stdout: SplitParser {
            onRead: line => root.onClip(line)
        }
    }
    Timer {
        id: watchRestart
        interval: 10000
        onTriggered: watcher.running = root.wantWatch
    }
    Timer {
        id: clearTimer
        onTriggered: if (root.cfg("autoClear.delay", 0) > 0)
            root.clearClipboard()
    }
    function onClip(line) {
        if (watchSkipFirst) {   // first event is the current clipboard, not a change
            watchSkipFirst = false;
            return;
        }
        if (line.length > 500000)
            return;   // images: not worth parsing
        let ev;
        try {
            ev = JSON.parse(line);
        } catch (e) {
            return;
        }
        if (!ev.data || !String(ev.data).trim() || !String(ev.mimeType).startsWith("text/"))
            return;
        if (on("cleanUrl") && cfg("cleanUrl.auto", false)) {
            const r = cleanUrl(ev.data);
            if (r && r.removed.length) {
                copyText(r.url);
                toast("URL cleaned", "Removed: " + r.removed.join(", "));
                return;
            }
        }
        const d = cfg("autoClear.delay", 0);
        if (on("autoClear") && d > 0) {
            clearTimer.interval = d * 1000;
            clearTimer.restart();
        }
    }

    // ---- lock / sleep: auto clear + bluetooth -------------------------------------------------------------
    property bool btWeTurnedOff: cfg("bt.off", false) === true
    Connections {
        target: SessionService
        function onSessionLocked() {
            if (root.on("autoClear") && root.cfg("autoClear.onLock", false))
                root.clearClipboard();
        }
        function onPreparingForSleepChanged() {
            root.sleepEvent(SessionService.preparingForSleep);
        }
    }
    function sleepEvent(sleeping) {
        if (sleeping) {
            if (on("autoClear") && cfg("autoClear.onSleep", false))
                clearClipboard();
            if (on("btOnSleep") && have("bluetoothctl"))
                Proc.runCommand("vors.util.btshow", ["bluetoothctl", "show"], (out, code) => {
                    if (code === 0 && /Powered:\s*yes/.test(out) && !btWeTurnedOff) {
                        btWeTurnedOff = true;
                        put("bt.off", true);
                        run(["bluetoothctl", "power", "off"]);
                    }
                }, 0, 3000);
        } else if (btWeTurnedOff) {   // only restore what we turned off
            btWeTurnedOff = false;
            put("bt.off", false);
            run(["bluetoothctl", "power", "on"]);
        }
    }

    // ---- shelf ---------------------------------------------------------------------------------------------
    function shelf() {
        const s = cfg("shelf", []);
        return Array.isArray(s) ? s : [];
    }
    function shelfAdd(v) {
        const s = String(v).trim();
        if (!s)
            return;
        const kind = s.startsWith("file://") || s.startsWith("/") ? "file" : /^https?:\/\//i.test(s) ? "url" : "text";
        const value = s.startsWith("file://") ? decodeURIComponent(s.slice(7)) : s;
        put("shelf", shelf().filter(i => i.value !== value).concat([{
                    kind: kind,
                    value: value,
                    ts: Date.now()
                }]).slice(-100));
    }
    function shelfRemove(i) {
        const s = shelf();
        if (i >= 0 && i < s.length) {
            s.splice(i, 1);
            put("shelf", s);
        }
    }
    function shelfCopy(i) {
        const it = shelf()[i];
        if (it)
            copyText(it.value);
    }
    function shelfOpen(i) {
        const it = shelf()[i];
        if (it && it.kind !== "text")
            Quickshell.execDetached(["xdg-open", it.value]);
    }

    // ---- quick toggles ---------------------------------------------------------------------------------------
    function ejectDisks() {
        if (!have("udisksctl"))
            return toast("Eject needs udisksctl");
        Proc.runCommand("vors.util.lsblk", ["lsblk", "-J", "-o", "PATH,TYPE,HOTPLUG,MOUNTPOINT,PKNAME"], (out, code) => {
            let devs = [];
            try {
                devs = JSON.parse(out).blockdevices;
            } catch (e) {}
            const flat = [];
            const walk = (d, parent) => {
                flat.push({
                    d: d,
                    parent: parent
                });
                (d.children || []).forEach(c => walk(c, d));
            };
            devs.forEach(d => walk(d, null));
            const mounted = flat.filter(x => x.d.hotplug && x.d.mountpoint);
            const disks = {};
            mounted.forEach(x => disks[x.parent ? x.parent.path : x.d.path] = true);
            const cmds = mounted.map(x => ["udisksctl", "unmount", "-b", x.d.path]).concat(Object.keys(disks).map(p => ["udisksctl", "power-off", "-b", p]));
            if (!cmds.length)
                return toast("No removable disks mounted");
            const step = i => {
                if (i >= cmds.length)
                    return toast("Ejected " + Object.keys(disks).length + " disk(s)");
                if (dry) {
                    console.info("VorsShell utilities [dry]:", cmds[i].join(" "));
                    return step(i + 1);
                }
                Proc.runCommand("vors.util.eject" + i, cmds[i], () => step(i + 1), 0, 20000);
            };
            step(0);
        }, 0, 5000);
    }
    function emptyTrash() {
        if (dry)
            return console.info("VorsShell utilities [dry]: TrashService.requestEmptyTrash");
        TrashService.requestEmptyTrash();   // DMS shows its own confirmation dialog
    }

    // ---- quit apps ---------------------------------------------------------------------------------------------
    function appList() {
        const g = {};
        (NiriService.windows || []).forEach(w => {
            const k = w.app_id || "?";
            if (k === "dev.duxlabs.shell")
                return;   // never offer to quit the shell itself
            g[k] = g[k] || {
                appId: k,
                pid: w.pid,
                ids: [],
                title: w.title || "",
                focused: false
            };
            g[k].ids.push(w.id);
            g[k].focused = g[k].focused || w.is_focused === true;
        });
        return Object.keys(g).sort().map(k => g[k]);
    }
    function closeIds(ids) {
        ids.forEach(id => run(["niri", "msg", "action", "close-window", "--id", String(id)]));
    }
    function quitApp(appId) {
        const a = appList().find(x => x.appId === appId);
        if (!a)
            return false;
        closeIds(a.ids);
        return true;
    }
    function killApp(appId) {
        const a = appList().find(x => x.appId === appId);
        if (!a || !(a.pid > 1))
            return false;
        run(["kill", String(a.pid)]);
        return true;
    }
    function quitAll(keepFocused) {
        const apps = appList().filter(a => !(keepFocused && a.focused));
        apps.forEach(a => closeIds(a.ids));
        return apps.length;
    }

    // ---- keep awake -------------------------------------------------------------------------------------------
    property bool kaManual: false
    property real kaEnd: 0          // epoch ms, 0 = until stopped
    property string kaWhat: ""      // current systemd-inhibit --what, "" = off
    property string kaReason: ""
    property int _tick: 0

    function kaEval() {
        dry = cfg("dryRun", false) === true;
        _tick++;   // re-evaluates config-dependent bindings (wantWatch) cheaply
        let why = "";
        if (on("keepAwake") && have("systemd-inhibit")) {
            if (kaManual && kaEnd > 0 && Date.now() >= kaEnd)
                kaManual = false;
            const apps = words(cfg("ka.apps", ""));
            const running = apps.length && (NiriService.windows || []).some(w => apps.includes(String(w.app_id).toLowerCase()));
            if (kaManual)
                why = kaEnd > 0 ? "timer" : "manual";
            else if (running)
                why = "app running";
            else if (cfg("ka.ac", false) && BatteryService.isPluggedIn && BatteryService.batteryAvailable)
                why = "on AC";
            else if (cfg("ka.external", false) && Quickshell.screens.some(s => !/^(eDP|LVDS|DSI)/i.test(s.name)))
                why = "external display";
        }
        const what = why ? "idle:sleep" + (cfg("ka.lid", false) ? ":handle-lid-switch" : "") : "";
        kaReason = why;
        if (what === kaWhat)
            return;
        kaWhat = what;
        inhibitor.running = false;    // onExited starts the new spec
        if (!inhibitor.running)
            kaStart.restart();
        publish();
    }
    function keepAwake(minutes) {
        kaManual = true;
        kaEnd = minutes > 0 ? Date.now() + minutes * 60000 : 0;
        kaEval();
    }
    function keepAwakeStop() {
        kaManual = false;
        kaEval();
    }
    Process {
        id: inhibitor
        command: ["systemd-inhibit", "--what=" + root.kaWhat, "--who=VorsShell", "--why=Keep awake (" + root.kaReason + ")", "--mode=block", "sleep", "infinity"]
        onExited: kaStart.restart()
    }
    Timer {
        id: kaStart
        interval: 300
        onTriggered: inhibitor.running = root.kaWhat !== ""
    }
    Timer {
        interval: 5000
        running: true
        repeat: true
        onTriggered: root.kaEval()
    }
    Connections {
        target: root.pluginService
        function onPluginDataChanged() {
            root.kaEval();
        }
    }

    // ---- displays ---------------------------------------------------------------------------------------------
    property var dim: cfg("dim", {})            // {outputName: 0..80 percent of black}
    property string focusedOutput: NiriService.currentOutput
    function setDim(name, pct) {
        const d = Object.assign({}, dim);
        d[name] = Math.max(0, Math.min(80, Math.round(pct)));
        dim = d;
        put("dim", d);
    }
    // frac: 1 = full step (1/16), 0.5 = half, 0.25 = quarter; dir: +1/-1. Hardware if present, else software dimming.
    function brightnessStep(dir, frac) {
        const step = 100 / 16 * frac * dir;
        const dev = BrightnessService.getDefaultDevice?.() || BrightnessService.currentDevice;
        if (BrightnessService.brightnessAvailable && dev && !String(dev).startsWith("leds:")) {
            const cur = BrightnessService.getDeviceBrightness(dev);
            BrightnessService.setBrightness(Math.max(1, Math.min(100, cur + step)), dev);
        } else {
            const o = focusedOutput || Quickshell.screens[0]?.name;
            if (o)
                setDim(o, (dim[o] || 0) - step);
        }
    }
    function monitorVolume(pct) {
        if (!have("ddcutil"))
            return toast("Monitor volume needs ddcutil");
        run(["ddcutil", "setvcp", "62", String(Math.max(0, Math.min(100, Math.round(pct))))]);
    }
    function monitorVolumeStep(delta) {
        if (!have("ddcutil"))
            return toast("Monitor volume needs ddcutil");
        Proc.runCommand("vors.util.ddcget", ["ddcutil", "getvcp", "62", "--brief"], (out, code) => {
            const m = /^VCP 62 C (\d+)/m.exec(out);
            if (m)
                monitorVolume(parseInt(m[1]) + delta);
        }, 0, 8000);
    }

    // ---- cleaning mode -----------------------------------------------------------------------------------------
    property bool cleaning: false
    property string cleaningMode: "black"
    function cleaningStart(mode) {
        if (!on("cleaningMode"))
            return;
        cleaningMode = mode === "indicator" || mode === "black" ? mode : cfg("cleaning.mode", "black");
        cleaning = true;
        cleaningTimer.interval = Math.max(3, cfg("cleaning.timeout", 600)) * 1000;   // safety exit
        cleaningTimer.restart();
        publish();
    }
    function cleaningStop() {
        cleaning = false;
        cleaningTimer.stop();
        publish();
    }
    Timer {
        id: cleaningTimer
        onTriggered: root.cleaningStop()
    }

    // ---- radial menu -------------------------------------------------------------------------------------------
    property bool radialOpen: false
    property string radialProfile: ""
    readonly property var defaultRadial: ({
            "default": [
                {
                    label: "Lock",
                    icon: "lock",
                    type: "ipc",
                    value: "lock lock"
                },
                {
                    label: "Theme",
                    icon: "contrast",
                    type: "ipc",
                    value: "vors-utilities toggleTheme"
                },
                {
                    label: "Do not disturb",
                    icon: "do_not_disturb_on",
                    type: "ipc",
                    value: "vors-utilities toggleDnd"
                },
                {
                    label: "Clipboard",
                    icon: "content_paste",
                    type: "ipc",
                    value: "clipboard toggle"
                },
                {
                    label: "Scratchpad",
                    icon: "sticky_note_2",
                    type: "ipc",
                    value: "vors-utilities scratchpad"
                },
                {
                    label: "Keep awake",
                    icon: "coffee",
                    type: "ipc",
                    value: "vors-utilities keepAwakeToggle"
                },
                {
                    label: "More",
                    icon: "more_horiz",
                    type: "submenu",
                    children: [
                        {
                            label: "Clean mode",
                            icon: "cleaning_services",
                            type: "ipc",
                            value: "vors-utilities cleaningStart"
                        },
                        {
                            label: "Clean URL",
                            icon: "link",
                            type: "ipc",
                            value: "vors-utilities cleanUrl"
                        },
                        {
                            label: "Plain paste",
                            icon: "text_fields",
                            type: "ipc",
                            value: "vors-utilities pastePlain"
                        },
                        {
                            label: "Quit others",
                            icon: "close",
                            type: "ipc",
                            value: "vors-utilities quitAllButFocused"
                        }
                    ]
                }
            ]
        })
    function radialProfiles() {
        try {
            const p = JSON.parse(cfg("radial.json", "") || "null");
            if (p && typeof p === "object" && Object.keys(p).length)
                return p;
        } catch (e) {
            console.warn("VorsShell utilities: bad radial.json:", e);
        }
        return defaultRadial;
    }
    function radialItems() {
        const p = radialProfiles();
        return p[radialProfile] || p[cfg("radial.profile", "default")] || p[Object.keys(p)[0]] || [];
    }
    function radialStart(profile) {
        if (!on("radialMenu"))
            return;
        radialProfile = profile || "";
        radialOpen = true;
        radialTimer.restart();
    }
    function radialClose() {
        radialOpen = false;
        radialTimer.stop();
    }
    function radialRun(item) {
        radialClose();
        const v = String(item.value || "");
        if (item.type === "ipc")
            dms(...v.split(/\s+/).filter(x => x));
        else if (item.type === "command")
            run(["sh", "-c", v]);   // user-authored config string, passed as one argument
        else if (item.type === "app")
            (DesktopEntries.heuristicLookup(v) || DesktopEntries.byId(v))?.execute();
    }
    Timer {
        id: radialTimer
        interval: 20000   // safety exit
        onTriggered: root.radialClose()
    }

    // ---- state for the tab -------------------------------------------------------------------------------------
    function publish() {
        PluginService.setGlobalVar("vorsShell", "util", {
            keepAwake: kaWhat !== "",
            keepAwakeReason: kaReason,
            keepAwakeEnd: kaEnd,
            cleaning: cleaning
        });
    }

    // ---- overlays ----------------------------------------------------------------------------------------------
    Component.onCompleted: {
        kaEval();
        publish();
        for (const n of ["CleaningOverlay", "DimOverlay", "RadialOverlay"]) {
            const c = Qt.createComponent(Qt.resolvedUrl("../utilities/overlay/") + n + ".qml" + rev);
            if (c.status !== Component.Ready || !c.createObject(root, {
                d: root
            }))
                console.warn("VorsShell utilities:", n, "failed:", c.errorString());
        }
    }

    // ---- IPC ---------------------------------------------------------------------------------------------------
    IpcHandler {
        target: "vors-utilities"

        function status(): string {
            return JSON.stringify({
                keepAwake: root.kaWhat,
                reason: root.kaReason,
                cleaning: root.cleaning,
                dim: root.dim,
                shelf: root.shelf().length,
                bluetoothOffByUs: root.btWeTurnedOff
            });
        }
        function openTab(): string {
            PluginService.setGlobalVar("vorsShell", "openTab", {
                name: "utilities",
                n: (PluginService.getGlobalVar("vorsShell", "openTab", {}).n || 0) + 1
            });
            return "ok";
        }
        // clipboard
        function clipboardHistory(): string {
            root.dms("clipboard", "toggle");
            return "ok";
        }
        function pastePlain(): string {
            root.pastePlain();
            return "ok";
        }
        function cleanUrl(): string {
            root.doCleanUrl(false);
            return "ok";
        }
        function clearClipboard(): string {
            root.clearClipboard();
            return "ok";
        }
        function pinLatestClipboard(): string {
            Proc.runCommand("vors.util.hist", ["dms", "cl", "history", "--json"], (out, code) => {
                try {
                    const e = JSON.parse(out).find(x => !x.pinned);
                    if (e)
                        ClipboardService.pinEntry(e);
                } catch (x) {}
            }, 0, 3000);
            return "ok";
        }
        // shelf
        function shelfAdd(textOrPath: string): string {
            root.shelfAdd(textOrPath);
            return "ok";
        }
        function shelfRemove(index: int): string {
            root.shelfRemove(index);
            return "ok";
        }
        function shelfCopy(index: int): string {
            root.shelfCopy(index);
            return "ok";
        }
        function shelfOpen(index: int): string {
            root.shelfOpen(index);
            return "ok";
        }
        function shelfClear(): string {
            root.put("shelf", []);
            return "ok";
        }
        function shelfList(): string {
            return JSON.stringify(root.shelf());
        }
        // toggles
        function toggleTheme(): string {
            root.dms("theme", "toggle");
            return "ok";
        }
        function toggleDnd(): string {
            root.dms("notifications", "toggleDoNotDisturb");
            return "ok";
        }
        function lockScreen(): string {
            root.dms("lock", "lock");
            return "ok";
        }
        function ejectDisks(): string {
            root.ejectDisks();
            return "ok";
        }
        function emptyTrash(): string {
            root.emptyTrash();
            return "confirmation requested";
        }
        function scratchpad(): string {
            root.dms("notepad", "toggle");
            return "ok";
        }
        // keep awake
        function keepAwake(minutes: int): string {
            root.keepAwake(minutes);
            return "ok";
        }
        function keepAwakeToggle(): string {
            if (root.kaManual)
                root.keepAwakeStop();
            else
                root.keepAwake(0);
            return root.kaManual ? "on" : "off";
        }
        function keepAwakeStop(): string {
            root.keepAwakeStop();
            return "ok";
        }
        // quit apps
        function quitList(): string {
            return JSON.stringify(root.appList());
        }
        function quitApp(appId: string): string {
            return root.quitApp(appId) ? "ok" : "not running";
        }
        function killApp(appId: string): string {
            return root.killApp(appId) ? "ok" : "not running";
        }
        function quitAll(): string {
            return "closed " + root.quitAll(false);
        }
        function quitAllButFocused(): string {
            return "closed " + root.quitAll(true);
        }
        // radial
        function radial(profile: string): string {
            root.radialStart(profile);
            return "ok";
        }
        function radialClose(): string {
            root.radialClose();
            return "ok";
        }
        // cleaning
        function cleaningStart(mode: string): string {
            root.cleaningStart(mode);
            return "ok";
        }
        function cleaningStop(): string {
            root.cleaningStop();
            return "ok";
        }
        function cleaningToggle(): string {
            if (root.cleaning)
                root.cleaningStop();
            else
                root.cleaningStart("");
            return "ok";
        }
        // displays
        function brightnessUp(size: string): string {
            root.brightnessStep(1, size === "half" ? 0.5 : size === "quarter" ? 0.25 : 1);
            return "ok";
        }
        function brightnessDown(size: string): string {
            root.brightnessStep(-1, size === "half" ? 0.5 : size === "quarter" ? 0.25 : 1);
            return "ok";
        }
        function dim(percent: int, output: string): string {
            root.setDim(output || root.focusedOutput || Quickshell.screens[0]?.name, percent);
            return "ok";
        }
        function monitorVolume(percent: int): string {
            root.monitorVolume(percent);
            return "ok";
        }
        function monitorVolumeStep(delta: int): string {
            root.monitorVolumeStep(delta);
            return "ok";
        }
        // set a utilities.* setting from a script: config autoClear.delay 30
        function config(key: string, jsonValue: string): string {
            try {
                root.put(key, JSON.parse(jsonValue));
                return "ok";
            } catch (e) {
                return "bad json";
            }
        }
        // test hook for the bluetooth-on-sleep logic (true = going to sleep)
        function sleepEvent(sleeping: string): string {
            root.sleepEvent(sleeping === "true");
            return "ok";
        }
    }
}
