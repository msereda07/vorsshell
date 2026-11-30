import QtQuick
import qs.Common

// Surface card. Does not size itself to its content (callers set height), like DMS's.
Item {
    id: card
    property int pad: Theme.spacingM
    property string title: ""
    property string tone: ""
    property alias color: surface.color
    property alias radius: surface.radius
    default property alias content: contentItem.data
    signal clicked

    Rectangle {
        id: surface
        anchors.fill: parent
        radius: Theme.cornerRadius
        color: card.tone === "error" ? Theme.withAlpha(Theme.error, 0.14) : Theme.surfaceContainer
    }
    StyledText {
        id: titleLabel
        visible: card.title !== ""
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: card.pad
        height: 24
        verticalAlignment: Text.AlignVCenter
        text: card.title
        font.pixelSize: Theme.fontSizeLarge
        font.weight: Theme.fontWeightMedium
        color: card.tone === "error" ? Theme.error : Theme.surfaceText
        elide: Text.ElideRight
    }
    Item {
        id: contentItem
        anchors.fill: parent
        anchors.margins: card.pad
        anchors.topMargin: card.pad + (titleLabel.visible ? 28 : 0)
    }
}
