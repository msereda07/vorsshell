import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Common
import qs.DCommon.Widgets

// Radial menu: ring of items centred on the focused output (niri exposes no cursor position).
// Exit: Esc (goes up a submenu first), click outside / centre, run an item, or the daemon's 20 s timeout.
Scope {
    id: s
    property var d: null
    property var path: []                         // submenu stack of items
    readonly property var items: path.length ? (path[path.length - 1].children || []) : (d?.radialItems() ?? [])
    Connections {
        target: s.d
        function onRadialOpenChanged() {
            s.path = [];
        }
    }
    function pick(it) {
        if (it.type === "submenu")
            path = path.concat([it]);
        else
            d.radialRun(it);
    }
    function back() {
        if (path.length)
            path = path.slice(0, -1);
        else
            d.radialClose();
    }

    Variants {
        model: Quickshell.screens
        PanelWindow {
            required property var modelData
            screen: modelData
            visible: s.d?.radialOpen === true && (modelData.name === s.d.focusedOutput || Quickshell.screens.length === 1 || !s.d.focusedOutput)
            color: Qt.rgba(0, 0, 0, 0.35)
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "vorsshell:radial"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

            Item {
                anchors.fill: parent
                focus: true
                onVisibleChanged: if (visible)
                    forceActiveFocus()
                Keys.onPressed: e => {
                    if (e.key === Qt.Key_Escape)
                        s.back();
                    else if (e.key >= Qt.Key_1 && e.key <= Qt.Key_9 && e.key - Qt.Key_1 < s.items.length)
                        s.pick(s.items[e.key - Qt.Key_1]);
                    e.accepted = true;
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: s.d.radialClose()
                }
                Rectangle {
                    id: hub
                    anchors.centerIn: parent
                    width: 72
                    height: 72
                    radius: 36
                    color: Theme.surfaceContainer
                    border.color: Theme.outline
                    DIcon {
                        anchors.centerIn: parent
                        name: s.path.length ? "arrow_back" : "close"
                        size: 28
                        color: Theme.surfaceText
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: s.back()
                    }
                }
                Repeater {
                    model: s.items
                    Rectangle {
                        required property var modelData
                        required property int index
                        readonly property real ang: -Math.PI / 2 + 2 * Math.PI * index / Math.max(1, s.items.length)
                        width: 76
                        height: 76
                        radius: 38
                        x: parent.width / 2 + Math.cos(ang) * 130 - width / 2
                        y: parent.height / 2 + Math.sin(ang) * 130 - height / 2
                        color: ma.containsMouse ? Theme.primary : Theme.surfaceContainerHigh
                        border.color: Theme.outline
                        Column {
                            anchors.centerIn: parent
                            DIcon {
                                anchors.horizontalCenter: parent.horizontalCenter
                                name: modelData.icon || "circle"
                                size: 26
                                color: ma.containsMouse ? Theme.primaryText : Theme.surfaceText
                            }
                            StyledText {
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 68
                                horizontalAlignment: Text.AlignHCenter
                                elide: Text.ElideRight
                                text: modelData.label || ""
                                font.pixelSize: Theme.fontSizeSmall - 1
                                color: ma.containsMouse ? Theme.primaryText : Theme.surfaceText
                            }
                        }
                        MouseArea {
                            id: ma
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: s.pick(modelData)
                        }
                    }
                }
            }
        }
    }
}
