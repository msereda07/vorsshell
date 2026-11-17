.import "math.js" as Math2
.import "units.js" as Units
.import "dates.js" as Dates
.import "cleanurl.js" as Clean
.import "emoji.js" as Emoji
.import "lib.js" as Lib
// Instant answers: math, units, dates/time zones, emoji, clean URL. Each gated by its own flag. Selecting copies the answer.
var id = "answers"
function copyItem(text, icon, comment, cat) { return Lib.item(text, icon, comment, "copy:" + text, cat) }

// "time in tokyo" -> async lookup in the system zoneinfo, then `date`.
var TZ = 'z=$(find -L /etc/zoneinfo /usr/share/zoneinfo -type f -iname "$1" 2>/dev/null | head -1); [ -n "$z" ] && TZ=${z#*zoneinfo/} date "+%H:%M|%A %d %B %Y|%Z|${z#*zoneinfo/}"'

function getItems(query, ctx) {
    var q = query.trim(), out = [], on = ctx.enabled
    if (!q) return out
    if (on("l.math")) {
        var v = Math2.evaluate(q)
        if (v !== null) out.push(copyItem(Math2.format(v), "material:calculate", q + " =", "Math"))
    }
    if (on("l.units")) {
        var u = Units.convert(q)
        if (u) out.push(copyItem(u.text, "material:straighten", q, "Units"))
    }
    if (on("l.dates")) {
        var d = Dates.evaluate(q)
        if (d) out.push(copyItem(d.formatted, "material:event", d.detail, "Dates"))
        var place = Dates.timePlace(q)
        if (place && /^[a-z_ ]+$/.test(place)) {
            var rows = Lib.fetch(ctx, "tz:" + place, "vors.l.tz", ["sh", "-c", TZ, "sh", place.replace(/ /g, "_")], o => o.trim().split("|"), { ttl: 60000 })
            if (rows && rows.length >= 4) out.push(copyItem(rows[0], "material:schedule", rows[1] + " - " + rows[3] + " (" + rows[2] + ")", "Dates"))
        }
    }
    if (on("l.cleanUrl") && /^https?:\/\//i.test(q)) {
        var extra = String(ctx.setting("utilities.cleanUrl.extra", "") || "").split(/[,\s]+/).filter(x => x)
        var c = Clean.clean(q, extra)
        if (c && c.removed.length) out.push(copyItem(c.url, "material:link", "Clean URL (removed " + c.removed.join(", ") + ")", "Clean URL"))
    }
    if (on("l.emoji")) {
        var e = Lib.prefixed(q, ["emoji"])
        if (e === null && q.charAt(0) === ":") e = q.slice(1)
        if (e) Emoji.search(e, 8).forEach(r => out.push(Lib.item(r.emoji + "  " + r.name, "unicode:" + r.emoji, "Copy emoji", "copy:" + r.emoji, "Emoji")))
    }
    return out
}
function execute(action, ctx) {
    if (action.indexOf("copy:") === 0) ctx.exec(["dms", "cl", "copy", action.slice(5)])
}
