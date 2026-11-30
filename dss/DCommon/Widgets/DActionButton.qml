import QtQuick
import qs.Common

// Round icon-only button.
Item {
    id: root
    property string iconName: ""
    property int iconSize: 20
    property color iconColor: Theme.surfaceVariantText
    property bool iconFilled: false
    property int buttonSize: Theme.buttonHeightXS
    property var tooltipText: null
    signal clicked
    implicitWidth: buttonSize
    implicitHeight: buttonSize
    opacity: enabled ? 1 : 0.4

    DIcon {
        anchors.centerIn: parent
        name: root.iconName
        size: root.iconSize
        color: root.iconColor
        filled: root.iconFilled
    }
    StateLayer {
        anchors.fill: parent
        cornerRadius: width / 2
        stateColor: root.iconColor
        enabled: root.enabled
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
        ToolTipText { text: root.tooltipText || ""; shown: parent.containsMouse }
    }
}
