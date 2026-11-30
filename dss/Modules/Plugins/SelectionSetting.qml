import QtQuick
import qs.DCommon.Widgets

// options: strings or {label, value}.
SettingRow {
    id: root
    required property var options
    property string defaultValue: ""
    readonly property var labels: options.map(o => o.label ?? String(o))
    function valueAt(i) { const o = options[i]; return o && o.value !== undefined ? o.value : o }
    controlWidth: Math.min(220, width * 0.5)
    DDropdown {
        width: root.controlWidth
        compactMode: true
        options: root.labels
        currentValue: { const i = root.options.findIndex((o, k) => root.valueAt(k) === root.value); return i < 0 ? String(root.value ?? "") : root.labels[i] }
        onValueChanged: v => root.save(root.valueAt(root.labels.indexOf(v)))
    }
}
