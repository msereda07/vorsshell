import QtQuick
import qs.Common

// Material Symbols glyph by name (DSS ships the Rounded font).
Item {
    id: root
    property alias name: glyph.text
    property alias size: glyph.font.pixelSize
    property alias color: glyph.color
    property bool filled: false
    implicitWidth: size
    implicitHeight: size

    Text {
        id: glyph
        anchors.centerIn: parent
        color: Theme.surfaceText
        font.family: "Material Symbols Rounded"
        font.pixelSize: Theme.iconSize
        font.variableAxes: ({ "FILL": root.filled ? 1 : 0 })
    }
}
