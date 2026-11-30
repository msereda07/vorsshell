pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// DMS PluginService stand-in. Settings live where DMS kept them (~/.config/dms/plugin_settings.json, key = plugin id),
// so existing VorsShell settings and scripts/gen-niri-binds keep working. We are the only writer while DMS is off.
Singleton {
    id: root
    readonly property string file: Quickshell.env("HOME") + "/.config/dms/plugin_settings.json"
    property var store: ({})
    property var globalVars: ({})
    readonly property var _componentRevisions: ({})

    signal pluginDataChanged(string pluginId)
    signal globalVarChanged(string pluginId, string varName)

    function allData(id) { return store[id] || {} }
    function loadPluginData(id, key, def) {
        const d = store[id];
        return d && d[key] !== undefined ? d[key] : def;
    }
    function savePluginData(id, key, value) {
        const s = Object.assign({}, store);
        s[id] = Object.assign({}, s[id] || {});
        s[id][key] = value;
        store = s;
        writer.restart();
        // Deferred: callers often save from inside a binding's change handler; notifying synchronously re-enters it.
        Qt.callLater(root.pluginDataChanged, id);
        return true;
    }
    function setGlobalVar(id, name, value) {
        const g = Object.assign({}, globalVars);
        g[id] = Object.assign({}, g[id] || {});
        g[id][name] = value;
        globalVars = g;
        globalVarChanged(id, name);
    }
    function getGlobalVar(id, name, def) {
        const g = globalVars[id];
        return g && g[name] !== undefined ? g[name] : def;
    }
    function reloadPlugin(id) { Quickshell.reload(false) }

    FileView {
        id: fv
        path: root.file
        blockLoading: true
    }
    Component.onCompleted: { try { store = JSON.parse(fv.text() || "{}") } catch (e) { console.warn("VorsShell: bad", file, e) } }

    // Debounced, atomic, private (the file was 0600 under DMS).
    Timer {
        id: writer
        interval: 300
        onTriggered: Quickshell.execDetached(["sh", "-c", 'umask 077 && printf "%s\\n" "$1" > "$2.tmp" && mv "$2.tmp" "$2"', "sh", JSON.stringify(root.store, null, 2), root.file])
    }
}
