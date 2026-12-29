--!nonstrict
-- What plays, on this computer or on the phone, and the synced lyrics of it.
--
-- The service calls `feed()` and publishes state `player` (the track) and `player_lyrics` (its lines).
-- layer_player.luau draws both: a pill on each side of the main one, which gather into a card.
--
-- The phone's player comes from TwinDesk's "Audio sync" plugin through the IPC event `phone-media`.

local common = require("./common.luau")
local S = require("./settings.luau")

local M = {}

local PAUSED_MS = 5 * 60000 -- how long a paused track stays in the bar
local OFF_MS = 4000 -- lyrics of a version that is longer or shorter than this run out of step

-- ── Where the pills are ──────────────────────────────────────────────────────

M.GAP = 8 -- between the pills
M.CARD_W = 452
M.OPEN_MS, M.LEAVE_MS = 80, 220

-- Top and height of the main pill on the screen, or nil when the bar is not at the top.
function M.pillRow(): (number?, number)
  local h = common.capsuleHeight()
  if (noctalia.getSetting("bar.default.position") or "top") ~= "top" then
    return nil, h
  end
  local thickness = tonumber(noctalia.getSetting("bar.default.thickness")) or 38
  local edge = tonumber(noctalia.getSetting("bar.default.margin_edge")) or 0
  return math.floor(edge + (thickness - h) / 2 + 0.5), h
end

-- ── Text ─────────────────────────────────────────────────────────────────────

-- The host cannot measure text here. Widths of Google Sans Flex, small and medium, in thousandths of the size.
local WIDTH: { [string]: number } = {}
for w, chars in pairs({
  [280] = " 'ijl", [320] = "!,.:;I|", [360] = "()", [400] = "-/\\f", [440] = "1[]rt{}", [480] = "\"*", [520] = "?`sxz",
  [560] = "7JL^vy", [600] = "+2345689<=>FZack~", [640] = "$EPSTehnu", [680] = "0BKRXY_bdgopq", [720] = "#&AUV",
  [760] = "CD", [800] = "HN", [840] = "Gw", [880] = "%OQ", [920] = "@", [960] = "M", [1000] = "Wm",
}) do
  for i = 1, #chars do
    WIDTH[string.sub(chars, i, i)] = w
  end
end

function M.width(text: string, size: number): number
  if not utf8.len(text) then
    return #text * 0.62 * size
  end
  local sum = 0
  for _, code in utf8.codes(text) do
    sum += if code < 128 then (WIDTH[string.char(code)] or 620) elseif code >= 0x2E80 then 1000 else 620
  end
  return sum / 1000 * size
end

function M.clock(ms: number): string
  local s = math.max(0, math.floor(ms / 1000))
  return if s >= 3600 then string.format("%d:%02d:%02d", s // 3600, s // 60 % 60, s % 60) else string.format("%d:%02d", s // 60, s % 60)
end

-- Where the track is now, in milliseconds.
function M.position(t: { [string]: any }, now: number): number
  local ms = t.positionMs + (if t.playing then (now - t.atMs) * t.rate else 0)
  return if t.lengthMs > 0 then common.clamp(ms, 0, t.lengthMs) else math.max(0, ms)
end

-- ── Lyrics ───────────────────────────────────────────────────────────────────

local NOISE = { "official", "video", "audio", "lyric", "visuali", "remaster", "explicit", "%f[%w]feat", "%f[%w]ft%.", "%f[%w]hd%f[%W]", "%f[%w]hq%f[%W]", "%f[%w]4k%f[%W]", "%f[%w]m/?v%f[%W]" }
local BROWSERS = { "firefox", "chrom", "brave", "vivaldi", "opera", "edge", "zen", "librewolf", "floorp", "youtube$" }
local MUSIC_SITES = { "music%.youtube%.", "spotify%.", "soundcloud%.", "tidal%.", "deezer%.", "music%.apple%.", "bandcamp%." }

local function has(text: string, patterns: { string }): boolean
  text = string.lower(text)
  for _, p in ipairs(patterns) do
    if string.find(text, p) then
      return true
    end
  end
  return false
end

-- "Song (Official Video) [4K]" -> "Song"
local function tidy(title: string): string
  local function drop(part: string): string?
    return if has(part, NOISE) then "" else nil
  end
  local t = string.gsub(string.gsub(title, "%b()", drop), "%b[]", drop)
  t = string.gsub(string.gsub(t, "–", "-"), "—", "-")
  return noctalia.string.trim((string.gsub(string.gsub(string.gsub(t, "%s+[fF]eat%.?%s.*$", ""), "%s+[fF]t%.%s.*$", ""), "%s+", " ")))
end

-- What to look up, or nil when it does not look like a song. A browser plays all kinds of videos, and
-- their titles are nobody's business: from there only "Artist - Song", or what a music site plays.
function M.song(t: { [string]: any }): { [string]: string }?
  local artist, title = tostring(t.artist or ""), tidy(tostring(t.title or ""))
  if has(tostring(t.app or ""), BROWSERS) then
    local channel = string.match(artist, "^(.-) %- Topic$") or string.match(artist, "^(.-)VEVO$")
    local left, right = string.match(title, "^(.-) %- (.+)$")
    if left ~= nil then
      artist, title = left, right
    elseif channel ~= nil then
      artist = channel
    elseif not has(tostring(t.url or ""), MUSIC_SITES) and tostring(t.album or "") == "" then
      return nil
    end
  end
  artist = noctalia.string.trim(string.match(artist, "^[^,]+") or "")
  return if artist ~= "" and title ~= "" then { artist = artist, title = title } else nil
end

-- "[01:02.34]text" -> { { ms, text }, ... } in order.
function M.parse(lrc: string): { any }
  local lines, shift = {}, tonumber(string.match(lrc, "%[offset:%s*([+-]?%d+)%s*%]")) or 0
  for raw in string.gmatch(lrc, "[^\r\n]+") do
    local at, rest = {}, raw
    while true do
      local m, s, more = string.match(rest, "^%s*%[(%d+):(%d+%.?%d*)%](.*)$")
      if m == nil then
        break
      end
      table.insert(at, (tonumber(m) :: number * 60 + tonumber(s) :: number) * 1000 - shift)
      rest = more
    end
    local text = noctalia.string.trim((string.gsub(rest, "<%d+:%d+%.?%d*>", "")))
    for _, ms in ipairs(at) do
      table.insert(lines, { ms, text })
    end
  end
  table.sort(lines, function(a, b)
    return a[1] < b[1]
  end)
  return lines
end

-- The line that is sung at `ms`, 0 before the first one.
function M.lineAt(lines: { any }, ms: number): number
  local lo, hi, n = 1, #lines, 0
  while lo <= hi do
    local mid = (lo + hi) // 2
    if lines[mid][1] <= ms then
      n = mid
      lo = mid + 1
    else
      hi = mid - 1
    end
  end
  return n
end

-- The synced lyrics of the version that is as long as this one.
function M.pick(found: any, lengthMs: number): string?
  local best, off = nil, OFF_MS
  for _, r in ipairs(if type(found) == "table" then found else {}) do
    if type(r) == "table" and type(r.syncedLyrics) == "string" and r.syncedLyrics ~= "" then
      local d = if lengthMs > 0 then math.abs((tonumber(r.duration) or 0) * 1000 - lengthMs) else 0
      if d < off then
        best, off = r.syncedLyrics, d
      end
    end
  end
  return best
end

-- ── The service's part ───────────────────────────────────────────────────────

local sources: { [string]: any } = {} -- "pc" and "phone": the last track of each, with `since` it plays or pauses
local shown: { [string]: any }? = nil -- what is in state `player`
local lyrics: { [string]: any } = {} -- lyrics by song, false when there are none
local art: { [string]: any }? = nil -- { url, path } of the last picture that was fetched

local function artPath(url: string): string
  local file = string.match(url, "^file://(/.*)$")
  if file ~= nil then
    return noctalia.string.urlDecode(file)
  elseif not string.find(url, "^https?://") then
    return ""
  elseif art == nil or art.url ~= url then
    local old, path = art, (noctalia.pluginDataDir() or "/tmp") .. "/art-" .. tostring(noctalia.nowMs())
    local mine = { url = url, path = "" }
    art = mine
    noctalia.download(url, path, function(ok)
      if ok and art == mine then
        mine.path = path
      else
        noctalia.removeFile(path)
      end
      if old ~= nil and old.path ~= "" then
        noctalia.removeFile(old.path)
      end
    end)
  end
  return (art :: any).path
end

local function readPc(now: number): { [string]: any }?
  local p = noctalia.mediaPlayer()
  if p == nil or tostring(p.title or "") == "" or p.status == "Stopped" then
    return nil
  end
  return {
    source = "pc",
    player = p.busName,
    app = if p.desktopEntry ~= "" then p.desktopEntry else p.identity,
    title = p.title,
    artist = table.concat(p.artists or {}, ", "),
    album = p.album,
    url = p.url,
    trackId = p.trackId,
    art = artPath(tostring(p.artUrl or "")),
    playing = p.status == "Playing",
    positionMs = p.positionMs,
    atMs = now,
    lengthMs = p.lengthMs,
    rate = if (tonumber(p.rate) or 0) > 0 then p.rate else 1,
  }
end

local function sameSong(a: { [string]: any }?, b: { [string]: any }?): boolean
  return a ~= nil and b ~= nil and a.source == b.source and a.title == b.title and a.artist == b.artist
end

local function keep(source: string, t: { [string]: any }?, now: number)
  local old = sources[source]
  if t ~= nil then
    -- What was already paused when it was first seen is not news.
    t.since = if old ~= nil and old.playing == t.playing then old.since elseif old == nil and not t.playing then -math.huge else now
  end
  sources[source] = t
end

-- The one that plays, the newer one when both do. Otherwise the one that stopped last, for a while.
local function choose(now: number): { [string]: any }?
  local best = nil
  for _, source in ipairs({ "pc", "phone" }) do
    local t = sources[source]
    if t ~= nil and (t.playing or now - t.since < PAUSED_MS) then
      if best == nil or (if t.playing == best.playing then t.since > best.since else t.playing) then
        best = t
      end
    end
  end
  return best
end

local function publishLyrics(t: { [string]: any }?)
  local song = if t ~= nil and S.get("player_lyrics") then M.song(t) else nil
  local key = if song ~= nil then song.artist .. "\n" .. song.title .. "\n" .. math.floor((t :: any).lengthMs / 1000) else ""
  local lines = if key ~= "" then lyrics[key] else nil
  if key ~= "" and lines == nil then
    lyrics[key] = false -- also while it is asked for
    noctalia.http({
      url = "https://lrclib.net/api/search?artist_name=" .. noctalia.string.urlEncode((song :: any).artist) .. "&track_name=" .. noctalia.string.urlEncode((song :: any).title),
    }, function(res)
      if res.ok and res.status == 200 then
        local text = M.pick(noctalia.json.decode(res.body), (t :: any).lengthMs)
        lyrics[key] = if text ~= nil then M.parse(text) else false
        publishLyrics(shown)
      else
        lyrics[key] = nil -- no connection: the next change of the player asks again
      end
    end)
  end
  local old = noctalia.state.get("player_lyrics")
  if (if type(old) == "table" then old.key else "") ~= (if lines then key else "") then
    noctalia.state.set("player_lyrics", if lines then { key = key, lines = lines } else nil)
  end
end

-- Looks at both players and tells the bar what is new. Returns whether something plays.
function M.feed(now: number): boolean
  local on = S.get("player")
  if on then
    keep("pc", readPc(now), now)
  end
  local t = if on then choose(now) else nil
  local old = shown
  local fresh = t == nil or old == nil or not sameSong(t, old) or t.playing ~= old.playing or t.art ~= old.art or t.lengthMs ~= old.lengthMs or t.meta ~= old.meta
    or math.abs(M.position(t, now) - M.position(old, now)) > 400
  if fresh and (t ~= nil or old ~= nil) then
    shown = t
    noctalia.state.set("player", t)
    publishLyrics(t)
  end
  return t ~= nil and t.playing
end

local function phoneMeta(p: { [string]: any }, speakers: { any }): string
  local parts = { tostring(p.speaker or ""), tostring(tonumber(p.volume) or "") }
  for _, s in ipairs(speakers) do
    if type(s) == "table" then
      table.insert(parts, tostring(s.id or "") .. "=" .. tostring(s.name or ""))
    end
  end
  return table.concat(parts, "\1")
end

-- One message of the phone's player: see `phone` in the TwinDesk plugin. Only shown while the
-- phone's sound is redirected to this computer (`here = true`).
function M.phone(payload: string)
  local p, now = noctalia.json.decode(payload), noctalia.nowMs()
  local t = nil
  if type(p) == "table" and p.here == true and tostring(p.title or "") ~= "" then
    local speakers = if type(p.speakers) == "table" then p.speakers else {}
    t = {
      source = "phone",
      app = tostring(p.app or ""),
      title = tostring(p.title),
      artist = tostring(p.artist or ""),
      album = tostring(p.album or ""),
      art = tostring(p.art or ""),
      playing = p.playing == true,
      positionMs = tonumber(p.position) or 0,
      atMs = now,
      lengthMs = tonumber(p.duration) or 0,
      rate = 1,
      meta = phoneMeta(p, speakers),
      here = true, -- its sound comes out of this computer
      speakers = speakers,
      speaker = p.speaker,
      volume = tonumber(p.volume),
    }
  end
  keep("phone", t, now)
end

local function toPhone(cmd: { [string]: any }): { string }
  return { "python3", "-I", (noctalia.pluginDir() or ".") .. "/scripts/pill-tool", "phone", noctalia.json.encode(cmd) or "{}" }
end

-- A moved slider sends many values: one at a time, and only the last of those that wait.
local setting, waiting = false, nil :: { string }?
local function setVolume(argv: { string })
  if setting then
    waiting = argv
    return
  end
  setting = true
  noctalia.runAsync(argv, function()
    local last = waiting
    setting, waiting = false, nil
    if last ~= nil then
      setVolume(last)
    end
  end)
end

-- A button of the card. `then_` runs once the player has heard it.
function M.act(args: { [string]: any }, then_: () -> ())
  local t = shown
  local act = tostring(args.act)
  if t == nil then
    return
  elseif act == "volume" then
    local v = common.clamp(tonumber(args.value) or 0, 0, 1)
    setVolume(if t.here then toPhone({ act = act, value = v }) else { "wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", string.format("%.2f", v) })
    return
  elseif t.source == "phone" then
    noctalia.runAsync(toPhone({ act = act, value = args.value }))
    return
  end
  if act == "seek" then
    noctalia.runAsync({
      "busctl", "--user", "call", t.player, "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player", "SetPosition", "ox",
      t.trackId, tostring(math.floor((tonumber(args.value) or 0) * 1000)),
    }, then_)
  elseif act == "toggle" or act == "next" or act == "previous" then
    noctalia.runAsync({ "noctalia", "msg", "media", act }, then_)
  end
end

-- The service starts: the phone's player has to say again what it plays.
function M.start()
  for _, name in ipairs(noctalia.listDir(noctalia.pluginDataDir() or "") or {}) do
    if string.match(name, "^art%-%d+$") then
      noctalia.removeFile(noctalia.pluginDataDir() .. "/" .. name)
    end
  end
  noctalia.state.set("player", nil)
  noctalia.state.set("player_lyrics", nil)
  noctalia.runAsync(toPhone({ act = "hello" }))
end

return M
