import QtQuick
import qs.Common

// Hover/press tint over its parent; it is the MouseArea.
MouseArea {
    id: root
    property real cornerRadius: Theme.cornerRadius
    property color stateColor: Theme.surfaceText
    hoverEnabled: true
    Rectangle {
        anchors.fill: parent
        radius: root.cornerRadius
        color: root.stateColor
        opacity: root.pressed ? 0.16 : root.containsMouse ? 0.08 : 0
    }
}
