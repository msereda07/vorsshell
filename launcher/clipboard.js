.import "lib.js" as Lib
// Clipboard history. Shown for "clip", "cb", "clipboard" (+ optional search text) so entries never pop up while typing other things.
var id = "clipboard", feature = "l.clipboard"
function getItems(query, ctx) {
    var q = Lib.prefixed(query, ["clip", "cb", "clipboard"])
    if (q === null) return []
    q = q.trim()
    var a = q ? ["dms", "cl", "search", "--json", "--text", "-l", "10", "--", q] : ["dms", "cl", "history", "--json"]
    var rows = Lib.fetch(ctx, "cl:" + q, "vors.l.clip", a, out => JSON.parse(out).slice(0, 10), { ttl: 2000, debounce: 150 })
    return (rows || []).map(r => Lib.item((r.preview || "").replace(/\s+/g, " ").slice(0, 90) || "(empty)", r.isImage ? "material:image" : "material:content_paste", r.timestamp ? r.timestamp.slice(0, 16).replace("T", " ") : "", String(r.id), "Clipboard"))
}
function execute(action, ctx) { ctx.exec(["dms", "cl", "get", "--copy", action]) }
