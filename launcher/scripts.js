.import "lib.js" as Lib
// Saved scripts: setting "launcher.scripts" = [{name, command}] run with `sh -c` (the user's own commands).
var id = "scripts", feature = "l.scripts"
function list(ctx) { var v = ctx.setting("launcher.scripts", []); return Array.isArray(v) ? v.filter(s => s && s.name && s.command) : [] }
function getItems(query, ctx) {
    return list(ctx).filter(s => Lib.match(query, s.name)).map(s => Lib.item(s.name, "material:terminal", s.command, s.name, "Scripts"))
}
function execute(action, ctx) {
    var s = list(ctx).find(x => x.name === action)
    if (s) ctx.exec(["sh", "-c", s.command])
}
