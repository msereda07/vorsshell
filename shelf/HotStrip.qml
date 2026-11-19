import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Common
import qs.Services
import qs.DCommon.Widgets

// Shelf drop-zone hot strip, one layer-shell surface per screen (created by ShelfService while shelf.strip is on).
// Wayland has no global "drag started" signal, so the strip is a thin always-present surface along one edge; its
// surface *is* the input region (shelf.stripThickness px), so clicks anywhere else never reach it. A drag resting on
// it for shelf.dwell ms opens the shelf (island tab and/or overlay card per shelf.dropTarget); with the overlay the
// same surface grows into the card. While the overlay is the target and the shelf has items, the strip is a small
// count badge you click to open the shelf. Clicking the bare strip toggles the shelf.
Scope {
    id: hs
    property var svc: null
    readonly property string rev: "?r=" + (PluginService._componentRevisions["vorsShell"] || 0)

    Variants {
        model: Quickshell.screens
        PanelWindow {
            id: win
            required property var modelData
            readonly property var svc: hs.svc
            readonly property string sname: modelData.name
            readonly property string edge: ["top", "bottom", "left", "right"].indexOf(svc.stripEdge) >= 0 ? svc.stripEdge : "top"
            readonly property bool horiz: edge === "top" || edge === "bottom"
            readonly property bool open: svc.overlayScreen === sname
            readonly property bool badge: !open && svc.count > 0 && svc.dropTarget === "overlay"
            readonly property int thick: badge ? 30 : svc.stripThickness
            readonly property int len: badge ? 78 : svc.stripLength
            readonly property real cardW: card.item ? card.item.implicitWidth : 468
            readonly property real cardH: card.item ? card.item.implicitHeight : 220

            screen: modelData
            implicitWidth: open ? cardW : horiz ? len : thick
            implicitHeight: open ? cardH : horiz ? thick : len
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "vorsshell:shelf"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            anchors {
                top: edge !== "bottom"
                bottom: edge === "bottom"
                left: edge !== "right"
                right: edge === "right"
            }
            margins {
                left: horiz ? Math.round((modelData.width - implicitWidth) * svc.stripPosition) : 0
                top: horiz ? 0 : Math.round((modelData.height - implicitHeight) * svc.stripPosition)
            }

            // ---- strip / badge (stays under the card while open so drag enter/leave stay paired) ----
            Item {
                width: win.horiz ? Math.min(win.width, win.len) : win.thick
                height: win.horiz ? win.thick : Math.min(win.height, win.len)
                x: win.edge === "right" ? win.width - width : win.horiz ? (win.width - width) / 2 : 0
                y: win.edge === "bottom" ? win.height - height : win.horiz ? 0 : (win.height - height) / 2
                Rectangle {
                    anchors.fill: parent
                    visible: !win.badge && !win.open
                    color: Theme.primary
                    opacity: stripDrop.containsDrag ? 0.85 : 0
                    Behavior on opacity { NumberAnimation { duration: 120 } }
                }
                Rectangle {
                    anchors.fill: parent
                    visible: win.badge && !win.open
                    radius: Math.min(width, height) / 2
                    color: stripDrop.containsDrag ? Theme.primaryContainer : Theme.surfaceContainer
                    border.color: stripDrop.containsDrag ? Theme.primary : Theme.outlineVariant
                    Row {
                        anchors.centerIn: parent
                        spacing: Theme.spacingXS
                        DIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "inventory_2"
                            size: 16
                            color: Theme.primary
                            filled: true
                        }
                        StyledText {
                            anchors.verticalCenter: parent.verticalCenter
                            text: String(win.svc.count)
                            font.pixelSize: Theme.fontSizeSmall
                            font.weight: Theme.fontWeightMedium
                            color: Theme.surfaceText
                        }
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    enabled: !win.open
                    cursorShape: Qt.PointingHandCursor
                    onClicked: win.svc.toggle()
                }
                DropArea {
                    id: stripDrop
                    property string hk: ""
                    onContainsDragChanged: {
                        hk = hk || win.svc.hoverKey();
                        win.svc.hover(hk, containsDrag);
                    }
                    Component.onDestruction: if (hk) win.svc?.hover(hk, false)
                    anchors.fill: parent
                    onEntered: d => {
                        d.accept(Qt.CopyAction);
                        // "Waits briefly before expanding": a drag passing across the strip opens nothing.
                        if (!win.svc.excludedNow() && d.formats.indexOf(win.svc.internalMime) < 0)
                            dwell.restart();
                    }
                    onExited: dwell.stop()
                    onDropped: d => {
                        dwell.stop();
                        win.svc.handleDrop(d, "");
                        if (!win.open && win.svc.islandViews === 0 && d.accepted)
                            win.svc.toast("Added to the shelf");
                    }
                }
                Timer {
                    id: dwell
                    interval: win.svc.dwellMs
                    onTriggered: if (stripDrop.containsDrag) win.svc.openUi(win.sname, true)
                }
            }

            // ---- expanded: the overlay card on the same surface ----
            Loader {
                id: card
                anchors.fill: parent
            }
            function syncCard() {
                if (open && !card.item)
                    card.setSource(Qt.resolvedUrl("ShelfOverlay.qml") + hs.rev, { svc: hs.svc, mode: "overlay" });
                else if (!open && card.item)
                    card.source = "";
            }
            onOpenChanged: syncCard()
            Component.onCompleted: syncCard()
        }
    }
}
