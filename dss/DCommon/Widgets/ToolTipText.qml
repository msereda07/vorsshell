import QtQuick
import QtQuick.Controls
import qs.Common

// Delayed hover tooltip.
ToolTip {
    id: tip
    property bool shown: false
    visible: shown && text !== ""
    delay: 500
    contentItem: StyledText { text: tip.text; font.pixelSize: Theme.fontSizeSmall }
    background: Rectangle { color: Theme.surfaceContainerHighest; radius: Theme.cornerRadiusS }
}
