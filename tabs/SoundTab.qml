import QtQuick
import Quickshell
import Quickshell.Services.Pipewire
import qs.Common
import qs.Services
import qs.DCommon.Widgets

// Sound popout tab: output switcher, per-app mixer (pin/reorder/output), microphone.
Column {
    id: root
    property var pluginService: null
    property string pluginId: "vorsShell"
    property var closePopout: null

    spacing: Theme.spacingM
    padding: Theme.spacingM

    readonly property real inner: width - 2 * padding
    readonly property var bins: PluginService.globalVars["vorsShell"]?.bins ?? ({})
    function on(id, bin) { return (pluginService?.loadPluginData("vorsShell", "feature." + id, true) ?? true) && (!bin || bins[bin] === true) }
    function cfg(key, def) { return pluginService?.loadPluginData("vorsShell", "sound." + key, def) ?? def }
    function save(key, v) { pluginService?.savePluginData("vorsShell", "sound." + key, v) }

    property var pinned: cfg("pinned", [])
    property var appOut: cfg("appOutput", {})
    readonly property int maxApp: 150

    readonly property var nodes: Pipewire.nodes.values
    readonly property var sinks: nodes.filter(n => n.audio && !n.isStream && n.isSink)
    readonly property var sources: nodes.filter(n => n.audio && !n.isStream && !n.isSink && !(n.properties["media.class"] ?? "").includes("Video"))
    readonly property var streams: nodes.filter(n => n.audio && n.isStream && n.properties["media.class"] === "Stream/Output/Audio")
    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var source: Pipewire.defaultAudioSource
    PwObjectTracker { objects: root.nodes.filter(n => n.audio) }

    function appName(n) { return n.properties["application.name"] || n.properties["application.process.binary"] || n.name }
    function label(n) { return n.description || n.nickname || n.name }

    // pinned apps first (in saved order, even if idle), then running ones
    readonly property var apps: {
        const by = {}, order = []
        for (const s of streams) {
            const k = appName(s)
            if (!by[k]) { by[k] = []; order.push(k) }
            by[k].push(s)
        }
        const names = pinned.concat(order.filter(k => !pinned.includes(k)))
        return names.map(k => ({ name: k, nodes: by[k] ?? [], pinned: pinned.includes(k) }))
    }

    function togglePin(name) {
        pinned = pinned.includes(name) ? pinned.filter(k => k !== name) : pinned.concat([name])
        save("pinned", pinned)
    }
    function move(name, d) {
        const a = pinned.slice(), i = a.indexOf(name), j = i + d
        if (i < 0 || j < 0 || j >= a.length) return
        a.splice(i, 1); a.splice(j, 0, name)
        pinned = a
        save("pinned", a)
    }
    function setAppOut(app, sinkName) {
        const m = Object.assign({}, appOut)
        const ids = streams.filter(s => appName(s) === app).map(s => String(s.id))
        if (sinkName) {
            m[app] = sinkName
            ids.forEach(id => Quickshell.execDetached(["pw-metadata", id, "target.object", sinkName]))
        } else {
            delete m[app]
            ids.forEach(id => Quickshell.execDetached(["pw-metadata", "-d", id, "target.object"]))
        }
        appOut = m
        save("appOutput", m)
    }

    component Header: StyledText {
        font.pixelSize: Theme.fontSizeMedium
        font.weight: Font.Medium
        color: Theme.surfaceText
    }

    // ---- output
    Header { text: "Output"; visible: root.on("outputSwitcher", "wpctl") }
    Column {
        width: root.inner
        spacing: Theme.spacingXS
        visible: root.on("outputSwitcher", "wpctl")
        Repeater {
            model: root.sinks
            DButton {
                required property var modelData
                width: parent.width
                text: root.label(modelData)
                maximumWidth: parent.width
                variant: modelData.name === root.sink?.name ? "filled" : "tonal"
                iconName: modelData.name === root.sink?.name ? "radio_button_checked" : "radio_button_unchecked"
                onClicked: Pipewire.preferredDefaultAudioSink = modelData
            }
        }
        DSlider {
            width: parent.width
            visible: !!root.sink
            minimum: 0; maximum: root.cfg("boost", true) ? 150 : 100; unit: "%"
            insetIcon: root.sink?.audio.muted ? "volume_off" : "volume_up"
            insetIconClickable: true
            value: Math.round((root.sink?.audio.volume ?? 0) * 100)
            onSliderValueChanged: v => { if (root.sink) root.sink.audio.volume = v / 100 }
            onInsetIconClicked: { if (root.sink) root.sink.audio.muted = !root.sink.audio.muted }
        }
    }

    // ---- mixer
    Header { text: "Applications"; visible: root.on("mixer") }
    StyledText {
        visible: root.on("mixer") && root.apps.length === 0
        text: "No audio playing"
        color: Theme.surfaceVariantText
    }
    Repeater {
        model: root.on("mixer") ? root.apps : []
        Column {
            id: row
            required property var modelData
            required property int index
            readonly property var ns: modelData.nodes
            readonly property bool idle: ns.length === 0
            width: root.inner
            spacing: Theme.spacingXS
            opacity: idle ? 0.55 : 1

            Row {
                width: parent.width
                spacing: Theme.spacingXS
                DIconButton { iconName: row.modelData.pinned ? "star" : "star_border"; size: "s"; onClicked: root.togglePin(row.modelData.name) }
                StyledText {
                    width: parent.width - 2 * 36 - (root.on("appOutput", "pw-metadata") ? 160 : 0) - 3 * Theme.spacingXS
                    anchors.verticalCenter: parent.verticalCenter
                    text: row.modelData.name
                    elide: Text.ElideRight
                    color: Theme.surfaceText
                }
                DIconButton { iconName: "arrow_upward"; size: "s"; visible: row.modelData.pinned; onClicked: root.move(row.modelData.name, -1) }
                DIconButton { iconName: "arrow_downward"; size: "s"; visible: row.modelData.pinned; onClicked: root.move(row.modelData.name, 1) }
                DDropdown {
                    visible: root.on("appOutput", "pw-metadata")
                    dropdownWidth: 160
                    compactMode: true
                    options: ["Default"].concat(root.sinks.map(root.label))
                    optionValues: [""].concat(root.sinks.map(k => k.name))
                    currentValue: {
                        const i = root.sinks.findIndex(k => k.name === root.appOut[row.modelData.name])
                        return i < 0 ? "Default" : root.label(root.sinks[i])
                    }
                    onValueChanged: v => root.setAppOut(row.modelData.name, root.sinks.find(k => root.label(k) === v)?.name ?? "")
                }
            }
            DSlider {
                width: parent.width
                enabled: !row.idle
                minimum: 0; maximum: root.maxApp; unit: "%"
                insetIcon: row.ns[0]?.audio.muted ? "volume_off" : "volume_up"
            insetIconClickable: true
                value: Math.round((row.ns[0]?.audio.volume ?? 0) * 100)
                onSliderValueChanged: v => row.ns.forEach(n => n.audio.volume = v / 100)
                onInsetIconClicked: { const m = !row.ns[0]?.audio.muted; row.ns.forEach(n => n.audio.muted = m) }
            }
        }
    }

    // ---- microphone
    Header { text: "Microphone"; visible: root.on("micTools", "wpctl") }
    Column {
        width: root.inner
        spacing: Theme.spacingXS
        visible: root.on("micTools", "wpctl")
        DDropdown {
            width: parent.width
            text: "Preferred input"
            description: "Re-applied when the device reappears"
            options: ["None"].concat(root.sources.map(root.label))
            currentValue: root.sources.find(n => n.name === root.cfg("preferredInput", ""))?.description ?? "None"
            onValueChanged: v => {
                const n = root.sources.find(k => root.label(k) === v)
                root.save("preferredInput", n?.name ?? "")
                if (n) Pipewire.preferredDefaultAudioSource = n
            }
        }
        DSlider {
            width: parent.width
            visible: !!root.source
            minimum: 0; maximum: 100; unit: "%"
            insetIcon: root.source?.audio.muted ? "mic_off" : "mic"
            insetIconClickable: true
            value: Math.round((root.source?.audio.volume ?? 0) * 100)
            onSliderValueChanged: v => { if (root.source) root.source.audio.volume = v / 100 }
            onInsetIconClicked: { if (root.source) root.source.audio.muted = !root.source.audio.muted }
        }
    }
}
