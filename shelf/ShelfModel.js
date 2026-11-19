.pragma library
// Pure shelf model (no QML types): item tree, batches, pins, selection rows, lossy persistence, tooltips, drag data.
// Item: { id, kind: "file"|"text"|"link"|"batch", title, path?, text?, url?, children?, pinned?, isDir? (runtime) }
// Test: node shelf/test_model.js

var MAX_LEAVES = 200, MAX_TEXT = 200000, MAX_DEPTH = 4, TIP_CAP = 500
var INTERNAL = "application/x-vorsshell-shelf"
var KINDS = ["file", "text", "link", "batch"]
var IMAGE = ["png", "jpg", "jpeg", "gif", "webp", "bmp", "svg", "tif", "tiff", "avif", "ico", "jxl"]
var VIDEO = ["mp4", "mkv", "mov", "webm", "avi", "m4v", "ogv", "mpg", "mpeg", "ts", "m2ts", "wmv", "flv", "3gp"]
var AUDIO = ["mp3", "flac", "ogg", "oga", "opus", "wav", "m4a", "aac", "wma"]
var ARCHIVE = ["zip", "tar", "gz", "tgz", "xz", "bz2", "zst", "7z", "rar"]
var DOC = ["pdf", "txt", "md", "doc", "docx", "odt", "rtf", "csv", "xls", "xlsx", "ods", "ppt", "pptx", "odp", "json", "html"]
var MIME = { png: "image/png", jpg: "image/jpeg", jpeg: "image/jpeg", gif: "image/gif", webp: "image/webp", bmp: "image/bmp",
    svg: "image/svg+xml", tif: "image/tiff", tiff: "image/tiff", avif: "image/avif", mp4: "video/mp4", mkv: "video/x-matroska",
    mov: "video/quicktime", webm: "video/webm", avi: "video/x-msvideo", mp3: "audio/mpeg", flac: "audio/flac", ogg: "audio/ogg",
    wav: "audio/x-wav", pdf: "application/pdf", zip: "application/zip", txt: "text/plain", md: "text/markdown",
    html: "text/html", json: "application/json", csv: "text/csv" }

var seq = 0
function uid() { return Date.now().toString(36) + (seq++ % 1296).toString(36) + Math.random().toString(36).slice(2, 7) }
function base(p) { var s = String(p).replace(/\/+$/, ""); return s.split("/").pop() || s }
function ext(p) { var b = base(p), i = b.lastIndexOf("."); return i > 0 ? b.slice(i + 1).toLowerCase() : "" }
function isImagePath(p) { return IMAGE.indexOf(ext(p)) >= 0 }
function isVideoPath(p) { return VIDEO.indexOf(ext(p)) >= 0 }
function isImage(it) { return !!it && it.kind === "file" && !it.isDir && isImagePath(it.path) }
function isVideo(it) { return !!it && it.kind === "file" && !it.isDir && isVideoPath(it.path) }
function mime(p) { return MIME[ext(p)] || "application/octet-stream" }

// Material icon for a leaf.
function icon(it) {
    if (!it) return "draft"
    if (it.kind === "text") return "notes"
    if (it.kind === "link") return "link"
    if (it.kind === "batch") return "stacks"
    if (it.isDir) return "folder"
    var e = ext(it.path)
    if (IMAGE.indexOf(e) >= 0) return "image"
    if (VIDEO.indexOf(e) >= 0) return "movie"
    if (AUDIO.indexOf(e) >= 0) return "audio_file"
    if (ARCHIVE.indexOf(e) >= 0) return "folder_zip"
    if (e === "pdf") return "picture_as_pdf"
    if (DOC.indexOf(e) >= 0) return "description"
    return "draft"
}
function kindLabel(it) {
    if (it.isDir) return "Folder"
    var e = ext(it.path)
    if (!e) return "File"
    if (IMAGE.indexOf(e) >= 0) return e.toUpperCase() + " image"
    if (VIDEO.indexOf(e) >= 0) return e.toUpperCase() + " video"
    if (AUDIO.indexOf(e) >= 0) return e.toUpperCase() + " audio"
    if (ARCHIVE.indexOf(e) >= 0) return e.toUpperCase() + " archive"
    if (e === "pdf") return "PDF document"
    return e.toUpperCase() + " file"
}

// ---- constructors ----
function textTitle(s) {
    var t = String(s).trim(), line = t.split(/\r?\n/).filter(function (l) { return l.trim() })[0] || t
    return line.trim().slice(0, 48)
}
function linkTitle(u) { var m = /^[a-z][a-z0-9+.-]*:\/\/([^/?#]+)/i.exec(u); return m ? m[1] : String(u).slice(0, 48) }
function makeFile(path, isDir, title) { return { id: uid(), kind: "file", title: title || base(path), path: path, isDir: !!isDir } }
function makeText(s) {
    var t = String(s === undefined || s === null ? "" : s).slice(0, MAX_TEXT)
    return t.trim() ? { id: uid(), kind: "text", title: textTitle(t), text: t } : null
}
function validLink(u) { return /^[a-z][a-z0-9+.-]*:\S+$/i.test(u) && !/^file:/i.test(u) }
function makeLink(u) { u = String(u).trim(); return validLink(u) ? { id: uid(), kind: "link", title: linkTitle(u), url: u } : null }
function makeBatch(children, id, pinned) {
    var total = leafCount(children)
    var b = { id: id || uid(), kind: "batch", title: children.length ? children[0].title + " +" + Math.max(0, total - 1) : "", children: children }
    if (pinned) b.pinned = true
    return b
}

// file:// URL -> path (null for remote hosts).
function fileUrlToPath(u) {
    var m = /^file:\/\/([^/]*)(\/.*)$/i.exec(String(u).trim())
    if (!m || (m[1] && m[1] !== "localhost")) return null
    try { return decodeURIComponent(m[2]) } catch (e) { return m[2] }
}
function fileUri(p) { return "file://" + String(p).split("/").map(encodeURIComponent).join("/") }

// What `add <pathOrText>` means: an absolute path / file URL -> file, a lone URL -> link, else text.
function classify(s, home) {
    var t = String(s).trim()
    if (!t) return null
    var single = !/[\r\n]/.test(t)
    if (single && /^file:\/\//i.test(t)) { var p = fileUrlToPath(t); if (p) return { kind: "file", path: p } }
    if (single && t.charAt(0) === "/") return { kind: "file", path: t }
    if (single && t.indexOf("~/") === 0 && home) return { kind: "file", path: home + t.slice(1) }
    if (single && (/^[a-z][a-z0-9+.-]*:\/\/\S+$/i.test(t) || /^(mailto|magnet|tel):\S+$/i.test(t))) return { kind: "link", url: t }
    return { kind: "text", text: String(s) }
}

// ---- tree helpers ----
function leaves(it) {
    if (it.kind !== "batch") return [it]
    var out = []
    it.children.forEach(function (c) { out = out.concat(leaves(c)) })
    return out
}
function allLeaves(items) { var out = []; items.forEach(function (i) { out = out.concat(leaves(i)) }); return out }
function leafCount(items) { return allLeaves(items).length }
function canAdd(existing, n) { return n > 0 && existing >= 0 && existing + n <= MAX_LEAVES }
function find(items, id) {
    for (var i = 0; i < items.length; i++) {
        if (items[i].id === id) return items[i]
        if (items[i].kind === "batch") { var f = find(items[i].children, id); if (f) return f }
    }
    return null
}
function ids(it) { var out = [it.id]; if (it.kind === "batch") it.children.forEach(function (c) { out = out.concat(ids(c)) }); return out }
function idSet(items) { var s = {}; items.forEach(function (i) { ids(i).forEach(function (x) { s[x] = true }) }); return s }
// Pinned items plus everything inside a pinned pile.
function protectedIds(items) {
    var s = {}
    function walk(list, under) {
        list.forEach(function (i) {
            var p = under || i.pinned === true
            if (p) s[i.id] = true
            if (i.kind === "batch") walk(i.children, p)
        })
    }
    walk(items, false)
    return s
}
function filePaths(items) { return allLeaves(items).filter(function (l) { return l.kind === "file" }).map(function (l) { return l.path }) }

// Removes ids anywhere; an emptied batch disappears, a one-child batch collapses to its child (which inherits the pin).
// Returns { items, removed: [leaves taken away] }.
function removeIds(items, set) {
    var removed = []
    function walk(list) {
        var out = []
        list.forEach(function (i) {
            if (set[i.id]) { removed = removed.concat(leaves(i)); return }
            if (i.kind !== "batch") { out.push(i); return }
            var kids = walk(i.children)
            if (!kids.length) return
            if (kids.length === 1) {
                var only = Object.assign({}, kids[0])
                if (i.pinned) only.pinned = true
                out.push(only)
                return
            }
            out.push(kids.length === i.children.length && kids.every(function (k, n) { return k === i.children[n] }) ? i : makeBatch(kids, i.id, i.pinned))
        })
        return out
    }
    return { items: walk(items), removed: removed }
}
// Adds leaves into target: a leaf target becomes a pile (same id) of [target, ...adds]; a pile grows.
function mergeInto(items, adds, targetId) {
    var done = false
    function walk(list) {
        return list.map(function (i) {
            if (done) return i
            if (i.id === targetId) {
                done = true
                if (i.kind === "batch") return makeBatch(i.children.concat(adds), i.id, i.pinned)
                var leaf = Object.assign({}, i)
                var pin = leaf.pinned
                delete leaf.pinned
                leaf.id = uid()
                if (pin) leaf.pinned = true
                return makeBatch([leaf].concat(adds), i.id)
            }
            if (i.kind === "batch") {
                var kids = walk(i.children)
                return done ? makeBatch(kids, i.id, i.pinned) : i
            }
            return i
        })
    }
    var out = walk(items)
    return done ? out : null
}
// Moves existing items (ids) into target (organize by dragging a tile onto another).
function moveInto(items, moveIds, targetId) {
    var target = find(items, targetId)
    if (!target) return null
    var inTarget = {}
    ids(target).forEach(function (x) { inTarget[x] = true })
    var set = {}
    moveIds.forEach(function (x) { if (!inTarget[x] && find(items, x)) set[x] = true })
    if (!Object.keys(set).length) return null
    var r = removeIds(items, set)
    // The target may have been collapsed/replaced by removal; it keeps its id either way.
    var adds = r.removed.map(function (l) { return Object.assign({}, l) })
    return mergeInto(r.items, adds, find(r.items, targetId) ? targetId : null)
}
// Groups top-level items into one pile at the position of the first.
function group(items, groupIds) {
    var set = {}
    groupIds.forEach(function (x) { set[x] = true })
    var picked = allLeaves(items.filter(function (i) { return set[i.id] }))
    if (picked.length < 2) return null
    var at = items.findIndex(function (i) { return set[i.id] })
    var rest = items.filter(function (i) { return !set[i.id] })
    var b = makeBatch(picked.map(function (l) { return Object.assign({}, l) }))
    rest.splice(Math.min(at, rest.length), 0, b)
    return rest
}
function ungroup(items, id) {
    var i = items.findIndex(function (x) { return x.id === id && x.kind === "batch" })
    if (i < 0) return null
    var kids = items[i].children.map(function (c) { var k = Object.assign({}, c); if (items[i].pinned) k.pinned = true; return k })
    return items.slice(0, i).concat(kids, items.slice(i + 1))
}
function setPinned(items, id, on) {
    return items.map(function (i) {
        if (i.id === id) { var c = Object.assign({}, i); if (on) c.pinned = true; else delete c.pinned; return c }
        if (i.kind === "batch") { var kids = setPinned(i.children, id, on); return kids.some(function (k, n) { return k !== i.children[n] }) ? makeBatch(kids, i.id, i.pinned) : i }
        return i
    })
}
// Rewrites file paths (after moving files elsewhere).
function repath(items, map) {
    return items.map(function (i) {
        if (i.kind === "file" && map[i.path]) { var c = Object.assign({}, i); c.path = map[i.path]; c.title = base(c.path); return c }
        if (i.kind === "batch") return makeBatch(repath(i.children, map), i.id, i.pinned)
        return i
    })
}

// Visible tiles: top-level items, children of expanded piles right after their pile.
function rows(items, expanded) {
    var out = []
    function walk(list, depth, parent) {
        list.forEach(function (i) {
            out.push({ item: i, depth: depth, parentId: parent })
            if (i.kind === "batch" && expanded[i.id] && depth < MAX_DEPTH) walk(i.children, depth + 1, i.id)
        })
    }
    walk(items, 0, "")
    return out
}
// Shift-click range over visible ids, inclusive, either direction.
function rangeIds(all, anchor, target) {
    var t = all.indexOf(target)
    if (t < 0) return []
    var a = all.indexOf(anchor)
    if (a < 0) a = t
    return all.slice(Math.min(a, t), Math.max(a, t) + 1)
}

// ---- persistence ----
function serialize(items) {
    return items.map(function (i) {
        var o = { id: i.id, kind: i.kind, title: i.title }
        if (i.kind === "file") o.path = i.path
        if (i.kind === "text") o.text = i.text
        if (i.kind === "link") o.url = i.url
        if (i.kind === "batch") o.children = serialize(i.children)
        if (i.pinned === true) o.pinned = true
        return o
    })
}
// One stored entry -> item, or null when this build cannot read it (unknown kind, wrong types).
function readEntry(e, depth) {
    if (!e || typeof e !== "object" || Array.isArray(e) || KINDS.indexOf(e.kind) < 0 || depth >= MAX_DEPTH) return null
    var o = { id: typeof e.id === "string" && e.id ? e.id : uid(), kind: e.kind, title: typeof e.title === "string" ? e.title : "" }
    if (e.pinned === true) o.pinned = true
    if (e.kind === "file") { if (typeof e.path !== "string" || !e.path) return null; o.path = e.path; o.title = o.title || base(e.path) }
    if (e.kind === "text") { if (typeof e.text !== "string") return null; o.text = e.text }
    if (e.kind === "link") { if (typeof e.url !== "string") return null; o.url = e.url }
    if (e.kind === "batch") {
        if (!Array.isArray(e.children)) return null
        var kids = e.children.map(function (c) { return readEntry(c, depth + 1) })
        if (kids.some(function (k) { return !k })) return null   // keep the whole pile verbatim rather than lose part of it
        o.children = kids
    }
    return o
}
// Lossy load. state "items": read whole (or nothing stored); "partial": some entries kept verbatim in `foreign` and
// written back untouched; "unreadable": not a list at all (caller backs it up, sweeps nothing).
function load(raw) {
    if (raw === undefined || raw === null) return { state: "items", items: [], foreign: [] }
    if (!Array.isArray(raw)) return { state: "unreadable", items: [], foreign: [] }
    var items = [], foreign = []
    raw.forEach(function (e) { var r = readEntry(e, 0); if (r) items.push(r); else foreign.push(e) })
    return { state: foreign.length ? "partial" : "items", items: items, foreign: foreign }
}
// Drops entries that can no longer be honored (missing files, empty text, bad links), applies batch rules and the
// leaf cap. stat: { path: [exists, isDir] } (paths on unmounted volumes report exists).
function sanitize(items, stat) {
    var left = MAX_LEAVES
    function walk(list, depth) {
        var out = []
        if (depth >= MAX_DEPTH) return out
        list.forEach(function (i) {
            if (left <= 0) return
            if (i.kind === "file") {
                var s = stat[i.path]
                if (!s || !s[0]) return
                left--
                out.push(Object.assign({}, i, { isDir: !!s[1] }))
            } else if (i.kind === "text") {
                if (!i.text || !String(i.text).trim()) return
                left--
                out.push(Object.assign({}, i, { text: String(i.text).slice(0, MAX_TEXT) }))
            } else if (i.kind === "link") {
                if (!validLink(i.url)) return
                left--
                out.push(i)
            } else if (i.kind === "batch") {
                var kids = walk(i.children || [], depth + 1)
                if (!kids.length) return
                if (kids.length === 1) { var only = Object.assign({}, kids[0]); if (i.pinned) only.pinned = true; out.push(only); return }
                out.push(makeBatch(kids, i.id, i.pinned))
            }
        })
        return out
    }
    return walk(items, 0)
}

// ---- presentation ----
function capText(s) { var t = String(s).trim(); return t.length > TIP_CAP ? t.slice(0, TIP_CAP) + "…" : t }
function plural(n, one, many) { return n + " " + (n === 1 ? one : many) }
function tooltip(it, dir) {
    if (it.kind === "text") return capText(it.text)
    if (it.kind === "link") return capText(it.url)
    if (it.kind === "file") return base(it.path) + "\n" + kindLabel(it) + (dir ? "\n" + it.path.slice(0, it.path.lastIndexOf("/")) : "")
    var ls = leaves(it), parts = []
    var n = { image: 0, file: 0, note: 0, link: 0 }
    ls.forEach(function (l) { n[l.kind === "text" ? "note" : l.kind === "link" ? "link" : isImage(l) ? "image" : "file"]++ })
    if (n.image) parts.push(plural(n.image, "image", "images"))
    if (n.file) parts.push(plural(n.file, "file", "files"))
    if (n.note) parts.push(plural(n.note, "note", "notes"))
    if (n.link) parts.push(plural(n.link, "link", "links"))
    return ls.length + " items" + (parts.length ? ": " + parts.join(", ") : "")
}
// Mime data for dragging leaves out: files and links as text/uri-list, everything as text/plain, ids for internal drops.
function dragMime(ls, topIds) {
    var m = {}
    var uris = ls.filter(function (l) { return l.kind === "file" }).map(function (l) { return fileUri(l.path) })
        .concat(ls.filter(function (l) { return l.kind === "link" }).map(function (l) { return l.url }))
    if (uris.length) m["text/uri-list"] = uris.join("\r\n") + "\r\n"
    m["text/plain"] = ls.map(function (l) { return l.kind === "file" ? l.path : l.kind === "link" ? l.url : l.text }).join("\n")
    m[INTERNAL] = topIds.join(",")
    return m
}

if (typeof module !== "undefined") module.exports = { uid: uid, base: base, ext: ext, isImage: isImage, isVideo: isVideo, isImagePath: isImagePath,
    isVideoPath: isVideoPath, mime: mime, icon: icon, kindLabel: kindLabel, makeFile: makeFile, makeText: makeText, makeLink: makeLink,
    makeBatch: makeBatch, fileUrlToPath: fileUrlToPath, fileUri: fileUri, classify: classify, leaves: leaves, allLeaves: allLeaves,
    leafCount: leafCount, canAdd: canAdd, find: find, ids: ids, idSet: idSet, protectedIds: protectedIds, filePaths: filePaths,
    removeIds: removeIds, mergeInto: mergeInto, moveInto: moveInto, group: group, ungroup: ungroup, setPinned: setPinned, repath: repath,
    rows: rows, rangeIds: rangeIds, serialize: serialize, load: load, sanitize: sanitize, tooltip: tooltip, dragMime: dragMime,
    MAX_LEAVES: MAX_LEAVES, INTERNAL: INTERNAL }
