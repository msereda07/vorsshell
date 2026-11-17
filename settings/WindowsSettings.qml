import QtQuick
import qs.Common
import qs.DCommon.Widgets
import qs.Modules.Plugins

// Windows settings (keys prefixed "windows."). App lists are comma-separated niri app_ids (see the Windows tab).
Column {
    width: parent ? parent.width : 400
    spacing: Theme.spacingM

    StringSetting {
        settingKey: "windows.quitApps"
        label: "Quit on close: app ids"
        description: "Comma-separated app_ids. When their last window closes the process is killed (SIGTERM)."
        placeholder: "discord, slack"
    }
    StringSetting {
        settingKey: "windows.protectApps"
        label: "Close protection: app ids"
        description: "Comma-separated app_ids. Bind `dms ipc call vors-windows protectedClose` instead of close-window."
        placeholder: "code, firefox"
    }
    SelectionSetting {
        settingKey: "windows.protectMode"
        label: "Close protection mode"
        options: [{ label: "Press twice (600 ms)", value: "double" }, { label: "Press twice with toast (3 s)", value: "confirm" }]
        defaultValue: "double"
    }
    ToggleSetting {
        settingKey: "windows.focusFollowsMouse"
        label: "Focus follows mouse"
        description: "Written to vorsshell.kdl (regenerate binds afterwards)."
        defaultValue: false
    }
}
