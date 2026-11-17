import QtQuick
import Quickshell

// Pinned screenshot: a plain window showing an image. Title "VorsShell Pin" so a niri window-rule can float it.
// Click = close. Created per pin by ToolsDaemon.
FloatingWindow {
    id: win
    property string source: ""
    title: "VorsShell Pin"
    color: "black"
    visible: true
    implicitWidth: Math.min(img.implicitWidth || 400, 900)
    implicitHeight: img.implicitWidth ? implicitWidth * img.implicitHeight / img.implicitWidth : 300
    onClosed: destroy()

    Image {
        id: img
        anchors.fill: parent
        source: win.source ? "file://" + win.source : ""
        fillMode: Image.PreserveAspectFit
        asynchronous: true
    }
    MouseArea {
        anchors.fill: parent
        onClicked: win.visible = false
    }
}
