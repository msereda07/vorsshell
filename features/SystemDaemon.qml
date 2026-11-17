import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services
import "../Features.js" as Features

// System daemon: one python sampler (scripts/sys-mon) feeds readouts, alerts, fan curve and the System tab
// via global vars sysSample/sysHist/sysInfo. Exposes IpcHandler "vors-system".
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
    readonly property bool wantSampler: on("monitor") || on("barReadouts") || on("alerts") || on("network") || on("fanControl")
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
        evalFan(s);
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
        case "fan": return s.fans.length && s.fans[0].rpm !== null ? Math.round(s.fans[0].rpm) + " rpm" : "";
        }
        return "";
    }

    function publishReadouts() {
        const sel = on("barReadouts") ? cfg("readouts", []) : [];
        const bars = cfg("readoutBars", false);
        const out = sample ? sel.map(n => readout(n, sample, bars)).filter(x => x) : [];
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

    // ---- fan control (beta): one pkexec'd helper holds manual mode; closing it restores automatic ----
    property string fanKey: ""
    property string fanTry: ""
    property real fanLastPwm: -1

    function fanTarget(s) {
        const want = cfg("fan.target", "");
        const f = s.fans.filter(x => x.hasPwm);
        return f.filter(x => x.hw + ":" + x.n === want)[0] || f[0] || null;
    }

    function curvePct(t) {
        const pts = String(cfg("fan.curve", "50:0,70:100")).split(",").map(p => p.split(":").map(Number))
            .filter(p => p.length === 2 && isFinite(p[0]) && isFinite(p[1])).sort((a, b) => a[0] - b[0]);
        if (!pts.length) return 100;
        if (t <= pts[0][0]) return pts[0][1];
        for (let i = 1; i < pts.length; i++)
            if (t <= pts[i][0]) return pts[i - 1][1] + (pts[i][1] - pts[i - 1][1]) * (t - pts[i - 1][0]) / (pts[i][0] - pts[i - 1][0]);
        return pts[pts.length - 1][1];
    }

    Process {
        id: fanProc
        stdinEnabled: true
        stdout: SplitParser {
            onRead: l => { if (l === "ready") root.pushInfo({ fan: Object.assign({}, root.info.fan, { state: "active", error: "" }) }) }
        }
        stderr: StdioCollector {
            id: fanErr
        }
        onExited: code => {
            root.fanLastPwm = -1;
            root.pushInfo({ fan: Object.assign({}, root.info.fan, { state: code === 0 ? "off" : "error", error: code === 0 ? "" : (fanErr.text.trim() || "helper failed (" + code + "), auth cancelled?") }) });
        }
    }

    function fanStop() {
        if (fanProc.running) { fanProc.write("quit\n"); }
    }

    function evalFan(s) {
        const mode = cfg("fan.mode", "auto"), tgt = fanTarget(s);
        const support = tgt ? "ok" : (s.fans.length ? "Fan readable, but no pwm/pwm_enable exposed (not controllable)" : "No fan sensors found");
        const wanted = on("fanControl") && mode !== "auto" && tgt && bins && bins.pkexec;
        const key = wanted ? mode + "|" + tgt.hw + ":" + tgt.n : "";
        if (!wanted) {
            fanStop();
            fanTry = "";
        } else if (key !== fanTry) {   // one auth prompt per (mode,target) change; no retry loops on failure
            fanTry = key;
            fanStop();
            fanProc.command = ["pkexec", "/bin/sh", root.dir + "scripts/sys-fanctl", "run", tgt.hw, tgt.n];
            fanProc.running = true;
            root.pushInfo({ fan: { state: "starting", error: "" } });
        }
        if (fanProc.running && wanted && key === fanTry && info.fan.state === "active") {
            const pct = Math.max(20, Math.min(100, mode === "manual" ? cfg("fan.pct", 50) : curvePct(s.cpuTemp ?? 60)));
            const pwm = Math.round(pct * 2.55);
            if (Math.abs(pwm - fanLastPwm) >= 5) {   // hysteresis
                fanLastPwm = pwm;
                fanProc.write("pwm " + pwm + "\n");
            }
        }
        const f = info.fan;
        if (f.support !== support || f.mode !== mode || f.target !== (tgt ? tgt.hw + ":" + tgt.n : ""))
            root.pushInfo({ fan: Object.assign({}, f, { support: support, mode: mode, target: tgt ? tgt.hw + ":" + tgt.n : "" }) });
    }

    Connections {
        target: root.pluginService
        function onPluginDataChanged(id) {
            if (id === "vorsShell" && root.sample) { root.publishReadouts(); root.evalFan(root.sample); }
        }
    }
    Component.onDestruction: fanStop()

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
        // Fan mode: auto | manual | curve (manual/curve ask for polkit auth once).
        function setFanMode(mode: string): string {
            if (["auto", "manual", "curve"].indexOf(mode) < 0) return "auto|manual|curve";
            root.set("fan.mode", mode);
            return mode;
        }
        function setFanPercent(pct: int): string { root.set("fan.pct", Math.max(20, Math.min(100, pct))); return "ok" }
        // One-line summary of the latest sample.
        function status(): string {
            const s = root.sample;
            return s ? ["cpu", "mem", "gpu", "temp", "net", "battery", "fan"].map(n => root.readout(n, s, false)).filter(x => x).join(" | ") : "no sample yet";
        }
    }
}
