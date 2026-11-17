import QtQuick
import qs.Common
import qs.DCommon.Widgets
import qs.Modules.Plugins

// Launcher settings (key "launcher."): saved scripts run by the Command Bar via `sh -c`.
Column {
    id: root
    width: parent ? parent.width : 400
    spacing: Theme.spacingM

    ListSettingWithInput {
        settingKey: "launcher.scripts"
        label: "Saved scripts"
        description: "Shown in the Command Bar (trigger >); the command runs with sh -c"
        defaultValue: []
        fields: [
            {id: "name", label: "Name", placeholder: "Restart waybar", width: 180, required: true},
            {id: "command", label: "Command", placeholder: "systemctl --user restart waybar", width: 320, required: true}
        ]
    }
}
