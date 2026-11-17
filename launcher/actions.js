.import "lib.js" as Lib
.import "ipcparse.js" as Ipc
// IPC actions: every zero-arg function of the "vors*" targets, discovered once from `dms ipc show`; static list until it loads.
var id = "actions", feature = "l.actions"

var fallback = [
    { target: "vors", fn: "reload" }
]

function pretty(fn) { var s = fn.replace(/([A-Z])/g, " $1").toLowerCase(); return s.charAt(0).toUpperCase() + s.slice(1) }

function getItems(query, ctx) {
    var q = query.trim()
    if (!q) return []
    var rows = Lib.fetch(ctx, "ipcshow", "vors.l.ipc", ["dms", "ipc", "show"], Ipc.parse, { ttl: 600000, timeout: 8000 }) || fallback
    var all = rows.map(a => ({ a: a, name: pretty(a.fn) + " (" + a.target + ")" }))
    return all.filter(x => Lib.match(q, x.name + " " + x.a.target + " " + x.a.fn)).slice(0, 25)
        .map(x => Lib.item(x.name, "material:bolt", "dms ipc call " + x.a.target + " " + x.a.fn, x.a.target + " " + x.a.fn, "Actions"))
}
function execute(action, ctx) {
    if (/^vors[\w-]* \w+$/.test(action)) ctx.exec(["dms", "ipc", "call"].concat(action.split(" ")))
}
