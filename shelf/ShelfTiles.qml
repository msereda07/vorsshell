import QtQuick
import qs.Common
import qs.DCommon.Widgets
import "ShelfModel.js" as M

// Shelf tiles grid (loaded by ShelfOverlay.qml in every host). Each tile: thumbnail / icon, title, pin and pile
// badges; click toggles selection (shift: range), double-click opens, right-click opens the card's menu, drag starts a
// real Wayland drag (Drag.Automatic) of the tile, or of the whole selection when the tile is selected. Dropping onto a
// tile piles the drop (or dragged tiles) onto it.
Item {
    id: tiles
    property var svc: null
    property Item card: null
    property string mode: "tab"

    readonly property int tileW: 92
    readonly property int tileH: 96
    readonly property int gap: Theme.spacingS
    readonly property int cols: Math.max(1, Math.floor((width + gap) / (tileW + gap)))
    readonly property int maxRows: mode === "tab" ? 4 : 3
    readonly property var rows: svc ? svc.rows : []
    readonly property int usedRows: Math.ceil(rows.length / cols)
    implicitHeight: rows.length ? Math.min(maxRows, usedRows) * (tileH + gap) - gap : 92

    // Empty state.
    Rectangle {
        anchors.fill: parent
        visible: tiles.rows.length === 0
        radius: Theme.cornerRadius
        color: "transparent"
        border.color: Theme.outlineVariant
        border.width: 1
        Column {
            anchors.centerIn: parent
            spacing: Theme.spacingXS
            DIcon {
                anchors.horizontalCenter: parent.horizontalCenter
                name: "move_to_inbox"
                size: Theme.iconSize
                color: Theme.surfaceVariantText
            }
            StyledText {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "Drag files, images, links or text here"
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.surfaceVariantText
            }
        }
    }

    Flickable {
        id: flick
        anchors.fill: parent
        clip: true
        contentWidth: width
        contentHeight: grid.height
        interactive: contentHeight > height
        boundsBehavior: Flickable.StopAtBounds

        Grid {
            id: grid
            columns: tiles.cols
            spacing: tiles.gap

            Repeater {
                model: tiles.rows
                delegate: Rectangle {
                    id: tile
                    required property var modelData
                    readonly property var it: modelData.item
                    readonly property bool pile: it.kind === "batch"
                    readonly property var face: pile ? M.leaves(it)[0] : it
                    readonly property bool sel: !!tiles.svc?.selection[it.id]
                    readonly property bool pinned: it.pinned === true
                    readonly property bool inPinned: !pinned && !!tiles.svc?.protectedSet[it.id]
                    readonly property string thumb: tiles.svc ? tiles.svc.thumbFor(face) : ""
                    readonly property bool dragging: ma.drag.active

                    width: tiles.tileW
                    height: tiles.tileH
                    radius: Theme.cornerRadius
                    opacity: dragging ? 0.45 : 1
                    color: sel ? Theme.primaryContainer : tileDrop.containsDrag ? Theme.withAlpha(Theme.primary, 0.16) : hov.hovered ? Theme.withAlpha(Theme.surfaceText, 0.08) : modelData.depth > 0 ? Theme.withAlpha(Theme.primary, 0.06) : "transparent"
                    border.width: sel || tileDrop.containsDrag ? 1 : 0
                    border.color: Theme.primary

                    // Icon well; piles show a stacked edge behind it.
                    Rectangle {
                        visible: tile.pile
                        x: well.x + 4
                        y: well.y - 3
                        width: well.width
                        height: well.height
                        radius: Theme.cornerRadiusS
                        color: Theme.withAlpha(Theme.surfaceText, 0.14)
                    }
                    Rectangle {
                        id: well
                        x: (tile.width - width) / 2
                        y: 8
                        width: 68
                        height: 52
                        radius: Theme.cornerRadiusS
                        color: img.status === Image.Ready ? "transparent" : Theme.withAlpha(Theme.surfaceText, 0.07)
                        clip: true
                        Image {
                            id: img
                            anchors.fill: parent
                            source: tile.thumb
                            sourceSize: Qt.size(136, 104)
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            cache: true
                            visible: status === Image.Ready
                        }
                        DIcon {
                            anchors.centerIn: parent
                            visible: img.status !== Image.Ready
                            name: M.icon(tile.face)
                            size: 28
                            color: tile.sel ? Theme.onPrimaryContainer : Theme.primary
                            filled: true
                        }
                    }
                    StyledText {
                        x: 4
                        y: well.y + well.height + 6
                        width: tile.width - 8
                        horizontalAlignment: Text.AlignHCenter
                        elide: tile.it.kind === "file" ? Text.ElideMiddle : Text.ElideRight
                        wrapMode: Text.NoWrap
                        text: tile.it.title || " "
                        font.pixelSize: Theme.fontSizeSmall
                        color: tile.sel ? Theme.onPrimaryContainer : Theme.surfaceText
                    }

                    DropArea {
                        id: tileDrop
                        property string hk: ""
                        onContainsDragChanged: {
                            hk = hk || tiles.svc.hoverKey();
                            tiles.svc.hover(hk, containsDrag);
                        }
                        Component.onDestruction: if (hk) tiles.svc?.hover(hk, false)
                        anchors.fill: parent
                        onEntered: d => {
                            if (d.formats.indexOf(M.INTERNAL) >= 0 && (tiles.svc.dragIds.indexOf(tile.it.id) >= 0 || tiles.svc.dragIds.indexOf(tile.modelData.parentId) >= 0)) {
                                d.accepted = false;
                                return;
                            }
                            d.accept(Qt.CopyAction);
                        }
                                                onDropped: d => {
                            tiles.svc.handleDrop(d, tile.it.id);
                        }
                    }

                    MouseArea {
                        id: ma
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        preventStealing: true
                        cursorShape: drag.active ? Qt.ClosedHandCursor : Qt.PointingHandCursor
                        drag.target: proxy
                        drag.threshold: 6
                        onPressed: m => {
                            tiles.card?.hideTip();
                            if (m.button === Qt.LeftButton)
                                tile.grabToImage(r => proxy.Drag.imageSource = r.url);
                        }
                        onClicked: m => {
                            if (m.button === Qt.RightButton) {
                                const p = mapToItem(tiles.card, m.x, m.y);
                                tiles.card?.openMenu(tile.it.id, p.x, p.y);
                            } else if (m.modifiers & Qt.ShiftModifier)
                                tiles.svc.extendSelect(tile.it.id);
                            else
                                tiles.svc.toggleSelect(tile.it.id);
                        }
                        onDoubleClicked: m => {
                            if (m.button === Qt.LeftButton)
                                tiles.svc.open(tile.it.id);
                        }
                    }
                    HoverHandler {
                        id: hov
                        onHoveredChanged: {
                            if (hovered && !ma.drag.active)
                                tiles.card?.showTip(tile, tile.it);
                            else
                                tiles.card?.hideTip(tile);
                        }
                    }
                    // Drag source: a real Wayland drag (files and links as text/uri-list, text as text/plain).
                    Item {
                        id: proxy
                        width: tile.width
                        height: tile.height
                        Drag.active: ma.drag.active
                        Drag.dragType: Drag.Automatic
                        Drag.supportedActions: tiles.svc ? tiles.svc.dragActions(tile.it.id) : Qt.CopyAction
                        Drag.proposedAction: Qt.CopyAction
                        Drag.mimeData: tiles.svc ? tiles.svc.dragMime(tile.it.id) : ({})
                        Drag.hotSpot.x: width / 2
                        Drag.hotSpot.y: height / 2
                        Drag.onDragStarted: {
                            tiles.card?.hideTip();
                            tiles.svc.dragStarted(tile.it.id, tiles.mode);
                        }
                        Drag.onDragFinished: action => {
                            proxy.x = 0;
                            proxy.y = 0;
                            tiles.svc.dragFinished(action);
                        }
                    }

                    // Badges and hover buttons (above the MouseArea).
                    Rectangle {
                        visible: tile.pinned || tile.inPinned
                        x: well.x - 6
                        y: well.y - 6
                        width: 20
                        height: 20
                        radius: 10
                        color: tile.pinned ? Theme.primary : Theme.surfaceContainerHighest
                        DIcon {
                            anchors.centerIn: parent
                            name: "push_pin"
                            size: 13
                            filled: true
                            color: tile.pinned ? Theme.onPrimary : Theme.primary
                        }
                    }
                    Rectangle {
                        visible: tile.pile
                        anchors.right: well.right
                        anchors.bottom: well.bottom
                        anchors.margins: -4
                        width: Math.max(20, countText.implicitWidth + 10)
                        height: 20
                        radius: 10
                        color: Theme.primary
                        StyledText {
                            id: countText
                            anchors.centerIn: parent
                            text: tile.pile ? String(M.leaves(tile.it).length) : ""
                            font.pixelSize: Theme.fontSizeXSmall ?? 10
                            font.weight: Font.Bold
                            color: Theme.onPrimary
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: tiles.svc.toggleExpand(tile.it.id)
                        }
                    }
                    DActionButton {
                        visible: hov.hovered && !ma.drag.active
                        x: tile.width - width - 2
                        y: 2
                        buttonSize: 22
                        iconSize: 14
                        iconName: "close"
                        tooltipText: "Remove"
                        onClicked: tiles.svc.remove([tile.it.id])
                    }
                }
            }
        }
    }
}
