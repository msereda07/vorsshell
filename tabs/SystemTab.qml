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
    function ipc(fn, arg) { Quickshell.execDetached(["dms", "ipc", "call", "vors-system", fn].concat(arg === undefined ? [] : [].concat(arg).map(String))) }
    function save(k, v) { pluginService?.savePluginData("vorsShell", "system." + k, v) }
    function pct(v) { return Math.round(v || 0) + "%" }
    function bytes(b) {
        const u = ["B", "KB", "MB", "GB", "TB"];
        let i = 0;
        while (b >= 1024 && i < 4) { b /= 1024; i++; }
        return (i > 1 ? b.toFixed(1) : Math.round(b)) + " " + u[i];
    }
    function dur(sec) { return Math.floor(sec / 3600) + "h " + Math.floor(sec % 3600 / 60) + "m" }

    Component.onCompleted: {
        PluginService.setGlobalVar("vorsShell", "sysWatch", true);
        ipc("gpuRefresh");
        ipc("ddcRefresh");
        ipc("rgbRefresh");
    }
    Component.onDestruction: PluginService.setGlobalVar("vorsShell", "sysWatch", false)

    component Section: DCard {
        width: parent ? parent.width - 2 * Theme.spacingM : 0   // inline components cannot see the outer `root` id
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
        visible: false && root.on("barReadouts")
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
        visible: false && root.s && root.on("monitor")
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
        visible: false && root.s && root.on("monitor")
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
        visible: false && root.s && root.on("monitor")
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
        visible: false && root.s && root.on("monitor")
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
        visible: false && !!root.s?.battery && root.on("monitor")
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
        visible: false && root.s && root.on("monitor")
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
        visible: false && root.s && root.on("network")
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

    // ---- Control Center: GPU tuning + DDC/CI monitor (SystemDaemon -> scripts/sys-gcc; sysInfo.gpuctl / sysInfo.ddc) ----
    readonly property var gcard: info.gpuctl?.power ? info.gpuctl : null
    readonly property var gp: gcard?.power ?? ({ min: 0, max: 1, def: 0, cur: 0, draw: 0 })
    // ponytail: UI offset ranges are a usable slice of NVML's (core ±1000, mem -2000..6000); widen here if you need more.
    readonly property int coreLo: Math.max(gcard?.core.min ?? 0, -300)
    readonly property int coreHi: Math.min(gcard?.core.max ?? 0, 300)
    readonly property int memLo: Math.max(gcard?.mem.min ?? 0, -1000)
    readonly property int memHi: Math.min(gcard?.mem.max ?? 0, 2000)
    readonly property int gpuFan: { cfgRev; return cfg("gpu.fan", -1) }
    function signed(v) { return (v > 0 ? "+" : "") + v }
    // Repeater model re-parsed only when the displays' content changes, so fan status ticks don't rebuild a slider mid-drag.
    readonly property string ddcKey: JSON.stringify(info.ddc?.displays ?? [])
    property var ddcDisplays: []
    onDdcKeyChanged: ddcDisplays = JSON.parse(ddcKey)

    Section {
        visible: !!root.gcard
        title: root.gcard ? (root.gcard.vendor ? root.gcard.vendor + " " : "") + root.gcard.name.replace(/^NVIDIA (GeForce )?/, "") : ""
        Label {
            text: root.gcard ? (root.gcard.temp ?? "-") + " °C  ·  " + root.gp.draw.toFixed(0) + " / " + root.gp.cur.toFixed(0) + " W  ·  fans " + root.gcard.fans.map(f => f.pct + "%").join(" ")
                + (root.gcard.fans.some(f => f.manual) ? " (fixed)" : "") + "  ·  core " + root.signed(root.gcard.core.cur) + "  mem " + root.signed(root.gcard.mem.cur) + " MHz" : ""
        }
        Hint { text: root.gcard?.error ?? ""; tone: Theme.error }

        Label { text: "Power limit  " + gpuPower.value + " W  (default " + root.gp.def.toFixed(0) + " W)" }
        DSlider {
            id: gpuPower
            width: parent.width
            minimum: Math.round(root.gp.min); maximum: Math.round(root.gp.max); step: 5; unit: " W"
            value: { root.cfgRev; return root.cfg("gpu.power", 0) || Math.round(root.gp.def) }
            onSliderDragFinished: v => root.save("gpu.power", v === Math.round(root.gp.def) ? 0 : v)
        }
        Label { text: "Core clock offset  " + root.signed(gpuCore.value) + " MHz" }
        DSlider {
            id: gpuCore
            width: parent.width
            minimum: root.coreLo; maximum: root.coreHi; step: 5; unit: " MHz"
            value: { root.cfgRev; return root.cfg("gpu.core", 0) }
            onSliderDragFinished: v => root.save("gpu.core", v)
        }
        Label { text: "Memory clock offset  " + root.signed(gpuMem.value) + " MHz  (transfer rate: +1000 here = +500 in Afterburner)" }
        DSlider {
            id: gpuMem
            width: parent.width
            minimum: root.memLo; maximum: root.memHi; step: 50; unit: " MHz"
            value: { root.cfgRev; return root.cfg("gpu.mem", 0) }
            onSliderDragFinished: v => root.save("gpu.mem", v)
        }
        Label { text: "Fans" + (root.gpuFan >= 0 ? "  " + gpuFanSlider.value + "%" : "") }
        DButtonGroup {
            size: "small"
            model: ["Auto (0 rpm at idle)", "Fixed"]
            currentIndex: root.gpuFan < 0 ? 0 : 1
            onSelectionChanged: (i, sel) => { if (sel && (i === 1) !== (root.gpuFan >= 0)) root.save("gpu.fan", i === 1 ? Math.max(root.gcard?.fanMin ?? 30, 50) : -1) }
        }
        DSlider {
            id: gpuFanSlider
            visible: root.gpuFan >= 0
            width: parent.width
            minimum: root.gcard?.fanMin ?? 30; maximum: root.gcard?.fanMax ?? 100; unit: "%"
            value: Math.max(minimum, root.gpuFan)
            onSliderDragFinished: v => root.save("gpu.fan", v)
        }
        Row {
            spacing: Theme.spacingS
            DButton {
                text: root.gcard?.busy ? "Applying..." : "Apply"
                variant: root.gcard?.pending ? "filled" : "tonal"
                enabled: !root.gcard?.busy
                onClicked: root.ipc("gpuApply")
            }
            DButton {
                text: "Reset to defaults"
                variant: "tonal"
                enabled: !root.gcard?.busy
                onClicked: {   // sliders lose their bindings once dragged: set them back by hand
                    gpuPower.value = Math.round(root.gp.def); gpuCore.value = 0; gpuMem.value = 0;
                    root.ipc("gpuReset");
                }
            }
        }
        DToggle {
            width: parent.width
            text: "Re-apply at login"
            description: "The driver forgets these at reboot; re-apply them when the shell starts (asks for your password)"
            checked: { root.cfgRev; return root.cfg("gpu.applyAtLogin", false) }
            onToggled: v => root.save("gpu.applyAtLogin", v)
        }
        Label {
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
            text: (root.gcard?.pending ? "Saved settings differ from the card: press Apply. " : "")
                + "Apply runs through pkexec (NVML needs root). Fixed fan speed holds even under load; the card still throttles itself near its temperature limit."
        }
    }

    // ---- GPU lighting via OpenRGB (SystemDaemon -> scripts/sys-gcc rgb; sysInfo.rgb; settings system.gpu.rgb.*); edits apply at once ----
    readonly property var rgbDevs: info.rgb?.devices ?? []
    readonly property var rgbModes: (rgbDevs[0]?.modes ?? []).concat((rgbDevs[0]?.modes ?? []).some(m => m.toLowerCase() === "off") ? [] : ["Off"])
    readonly property string rgbMode: { cfgRev; return cfg("gpu.rgb.mode", "") || (rgbDevs[0]?.mode ?? "") }
    readonly property string rgbColor: { cfgRev; return cfg("gpu.rgb.color", "ff6a00") }
    function rgbSave(k, v) {
        if (!cfg("gpu.rgb.mode", "")) save("gpu.rgb.mode", rgbMode);   // first edit keeps the card's current mode
        save("gpu.rgb." + k, v);
        ipc("rgbApply");
    }

    Section {
        visible: !!root.info.rgb
        title: "GPU lighting" + (root.rgbDevs.length ? "  ·  " + root.rgbDevs.map(d => d.name).join(", ") : "")
        Hint {
            text: root.info.rgb?.error === "no-openrgb" ? "GPU lighting (RGB Fusion) goes through OpenRGB, which needs i2c access to the card. On NixOS set `services.hardware.openrgb.enable = true;` (installs openrgb, loads i2c-dev and runs its server as root), rebuild and reboot."
                : root.info.rgb?.error === "no-devices" ? "OpenRGB found no GPU lighting. Check that its server runs (`systemctl status openrgb`) and lists the card (`openrgb -l`).\n" + (root.info.rgb.detail ?? "")
                : root.info.rgb?.error ?? ""
        }
        Column {
            visible: root.rgbDevs.length > 0
            width: parent.width
            spacing: Theme.spacingS
            Flow {
                width: parent.width
                spacing: Theme.spacingXS
                Repeater {
                    model: root.rgbModes
                    DButton {
                        required property string modelData
                        text: modelData
                        variant: modelData.toLowerCase() === root.rgbMode.toLowerCase() ? "filled" : "tonal"
                        buttonHeight: Theme.buttonHeightXS ?? 28
                        onClicked: root.rgbSave("mode", modelData)
                    }
                }
            }
            Label { text: "Colour  #" + root.rgbColor }
            Flow {
                width: parent.width
                spacing: Theme.spacingXS
                Repeater {
                    model: ["ff0000", "ff6a00", "ffd000", "00ff40", "00e0ff", "0050ff", "8a2be2", "ff00c8", "ffffff"]
                    DColorButton {
                        required property string modelData
                        swatchColor: "#" + modelData
                        selected: modelData === root.rgbColor
                        tooltipText: "#" + modelData
                        onClicked: root.rgbSave("color", modelData)
                    }
                }
                DTextField {
                    width: 120
                    placeholderText: "#RRGGBB"
                    text: "#" + root.rgbColor
                    onEditingFinished: {
                        const v = text.replace("#", "").trim().toLowerCase();
                        if (/^[0-9a-f]{6}$/.test(v) && v !== root.rgbColor) root.rgbSave("color", v);
                    }
                }
            }
            Label { text: "Brightness  " + rgbBri.value + "%" }
            DSlider {
                id: rgbBri
                width: parent.width
                minimum: 0; maximum: 100; unit: "%"
                value: { root.cfgRev; return root.cfg("gpu.rgb.brightness", 100) }
                onSliderDragFinished: v => root.rgbSave("brightness", v)
            }
            Label { text: "Speed  " + rgbSpd.value + "%" }
            DSlider {
                id: rgbSpd
                width: parent.width
                minimum: 0; maximum: 100; unit: "%"
                value: { root.cfgRev; return root.cfg("gpu.rgb.speed", 50) }
                onSliderDragFinished: v => root.rgbSave("speed", v)
            }
            Label {
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
                text: (root.info.rgb?.busy ? "Applying...  " : "") + "Changes apply right away and again when the shell starts (the card forgets them at power-off). Cycle modes ignore the colour; brightness and speed apply only where the mode has them."
            }
        }
    }

    Section {
        visible: !!root.info.ddc
        title: "Monitor" + ((root.info.ddc?.edid ?? []).length ? "  ·  " + root.info.ddc.edid.map(e => (e.mfg === "GBT" ? "Gigabyte" : e.mfg) + " " + e.model + " (" + e.output + ")").join(", ") : "")
        Hint {
            text: root.info.ddc?.error === "no-ddcutil" ? "Monitor controls (brightness, contrast, sharpness, volume, input, colour and picture mode) talk DDC/CI over the display cable. On NixOS set `hardware.i2c.enable = true;`, add `ddcutil` to environment.systemPackages and your user to the \"i2c\" group, then log in again."
                : root.info.ddc?.error === "no-displays" ? "ddcutil found no DDC/CI display. Turn DDC/CI on in the monitor's OSD and check the i2c setup.\n" + (root.info.ddc.detail ?? "")
                : root.info.ddc?.error ?? ""
        }
        Repeater {
            model: root.ddcDisplays
            Column {
                id: disp
                required property var modelData
                width: parent.width
                spacing: Theme.spacingXS
                StyledText {
                    text: disp.modelData.model + "  (display " + disp.modelData.display + ")"
                    font.pixelSize: Theme.fontSizeMedium
                    font.weight: Font.Medium
                    color: Theme.surfaceText
                }
                Repeater {
                    model: disp.modelData.sliders
                    Column {
                        required property var modelData
                        width: disp.width
                        Label { text: modelData.name + "  " + ddcSlider.value }
                        DSlider {
                            id: ddcSlider
                            width: parent.width
                            minimum: 0; maximum: modelData.max
                            value: modelData.cur
                            onSliderDragFinished: v => root.ipc("ddcSet", [disp.modelData.display, modelData.code, v])
                        }
                    }
                }
                Repeater {
                    model: disp.modelData.choices
                    Column {
                        id: choice
                        required property var modelData
                        width: disp.width
                        spacing: Theme.spacingXS
                        Label { text: choice.modelData.name }
                        Flow {
                            width: parent.width
                            spacing: Theme.spacingXS
                            Repeater {
                                model: choice.modelData.values
                                DButton {
                                    required property var modelData
                                    text: modelData.name
                                    variant: modelData.v === choice.modelData.cur ? "filled" : "tonal"
                                    buttonHeight: Theme.buttonHeightXS ?? 28
                                    onClicked: root.ipc("ddcSet", [disp.modelData.display, choice.modelData.code, modelData.v])
                                }
                            }
                        }
                    }
                }
            }
        }
        DButton {
            text: root.info.ddc?.busy ? "Reading..." : "Refresh"
            variant: "tonal"
            enabled: !root.info.ddc?.busy
            onClicked: root.ipc("ddcRefresh")
        }
    }

    // ---- fan control (state from SystemDaemon's helper: sysInfo.fan; edits go to settings "system.fan.*") ----
    property int cfgRev: 0
    property string fanOpen: ""
    property bool fanShowHidden: false
    property bool fanRename: false
    Connections {
        target: root.pluginService
        function onPluginDataChanged(id) { if (id === "vorsShell") root.cfgRev++ }
    }
    function cfg(k, d) { return pluginService ? pluginService.loadPluginData("vorsShell", "system." + k, d) : d }
    readonly property var fanProfiles: [["auto", "Auto"], ["silent", "Silent"], ["balanced", "Balanced"], ["performance", "Perf"], ["full", "Full"], ["custom", "Custom"]]
    readonly property var fanStateText: ({ auto: "Auto (chip)", full: "Full (chip)", "manual-ext": "Manual (other tool)", manual: "Manual", curve: "Curve", failsafe: "Failsafe", calibrating: "Calibrating", error: "Error" })
    readonly property var fanPresets: ({ silent: [[40, 25], [60, 35], [75, 60], [85, 100]], balanced: [[40, 35], [60, 50], [75, 80], [85, 100]], performance: [[35, 50], [55, 75], [70, 100]] })
    readonly property var fanChans: (fan.chans ?? []).filter(c => fanShowHidden || !c.hidden)
    // Repeater model = ids only, reassigned only when the id list changes, so a status tick keeps the delegates (and their Canvases) alive.
    property var fanIds: fanChans.map(c => c.id)
    readonly property string fanIdsKey: fanChans.map(c => c.id).join("\n")
    onFanIdsKeyChanged: fanIds = fanChans.map(c => c.id)
    function fanCfg(id) {
        cfgRev;
        return Object.assign({ name: "", hidden: false, mode: "curve", pct: 50, curve: [[40, 30], [60, 50], [75, 80], [85, 100]], src: ["cpu"], follow: true },
            cfg("fan.channels", {})[id] || {});
    }
    // Channel edits are the Custom profile's settings, so editing one switches to Custom.
    function fanSet(id, patch, toCustom) {
        const all = Object.assign({}, cfg("fan.channels", {}));
        all[id] = Object.assign({}, all[id] || {}, patch);
        save("fan.channels", all);
        if (toCustom && cfg("fan.profile", "auto") !== "custom")
            ipc("setFanProfile", "custom");
    }
    function srcName(id) {
        const t = (fan.temps ?? []).find(x => x.id === id);
        return t ? t.name : id;
    }
    // Vorssaint's "add point": midpoint of the widest gap, else extend 10 °C past an end.
    function addPoint(pts) {
        if (pts.length >= 8) return pts;
        let best = -1, gap = 1;
        for (let i = 1; i < pts.length; i++)
            if (pts[i][0] - pts[i - 1][0] > gap) { gap = pts[i][0] - pts[i - 1][0]; best = i; }
        let p;
        if (best > 0) p = [pts[best - 1][0] + Math.floor(gap / 2), Math.round((pts[best - 1][1] + pts[best][1]) / 10) * 5];
        else if (pts[pts.length - 1][0] < 110) p = [Math.min(110, pts[pts.length - 1][0] + 10), pts[pts.length - 1][1]];
        else return pts;
        return pts.concat([p]).sort((a, b) => a[0] - b[0]);
    }

    component Hint: Rectangle {
        property alias text: hintText.text
        property color tone: Theme.warning
        width: parent ? parent.width : 0
        height: hintText.implicitHeight + 2 * Theme.spacingS
        radius: Theme.cornerRadius
        color: Theme.withAlpha(tone, 0.12)
        visible: text !== ""
        StyledText {
            id: hintText
            x: Theme.spacingS; y: Theme.spacingS
            width: parent.width - 2 * Theme.spacingS
            wrapMode: Text.WordWrap
            font.pixelSize: Theme.fontSizeSmall
            color: Theme.surfaceText
        }
    }

    component CurveGraph: Canvas {
        id: cg
        property var points: []
        property real temp: -1
        property real floorPct: 0
        property var work: null     // local copy while dragging; committed on release
        property int drag: -1
        readonly property var pts: work ?? points
        signal committed(var pts)
        width: parent ? parent.width : 0
        height: 160
        // string compare: status ticks hand us equal-but-new arrays; repaint only on a real change
        readonly property string sig: JSON.stringify(pts) + "|" + temp + "|" + width + "|" + floorPct + "|" + drag
        onSigChanged: requestPaint()
        function px(t) { return 24 + (width - 30) * (Math.max(20, Math.min(110, t)) - 20) / 90 }
        function py(p) { return 6 + (height - 22) * (1 - p / 100) }
        function ft(x) { return Math.round(20 + (x - 24) * 90 / (width - 30)) }
        function fp(y) { return Math.round(100 - (y - 6) * 100 / (height - 22)) }
        function clamp(v, lo, hi) { return Math.max(lo, Math.min(hi, v)) }
        function hit(x, y) {
            let best = -1, d = 12;
            pts.forEach((p, i) => { const e = Math.hypot(px(p[0]) - x, py(p[1]) - y); if (e < d) { d = e; best = i } });
            return best;
        }
        function sorted() { return points.map(p => p.slice()).sort((a, b) => a[0] - b[0]) }
        onPaint: {
            const g = getContext("2d");
            g.reset();
            g.font = "10px sans-serif";
            if (floorPct > 0) {
                g.fillStyle = Theme.withAlpha(Theme.error, 0.12);
                g.fillRect(px(20), py(floorPct), px(110) - px(20), py(0) - py(floorPct));
            }
            g.strokeStyle = Theme.withAlpha(Theme.surfaceText, 0.15);
            g.fillStyle = Theme.surfaceVariantText;
            g.lineWidth = 1;
            for (const t of [20, 40, 60, 80, 100]) {
                g.beginPath(); g.moveTo(px(t), py(0)); g.lineTo(px(t), py(100)); g.stroke();
                g.fillText(t + "°", px(t) - 8, height - 3);
            }
            for (const p of [0, 50, 100]) {
                g.beginPath(); g.moveTo(px(20), py(p)); g.lineTo(px(110), py(p)); g.stroke();
                g.fillText(p + "%", 0, py(p) + 4);
            }
            const ps = pts;
            if (!ps.length) return;
            g.strokeStyle = Theme.primary;
            g.lineWidth = 2;
            g.beginPath();
            g.moveTo(px(20), py(ps[0][1]));
            ps.forEach(p => g.lineTo(px(p[0]), py(p[1])));
            g.lineTo(px(110), py(ps[ps.length - 1][1]));
            g.stroke();
            g.fillStyle = Theme.primary;
            ps.forEach(p => { g.beginPath(); g.arc(px(p[0]), py(p[1]), 4.5, 0, 2 * Math.PI); g.fill(); });
            if (temp > 0) {
                g.strokeStyle = Theme.warning;
                g.beginPath(); g.moveTo(px(temp), py(0)); g.lineTo(px(temp), py(100)); g.stroke();
            }
            if (drag >= 0 && ps[drag]) {
                const p = ps[drag], txt = p[0] + " °C → " + p[1] + "%";
                const tx = Math.min(px(p[0]) + 8, width - 70), ty = Math.max(py(p[1]) - 8, 12);
                g.fillStyle = Theme.surfaceText;
                g.fillText(txt, tx, ty);
            }
        }
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            preventStealing: true   // the popout scrolls; a point drag must not turn into a flick
            cursorShape: Qt.CrossCursor
            onPressed: m => {
                const base = cg.sorted();
                cg.work = base;
                const i = cg.hit(m.x, m.y);
                if (m.button === Qt.RightButton) {
                    if (i >= 0 && base.length > 2) cg.committed(base.filter((p, j) => j !== i));
                    cg.work = null;
                    return;
                }
                if (i >= 0) { cg.drag = i; return; }
                if (base.length >= 8) { cg.work = null; return; }
                const np = [cg.clamp(cg.ft(m.x), 20, 110), cg.clamp(cg.fp(m.y), 0, 100)];
                if (base.some(p => p[0] === np[0])) { cg.work = null; return; }
                base.push(np); base.sort((a, b) => a[0] - b[0]);
                cg.work = base; cg.drag = base.findIndex(p => p === np);
            }
            onPositionChanged: m => {
                if (cg.drag < 0 || !cg.work) return;
                const w = cg.work.map(p => p.slice()), i = cg.drag;
                const lo = i > 0 ? w[i - 1][0] + 1 : 20, hi = i < w.length - 1 ? w[i + 1][0] - 1 : 110;
                w[i] = [cg.clamp(cg.ft(m.x), lo, hi), cg.clamp(cg.fp(m.y), 0, 100)];
                cg.work = w;
            }
            onReleased: {
                if (cg.work) cg.committed(cg.work);
                cg.drag = -1;
                cg.work = null;
            }
        }
    }

    Section {
        visible: root.on("fanControl")
        title: "Fans"

        Hint {
            text: root.fan.state === "driver" || root.fan.state === "denied" ? root.fan.reason
                : root.fan.state === "failsafe" ? "Failsafe: " + root.fan.reason + ". Fans are at 100%; the profile resumes when it is safe (a stalled fan stays in failsafe until you change a setting)."
                : root.fan.state === "starting" ? "Starting fan helper..." : ""
            tone: root.fan.state === "failsafe" ? Theme.error : Theme.warning
        }
        Hint {
            visible: root.fan.root === true
            tone: Theme.primary
            text: "Running through pkexec because the pwm files are not writable for your user. Set up the fanctl group + udev rule (README) to drop the prompt."
        }
        Label {
            visible: root.fanChans.length > 0
            text: "Profile"
        }
        DButtonGroup {
            visible: root.fanChans.length > 0
            size: "small"
            model: root.fanProfiles.map(p => p[1])
            currentIndex: Math.max(0, root.fanProfiles.findIndex(p => p[0] === (root.fan.profile ?? "auto")))
            onSelectionChanged: (i, sel) => { if (sel) root.ipc("setFanProfile", root.fanProfiles[i][0]) }
        }
        Label {
            visible: root.fanChans.length > 0
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
            text: ({ auto: "The board's own fan control (BIOS settings).", silent: "Quiet curve on each fan's temperature source.", balanced: "Moderate curve.", performance: "Aggressive curve.", full: "All profile fans at 100%.", custom: "Each fan uses its own mode below." })[root.fan.profile ?? "auto"]
                + " Fans never go below their calibrated minimum; above " + root.cfg("fan.critCpu", 85) + " °C CPU / " + root.cfg("fan.critGpu", 90) + " °C GPU all fans go to 100%."
        }

        Repeater {
            model: root.fanIds
            Column {
                id: chRow
                required property var modelData
                readonly property var c: root.fanChans.find(x => x.id === modelData) ?? ({ id: modelData })
                readonly property var cc: root.fanCfg(c.id)
                readonly property bool open: root.fanOpen === c.id
                width: parent.width
                spacing: Theme.spacingXS

                Item {
                    width: parent.width
                    height: Math.max(nameCol.height, chevron.height)
                    Column {
                        id: nameCol
                        width: parent.width - chevron.width - Theme.spacingS
                        StyledText {
                            width: parent.width
                            elide: Text.ElideRight
                            font.pixelSize: Theme.fontSizeMedium
                            font.weight: Font.Medium
                            color: Theme.surfaceText
                            text: chRow.c.name + (chRow.c.guess ? " ?" : "") + "   " + (chRow.c.rpm !== null ? Math.round(chRow.c.rpm) + " rpm" : "no tach") + "  ·  " + (chRow.c.pct ?? "-") + "%"
                        }
                        Label {
                            color: chRow.c.state === "failsafe" || chRow.c.state === "error" ? Theme.error : Theme.surfaceVariantText
                            text: (root.fanStateText[chRow.c.state] ?? chRow.c.state)
                                + (chRow.c.state === "curve" && chRow.c.temp !== null ? " · " + chRow.c.temp + " °C" : "")
                                + (chRow.c.target !== null && chRow.c.state !== "failsafe" ? " → " + chRow.c.target + "%" : "")
                                + "  ·  pwm" + chRow.c.n + " " + chRow.c.chip + (chRow.c.fan ? " → fan" + chRow.c.fan : "")
                                + (chRow.c.guess ? " (header name guessed)" : "") + (chRow.c.hidden ? " · hidden" : "")
                                + (chRow.c.err ? " · " + chRow.c.err : "")
                        }
                    }
                    DIconButton {
                        id: chevron
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        iconName: chRow.open ? "expand_less" : "tune"
                        onClicked: root.fanOpen = chRow.open ? "" : chRow.c.id
                    }
                }
                Bar { visible: !chRow.showGraph; value: chRow.c.pct ?? 0 }

                // ---- inline editor: own curve/slider (Custom or non-following fan) or the preset curve ----
                readonly property bool usesCfg: root.fan.profile === "custom" || !chRow.cc.follow
                readonly property var presetCurve: chRow.usesCfg ? null : (root.fanPresets[root.fan.profile] ?? null)
                // Custom: every fan not on a manual % gets its curve (an auto fan's edit switches it to the curve).
                readonly property bool showGraph: (chRow.usesCfg && chRow.cc.mode !== "manual") || chRow.presetCurve !== null
                Row {
                    width: parent.width
                    spacing: Theme.spacingS
                    visible: chRow.showGraph
                    CurveGraph {
                        id: graph
                        width: parent.width - loadBar.width - Theme.spacingS
                        height: 160
                        opacity: chRow.usesCfg && chRow.cc.mode === "auto" ? 0.45 : 1
                        points: chRow.presetCurve ?? chRow.cc.curve
                        temp: chRow.c.temp ?? -1
                        floorPct: chRow.c.floor ?? 0
                        onCommitted: pts => root.fanSet(chRow.c.id, { mode: "curve", curve: pts }, true)
                    }
                    // Current load, on the graph's 0-100 % scale.
                    Rectangle {
                        id: loadBar
                        y: 6
                        width: 8
                        height: graph.height - 22
                        radius: 4
                        color: Theme.surfaceVariant
                        Rectangle {
                            anchors.bottom: parent.bottom
                            width: parent.width
                            height: parent.height * Math.min(1, Math.max(0, (chRow.c.pct ?? 0) / 100))
                            radius: 4
                            color: Theme.primary
                        }
                    }
                }
                Label {
                    visible: chRow.presetCurve !== null
                    text: "Drag to edit — switches to Custom"
                }
                Label {
                    visible: chRow.usesCfg && chRow.cc.mode !== "manual"
                    text: chRow.cc.mode === "auto" ? "Auto (chip controls this fan) — drag the curve to take over"
                        : "Drag points · click to add · right-click a point to delete"
                }
                DSlider {
                    visible: chRow.usesCfg && chRow.cc.mode === "manual"
                    width: parent.width
                    minimum: 0; maximum: 100; unit: "%"
                    value: chRow.cc.pct
                    onSliderDragFinished: v => root.fanSet(chRow.c.id, { pct: v }, true)
                }

                // ---- per-channel editor ----
                Column {
                    visible: chRow.open
                    width: parent.width
                    spacing: Theme.spacingS
                    topPadding: Theme.spacingS
                    bottomPadding: Theme.spacingM

                    DTextField {
                        width: parent.width
                        placeholderText: "Name (e.g. CPU_FAN, front intake)"
                        text: chRow.cc.name
                        onEditingFinished: if (text !== chRow.cc.name) root.fanSet(chRow.c.id, { name: text.trim() })
                    }
                    DToggle {
                        width: parent.width
                        text: "Follow profiles"
                        description: "Off: Silent/Balanced/Performance/Full leave this fan on its own setting below (e.g. a pump)"
                        checked: chRow.cc.follow
                        onToggled: v => root.fanSet(chRow.c.id, { follow: v })
                    }
                    DToggle {
                        width: parent.width
                        text: "Hide in lists"
                        checked: chRow.cc.hidden
                        onToggled: v => root.fanSet(chRow.c.id, { hidden: v })
                    }
                    Label {
                        wrapMode: Text.WordWrap
                        elide: Text.ElideNone
                        text: root.fan.profile === "custom" || !chRow.cc.follow ? "Mode (in use)"
                            : root.fan.profile === "auto" ? "Mode for the Custom profile (Auto profile active: the chip controls this fan)"
                            : "Mode for the Custom profile (now following the " + root.fan.profile + " preset; editing switches to Custom)"
                    }
                    DButtonGroup {
                        size: "small"
                        model: ["Auto", "Manual", "Curve"]
                        currentIndex: Math.max(0, ["auto", "manual", "curve"].indexOf(chRow.cc.mode))
                        onSelectionChanged: (i, sel) => { if (sel && ["auto", "manual", "curve"][i] !== chRow.cc.mode) root.fanSet(chRow.c.id, { mode: ["auto", "manual", "curve"][i] }, true) }
                    }
                    Label {
                        visible: chRow.cc.mode !== "auto"
                        wrapMode: Text.WordWrap
                        elide: Text.ElideNone
                        text: "Minimum " + chRow.c.floor + "%" + (chRow.c.calibrated ? " (calibrated)" : " (uncalibrated default; calibrate to go lower)")
                            + (chRow.c.canStop ? "" : ". 0% only for fans that calibration saw stop and restart.")
                    }
                    DToggle {
                        visible: chRow.c.canStop
                        width: parent.width
                        text: "Allow stopping at 0%"
                        description: "Calibration saw this fan stop and restart cleanly"
                        checked: chRow.cc.stoppable === true
                        onToggled: v => root.fanSet(chRow.c.id, { stoppable: v })
                    }

                    // curve editor
                    Column {
                        visible: chRow.cc.mode === "curve"
                        width: parent.width
                        spacing: Theme.spacingS
                        Label { text: "Temperature source (curve uses the hottest selected)" }
                        Flow {
                            width: parent.width
                            spacing: Theme.spacingXS
                            Repeater {
                                model: (root.fan.temps ?? []).filter(t => t.c !== null || chRow.cc.src.indexOf(t.id) >= 0)
                                DButton {
                                    required property var modelData
                                    readonly property bool sel: chRow.cc.src.indexOf(modelData.id) >= 0
                                    text: modelData.name + (modelData.c !== null ? " " + Math.round(modelData.c) + "°" : " ?")
                                    variant: sel ? "filled" : "tonal"
                                    buttonHeight: Theme.buttonHeightXS ?? 28
                                    onClicked: {
                                        const s = chRow.cc.src.filter(x => x !== modelData.id);
                                        if (!sel) s.push(modelData.id);
                                        if (s.length) root.fanSet(chRow.c.id, { src: s }, true);
                                    }
                                }
                            }
                        }
                        Row {
                            spacing: Theme.spacingS
                            DButton {
                                text: "Reset curve"
                                variant: "tonal"
                                onClicked: root.fanSet(chRow.c.id, { curve: [[40, 30], [60, 50], [75, 80], [85, 100]] }, true)
                            }
                        }
                    }

                    // calibration
                    Label {
                        wrapMode: Text.WordWrap
                        elide: Text.ElideNone
                        color: chRow.c.cal?.error ? Theme.error : Theme.surfaceVariantText
                        text: chRow.c.cal ? (chRow.c.cal.error ? "Calibration: " + chRow.c.cal.error : chRow.c.cal.msg)
                            : chRow.c.calibrated ? "Calibrated " + new Date(chRow.c.calibrated).toLocaleDateString() + (chRow.cc.maxRpm ? " · max " + Math.round(chRow.cc.maxRpm) + " rpm" : "")
                            : "Calibrate to find which header this channel drives, its max speed and the lowest safe PWM (about a minute; fans will speed up and slow down)."
                    }
                    Row {
                        spacing: Theme.spacingS
                        DButton {
                            text: chRow.c.state === "calibrating" ? "Cancel" : "Calibrate"
                            variant: "tonal"
                            enabled: root.fan.state === "ok" || chRow.c.state === "calibrating"
                            onClicked: chRow.c.state === "calibrating" ? root.ipc("fanCancelCalibration") : root.ipc("fanCalibrate", chRow.c.id)
                        }
                        DButton {
                            visible: !!chRow.c.calibrated && chRow.c.state !== "calibrating"
                            text: "Forget calibration"
                            variant: "tonal"
                            onClicked: root.fanSet(chRow.c.id, { fan: null, maxRpm: null, minRpm: null, startPwm: null, stopPwm: null, canStop: false, stoppable: false, calibrated: null })
                        }
                    }
                }
            }
        }

        DToggle {
            visible: (root.fan.chans ?? []).some(c => c.hidden)
            width: parent.width
            text: "Show hidden fans"
            checked: root.fanShowHidden
            onToggled: v => root.fanShowHidden = v
        }
        DButton {
            visible: (root.fan.temps ?? []).some(t => t.id.indexOf(":") >= 0)
            text: root.fanRename ? "Done renaming" : "Rename temperature sensors"
            variant: "tonal"
            onClicked: root.fanRename = !root.fanRename
        }
        Repeater {
            model: root.fanRename ? (root.fan.temps ?? []).filter(t => t.id.indexOf(":") >= 0) : []
            DTextField {
                required property var modelData
                width: parent.width
                placeholderText: modelData.label + "  (" + modelData.id + (modelData.c !== null ? ", now " + modelData.c + " °C" : ", no reading") + ")"
                text: modelData.name !== modelData.label ? modelData.name : ""
                onEditingFinished: {
                    const all = Object.assign({}, root.cfg("fan.tempNames", {}));
                    if (text.trim()) all[modelData.id] = text.trim(); else delete all[modelData.id];
                    root.save("fan.tempNames", all);
                }
            }
        }
        Label {
            visible: root.fanChans.length > 0
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
            text: "GPU fans: fixed speed or auto in the graphics card section above. GPU temperature can also drive case fan curves."
        }
    }
}
