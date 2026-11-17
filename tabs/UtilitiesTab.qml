import QtQuick
import Quickshell
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import "../Features.js" as Features

// Utilities popout tab: view only; every action goes through the daemon's IPC target "vors-utilities".
Column {
    id: root
    property var pluginService: null
    property string pluginId: "vorsShell"
    property var closePopout: null

    spacing: Theme.spacingM
    padding: Theme.spacingM
    readonly property real inner: width - 2 * padding

    readonly property var gv: PluginService.globalVars["vorsShell"] ?? ({})
    readonly property var bins: gv.bins ?? null
    readonly property var u: gv.util ?? ({})
    property int ver: 0                         // bumped when plugin data changes
    readonly property var shelf: { ver; return pluginService ? pluginService.loadPluginData("vorsShell", "utilities.shelf", []) : [] }
    readonly property var dim: { ver; return pluginService ? pluginService.loadPluginData("vorsShell", "utilities.dim", {}) : ({}) }
    readonly property var apps: { NiriService.windows; return Array.from(new Set((NiriService.windows || []).map(w => w.app_id || "?"))).sort() }
    function on(id) { ver; return Features.isEnabled(pluginService, id, bins) }
    function ipc(fn, ...args) { Quickshell.execDetached(["dms", "ipc", "call", "vors-utilities", fn].concat(args.map(String))) }

    Connections {
        target: root.pluginService
        function onPluginDataChanged() { root.ver++ }
    }
    Component.onCompleted: { ClipboardService.refCount++; ClipboardService.refresh() }
    Component.onDestruction: ClipboardService.refCount--

    component Section: DCard {
        width: root.inner
        height: col.implicitHeight + 2 * pad + (title !== "" ? 28 : 0)   // DCard does not size itself
        default property alias body: col.data
        Column {
            id: col
            width: parent.width
            spacing: Theme.spacingS
        }
    }
    component Act: DButton {
        property bool active: false
        variant: active ? "filled" : "tonal"
    }

    Section {
        visible: root.on("quickToggles") || root.on("cleanUrl") || root.on("pastePlain") || root.on("cleaningMode") || root.on("radialMenu") || root.on("scratchpad")
        title: "Quick actions"
        Flow {
            width: parent.width
            spacing: Theme.spacingXS
            Act { visible: root.on("quickToggles"); text: "Theme"; iconName: SessionData.isLightMode ? "light_mode" : "dark_mode"; onClicked: root.ipc("toggleTheme") }
            Act { visible: root.on("quickToggles"); text: "DND"; iconName: "do_not_disturb_on"; active: SessionData.doNotDisturb; onClicked: root.ipc("toggleDnd") }
            Act { visible: root.on("quickToggles"); text: "Lock"; iconName: "lock"; onClicked: root.ipc("lockScreen") }
            Act { visible: root.on("quickToggles") && root.bins?.udisksctl === true; text: "Eject"; iconName: "eject"; onClicked: root.ipc("ejectDisks") }
            Act { visible: root.on("quickToggles"); text: "Empty trash"; iconName: "delete"; onClicked: root.ipc("emptyTrash") }
            Act { visible: root.on("scratchpad"); text: "Scratchpad"; iconName: "sticky_note_2"; onClicked: root.ipc("scratchpad") }
            Act { visible: root.on("cleaningMode"); text: "Clean mode"; iconName: "cleaning_services"; onClicked: { root.ipc("cleaningStart", ""); root.closePopout?.() } }
            Act { visible: root.on("radialMenu"); text: "Radial"; iconName: "radio_button_checked"; onClicked: { root.ipc("radial", ""); root.closePopout?.() } }
            Act { visible: root.on("cleanUrl"); text: "Clean URL"; iconName: "link"; onClicked: root.ipc("cleanUrl") }
            Act { visible: root.on("pastePlain"); text: "Paste plain"; iconName: "text_fields"; onClicked: { root.closePopout?.(); root.ipc("pastePlain") } }
        }
    }

    Section {
        visible: root.on("keepAwake")
        title: "Keep awake" + (root.u.keepAwake ? "  (" + (root.u.keepAwakeReason || "on") + ")" : "")
        Flow {
            width: parent.width
            spacing: Theme.spacingXS
            Repeater {
                model: [["15 min", 15], ["1 h", 60], ["4 h", 240], ["Indefinitely", 0]]
                DButton {
                    required property var modelData
                    text: modelData[0]
                    variant: "tonal"
                    onClicked: root.ipc("keepAwake", modelData[1])
                }
            }
            DButton { text: "Stop"; variant: root.u.keepAwake ? "filled" : "tonal"; onClicked: root.ipc("keepAwakeStop") }
        }
    }

    Section {
        visible: root.on("clipboard")
        title: "Clipboard"
        Flow {
            width: parent.width
            spacing: Theme.spacingXS
            DButton { text: "History"; iconName: "content_paste"; variant: "tonal"; onClicked: { root.ipc("clipboardHistory"); root.closePopout?.() } }
            DButton { text: "Pin latest"; iconName: "push_pin"; variant: "tonal"; onClicked: root.ipc("pinLatestClipboard") }
            DButton { visible: root.on("autoClear"); text: "Clear now"; iconName: "content_paste_off"; variant: "tonal"; onClicked: root.ipc("clearClipboard") }
        }
        StyledText {
            visible: ClipboardService.pinnedEntries.length === 0
            text: "No pinned favourites"
            color: Theme.surfaceVariantText
            font.pixelSize: Theme.fontSizeSmall
        }
        Repeater {
            model: ClipboardService.pinnedEntries.slice(0, 8)
            Rectangle {
                required property var modelData
                width: parent.width
                height: 32
                radius: Theme.cornerRadius
                color: pa.containsMouse ? Theme.surfaceContainerHigh : "transparent"
                StyledText {
                    anchors.fill: parent
                    anchors.leftMargin: Theme.spacingS
                    anchors.rightMargin: 36
                    verticalAlignment: Text.AlignVCenter
                    elide: Text.ElideRight
                    text: ClipboardService.getEntryPreview(modelData)
                    color: Theme.surfaceText
                }
                MouseArea { id: pa; anchors.fill: parent; hoverEnabled: true; onClicked: ClipboardService.copyEntry(modelData) }
                DIconButton {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    iconName: "keep_off"
                    onClicked: ClipboardService.unpinEntry(modelData)
                }
            }
        }
    }

    Section {
        visible: root.on("shelf")
        title: "Shelf"
        Rectangle {
            width: parent.width
            height: 56
            radius: Theme.cornerRadius
            color: drop.containsDrag ? Theme.primaryContainer : Theme.surfaceContainerHigh
            border.color: Theme.outline
            StyledText { anchors.centerIn: parent; text: "Drop files, links or text here"; color: Theme.surfaceVariantText }
            DropArea {
                id: drop
                anchors.fill: parent
                onDropped: d => {
                    if (d.urls.length)
                        d.urls.forEach(url => root.ipc("shelfAdd", String(url)));
                    else if (d.hasText)
                        root.ipc("shelfAdd", d.text);
                }
            }
        }
        Repeater {
            model: root.shelf
            Rectangle {
                id: row
                required property var modelData
                required property int index
                width: parent.width
                height: 36
                radius: Theme.cornerRadius
                color: ra.containsMouse ? Theme.surfaceContainerHigh : "transparent"
                DIcon { id: ic; x: Theme.spacingS; anchors.verticalCenter: parent.verticalCenter; size: 18; color: Theme.surfaceVariantText; name: modelData.kind === "file" ? "draft" : modelData.kind === "url" ? "link" : "notes" }
                StyledText {
                    anchors.left: ic.right
                    anchors.leftMargin: Theme.spacingS
                    anchors.right: btns.left
                    anchors.verticalCenter: parent.verticalCenter
                    elide: Text.ElideMiddle
                    color: Theme.surfaceText
                    text: modelData.kind === "file" ? modelData.value.split("/").pop() : modelData.value
                }
                // drag the row out into another app
                Item {
                    id: handle
                    width: row.width
                    height: row.height
                    Drag.active: ra.drag.active
                    Drag.dragType: Drag.Automatic
                    Drag.supportedActions: Qt.CopyAction
                    Drag.mimeData: row.modelData.kind === "file" ? { "text/uri-list": "file://" + encodeURI(row.modelData.value) + "\r\n", "text/plain": row.modelData.value } : row.modelData.kind === "url" ? { "text/uri-list": row.modelData.value + "\r\n", "text/plain": row.modelData.value } : { "text/plain": row.modelData.value }
                    Drag.onActiveChanged: if (!Drag.active) { x = 0; y = 0 }
                }
                MouseArea { id: ra; anchors.fill: parent; anchors.rightMargin: 100; hoverEnabled: true; drag.target: handle; onDoubleClicked: root.ipc("shelfOpen", row.index) }
                Row {
                    id: btns
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    DIconButton { iconName: "content_copy"; onClicked: root.ipc("shelfCopy", row.index) }
                    DIconButton { visible: row.modelData.kind !== "text"; iconName: "open_in_new"; onClicked: root.ipc("shelfOpen", row.index) }
                    DIconButton { iconName: "close"; onClicked: root.ipc("shelfRemove", row.index) }
                }
            }
        }
        DButton { visible: root.shelf.length > 0; text: "Clear shelf"; variant: "tonal"; onClicked: root.ipc("shelfClear") }
    }

    Section {
        visible: root.on("quitApps")
        title: "Quit apps"
        Flow {
            width: parent.width
            spacing: Theme.spacingXS
            DButton { text: "Quit all"; variant: "tonal"; danger: true; onClicked: root.ipc("quitAll") }
            DButton { text: "All but focused"; variant: "tonal"; onClicked: root.ipc("quitAllButFocused") }
        }
        Repeater {
            model: root.apps
            Rectangle {
                required property string modelData
                width: parent.width
                height: 32
                radius: Theme.cornerRadius
                color: "transparent"
                StyledText { anchors.left: parent.left; anchors.leftMargin: Theme.spacingS; anchors.right: qb.left; anchors.verticalCenter: parent.verticalCenter; elide: Text.ElideRight; text: modelData; color: Theme.surfaceText }
                DIconButton { id: qb; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; iconName: "close"; onClicked: root.ipc("quitApp", modelData) }
            }
        }
    }

    Section {
        visible: root.on("displays")
        title: "Displays"
        Repeater {
            model: Quickshell.screens
            Column {
                required property var modelData
                width: parent.width
                StyledText { text: modelData.name + "  (extra dimming)"; color: Theme.surfaceVariantText; font.pixelSize: Theme.fontSizeSmall }
                DSlider {
                    width: parent.width
                    minimum: 0
                    maximum: 80
                    unit: "%"
                    value: root.dim[modelData.name] || 0
                    onSliderDragFinished: v => root.ipc("dim", v, modelData.name)
                }
            }
        }
        Flow {
            visible: root.bins?.ddcutil === true
            width: parent.width
            spacing: Theme.spacingXS
            StyledText { text: "Monitor speaker"; color: Theme.surfaceVariantText; height: 32; verticalAlignment: Text.AlignVCenter }
            DButton { text: "-10"; variant: "tonal"; onClicked: root.ipc("monitorVolumeStep", -10) }
            DButton { text: "+10"; variant: "tonal"; onClicked: root.ipc("monitorVolumeStep", 10) }
        }
    }
}
