.import "lib.js" as Lib
// Snippets from global var "snippets" ([{name, text, key}], published by the input daemon).
var id = "snippets", feature = "l.snippets"
function getItems(query, ctx) {
    var q = Lib.prefixed(query, ["snip", "snippet", "snippets"])
    if (q === null) q = query
    return (ctx.getVar("snippets", []) || []).filter(s => Lib.match(q, s.name + " " + s.text)).slice(0, 10)
        .map(s => Lib.item(s.name, "material:text_snippet", String(s.text).replace(/\s+/g, " ").slice(0, 80), s.name, "Snippets"))
}
function execute(action, ctx) { ctx.exec(["dms", "ipc", "call", "vors-input", "snippet", action]) }
