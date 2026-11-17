import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services
import "../Features.js" as Features

// Input daemon: text snippets (IPC "vors-input") and auto-regeneration of vorsshell.kdl when input settings change.
Scope {
    id: root
    property var pluginService: null
    property string pluginId: "vorsShell"
    property var popoutService: null

    readonly property string genScript: Qt.resolvedUrl("../scripts/gen-niri-binds").toString().replace("file://", "")
    readonly property var bins: PluginService.globalVars["vorsShell"]?.bins ?? null
    property string lastSig: ""

    function snippets() {
        const v = pluginService?.loadPluginData("vorsShell", "input.snippets", []);
        return Array.isArray(v) ? v : [];
    }
    function publish() {
        PluginService.setGlobalVar("vorsShell", "snippets", snippets().map(s => ({ name: s.name, text: s.text, key: s.key || "" })));
    }
    function expand(text, clip) {
        const d = new Date();
        return String(text).replace(/\{(clipboard|date|time|datetime)\}/g, (m, k) => k === "clipboard" ? clip : k === "date" ? Qt.formatDateTime(d, "yyyy-MM-dd") : k === "time" ? Qt.formatDateTime(d, "HH:mm") : Qt.formatDateTime(d, "yyyy-MM-dd HH:mm"));
    }
    function insert(sn) {
        const go = clip => Proc.runCommand("vors.snip.copy", ["dms", "cl", "copy", "--", root.expand(sn.text, clip)], (o, c) => {
            if (c === 0)
                Quickshell.execDetached(["dms", "cl", "send-paste"]);
            else
                ToastService.showError("Snippet copy failed");
        });
        if (String(sn.text).includes("{clipboard}"))
            Proc.runCommand("vors.snip.clip", ["dms", "cl", "paste"], (o, c) => go(c === 0 ? o.replace(/\n$/, "") : ""));
        else
            go("");
    }

    // Regenerate vorsshell.kdl (script only writes when content changed) when relevant settings change.
    function sig() {
        const all = SettingsData.getPluginSettingsForPlugin("vorsShell") || {};
        const o = {};
        Object.keys(all).sort().filter(k => k.startsWith("input.") || k === "windows.focusFollowsMouse").forEach(k => o[k] = all[k]);
        return JSON.stringify(o);
    }
    Timer {
        id: regen
        interval: 1500
        onTriggered: Proc.runCommand("vors.regen", ["python3", "-I", root.genScript], (o, c) => {
            if (c !== 0)
                console.warn("VorsShell: gen-niri-binds failed:", o);
        })
    }
    Connections {
        target: PluginService
        function onPluginDataChanged(id) {
            if (id !== "vorsShell")
                return;
            root.publish();
            const s = root.sig();
            if (s !== root.lastSig) {
                root.lastSig = s;
                regen.restart();
            }
        }
    }
    Component.onCompleted: {
        publish();
        lastSig = sig();
    }

    IpcHandler {
        target: "vors-input"

        // Paste the snippet called `name` into the focused window.
        function snippet(name: string): string {
            const sn = root.snippets().find(s => s.name === name);
            if (!sn)
                return "unknown snippet";
            root.insert(sn);
            return "ok";
        }
        // Open the popout on the Input tab (snippet list).
        function snippetPicker(): string {
            const g = PluginService.getGlobalVar("vorsShell", "openTab", {});
            PluginService.setGlobalVar("vorsShell", "openTab", { name: "input", n: (g.n || 0) + 1 });
            PluginService.setGlobalVar("vorsShell", "switcherFocus", (PluginService.getGlobalVar("vorsShell", "switcherFocus", 0) || 0) + 1);
            return "ok";
        }
        // Rewrite ~/.config/niri/vorsshell.kdl now.
        function regenerate(): string {
            regen.stop();
            regen.triggered();
            return "ok";
        }
    }
}
