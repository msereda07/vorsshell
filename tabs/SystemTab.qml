import QtQuick
import Quickshell
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import "../Features.js" as Features

// System popout tab. Samples expensive data (processes/GPU) only while this tab exists (global var sysWatch).
Column {
    id: root
    property var pluginService: null
    property string pluginId: "vorsShell"
    property var closePopout: null

    spacing: Theme.spacingM
    padding: Theme.spacingM
    readonly property real inner: width - 2 * padding

    readonly property var gv: PluginService.globalVars["vorsShell"] ?? ({})
    readonly property var s: gv.sysSample ?? null
    readonly property var h: gv.sysHist ?? ({})
    readonly property var info: gv.sysInfo ?? ({})
    readonly property var fan: info.fan ?? ({})
    readonly property var bins: gv.bins ?? null
    readonly property var picked: { gv; pluginService ? pluginService.loadPluginData("vorsShell", "system.readouts", []) : [] }
    readonly property var gpu: s && s.gpu && s.gpu[0] ? s.gpu[0] : null
    function on(id) { return Features.isEnabled(pluginService, id, bins) }
    function ipc(fn, arg) { Quickshell.execDetached(["dms", "ipc", "call", "vors-system", fn].concat(arg === undefined ? [] : [String(arg)])) }
    function save(k, v) { pluginService?.savePluginData("vorsShell", "system." + k, v) }
    function pct(v) { return Math.round(v || 0) + "%" }
    function bytes(b) {
        const u = ["B", "KB", "MB", "GB", "TB"];
        let i = 0;
        while (b >= 1024 && i < 4) { b /= 1024; i++; }
        return (i > 1 ? b.toFixed(1) : Math.round(b)) + " " + u[i];
    }
    function dur(sec) { return Math.floor(sec / 3600) + "h " + Math.floor(sec % 3600 / 60) + "m" }

    Component.onCompleted: PluginService.setGlobalVar("vorsShell", "sysWatch", true)
    Component.onDestruction: PluginService.setGlobalVar("vorsShell", "sysWatch", false)

    component Section: DCard {
        width: root.inner
        height: col.implicitHeight + 2 * pad + (title !== "" ? 28 : 0)   // DCard does not size itself
        default property alias body: col.data
        property alias spacingBody: col.spacing
        Column {
            id: col
            width: parent.width
            spacing: Theme.spacingS
        }
    }
    component Label: StyledText {
        width: parent ? parent.width : implicitWidth
        elide: Text.ElideRight
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
    }
    component Bar: Rectangle {
        property real value: 0
        width: parent.width; height: 6; radius: 3
        color: Theme.surfaceVariant
        Rectangle { width: parent.width * Math.min(1, Math.max(0, parent.value / 100)); height: parent.height; radius: 3; color: Theme.primary }
    }
    component Graph: DSparkline {
        width: parent.width; height: 48
        maximum: 100
        historyLength: 120
    }

    StyledText {
        visible: !root.s
        text: root.on("monitor") ? "Waiting for first sample..." : "System monitor is disabled in Settings > Features"
        color: Theme.surfaceVariantText
    }

    // ---- bar readouts ----
    Section {
        visible: root.on("barReadouts")
        title: "Bar readouts"
        Flow {
            width: parent.width
            spacing: Theme.spacingXS
            Repeater {
                model: ["cpu", "mem", "gpu", "temp", "net", "battery", "fan"]
                DButton {
                    required property string modelData
                    text: modelData
                    variant: root.picked.indexOf(modelData) >= 0 ? "filled" : "tonal"
                    onClicked: root.ipc("toggleReadout", modelData)
                }
            }
        }
        DToggle {
            width: parent.width
            text: "Usage bars"
            checked: root.pluginService ? root.pluginService.loadPluginData("vorsShell", "system.readoutBars", false) : false
            onToggled: v => root.save("readoutBars", v)
        }
    }

    Section {
        visible: root.s && root.on("monitor")
        title: "CPU  " + root.pct(root.s?.cpu) + (root.s?.cpuTemp != null ? "  ·  " + Math.round(root.s.cpuTemp) + " °C" : "")
        Graph { values: root.h.cpu ?? [] }
        Label { text: "Load " + (root.s?.load ?? []).join("  ") }
        Flow {
            width: parent.width
            spacing: Theme.spacingS
            Repeater {
                model: root.s?.cores ?? []
                Column {
                    required property real modelData
                    required property int index
                    width: (root.inner - 2 * Theme.spacingM - 5 * Theme.spacingS) / 6
                    Label { text: index + "  " + Math.round(modelData) + "%" }
                    Bar { value: modelData }
                }
            }
        }
    }

    Section {
        visible: root.s && root.on("monitor")
        title: "Memory  " + root.pct(root.s?.memUsedPct)
        Graph { values: root.h.mem ?? [] }
        Label {
            text: root.s ? bytes(root.s.mem.total - root.s.mem.avail) + " of " + bytes(root.s.mem.total)
                + "  ·  swap " + bytes(root.s.mem.swapTotal - root.s.mem.swapFree) + " / " + bytes(root.s.mem.swapTotal) : ""
        }
        Label {
            text: "Pressure (PSI) some " + (root.s?.psi.some ?? 0).toFixed(1) + "%  full " + (root.s?.psi.full ?? 0).toFixed(1) + "%  (10 s avg)"
        }
    }

    Section {
        visible: root.s && root.on("monitor")
        title: root.gpu ? "GPU  " + root.pct(root.gpu.util) : "GPU"
        Label { visible: !root.gpu; text: "No GPU found (needs nvidia-smi or amdgpu sysfs)" }
        Graph { visible: !!root.gpu; values: root.h.gpu ?? [] }
        Label {
            visible: !!root.gpu
            text: root.gpu ? root.gpu.name + "  ·  VRAM " + Math.round(root.gpu.memUsed) + " / " + Math.round(root.gpu.memTotal) + " MB"
                + (root.gpu.temp != null ? "  ·  " + Math.round(root.gpu.temp) + " °C" : "") + (root.gpu.power != null ? "  ·  " + root.gpu.power.toFixed(0) + " W" : "") : ""
        }
    }

    Section {
        visible: root.s && root.on("monitor")
        title: "Temperatures & disks"
        Repeater {
            model: root.s?.temps ?? []
            Label { required property var modelData; text: modelData.name + " " + modelData.label + ":  " + modelData.c.toFixed(1) + " °C" }
        }
        Repeater {
            model: root.s?.disks ?? []
            Column {
                required property var modelData
                width: parent.width
                Label { text: modelData.mount + ":  " + bytes(modelData.free) + " free of " + bytes(modelData.total) }
                Bar { value: 100 * (1 - modelData.free / modelData.total) }
            }
        }
    }

    Section {
        visible: !!root.s?.battery && root.on("monitor")
        title: "Battery  " + root.pct(root.s?.battery?.pct) + "  " + (root.s?.battery?.status ?? "")
        Bar { value: root.s?.battery?.pct ?? 0 }
        Label {
            text: (root.s?.battery?.power != null ? root.s.battery.power.toFixed(1) + " W" : "")
                + (root.s?.battery?.eta ? "  ·  " + root.dur(root.s.battery.eta) + (root.s.battery.status === "Charging" ? " to full" : " left") : "")
                + (root.s?.battery?.health != null ? "  ·  health " + Math.round(root.s.battery.health) + "%" : "")
                + (root.s?.battery?.cycles ? "  ·  " + root.s.battery.cycles + " cycles" : "")
        }
    }

    Section {
        visible: root.s && root.on("monitor")
        title: "Top processes"
        Label { text: "By CPU (100% = one core)" }
        Repeater {
            model: root.s?.topCpu ?? []
            StyledText {
                required property var modelData
                width: parent.width; elide: Text.ElideRight
                font.pixelSize: Theme.fontSizeSmall; color: Theme.surfaceText
                text: modelData.cpu.toFixed(0).padStart(4) + "%  " + modelData.name + "  (" + modelData.pid + ")"
            }
        }
        Label { text: "By memory" }
        Repeater {
            model: root.s?.topMem ?? []
            StyledText {
                required property var modelData
                width: parent.width; elide: Text.ElideRight
                font.pixelSize: Theme.fontSizeSmall; color: Theme.surfaceText
                text: root.bytes(modelData.mem) + "  " + modelData.name + "  (" + modelData.pid + ")"
            }
        }
    }

    // ---- network ----
    Section {
        visible: root.s && root.on("network")
        title: "Network  ↓" + bytes(root.s?.net.rx ?? 0) + "/s  ↑" + bytes(root.s?.net.tx ?? 0) + "/s"
        DSparkline { width: parent.width; height: 48; values: root.h.rx ?? []; secondaryValues: root.h.tx ?? []; autoRange: true; historyLength: 120 }
        Label { text: "Session: ↓" + bytes(root.s?.net.rxTotal ?? 0) + "  ↑" + bytes(root.s?.net.txTotal ?? 0) }
        Label { text: "Local IP " + (root.s?.net.ip || "-") + "   Public IP " + (root.info.publicIp || "-") }
        Label {
            visible: !!root.info.speed
            text: root.info.speed?.error ?? (root.info.speed ? "↓ " + root.info.speed.down.toFixed(1) + " Mbit/s  ↑ " + root.info.speed.up.toFixed(1) + " Mbit/s  ping " + root.info.speed.ping.toFixed(0) + " ms  " + root.info.speed.server : "")
        }
        Row {
            spacing: Theme.spacingS
            DButton { text: "Public IP"; variant: "tonal"; onClicked: root.ipc("publicIp") }
            DButton {
                text: root.info.speedBusy ? "Testing..." : "Speed test"
                variant: "tonal"
                enabled: !root.info.speedBusy
                onClicked: root.ipc("speedTest")
            }
        }
    }

    // ---- fan control ----
    Section {
        visible: root.on("fanControl")
        title: "Fan control (beta)"
        Repeater {
            model: root.s?.fans ?? []
            Label { required property var modelData; text: modelData.name + " fan" + modelData.n + ": " + (modelData.rpm ?? "?") + " rpm" + (modelData.hasPwm ? "  (pwm " + Math.round(modelData.pwm ?? 0) + ")" : "") }
        }
        Label { visible: (root.s?.fans ?? []).length === 0; text: "No fan sensors exposed in /sys/class/hwmon" }
        Label { visible: root.fan.support !== undefined && root.fan.support !== "ok"; color: Theme.warning; text: root.fan.support ?? "" }
        Label {
            visible: root.fan.support === "ok"
            text: "Manual/curve control needs polkit auth and may be unsafe on some hardware. Closing this mode (or disabling) restores automatic control. Status: " + (root.fan.state ?? "off") + (root.fan.error ? " - " + root.fan.error : "")
            wrapMode: Text.WordWrap
        }
        DButtonGroup {
            visible: root.fan.support === "ok"
            model: ["auto", "manual", "curve"]
            currentIndex: Math.max(0, ["auto", "manual", "curve"].indexOf(root.fan.mode ?? "auto"))
            onSelectionChanged: (i, sel) => { if (sel) root.ipc("setFanMode", ["auto", "manual", "curve"][i]) }
        }
        DSlider {
            visible: root.fan.support === "ok" && root.fan.mode === "manual"
            width: parent.width
            minimum: 20; maximum: 100; unit: "%"
            value: root.pluginService ? root.pluginService.loadPluginData("vorsShell", "system.fan.pct", 50) : 50
            onSliderDragFinished: v => root.ipc("setFanPercent", v)
        }
        Label { visible: root.fan.mode === "curve"; text: "Curve (temp:percent,...) is set in System settings" }
    }
}
