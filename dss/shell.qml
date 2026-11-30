//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
// Registers the DMS stand-in modules; VorsShell's own files (one level up) import them by these names.
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import qs.Modules.Plugins
import qs.Modals.FileBrowser

// VorsShell under DarkShadow's Shell: its own quickshell instance (run with dss/run). DSS has no plugin API, so the
// DMS bar pill becomes a panel opened by IPC/keybind, the DMS launcher becomes our command bar, settings a window.
ShellRoot {
    id: shell
    readonly property string pluginDir: Quickshell.env("VORS_ROOT") || Quickshell.shellDir.replace(/\/dss\/?$/, "")
    function load(file, props) {
        const c = Qt.createComponent("file://" + pluginDir + "/" + file);
        const o = c.status === Component.Ready ? c.createObject(shell, props) : null;
        if (!o)
            console.warn("VorsShell(dss):", file, "failed:", c.errorString());
        return o;
    }

    property var widget: null
    property var launcher: null
    Component.onCompleted: {
        load("VorsDaemon.qml", { pluginService: PluginService, pluginId: "vorsShell" });
        widget = load("VorsWidget.qml", { pluginService: PluginService, pluginId: "vorsShell" });
        launcher = load("VorsLauncher.qml", { pluginService: PluginService });
    }

    readonly property var focusedScreen: Quickshell.screens.find(s => s.name === NiriService.currentOutput) ?? Quickshell.screens[0]
    readonly property bool panelOpen: !!widget && widget.popoutOpen

    IpcHandler {
        target: "vors-dss"
        function toggle(): string { shell.widget?.togglePopout(); return "ok" }
        function open(): string { shell.widget?.triggerPopout(); return "ok" }
        function close(): string { shell.widget?.closePopout(); return "ok" }
        function settings(): string { settingsWin.visible = true; return "ok" }
        function commandBar(): string { bar.toggle(""); return "ok" }
    }
    // VorsLauncher re-opens "the launcher" through this DMS target when async results land.
    IpcHandler {
        target: "launcher"
        function openQuery(q: string): string { bar.reopen(q.replace(/^>/, "")); return "ok" }
        function toggle(): string { bar.toggle(""); return "ok" }
    }

    // ---- tab panel (VorsWidget's popout) ----
    PanelWindow {
        id: panel
        visible: shell.panelOpen
        screen: shell.focusedScreen
        anchors { top: true; bottom: true; left: true; right: true }
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "vorsshell"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

        MouseArea {
            anchors.fill: parent
            onClicked: shell.widget.closePopout()
        }
        Rectangle {
            id: card
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.margins: Theme.spacingM
            width: (shell.widget?.popoutWidth ?? 520) + 2 * Theme.spacingM
            height: head.height + (body.item?.implicitHeight ?? 640) + 3 * Theme.spacingM
            radius: Theme.cornerRadiusL
            color: Theme.surface
            border.width: 1
            border.color: Theme.outlineVariant
            focus: true
            Keys.onEscapePressed: shell.widget.closePopout()
            MouseArea { anchors.fill: parent }   // clicks inside do not close

            Row {
                id: head
                x: Theme.spacingM
                y: Theme.spacingM
                width: parent.width - 2 * Theme.spacingM
                height: 32
                StyledText {
                    width: parent.width - 3 * 32
                    anchors.verticalCenter: parent.verticalCenter
                    text: "VorsShell"
                    font.pixelSize: Theme.fontSizeLarge
                    font.weight: Theme.fontWeightMedium
                }
                DActionButton { iconName: "terminal"; tooltipText: "Command bar"; onClicked: { shell.widget.closePopout(); bar.toggle("") } }
                DActionButton { iconName: "settings"; tooltipText: "Settings"; onClicked: settingsWin.visible = true }
                DActionButton { iconName: "close"; tooltipText: "Close"; onClicked: shell.widget.closePopout() }
            }
            Loader {
                id: body
                x: Theme.spacingM
                anchors.top: head.bottom
                anchors.topMargin: Theme.spacingM
                // VorsWidget binds the tab's width in onLoaded; the first 0 -> final width change after that leaves
                // width-derived bindings in the tab stale (Qt quirk; DMS created the popout at its final size).
                // A 1px nudge once laid out makes them re-evaluate.
                property int nudge: 1
                width: parent.width - 2 * Theme.spacingM - nudge
                active: shell.panelOpen
                sourceComponent: shell.widget?.popoutContent ?? null
                onLoaded: {
                    item.closePopout = () => shell.widget.closePopout();
                    nudge = 1;
                    Qt.callLater(() => nudge = 0);
                }
            }
        }
    }

    // ---- settings (VorsSettings.qml) ----
    FloatingWindow {
        id: settingsWin
        visible: false
        title: "VorsShell Settings"
        implicitWidth: 760
        implicitHeight: 860
        color: Theme.surface
        DFlickable {
            anchors.fill: parent
            contentWidth: width
            contentHeight: (page.item?.implicitHeight ?? 0) + 2 * Theme.spacingL
            clip: true
            Loader {
                id: page
                x: Theme.spacingL
                y: Theme.spacingL
                width: parent.width - 2 * Theme.spacingL
                active: settingsWin.visible
                source: "file://" + shell.pluginDir + "/VorsSettings.qml"
            }
        }
    }

    // ---- command bar (VorsLauncher.qml) ----
    PanelWindow {
        id: bar
        property string query: ""
        property var items: []
        property int sel: 0
        property double closedAt: 0
        function refresh() {
            items = shell.launcher ? shell.launcher.getItems(query) : [];
            sel = Math.min(sel, Math.max(0, items.length - 1));
        }
        function show(q) { query = q; field.text = q; sel = 0; visible = true; refresh(); field.forceActiveFocus() }
        function toggle(q) { visible ? hide() : show(q) }
        function hide() { visible = false; closedAt = Date.now() }
        // ponytail: async results re-open the bar via IPC (DMS behaviour); ignored right after the user closed it.
        function reopen(q) {
            if (!visible) { if (Date.now() - closedAt > 3000) show(q); return }
            if (q !== query) field.text = q;
            query = q;
            refresh();
        }
        function run(i) {
            const it = items[i];
            if (!it) return;
            hide();
            shell.launcher.executeItem(it);
        }

        visible: false
        screen: shell.focusedScreen
        anchors { top: true; bottom: true; left: true; right: true }
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "vorsshell-commandbar"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
        Connections {
            target: shell.launcher
            function onItemsChanged() { if (bar.visible) bar.refresh() }
        }

        MouseArea { anchors.fill: parent; onClicked: bar.hide() }
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            y: parent.height * 0.18
            width: Math.min(680, parent.width - 32)
            height: field.height + list.height + 3 * Theme.spacingM
            radius: Theme.cornerRadiusL
            color: Theme.surface
            border.width: 1
            border.color: Theme.outlineVariant
            MouseArea { anchors.fill: parent }

            DTextField {
                id: field
                x: Theme.spacingM
                y: Theme.spacingM
                width: parent.width - 2 * Theme.spacingM
                height: 44
                leftIconName: "terminal"
                placeholderText: "Apps, windows, snippets, actions, 12*7, 5 km in mi, clip …"
                onTextEdited: { bar.query = text; bar.sel = 0; bar.refresh() }
                onAccepted: bar.run(bar.sel)
                Keys.onEscapePressed: bar.hide()
                Keys.onDownPressed: bar.sel = Math.min(bar.sel + 1, bar.items.length - 1)
                Keys.onUpPressed: bar.sel = Math.max(bar.sel - 1, 0)
            }
            ListView {
                id: list
                x: Theme.spacingM
                anchors.top: field.bottom
                anchors.topMargin: Theme.spacingM
                width: parent.width - 2 * Theme.spacingM
                height: Math.min(contentHeight, 9 * 48)
                clip: true
                model: bar.items
                currentIndex: bar.sel
                delegate: Rectangle {
                    id: row
                    required property var modelData
                    required property int index
                    readonly property string icon: modelData.icon || ""
                    width: list.width
                    height: 48
                    radius: Theme.cornerRadiusS
                    color: index === bar.sel ? Theme.withAlpha(Theme.primary, 0.16) : "transparent"
                    DIcon {
                        id: mi
                        visible: row.icon.startsWith("material:") || row.icon === ""
                        x: Theme.spacingS
                        anchors.verticalCenter: parent.verticalCenter
                        name: row.icon.replace(/^material:/, "") || "chevron_right"
                        size: 24
                        color: Theme.primary
                    }
                    IconImage {
                        visible: !mi.visible
                        x: Theme.spacingS
                        anchors.verticalCenter: parent.verticalCenter
                        implicitSize: 24
                        source: visible ? Quickshell.iconPath(row.icon, true) : ""
                    }
                    Column {
                        x: 48
                        width: parent.width - 56
                        anchors.verticalCenter: parent.verticalCenter
                        StyledText { width: parent.width; text: row.modelData.name || ""; elide: Text.ElideRight }
                        StyledText {
                            visible: text !== ""
                            width: parent.width
                            text: row.modelData.comment || ""
                            elide: Text.ElideRight
                            font.pixelSize: Theme.fontSizeSmall
                            color: Theme.surfaceVariantText
                        }
                    }
                    StateLayer {
                        anchors.fill: parent
                        cornerRadius: parent.radius
                        onClicked: bar.run(row.index)
                    }
                }
            }
        }
    }
}
