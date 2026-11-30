import QtQuick
import qs.Common

// Segmented buttons. Emits selectionChanged(index, true); the owner updates currentIndex.
Row {
    id: root
    property var model: []
    property int currentIndex: -1
    property string size: "medium"
    property bool checkEnabled: true
    property bool arrowKeysSelect: true
    signal selectionChanged(int index, bool selected)
    spacing: 2

    Repeater {
        model: root.model
        Rectangle {
            id: seg
            required property var modelData
            required property int index
            readonly property bool on: index === root.currentIndex
            readonly property int n: root.model.length
            height: root.size === "small" ? Theme.buttonHeightXS : Theme.buttonHeightS
            width: txt.implicitWidth + 2 * Theme.spacingM
            topLeftRadius: index === 0 ? height / 2 : 4
            bottomLeftRadius: topLeftRadius
            topRightRadius: index === n - 1 ? height / 2 : 4
            bottomRightRadius: topRightRadius
            color: on ? Theme.primary : Theme.secondaryContainer
            StyledText {
                id: txt
                anchors.centerIn: parent
                text: (seg.on && root.checkEnabled ? "✓ " : "") + seg.modelData
                color: seg.on ? Theme.onPrimary : Theme.onPrimaryContainer
                font.pixelSize: Theme.fontSizeSmall
                font.weight: Theme.fontWeightMedium
            }
            StateLayer {
                anchors.fill: parent
                cornerRadius: seg.height / 2
                cursorShape: Qt.PointingHandCursor
                onClicked: root.selectionChanged(seg.index, true)
            }
        }
    }
}
