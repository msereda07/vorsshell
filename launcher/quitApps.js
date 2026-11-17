.import "lib.js" as Lib
// "quit <app>": running niri apps grouped by app_id; quits via vors-utilities quitApp.
var id = "quitApps", feature = "l.quitApps"
function getItems(query, ctx) {
    var q = Lib.prefixed(query, ["quit", "close"])
    if (q === null) return []
    var by = {}
    ctx.windows().forEach(w => { if (w.app_id) (by[w.app_id] = by[w.app_id] || []).push(w) })
    return Object.keys(by).filter(a => Lib.match(q, a + " " + by[a].map(w => w.title).join(" "))).slice(0, 12)
        .map(a => Lib.item("Quit " + a, "material:close", by[a].length + " window" + (by[a].length > 1 ? "s" : ""), a, "Quit apps"))
}
function execute(action, ctx) { ctx.exec(["dms", "ipc", "call", "vors-utilities", "quitApp", action]) }
