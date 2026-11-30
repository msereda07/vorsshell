import QtQuick
import qs.Common
import qs.DCommon.Widgets
import "SettingsLookup.js" as Lookup

// Shared base of the *Setting rows: label + description on the left, `control` on the right.
// Subclasses set `value` from load and call save(v).
Item {
    id: root
    required property string settingKey
    required property string label
    property string description: ""
    property var value
    property bool isInitialized: false
    default property alias control: slot.data
    property real controlWidth: slot.childrenRect.width

    width: parent ? parent.width : 400
    implicitHeight: Math.max(texts.implicitHeight, slot.childrenRect.height)
    opacity: enabled ? 1 : 0.4

    function defaultOf() { return root.defaultValue }
    function loadValue() {
        const s = Lookup.find(root.parent);
        if (s && s.pluginService) {
            value = s.loadValue(settingKey, defaultOf());
            isInitialized = true;
        }
    }
    function save(v) {
        value = v;
        const s = Lookup.find(root.parent);
        if (isInitialized && s)
            s.saveValue(settingKey, v);
    }
    Component.onCompleted: Qt.callLater(loadValue)

    Column {
        id: texts
        anchors.left: parent.left
        anchors.right: slot.left
        anchors.rightMargin: Theme.spacingM
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2
        StyledText { width: parent.width; text: root.label; wrapMode: Text.WordWrap; font.weight: Theme.fontWeightMedium }
        StyledText {
            visible: root.description !== ""
            width: parent.width
            text: root.description
            wrapMode: Text.WordWrap
            font.pixelSize: Theme.fontSizeSmall
            color: Theme.surfaceVariantText
        }
    }
    Item {
        id: slot
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: root.controlWidth
        height: childrenRect.height
    }
}
