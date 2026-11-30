import QtQuick
import QtQuick.Layouts
import qs.Common

ColumnLayout {
    id: root
    required property string title
    property string description: ""
    property bool expanded: false
    default property alias content: body.data
    signal toggleRequested
    function toggle() { expanded = !expanded }
    spacing: Theme.spacingS

    Item {
        Layout.fillWidth: true
        implicitHeight: 36
        StyledText {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: root.title
            font.pixelSize: Theme.fontSizeLarge
            font.weight: Theme.fontWeightMedium
        }
        DIcon {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            name: root.expanded ? "expand_less" : "expand_more"
            size: 22
            color: Theme.surfaceVariantText
        }
        StateLayer {
            anchors.fill: parent
            cornerRadius: Theme.cornerRadiusS
            cursorShape: Qt.PointingHandCursor
            onClicked: { root.toggleRequested(); root.toggle() }
        }
    }
    ColumnLayout {
        id: body
        visible: root.expanded
        Layout.fillWidth: true
        spacing: Theme.spacingS
    }
}
