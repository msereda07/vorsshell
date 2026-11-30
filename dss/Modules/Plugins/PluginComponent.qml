import QtQuick
import Quickshell
import qs.Services

// DMS bar-widget component, minus the bar: dss/shell.qml shows `popoutContent` in its own panel while popoutOpen.
Scope {
    id: root
    property var pluginService: PluginService
    property string pluginId: ""
    readonly property var pluginData: { PluginService.store; return PluginService.allData(pluginId) }
    property string layerNamespacePlugin: ""
    property int popoutWidth: 400
    property int popoutHeight: 400
    property int iconSize: 18
    property int textSize: 13
    property var pillClickAction: null
    property var pillRightClickAction: null
    property Component horizontalBarPill: null
    property Component verticalBarPill: null
    property Component popoutContent: null
    property bool popoutOpen: false

    // Deferred so the panel is never built inside the caller's binding update (stale sizes otherwise).
    function triggerPopout() { Qt.callLater(() => popoutOpen = true) }
    function closePopout() { popoutOpen = false }
    function togglePopout() { popoutOpen = !popoutOpen }
}
