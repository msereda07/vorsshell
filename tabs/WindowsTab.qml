import QtQuick
import Quickshell
import qs.Common
import qs.Services
import qs.DCommon.Widgets

// Windows tab: searchable window switcher (MRU) + layout buttons acting on the focused window.
Column {
    id: root
    property var pluginService: null
    property string pluginId: "vorsShell"
    property var closePopout: null

    spacing: Theme.spacingM
    padding: Theme.spacingM
    readonly property real inner: width - 2 * padding

    property string query: ""
    property string output: ""
    property int sel: 0
    property string pendingFn: ""

    readonly property var outputNames: Object.keys(NiriService.outputs || {})
    readonly property var list: {
        const q = query.trim().toLowerCase();
        const ws = {};
        NiriService.allWorkspaces.forEach(w => ws[w.id] = w);
        return NiriService.windows.map(w => ({ w: w, ws: ws[w.workspace_id] || {} })).filter(e => (!output || e.ws.output === output) && (!q || (e.w.title || "").toLowerCase().includes(q) || (e.w.app_id || "").toLowerCase().includes(q))).sort((a, b) => ts(b.w) - ts(a.w));
    }
    function ts(w) {
        const t = w.focus_timestamp;
        return t ? t.secs * 1e9 + t.nanos : 0;
    }
    function activate(w) {
        NiriService.focusWindow(w.id);
        closePopout?.();
    }
    // Layout actions run after the popout closes so niri's focus is back on the target window.
    function layout(fn) {
        pendingFn = fn;
        closePopout?.();
        delay.restart();
    }
    Timer {
        id: delay
        interval: 250
        onTriggered: Quickshell.execDetached(["dms", "ipc", "call", "vors-windows", root.pendingFn])
    }

    Component.onCompleted: search.forceActiveFocus()
    Connections {
        target: PluginService
        function onGlobalVarChanged(id, name) {
            if (id === "vorsShell" && name === "switcherFocus")
                search.forceActiveFocus();
        }
    }

    property bool showLayout: false
    DButton {
        text: root.showLayout ? "Hide layout actions" : "Layout actions"
        variant: "text"
        onClicked: root.showLayout = !root.showLayout
    }
    Flow {
        visible: root.showLayout
        width: root.inner
        spacing: Theme.spacingXS
        Repeater {
            model: [["Width", "columnWidthNext"], ["Maximize", "maximize"], ["Fullscreen", "fullscreen"], ["Center", "center"], ["Float", "toggleFloating"], ["Left", "snapLeft"], ["Right", "snapRight"], ["Top", "snapTop"], ["Bottom", "snapBottom"], ["TL", "snapTopLeft"], ["TR", "snapTopRight"], ["BL", "snapBottomLeft"], ["BR", "snapBottomRight"], ["Restore", "restore"], ["Monitor", "toMonitorNext"]]
            DButton {
                required property var modelData
                text: modelData[0]
                variant: "tonal"
                onClicked: root.layout(modelData[1])
            }
        }
    }

    Row {
        width: root.inner
        spacing: Theme.spacingS
        DSearchField {
            id: search
            width: parent.width - (outSel.visible ? outSel.width + parent.spacing : 0)
            placeholderText: "Search windows"
            onTextChanged: {
                root.query = text;
                root.sel = 0;
            }
            Keys.onDownPressed: root.sel = Math.min(root.sel + 1, root.list.length - 1)
            Keys.onUpPressed: root.sel = Math.max(root.sel - 1, 0)
            onAccepted: if (root.list[root.sel]) root.activate(root.list[root.sel].w)
        }
        DDropdown {
            id: outSel
            visible: root.outputNames.length > 1
            width: 140
            options: ["All"].concat(root.outputNames)
            currentValue: root.output || "All"
            onValueChanged: v => {
                root.output = v === "All" ? "" : v;
                root.sel = 0;
            }
        }
    }

    Repeater {
        model: root.list
        Rectangle {
            id: row
            required property var modelData
            required property int index
            width: root.inner
            height: 52
            radius: Theme.cornerRadius
            color: index === root.sel || ma.containsMouse ? Theme.surfaceContainerHigh : Theme.surfaceContainer
            readonly property string appId: modelData.w.app_id || ""
            Row {
                anchors.fill: parent
                anchors.margins: Theme.spacingS
                spacing: Theme.spacingS
                Image {
                    width: 32
                    height: 32
                    anchors.verticalCenter: parent.verticalCenter
                    sourceSize: Qt.size(32, 32)
                    source: Quickshell.iconPath(DesktopEntries.heuristicLookup(Paths.moddedAppId(row.appId))?.icon || row.appId, true)
                }
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 32 - Theme.spacingS
                    StyledText {
                        width: parent.width
                        elide: Text.ElideRight
                        text: row.modelData.w.title || row.appId || "(untitled)"
                        color: Theme.surfaceText
                        font.pixelSize: Theme.fontSizeMedium
                    }
                    StyledText {
                        width: parent.width
                        elide: Text.ElideRight
                        text: row.appId + "  -  ws " + (row.modelData.ws.idx ?? "?") + (row.modelData.ws.output ? "  " + row.modelData.ws.output : "") + (row.modelData.w.is_floating ? "  floating" : "")
                        color: Theme.surfaceVariantText
                        font.pixelSize: Theme.fontSizeSmall
                    }
                }
            }
            MouseArea {
                id: ma
                anchors.fill: parent
                hoverEnabled: true
                onClicked: root.activate(row.modelData.w)
            }
        }
    }

    StyledText {
        visible: root.list.length === 0
        text: "No windows"
        color: Theme.surfaceVariantText
        font.pixelSize: Theme.fontSizeMedium
    }
}
