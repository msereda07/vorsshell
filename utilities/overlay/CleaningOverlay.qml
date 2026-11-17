import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Common
import qs.DCommon.Widgets

// Cleaning mode. "black": opaque full-screen cover; "indicator": small corner card, keyboard only.
// Exit: hold Esc for 2 s, click Exit, `cleaningStop` IPC, or the safety timeout in the daemon.
Scope {
    id: s
    property var d: null
    Variants {
        model: Quickshell.screens
        PanelWindow {
            id: win
            required property var modelData
            readonly property bool black: s.d?.cleaningMode === "black"
            screen: modelData
            visible: s.d?.cleaning === true
            color: black ? "black" : "transparent"
            anchors {
                top: true
                bottom: black
                left: black
                right: true
            }
            margins {
                top: 24
                right: 24
            }
            implicitWidth: 300
            implicitHeight: 84
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "vorsshell:cleaning"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

            Item {
                id: root
                anchors.fill: parent
                focus: true
                onVisibleChanged: if (visible)
                    forceActiveFocus()
                Keys.onPressed: e => {
                    if (e.key === Qt.Key_Escape && !e.isAutoRepeat) {
                        hold.restart();
                        prog.start();
                    }
                    e.accepted = true;
                }
                Keys.onReleased: e => {
                    if (e.key === Qt.Key_Escape && !e.isAutoRepeat) {
                        hold.stop();
                        prog.stop();
                        bar.value = 0;
                    }
                    e.accepted = true;
                }
                Timer {
                    id: hold
                    interval: 2000
                    onTriggered: s.d.cleaningStop()
                }
                NumberAnimation {
                    id: prog
                    target: bar
                    property: "value"
                    from: 0
                    to: 1
                    duration: 2000
                }

                Rectangle {
                    anchors.centerIn: parent
                    width: win.black ? 360 : parent.width
                    height: win.black ? 120 : parent.height
                    radius: Theme.cornerRadius
                    color: Theme.surfaceContainer
                    border.color: Theme.outline
                    Column {
                        anchors.centerIn: parent
                        spacing: Theme.spacingS
                        StyledText {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "Cleaning mode: hold Esc 2 s to exit"
                            color: Theme.surfaceText
                            font.pixelSize: Theme.fontSizeMedium
                        }
                        Rectangle {
                            id: bar
                            property real value: 0
                            width: 220
                            height: 6
                            radius: 3
                            color: Theme.surfaceVariant
                            Rectangle {
                                width: parent.width * bar.value
                                height: parent.height
                                radius: 3
                                color: Theme.primary
                            }
                        }
                        Rectangle {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: 80
                            height: 26
                            radius: 13
                            color: Theme.primary
                            StyledText {
                                anchors.centerIn: parent
                                text: "Exit"
                                color: Theme.primaryText
                            }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: s.d.cleaningStop()
                            }
                        }
                    }
                }
            }
        }
    }
}
