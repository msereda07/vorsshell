.import "lib.js" as Lib
// Listening ports ("ports", "port 8080", "kill node"). Selecting stages the kill in the Tools tab (which asks for confirmation).
var id = "ports", feature = "l.ports"
function parse(out) {
    var seen = {}, rows = []
    out.split("\n").forEach(l => {
        var f = l.trim().split(/\s+/)
        if (f.length < 5) return
        var local = f[4], port = local.slice(local.lastIndexOf(":") + 1)
        var m = /\("([^"]*)",pid=(\d+)/.exec(l)
        var k = port + "/" + f[0]
        if (!/^\d+$/.test(port) || !m || seen[k]) return
        seen[k] = 1
        rows.push({ proc: m[1], pid: m[2], port: port, proto: f[0], addr: local })
    })
    return rows
}
function getItems(query, ctx) {
    var q = Lib.prefixed(query, ["port", "ports", "kill"])
    if (q === null) return []
    var rows = Lib.fetch(ctx, "ports", "vors.l.ports", ["ss", "-ltnupH"], parse, { ttl: 2000 })
    return (rows || []).filter(r => Lib.match(q, r.proc + " " + r.port)).slice(0, 12)
        .map(r => Lib.item(r.proc + " :" + r.port, "material:lan", "pid " + r.pid + " - " + r.proto + " " + r.addr + " - stage kill", r.pid, "Ports"))
}
function execute(action, ctx) {
    if (!/^\d+$/.test(action)) return
    ctx.exec(["sh", "-c", 'dms ipc call vors-tools portsList; sleep 1; dms ipc call vors-tools portKill "$1" false; dms ipc call vors openTab tools', "sh", action])
}
