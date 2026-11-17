import QtQuick
import qs.Common
import qs.DCommon.Widgets
import qs.Modules.Plugins

// Sound settings (keys "sound.*").
Column {
    width: parent ? parent.width : 400
    spacing: Theme.spacingM

    ToggleSetting { settingKey: "sound.boost"; label: "Allow boost to 150% on output"; defaultValue: true }
    SliderSetting { settingKey: "sound.volumeStep"; label: "Volume step (IPC volumeUp/Down)"; defaultValue: 5; minimum: 1; maximum: 20; unit: "%" }
    ToggleSetting { settingKey: "sound.lowerOnDisconnect"; label: "Lower volume when output disconnects"; description: "Applied to the new default output"; defaultValue: true }
    SliderSetting { settingKey: "sound.disconnectVolume"; label: "Volume after disconnect"; defaultValue: 30; minimum: 5; maximum: 100; unit: "%" }
}
