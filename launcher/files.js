.import "lib.js" as Lib
// Files under $HOME via fd (if present) else find; skips hidden dirs, .cache, node_modules. Debounced, max 6 results.
var id = "files", feature = "l.files", MAX = 6
function argv(q, home, hasFd) {
    if (hasFd) return ["fd", "-i", "-L", "--max-results", String(MAX), "-E", "node_modules", "-E", ".cache", "--", q, home]
    var g = "*" + q.replace(/[*?\[\]\\]/g, "\\$&") + "*"
    return ["find", home, "-maxdepth", "6", "(", "-name", ".*", "-o", "-name", "node_modules", "-o", "-name", ".cache", ")", "-prune", "-o", "-iname", g, "-print"]
}
function getItems(query, ctx) {
    var q = (Lib.prefixed(query, ["f", "file", "files"]) ?? query).trim()
    if (q.length < 3 || /^https?:/i.test(q)) return []
    var home = ctx.home, rows = Lib.fetch(ctx, "files:" + q, "vors.l.files", argv(q, home, ctx.hasBin("fd")),
        out => out.split("\n").filter(x => x && x !== home).slice(0, MAX), { ttl: 30000, debounce: 250, timeout: 4000 })
    return (rows || []).map(p => Lib.item(p.slice(p.lastIndexOf("/") + 1), "material:draft", p.replace(home, "~"), p, "Files"))
}
function execute(action, ctx) { ctx.exec(["xdg-open", action]) }
