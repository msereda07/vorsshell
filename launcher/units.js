.pragma library
// Unit conversion: "10 km in mi", "5 kg to lb", "100 f to c". Factors are to the family base unit.
var T = {} // unit name -> [family, factor, symbol]
function add(family, names, factor, sym) { names.split(" ").forEach(function (n) { T[n] = [family, factor, sym] }) }
add("len", "mm millimeter millimeters millimetre millimetres", 0.001, "mm")
add("len", "cm centimeter centimeters centimetre centimetres", 0.01, "cm")
add("len", "m meter meters metre metres", 1, "m")
add("len", "km kilometer kilometers kilometre kilometres", 1000, "km")
add("len", "in inch inches \"", 0.0254, "in")
add("len", "ft foot feet '", 0.3048, "ft")
add("len", "yd yard yards", 0.9144, "yd")
add("len", "mi mile miles", 1609.344, "mi")
add("len", "nmi", 1852, "nmi")
add("mass", "mg milligram milligrams", 1e-6, "mg")
add("mass", "g gram grams", 0.001, "g")
add("mass", "kg kilogram kilograms kilo kilos", 1, "kg")
add("mass", "t ton tons tonne tonnes", 1000, "t")
add("mass", "oz ounce ounces", 0.028349523125, "oz")
add("mass", "lb lbs pound pounds", 0.45359237, "lb")
add("mass", "st stone", 6.35029318, "st")
add("data", "b byte bytes", 1, "B")
add("data", "bit bits", 0.125, "bit")
add("data", "kb kilobyte kilobytes", 1e3, "kB")
add("data", "mb megabyte megabytes", 1e6, "MB")
add("data", "gb gigabyte gigabytes", 1e9, "GB")
add("data", "tb terabyte terabytes", 1e12, "TB")
add("data", "kib kibibyte kibibytes", 1024, "KiB")
add("data", "mib mebibyte mebibytes", 1048576, "MiB")
add("data", "gib gibibyte gibibytes", 1073741824, "GiB")
add("data", "tib tebibyte tebibytes", 1099511627776, "TiB")
add("time", "ms millisecond milliseconds", 0.001, "ms")
add("time", "s sec secs second seconds", 1, "s")
add("time", "min mins minute minutes", 60, "min")
add("time", "h hr hrs hour hours", 3600, "h")
add("time", "d day days", 86400, "d")
add("time", "wk wks week weeks", 604800, "wk")
add("time", "yr yrs year years", 31557600, "yr")
add("speed", "m/s mps", 1, "m/s")
add("speed", "km/h kmh kph", 1 / 3.6, "km/h")
add("speed", "mph mi/h", 0.44704, "mph")
add("speed", "kn kt knot knots", 1852 / 3600, "kn")
add("speed", "ft/s fps", 0.3048, "ft/s")
add("area", "mm2 sqmm", 1e-6, "mm²")
add("area", "cm2 sqcm", 1e-4, "cm²")
add("area", "m2 sqm", 1, "m²")
add("area", "km2 sqkm", 1e6, "km²")
add("area", "ha hectare hectares", 1e4, "ha")
add("area", "in2 sqin", 0.00064516, "in²")
add("area", "ft2 sqft", 0.09290304, "ft²")
add("area", "mi2 sqmi", 2589988.110336, "mi²")
add("area", "acre acres", 4046.8564224, "acre")
add("vol", "ml milliliter milliliters millilitre millilitres", 0.001, "ml")
add("vol", "l liter liters litre litres", 1, "l")
add("vol", "m3", 1000, "m³")
add("vol", "tsp teaspoon teaspoons", 0.00492892159375, "tsp")
add("vol", "tbsp tablespoon tablespoons", 0.01478676478125, "tbsp")
add("vol", "floz", 0.0295735295625, "fl oz")
add("vol", "cup cups", 0.2365882365, "cup")
add("vol", "pt pint pints", 0.473176473, "pt")
add("vol", "qt quart quarts", 0.946352946, "qt")
add("vol", "gal gallon gallons", 3.785411784, "gal")
add("temp", "c celsius °c", 0, "°C")
add("temp", "f fahrenheit °f", 0, "°F")
add("temp", "k kelvin", 0, "K")

var CONN = ["to", "in", "into", "as", "->", "→", ">"]

function toBase(v, name) { // temperature -> kelvin
    var s = T[name][2]
    return s === "°C" ? v + 273.15 : s === "°F" ? (v - 32) * 5 / 9 + 273.15 : v
}
function fromBase(k, name) {
    var s = T[name][2]
    return s === "°C" ? k - 273.15 : s === "°F" ? (k - 273.15) * 9 / 5 + 32 : k
}
function num(t) {
    if (/^-?\d{1,3}(,\d{3})+(\.\d+)?$/.test(t)) t = t.replace(/,/g, "")
    else t = t.replace(",", ".")
    return /^-?(\d+\.?\d*|\.\d+)$/.test(t) ? parseFloat(t) : null
}
function fmt(v, temp) {
    if (v === 0) return "0"
    var a = Math.abs(v)
    var p = a < 0.001 ? 4 : 6
    if (temp) return String(parseFloat(v.toFixed(2)))
    if (a >= 1e12 || a < 1e-6) return v.toExponential(4)
    return String(parseFloat(v.toPrecision(p)))
}

// -> {text: "6.2137 mi", value} or null
function convert(input) {
    var words = String(input).toLowerCase().trim().replace(/\s+/g, " ").replace(/^(-?[\d.,]+)([^\d.,\s-].*)$/, "$1 $2").split(" ")
    if (words.length < 3 || words.length > 8) return null
    for (var p = words.length - 2; p >= 1; p--) {
        if (CONN.indexOf(words[p]) < 0) continue
        var target = words.slice(p + 1).join(" ")
        var src = words.slice(0, p)
        var v = num(src[0])
        var from = src.slice(1).join(" ")
        if (v === null || !T[from] || !T[target] || T[from][0] !== T[target][0]) continue
        var r
        if (T[from][0] === "temp") r = fromBase(toBase(v, from), target)
        else r = v * T[from][1] / T[target][1]
        if (!isFinite(r)) continue
        return { text: fmt(r, T[from][0] === "temp") + " " + T[target][2], value: r }
    }
    return null
}

if (typeof module !== "undefined") module.exports = { convert: convert }
