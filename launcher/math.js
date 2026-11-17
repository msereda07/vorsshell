.pragma library
// Safe expression evaluator (recursive descent, no eval). + - * / ^ % ( ) , functions, constants.
var FUNCS = { sqrt: Math.sqrt, sin: Math.sin, cos: Math.cos, tan: Math.tan, log: Math.log10, ln: Math.log, abs: Math.abs, round: Math.round, floor: Math.floor, ceil: Math.ceil }
var CONSTS = { pi: Math.PI, e: Math.E }

// -> number, or null when the text is not a pure arithmetic expression (needs an operator/function/paren).
function evaluate(text) {
    var s = String(text).toLowerCase().replace(/×/g, "*").replace(/÷/g, "/").replace(/\*\*/g, "^").replace(/\s+/g, "")
    if (!s || s.length > 120 || !/[-+*\/^%()]|[a-z]/.test(s.replace(/^-?[\d.]+$/, ""))) return null
    var i = 0, ops = 0
    function fail() { throw 0 }
    function peek() { return s.charAt(i) }
    function number() {
        var m = /^(\d+\.?\d*|\.\d+)(e[+-]?\d+)?/.exec(s.slice(i))
        if (!m) fail()
        i += m[0].length
        return parseFloat(m[0])
    }
    function atom() {
        var c = peek()
        if (c === "(") { i++; var v = expr(); if (peek() !== ")") fail(); i++; return v }
        if (/[a-z]/.test(c)) {
            var m = /^[a-z]+/.exec(s.slice(i))[0]
            i += m.length
            if (m in CONSTS) return CONSTS[m]
            if (!(m in FUNCS) || peek() !== "(") fail()
            i++; ops++
            var a = expr(); if (peek() !== ")") fail(); i++
            return FUNCS[m](a)
        }
        return number()
    }
    function power() {
        var b = atom()
        if (peek() === "^") { i++; ops++; return Math.pow(b, unary()) }
        return b
    }
    function unary() {
        if (peek() === "-") { i++; return -unary() }
        if (peek() === "+") { i++; return unary() }
        return power()
    }
    function term() {
        var v = unary()
        while (peek() === "*" || peek() === "/" || peek() === "%") {
            var o = s.charAt(i++); ops++
            var r = unary()
            v = o === "*" ? v * r : o === "/" ? v / r : v % r
        }
        return v
    }
    function expr() {
        var v = term()
        while (peek() === "+" || peek() === "-") {
            var o = s.charAt(i++); ops++
            var r = term()
            v = o === "+" ? v + r : v - r
        }
        return v
    }
    try {
        var res = expr()
        if (i !== s.length || !isFinite(res)) return null
        // a lone number or "(5)" is not a calculation worth an answer row
        return ops > 0 ? res : null
    } catch (e) {
        return null
    }
}

function format(n) {
    if (Math.abs(n) >= 1e15 || (n !== 0 && Math.abs(n) < 1e-9)) return n.toExponential(8).replace(/\.?0+e/, "e")
    return String(parseFloat(n.toPrecision(12)))
}

if (typeof module !== "undefined") module.exports = { evaluate: evaluate, format: format }
