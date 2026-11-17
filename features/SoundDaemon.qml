import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import qs.Common
import qs.Services

// Sound daemon: per-app output re-apply, output cycling, volume drop on disconnect, preferred mic, mic-muted state, IPC "vors-sound".
Scope {
    id: root
    property var pluginService: null
    property string pluginId: "vorsShell"
    property var popoutService: null

    readonly property var bins: PluginService.globalVars["vorsShell"]?.bins ?? ({})
    function on(id, bin) { return (pluginService?.loadPluginData("vorsShell", "feature." + id, true) ?? true) && (!bin || bins[bin] === true) }
    function cfg(key, def) { return pluginService?.loadPluginData("vorsShell", "sound." + key, def) ?? def }

    readonly property var nodes: Pipewire.nodes.values
    readonly property var sinks: nodes.filter(n => n.audio && !n.isStream && n.isSink)
    readonly property var sources: nodes.filter(n => n.audio && !n.isStream && !n.isSink && !(n.properties["media.class"] ?? "").includes("Video"))
    readonly property var streams: nodes.filter(n => n.audio && n.isStream && n.properties["media.class"] === "Stream/Output/Audio")
    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var source: Pipewire.defaultAudioSource

    function appName(n) { return n.properties["application.name"] || n.properties["application.process.binary"] || n.name }
    function pct(v) { return Math.round(v * 100) }
    function label(n) { return n.description || n.nickname || n.name }

    PwObjectTracker { objects: root.nodes.filter(n => n.audio) }

    // ---- per-app output: re-apply when a stream appears
    property var applied: ({})
    function applyAppOutputs() {
        if (!on("appOutput", "pw-metadata")) return
        const map = cfg("appOutput", {})
        const seen = {}
        for (const s of streams) {
            seen[s.id] = true
            const t = map[appName(s)]
            if (t && applied[s.id] !== t && sinks.some(k => k.name === t)) {
                applied[s.id] = t
                Quickshell.execDetached(["pw-metadata", String(s.id), "target.object", t])
            }
        }
        for (const id in applied) if (!seen[id]) delete applied[id]
    }

    // ---- default sink watch: lower volume when the previous default vanished (headphones unplugged)
    property string lastSink: ""
    function watchSink() {
        const cur = sink?.name ?? ""
        if (lastSink && cur && cur !== lastSink && !sinks.some(k => k.name === lastSink) && on("outputSwitcher") && cfg("lowerOnDisconnect", true)) {
            const lim = cfg("disconnectVolume", 30) / 100
            if (sink.audio.volume > lim) sink.audio.volume = lim
        }
        if (cur) lastSink = cur
    }

    // ---- preferred mic: re-apply when it (re)appears
    property bool prefPresent: false
    function watchInput() {
        const want = cfg("preferredInput", "")
        const node = want ? sources.find(n => n.name === want) : null
        if (node && (!prefPresent || false)) { if (source?.name !== want) Pipewire.preferredDefaultAudioSource = node }
        prefPresent = !!node
    }

    onNodesChanged: { applyAppOutputs(); watchSink(); watchInput() }
    onSinkChanged: watchSink()
    Timer { interval: 1500; running: true; onTriggered: { root.applyAppOutputs(); root.lastSink = root.sink?.name ?? ""; root.watchInput() } }

    // ---- mic-muted state for the bar
    readonly property bool micMuted: on("micTools") && (source?.audio?.muted ?? false)
    onMicMutedChanged: PluginService.setGlobalVar("vorsShell", "micMuted", micMuted)
    Component.onCompleted: PluginService.setGlobalVar("vorsShell", "micMuted", micMuted)

    // ---- helpers for IPC
    function target(app) {
        if (!app) return sink ? [sink] : []
        const a = app.toLowerCase()
        return streams.filter(s => appName(s).toLowerCase() === a)
    }
    function bump(app, d) {
        const t = target(app)
        for (const n of t) n.audio.volume = Math.max(0, Math.min(app || cfg("boost", true) ? 1.5 : 1.0, n.audio.volume + d / 100))
        return t.length ? pct(t[0].audio.volume) + "%" : "no such app"
    }
    function setDefault(node) { if (!node) return "not found"; Pipewire.preferredDefaultAudioSink = node; return label(node) }

    IpcHandler {
        target: "vors-sound"

        function cycleOutput(): string {
            if (!root.on("outputSwitcher", "wpctl")) return "disabled"
            const l = root.sinks
            if (l.length < 2) return "only one output"
            const i = l.findIndex(n => n.name === root.sink?.name)
            return root.setDefault(l[(i + 1) % l.length])
        }
        function setOutput(name: string): string {
            if (!root.on("outputSwitcher", "wpctl")) return "disabled"
            const q = name.toLowerCase()
            return root.setDefault(root.sinks.find(n => n.name === name) ?? root.sinks.find(n => root.label(n).toLowerCase().includes(q)))
        }
        function setInput(name: string): string {
            if (!root.on("micTools", "wpctl")) return "disabled"
            const q = name.toLowerCase()
            const n = root.sources.find(n => n.name === name) ?? root.sources.find(n => root.label(n).toLowerCase().includes(q))
            if (!n) return "not found"
            Pipewire.preferredDefaultAudioSource = n
            return root.label(n)
        }
        function toggleMicMute(): string {
            if (!root.on("micTools", "wpctl") || !root.source) return "disabled"
            root.source.audio.muted = !root.source.audio.muted
            return root.source.audio.muted ? "muted" : "unmuted"
        }
        function setMicVolume(percent: int): string {
            if (!root.on("micTools") || !root.source) return "disabled"
            root.source.audio.volume = Math.max(0, Math.min(100, percent)) / 100
            return percent + "%"
        }
        // app: stream application name (case-insensitive); empty = default output.
        function volumeUp(app: string): string { return root.on("mixer") ? root.bump(app, root.cfg("volumeStep", 5)) : "disabled" }
        function volumeDown(app: string): string { return root.on("mixer") ? root.bump(app, -root.cfg("volumeStep", 5)) : "disabled" }
        function setVolume(app: string, percent: int): string {
            if (!root.on("mixer")) return "disabled"
            const t = root.target(app)
            for (const n of t) n.audio.volume = Math.max(0, Math.min(1.5, percent / 100))
            return t.length ? percent + "%" : "no such app"
        }
        function toggleMute(app: string): string {
            const t = root.target(app)
            if (!t.length) return "no such app"
            const m = !t[0].audio.muted
            for (const n of t) n.audio.muted = m
            return m ? "muted" : "unmuted"
        }
        // sink empty = clear (follow default).
        function setAppOutput(app: string, sink: string): string {
            if (!root.on("appOutput", "pw-metadata")) return "disabled"
            const map = Object.assign({}, root.cfg("appOutput", {}))
            const ss = root.streams.filter(s => root.appName(s).toLowerCase() === app.toLowerCase())
            if (!ss.length) return "no such app"
            const name = ss[0].properties["application.name"] || root.appName(ss[0])
            if (sink) {
                if (!root.sinks.some(k => k.name === sink)) return "unknown sink (use node name)"
                map[name] = sink
            } else delete map[name]
            root.pluginService.savePluginData("vorsShell", "sound.appOutput", map)
            for (const s of ss) {
                delete root.applied[s.id]
                if (!sink) Quickshell.execDetached(["pw-metadata", "-d", String(s.id), "target.object"])
            }
            root.applyAppOutputs()
            return "ok"
        }
        function status(): string {
            return JSON.stringify({
                output: root.sink?.name, volume: root.sink ? root.pct(root.sink.audio.volume) : null,
                input: root.source?.name, micMuted: root.micMuted,
                apps: root.streams.map(s => root.appName(s) + " " + root.pct(s.audio.volume) + "%" + (s.audio.muted ? " muted" : "")),
                sinks: root.sinks.map(n => n.name)
            })
        }
    }
}
