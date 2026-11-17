import QtQuick
import Quickshell
import qs.Common
import qs.Services
import "Features.js" as Features
import "launcher/Providers.js" as Providers

// Command Bar. Aggregates launcher/Providers.js; item.action is prefixed "<providerId>:" for routing.
Item {
    id: root
    property var pluginService: null
    property string trigger: ">"

    signal itemsChanged

    readonly property var bins: PluginService.globalVars["vorsShell"]?.bins ?? null
    property var lastApps: ({})
    property string lastQuery: ""
    property double lastCall: 0

    readonly property var ctx: ({
            pluginService: root.pluginService,
            home: Quickshell.env("HOME"),
            exec: argv => Quickshell.execDetached(argv),
            toast: msg => ToastService.showInfo("VorsShell", msg),
            changed: () => root.asyncReady(),
            enabled: flag => Features.isEnabled(root.pluginService, flag, root.bins),
            hasBin: name => root.bins ? root.bins[name] === true : false,
            run: (id, argv, cb, debounce, timeout) => Proc.runCommand(id, argv, cb, debounce || 0, timeout || 5000),
            setting: (key, def) => root.pluginService ? root.pluginService.loadPluginData("vorsShell", key, def) : def,
            getVar: (name, def) => PluginService.getGlobalVar("vorsShell", name, def),
            copy: text => Quickshell.execDetached(["dms", "cl", "copy", text]),
            windows: () => NiriService.windows || [],
            focusWindow: id => NiriService.focusWindow(id),
            searchApps: q => {
                let apps = AppSearchService.searchApplications(q).slice(0, 8);
                const m = {};
                apps = apps.filter(a => a.id);
                apps.forEach(a => m[a.id] = a);
                root.lastApps = m;
                return apps.map(a => ({
                            id: a.id,
                            name: a.name,
                            comment: a.comment || "",
                            icon: a.icon || ""
                        }));
            },
            launchApp: id => SessionService.launchDesktopEntry(root.lastApps[id])
        })

    // DMS never listens to itemsChanged, so when async results land we re-open the launcher with the same query
    // (openQuery re-runs the search). Skipped when the launcher was not queried recently (user closed it).
    function asyncReady() {
        root.itemsChanged();
        if (Date.now() - root.lastCall < 2500)
            Quickshell.execDetached(["dms", "ipc", "call", "launcher", "openQuery", root.trigger + root.lastQuery]);
    }

    function getItems(query) {
        root.lastQuery = query || "";
        root.lastCall = Date.now();
        let out = [];
        for (const p of Providers.list) {
            if (p.feature && !ctx.enabled(p.feature))
                continue;
            try {
                for (const it of p.getItems(query || "", ctx))
                    out.push(Object.assign({}, it, {
                        action: p.id + ":" + it.action
                    }));
            } catch (e) {
                console.warn("VorsLauncher provider", p.id, "failed:", e);
            }
        }
        return out;
    }

    function executeItem(item) {
        const i = item.action.indexOf(":");
        const p = Providers.list.find(x => x.id === item.action.slice(0, i));
        if (!p)
            return;
        try {
            p.execute(item.action.slice(i + 1), ctx);
        } catch (e) {
            console.warn("VorsLauncher execute failed:", e);
        }
    }
}
