import QtQuick
import Quickshell
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import "ShelfModel.js" as M

// Shelf card used by every host: mode "tab" (VorsShell popout), "overlay" (hot strip card), "island" (island tab).
// Header (count / selection, add clipboard, select all, group, keep open, close), tiles (ShelfTiles.qml, loaded with the
// plugin revision), status line, footer actions on the selection (or everything), in-card menus and a hover tooltip.
// The whole card is a drop target; while media files are dragged over it, it offers "Shelf" or "Media tools".
Item {
    id: card
    property var svc: null
    property string mode: "tab"
    readonly property bool overlay: mode === "overlay"
    readonly property real pad: overlay ? Theme.spacingM : 0
    readonly property string rev: "?r=" + (PluginService._componentRevisions["vorsShell"] || 0)
    readonly property int nSel: svc ? svc.selectedIds.length : 0
    readonly property var scopeIds: svc ? svc.scope("") : []
    readonly property var scopeFiles: svc ? svc.filesOf(scopeIds) : []

    implicitWidth: overlay ? 468 : 440
    implicitHeight: Math.max(col.implicitHeight + 2 * pad, menu.visible ? menu.height + 2 * Theme.spacingS : 0)

    // ---- whole-card drop target (below the tiles, which take drops for piling) ----
    property var dragUrls: []
    readonly property string mediaKind: svc && svc.cfg("mediaChoice", true) ? svc.mediaDrop(dragUrls) : ""
    readonly property bool mediaOffer: mediaKind !== "" && (cardDrop.containsDrag || shelfZone.containsDrag || mediaZone.containsDrag)
                                       && svc.featureOn(mediaKind === "video" ? "compressVideo" : "imageConvert")
    DropArea {
        id: cardDrop
        property string hk: ""
        onContainsDragChanged: {
            hk = hk || card.svc.hoverKey();
            card.svc.hover(hk, containsDrag);
        }
        Component.onDestruction: if (hk) card.svc?.hover(hk, false)
        anchors.fill: parent
        onEntered: d => {
            card.dragUrls = d.formats.indexOf(M.INTERNAL) >= 0 ? [] : (d.urls || []);
            d.accept(Qt.CopyAction);
        }
                onDropped: d => {
            card.svc.handleDrop(d, "");
        }
    }

    Rectangle {
        anchors.fill: parent
        visible: card.overlay
        radius: Theme.cornerRadiusL ?? Theme.cornerRadius
        color: Theme.surfaceContainer
        border.color: cardDrop.containsDrag ? Theme.primary : Theme.outlineVariant
        border.width: 1
    }
    HoverHandler {
        onHoveredChanged: if (card.overlay && card.svc) card.svc.overlayHovered = hovered
    }

    Column {
        id: col
        x: card.pad
        y: card.pad
        width: card.width - 2 * card.pad
        spacing: Theme.spacingS

        // ---- header ----
        Item {
            width: parent.width
            height: 30
            Row {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.spacingXS
                DIcon {
                    anchors.verticalCenter: parent.verticalCenter
                    name: "inventory_2"
                    size: Theme.iconSizeSmall
                    color: Theme.primary
                    filled: true
                }
                StyledText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: card.nSel ? card.nSel + " selected" : "Shelf" + (card.svc?.count ? "  ·  " + card.svc.count : "")
                    font.pixelSize: Theme.fontSizeMedium
                    font.weight: Theme.fontWeightMedium
                    color: Theme.surfaceText
                }
            }
            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2
                DActionButton {
                    iconName: "content_paste_go"
                    tooltipText: "Add clipboard"
                    onClicked: card.svc.addClipboard()
                }
                DActionButton {
                    visible: (card.svc?.rows.length ?? 0) > 0
                    iconName: card.nSel ? "deselect" : "select_all"
                    tooltipText: card.nSel ? "Clear selection" : "Select all"
                    onClicked: card.nSel ? card.svc.clearSelection() : card.svc.selectAll()
                }
                DActionButton {
                    visible: card.nSel >= 2 && card.svc.selectedIds.every(i => card.svc.items.some(t => t.id === i))
                    iconName: "stacks"
                    tooltipText: "Group into a pile"
                    onClicked: card.svc.group([])
                }
                DActionButton {
                    visible: card.mode !== "tab"
                    iconName: "push_pin"
                    iconFilled: card.svc?.keepOpen ?? false
                    iconColor: card.svc?.keepOpen ? Theme.primary : Theme.surfaceVariantText
                    tooltipText: card.svc?.keepOpen ? "Allow closing after use" : "Keep open"
                    onClicked: card.svc.keepOpen = !card.svc.keepOpen
                }
                DActionButton {
                    visible: card.overlay
                    iconName: "close"
                    tooltipText: card.svc?.cfg("clearOnClose", false) ? "Close and clear" : "Close"
                    onClicked: card.svc.close(true)
                }
            }
        }

        // ---- tiles ----
        Loader {
            id: tilesLoader
            width: parent.width
            height: item ? item.implicitHeight : 92
            Component.onCompleted: setSource(Qt.resolvedUrl("ShelfTiles.qml") + card.rev, { svc: Qt.binding(() => card.svc), card: card, mode: card.mode })
        }

        // ---- status / hint ----
        StyledText {
            width: parent.width
            elide: Text.ElideRight
            text: card.svc?.note || (card.svc?.count ? "Click to select · drag out to use · right-click for more" : "Drop here, or add the clipboard")
            font.pixelSize: Theme.fontSizeSmall
            color: Theme.surfaceVariantText
        }

        // ---- footer actions (selection, or everything) ----
        Row {
            visible: (card.svc?.count ?? 0) > 0
            spacing: 2
            DActionButton {
                id: shareBtn
                iconName: "share"
                tooltipText: "Share"
                onClicked: {
                    const p = shareBtn.mapToItem(card, shareBtn.width / 2, 0);
                    card.openShare(card.scopeIds, p.x, p.y);
                }
            }
            DActionButton {
                iconName: "content_copy"
                tooltipText: "Copy"
                onClicked: card.svc.copy(card.scopeIds)
            }
            DActionButton {
                visible: card.scopeFiles.length > 0
                iconName: "folder_zip"
                tooltipText: "Create ZIP…"
                onClicked: card.zipTo(card.scopeIds)
            }
            DActionButton {
                visible: card.scopeFiles.length > 0
                iconName: "drive_file_move"
                tooltipText: "Move to folder…"
                onClicked: card.transferTo("move", card.scopeIds)
            }
            DActionButton {
                visible: card.scopeFiles.length > 0
                iconName: "folder_open"
                tooltipText: "Show in file manager"
                onClicked: card.svc.reveal(card.scopeIds)
            }
            DActionButton {
                id: mediaBtn
                visible: card.mediaItems(card.scopeIds).length > 0
                iconName: "auto_fix_high"
                tooltipText: "Media tools"
                onClicked: {
                    const p = mediaBtn.mapToItem(card, mediaBtn.width / 2, 0);
                    card.showMenu(card.mediaItems(card.scopeIds), p.x, p.y);
                }
            }
            DActionButton {
                iconName: card.nSel ? "delete" : "delete_sweep"
                iconColor: Theme.error
                tooltipText: card.nSel ? "Remove selected" : "Clear (pinned items stay)"
                onClicked: card.nSel ? card.svc.remove(card.svc.selectedIds) : card.svc.clearUnpinned()
            }
        }
    }

    // ---- "Shelf or media tools" choice while dragging only images or a video ----
    Row {
        anchors.fill: parent
        anchors.margins: card.pad + Theme.spacingS
        visible: card.mediaOffer
        spacing: Theme.spacingS
        z: 5
        Repeater {
            model: [{ id: "shelf", icon: "inventory_2", label: "Keep on the shelf" }, { id: "media", icon: "auto_fix_high", label: card.mediaKind === "video" ? "Compress video" : "Convert images" }]
            Rectangle {
                required property var modelData
                readonly property DropArea zone: modelData.id === "shelf" ? shelfZone : mediaZone
                width: (parent.width - Theme.spacingS) / 2
                height: parent.height
                radius: Theme.cornerRadius
                color: zone.containsDrag ? Theme.primaryContainer : Theme.surfaceContainerHigh
                border.color: zone.containsDrag ? Theme.primary : Theme.outlineVariant
                Column {
                    anchors.centerIn: parent
                    spacing: Theme.spacingXS
                    DIcon {
                        anchors.horizontalCenter: parent.horizontalCenter
                        name: modelData.icon
                        size: Theme.iconSize
                        color: Theme.primary
                    }
                    StyledText {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: modelData.label
                        color: Theme.surfaceText
                    }
                }
            }
        }
    }
    DropArea {
        id: shelfZone
        property string hk: ""
        onContainsDragChanged: {
            hk = hk || card.svc.hoverKey();
            card.svc.hover(hk, containsDrag);
        }
        Component.onDestruction: if (hk) card.svc?.hover(hk, false)
        z: 6
        enabled: card.mediaOffer
        x: card.pad + Theme.spacingS
        y: card.pad + Theme.spacingS
        width: (card.width - 2 * (card.pad + Theme.spacingS) - Theme.spacingS) / 2
        height: card.height - 2 * (card.pad + Theme.spacingS)
        onEntered: d => {
            d.accept(Qt.CopyAction);
        }
                onDropped: d => {
            card.dragUrls = [];
            card.svc.handleDrop(d, "");
        }
    }
    DropArea {
        id: mediaZone
        property string hk: ""
        onContainsDragChanged: {
            hk = hk || card.svc.hoverKey();
            card.svc.hover(hk, containsDrag);
        }
        Component.onDestruction: if (hk) card.svc?.hover(hk, false)
        z: 6
        enabled: card.mediaOffer
        x: shelfZone.x + shelfZone.width + Theme.spacingS
        y: shelfZone.y
        width: shelfZone.width
        height: shelfZone.height
        onEntered: d => {
            d.accept(Qt.CopyAction);
        }
                onDropped: d => {
            const urls = (d.urls || []).map(String);
            card.dragUrls = [];
            d.accept(Qt.CopyAction);
            card.svc.sendToMedia(urls);
        }
    }

    // ---- menus ----
    function mediaItems(ids) {
        if (!svc)
            return [];
        const files = svc.leavesOf(ids).filter(l => l.kind === "file" && !l.isDir);
        const ps = files.map(l => l.path);
        const imgs = files.filter(M.isImage), vids = files.filter(M.isVideo);
        const out = [];
        if (vids.length === files.length && vids.length && svc.featureOn("compressVideo"))
            out.push({ icon: "movie", label: "Compress video", run: () => svc.mediaRun("compressVideo", ps) });
        if (vids.length === files.length && vids.length && svc.featureOn("makeGif"))
            out.push({ icon: "gif_box", label: "Make GIF", run: () => svc.mediaRun("makeGif", ps) });
        if (imgs.length === files.length && imgs.length && svc.featureOn("imageConvert"))
            out.push({ icon: "image", label: "Convert images", run: () => svc.mediaRun("convertImages", ps) });
        if (imgs.length === files.length && imgs.length && svc.featureOn("watermark"))
            out.push({ icon: "branding_watermark", label: "Watermark", run: () => svc.mediaRun("watermark", ps) });
        if (imgs.length === 1 && files.length === 1 && svc.featureOn("extractText"))
            out.push({ icon: "document_scanner", label: "Extract text", run: () => svc.mediaRun("extractText", ps) });
        return out;
    }
    function zipTo(ids) {
        const ps = svc.filesOf(ids);
        svc.pickFolder(ps[0] && !svc.isOwned(ps[0]) ? ps[0].slice(0, ps[0].lastIndexOf("/")) : "", dest => svc.zip(ids, dest));
    }
    function transferTo(kind, ids) {
        svc.pickFolder("", dest => svc.transfer(kind, ids, dest));
    }
    function tileMenu(id) {
        const it = M.find(svc.items, id);
        if (!it)
            return [];
        const ids = svc.scope(id);
        const many = ids.length > 1;
        const ls = svc.leavesOf(ids);
        const files = ls.filter(l => l.kind === "file");
        const top = svc.items.some(t => t.id === id);
        const m = [];
        if (!many)
            m.push({ icon: "push_pin", label: it.pinned ? "Unpin" : "Pin", run: () => svc.togglePin(id) });
        if (!many && it.kind === "batch")
            m.push({ icon: svc.expanded[id] ? "unfold_less" : "unfold_more", label: svc.expanded[id] ? "Collapse pile" : "Expand pile", run: () => svc.toggleExpand(id) });
        if (!many && it.kind !== "batch")
            m.push({ icon: "open_in_new", label: it.kind === "text" ? "Copy text" : "Open", run: () => svc.open(id) });
        if (!many && it.kind === "file")
            m.push({ icon: "apps", label: "Open with…", run: () => svc.openWith(id) });
        if (!many && M.isImage(it) && svc.gv.tools?.paths?.satty)
            m.push({ icon: "edit", label: "Edit image", run: () => svc.edit(id) });
        m.push({ icon: "content_copy", label: many ? "Copy " + ls.length + " items" : "Copy", run: () => svc.copy(ids) });
        m.push({ icon: "share", label: "Share…", share: ids });
        if (files.length) {
            m.push({ icon: "folder_open", label: "Show in file manager", run: () => svc.reveal(ids) });
            m.push({ icon: "folder_zip", label: "Create ZIP…", run: () => zipTo(ids) });
            m.push({ icon: "drive_file_move", label: "Move to folder…", run: () => transferTo("move", ids) });
            m.push({ icon: "file_copy", label: "Copy to folder…", run: () => transferTo("copy", ids) });
        }
        const media = mediaItems(ids);
        if (media.length)
            m.push({ icon: "auto_fix_high", label: "Media tools…", sub: media });
        if (many && ids.every(i => svc.items.some(t => t.id === i)))
            m.push({ icon: "stacks", label: "Group into a pile", run: () => svc.group(ids) });
        if (!many && top && it.kind === "batch")
            m.push({ icon: "stack_off", label: "Ungroup", run: () => svc.ungroup(id) });
        m.push({ icon: "delete", label: many ? "Remove " + ids.length : "Remove", danger: true, run: () => svc.remove(ids) });
        return m;
    }
    function openMenu(id, x, y) {
        if (!svc.selection[id])
            svc.anchorId = id;
        showMenu(tileMenu(id), x, y);
    }
    function openShare(ids, x, y) {
        svc.refreshDevices();
        showMenu(svc.shareTargets(ids).map(t => ({ icon: t.icon, label: t.label, run: () => svc.share(ids, t.id) })), x, y);
    }
    function showMenu(model, x, y) {
        hideTip();
        menu.model = model;
        menu.ax = x;
        menu.ay = y;
        menu.visible = model.length > 0;
    }
    function closeMenu() { menu.visible = false }
    onVisibleChanged: if (!visible) closeMenu()

    MouseArea {
        anchors.fill: parent
        visible: menu.visible
        z: 19
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: card.closeMenu()
    }
    Rectangle {
        id: menu
        property var model: []
        property real ax: 0
        property real ay: 0
        visible: false
        z: 20
        width: 220
        height: menuCol.implicitHeight + 2 * Theme.spacingXS
        x: Math.max(Theme.spacingXS, Math.min(card.width - width - Theme.spacingXS, ax))
        y: Math.max(Theme.spacingXS, Math.min(card.height - height - Theme.spacingXS, ay))
        radius: Theme.cornerRadius
        color: Theme.surfaceContainerHigh
        border.color: Theme.outlineVariant
        onVisibleChanged: if (card.svc) card.svc.menuOpen = visible
        Column {
            id: menuCol
            x: Theme.spacingXS
            y: Theme.spacingXS
            width: parent.width - 2 * Theme.spacingXS
            Repeater {
                model: menu.model
                Rectangle {
                    id: row
                    required property var modelData
                    width: menuCol.width
                    height: 30
                    radius: Theme.cornerRadiusS
                    color: rowMa.containsMouse ? Theme.withAlpha(Theme.surfaceText, 0.08) : "transparent"
                    DIcon {
                        x: Theme.spacingS
                        anchors.verticalCenter: parent.verticalCenter
                        name: row.modelData.icon
                        size: 16
                        color: row.modelData.danger ? Theme.error : Theme.surfaceVariantText
                    }
                    StyledText {
                        x: Theme.spacingS + 24
                        width: parent.width - x - Theme.spacingS
                        anchors.verticalCenter: parent.verticalCenter
                        elide: Text.ElideRight
                        text: row.modelData.label + (row.modelData.sub || row.modelData.share ? "  ›" : "")
                        font.pixelSize: Theme.fontSizeSmall
                        color: row.modelData.danger ? Theme.error : Theme.surfaceText
                    }
                    MouseArea {
                        id: rowMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            const d = row.modelData;
                            if (d.share)
                                return card.openShare(d.share, menu.x, menu.y);
                            if (d.sub)
                                return card.showMenu(d.sub, menu.x, menu.y);
                            card.closeMenu();
                            d.run();
                        }
                    }
                }
            }
        }
    }

    // ---- hover tooltip (full text / URL, file kind and folder, pile breakdown, larger image preview) ----
    property Item tipTile: null
    property var tipItem: null
    function showTip(tile, it) {
        if (menu.visible)
            return;
        tipTile = tile;
        tipItem = it;
        tipTimer.restart();
    }
    function hideTip(tile) {
        if (tile && tile !== tipTile)
            return;
        tipTimer.stop();
        tip.visible = false;
        tipTile = null;
    }
    Timer {
        id: tipTimer
        interval: 550
        onTriggered: {
            if (!card.tipTile || !card.tipItem)
                return;
            const face = card.tipItem.kind === "batch" ? M.leaves(card.tipItem)[0] : card.tipItem;
            tip.preview = card.tipItem.kind === "batch" ? "" : card.svc.thumbFor(face);
            tip.text = M.tooltip(card.tipItem, !(card.tipItem.kind === "file" && card.svc.isOwned(card.tipItem.path)));
            const p = card.tipTile.mapToItem(card, 0, card.tipTile.height + 4);
            tip.ax = p.x;
            tip.ay = p.y + tip.height > card.height ? p.y - card.tipTile.height - tip.height - 8 : p.y;
            tip.visible = true;
        }
    }
    Rectangle {
        id: tip
        property string text: ""
        property string preview: ""
        property real ax: 0
        property real ay: 0
        visible: false
        z: 15
        width: Math.min(card.width - 2 * Theme.spacingXS, Math.max(preview ? 236 : 0, tipText.implicitWidth + 2 * Theme.spacingS))
        height: tipCol.implicitHeight + 2 * Theme.spacingS
        x: Math.max(Theme.spacingXS, Math.min(card.width - width - Theme.spacingXS, ax))
        y: Math.max(0, ay)
        radius: Theme.cornerRadiusS
        color: Theme.surfaceContainerHighest
        border.color: Theme.outlineVariant
        Column {
            id: tipCol
            x: Theme.spacingS
            y: Theme.spacingS
            width: parent.width - 2 * Theme.spacingS
            spacing: Theme.spacingXS
            Image {
                visible: tip.preview !== "" && status === Image.Ready
                width: parent.width
                height: visible ? Math.min(150, width * (implicitHeight / Math.max(1, implicitWidth))) : 0
                source: tip.visible ? tip.preview : ""
                sourceSize.width: 440
                fillMode: Image.PreserveAspectFit
                asynchronous: true
            }
            StyledText {
                id: tipText
                width: Math.min(implicitWidth, card.width - 4 * Theme.spacingS)
                text: tip.text
                wrapMode: Text.Wrap
                maximumLineCount: 12
                elide: Text.ElideRight
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.surfaceText
            }
        }
    }
}
