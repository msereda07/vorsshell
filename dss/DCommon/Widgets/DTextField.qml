import QtQuick
import qs.Common

FocusScope {
    id: root
    property alias text: input.text
    property alias cursorPosition: input.cursorPosition
    property alias echoMode: input.echoMode
    property alias readOnly: input.readOnly
    property string placeholderText: ""
    property string leftIconName: ""
    signal textEdited
    signal editingFinished
    signal accepted

    implicitWidth: 240
    implicitHeight: 40

    Rectangle {
        anchors.fill: parent
        radius: Theme.cornerRadiusS
        color: Theme.surfaceContainerHigh
        border.width: input.activeFocus ? 2 : 0
        border.color: Theme.primary
    }
    DIcon {
        id: icon
        visible: root.leftIconName !== ""
        name: root.leftIconName
        size: 18
        color: Theme.surfaceVariantText
        anchors.left: parent.left
        anchors.leftMargin: Theme.spacingS
        anchors.verticalCenter: parent.verticalCenter
    }
    TextInput {
        id: input
        focus: true
        clip: true
        anchors.left: icon.visible ? icon.right : parent.left
        anchors.right: parent.right
        anchors.leftMargin: Theme.spacingS
        anchors.rightMargin: Theme.spacingS
        anchors.verticalCenter: parent.verticalCenter
        color: Theme.surfaceText
        selectionColor: Theme.primaryContainer
        selectedTextColor: Theme.onPrimaryContainer
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontSizeMedium
        onTextEdited: root.textEdited()
        onEditingFinished: root.editingFinished()
        onAccepted: root.accepted()
        StyledText {
            anchors.fill: parent
            verticalAlignment: Text.AlignVCenter
            visible: !input.text
            text: root.placeholderText
            color: Theme.surfaceVariantText
            elide: Text.ElideRight
        }
    }
    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.IBeamCursor
        acceptedButtons: Qt.NoButton
    }
}
