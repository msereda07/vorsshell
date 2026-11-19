import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services
import qs.Modals.FileBrowser
import "../Features.js" as Features
import "ShelfModel.js" as M

// Shelf (feature "shelf"): files, images, text, links and piles you stash and drag out again.
// Created by VorsDaemon. Views (popout tab, island tab, overlay card) reach it as global var "shelf" (this object).
// Items persist as metadata in plugin data "shelf.items"; dropped images, clipboard images and transient files
// (tmp/runtime/cache) are copied into the private store $XDG_DATA_HOME/vorsshell/shelf (0700).
// A thin layer-shell hot strip (HotStrip.qml) opens the island Shelf tab and/or the overlay card while dragging.
// IPC target "vors-shelf".
Scope {
    id: root
    property var pluginService: null
    property string pluginId: "vorsShell"

    readonly property string rev: "?r=" + (PluginService._componentRevisions["vorsShell"] || 0)
    readonly property var gv: PluginService.globalVars["vorsShell"] ?? ({})
    readonly property var bins: gv.bins ?? null
    property int cfgRev: 0
    function cfg(k, d) {
        cfgRev;
        const v = pluginService ? pluginService.loadPluginData(pluginId, "shelf." + k, d) : d;
        return v === undefined || v === null ? d : v;
    }
    readonly property bool active: { cfgRev; return Features.isEnabled(pluginService, "shelf", bins) }

    readonly property string home: Quickshell.env("HOME")
    readonly property string store: (Quickshell.env("XDG_DATA_HOME") || home + "/.local/share") + "/vorsshell/shelf"
    readonly property string thumbDir: (Quickshell.env("XDG_CACHE_HOME") || home + "/.cache") + "/vorsshell/shelf-thumbs"
    readonly property string tool: Qt.resolvedUrl("shelf-tool").toString().replace("file://", "")

    // ---- state ----
    property var items: []
    property var foreign: []          // stored entries this build cannot read; written back untouched
    property string loadState: "items"
    property bool ready: false
    property var selection: ({})      // id -> true
    property string anchorId: ""
    property var expanded: ({})       // pile id -> true
    property bool keepOpen: false     // session pin ("Keep open"): no auto-hide, no close after drag-out
    property var thumbs: ({})         // video path -> jpg ("" while pending/failed)
    property string note: ""          // last action result, shown in the card footer for a few seconds
    onNoteChanged: if (note) noteTimer.restart()
    Timer {
        id: noteTimer
        interval: 6000
        onTriggered: root.note = ""
    }
    property var kdeDevices: []       // [{id, name}] reachable KDE Connect devices
    readonly property int count: M.leafCount(items)
    readonly property var rows: M.rows(items, expanded)
    readonly property var selectedIds: Object.keys(selection)
    readonly property var protectedSet: M.protectedIds(items)
    readonly property string internalMime: M.INTERNAL

    // ---- settings ----
    readonly property string dropTarget: cfg("dropTarget", "island")
    readonly property bool stripOn: active && current && cfg("strip", true) === true
    readonly property string stripEdge: cfg("stripEdge", "top")
    readonly property real stripPosition: Math.max(0, Math.min(100, Number(cfg("stripPosition", 50)))) / 100
    readonly property int stripLength: Math.max(40, Number(cfg("stripLength", 320)))
    readonly property int stripThickness: Math.max(1, Math.min(12, Number(cfg("stripThickness", 2))))
    readonly property int dwellMs: Math.max(0, Number(cfg("dwell", 150)))

    // ---- presentation state ----
    property string overlayScreen: ""   // screen name showing the overlay card, "" = closed
    property bool uiByDrag: false       // opened by a drag over the strip (closes again if nothing lands)
    property bool dropLanded: false
    property int dragHover: 0           // shelf drop areas currently under a drag (all surfaces)
    property bool overlayHovered: false
    property bool menuOpen: false
    property int islandViews: 0         // island Shelf pages alive
    property bool stepAside: false      // island shrinks while one of its tiles is dragged out
    readonly property var island: gv.islandApi ?? null
    readonly property bool islandOk: !!island && island.active && island.available && island.hasShelf
    readonly property bool overlayOpen: overlayScreen !== ""

    function log(...a) { console.info("VorsShell shelf:", ...a) }
    function toast(msg) {
        note = msg;
        ToastService.showInfo("Shelf", msg);
    }
    function isOwned(p) { return String(p).startsWith(store + "/") }
    function featureOn(id) { cfgRev; return Features.isEnabled(pluginService, id, bins) }

    // ---- helper process ----
    function sh(args, cb, timeout) {
        Proc.runCommand(null, ["python3", "-I", tool].concat(args), (out, code) => {
            let j = null;
            try {
                j = JSON.parse(out);
            } catch (e) {
                log("helper", args[0], "bad output:", String(out).slice(0, 200));
            }
            if (j && j.error && !Array.isArray(j))
                log("helper", args[0] + ":", j.error);
            cb?.(j);
        }, 0, timeout || 120000, root);
    }
    function exec(argv) { Quickshell.execDetached(argv) }

    // ---- persistence ----
    function commit(next) {
        items = next;
        const all = M.idSet(next);
        const sel = {}, exp = {};
        Object.keys(selection).forEach(k => { if (all[k]) sel[k] = true });
        Object.keys(expanded).forEach(k => { if (all[k]) exp[k] = true });
        selection = sel;
        expanded = exp;
        if (anchorId && !all[anchorId])
            anchorId = "";
        if (ready)
            Qt.callLater(persist);
        Qt.callLater(refreshThumbs);
    }
    function persist() {
        if (current)
            pluginService?.savePluginData(pluginId, "shelf.items", M.serialize(items).concat(foreign));
    }
    function restore() {
        const started = Date.now();
        let raw = pluginService ? pluginService.loadPluginData(pluginId, "shelf.items", null) : null;
        const r = M.load(raw);
        if (r.state === "unreadable") {
            // Not a list at all: keep a copy instead of overwriting it, and sweep nothing this run.
            if (pluginService.loadPluginData(pluginId, "shelf.itemsCorrupt", null) === null)
                pluginService.savePluginData(pluginId, "shelf.itemsCorrupt", raw);
            log("stored list unreadable, backed up to shelf.itemsCorrupt");
        }
        // One-time migration of the old utilities shelf ([{kind: file|url|text, value}]).
        const legacy = pluginService ? pluginService.loadPluginData(pluginId, "utilities.shelf", []) : [];
        if (Array.isArray(legacy) && legacy.length) {
            legacy.forEach(x => {
                const it = x.kind === "file" ? M.makeFile(String(x.value)) : x.kind === "url" ? M.makeLink(x.value) : M.makeText(x.value);
                if (it)
                    r.items.push(it);
            });
        }
        foreign = r.foreign;
        loadState = r.state;
        sh(["restore", store, thumbDir].concat(M.filePaths(r.items)), stat => {
            if (!current)
                return;
            // A failed helper must not read as "every file is gone": keep the list as stored and sweep nothing.
            const statOk = !!stat && !stat.error;
            if (!statOk)
                log("could not check stored files; keeping the list as is");
            const keep = {};
            M.filePaths(r.items).forEach(p => keep[p] = [true, false]);
            const restored = M.sanitize(r.items, statOk ? stat : keep);
            ready = true;
            commit(restored.concat(items));   // anything added while restoring goes after
            if (Array.isArray(legacy) && legacy.length)
                pluginService.savePluginData(pluginId, "utilities.shelf", []);   // migrated (persisted above)
            log("restored", M.leafCount(restored), "items, state", r.state + (foreign.length ? ", " + foreign.length + " unreadable entries kept" : ""));
            // Only a fully read list may sweep unreferenced payloads: a partial one still points at its files, and a
            // backed-up unreadable one (shelf.itemsCorrupt) may too.
            const corrupt = pluginService.loadPluginData(pluginId, "shelf.itemsCorrupt", null);
            if (statOk && r.state === "items" && (corrupt === null || corrupt === undefined))
                sh(["sweep", store, String(started)].concat(M.filePaths(items).filter(isOwned)), gone => {
                    if (gone && gone.length)
                        log("swept", gone.length, "orphaned payloads");
                });
        });
    }

    // ---- thumbnails (videos; images load directly) ----
    function refreshThumbs() {
        if (!(bins?.ffmpeg ?? true))
            return;
        for (const l of M.allLeaves(items)) {
            if (!M.isVideo(l) || thumbs[l.path] !== undefined)
                continue;
            const p = l.path;
            thumbs = Object.assign({}, thumbs, { [p]: "" });
            sh(["thumb", thumbDir, p], r => {
                if (r?.thumb)
                    thumbs = Object.assign({}, thumbs, { [p]: M.fileUri(r.thumb) });
            }, 40000);
        }
    }
    function thumbFor(it) {
        if (!it || it.kind !== "file")
            return "";
        if (M.isImage(it))
            return M.fileUri(it.path);
        return M.isVideo(it) ? (thumbs[it.path] || "") : "";
    }

    // ---- adding ----
    function addItems(adds, targetId) {
        adds = (adds || []).filter(x => x);
        if (!adds.length)
            return false;
        if (!M.canAdd(count, M.leafCount(adds))) {
            discard(M.allLeaves(adds));
            toast("The shelf holds at most " + M.MAX_LEAVES + " items");
            return false;
        }
        const merged = targetId ? M.mergeInto(items, adds, targetId) : null;
        commit(merged || items.concat([adds.length === 1 ? adds[0] : M.makeBatch(adds)]));
        landed();
        return true;
    }
    // Files are referenced in place; transient ones are copied into the private store by the helper.
    function addPaths(paths, targetId, fallbackText) {
        paths = (paths || []).filter(p => p);
        if (!paths.length)
            return;
        sh(["import", store].concat(paths), res => {
            const ok = (Array.isArray(res) ? res : []).filter(x => x.ok);
            if (ok.length)
                addItems(ok.map(x => M.makeFile(x.path, x.isDir)), targetId);
            else if (fallbackText)
                addItems([M.makeText(fallbackText)], targetId);
            else
                toast("Nothing to add: file not found");
        });
    }
    function add(s, targetId) {
        const c = M.classify(s, home);
        if (!c)
            return "empty";
        if (c.kind === "file") {
            addPaths([c.path], targetId, s);
            return "adding file";
        }
        return addItems([c.kind === "link" ? M.makeLink(c.url) : M.makeText(c.text)], targetId) ? "added " + c.kind : "not added";
    }
    function addClipboard() {
        sh(["clip", store], r => {
            if (!r || r.error)
                return toast(r?.error ?? "Could not read the clipboard");
            if (r.kind === "image")
                addItems([M.makeFile(r.path, false, "Clipboard image")]);
            else if (r.kind === "files")
                addPaths(r.paths);
            else
                add(r.text);
        });
    }
    FileView {
        id: writer
        blockWrites: true
        blockLoading: true
        printErrors: false
    }
    function addImageBytes(bytes, mime, targetId) {
        const ext = { "image/jpeg": "jpg", "image/gif": "gif", "image/webp": "webp", "image/bmp": "bmp" }[mime] || "png";
        const p = store + "/" + M.uid() + "." + ext;
        writer.path = p;
        writer.setData(bytes);
        addItems([M.makeFile(p, false, "Image")], targetId);
    }
    // Drop from any shelf DropArea (strip, card, tile). targetId = tile to pile onto.
    function handleDrop(drop, targetId) {
        const formats = drop.formats || [];
        if (formats.indexOf(internalMime) >= 0) {
            internalDrop = true;
            if (targetId) {
                const moved = M.moveInto(items, drop.getDataAsString(internalMime).split(","), targetId);
                if (moved) {
                    commit(moved);
                    drop.accept(Qt.MoveAction);
                    return;
                }
            }
            drop.accepted = false;
            return;
        }
        const urls = (drop.urls || []).map(u => String(u));
        const files = urls.map(M.fileUrlToPath).filter(p => p);
        log("drop in" + (targetId ? " onto a tile" : "") + ":", files.length ? files.length + " file(s)" : urls.length ? urls.length + " url(s)" : formats.slice(0, 5).join(" "));
        const img = formats.find(f => /^image\/(png|jpeg|gif|webp|bmp)$/.test(f));
        if (files.length)
            addPaths(files, targetId);
        else if (img && drop.getDataAsArrayBuffer(img).byteLength > 0)
            addImageBytes(drop.getDataAsArrayBuffer(img), img, targetId);   // an image from a web page stays an image
        else if (urls.length)
            addItems(urls.map(M.makeLink), targetId);
        else if (drop.hasText) {
            const c = M.classify(drop.text, "");
            addItems([c && c.kind === "link" ? M.makeLink(c.url) : M.makeText(drop.text)], targetId);
        } else {
            drop.accepted = false;
            return;
        }
        drop.accept(Qt.CopyAction);   // never let the source move its file away: the shelf only references it
    }
    // Media files only (for the "Shelf or media tools" drop choice).
    function mediaDrop(urls) {
        const ps = (urls || []).map(u => M.fileUrlToPath(String(u)));
        if (!ps.length || ps.some(p => !p))
            return "";
        if (ps.every(M.isImagePath))
            return "image";
        return ps.length === 1 && M.isVideoPath(ps[0]) ? "video" : "";
    }
    function sendToMedia(urls) {
        const ps = urls.map(u => M.fileUrlToPath(String(u)));
        mediaRun(M.isVideoPath(ps[0]) ? "compressVideo" : "convertImages", ps);
        landed();
    }

    // ---- removing / pins / piles ----
    function discard(leaves) {
        const owned = leaves.filter(l => l.kind === "file" && isOwned(l.path)).map(l => l.path);
        if (owned.length)
            sh(["rm", store].concat(owned));
    }
    function remove(ids) {
        const set = {};
        ids.forEach(i => set[i] = true);
        const r = M.removeIds(items, set);
        if (!r.removed.length)
            return 0;
        commit(r.items);
        discard(r.removed);
        return r.removed.length;
    }
    // Everything, pinned items too.
    function clearAll() {
        return remove(items.map(i => i.id));
    }
    // Everything that is not pinned (and not inside a pinned pile): the UI's "Clear".
    function clearUnpinned() {
        const prot = protectedSet;
        const r = M.removeIds(items, (() => {
            const s = {};
            M.allLeaves(items).forEach(l => { if (!prot[l.id]) s[l.id] = true });
            return s;
        })());
        if (!r.removed.length)
            return 0;
        commit(r.items);
        discard(r.removed);
        return r.removed.length;
    }
    function togglePin(id) {
        const it = M.find(items, id);
        if (!it)
            return false;
        commit(M.setPinned(items, id, it.pinned !== true));
        return it.pinned !== true;
    }
    function toggleExpand(id) {
        const e = Object.assign({}, expanded);
        if (e[id]) {
            delete e[id];
            const it = M.find(items, id);
            const s = Object.assign({}, selection);
            if (it)
                M.ids(it).slice(1).forEach(x => delete s[x]);
            selection = s;
        } else
            e[id] = true;
        expanded = e;
    }
    function group(ids) {
        const g = M.group(items, ids.length ? ids : selectedIds);
        if (g)
            commit(g);
        return !!g;
    }
    function ungroup(id) {
        const g = M.ungroup(items, id);
        if (g)
            commit(g);
        return !!g;
    }

    // ---- selection ----
    function toggleSelect(id) {
        const s = Object.assign({}, selection);
        if (s[id])
            delete s[id];
        else
            s[id] = true;
        selection = s;
        anchorId = id;
    }
    function extendSelect(id) {
        const s = Object.assign({}, selection);
        M.rangeIds(rows.map(r => r.item.id), anchorId, id).forEach(x => s[x] = true);
        selection = s;
        anchorId = id;
    }
    function selectAll() {
        const s = {};
        rows.forEach(r => s[r.item.id] = true);
        selection = s;
    }
    function clearSelection() {
        selection = {};
        anchorId = "";
    }
    // What an action on a tile covers: the selection when the tile is part of it, else the tile.
    function scope(id) {
        return id && !selection[id] ? [id] : selectedIds.length ? selectedIds : id ? [id] : items.map(i => i.id);
    }
    function leavesOf(ids) {
        const seen = {}, out = [];
        ids.map(i => M.find(items, i)).filter(x => x).forEach(it => M.leaves(it).forEach(l => {
            if (!seen[l.id]) {
                seen[l.id] = true;
                out.push(l);
            }
        }));
        return out;
    }
    function filesOf(ids) { return leavesOf(ids).filter(l => l.kind === "file").map(l => l.path) }
    function parseIds(s) {
        const ids = String(s || "").split(/[,\s]+/).filter(x => x);
        return ids.length ? ids : scope("");
    }

    // ---- drag out ----
    property var dragIds: []
    property bool internalDrop: false
    property string dragMode: ""
    function dragTopIds(id) { return selection[id] ? selectedIds : [id] }
    function dragMime(id) { return M.dragMime(leavesOf(dragTopIds(id)), dragTopIds(id)) }
    // Retaining an item after use must offer copy only, so a destination cannot move the file away from the shelf.
    function dragActions(id) {
        const pinnedInside = leavesOf(dragTopIds(id)).some(l => protectedSet[l.id]) || dragTopIds(id).some(i => protectedSet[i]);
        return cfg("removeAfterDrop", true) && !pinnedInside ? (Qt.CopyAction | Qt.MoveAction) : Qt.CopyAction;
    }
    // Wayland hands a drag to the topmost surface under the pointer. DMS's full-screen click catchers (the expanded
    // island's dismiss layer, a popout's background) sit above every app window, so while a tile is dragged out they
    // must stop taking input or the drop lands on them instead of Telegram/Firefox/VS Code. The Bindings restore
    // DMS's own bindings when the drag ends.
    readonly property bool draggingOut: dragIds.length > 0
    property var dragPopouts: []
    Variants {
        model: Object.values(IslandHostRegistry.hosts).filter(h => !!h?.dismissWindow)
        Binding {
            required property var modelData
            target: modelData.dismissWindow
            property: "visible"
            value: false
            when: root.draggingOut
            restoreMode: Binding.RestoreBindingOrValue
        }
    }
    Variants {
        model: root.dragPopouts   // PopoutManager mutates its map in place, so it is snapshotted when a drag starts
        Binding {
            required property var modelData
            target: modelData
            property: "backgroundInteractive"
            value: false
            when: root.draggingOut
            restoreMode: Binding.RestoreBindingOrValue
        }
    }
    function dragStarted(id, mode) {
        const pops = Object.values(PopoutManager.currentPopoutsByScreen).filter(p => p && "backgroundInteractive" in p);
        if (pops.some(p => dragPopouts.indexOf(p) < 0))
            dragPopouts = pops.concat(dragPopouts.filter(p => pops.indexOf(p) < 0));   // only grows: dropping one would drop its Binding mid-restore
        dragIds = dragTopIds(id);
        dragMode = mode;
        internalDrop = false;
    }
    // A tile dragged out of the island makes the island step aside (shrink) to uncover the destination.
    Timer {
        id: stepGrace
        interval: 150
        onTriggered: {
            if (root.dragHover === 0 && root.dragIds.length && root.dragMode === "island" && !root.keepOpen)
                root.stepAside = true;
        }
    }
    function dragFinished(action) {
        const accepted = action !== Qt.IgnoreAction && !internalDrop && dragIds.length > 0;
        const mode = dragMode, ids = dragIds, aside = stepAside, pending = closePending;
        log("drag out from", mode, "of", ids.length, "item(s):", accepted ? "accepted (action " + action + ")" : internalDrop ? "internal" : "not accepted");
        dragIds = [];
        dragMode = "";
        internalDrop = false;
        closePending = false;
        // Deferred: the dragged tile is still running this handler and removal rebuilds the tiles.
        Qt.callLater(() => {
            if (accepted && cfg("removeAfterDrop", true))
                remove(leavesOf(ids).map(l => l.id).filter(i => !protectedSet[i]));   // pinned items stay
            stepAside = false;
            if (mode === "island" && aside)
                closeIsland();
            else if (pending || (accepted && cfg("closeAfterDrop", false) && !keepOpen))
                close(false);
        });
    }

    // ---- actions ----
    function open(id) {
        const it = M.find(items, id);
        if (!it)
            return "no such item";
        if (it.kind === "batch") {
            toggleExpand(id);
            return "toggled pile";
        }
        if (it.kind === "text") {
            copy([id]);
            return "copied text";
        }
        exec(["xdg-open", it.kind === "file" ? it.path : it.url]);
        return "ok";
    }
    function openWith(id) {
        const it = M.find(items, id);
        if (!it || it.kind !== "file")
            return "not a file";
        exec(["dms", "open", it.path, "--type", "file", "--mime", it.isDir ? "inode/directory" : M.mime(it.path)]);
        return "ok";
    }
    function reveal(ids) {
        const ps = filesOf(ids);
        if (!ps.length)
            return "no files";
        sh(["reveal"].concat(ps));
        return "ok";
    }
    function copy(ids) {
        const ls = leavesOf(ids);
        if (!ls.length)
            return "nothing to copy";
        const allFiles = ls.every(l => l.kind === "file");
        const m = M.dragMime(ls, []);
        if (allFiles)
            exec(["dms", "cl", "copy", "-t", "text/uri-list", m["text/uri-list"]]);
        else
            exec(["dms", "cl", "copy", m["text/plain"]]);
        note = "Copied " + ls.length + (ls.length === 1 ? " item" : " items");
        return allFiles ? "copied files" : "copied text";
    }
    function zip(ids, dest) {
        const ps = filesOf(ids);
        if (!ps.length)
            return "no files";
        note = "Creating ZIP…";
        sh(["zip", store, dest || ""].concat(ps), r => {
            if (r?.outputs?.length)
                addPaths(r.outputs);
            note = r?.error ? "ZIP failed: " + r.error : "Created " + (r?.outputs?.length || 0) + " ZIP" + ((r?.outputs?.length || 0) === 1 ? "" : "s");
            if (r?.error)
                toast(note);
        });
        return "zipping " + ps.length;
    }
    // Organize: copy or move files into a folder; moved items follow their files.
    function transfer(mode, ids, dest) {
        const ps = filesOf(ids);
        if (!ps.length || !dest)
            return "no files";
        sh(["xfer", mode, dest].concat(ps), r => {
            const map = {};
            (r?.done ?? []).forEach(d => map[d[0]] = d[1]);
            if (mode === "move" && Object.keys(map).length)
                commit(M.repath(items, map));
            note = (mode === "move" ? "Moved " : "Copied ") + Object.keys(map).length + " to " + M.base(dest) + (r?.error ? " (" + r.error + ")" : "");
            if (r?.error)
                toast(note);
        });
        return mode + " " + ps.length;
    }
    // Media tools of the tools group; outputs land beside the inputs and are added to the shelf when done.
    property var mediaPending: []
    function mediaRun(fn, paths) {
        if (!paths.length)
            return "no files";
        const tag = { compressVideo: ["compressed", "mp4"], makeGif: ["gif", "gif"], convertImages: ["converted", cfgTools("imgFormat", "png")], watermark: ["marked", ""] }[fn];
        if (tag)
            mediaPending = mediaPending.concat(paths.map(p => derive(p, tag[0], tag[1])));
        const args = { compressVideo: [paths.join("\n"), ""], makeGif: [paths.join("\n")], convertImages: [paths.join("\n"), "", ""], watermark: [paths.join("\n"), ""], extractText: [paths[0]] }[fn];
        exec(["dms", "ipc", "call", "vors-tools", fn].concat(args));
        note = "Sent to media tools";
        return "ok";
    }
    function cfgTools(k, d) { return pluginService ? (pluginService.loadPluginData(pluginId, "tools." + k, d) ?? d) : d }
    function derive(p, tag, ext) {   // same naming as ToolsDaemon.derive
        const i = p.lastIndexOf("."), s = i > p.lastIndexOf("/") ? i : p.length;
        return p.slice(0, s) + "-" + tag + "." + (ext || p.slice(s + 1));
    }
    readonly property string toolsBusy: gv.tools?.busy ?? ""
    onToolsBusyChanged: {
        if (toolsBusy || !mediaPending.length)
            return;
        const ps = mediaPending;
        mediaPending = [];
        sh(["restore", store, thumbDir].concat(ps), stat => {
            const ok = ps.filter(p => stat?.[p]?.[0]);
            if (ok.length)
                addItems(ok.map(p => M.makeFile(p)));
        });
    }
    function edit(id) {
        const it = M.find(items, id);
        const satty = gv.tools?.paths?.satty || "";
        if (!it || !M.isImage(it) || !satty)
            return "needs satty and an image";
        const out = store + "/" + M.uid() + "-" + M.base(it.path).replace(/\.[^.]*$/, "") + "-edited.png";
        Proc.runCommand(null, [satty, "--filename", it.path, "--output-filename", out, "--early-exit"], () => sh(["restore", store, thumbDir, out], s => {
            if (s?.[out]?.[0])
                addItems([M.makeFile(out)]);
        }), 0, -1, root);
        return "ok";
    }

    // ---- share ----
    function refreshDevices() {
        Proc.runCommand(null, ["kdeconnect-cli", "-a", "--id-name-only"], out => {
            kdeDevices = String(out).split("\n").map(l => l.trim()).filter(l => l).map(l => {
                const i = l.indexOf(" ");
                return { id: i > 0 ? l.slice(0, i) : l, name: i > 0 ? l.slice(i + 1) : l };
            });
        }, 0, 8000, root);   // a missing kdeconnect-cli just yields no devices
    }
    function shareTargets(ids) {
        const ls = leavesOf(ids);
        const t = [{ id: "copy", label: "Copy", icon: "content_copy" }];
        if (ls.length === 1 && ls[0].kind === "file")
            t.push({ id: "openwith", label: "Open with…", icon: "apps" });
        t.push({ id: "email", label: "Email", icon: "mail" });
        kdeDevices.forEach(d => t.push({ id: "kdeconnect:" + d.id, label: "Send to " + d.name, icon: "phonelink_ring" }));
        return t;
    }
    // argv list for a share target (copy/openwith run internally).
    function shareCommands(ids, target) {
        const ls = leavesOf(ids);
        if (!ls.length)
            return [];
        if (target === "email") {
            const files = ls.filter(l => l.kind === "file").reduce((a, l) => a.concat(["--attach", l.path]), []);
            const body = ls.filter(l => l.kind !== "file").map(l => l.kind === "link" ? l.url : l.text).join("\n\n");
            return [["xdg-email", "--subject", ls.length === 1 ? ls[0].title : "Shelf items"].concat(files, body ? ["--body", body] : [])];
        }
        if (target.startsWith("kdeconnect:")) {
            const dev = target.slice(11);
            return ls.map(l => ["kdeconnect-cli", "-d", dev].concat(l.kind === "text" ? ["--share-text", l.text] : ["--share", l.kind === "file" ? l.path : l.url]));
        }
        return [];
    }
    function share(ids, target) {
        if (target === "copy")
            return copy(ids);
        if (target === "openwith")
            return openWith(ids[0]);
        const cmds = shareCommands(ids, target);
        cmds.forEach(exec);
        if (cmds.length)
            note = "Shared " + cmds.length;
        return cmds.length ? "ok" : "unknown target: " + target;
    }

    // ---- folder picker (ZIP destination, move/copy to) ----
    FileBrowserModal {
        id: picker
        property var then: null
        folderMode: true
        browserTitle: "Choose a folder"
        onAccepted: paths => {
            const f = then;
            then = null;
            if (f && paths && paths.length)
                f(String(paths[0]).replace(/^file:\/\//, ""));
        }
        onRejected: then = null
    }
    function pickFolder(startDir, cb) {
        picker.then = cb;
        picker.startPath = startDir || home;
        picker.open();
    }
    readonly property bool pickerOpen: picker.visible

    // ---- open / close (overlay card, island tab) ----
    function focusedScreen() {
        const n = NiriService.currentOutput;
        return Quickshell.screens.some(s => s.name === n) ? n : (Quickshell.screens[0]?.name ?? "");
    }
    function openUi(screenName, byDrag) {
        if (!active)
            return false;
        let shown = false;
        if ((dropTarget === "island" || dropTarget === "both") && islandOk)
            shown = island.openHub("shelf");
        if (dropTarget === "overlay" || dropTarget === "both" || !shown)
            overlayScreen = screenName || focusedScreen();
        uiByDrag = byDrag;
        dropLanded = false;
        if (!byDrag)
            autoHide.restart();
        return true;
    }
    // Explicit close button: honours "clear when closed". Automatic hiding keeps the items.
    property bool closePending: false
    function close(userClose) {
        if (dragIds.length) {   // never tear down the drag source mid-drag; dragFinished closes afterwards
            closePending = true;
            return;
        }
        if (userClose && cfg("clearOnClose", false))
            clearUnpinned();
        overlayScreen = "";
        uiByDrag = false;
        keepOpen = false;
        closeIsland();
    }
    function closeIsland() {
        stepAside = false;
        if (islandViews > 0)
            exec(["dms", "ipc", "call", "island", "close"]);
    }
    function toggle() {
        if (overlayOpen || islandViews > 0) {
            close(false);
            return "closed";
        }
        openUi("", false);
        return "opened";
    }
    function landed() {
        dropLanded = true;
        if (overlayOpen)
            autoHide.restart();
    }
    // Drop areas report containsDrag here (keyed per area, also on destruction) so enter/leave can never drift.
    property var hovering: ({})
    property int hoverKeys: 0
    function hoverKey() { return "h" + (hoverKeys++) }
    function hover(k, on) {
        const h = Object.assign({}, hovering);
        if (on)
            h[k] = true;
        else
            delete h[k];
        hovering = h;
        const was = dragHover;
        dragHover = Object.keys(h).length;
        if (dragHover > 0) {
            leaveGrace.stop();
            stepGrace.stop();
        } else if (was > 0)
            dragIds.length ? stepGrace.restart() : leaveGrace.restart();
    }
    // A drag that wandered off without dropping retracts what it opened.
    Timer {
        id: leaveGrace
        interval: 700
        onTriggered: {
            if (root.uiByDrag && !root.dropLanded && root.dragHover === 0)
                root.close(false);
        }
    }
    Timer {
        id: autoHide
        interval: 5000
        onTriggered: {
            if (!root.overlayOpen || (root.uiByDrag && !root.dropLanded))
                return;
            if (root.keepOpen || root.overlayHovered || root.menuOpen || root.dragHover > 0 || root.pickerOpen || root.dragIds.length)
                restart();
            else
                root.overlayScreen = "";
        }
    }
    onOverlayHoveredChanged: if (overlayOpen && !overlayHovered) autoHide.restart()
    onOverlayOpenChanged: if (!overlayOpen) overlayHovered = false
    // Apps whose drags never open the drop zone (the focused window is the drag source on Wayland).
    function excludedNow() {
        const ex = String(cfg("exclusions", "")).split(/[,\s]+/).map(x => x.trim().toLowerCase()).filter(x => x);
        if (!ex.length)
            return false;
        const w = (NiriService.windows || []).find(w => w.is_focused);
        return !!w && ex.indexOf(String(w.app_id || "").toLowerCase()) >= 0;
    }

    // ---- captures (tools group screenshot flow calls this when shelf.addCaptures is on) ----
    function addCapture(path) {
        if (active && cfg("addCaptures", false) && path)
            addPaths([path]);
    }

    // ---- lifecycle ----
    property var strips: null
    function syncStrips() {
        if (stripOn && !strips) {
            const c = Qt.createComponent(Qt.resolvedUrl("HotStrip.qml") + rev);
            strips = c.status === Component.Ready ? c.createObject(root, { svc: root }) : null;
            if (!strips)
                console.warn("VorsShell shelf: hot strip failed:", c.errorString());
        } else if (!stripOn && strips) {
            strips.destroy();
            strips = null;
        }
    }
    onStripOnChanged: Qt.callLater(syncStrips)
    onActiveChanged: if (!active) close(false)
    // Newest instance wins: a plugin reload can create and destroy the daemon several times; only the current
    // instance persists, sweeps or shows the strip, so a dying one can never write an older list back.
    property int gen: -1
    readonly property bool current: gen >= 0 && gv.shelfGen === gen
    Component.onCompleted: {
        gen = (gv.shelfGen || 0) + 1;
        PluginService.setGlobalVar("vorsShell", "shelfGen", gen);
        PluginService.setGlobalVar("vorsShell", "shelf", root);
        restore();
        syncStrips();
        refreshDevices();
    }
    Component.onDestruction: {
        if (PluginService.getGlobalVar("vorsShell", "shelf", null) === root)
            PluginService.setGlobalVar("vorsShell", "shelf", null);
    }
    Connections {
        target: root.pluginService
        function onPluginDataChanged(id) {
            if (id === "vorsShell")
                root.cfgRev++;
        }
    }

    // ---- IPC ----
    function itemJson(it) {
        const o = { id: it.id, kind: it.kind, title: it.title };
        if (it.kind === "file") {
            o.path = it.path;
            o.owned = isOwned(it.path);
            if (it.isDir)
                o.dir = true;
        }
        if (it.kind === "text")
            o.text = M.tooltip(it);
        if (it.kind === "link")
            o.url = it.url;
        if (it.pinned)
            o.pinned = true;
        if (it.kind === "batch")
            o.children = it.children.map(itemJson);
        return o;
    }
    function statusJson() {
        return JSON.stringify({
            active: active,
            ready: ready,
            loadState: loadState,
            unreadableKept: foreign.length,
            count: count,
            top: items.length,
            pinned: Object.keys(protectedSet).length,
            selected: selectedIds.length,
            keepOpen: keepOpen,
            overlay: overlayScreen,
            islandShelfOpen: islandViews > 0,
            islandAvailable: islandOk,
            dropTarget: dropTarget,
            strip: stripOn ? { edge: stripEdge, position: stripPosition, length: stripLength, thickness: stripThickness } : null,
            store: store
        });
    }
    IpcHandler {
        target: "vors-shelf"

        // Open or close the shelf (island tab / overlay card per shelf.dropTarget).
        function toggle(): string { return root.active ? root.toggle() : "shelf feature disabled" }
        function show(): string { return root.openUi("", false) ? "ok" : "shelf feature disabled" }
        function hide(): string { root.close(false); return "ok" }
        // Close button semantics (clears unpinned items when shelf.clearOnClose is on).
        function closeShelf(): string { root.close(true); return "ok" }
        // Add a path (file:// or absolute), a URL or text.
        function add(pathOrText: string): string { return root.active ? root.add(pathOrText, "") : "shelf feature disabled" }
        function addClipboard(): string { root.addClipboard(); return "ok" }
        function clear(): string { return "removed " + root.clearAll() }
        function clearUnpinned(): string { return "removed " + root.clearUnpinned() }
        function pin(id: string): string { return M.find(root.items, id) ? (root.togglePin(id) ? "pinned" : "unpinned") : "no such item" }
        function remove(id: string): string { return "removed " + root.remove(root.parseIds(id)) }
        function open(id: string): string { return root.open(id) }
        function openWith(id: string): string { return root.openWith(id) }
        function reveal(id: string): string { return root.reveal(root.parseIds(id)) }
        // ids: comma separated; empty = selection, else everything.
        function copy(ids: string): string { return root.copy(root.parseIds(ids)) }
        function zip(ids: string, dest: string): string { return root.zip(root.parseIds(ids), dest) }
        function moveTo(ids: string, folder: string): string { return root.transfer("move", root.parseIds(ids), folder) }
        function copyTo(ids: string, folder: string): string { return root.transfer("copy", root.parseIds(ids), folder) }
        function group(ids: string): string { return root.group(root.parseIds(ids)) ? "ok" : "need two or more top-level items" }
        function ungroup(id: string): string { return root.ungroup(id) ? "ok" : "not a top-level pile" }
        // target: copy | openwith | email | kdeconnect:<deviceId>  (see shareTargets)
        function share(id: string, target: string): string { return root.share(root.parseIds(id), target) }
        function shareTargets(id: string): string { return JSON.stringify(root.shareTargets(root.parseIds(id))) }
        // The commands share would run, without running them.
        function shareDry(id: string, target: string): string { return JSON.stringify(root.shareCommands(root.parseIds(id), target)) }
        function selectAll(): string { root.selectAll(); return String(root.selectedIds.length) }
        function clearSelection(): string { root.clearSelection(); return "ok" }
        function keepOpen(): string { root.keepOpen = !root.keepOpen; return root.keepOpen ? "on" : "off" }
        function list(): string { return JSON.stringify(root.items.map(root.itemJson)) }
        function status(): string { return root.statusJson() }
    }
}
