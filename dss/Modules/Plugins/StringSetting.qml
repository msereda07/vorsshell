import QtQuick
import qs.DCommon.Widgets

SettingRow {
    id: root
    property string defaultValue: ""
    property string placeholder: ""
    controlWidth: Math.min(260, width * 0.5)
    DTextField {
        width: root.controlWidth
        text: String(root.value ?? "")
        placeholderText: root.placeholder
        onEditingFinished: if (text !== String(root.value ?? "")) root.save(text)
    }
}
