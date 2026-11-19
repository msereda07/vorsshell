import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services
import "Features.js" as Features

// Instantiates features/<Group>Daemon.qml for every group, checks binaries once, owns IPC target "vors".
// Scope (not Item): daemons are parentless, Items would warn "not placed in the graphics scene".
Scope {
    id: root
    property var pluginService: null
    property string pluginId: "vorsShell"
    property var popoutService: null

    // DMS only cache-busts the top-level plugin files on reload; sub-files need ?r=<revision> (JS/static imports still need a shell restart).
    readonly property string rev: "?r=" + (PluginService._componentRevisions["vorsShell"] || 0)
    readonly property var daemonGroups: ["sound", "system", "windows", "input", "utilities", "tools", "agents"]

    function checkBins() {
        const names = Features.allBinaries()
        // `command -v` prints each found binary; everything else is absent.
        Proc.runCommand("vors.bins", ["sh", "-c", 'PATH="/etc/profiles/per-user/$USER/bin:$HOME/.nix-profile/bin:/run/current-system/sw/bin:$PATH"; for b in "$@"; do command -v "$b" >/dev/null 2>&1 && echo "$b"; done', "sh"].concat(names), (out, code) => {
            const have = {}
            names.forEach(n => have[n] = false)
            out.split("\n").forEach(l => { if (l.trim()) have[l.trim()] = true })
            PluginService.setGlobalVar("vorsShell", "bins", have)
            console.info("VorsShell: missing binaries:", names.filter(n => !have[n]).join(" ") || "none")
        })
    }

    Component.onCompleted: {
        checkBins();
        for (const g of daemonGroups) {
            const c = Qt.createComponent(Qt.resolvedUrl("features/" + Features.cap(g) + "Daemon.qml") + rev);
            const o = c.status === Component.Ready ? c.createObject(root, {
                pluginService: root.pluginService,
                pluginId: root.pluginId,
                popoutService: root.popoutService
            }) : null;
            if (!o)
                console.warn("VorsShell:", g, "daemon failed:", c.errorString());
        }
        // Shelf service (shelf/): gates itself on feature "shelf"; views reach it through global var "shelf".
        const sc = Qt.createComponent(Qt.resolvedUrl("shelf/ShelfService.qml") + rev);
        if (sc.status !== Component.Ready || !sc.createObject(root, { pluginService: root.pluginService }))
            console.warn("VorsShell: shelf service failed:", sc.errorString());
        // Island integration toggles itself on feature "island" (it must clean up its island entries when switched off).
        const ic = Qt.createComponent(Qt.resolvedUrl("island/IslandBridge.qml") + rev);
        if (ic.status !== Component.Ready || !ic.createObject(root, { pluginService: root.pluginService }))
            console.warn("VorsShell: island bridge failed:", ic.errorString());
    }

    IpcHandler {
        target: "vors"

        // Opens the VorsShell popout on a tab (needs the widget in a bar).
        function openTab(name: string): string {
            if (!root.daemonGroups.includes(name))
                return "unknown tab: " + name + " (" + root.daemonGroups.join(", ") + ")";
            const n = (PluginService.getGlobalVar("vorsShell", "openTab", {}).n || 0) + 1;
            PluginService.setGlobalVar("vorsShell", "openTab", {
                name: name,
                n: n
            });
            return "ok";
        }

        function reload(): string {
            root.checkBins();
            PluginService.reloadPlugin("vorsShell");
            return "reloading";
        }
    }
}
