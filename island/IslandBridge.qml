import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import "../Features.js" as Features

// DMS Dynamic Island integration (feature "island"), created by VorsDaemon. IPC target "vors-island".
// - source "vorsshell": persistent chip "hub"; its compact face is a tiny live summary, its expanded face is
//   the VorsShell island section (IslandPanel.qml: Agents / Quick / Status).
// - source "vorsshell.agents": persistent "live" while agent sessions run, transient "done-<session>" when a
//   long task finishes (relayed by AgentsDaemon through global var "agentDone").
// Entries are published only on change; both sources are cleared when switched off or destroyed.
Scope {
    id: root
    property var pluginService: null
    property string pluginId: "vorsShell"

    readonly property string rev: "?r=" + (PluginService._componentRevisions["vorsShell"] || 0)
    readonly property string src: "vorsshell"
    readonly property string agentSrc: "vorsshell.agents"
    readonly property var allSections: ["agents", "quick", "status", "shelf"]

    readonly property var gv: PluginService.globalVars["vorsShell"] ?? ({})
    readonly property var bins: gv.bins ?? null
    property int cfgRev: 0   // bumped on settings change; cfg()/on() read it so dependent bindings re-evaluate
    function cfg(k, d) { cfgRev; return pluginService ? pluginService.loadPluginData("vorsShell", k, d) : d }
    function on(id) { cfgRev; return Features.isEnabled(pluginService, id, bins) }

    // Newest instance wins: during a plugin reload the old bridge may outlive the new one briefly; it goes inactive
    // as soon as the new one bumps global var "islandGen" (before the new one registers anything).
    property int gen: -1
    readonly property bool active: on("island") && gv.islandGen === gen
    readonly property bool available: IslandActivityService.activitiesAvailable
    readonly property string position: cfg("island.position", "right") === "left" ? "left" : "right"
    // Comma-separated order; unknown names dropped, empty means all.
    // The Shelf tab follows feature "shelf" + shelf.islandTab (appended when not listed).
    readonly property bool shelfTab: on("shelf") && cfg("shelf.islandTab", true) !== false && !!gv.shelf
    readonly property var sections: {
        const s = String(cfg("island.sections", "agents,quick,status")).split(",").map(x => x.trim().toLowerCase()).filter(x => allSections.indexOf(x) >= 0);
        const u = (s.length ? s : allSections.slice(0, 3)).filter((x, i, a) => a.indexOf(x) === i && (x !== "shelf" || shelfTab));
        return shelfTab && u.indexOf("shelf") < 0 ? u.concat(["shelf"]) : u;
    }
    readonly property bool hasShelf: sections.indexOf("shelf") >= 0
    property string tab: ""
    readonly property string currentTab: sections.indexOf(tab) >= 0 ? tab : sections[0]

    // ---- shared formatting (also used by IslandPanel) ----
    function tok(n) { return n >= 1e9 ? (n / 1e9).toFixed(1) + "B" : n >= 1e6 ? (n / 1e6).toFixed(1) + "M" : n >= 1e3 ? Math.round(n / 1e3) + "k" : String(n) }
    function money(v) { return "$" + (v >= 100 ? Math.round(v) : v.toFixed(2)) }
    function dur(sec) {
        const m = Math.round(sec / 60);
        return sec < 90 ? Math.round(sec) + " s" : m < 60 ? m + " min" : Math.floor(m / 60) + " h " + (m % 60) + " min";
    }
    function cardFor(srcId) { return (gv.agents?.cards ?? []).find(c => c.id === srcId) ?? null }
    function agentName(srcId) { return cardFor(srcId)?.name ?? String(srcId).split(":")[0] }
    // Highest plan-limit usage (0..1) of the given card ids, -1 when unknown.
    function peakUsage(ids) {
        let p = -1;
        for (const id of ids)
            for (const w of cardFor(id)?.windows ?? [])
                if (!w.resets || w.resets > Date.now() / 1000)
                    p = Math.max(p, (w.used || 0) / 100);
        return p;
    }

    // ---- live summary (compact face) ----
    readonly property var live: on("liveSessions") ? (gv.agents?.live ?? []) : []
    readonly property bool keepAwake: on("keepAwake") && gv.util?.keepAwake === true
    readonly property bool recording: on("recording") && gv.recording === true
    readonly property bool micMuted: on("micTools") && gv.micMuted === true
    readonly property int shelfCount: on("shelf") ? (gv.shelf?.count ?? 0) : 0

    // ---- payloads ----
    readonly property var hubPayload: ({
            title: "VorsShell",
            subtitle: "Agents, quick actions, status and shelf",
            icon: "widgets",
            persistent: true,
            duration: 0,   // stable chip, no announcement
            position: position,
            stableCompact: "label"
        })
    readonly property var livePayload: {
        if (!live.length)
            return null;
        const ids = live.map(l => l.src).filter((x, i, a) => a.indexOf(x) === i);
        const p = peakUsage(ids);
        const projects = live.map(l => l.project || "session").filter((x, i, a) => a.indexOf(x) === i);
        const o = {
            // Short title: stable chips are capped at ~180 px. Projects go to body (shown when expanded).
            title: (ids.length === 1 ? agentName(ids[0]).split(" ")[0] : "Agents") + " · " + live.length,
            value: live.length === 1 ? "1 session running" : live.length + " sessions running",
            body: projects.join(", "),
            icon: "smart_toy",
            iconAnimation: "pulse",
            persistent: true,
            duration: 0,   // stable chip, no announcement
            position: position,
            stableCompact: "label",
            clickAction: "open"
        };
        if (p >= 0) {
            o.progress = p;
            o.status = "Plan limit " + Math.round(p * 100) + "% used";
        }
        return o;
    }

    // ---- publishing (diffed) ----
    property var sent: ({})   // "source/id" -> JSON of the last published payload
    function put(source, id, payload) {
        const key = source + "/" + id;
        if (!payload) {
            if (sent[key] !== undefined) {
                IslandActivityService.remove(source, id);
                delete sent[key];
            }
            return;
        }
        const j = JSON.stringify(payload);
        if (sent[key] === j)
            return;
        if (IslandActivityService.publish(source, id, payload))
            sent[key] = j;
    }
    function owns() {
        const r = IslandActivityService.renderers[src];
        return !r || r.expanded === expandedFace;
    }
    function sync() {
        if (!active) {
            teardown();
            return;
        }
        const r = IslandActivityService.renderers[src];
        if (!r || r.compact !== compactFace || r.expanded !== expandedFace)
            IslandActivityService.registerRenderer(src, compactFace, expandedFace, null);
        put(src, "hub", hubPayload);
        put(agentSrc, "live", livePayload);
    }
    // Only while this instance owns the source: after a plugin reload the new instance may register before the
    // old one is destroyed, and clearing then would remove the new instance's entries.
    function teardown() {
        sent = {};
        if (!owns())
            return;
        IslandActivityService.clearSource(src);
        IslandActivityService.clearSource(agentSrc);
    }
    function resync() {
        sent = {};
        sync();
    }

    onActiveChanged: sync()
    onAvailableChanged: if (available) resync()
    onHubPayloadChanged: Qt.callLater(sync)
    onLivePayloadChanged: Qt.callLater(sync)
    Component.onCompleted: {
        lastDone = gv.agentDone?.key ?? "";   // never replay an announcement from before a reload
        gen = (gv.islandGen || 0) + 1;
        PluginService.setGlobalVar("vorsShell", "islandGen", gen);
        PluginService.setGlobalVar("vorsShell", "islandApi", root);   // used by the shelf drop strip
        sync();
    }
    Component.onDestruction: {
        if (PluginService.getGlobalVar("vorsShell", "islandApi", null) === root)
            PluginService.setGlobalVar("vorsShell", "islandApi", null);
        teardown();
    }

    Connections {
        target: root.pluginService
        function onPluginDataChanged(id) {
            if (id === "vorsShell")
                root.cfgRev++;
        }
    }
    Connections {
        target: IslandActivityService
        // Re-publish if something else removed our entries (e.g. `dms ipc call islandActivity clear vorsshell`).
        function onEntriesChanged() {
            if (root.active && root.sent[root.src + "/hub"] !== undefined && !IslandActivityService.entries.some(e => e.source === root.src && e.id === "hub"))
                Qt.callLater(root.resync);
        }
        function onActionInvoked(source, id, action) {
            if (source !== root.agentSrc || action !== "open")
                return;
            if (id !== "live")
                IslandActivityService.remove(source, id);
            Qt.callLater(() => root.openHub("agents"));
        }
    }

    // ---- actions ----
    function openHub(name) {
        if (!active)
            return false;
        if (name)
            tab = name;
        sync();
        return IslandActivityService.open(src, "hub");
    }
    function ipc(args) { Quickshell.execDetached(["dms", "ipc", "call"].concat(args)) }

    // ---- task finished ----
    property string lastDone: ""
    readonly property var agentDone: gv.agentDone ?? null
    // Fires during creation too (binding init), hence the gen guard; a stale/inactive instance only records it.
    onAgentDoneChanged: {
        if (gen < 0 || !agentDone || agentDone.key === lastDone)
            return;
        lastDone = agentDone.key;
        if (active)
            announceDone(agentDone);
    }
    function announceDone(d) {
        const id = ("done-" + String(d.session || d.key).replace(/[^a-zA-Z0-9_.:-]/g, "")).slice(0, 64);
        const sub = [d.project || "task", dur(d.duration || 0), d.tokens ? tok(d.tokens) + " tokens" : ""].filter(x => x).join(" · ");
        const ok = active && IslandActivityService.publish(agentSrc, id, {
            title: d.who + " finished",
            subtitle: sub,
            icon: "task_alt",
            iconAnimation: "wiggle",
            duration: 8000,
            announce: true,
            priorityClass: "high",
            position: position,
            actions: [{ id: "open", label: "Open", role: "primary" }]
        });
        if (!ok)   // island went away between the daemon's check and now
            Quickshell.execDetached(["dms", "notify", "-a", "VorsShell", "-i", "dialog-information", d.who + " finished", sub]);
        return ok ? id : "";
    }

    // ---- renderers (instantiated by the island's LiveActivityFace Loader; `parent` is that Loader) ----
    Component {
        id: compactFace
        Item {
            id: cf
            readonly property Item host: parent
            readonly property color fg: host?.foreground ?? Theme.surfaceText
            readonly property real iconSize: host?.controller?.compactIconSize ?? 18
            readonly property var marks: {
                const m = [];
                if (root.live.length && !root.livePayload)
                    m.push({ icon: "smart_toy", text: String(root.live.length), alert: false });
                if (root.recording)
                    m.push({ icon: "fiber_manual_record", text: "", alert: true });
                if (root.micMuted)
                    m.push({ icon: "mic_off", text: "", alert: true });
                if (root.keepAwake)
                    m.push({ icon: "coffee", text: "", alert: false });
                if (root.shelfCount > 0)
                    m.push({ icon: "inventory_2", text: String(root.shelfCount), alert: false });
                return m;
            }
            implicitWidth: row.implicitWidth + 2 * Theme.spacingM
            implicitHeight: row.implicitHeight
            Row {
                id: row
                anchors.centerIn: parent
                spacing: Theme.spacingXS
                DIcon {
                    anchors.verticalCenter: parent.verticalCenter
                    name: "widgets"
                    size: cf.iconSize
                    color: cf.fg
                    filled: true
                }
                Repeater {
                    model: cf.marks
                    Row {
                        required property var modelData
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 1
                        DIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: modelData.icon
                            size: Math.round(cf.iconSize * 0.8)
                            color: modelData.alert ? Theme.error : cf.fg
                            filled: true
                        }
                        StyledText {
                            visible: modelData.text !== ""
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.text
                            color: cf.fg
                            font.pixelSize: Theme.fontSizeSmall
                            font.weight: Theme.fontWeightMedium
                        }
                    }
                }
            }
        }
    }

    Component {
        id: expandedFace
        Item {
            id: ef
            readonly property Item host: parent
            implicitWidth: ld.item ? ld.item.implicitWidth : 480
            implicitHeight: ld.item ? ld.item.implicitHeight : 120
            Loader {
                id: ld
                anchors.fill: parent
            }
            // Sub-file loaded by path with the plugin revision so a plugin reload picks up edits.
            Component.onCompleted: ld.setSource(Qt.resolvedUrl("IslandPanel.qml") + root.rev, { bridge: root, face: ef })
        }
    }

    IpcHandler {
        target: "vors-island"

        // Expand the VorsShell island section on a tab (agents|quick|status|shelf; empty = last one).
        function open(tab: string): string {
            if (tab && root.allSections.indexOf(tab) < 0)
                return "unknown tab: " + tab + " (" + root.allSections.join(", ") + ")";
            if (!root.active)
                return "island feature disabled";
            return root.openHub(tab) ? "ok" : "island not available";
        }
        // Re-register the renderers, re-publish the entries and rescan agent logs.
        function refresh(): string {
            root.resync();
            root.ipc(["vors-agents", "refresh"]);
            return root.active ? "ok" : "island feature disabled";
        }
        // Fake "task finished" announcement.
        function testDone(): string {
            const id = root.announceDone({ key: "test-" + Date.now(), who: "Claude Code", project: "vorsshell", session: "test", duration: 754, tokens: 1234567 });
            return id ? "announced " + root.agentSrc + " " + id : "island not available (sent dms notify)";
        }
        function status(): string {
            return JSON.stringify({
                active: root.active,
                islandAvailable: IslandActivityService.islandAvailable,
                activitiesAvailable: root.available,
                rendererRegistered: !!IslandActivityService.renderers[root.src],
                ownsRenderer: root.owns(),
                tab: root.currentTab,
                sections: root.sections,
                position: root.position,
                entries: IslandActivityService.entries.filter(e => e.source === root.src || e.source === root.agentSrc).map(e => e.source + "/" + e.id)
            });
        }
    }
}
