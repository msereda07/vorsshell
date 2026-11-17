import QtQuick
import qs.Common
import qs.DCommon.Widgets
import qs.Modules.Plugins

// Island settings page (loaded by VorsSettings.qml; keys "island.*", plus agents.notifyBoth).
// The island integration itself is switched by feature "island" in the Features list above.
Column {
    width: parent ? parent.width : 400
    spacing: Theme.spacingM

    SelectionSetting {
        settingKey: "island.position"
        label: "Chip position"
        description: "Side of the island for the VorsShell and agent chips (DMS per-source overrides win)"
        options: [{ label: "Right", value: "right" }, { label: "Left", value: "left" }]
        defaultValue: "right"
    }
    StringSetting {
        settingKey: "island.sections"
        label: "Sections"
        description: "Tabs of the expanded VorsShell island section, in order (agents, quick, status). Leave out a name to hide it."
        placeholder: "agents,quick,status"
        defaultValue: "agents,quick,status"
    }
    ToggleSetting {
        settingKey: "agents.notifyBoth"
        label: "Also send a notification"
        description: "When a long agent task finishes, send a desktop notification as well as the island announcement (the notification is always sent when no island is available)"
        defaultValue: false
    }
}
