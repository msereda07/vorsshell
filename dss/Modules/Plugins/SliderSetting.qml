import QtQuick
import qs.DCommon.Widgets

SettingRow {
    id: root
    property int defaultValue: 0
    property int minimum: 0
    property int maximum: 100
    property string unit: ""
    controlWidth: Math.min(260, width * 0.5)
    DSlider {
        width: root.controlWidth
        minimum: root.minimum
        maximum: root.maximum
        unit: root.unit
        value: Number(root.value ?? root.defaultValue)
        onSliderDragFinished: v => root.save(v)
    }
}
