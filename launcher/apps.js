.import "lib.js" as Lib
// Apps. With trigger ">" the DMS launcher shows only plugin items, so apps are searched here (AppSearchService via ctx).
var id = "apps", feature = "l.apps"
function getItems(query, ctx) {
    if (!query.trim()) return []
    return ctx.searchApps(query.trim()).map(a => Lib.item(a.name, a.icon || "material:apps", a.comment, a.id, "Apps"))
}
function execute(action, ctx) { ctx.launchApp(action) }
