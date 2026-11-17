import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services
import "../Features.js" as Features

// Agents daemon: runs scripts/agent-usage.py (incremental, cached) and publishes the result as global var "agents".
// Long task finished: global var "agentDone" (island/IslandBridge.qml announces it) when the island can show
// activities, otherwise (or with agents.notifyBoth) a `dms notify`. IPC target "vors-agents".
Scope {
    id: root
    property var pluginService: null
    property string pluginId: "vorsShell"
    property var popoutService: null

    readonly property string dir: Qt.resolvedUrl("..").toString().replace("file://", "")
    readonly property var bins: PluginService.globalVars["vorsShell"]?.bins ?? null
    function cfg(key, def) { return pluginService ? pluginService.loadPluginData("vorsShell", "agents." + key, def) : def }
    function on(f) { return Features.isEnabled(pluginService, f, bins) }
    function list(key) { return String(cfg(key, "")).split(",").map(s => s.trim()).filter(s => s) }

    readonly property bool wantNotify: on("longTaskNotify")
    readonly property bool wantAny: on("usage") || on("limits") || on("liveSessions") || wantNotify
    property var notified: ({})
    property bool baselined: false
    property string lastError: ""

    function refresh() {
        if (!proc.running && wantAny) {
            let a = ["python3", "-I", dir + "scripts/agent-usage.py"];
            list("codexHomes").forEach(h => a.push("--codex-home", h));
            list("claudeHomes").forEach(h => a.push("--claude-home", h));
            proc.command = a;
            proc.running = true;
        }
    }

    function consume(text) {
        let d;
        try { d = JSON.parse(text); } catch (e) { lastError = "bad output"; return; }
        lastError = "";
        PluginService.setGlobalVar("vorsShell", "agents", d);
        const minSecs = Number(cfg("notifyMinutes", 3)) * 60;
        for (const f of d.finished || []) {
            const k = f.src + f.session + Math.round(f.end);
            if (notified[k]) continue;
            notified[k] = true;
            if (!baselined || !wantNotify || !f.completed || f.duration < minSecs) continue;
            const m = Math.round(f.duration / 60);
            const who = f.src === "claude" ? "Claude Code" : f.src === "codex" ? "Codex" : f.src === "opencode" ? "OpenCode" : "Copilot CLI";
            const island = on("island") && IslandActivityService.activitiesAvailable;
            if (island)
                PluginService.setGlobalVar("vorsShell", "agentDone", { key: k, who: who, project: f.project || "", session: f.session || "", duration: f.duration, tokens: f.tokens || 0 });
            if (!island || cfg("notifyBoth", false) === true)
                Quickshell.execDetached(["dms", "notify", "-a", "VorsShell", "-i", "dialog-information",
                    who + " finished", (f.project || "task") + " (" + m + " min)"]);
        }
        baselined = true;
    }

    Process {
        id: proc
        stdout: StdioCollector {
            onStreamFinished: root.consume(text)
        }
        stderr: StdioCollector {
            onStreamFinished: if (text.trim()) root.lastError = text.trim().split("\n").pop()
        }
    }

    // Poll faster when notifications need to see turns end; the script only re-reads what changed.
    Timer {
        interval: root.wantNotify ? 60000 : Math.max(1, Number(root.cfg("interval", 5))) * 60000
        running: root.wantAny
        repeat: true
        triggeredOnStart: true
        onTriggered: root.refresh()
    }

    // Fast path: every 10 s list agent logs written in the last 20 s (one `find`, ~20 ms). The full scan runs when
    // that set changes: a log becoming active (session start) or going quiet (turn end) is seen within ~30 s instead
    // of the 60 s poll. ponytail: a tool call quiet for >20 s also flips the set, costing one extra scan (~0.4 s CPU).
    readonly property bool wantFast: on("liveSessions") || wantNotify
    readonly property var watchDirs: {
        const h = Quickshell.env("HOME"), cx = Quickshell.env("CODEX_HOME") || h + "/.codex";
        const data = Quickshell.env("XDG_DATA_HOME") || h + "/.local/share";
        return [h + "/.claude/projects", h + "/.config/claude/projects", cx + "/sessions", h + "/.copilot/session-state", data + "/opencode"]
            .concat(list("claudeHomes").map(d => d.replace(/^~/, h) + "/projects"))
            .concat(list("codexHomes").map(d => d.replace(/^~/, h) + "/sessions"));
    }
    property string recent: ""
    Process {
        id: watcher
        command: ["sh", "-c", 't="${XDG_RUNTIME_DIR:-/tmp}/vorsshell-agents.stamp"; touch -d "@$(($(date +%s) - 20))" "$t" && find "$@" \\( -name "*.jsonl" -o -name "opencode*.db*" \\) -newer "$t" 2>/dev/null | sort', "sh"].concat(root.watchDirs)
        stdout: StdioCollector {
            onStreamFinished: {
                if (text === root.recent)
                    return;
                root.recent = text;
                root.refresh();
            }
        }
    }
    Timer {
        interval: 10000
        running: root.wantFast
        repeat: true
        onTriggered: if (!watcher.running) watcher.running = true
    }

    IpcHandler {
        target: "vors-agents"

        // Re-scan the agent logs now.
        function refresh(): string {
            root.refresh();
            return root.wantAny ? "refreshing" : "agents disabled";
        }
    }
}
