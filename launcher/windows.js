.import "lib.js" as Lib
var id = "windows", feature = "l.windows"
function getItems(query, ctx) {
    return ctx.windows().filter(w => Lib.match(query, (w.title || "") + " " + (w.app_id || ""))).slice(0, 10)
        .map(w => Lib.item(w.title || w.app_id || "Window", "material:select_window", (w.app_id || "") + " - focus", String(w.id), "Windows"))
}
function execute(action, ctx) { ctx.focusWindow(parseInt(action)) }
