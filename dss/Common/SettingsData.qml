pragma Singleton
import Quickshell
import qs.Services

Singleton {
    function getPluginSettingsForPlugin(id) { return PluginService.allData(id) }
}
