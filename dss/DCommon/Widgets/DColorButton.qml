import QtQuick
import qs.Common

// Round color swatch; a ring marks the selected one.
Item {
    id: root
    property color swatchColor: "transparent"
    property bool selected: false
    property var tooltipText: null
    signal clicked
    implicitWidth: Theme.buttonHeightXS
    implicitHeight: Theme.buttonHeightXS

    Rectangle {
        anchors.fill: parent
        radius: width / 2
        color: "transparent"
        border.width: root.selected ? 2 : 0
        border.color: Theme.primary
    }
    Rectangle {
        anchors.fill: parent
        anchors.margins: root.selected ? 5 : 3
        radius: width / 2
        color: root.swatchColor
        border.width: 1
        border.color: Theme.outlineVariant
    }
    StateLayer {
        anchors.fill: parent
        cornerRadius: width / 2
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
        ToolTipText { text: root.tooltipText || ""; shown: parent.containsMouse }
    }
}
