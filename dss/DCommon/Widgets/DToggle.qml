import QtQuick
import qs.Common

// Switch, with an optional label/description to its left. Emits toggled(!checked); the owner updates `checked`.
Item {
    id: root
    property bool checked: false
    property string text: ""
    property string description: ""
    signal clicked
    signal toggled(bool checked)

    implicitWidth: text !== "" ? 300 : track.width
    implicitHeight: Math.max(track.height, labels.implicitHeight)
    opacity: enabled ? 1 : 0.4

    Column {
        id: labels
        visible: root.text !== ""
        anchors.left: parent.left
        anchors.right: track.left
        anchors.rightMargin: Theme.spacingM
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2
        StyledText { width: parent.width; text: root.text; wrapMode: Text.WordWrap }
        StyledText {
            visible: root.description !== ""
            width: parent.width
            text: root.description
            wrapMode: Text.WordWrap
            font.pixelSize: Theme.fontSizeSmall
            color: Theme.surfaceVariantText
        }
    }
    Rectangle {
        id: track
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: 48
        height: 28
        radius: 14
        color: root.checked ? Theme.primary : Theme.surfaceContainerHighest
        border.width: root.checked ? 0 : 2
        border.color: Theme.outline
        Rectangle {
            width: root.checked ? 20 : 14
            height: width
            radius: width / 2
            anchors.verticalCenter: parent.verticalCenter
            x: root.checked ? parent.width - width - 4 : 7
            color: root.checked ? Theme.onPrimary : Theme.outline
            Behavior on x { NumberAnimation { duration: 120 } }
        }
    }
    MouseArea {
        anchors.fill: parent
        enabled: root.enabled
        cursorShape: Qt.PointingHandCursor
        onClicked: { root.clicked(); root.toggled(!root.checked) }
    }
}
