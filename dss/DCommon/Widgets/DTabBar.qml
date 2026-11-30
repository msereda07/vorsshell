import QtQuick
import qs.Common

// Equal-width tabs; model = [{text, icon}].
Item {
    id: root
    property var model: []
    property int currentIndex: 0
    property int tabHeight: 48
    signal tabClicked(int index)
    implicitHeight: tabHeight

    Row {
        anchors.fill: parent
        Repeater {
            model: root.model
            Item {
                id: tab
                required property var modelData
                required property int index
                readonly property bool on: index === root.currentIndex
                width: root.width / Math.max(1, root.model.length)
                height: root.tabHeight
                Column {
                    anchors.centerIn: parent
                    spacing: 2
                    DIcon {
                        anchors.horizontalCenter: parent.horizontalCenter
                        name: tab.modelData.icon || ""
                        size: 20
                        filled: tab.on
                        color: tab.on ? Theme.primary : Theme.surfaceVariantText
                    }
                    StyledText {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: tab.modelData.text || ""
                        font.pixelSize: Theme.fontSizeXSmall
                        font.weight: tab.on ? Font.DemiBold : Font.Normal
                        color: tab.on ? Theme.primary : Theme.surfaceVariantText
                    }
                }
                Rectangle {
                    visible: tab.on
                    anchors.bottom: parent.bottom
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 32
                    height: 3
                    radius: 2
                    color: Theme.primary
                }
                StateLayer {
                    anchors.fill: parent
                    cornerRadius: Theme.cornerRadiusS
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.tabClicked(tab.index)
                }
            }
        }
    }
    Rectangle {
        anchors.bottom: parent.bottom
        width: parent.width
        height: 1
        color: Theme.outlineVariant
    }
}
