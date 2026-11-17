import QtQuick
import qs.Common
import qs.DCommon.Widgets
import qs.Modules.Plugins

// Agents settings page (child of PluginSettings via Loader; keys prefixed "agents.").
Column {
    width: parent ? parent.width : 400
    spacing: Theme.spacingM

    SliderSetting {
        settingKey: "agents.interval"
        label: "Refresh interval"
        description: "Minutes between log scans (every minute while long-task notifications are on)"
        defaultValue: 5
        minimum: 1
        maximum: 30
        unit: "min"
    }
    SliderSetting {
        settingKey: "agents.notifyMinutes"
        label: "Long task threshold"
        description: "Notify when a task that ran at least this long finishes"
        defaultValue: 3
        minimum: 1
        maximum: 60
        unit: "min"
    }
    StringSetting {
        settingKey: "agents.codexHomes"
        label: "Extra Codex homes"
        description: "Comma-separated CODEX_HOME folders, each gets its own card (default ~/.codex or $CODEX_HOME is always read)"
        placeholder: "~/.codex-work, ~/.codex-other"
    }
    StringSetting {
        settingKey: "agents.claudeHomes"
        label: "Extra Claude config folders"
        description: "Comma-separated CLAUDE_CONFIG_DIR folders (each must contain projects/)"
        placeholder: "~/.claude-work"
    }
}
