.pragma library
// Parse `dms ipc show` text -> zero-arg functions of targets starting with "vors": [{target, fn}]
function parse(text) {
    var out = [], target = ""
    String(text).split("\n").forEach(function (l) {
        var m = /^target (\S+)/.exec(l)
        if (m) { target = m[1]; return }
        m = /^\s+function (\w+)\(\)/.exec(l)
        if (m && target.indexOf("vors") === 0) out.push({ target: target, fn: m[1] })
    })
    return out
}

if (typeof module !== "undefined") module.exports = { parse: parse }
