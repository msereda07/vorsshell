import QtQuick
import qs.Common
import qs.Services

// Settings page root: a Column of its children; setting rows find it to load/save under pluginId.
Column {
    id: root
    required property string pluginId
    property var pluginService: PluginService
    signal settingChanged
    spacing: Theme.spacingL

    function saveValue(key, value) {
        pluginService.savePluginData(pluginId, key, value);
        settingChanged();
    }
    function loadValue(key, defaultValue) { return pluginService.loadPluginData(pluginId, key, defaultValue) }
    function reloadChildValues() {
        for (const c of children)
            if (c.loadValue && c.loadValue.length === 0) c.loadValue();
    }
    Connections {
        target: root.pluginService
        function onPluginDataChanged(id) { if (id === root.pluginId) root.reloadChildValues() }
    }
}
