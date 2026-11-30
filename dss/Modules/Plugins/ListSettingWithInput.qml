import QtQuick
import qs.Common
import qs.DCommon.Widgets
import "SettingsLookup.js" as Lookup

// A list of objects: one input per field ({id, label, placeholder, width, required}) to add, a row per item to remove.
Column {
    id: root
    required property string settingKey
    required property string label
    property string description: ""
    property var defaultValue: []
    property var fields: []
    property var items: []
    width: parent ? parent.width : 400
    spacing: Theme.spacingS

    function loadValue() {
        const s = Lookup.find(root.parent);
        if (s && s.pluginService)
            items = s.loadValue(settingKey, defaultValue) || [];
    }
    function store(v) {
        items = v;
        const s = Lookup.find(root.parent);
        if (s) s.saveValue(settingKey, v);
    }
    Component.onCompleted: Qt.callLater(loadValue)

    StyledText { text: root.label; font.weight: Theme.fontWeightMedium }
    StyledText {
        visible: root.description !== ""
        width: parent.width
        text: root.description
        wrapMode: Text.WordWrap
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
    }
    Flow {
        width: parent.width
        spacing: Theme.spacingS
        Repeater {
            id: inputs
            model: root.fields
            DTextField {
                required property var modelData
                width: Math.min(modelData.width || 200, root.width)
                placeholderText: modelData.placeholder || modelData.label || ""
            }
        }
        DButton {
            text: "Add"
            variant: "tonal"
            onClicked: {
                const o = {};
                for (let i = 0; i < root.fields.length; i++) {
                    const f = root.fields[i], t = inputs.itemAt(i).text.trim();
                    if (f.required && !t) return;
                    o[f.id] = t;
                }
                root.store(root.items.concat([o]));
                for (let i = 0; i < root.fields.length; i++) inputs.itemAt(i).text = "";
            }
        }
    }
    Repeater {
        model: root.items
        Row {
            required property var modelData
            required property int index
            spacing: Theme.spacingS
            StyledText {
                width: root.width - 40
                anchors.verticalCenter: parent.verticalCenter
                text: root.fields.map(f => parent.modelData[f.id] || "").join("  ·  ")
                elide: Text.ElideRight
                font.pixelSize: Theme.fontSizeSmall
            }
            DActionButton {
                iconName: "delete"
                tooltipText: "Remove"
                onClicked: root.store(root.items.filter((_, k) => k !== parent.index))
            }
        }
    }
}
