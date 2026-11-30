pragma Singleton
import Quickshell

// DSS has its own island with no activity API: VorsShell's island bridge sees "unavailable" and stays quiet.
Singleton {
    readonly property bool islandAvailable: false
    readonly property bool activitiesAvailable: false
    property var entries: []
    property var renderers: ({})
    signal actionInvoked(string source, string id, string action)
    function publish(entry) {}
    function remove(source, id) {}
    function clearSource(source) {}
    function registerRenderer(id, comp) {}
    function open() {}
}
