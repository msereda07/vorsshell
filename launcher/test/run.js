// Run: node launcher/test/run.js   (strips the QML-only `.pragma library` line and loads each pure module)
const fs = require("fs"), path = require("path"), assert = require("assert")
function load(n) {
    const src = fs.readFileSync(path.join(__dirname, "..", n + ".js"), "utf8").replace(/^\.pragma library\n/, "")
    const m = { exports: {} }
    new Function("module", src)(m)
    return m.exports
}
const M = load("math"), U = load("units"), D = load("dates"), C = load("cleanurl"), E = load("emoji"), A = load("ipcparse")
const close = (a, b) => assert(Math.abs(a - b) < 1e-9 * Math.max(1, Math.abs(b)), a + " != " + b)

// math
close(M.evaluate("1+2*3"), 7); close(M.evaluate("(1+2)*3"), 9); close(M.evaluate("2^3^2"), 512)
close(M.evaluate("-2^2"), -4); close(M.evaluate("10%3"), 1); close(M.evaluate("sqrt(16)+abs(-2)"), 6)
close(M.evaluate("2*pi"), 2 * Math.PI); close(M.evaluate("ln(e)"), 1); close(M.evaluate("log(1000)"), 3)
close(M.evaluate("round(2.6)"), 3); close(M.evaluate("1.5e3+1"), 1501); close(M.evaluate("6×7"), 42)
for (const bad of ["5", "pi", "1+", "(1", "foo(2)", "process.exit()", "1+2)", "alert(1)", "", "10 km in mi", "constructor", "1/0"])
    assert.strictEqual(M.evaluate(bad), null, bad)
assert.strictEqual(M.format(0.1 + 0.2), "0.3")

// units
assert.strictEqual(U.convert("10 km in mi").text, "6.21371 mi")
assert.strictEqual(U.convert("5 kg to lb").text, "11.0231 lb")
assert.strictEqual(U.convert("100 f to c").text, "37.78 °C")
assert.strictEqual(U.convert("0 c to k").text, "273.15 K")
assert.strictEqual(U.convert("1 gib to mb").text, "1073.74 MB")
assert.strictEqual(U.convert("60 mph to km/h").text, "96.5606 km/h")
assert.strictEqual(U.convert("2 h to min").text, "120 min")
assert.strictEqual(U.convert("5 in in cm").text, "12.7 cm")
assert.strictEqual(U.convert("1 acre to m2").text, "4046.86 m²")
assert.strictEqual(U.convert("1 gal to l").text, "3.78541 l")
assert.strictEqual(U.convert("10km to mi").text, "6.21371 mi")
assert.strictEqual(U.convert("1,000 m to km").text, "1 km")
assert.strictEqual(U.convert("5 kg to km"), null); assert.strictEqual(U.convert("hello to world"), null)

// dates (fixed "now": Tue 2026-11-17 10:00)
const now = new Date(2026, 10, 17, 10, 0)
assert.strictEqual(D.evaluate("+3d", now).formatted, "Friday, 20 November 2026")
assert.strictEqual(D.evaluate("in 2 weeks", now).formatted, "Tuesday, 1 December 2026")
assert.strictEqual(D.evaluate("3 days ago", now).formatted, "Saturday, 14 November 2026")
assert.strictEqual(D.evaluate("+1 month", now).formatted, "Thursday, 17 December 2026")
assert.strictEqual(D.evaluate("days until 2026-12-25", now).formatted, "38 days")
assert.strictEqual(D.evaluate("days until dec 25", now).formatted, "38 days")
assert.strictEqual(D.evaluate("until 17 nov", now).formatted, "0 days")
assert.strictEqual(D.evaluate("hello world", now), null); assert.strictEqual(D.evaluate("3 days", now), null)
assert.strictEqual(D.timePlace("time in tokyo"), "tokyo"); assert.strictEqual(D.timePlace("new york time"), "new york")
assert.strictEqual(D.timePlace("firefox"), null)

// clean url
let r = C.clean("https://youtu.be/abc?si=XYZ&t=5&utm_source=x#frag")
assert.strictEqual(r.url, "https://youtu.be/abc?t=5#frag"); assert.deepStrictEqual(r.removed, ["si", "utm_source"])
assert.strictEqual(C.clean("https://example.com/?fbclid=1").url, "https://example.com/")
assert.strictEqual(C.clean("https://example.com/?a=1").removed.length, 0)
assert.strictEqual(C.clean("not a url"), null); assert.strictEqual(C.clean("https://x.com/a b"), null)

// emoji
assert(E.count > 300, "count " + E.count)
assert.strictEqual(E.search("rocket")[0].emoji, "🚀"); assert.strictEqual(E.search("fire")[0].emoji, "🔥")
assert.strictEqual(E.search("zzzzqq").length, 0)

// ipc parse
const acts = A.parse("target vors-tools\n  function portsList(): string\n  function portKill(pid: int, force: bool): string\ntarget lock\n  function lock(): string\ntarget vors\n  function reload(): string\n")
assert.deepStrictEqual(acts.map(a => a.target + "." + a.fn), ["vors-tools.portsList", "vors.reload"])
console.log("all launcher tests passed")
