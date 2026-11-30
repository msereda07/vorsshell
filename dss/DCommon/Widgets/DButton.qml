import QtQuick
import qs.Common

// variant: filled | tonal | text | outlined; danger tints it with the error color.
Rectangle {
    id: root
    property string text: ""
    property string iconName: ""
    property string variant: "filled"
    property bool danger: false
    property int buttonHeight: Theme.buttonHeightS
    property real maximumWidth: Infinity
    property var tooltipText: null
    signal clicked

    readonly property color fg: danger ? (variant === "filled" ? Theme.surface : Theme.error)
                              : variant === "filled" ? Theme.onPrimary : variant === "tonal" ? Theme.onPrimaryContainer : Theme.primary
    implicitHeight: buttonHeight
    implicitWidth: Math.min(maximumWidth, row.implicitWidth + 2 * Theme.spacingM)
    radius: height / 2
    opacity: enabled ? 1 : 0.4
    color: variant === "filled" ? (danger ? Theme.error : Theme.primary)
         : variant === "tonal" ? (danger ? Theme.withAlpha(Theme.error, 0.18) : Theme.secondaryContainer) : "transparent"
    border.width: variant === "outlined" ? 1 : 0
    border.color: Theme.outline

    Row {
        id: row
        anchors.centerIn: parent
        spacing: Theme.spacingXS
        width: Math.min(implicitWidth, root.width - 2 * Theme.spacingM)
        DIcon {
            visible: root.iconName !== ""
            name: root.iconName
            size: 18
            color: root.fg
            anchors.verticalCenter: parent.verticalCenter
        }
        StyledText {
            visible: root.text !== ""
            text: root.text
            color: root.fg
            font.pixelSize: Theme.fontSizeSmall
            font.weight: Theme.fontWeightMedium
            elide: Text.ElideRight
            width: Math.min(implicitWidth, root.maximumWidth - 2 * Theme.spacingM - (root.iconName ? 22 : 0))
            anchors.verticalCenter: parent.verticalCenter
        }
    }
    StateLayer {
        anchors.fill: parent
        cornerRadius: root.radius
        stateColor: root.fg
        enabled: root.enabled
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
        ToolTipText { text: root.tooltipText || ""; shown: parent.containsMouse }
    }
}
