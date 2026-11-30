import QtQuick
import qs.DCommon.Widgets

SettingRow {
    id: root
    property bool defaultValue: false
    DToggle {
        checked: root.value === true
        enabled: root.enabled
        onToggled: v => root.save(v)
    }
}
