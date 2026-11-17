.pragma library
// Dates: "+3d", "in 3 weeks", "3 days ago", "days until 2026-12-25", "time in tokyo" (parse only; lookup is async in answers.js).
var DAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
var MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
var UNITS = { d: "d", day: "d", days: "d", w: "w", week: "w", weeks: "w", m: "m", mo: "m", month: "m", months: "m", y: "y", year: "y", years: "y" }

function long(d) { return DAYS[d.getDay()] + ", " + d.getDate() + " " + MONTHS[d.getMonth()] + " " + d.getFullYear() }

function add(now, n, u) {
    var d = new Date(now.getFullYear(), now.getMonth(), now.getDate(), now.getHours(), now.getMinutes())
    if (u === "d") d.setDate(d.getDate() + n)
    else if (u === "w") d.setDate(d.getDate() + 7 * n)
    else {
        var day = d.getDate(), months = u === "y" ? 12 * n : n
        d.setDate(1); d.setMonth(d.getMonth() + months)
        var last = new Date(d.getFullYear(), d.getMonth() + 1, 0).getDate()
        d.setDate(Math.min(day, last))
    }
    return d
}

function parseDate(s, now) {
    s = s.trim().toLowerCase()
    var m, y, mo, d
    if (s === "today") return new Date(now.getFullYear(), now.getMonth(), now.getDate())
    if (s === "tomorrow") return add(new Date(now.getFullYear(), now.getMonth(), now.getDate()), 1, "d")
    if ((m = /^(\d{4})-(\d{1,2})-(\d{1,2})$/.exec(s))) { y = +m[1]; mo = +m[2] - 1; d = +m[3] }
    else if ((m = /^(\d{1,2})[\/.](\d{1,2})[\/.](\d{4})$/.exec(s))) { y = +m[3]; mo = +m[2] - 1; d = +m[1] }
    else {
        var re = /^(?:(\d{1,2})\s+([a-z]{3,9})|([a-z]{3,9})\s+(\d{1,2}))(?:,?\s+(\d{4}))?$/
        m = re.exec(s)
        if (!m) return null
        var name = m[2] || m[3]
        mo = MONTHS.findIndex(function (x) { return x.toLowerCase().indexOf(name) === 0 && name.length >= 3 })
        if (mo < 0) return null
        d = +(m[1] || m[4]); y = m[5] ? +m[5] : null
        if (y === null) {
            y = now.getFullYear()
            if (new Date(y, mo, d) < new Date(now.getFullYear(), now.getMonth(), now.getDate())) y++
        }
    }
    var r = new Date(y, mo, d)
    return r.getMonth() === mo && r.getDate() === d ? r : null
}

// -> {formatted, detail} or null
function evaluate(input, now) {
    now = now || new Date()
    var s = String(input).trim().toLowerCase().replace(/\s+/g, " ")
    if (s.length > 80) return null
    var m, n, u, d
    if ((m = /^(?:today |now )?([+-]) ?(\d{1,5}) ?([a-z]+)$/.exec(s)) && UNITS[m[3]]) { n = +m[2] * (m[1] === "-" ? -1 : 1); u = UNITS[m[3]] }
    else if ((m = /^in (\d{1,5}) ?([a-z]+)$/.exec(s)) && UNITS[m[2]]) { n = +m[1]; u = UNITS[m[2]] }
    else if ((m = /^(\d{1,5}) ?([a-z]+) ago$/.exec(s)) && UNITS[m[2]]) { n = -m[1]; u = UNITS[m[2]] }
    if (u) { d = add(now, n, u); return { formatted: long(d), detail: (n >= 0 ? "+" : "") + n + u } }
    if ((m = /^(?:days? )?(?:until|till|to) (.+)$/.exec(s)) || (m = /^days? until (.+)$/.exec(s))) {
        d = parseDate(m[1], now)
        if (!d) return null
        var diff = Math.round((Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()) - Date.UTC(now.getFullYear(), now.getMonth(), now.getDate())) / 86400000)
        return { formatted: Math.abs(diff) + (Math.abs(diff) === 1 ? " day" : " days") + (diff < 0 ? " ago" : ""), detail: long(d) }
    }
    return null
}

// "time in tokyo" / "tokyo time" / "time new york" -> "tokyo" (lowercase, spaces) or null
function timePlace(input) {
    var s = String(input).trim().toLowerCase().replace(/\s+/g, " ")
    var m = /^(?:what(?:'s| is) the )?time (?:in |at )?([a-z_ ]{2,40})$/.exec(s) || /^([a-z_ ]{2,40}) time$/.exec(s)
    return m ? m[1].trim() : null
}

if (typeof module !== "undefined") module.exports = { evaluate: evaluate, timePlace: timePlace, parseDate: parseDate }
