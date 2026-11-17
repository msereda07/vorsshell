import QtQuick
import Quickshell
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import "../Features.js" as Features

// Agents popout tab: one card per agent (Claude Code, Codex homes, OpenCode, Copilot CLI) from global var "agents".
Column {
    id: root
    property var pluginService: null
    property string pluginId: "vorsShell"
    property var closePopout: null

    spacing: Theme.spacingM
    padding: Theme.spacingM
    readonly property real inner: width - 2 * padding

    readonly property var gv: PluginService.globalVars["vorsShell"] ?? ({})
    readonly property var ag: gv.agents ?? null
    readonly property var bins: gv.bins ?? null
    function on(id) { return Features.isEnabled(pluginService, id, bins) }
    readonly property var cards: (ag?.cards ?? []).filter(c => c.all.requests > 0 || c.windows.length > 0)

    function money(v) { return "$" + (v >= 100 ? Math.round(v) : v.toFixed(2)) }
    function tok(n) { return n >= 1e9 ? (n / 1e9).toFixed(1) + "B" : n >= 1e6 ? (n / 1e6).toFixed(1) + "M" : n >= 1e3 ? Math.round(n / 1e3) + "k" : String(n) }
    function until(epoch) {
        if (!epoch) return "";
        const s = epoch - Date.now() / 1000;
        if (s <= 0) return "renewed";
        const d = Math.floor(s / 86400), h = Math.floor(s % 86400 / 3600), m = Math.floor(s % 3600 / 60);
        return "resets in " + (d > 0 ? d + "d " + h + "h" : h > 0 ? h + "h " + m + "m" : m + "m");
    }
    function ago(epoch) {
        const s = Math.max(0, Date.now() / 1000 - epoch);
        return s < 90 ? "now" : s < 5400 ? Math.round(s / 60) + "m ago" : Math.round(s / 3600) + "h ago";
    }
    function winName(w) {
        return w.kind === "session" ? (w.minutes ? Math.round(w.minutes / 60) + "-hour" : "5-hour") : w.kind === "weekly" ? "Weekly" : "Limit";
    }
    function stat(a) { return money(a.cost) + "  ·  " + tok(a.tokens) + " tok" }
    function refresh() { Quickshell.execDetached(["dms", "ipc", "call", "vors-agents", "refresh"]) }

    component Label: StyledText {
        width: parent ? parent.width : implicitWidth
        elide: Text.ElideRight
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
    }
    component Row2: Item {
        property string lt: ""
        property string rt: ""
        width: parent.width
        height: l.implicitHeight
        StyledText { id: l; text: parent.lt; width: parent.width - r.implicitWidth - Theme.spacingS; elide: Text.ElideRight; font.pixelSize: Theme.fontSizeSmall; color: Theme.surfaceText }
        StyledText { id: r; text: parent.rt; anchors.right: parent.right; font.pixelSize: Theme.fontSizeSmall; color: Theme.surfaceVariantText }
    }

    StyledText {
        visible: !root.ag
        text: root.on("usage") ? "Scanning agent logs..." : "Agent usage is disabled in Settings > Features"
        color: Theme.surfaceVariantText
    }

    // live sessions + refresh
    DCard {
        visible: !!root.ag && root.on("liveSessions")
        width: root.inner
        height: liveCol.implicitHeight + 2 * pad + 28   // DCard does not size itself
        title: "Live sessions"
        Column {
            id: liveCol
            width: parent.width
            spacing: Theme.spacingXS
            Label { visible: (root.ag?.live ?? []).length === 0; text: "No agent is working right now" }
            Repeater {
                model: root.ag?.live ?? []
                Row2 {
                    required property var modelData
                    lt: (modelData.project || "session") + "  (" + modelData.src.split(":")[0] + ")"
                    rt: modelData.start ? "working " + root.ago(modelData.start).replace(" ago", "") : root.ago(modelData.last)
                }
            }
            DButton {
                text: "Refresh"
                variant: "tonal"
                onClicked: root.refresh()
            }
        }
    }

    Repeater {
        model: root.on("usage") ? root.cards : []
        DCard {
            id: card
            required property var modelData
            width: root.inner
            title: modelData.name + (modelData.plan ? "  ·  " + modelData.plan : "")
            height: cardCol.implicitHeight + 2 * pad + 28   // DCard does not size itself
            Column {
                id: cardCol
                width: parent.width
                spacing: Theme.spacingS

                // plan limit windows
                Repeater {
                    model: root.on("limits") ? card.modelData.windows : []
                    Column {
                        required property var modelData
                        width: parent.width
                        spacing: 2
                        Row2 { lt: root.winName(modelData) + "  " + Math.round(modelData.used) + "%"; rt: root.until(modelData.resets) }
                        Rectangle {
                            width: parent.width; height: 6; radius: 3
                            color: Theme.surfaceVariant
                            Rectangle {
                                width: parent.width * Math.min(1, Math.max(0, modelData.used / 100)); height: parent.height; radius: 3
                                color: modelData.used >= 90 ? Theme.error : modelData.used >= 70 ? Theme.warning : Theme.primary
                            }
                        }
                    }
                }
                Label {
                    visible: root.on("limits") && card.modelData.limitsAt && card.modelData.windows.length > 0
                    text: "Limits as of " + root.ago(card.modelData.limitsAt || 0)
                }

                Row2 { lt: "Today"; rt: root.stat(card.modelData.today) }
                Row2 { lt: "Last 7 days"; rt: root.stat(card.modelData.week) }
                Row2 { lt: "Last 30 days"; rt: root.stat(card.modelData.month) }
                Label {
                    visible: card.modelData.month.saved > 0.01
                    text: "Prompt cache saved " + root.money(card.modelData.month.saved) + " (30 days)"
                }

                // daily cost, last 14 days
                Row {
                    id: bars
                    width: parent.width
                    height: 36
                    spacing: 2
                    readonly property var days: card.modelData.daily.slice(-14)
                    readonly property real peak: Math.max(0.0001, ...days.map(d => d.cost))
                    Repeater {
                        model: bars.days
                        Item {
                            required property var modelData
                            width: (bars.width - 13 * 2) / 14; height: bars.height
                            Rectangle {
                                anchors.bottom: parent.bottom
                                width: parent.width
                                height: Math.max(2, parent.height * modelData.cost / bars.peak)
                                radius: 2
                                color: Theme.primary
                            }
                        }
                    }
                }

                Label { visible: card.modelData.models.length > 0; text: "Models (30 days)" }
                Repeater {
                    model: card.modelData.models.slice(0, 4)
                    Row2 { required property var modelData; lt: modelData.name || "unknown"; rt: root.stat(modelData) }
                }
                Label { visible: card.modelData.projects.length > 0; text: "Projects (30 days)" }
                Repeater {
                    model: card.modelData.projects.slice(0, 4)
                    Row2 { required property var modelData; lt: modelData.name || "unknown"; rt: root.stat(modelData) }
                }
                Label {
                    visible: card.modelData.all.unpriced > 0
                    text: card.modelData.all.unpriced + " responses use a model with no known price (not in the cost)"
                }
            }
        }
    }

    Label {
        visible: !!root.ag
        width: root.inner
        text: "API value at list prices (resources/agent-prices.json, " + (root.ag?.pricesUpdated ?? "") + "). Codex banked resets are not available from local data."
        wrapMode: Text.WordWrap
    }
}
