.pragma library
// Port of the URL cleaner in features/UtilitiesDaemon.qml (same parameter lists).
var tracked = ["fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "mc_cid", "mc_eid", "igshid", "twclid", "ttclid", "li_fat_id", "mkt_tok", "_hsenc", "_hsmi", "__twitter_impression", "fb_action_ids", "fb_action_types", "fb_source", "mibextid"]
var tw = ["s", "t", "cn", "src", "refsrc", "ref_src", "ref_url"]
var hostTracked = {
    "youtube.com": ["si", "pp", "feature", "kw"], "youtu.be": ["si", "pp", "feature", "kw"],
    "twitter.com": tw, "x.com": tw, "instagram.com": ["igsh"], "spotify.com": ["si"],
    "reddit.com": ["correlation_id", "ref_campaign", "ref_source", "rdt", "share_id", "_branch_match_id", "$deep_link", "$3p", "$original_url"],
    "tiktok.com": ["u_code", "preview_pb", "_d", "_t", "_r", "timestamp", "user_id", "share_app_name", "share_iid"],
    "bilibili.com": ["spm_id_from", "from_spmid", "from_source", "share_source", "share_from", "share_medium", "share_plat", "share_tag", "share_session_id", "msource", "refer_from", "seid", "unique_k", "vd_source", "plat_id", "buvid", "bbid", "up_id", "is_story_h5", "timestamp", "ts", "visit_id", "session_id", "broadcast_type", "is_room_feed"],
    "xiaohongshu.com": ["xhsshare", "author_share", "xsec_source", "share_from_user_hidden", "shareredid", "share_id", "exsource", "app_version", "app_platform", "apptime", "appuid"]
}

// -> {url, removed:[names]} or null when text is not a single http(s) URL.
function clean(text, extra) {
    var t = String(text).trim()
    var m = /^https?:\/\/(?:[^\/?#@]*@)?(\[[^\]]*\]|[^\/?#:]+)/i.exec(t)
    if (!m || /\s/.test(t)) return null
    var host = m[1].toLowerCase()
    var hashAt = t.indexOf("#")
    var body = hashAt < 0 ? t : t.slice(0, hashAt)
    var frag = hashAt < 0 ? "" : t.slice(hashAt)
    var q = body.indexOf("?")
    if (q < 0) return { url: t, removed: [] }
    var ex = (extra || []).map(function (x) { return x.toLowerCase() })
    var perHost = []
    Object.keys(hostTracked).forEach(function (h) { if (host === h || host.endsWith("." + h)) perHost = perHost.concat(hostTracked[h]) })
    var removed = []
    var kept = body.slice(q + 1).split("&").filter(function (pair) {
        var n = pair.split("=")[0]
        try { n = decodeURIComponent(n) } catch (e) {}
        var l = n.toLowerCase()
        if (!(l.indexOf("utm_") === 0 || tracked.indexOf(l) >= 0 || ex.indexOf(l) >= 0 || perHost.indexOf(l) >= 0)) return true
        if (removed.indexOf(n) < 0) removed.push(n)
        return false
    })
    if (!removed.length) return { url: t, removed: [] }
    return { url: body.slice(0, q) + (kept.length ? "?" + kept.join("&") : "") + frag, removed: removed }
}

if (typeof module !== "undefined") module.exports = { clean: clean }
