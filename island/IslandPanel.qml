import QtQuick
import Quickshell
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import "../Features.js" as Features

// Expanded island face of the "vorsshell" hub: tab row + Agents / Quick / Status / Shelf pages.
// bridge = IslandBridge (state, formatting, tab); face.host = the island's LiveActivityFace Loader (close()).
Item {
    id: root
    property var bridge: null
    property Item face: null
    readonly property Item host: face ? face.host : null

    readonly property var gv: PluginService.globalVars["vorsShell"] ?? ({})
    readonly property real pad: Theme.spacingL
    readonly property real maxBody: 440
    readonly property var labels: ({ agents: "Agents", quick: "Quick", status: "Status", shelf: "Shelf" })
    readonly property var popoutTab: ({ agents: "agents", quick: "utilities", status: "system", shelf: "utilities" })
    readonly property var shelf: gv.shelf ?? null
    // While a shelf tile is dragged out the island shrinks to its header, uncovering the drop destination.
    readonly property bool stepAside: bridge?.currentTab === "shelf" && (shelf?.stepAside ?? false)
    function on(id) { return bridge ? bridge.on(id) : false }
    function ipc(args) { Quickshell.execDetached(["dms", "ipc", "call"].concat(args)) }
    function close() { host?.close(); }
    // Collapse first so pickers / captures don't see the island.
    function later(args) {
        close();
        Quickshell.execDetached(["sh", "-c", 'sleep 0.4; exec dms ipc call "$@"', "sh"].concat(args));
    }

    implicitWidth: 480
    implicitHeight: pad * 2 + header.height + (stepAside ? 0 : Theme.spacingM + Math.min(maxBody, page.item ? page.item.implicitHeight : 0))

    // Status page: ask SystemDaemon for live samples while visible (counter; the System tab uses sysWatch).
    property bool watching: false
    function setWatch(w) {
        if (w === watching)
            return;
        watching = w;
        PluginService.setGlobalVar("vorsShell", "sysLite", Math.max(0, (PluginService.getGlobalVar("vorsShell", "sysLite", 0) || 0) + (w ? 1 : -1)));
    }
    readonly property bool wantWatch: bridge?.currentTab === "status" && (host?.live ?? false)
    onWantWatchChanged: setWatch(wantWatch)
    Component.onCompleted: setWatch(wantWatch)
    Component.onDestruction: setWatch(false)

    Item {
        id: header
        x: root.pad
        y: root.pad
        width: root.width - 2 * root.pad
        height: Math.max(tabs.height, closeBtn.height)

        DButtonGroup {
            id: tabs
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            visible: (root.bridge?.sections.length ?? 0) > 1
            size: "small"
            checkEnabled: false
            arrowKeysSelect: false
            model: (root.bridge?.sections ?? []).map(s => root.labels[s])
            currentIndex: (root.bridge?.sections ?? []).indexOf(root.bridge?.currentTab)
            onSelectionChanged: (index, selected) => {
                if (selected && root.bridge)
                    root.bridge.tab = root.bridge.sections[index];
            }
        }
        StyledText {
            visible: !tabs.visible
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: root.labels[root.bridge?.currentTab] ?? ""
            font.pixelSize: Theme.fontSizeMedium
            font.weight: Theme.fontWeightMedium
            color: Theme.surfaceText
        }
        Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.spacingXS
            DActionButton {
                iconName: "open_in_new"
                tooltipText: "Open in VorsShell"
                onClicked: {
                    root.close();
                    root.ipc(["vors", "openTab", root.popoutTab[root.bridge.currentTab]]);
                }
            }
            DActionButton {
                id: closeBtn
                iconName: "close"
                tooltipText: "Close"
                // On the Shelf tab this is the shelf's close button ("clear when closed").
                onClicked: root.bridge?.currentTab === "shelf" && root.shelf ? root.shelf.close(true) : root.close()
            }
        }
    }

    DFlickable {
        id: flick
        x: root.pad
        y: header.y + header.height + Theme.spacingM
        width: root.width - 2 * root.pad
        height: root.stepAside ? 0 : Math.min(root.maxBody, contentHeight)
        clip: true
        contentWidth: width
        contentHeight: page.item ? page.item.implicitHeight : 0
        interactive: contentHeight > height

        Loader {
            id: page
            width: flick.width
            sourceComponent: root.bridge?.currentTab === "quick" ? quickPage : root.bridge?.currentTab === "status" ? statusPage : root.bridge?.currentTab === "shelf" ? shelfPage : agentsPage
        }
    }

    // ---- building blocks ----
    component Caption: StyledText {
        width: parent ? parent.width : implicitWidth
        elide: Text.ElideRight
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
    }
    component Pair: Item {
        property string lt: ""
        property string rt: ""
        property color ltColor: Theme.surfaceText
        width: parent ? parent.width : 0
        height: l.implicitHeight
        StyledText { id: l; text: parent.lt; width: parent.width - r.implicitWidth - Theme.spacingS; elide: Text.ElideRight; font.pixelSize: Theme.fontSizeSmall; color: parent.ltColor }
        StyledText { id: r; text: parent.rt; anchors.right: parent.right; font.pixelSize: Theme.fontSizeSmall; color: Theme.surfaceVariantText }
    }
    component Meter: Rectangle {
        property real value: 0   // 0..100
        width: parent ? parent.width : 0
        height: 6
        radius: 3
        color: Theme.withAlpha(Theme.surfaceText, 0.12)
        Rectangle {
            width: parent.width * Math.min(1, Math.max(0, parent.value / 100))
            height: parent.height
            radius: parent.radius
            color: parent.value >= 90 ? Theme.error : parent.value >= 70 ? Theme.warning : Theme.primary
        }
    }
    component Panel: Rectangle {
        default property alias body: col.data
        width: parent ? parent.width : 0
        height: col.implicitHeight + 2 * Theme.spacingM
        radius: Theme.cornerRadius
        color: Theme.withAlpha(Theme.surfaceText, 0.05)
        Column {
            id: col
            x: Theme.spacingM
            y: Theme.spacingM
            width: parent.width - 2 * Theme.spacingM
            spacing: Theme.spacingXS
        }
    }

    // ---- Agents ----
    Component {
        id: agentsPage
        Column {
            id: ap
            spacing: Theme.spacingS
            readonly property var ag: root.gv.agents ?? null
            readonly property var live: root.bridge?.live ?? []
            readonly property var cards: root.on("usage") || root.on("limits") ? (ag?.cards ?? []).filter(c => c.all.requests > 0 || c.windows.length > 0 || live.some(l => l.src === c.id)) : []
            function until(epoch) {
                if (!epoch)
                    return "";
                const s = epoch - Date.now() / 1000;
                if (s <= 0)
                    return "renewed";
                const d = Math.floor(s / 86400), h = Math.floor(s % 86400 / 3600), m = Math.floor(s % 3600 / 60);
                return "resets in " + (d > 0 ? d + "d " + h + "h" : h > 0 ? h + "h " + m + "m" : m + "m");
            }
            function winName(w) { return w.kind === "session" ? (w.minutes ? Math.round(w.minutes / 60) + "-hour" : "5-hour") : w.kind === "weekly" ? "Weekly" : "Limit" }
            function since(epoch) {
                const s = Math.max(0, Date.now() / 1000 - epoch);
                return s < 90 ? Math.round(s) + " s" : s < 5400 ? Math.round(s / 60) + " min" : Math.round(s / 3600) + " h";
            }

            Caption {
                visible: !ap.ag
                text: root.on("usage") || root.on("liveSessions") ? "Scanning agent logs..." : "Agent features are off (Settings > Features > Agents)"
            }
            Caption {
                visible: !!ap.ag && ap.cards.length === 0 && ap.live.length === 0
                text: "No agent activity in the last 30 days"
            }

            Repeater {
                model: ap.cards
                Panel {
                    id: card
                    required property var modelData
                    readonly property var mine: ap.live.filter(l => l.src === modelData.id)
                    Item {
                        width: parent.width
                        height: Math.max(nameRow.height, todayText.implicitHeight)
                        Row {
                            id: nameRow
                            spacing: Theme.spacingXS
                            anchors.verticalCenter: parent.verticalCenter
                            DIcon {
                                anchors.verticalCenter: parent.verticalCenter
                                name: card.mine.length ? "smart_toy" : "memory"
                                size: Theme.iconSizeSmall
                                color: card.mine.length ? Theme.primary : Theme.surfaceVariantText
                                filled: true
                            }
                            StyledText {
                                anchors.verticalCenter: parent.verticalCenter
                                text: card.modelData.name + (card.modelData.plan ? "  ·  " + card.modelData.plan : "")
                                font.pixelSize: Theme.fontSizeMedium
                                font.weight: Theme.fontWeightMedium
                                color: Theme.surfaceText
                            }
                        }
                        StyledText {
                            id: todayText
                            visible: root.on("usage")
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Today " + root.bridge.money(card.modelData.today.cost) + " · " + root.bridge.tok(card.modelData.today.tokens) + " tok"
                            font.pixelSize: Theme.fontSizeSmall
                            color: Theme.surfaceVariantText
                        }
                    }
                    Repeater {
                        model: root.on("limits") ? card.modelData.windows : []
                        Column {
                            required property var modelData
                            width: parent.width
                            spacing: 3
                            topPadding: Theme.spacingXS
                            Pair { lt: ap.winName(modelData) + "  " + Math.round(modelData.used) + "%"; rt: ap.until(modelData.resets) }
                            Meter { value: modelData.used }
                        }
                    }
                    Item {
                        visible: card.mine.length > 0
                        width: 1
                        height: Theme.spacingXS
                    }
                    Repeater {
                        model: card.mine
                        Pair {
                            required property var modelData
                            ltColor: Theme.primary
                            lt: "●  " + (modelData.project || "session")
                            rt: modelData.start ? "working " + ap.since(modelData.start) : "active " + ap.since(modelData.last) + " ago"
                        }
                    }
                }
            }
            Caption {
                visible: !!ap.ag && root.on("liveSessions") && ap.live.length === 0 && ap.cards.length > 0
                text: "No agent is working right now"
            }
        }
    }

    // ---- Quick ----
    Component {
        id: quickPage
        Grid {
            id: grid
            columns: 4
            spacing: Theme.spacingS
            readonly property real cell: (width - (columns - 1) * spacing) / columns
            readonly property var util: root.gv.util ?? ({})
            readonly property var items: [
                { f: "keepAwake", icon: "coffee", label: "Keep awake", on: util.keepAwake === true, run: () => root.ipc(["vors-utilities", "keepAwakeToggle"]) },
                { f: "micTools", icon: root.gv.micMuted ? "mic_off" : "mic", label: root.gv.micMuted ? "Mic muted" : "Mic on", on: root.gv.micMuted === true, run: () => root.ipc(["vors-sound", "toggleMicMute"]) },
                { f: "outputSwitcher", icon: "speaker_group", label: "Next output", on: false, run: () => root.ipc(["vors-sound", "cycleOutput"]) },
                { f: "cleanUrl", icon: "link", label: "Clean URL", on: false, run: () => root.ipc(["vors-utilities", "cleanUrl"]) },
                { f: "screenshot", icon: "screenshot_region", label: "Screenshot", on: false, run: () => root.later(["vors-tools", "screenshot", "region"]) },
                { f: "recording", icon: root.gv.recording ? "stop_circle" : "videocam", label: root.gv.recording ? "Stop rec" : "Record", on: root.gv.recording === true, run: () => root.gv.recording ? root.ipc(["vors-tools", "recordStop"]) : root.later(["vors-tools", "recordToggle"]) },
                { f: "colorPicker", icon: "colorize", label: "Pick color", on: false, run: () => root.later(["vors-tools", "colorPick"]) },
                { f: "", icon: "dashboard_customize", label: "VorsShell", on: false, run: () => { root.close(); root.ipc(["vors", "openTab", "utilities"]); } }
            ].filter(x => !x.f || root.on(x.f))

            Repeater {
                model: grid.items
                Rectangle {
                    id: tile
                    required property var modelData
                    width: grid.cell
                    height: 64
                    radius: Theme.cornerRadius
                    color: modelData.on ? Theme.ccTileActiveBg : Theme.withAlpha(Theme.surfaceText, 0.05)
                    Column {
                        anchors.centerIn: parent
                        width: parent.width - Theme.spacingS
                        spacing: Theme.spacingXS
                        DIcon {
                            anchors.horizontalCenter: parent.horizontalCenter
                            name: tile.modelData.icon
                            size: Theme.iconSize
                            color: tile.modelData.on ? Theme.ccTileActiveText : Theme.primary
                            filled: tile.modelData.on
                        }
                        StyledText {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                            text: tile.modelData.label
                            font.pixelSize: Theme.fontSizeSmall
                            color: tile.modelData.on ? Theme.ccTileActiveText : Theme.surfaceText
                        }
                    }
                    StateLayer {
                        anchors.fill: parent
                        cornerRadius: tile.radius
                        stateColor: tile.modelData.on ? Theme.ccTileActiveText : Theme.surfaceText
                        cursorShape: Qt.PointingHandCursor
                        onClicked: tile.modelData.run()
                    }
                }
            }
        }
    }

    // ---- Shelf (shared card: shelf/ShelfOverlay.qml) ----
    Component {
        id: shelfPage
        Loader {
            id: sl
            height: item ? item.implicitHeight : 0
            property var counted: null
            Component.onCompleted: {
                if (!root.shelf)
                    return;
                counted = root.shelf;
                counted.islandViews++;
                setSource(Qt.resolvedUrl("../shelf/ShelfOverlay.qml") + root.bridge.rev, { svc: root.shelf, mode: "island" });
            }
            Component.onDestruction: if (counted) counted.islandViews = Math.max(0, counted.islandViews - 1)
        }
    }

    // ---- Status ----
    Component {
        id: statusPage
        Column {
            id: sp
            spacing: Theme.spacingS
            readonly property var s: root.gv.sysSample ?? null
            readonly property var gpu: s?.gpu?.[0] ?? null
            readonly property var rootDisk: (s?.disks ?? []).find(d => d.mount === "/") ?? (s?.disks ?? [])[0] ?? null
            function pct(v) { return Math.round(v || 0) + "%" }
            function bytes(b) {
                const u = ["B", "KB", "MB", "GB", "TB"];
                let i = 0;
                while (b >= 1024 && i < 4) {
                    b /= 1024;
                    i++;
                }
                return (i > 1 ? b.toFixed(1) : Math.round(b)) + " " + u[i];
            }
            readonly property var rows: !s ? [] : [
                { label: "CPU", value: s.cpu, text: pct(s.cpu) + (s.cpuTemp !== null && s.cpuTemp !== undefined ? "  ·  " + Math.round(s.cpuTemp) + "°C" : "") + "  ·  load " + (s.load ?? []).join(" ") },
                { label: "Memory", value: s.memUsedPct, text: pct(s.memUsedPct) + "  ·  " + bytes(s.mem.total - s.mem.avail) + " of " + bytes(s.mem.total) },
                gpu && gpu.util !== null ? { label: "GPU", value: gpu.util, text: pct(gpu.util) + (gpu.temp ? "  ·  " + Math.round(gpu.temp) + "°C" : "") } : null,
                rootDisk ? { label: "Disk " + rootDisk.mount, value: 100 * (1 - rootDisk.free / rootDisk.total), text: bytes(rootDisk.free) + " free of " + bytes(rootDisk.total) } : null,
                s.battery ? { label: "Battery", value: s.battery.pct, text: pct(s.battery.pct) + "  ·  " + (s.battery.status || "") } : null
            ].filter(x => x)

            Caption {
                visible: !sp.s
                text: root.on("monitor") || root.on("barReadouts") ? "Waiting for the first sample..." : "System monitor is off (Settings > Features > System)"
            }
            Repeater {
                model: sp.rows
                Column {
                    required property var modelData
                    width: sp.width
                    spacing: 3
                    Pair { lt: modelData.label; rt: modelData.text }
                    Meter { value: modelData.value }
                }
            }
            Pair {
                visible: !!sp.s
                lt: "Network"
                rt: sp.s ? "↓ " + sp.bytes(sp.s.net.rx) + "/s   ↑ " + sp.bytes(sp.s.net.tx) + "/s" + (sp.s.net.ip ? "  ·  " + sp.s.net.ip : "") : ""
            }
            // Fans (SystemDaemon's fan helper, sysInfo.fan): rpm per visible channel + profile switch.
            Column {
                readonly property var fan: root.gv.sysInfo?.fan ?? null
                readonly property var chans: (fan?.chans ?? []).filter(c => !c.hidden)
                readonly property var profiles: [["auto", "Auto"], ["silent", "Silent"], ["balanced", "Bal."], ["performance", "Perf"], ["full", "Full"], ["custom", "Custom"]]
                visible: root.on("fanControl") && !!fan && fan.state !== "off"
                width: sp.width
                spacing: Theme.spacingXS
                topPadding: Theme.spacingXS
                Pair {
                    lt: "Fans"
                    ltColor: parent.fan?.failsafe ? Theme.error : Theme.surfaceText
                    rt: !parent.fan ? "" : parent.fan.failsafe ? "FAILSAFE · 100%" : parent.chans.length ? "Profile: " + parent.fan.profile.charAt(0).toUpperCase() + parent.fan.profile.slice(1) : ""
                }
                Repeater {
                    model: parent.chans
                    Pair {
                        required property var modelData
                        lt: "   " + modelData.name
                        ltColor: Theme.surfaceVariantText
                        rt: (modelData.rpm !== null ? Math.round(modelData.rpm) + " rpm" : "no tach") + "  ·  " + (modelData.pct ?? "-") + "%" + (modelData.state === "curve" && modelData.temp !== null ? "  ·  " + Math.round(modelData.temp) + "°C" : "")
                    }
                }
                Caption {
                    visible: !!parent.fan && (parent.fan.state === "driver" || parent.fan.state === "denied" || parent.fan.state === "failsafe")
                    wrapMode: Text.WordWrap
                    elide: Text.ElideNone
                    text: parent.fan?.reason ?? ""
                }
                DButtonGroup {
                    visible: parent.chans.length > 0
                    size: "small"
                    model: parent.profiles.map(p => p[1])
                    currentIndex: Math.max(0, parent.profiles.findIndex(p => p[0] === (parent.fan?.profile ?? "auto")))
                    onSelectionChanged: (i, sel) => { if (sel) root.ipc(["vors-system", "setFanProfile", parent.profiles[i][0]]) }
                }
            }
        }
    }
}
