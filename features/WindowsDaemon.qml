import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services
import "../Features.js" as Features

// Windows daemon: niri window actions, quit-on-close, close protection. IPC target "vors-windows".
Scope {
    id: root
    property var pluginService: null
    property string pluginId: "vorsShell"
    property var popoutService: null

    readonly property var bins: PluginService.globalVars["vorsShell"]?.bins ?? null

    function on(feature) {
        return Features.isEnabled(pluginService, feature, bins);
    }
    function appList(key) {
        return String(pluginService?.loadPluginData("vorsShell", key, "") ?? "").split(",").map(s => s.trim().toLowerCase()).filter(s => s);
    }
    function focused() {
        const ws = NiriService.windows;
        return ws.find(w => w.is_focused) || ws.find(w => w.id === NiriService.lastFocusedWindowId) || null;
    }

    // Sequential niri actions: each entry is an argv tail after `niri msg action`.
    property var queue: []
    function act(...cmds) {
        queue = queue.concat(cmds);
        if (!runner.running)
            next();
    }
    function next() {
        if (!queue.length)
            return;
        runner.command = ["niri", "msg", "action"].concat(queue[0]);
        queue = queue.slice(1);
        runner.running = true;
    }
    Process {
        id: runner
        onExited: root.next()
    }

    // ---- floating snap / restore ----
    property var saved: ({})   // window id -> {fl, x, y, w, h}
    property var snapped: ({}) // window id -> true while in a snapped state

    function snap(x, y, w, h) {
        const win = focused();
        if (!win)
            return "no window";
        const id = String(win.id);
        const L = win.layout || {};
        if (!snapped[id]) {
            const p = L.tile_pos_in_workspace_view || [0, 0];
            const sz = L.window_size || [0, 0];
            saved[id] = { fl: win.is_floating, x: Math.round(p[0]), y: Math.round(p[1]), w: sz[0], h: sz[1] };
            snapped[id] = true;
        }
        const i = ["--id", id];
        const cmds = [];
        if (!win.is_floating)
            cmds.push(["toggle-window-floating"].concat(i));
        cmds.push(["set-window-width"].concat(i, [w]), ["set-window-height"].concat(i, [h]), ["move-floating-window"].concat(i, ["-x", x, "-y", y]));
        act(...cmds);
        return "ok";
    }

    function restore() {
        const win = focused();
        const s = win ? saved[String(win.id)] : null;
        if (!s)
            return "nothing saved";
        const i = ["--id", String(win.id)];
        const cmds = [];
        if (s.fl) {
            if (!win.is_floating)
                cmds.push(["toggle-window-floating"].concat(i));
            cmds.push(["set-window-width"].concat(i, [String(s.w)]), ["set-window-height"].concat(i, [String(s.h)]), ["move-floating-window"].concat(i, ["-x", String(s.x), "-y", String(s.y)]));
        } else if (win.is_floating) {
            cmds.push(["toggle-window-floating"].concat(i));
        }
        act(...cmds);
        delete saved[String(win.id)];
        delete snapped[String(win.id)];
        return "ok";
    }

    // ---- quit on close ----
    property var known: ({}) // id -> {app, pid}
    Connections {
        target: NiriService
        function onWindowsChanged() {
            const ws = NiriService.windows, cur = {}, closed = [];
            ws.forEach(w => cur[w.id] = { app: w.app_id || "", pid: w.pid });
            for (const id in root.known)
                if (!cur[id])
                    closed.push(root.known[id]);
            root.known = cur;
            if (!closed.length || !root.on("quitOnClose"))
                return;
            const sel = root.appList("windows.quitApps");
            for (const c of closed) {
                const pid = parseInt(c.pid);
                if (pid > 1 && sel.includes(c.app.toLowerCase()) && !ws.some(w => w.app_id === c.app))
                    Quickshell.execDetached(["sh", "-c", 'sleep 1; kill "$1" 2>/dev/null', "sh", String(pid)]);
            }
        }
    }

    // ---- close protection ----
    property var lastPress: ({ id: -1, t: 0 })

    IpcHandler {
        target: "vors-windows"

        // Open the popout on the Windows tab with the search field focused.
        function switcher(): string {
            const g = PluginService.getGlobalVar("vorsShell", "openTab", {});
            PluginService.setGlobalVar("vorsShell", "openTab", { name: "windows", n: (g.n || 0) + 1 });
            PluginService.setGlobalVar("vorsShell", "switcherFocus", (PluginService.getGlobalVar("vorsShell", "switcherFocus", 0) || 0) + 1);
            return "ok";
        }

        function columnWidthNext(): string { root.act(["switch-preset-column-width"]); return "ok"; }
        // percent like "50%", "+10%" or pixels "1200"
        function columnWidth(change: string): string {
            if (!/^[+-]?\d+%?$/.test(change))
                return "bad value";
            root.act(["set-column-width", change]);
            return "ok";
        }
        function maximize(): string { root.act(["maximize-column"]); return "ok"; }
        function fullscreen(): string { root.act(["fullscreen-window"]); return "ok"; }
        function center(): string {
            root.act([root.focused()?.is_floating ? "center-window" : "center-column"]);
            return "ok";
        }
        function toggleFloating(): string { root.act(["toggle-window-floating"]); return "ok"; }
        function toMonitorNext(): string { root.act(["move-window-to-monitor-next"]); return "ok"; }
        function toMonitorPrevious(): string { root.act(["move-window-to-monitor-previous"]); return "ok"; }
        function toMonitorLeft(): string { root.act(["move-window-to-monitor-left"]); return "ok"; }
        function toMonitorRight(): string { root.act(["move-window-to-monitor-right"]); return "ok"; }

        function snapLeft(): string { return root.snap("0%", "0%", "50%", "100%"); }
        function snapRight(): string { return root.snap("50%", "0%", "50%", "100%"); }
        function snapTop(): string { return root.snap("0%", "0%", "100%", "50%"); }
        function snapBottom(): string { return root.snap("0%", "50%", "100%", "50%"); }
        function snapTopLeft(): string { return root.snap("0%", "0%", "50%", "50%"); }
        function snapTopRight(): string { return root.snap("50%", "0%", "50%", "50%"); }
        function snapBottomLeft(): string { return root.snap("0%", "50%", "50%", "50%"); }
        function snapBottomRight(): string { return root.snap("50%", "50%", "50%", "50%"); }
        function snapFull(): string { return root.snap("0%", "0%", "100%", "100%"); }
        // Back to the geometry (and tiled/floating state) from before the first snap.
        function restore(): string { return root.restore(); }

        // Bind instead of close-window. Protected apps need a second press (600 ms, or 3 s in "confirm" mode).
        function protectedClose(): string {
            const w = root.focused();
            if (!w)
                return "no window";
            const close = () => root.act(["close-window", "--id", String(w.id)]);
            const app = (w.app_id || "").toLowerCase();
            if (!root.on("closeProtection") || !root.appList("windows.protectApps").includes(app)) {
                close();
                return "closed";
            }
            const span = root.pluginService?.loadPluginData("vorsShell", "windows.protectMode", "double") === "confirm" ? 3000 : 600;
            const now = Date.now();
            if (root.lastPress.id === w.id && now - root.lastPress.t < span) {
                root.lastPress = { id: -1, t: 0 };
                close();
                return "closed";
            }
            root.lastPress = { id: w.id, t: now };
            ToastService.showInfo("Press again to close " + (w.app_id || "window"));
            return "armed";
        }
    }
}
