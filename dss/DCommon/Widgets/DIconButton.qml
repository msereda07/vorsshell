import QtQuick
import qs.Common

// size: xs | s | m
DActionButton {
    property string size: "s"
    buttonSize: size === "xs" ? 28 : size === "m" ? 40 : Theme.buttonHeightXS
    iconSize: size === "xs" ? 16 : size === "m" ? 24 : 20
}
