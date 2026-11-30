import QtQuick
import QtQuick.Controls
import qs.Common

// Label (unless compactMode) + a button that opens the option list. currentValue and valueChanged use option labels.
Item {
    id: root
    property string text: ""
    property string description: ""
    property string currentValue: ""
    property var options: []
    property var optionValues: []
    property int dropdownWidth: 200
    property bool compactMode: text === "" && description === ""
    signal valueChanged(string value)

    implicitWidth: compactMode ? dropdownWidth : 360
    implicitHeight: Math.max(40, labels.implicitHeight)

    Column {
        id: labels
        visible: !root.compactMode
        anchors.left: parent.left
        anchors.right: box.left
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
        id: box
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: root.compactMode ? root.width : Math.min(root.dropdownWidth, root.width / 2)
        height: 40
        radius: Theme.cornerRadiusS
        color: Theme.surfaceContainerHigh
        StyledText {
            anchors.left: parent.left
            anchors.right: arrow.left
            anchors.leftMargin: Theme.spacingS
            anchors.verticalCenter: parent.verticalCenter
            text: root.currentValue
            elide: Text.ElideRight
        }
        DIcon {
            id: arrow
            name: "expand_more"
            size: 20
            color: Theme.surfaceVariantText
            anchors.right: parent.right
            anchors.rightMargin: Theme.spacingXS
            anchors.verticalCenter: parent.verticalCenter
        }
        StateLayer {
            anchors.fill: parent
            cornerRadius: parent.radius
            cursorShape: Qt.PointingHandCursor
            onClicked: menu.open()
        }
        Popup {
            id: menu
            y: parent.height + 4
            width: parent.width
            height: Math.min(list.contentHeight + 8, 320)
            padding: 4
            background: Rectangle { color: Theme.surfaceContainerHighest; radius: Theme.cornerRadiusS }
            ListView {
                id: list
                anchors.fill: parent
                clip: true
                model: root.options
                delegate: Rectangle {
                    required property var modelData
                    width: list.width
                    height: 34
                    radius: Theme.cornerRadiusS
                    color: modelData === root.currentValue ? Theme.withAlpha(Theme.primary, 0.18) : "transparent"
                    StyledText {
                        anchors.fill: parent
                        anchors.leftMargin: Theme.spacingS
                        verticalAlignment: Text.AlignVCenter
                        text: parent.modelData
                        elide: Text.ElideRight
                    }
                    StateLayer {
                        anchors.fill: parent
                        cornerRadius: parent.radius
                        onClicked: { menu.close(); root.valueChanged(parent.modelData) }
                    }
                }
            }
        }
    }
}
