import QtQuick
import qs.Common
import qs.DCommon.Widgets
import qs.Modules.Plugins

// Utilities settings page (keys prefixed "utilities.").
Column {
    width: parent ? parent.width : 400
    spacing: Theme.spacingM

    StyledText { text: "Clipboard"; font.weight: Font.Medium; color: Theme.primary }
    SliderSetting { settingKey: "utilities.autoClear.delay"; label: "Auto-clear after"; description: "Seconds after the last copy (0 = off). History is kept."; defaultValue: 0; minimum: 0; maximum: 600; unit: " s" }
    ToggleSetting { settingKey: "utilities.autoClear.onLock"; label: "Clear clipboard on lock" }
    ToggleSetting { settingKey: "utilities.autoClear.onSleep"; label: "Clear clipboard on sleep" }
    ToggleSetting { settingKey: "utilities.cleanUrl.auto"; label: "Clean URLs automatically"; description: "Strip tracking parameters from copied links" }
    StringSetting { settingKey: "utilities.cleanUrl.extra"; label: "Extra tracking parameters"; description: "Comma separated, applied on every site"; placeholder: "ref, source" }

    StyledText { text: "Cleaning mode"; font.weight: Font.Medium; color: Theme.primary }
    SelectionSetting { settingKey: "utilities.cleaning.mode"; label: "Style"; options: [{ label: "Full-screen black", value: "black" }, { label: "Small indicator", value: "indicator" }]; defaultValue: "black" }
    SliderSetting { settingKey: "utilities.cleaning.timeout"; label: "Safety timeout"; description: "Cleaning mode always ends after this long. Exit earlier by holding Esc 2 s."; defaultValue: 600; minimum: 30; maximum: 1800; unit: " s" }

    StyledText { text: "Keep awake"; font.weight: Font.Medium; color: Theme.primary }
    ToggleSetting { settingKey: "utilities.ka.lid"; label: "Stay awake with lid closed" }
    ToggleSetting { settingKey: "utilities.ka.ac"; label: "Automatically while on AC power"; description: "Only on machines with a battery" }
    ToggleSetting { settingKey: "utilities.ka.external"; label: "Automatically while an external display is connected" }
    StringSetting { settingKey: "utilities.ka.apps"; label: "Automatically while these apps run"; description: "Window app ids, comma separated (see Quit apps list)"; placeholder: "steam, obs" }

    StyledText { text: "Radial menu"; font.weight: Font.Medium; color: Theme.primary }
    StringSetting {
        settingKey: "utilities.radial.json"
        label: "Profiles (JSON)"
        description: "{\"name\":[{\"label\":\"..\",\"icon\":\"material_icon\",\"type\":\"ipc|command|app|submenu\",\"value\":\"..\",\"children\":[]}]}. ipc = arguments of `dms ipc call`. Empty = built-in default."
        placeholder: "{\"default\":[...]}"
    }
    StringSetting { settingKey: "utilities.radial.profile"; label: "Default profile"; placeholder: "default"; defaultValue: "default" }
}
