import QtQuick
import qs.Common

// Value slider with optional inset icon and value label. Emits while dragging and once on release.
Item {
    id: root
    property int value: 50
    property int minimum: 0
    property int maximum: 100
    property int step: 1
    property string unit: ""
    property bool showValue: true
    property string insetIcon: ""
    property bool insetIconClickable: false
    readonly property bool isDragging: drag.pressed
    property int dragValue: value
    readonly property int shown: drag.pressed ? dragValue : value
    signal sliderValueChanged(int newValue)
    signal sliderDragFinished(int finalValue)
    signal insetIconClicked

    implicitWidth: 200
    implicitHeight: 36
    opacity: enabled ? 1 : 0.4

    function snap(x) {
        const f = Math.max(0, Math.min(1, x / track.width));
        const v = minimum + f * (maximum - minimum);
        return Math.max(minimum, Math.min(maximum, Math.round(v / step) * step));
    }
    function setTo(v) {
        if (v === dragValue && drag.pressed) return;
        dragValue = v;
        sliderValueChanged(v);
    }

    DIcon {
        id: icon
        visible: root.insetIcon !== ""
        name: root.insetIcon
        size: 20
        color: Theme.surfaceVariantText
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        StateLayer {
            anchors.fill: parent
            anchors.margins: -6
            cornerRadius: width / 2
            enabled: root.insetIconClickable
            cursorShape: Qt.PointingHandCursor
            onClicked: root.insetIconClicked()
        }
    }
    StyledText {
        id: label
        visible: root.showValue
        width: 48
        horizontalAlignment: Text.AlignRight
        text: root.shown + root.unit
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
    }
    Item {
        id: track
        anchors.left: icon.visible ? icon.right : parent.left
        anchors.leftMargin: icon.visible ? Theme.spacingS : 0
        anchors.right: label.visible ? label.left : parent.right
        anchors.rightMargin: label.visible ? Theme.spacingS : 0
        anchors.verticalCenter: parent.verticalCenter
        height: 20
        readonly property real frac: root.maximum > root.minimum ? (root.shown - root.minimum) / (root.maximum - root.minimum) : 0

        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            height: 6
            radius: 3
            color: Theme.surfaceContainerHighest
            Rectangle {
                width: Math.max(0, Math.min(1, track.frac)) * parent.width
                height: parent.height
                radius: 3
                color: Theme.primary
            }
        }
        Rectangle {
            x: Math.max(0, Math.min(1, track.frac)) * (parent.width - width)
            anchors.verticalCenter: parent.verticalCenter
            width: 16
            height: 16
            radius: 8
            color: Theme.primary
        }
        MouseArea {
            id: drag
            anchors.fill: parent
            anchors.margins: -6
            enabled: root.enabled
            cursorShape: Qt.PointingHandCursor
            onPressed: mouse => { root.dragValue = root.value; root.setTo(root.snap(mouse.x - 6)) }
            onPositionChanged: mouse => { if (pressed) root.setTo(root.snap(mouse.x - 6)) }
            onReleased: root.sliderDragFinished(root.dragValue)
            onWheel: wheel => {
                const v = Math.max(root.minimum, Math.min(root.maximum, root.value + (wheel.angleDelta.y > 0 ? root.step : -root.step)));
                root.sliderValueChanged(v);
                root.sliderDragFinished(v);
            }
        }
    }
}
