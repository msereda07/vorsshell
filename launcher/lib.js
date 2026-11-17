.pragma library
// Shared helpers for providers: async fetch cache (stale-while-revalidate) and fuzzy-ish matching.
var cache = {}, pend = {}

// Returns the cached value for `key` (possibly stale) or undefined; starts ctx.run when missing/expired and calls ctx.changed() on completion.
// runId is the Proc id: a new run with the same id replaces a debounced previous one.
function fetch(ctx, key, runId, argv, parse, o) {
    o = o || {}
    var now = Date.now(), e = cache[key]
    if (e && now - e.t < (o.ttl || 3000)) return e.v
    if (!pend[key] || now - pend[key] > 8000) {
        pend[key] = now
        if (Object.keys(cache).length > 60) cache = {}
        ctx.run(runId, argv, function (out, code) {
            delete pend[key]
            var v
            try { v = parse(String(out || ""), code) } catch (err) { v = [] }
            cache[key] = { t: Date.now(), v: v }
            ctx.changed()
        }, o.debounce || 0, o.timeout || 5000)
    }
    return e ? e.v : undefined
}

function match(q, text) {
    q = String(q || "").toLowerCase().trim()
    if (!q) return true
    var t = String(text || "").toLowerCase()
    return q.split(" ").every(function (w) { return t.indexOf(w) >= 0 })
}

// "word rest" -> rest when q starts with one of the words; else null. ("clip" alone -> "")
function prefixed(q, words) {
    var m = /^(\S+)(?:\s+(.*))?$/.exec(String(q || "").trim())
    return m && words.indexOf(m[1].toLowerCase()) >= 0 ? (m[2] || "") : null
}

function item(name, icon, comment, action, cat) {
    return { name: name, icon: icon, comment: comment || "", action: action, categories: [cat || "VorsShell"] }
}

if (typeof module !== "undefined") module.exports = { match: match, prefixed: prefixed }
