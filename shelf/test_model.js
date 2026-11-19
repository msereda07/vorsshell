// Run: node shelf/test_model.js
const fs = require("fs"), path = require("path"), assert = require("assert")
const src = fs.readFileSync(path.join(__dirname, "ShelfModel.js"), "utf8").replace(/^\.pragma library\n/, "")
const m = { exports: {} }
new Function("module", src)(m)
const M = m.exports

// classify
assert.deepStrictEqual(M.classify("/tmp/a b.png"), { kind: "file", path: "/tmp/a b.png" })
assert.deepStrictEqual(M.classify("file:///tmp/a%20b.png"), { kind: "file", path: "/tmp/a b.png" })
assert.deepStrictEqual(M.classify("~/x", "/home/u"), { kind: "file", path: "/home/u/x" })
assert.strictEqual(M.classify("https://example.com/x?y=1").kind, "link")
assert.strictEqual(M.classify("note: hello").kind, "text")
assert.strictEqual(M.classify("/a\n/b").kind, "text")
assert.strictEqual(M.classify("  "), null)
assert.strictEqual(M.fileUri("/tmp/a #b?.png"), "file:///tmp/a%20%23b%3F.png")
assert.strictEqual(M.fileUrlToPath("file://otherhost/x"), null)

// batches, pins, removal rules
const a = M.makeFile("/x/a.png"), b = M.makeFile("/x/b.txt"), t = M.makeText("hello\nworld"), l = M.makeLink("https://ex.com/p")
assert.strictEqual(t.title, "hello"); assert.strictEqual(l.title, "ex.com"); assert.strictEqual(M.makeLink("file:///x"), null)
let items = [M.makeBatch([a, b]), t, l]
assert.strictEqual(M.leafCount(items), 4)
assert.strictEqual(items[0].title, "a.png +1")
let r = M.removeIds(items, { [a.id]: true })
assert.strictEqual(r.items[0].id, b.id, "one-child pile collapses to its child")
assert.deepStrictEqual(r.removed.map(x => x.id), [a.id])
items = M.setPinned(items, items[0].id, true)
const prot = M.protectedIds(items)
assert(prot[a.id] && prot[b.id] && !prot[t.id], "pinned pile protects children")
r = M.removeIds(items, { [a.id]: true })
assert.strictEqual(r.items[0].pinned, true, "survivor inherits the pile pin")
// merge / move / group / ungroup
let merged = M.mergeInto([t, l], [M.makeText("x")], t.id)
assert.strictEqual(merged[0].kind, "batch"); assert.strictEqual(merged[0].id, t.id); assert.strictEqual(merged[0].children.length, 2)
let moved = M.moveInto([t, l, a], [l.id, a.id], t.id)
assert.strictEqual(moved.length, 1); assert.strictEqual(M.leafCount(moved), 3)
assert.strictEqual(M.moveInto([t], [t.id], t.id), null, "cannot move into itself")
let g = M.group([t, l, a], [l.id, a.id])
assert.strictEqual(g.length, 2); assert.strictEqual(g[1].kind, "batch")
assert.strictEqual(M.ungroup(g, g[1].id).length, 3)
assert.strictEqual(M.repath([a], { "/x/a.png": "/y/a.png" })[0].path, "/y/a.png")
// rows and ranges
const pile = M.makeBatch([M.makeText("1"), M.makeText("2")])
assert.strictEqual(M.rows([pile, t], {}).length, 2)
assert.strictEqual(M.rows([pile, t], { [pile.id]: true }).length, 4)
assert.deepStrictEqual(M.rangeIds(["a", "b", "c", "d"], "d", "b"), ["b", "c", "d"])
assert.deepStrictEqual(M.rangeIds(["a", "b"], "zz", "b"), ["b"])
assert(M.canAdd(199, 1) && !M.canAdd(199, 2) && !M.canAdd(0, 0))

// persistence: lossy, partial, unreadable
const stored = M.serialize([pile, a, t])
assert.strictEqual(stored[1].isDir, undefined, "runtime fields are not stored")
let ld = M.load(JSON.parse(JSON.stringify(stored)))
assert.strictEqual(ld.state, "items"); assert.strictEqual(ld.items.length, 3)
ld = M.load(stored.concat([{ kind: "hologram", id: "q" }, { kind: "batch", children: [{ kind: "nope" }, { kind: "text", text: "k" }] }]))
assert.strictEqual(ld.state, "partial"); assert.strictEqual(ld.items.length, 3); assert.strictEqual(ld.foreign.length, 2)
assert.strictEqual(M.load({ junk: 1 }).state, "unreadable")
assert.strictEqual(M.load("garbage").state, "unreadable")
assert.strictEqual(M.load(null).state, "items")
// sanitize: missing files dropped, pile rules, cap
const s = M.sanitize([M.makeBatch([a, b]), t, { id: "e", kind: "text", text: "   " }], { "/x/a.png": [true, false] })
assert.strictEqual(s.length, 2); assert.strictEqual(s[0].id, a.id)
const many = Array.from({ length: 250 }, (_, i) => M.makeText("t" + i))
assert.strictEqual(M.sanitize(many, {}).length, M.MAX_LEAVES)

// tooltips and drag data
assert.strictEqual(M.tooltip(M.makeBatch([a, b, t, l])), "4 items: 1 image, 1 file, 1 note, 1 link")
assert.strictEqual(M.tooltip(M.makeText("x".repeat(600))).length, 501)
const dm = M.dragMime([a, l, t], ["id1", "id2"])
assert.strictEqual(dm["text/uri-list"], "file:///x/a.png\r\nhttps://ex.com/p\r\n")
assert.strictEqual(dm["text/plain"], "/x/a.png\nhttps://ex.com/p\nhello\nworld")
assert.strictEqual(dm[M.INTERNAL], "id1,id2")
assert.strictEqual(M.dragMime([t], ["i"])["text/uri-list"], undefined)
console.log("shelf model: ok")
