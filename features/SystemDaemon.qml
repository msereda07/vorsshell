import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services
import "../Features.js" as Features

// System daemon: one python sampler (scripts/sys-mon) feeds readouts, alerts and the System tab; the fan helper (scripts/sys-fanctl)
// owns fan control. Global vars sysSample/sysHist/sysInfo (sysInfo.fan = fan view). Exposes IpcHandler "vors-system".
Scope {
    id: root
    property var pluginService: null
    property string pluginId: "vorsShell"
    property var popoutService: null

    readonly property string dir: Qt.resolvedUrl("..").toString().replace("file://", "")
    readonly property var gv: PluginService.globalVars["vorsShell"] ?? ({})
    readonly property var bins: gv.bins ?? null
    readonly property bool watched: gv.sysWatch === true
    readonly property bool liteWatched: (gv.sysLite || 0) > 0   // island Status page: sample only, no processes/GPU
    readonly property var readoutNames: ["cpu", "mem", "gpu", "temp", "net", "battery", "fan"]

    function cfg(k, d) { return pluginService ? pluginService.loadPluginData("vorsShell", "system." + k, d) : d }
    function on(id) { return Features.isEnabled(pluginService, id, bins) }
    function set(k, v) { pluginService?.savePluginData("vorsShell", "system." + k, v) }

    property var sample: null
    property var hist: ({ cpu: [], mem: [], gpu: [], rx: [], tx: [], temp: [] })
    property var info: ({ publicIp: "", speed: null, speedBusy: false, fan: { state: "off" } })
    readonly property int histLen: 120

    function pushInfo(patch) {
        info = Object.assign({}, info, patch);
        PluginService.setGlobalVar("vorsShell", "sysInfo", info);
    }

    // ---- sampler ----
    readonly property bool wantSampler: on("monitor") || on("barReadouts") || on("alerts") || on("network")
    readonly property bool wantGpu: wantSampler && (cfg("readouts", []).indexOf("gpu") >= 0)

    Process {
        id: sampler
        running: root.wantSampler
        command: ["python3", "-I", root.dir + "scripts/sys-mon", "2"]
        stdinEnabled: true
        stdout: SplitParser {
            onRead: line => root.onSample(line)
        }
        onStarted: {
            write("full " + (root.watched ? 1 : 0) + "\n");
            write("gpu " + (root.wantGpu ? 1 : 0) + "\n");
        }
        onExited: code => { if (root.wantSampler) console.warn("VorsShell system: sampler exited", code) }
    }
    onWatchedChanged: if (sampler.running) sampler.write("full " + (watched ? 1 : 0) + "\n")
    onWantGpuChanged: if (sampler.running) sampler.write("gpu " + (wantGpu ? 1 : 0) + "\n")

    function push(a, v) {
        a.push(v);
        if (a.length > histLen) a.shift();
    }

    function cpuTemp(temps) {
        for (const n of ["k10temp", "coretemp", "zenpower", "cpu_thermal"]) {
            const t = temps.filter(x => x.name === n && /tctl|tdie|package|cpu|temp1/i.test(x.label))[0];
            if (t) return t.c;
        }
        return temps.length ? Math.max(...temps.map(t => t.c)) : null;
    }

    function onSample(line) {
        let s;
        try { s = JSON.parse(line); } catch (e) { return; }
        s.cpuTemp = cpuTemp(s.temps);
        s.memUsedPct = s.mem.total ? 100 * (1 - s.mem.avail / s.mem.total) : 0;
        sample = s;
        push(hist.cpu, s.cpu);
        push(hist.mem, s.memUsedPct);
        push(hist.gpu, s.gpu && s.gpu[0] ? s.gpu[0].util || 0 : 0);
        push(hist.rx, s.net.rx);
        push(hist.tx, s.net.tx);
        push(hist.temp, s.cpuTemp || 0);
        if (watched || liteWatched)
            PluginService.setGlobalVar("vorsShell", "sysSample", s);
        if (watched)
            PluginService.setGlobalVar("vorsShell", "sysHist", Object.assign({}, hist));
        publishReadouts();
        evalAlerts(s);
    }

    // ---- readouts ----
    function bar(p) { return "▁▂▃▄▅▆▇█"[Math.max(0, Math.min(7, Math.floor(p / 12.5)))] }
    function rate(b) {
        if (b >= 1e6) return (b / 1e6).toFixed(1) + "M";
        if (b >= 1e3) return Math.round(b / 1e3) + "K";
        return Math.round(b) + "B";
    }
    function dur(sec) { return Math.floor(sec / 3600) + "h" + String(Math.floor(sec % 3600 / 60)).padStart(2, "0") }

    function readout(n, s, bars) {
        const b = bars ? (p => " " + bar(p)) : (p => "");
        switch (n) {
        case "cpu": return "CPU " + Math.round(s.cpu) + "%" + b(s.cpu);
        case "mem": return "MEM " + Math.round(s.memUsedPct) + "%" + b(s.memUsedPct);
        case "gpu": return s.gpu && s.gpu[0] && s.gpu[0].util !== null ? "GPU " + Math.round(s.gpu[0].util) + "%" + b(s.gpu[0].util) : "";
        case "temp": return s.cpuTemp !== null ? Math.round(s.cpuTemp) + "°C" : "";
        case "net": return "↓" + rate(s.net.rx) + " ↑" + rate(s.net.tx);
        case "battery": return s.battery ? "BAT " + Math.round(s.battery.pct) + "%" + (s.battery.eta ? " " + dur(s.battery.eta) : "") : "";
        case "fan": return fanReadout(s);
        }
        return "";
    }

    function publishReadouts() {
        const sel = on("barReadouts") ? cfg("readouts", []) : [];
        const bars = cfg("readoutBars", false);
        const out = sample ? sel.map(n => readout(n, sample, bars)).filter(x => x) : [];
        if (info.fan?.failsafe && sel.indexOf("fan") < 0)
            out.push("FAN FAILSAFE");
        if (JSON.stringify(out) !== JSON.stringify(gv.readouts))
            PluginService.setGlobalVar("vorsShell", "readouts", out);
    }

    // ---- alerts: sustained gates (12 s) for cpu/temp/mem, cooldown per kind ----
    property var heldSince: ({})
    property var lastSent: ({})

    function alert(kind, title, body) {
        const now = Date.now();
        if (now - (lastSent[kind] || 0) < cfg("alert.cooldown", 15) * 60000) return;
        lastSent[kind] = now;
        Quickshell.execDetached(["dms", "notify", "-a", "VorsShell", "-i", "dialog-warning", title, body]);
    }

    function sustained(kind, cond) {
        if (!cond) { delete heldSince[kind]; return false; }
        const now = Date.now();
        if (!heldSince[kind]) heldSince[kind] = now;
        return now - heldSince[kind] >= 12000;
    }

    function evalAlerts(s) {
        if (!on("alerts")) return;
        const cpu = cfg("alert.cpu", false), t = cfg("alert.temp", false), m = cfg("alert.mem", false);
        const cpuP = cfg("alert.cpuPct", 90), tC = cfg("alert.tempC", 90);
        if (sustained("cpu", cpu && s.cpu >= cpuP)) alert("cpu", "High CPU usage", "CPU has stayed above " + cpuP + "%");
        if (sustained("temp", t && s.cpuTemp !== null && s.cpuTemp >= tC)) alert("temp", "High CPU temperature", "CPU is at " + Math.round(s.cpuTemp) + " °C");
        if (sustained("mem", m && (s.psi.some || 0) >= 30)) alert("mem", "Memory pressure", "Processes are stalling on memory (PSI " + s.psi.some + "%)");
        if (cfg("alert.disk", false)) {
            const thr = cfg("alert.diskPct", 10);
            const d = s.disks.filter(x => x.free / x.total * 100 < thr)[0];
            if (d) alert("disk", "Low disk space", d.mount + " has less than " + thr + "% free");
        }
        if (cfg("alert.battery", false) && s.battery && s.battery.status === "Discharging" && s.battery.pct <= cfg("alert.batteryPct", 15))
            alert("battery", "Low battery", "Battery at " + Math.round(s.battery.pct) + "%");
    }

    // ---- fan control: scripts/sys-fanctl owns every pwm write, the control loop and all failsafes/restores.
    // QML resolves the profile into per-channel config, sends it with a heartbeat and publishes status (sysInfo.fan).
    readonly property var fanProfiles: ["auto", "silent", "balanced", "performance", "full", "custom"]
    readonly property var fanPresets: ({
            silent: [[40, 25], [60, 35], [75, 60], [85, 100]],
            balanced: [[40, 35], [60, 50], [75, 80], [85, 100]],
            performance: [[35, 50], [55, 75], [70, 100]]
        })
    readonly property var fanDefaultCurve: [[40, 30], [60, 50], [75, 80], [85, 100]]
    // ASUS PRIME B450-PLUS (ITE IT8655E) header guesses until the user renames or calibrates.
    readonly property var fanHeaderGuess: ({ "it8655:1": "CPU_FAN", "it8655:2": "CHA_FAN1", "it8655:3": "CHA_FAN2" })
    readonly property bool fanOn: on("fanControl")
    property var fan: null              // last status line from the helper
    property bool fanRoot: false        // helper runs through pkexec (pwm files not writable as the user)
    property bool fanRootRefused: false // pkexec cancelled: don't ask again until the user changes something
    property string fanSent: ""
    property string fanPython: "python3"
    property var fanCal: ({})           // id -> {msg} while calibrating, {error} / {done} after
    property int fanFails: 0
    property bool fanQuitting: false

    function fanChan(id) {
        return Object.assign({ name: "", hidden: false, mode: "curve", pct: 50, curve: fanDefaultCurve, src: ["cpu"], follow: true },
            cfg("fan.channels", {})[id] || {});
    }
    function fanName(id) { return fanChan(id).name || fanHeaderGuess[id] || id }
    function fanSetChan(id, patch) {
        const all = Object.assign({}, cfg("fan.channels", {}));
        all[id] = Object.assign({}, all[id] || {}, patch);
        set("fan.channels", all);
        fanRootRefused = false;
    }
    // Per-channel config for the helper: profile presets apply to channels that follow profiles.
    function fanResolve(id) {
        const c = fanChan(id), p = cfg("fan.profile", "auto");
        let mode = c.mode, pct = c.pct, curve = c.curve;
        if (p === "auto") mode = "auto";
        else if (p === "full" && c.follow) { mode = "manual"; pct = 100; }
        else if (fanPresets[p] && c.follow) { mode = "curve"; curve = fanPresets[p]; }
        const cal = c.startPwm !== undefined && c.startPwm !== null;
        return { name: fanName(id), mode: mode, pct: pct, curve: curve, src: c.src && c.src.length ? c.src : ["cpu"],
            fan: c.fan ?? null, startPwm: cal ? c.startPwm : null,
            minPwm: cal ? Math.min(255, c.startPwm + 10) : 77, stoppable: cal && c.canStop === true && c.stoppable === true };
    }
    function fanWantsControl() { return !!fan && fan.chans.some(c => fanResolve(c.id).mode !== "auto") }

    function fanCmd() {
        const args = ["-I", dir + "scripts/sys-fanctl", "--state", (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/vorsshell-fanctl.json"];
        const dev = cfg("fan.devHwmon", "");   // dev-only: fake sysfs tree for testing, never used under pkexec
        return fanRoot ? ["pkexec", fanPython].concat(args) : ["python3"].concat(args, dev ? ["--hwmon", dev] : []);
    }
    function fanStart() {
        if (fanProc.running || !fanOn)
            return;
        fanSent = "";
        fanQuitting = false;
        fanProc.command = fanCmd();
        fanProc.running = true;
    }
    function fanStop() {
        if (!fanProc.running)
            return;
        fanQuitting = true;
        fanProc.write('{"cmd":"quit"}\n');
        fanKill.restart();
    }
    function fanPush() {
        if (!fanProc.running || !fan)
            return;
        const chans = {};
        fan.chans.forEach(c => chans[c.id] = fanResolve(c.id));
        const msg = JSON.stringify({ cmd: "config", chans: chans, crit: { cpu: cfg("fan.critCpu", 85), gpu: cfg("fan.critGpu", 90) } });
        if (msg !== fanSent) {
            fanSent = msg;
            fanProc.write(msg + "\n");
        }
    }
    function fanNotify(title, body) {
        Quickshell.execDetached(["dms", "notify", "-a", "VorsShell", "-i", "dialog-warning", title, body]);
    }

    function onFanLine(l) {
        let m;
        try { m = JSON.parse(l); } catch (e) { return; }
        if (m.t === "status") {
            fan = m;
            fanFails = 0;
            fanPush();
            if (m.perm === "denied" && !fanRoot && !fanRootRefused && fanWantsControl() && cfg("fan.allowPkexec", true) && bins?.pkexec) {
                console.info("VorsShell fan: pwm not writable as user, restarting helper through pkexec");
                fanRoot = true;
                fanStop();
            }
            fanPublish();
        } else if (m.t === "event") {
            if (m.kind === "failsafe")
                fanNotify("Fan failsafe", m.msg);
            else if (m.kind === "restored" && /failed/.test(m.msg))
                fanNotify("Fan control", m.msg);
            console.info("VorsShell fan:", m.kind, m.msg);
        } else if (m.t === "cal") {
            const c = Object.assign({}, fanCal);
            if (m.done && !m.error) {
                fanSetChan(m.id, { fan: m.fan, maxRpm: m.maxRpm, minRpm: m.minRpm ?? null, startPwm: m.startPwm, stopPwm: m.stopPwm, canStop: !!m.stoppable, calibrated: Date.now() });
                c[m.id] = { done: true, msg: "Calibrated: fan" + m.fan + ", max " + Math.round(m.maxRpm) + " rpm, " + (m.stoppable ? "stops below " + Math.round(m.stopPwm / 2.55) + "%, restarts at " + Math.round(m.startPwm / 2.55) + "%" : "never stops") };
            } else if (m.error) {
                if (m.done && m.fan === null)   // header drives no tach ("" = none, not guessed): drop any older mapping/floor
                    fanSetChan(m.id, { fan: "", maxRpm: null, minRpm: null, startPwm: null, stopPwm: null, canStop: false, stoppable: false, calibrated: null });
                c[m.id] = { error: m.error };
            } else {
                c[m.id] = { busy: true, msg: m.msg };
            }
            fanCal = c;
            fanPublish();
        }
    }

    // Published view (global var sysInfo.fan) for the System tab, island and readouts.
    function fanPublish() {
        const f = fan, profile = cfg("fan.profile", "auto");
        let state = "ok", reason = "";
        if (!fanOn) state = "off";
        else if (!f) state = fanRootRefused ? "denied" : "starting";
        else if (f.perm === "none") { state = "driver"; reason = f.reason; }
        else if (f.perm === "denied" && !f.root) { state = "denied"; reason = f.reason; }
        else if (f.failsafe) { state = "failsafe"; reason = f.failsafe; }
        if (fanRootRefused) reason = (reason ? reason + ". " : "") + "pkexec authorization was cancelled";
        const names = cfg("fan.tempNames", {});
        const chans = (f?.chans ?? []).map(c => {
            const cc = fanChan(c.id), r = fanResolve(c.id);
            return Object.assign({}, c, { name: fanName(c.id), guess: !cc.name, hidden: cc.hidden, mode: r.mode, follow: cc.follow,
                calibrated: cc.calibrated ?? null, cal: fanCal[c.id] ?? null, floor: Math.round(r.minPwm / 2.55), canStop: cc.canStop === true });
        });
        const temps = (f?.temps ?? []).map(t => Object.assign({}, t, { name: names[t.id] || t.label }));
        pushInfo({ fan: { state: state, reason: reason, profile: profile, root: f?.root ?? false, failsafe: f?.failsafe ?? null, chans: chans, temps: temps } });
        publishReadouts();
    }

    function fanReadout(s) {
        const f = info.fan;
        if (f && f.chans && f.chans.length) {
            const rpm = f.chans.filter(c => !c.hidden && c.rpm !== null).map(c => Math.round(c.rpm));
            const tag = f.failsafe ? "FAILSAFE " : f.profile !== "auto" ? f.profile.charAt(0).toUpperCase() + " " : "";
            return rpm.length || tag ? "FAN " + tag + rpm.join("/") : "";
        }
        return s.fans.length && s.fans[0].rpm !== null ? Math.round(s.fans[0].rpm) + " rpm" : "";
    }

    function fanFind(ch) {
        const ids = (fan?.chans ?? []).map(c => c.id), q = String(ch).toLowerCase();
        if (q === "all") return ids;
        const hit = ids.filter(id => id.toLowerCase() === q || fanName(id).toLowerCase() === q || id.split(":")[1] === q);
        return hit.length ? [hit[0]] : [];
    }
    function fanSetProfile(name) {
        if (fanProfiles.indexOf(name) < 0) return "profiles: " + fanProfiles.join(", ");
        set("fan.profile", name);
        fanRootRefused = false;
        fanPublish();
        return name;
    }

    Process {
        id: fanProc
        stdinEnabled: true
        stdout: SplitParser {
            onRead: l => root.onFanLine(l)
        }
        stderr: StdioCollector {
            id: fanErr
        }
        onExited: code => {
            fanKill.stop();
            root.fan = null;
            if (root.fanRoot && (code === 126 || code === 127)) {   // pkexec: dismissed / not authorized
                root.fanRoot = false;
                root.fanRootRefused = true;
            } else if (code !== 0 && !root.fanQuitting) {
                root.fanFails++;
                console.warn("VorsShell fan: helper exited", code, fanErr.text.trim().split("\n").slice(-1)[0] || "");
            }
            root.fanPublish();
            if (root.fanOn) {
                fanRestart.interval = root.fanQuitting ? 300 : Math.min(30000, 1000 * Math.pow(2, root.fanFails));
                fanRestart.restart();
            }
        }
    }
    Timer {
        id: fanRestart
        onTriggered: root.fanStart()
    }
    Timer {   // helper ignored "quit": stop it (SIGTERM; the helper restores on that too)
        id: fanKill
        interval: 4000
        onTriggered: fanProc.running = false
    }
    Timer {   // heartbeat: the helper restores everything if this stops for 15 s
        interval: 5000
        repeat: true
        running: fanProc.running
        onTriggered: fanProc.write('{"cmd":"hb"}\n')
    }
    onFanOnChanged: {
        if (fanOn) fanStart(); else fanStop();
        fanPublish();
    }

    Connections {
        target: root.pluginService
        function onPluginDataChanged(id) {
            if (id !== "vorsShell") return;
            if (root.sample) root.publishReadouts();
            root.fanPush();
            if (root.fan) root.fanPublish();
        }
    }
    Component.onCompleted: {
        Proc.runCommand("vors.system.python", ["sh", "-c", 'readlink -f "$(command -v python3)"'], (out, code) => {
            if (code === 0 && out.trim()) root.fanPython = out.trim();
            root.gpuRefresh(true);   // after fanPython: a login re-apply goes through pkexec
            if (root.cfg("gpu.rgb.mode", "")) root.rgbApply();   // the card drops OpenRGB's (unsaved) colours at power-off
        });
        if (fanOn) fanStart();
        fanPublish();
    }
    Component.onDestruction: fanStop()

    // ---- Control Center: GPU tuning (NVML) + DDC/CI monitor controls via scripts/sys-gcc; views in sysInfo.gpuctl / sysInfo.ddc.
    // Wanted GPU values live in settings system.gpu.{power,core,mem,fan} (power 0 = driver default, fan -1 = auto).
    function gcc(tag, args, cb, asRoot) {
        const cmd = (asRoot ? ["pkexec", fanPython] : ["python3"]).concat(["-I", dir + "scripts/sys-gcc"], args);
        Proc.runCommand("vors.system.gcc." + tag, cmd, (out, code) => {
            let j = null;
            try { j = JSON.parse(out.trim().split("\n").pop()); } catch (e) {}
            cb(j, code);
        }, 0, 30000);
    }
    function gpuWanted() { return { power: cfg("gpu.power", 0), core: cfg("gpu.core", 0), mem: cfg("gpu.mem", 0), fan: cfg("gpu.fan", -1) } }
    function gpuMatches(g, w) {
        if (!g || !g.power) return true;
        return Math.round(g.power.cur) === Math.round(w.power || g.power.def) && g.core.cur === w.core && g.mem.cur === w.mem
            && g.fans.every(f => w.fan < 0 ? !f.manual : f.manual && f.target === w.fan);
    }
    function gpuRefresh(reapply) {
        gcc("gpu", ["gpu"], j => {
            const g = j ?? { error: "GPU helper failed" };
            pushInfo({ gpuctl: Object.assign(g, { pending: !gpuMatches(g, gpuWanted()) }) });
            if (reapply && g.pending && cfg("gpu.applyAtLogin", false)) gpuApply();
        });
    }
    function gpuApply() {
        const w = gpuWanted();
        pushInfo({ gpuctl: Object.assign({}, info.gpuctl, { busy: true, error: "" }) });
        gcc("gpuset", ["gpu-set", "power=" + w.power, "core=" + w.core, "mem=" + w.mem, "fan=" + w.fan], (j, code) => {
            const g = j && j.power ? j : Object.assign({}, info.gpuctl, { error: code === 126 || code === 127 ? "pkexec authorization was cancelled" : (j?.error || "apply failed (" + code + ")") });
            pushInfo({ gpuctl: Object.assign(g, { busy: false, pending: !gpuMatches(g, gpuWanted()) }) });
        }, true);
        return "applying";
    }
    function gpuReset() {
        set("gpu.power", 0); set("gpu.core", 0); set("gpu.mem", 0); set("gpu.fan", -1);
        return gpuApply();
    }
    // GPU lighting (RGB Fusion) via OpenRGB: wanted state in system.gpu.rgb.{mode,color,brightness,speed}; view in sysInfo.rgb.
    function rgbRefresh() {
        pushInfo({ rgb: Object.assign({}, info.rgb, { busy: true }) });
        gcc("rgb", ["rgb"], j => pushInfo({ rgb: j ?? { error: "RGB helper failed", devices: [] } }));
        return "ok";
    }
    function rgbApply() {
        const mode = cfg("gpu.rgb.mode", "");
        if (!mode) return "no mode saved";
        pushInfo({ rgb: Object.assign({}, info.rgb, { busy: true }) });
        gcc("rgbset", ["rgb-set", mode, cfg("gpu.rgb.color", "ff6a00"), String(cfg("gpu.rgb.brightness", 100)), String(cfg("gpu.rgb.speed", 50))],
            j => pushInfo({ rgb: j?.devices ? j : Object.assign({}, info.rgb, { busy: false, error: j?.error ?? "RGB helper failed" }) }));
        return "applying";
    }
    function ddcRefresh() {
        pushInfo({ ddc: Object.assign({}, info.ddc, { busy: true }) });
        gcc("ddc", ["ddc"], j => pushInfo({ ddc: j ?? { error: "DDC helper failed", displays: [] } }));
        return "ok";
    }
    // Optimistic: patch the published value, then write; re-read on failure. Same tag per display+code, so drags coalesce.
    function ddcSet(display, code, value) {
        const dd = JSON.parse(JSON.stringify(info.ddc ?? { displays: [] }));
        (dd.displays ?? []).filter(d => d.display === display).forEach(d => d.sliders.concat(d.choices).filter(c => c.code === code).forEach(c => c.cur = value));
        pushInfo({ ddc: dd });
        gcc("ddcset." + display + "." + code, ["ddc-set", display, code, String(value)], j => {
            if (!j || !j.ok) {
                console.warn("VorsShell ddc: setvcp", display, code, value, "failed:", j?.error ?? "");
                ddcRefresh();
            }
        });
        return "ok";
    }
    // ---- network on demand ----
    function runPublicIp() {
        Proc.runCommand("vors.system.pubip", ["curl", "-fsS", "-m", "8", "https://api.ipify.org"], (out, code) => {
            root.pushInfo({ publicIp: code === 0 ? out.trim() : "lookup failed" });
        });
        return "ok";
    }

    function runSpeedTest() {
        if (info.speedBusy) return "already running";
        root.pushInfo({ speedBusy: true });
        Proc.runCommand("vors.system.speed", ["speedtest-cli", "--json"], (out, code) => {
            let r = { error: "speedtest failed (" + code + ")" };
            try {
                const j = JSON.parse(out);
                r = { down: j.download / 1e6, up: j.upload / 1e6, ping: j.ping, server: (j.server?.name || "") + " " + (j.server?.country || ""), at: Date.now() };
            } catch (e) {}
            root.pushInfo({ speed: r, speedBusy: false });
        }, 0, 120000);
        return "started";
    }

    IpcHandler {
        target: "vors-system"

        // Run speedtest-cli --json (result in the System tab / returned by `status`).
        function speedTest(): string { return root.runSpeedTest() }
        // Look up the public IP via api.ipify.org.
        function publicIp(): string { return root.runPublicIp() }
        // Toggle a bar readout: cpu mem gpu temp net battery fan.
        function toggleReadout(name: string): string {
            if (root.readoutNames.indexOf(name) < 0) return "unknown readout (" + root.readoutNames.join(", ") + ")";
            const a = root.cfg("readouts", []).slice(), i = a.indexOf(name);
            if (i >= 0) a.splice(i, 1); else a.push(name);
            root.set("readouts", a);
            return a.join(",") || "(none)";
        }
        // Fan profile: auto (chip control) | silent | balanced | performance | full | custom.
        function setFanProfile(name: string): string { return root.fanSetProfile(name) }
        // Fan mode for one channel (id like it8655:1, its name, its number, or "all"): auto | manual | curve. Switches to the custom profile.
        function setFanMode(channel: string, mode: string): string {
            if (["auto", "manual", "curve"].indexOf(mode) < 0) return "auto|manual|curve";
            const ids = root.fanFind(channel);
            if (!ids.length) return "unknown channel (" + (root.fan?.chans ?? []).map(c => c.id + "=" + root.fanName(c.id)).join(", ") + ")";
            ids.forEach(id => root.fanSetChan(id, { mode: mode }));
            root.fanSetProfile("custom");
            return ids.join(",") + " " + mode;
        }
        // Manual speed in % for a channel (or "all"); sets that channel to manual and the profile to custom.
        function setFanPercent(channel: string, pct: int): string {
            const ids = root.fanFind(channel);
            if (!ids.length) return "unknown channel";
            ids.forEach(id => root.fanSetChan(id, { mode: "manual", pct: Math.max(0, Math.min(100, pct)) }));
            root.fanSetProfile("custom");
            return ids.join(",") + " " + Math.max(0, Math.min(100, pct)) + "%";
        }
        // Fan state, profile and per-channel rpm / pwm.
        function fanStatus(): string {
            const f = root.info.fan;
            if (!f) return "fan control off";
            return [f.state + (f.reason ? " (" + f.reason + ")" : "") + " profile=" + f.profile].concat((f.chans ?? []).map(c =>
                c.id + " " + c.name + ": " + c.state + " " + (c.rpm ?? "-") + " rpm pwm " + (c.pct ?? "-") + "%" + (c.temp !== null && c.temp !== undefined ? " @" + c.temp + "°C" : "") + (c.err ? " err=" + c.err : ""))).join("\n");
        }
        // Return every fan to the chip's automatic control (profile auto).
        function fanRestoreAuto(): string {
            root.fanSetProfile("auto");
            if (fanProc.running) fanProc.write('{"cmd":"restore"}\n');
            return "auto";
        }
        // Calibrate a channel: find its fan header, max rpm and start/stop PWM (about a minute; restores afterwards).
        function fanCalibrate(channel: string): string {
            const ids = root.fanFind(channel);
            if (ids.length !== 1) return "name one channel";
            if (!fanProc.running) return "fan helper not running";
            fanProc.write(JSON.stringify({ cmd: "calibrate", id: ids[0] }) + "\n");
            return "calibrating " + ids[0];
        }
        // Dev only: run the helper against a fake hwmon tree (a directory of hwmonN dirs); "" = real /sys. Ignored under pkexec.
        function fanDevHwmon(dir: string): string {
            root.set("fan.devHwmon", dir);
            root.fanStop();
            return dir || "/sys/class/hwmon";
        }
        function fanCancelCalibration(): string { if (fanProc.running) fanProc.write('{"cmd":"cancel"}\n'); return "ok" }
        function fanSilent(): string { return root.fanSetProfile("silent") }
        function fanBalanced(): string { return root.fanSetProfile("balanced") }
        function fanPerformance(): string { return root.fanSetProfile("performance") }
        function fanFullSpeed(): string { return root.fanSetProfile("full") }
        // GPU tuning: apply the saved power limit / clock offsets / fan setting (asks via pkexec), or reset them to driver defaults.
        function gpuApply(): string { return root.gpuApply() }
        function gpuReset(): string { return root.gpuReset() }
        function gpuRefresh(): string { root.gpuRefresh(false); return "ok" }
        function gpuStatus(): string { return JSON.stringify(root.info.gpuctl ?? null) }
        // GPU lighting (OpenRGB): mode is one of the card's modes (Direct, Breathing, ...) or Off; color RRGGBB ("" keeps the saved one).
        function rgbSet(mode: string, color: string): string {
            root.set("gpu.rgb.mode", mode);
            if (color) root.set("gpu.rgb.color", color.replace("#", "").toLowerCase());
            return root.rgbApply();
        }
        function rgbApply(): string { return root.rgbApply() }
        function rgbRefresh(): string { return root.rgbRefresh() }
        // Monitor (DDC/CI via ddcutil): re-read displays, or set a VCP code (hex, e.g. 10 brightness, 60 input) on display N.
        function ddcRefresh(): string { return root.ddcRefresh() }
        function ddcSet(display: string, code: string, value: int): string { return root.ddcSet(display, code.toLowerCase(), value) }
        // Switch the input of every DDC monitor that lists one whose name contains `name` (e.g. HDMI-1, DisplayPort): KVM-style.
        function monitorInput(name: string): string {
            const hits = [];
            (root.info.ddc?.displays ?? []).forEach(d => d.choices.filter(c => c.code === "60").forEach(c => {
                const v = c.values.find(x => x.name.toLowerCase().indexOf(name.toLowerCase()) >= 0);
                if (v) { root.ddcSet(d.display, "60", v.v); hits.push(d.model + " -> " + v.name); }
            }));
            return hits.join("\n") || "no matching input (run ddcRefresh first)";
        }
        // One-line summary of the latest sample.
        function status(): string {
            const s = root.sample;
            return s ? ["cpu", "mem", "gpu", "temp", "net", "battery", "fan"].map(n => root.readout(n, s, false)).filter(x => x).join(" | ") : "no sample yet";
        }
    }
}
