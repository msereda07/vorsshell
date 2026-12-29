--!nonstrict
-- What plays: a pill left of the main one (picture, title, artist) and one right of it (the line that is
-- sung). With the pointer on any of the three they gather into a card below the main pill.
--
-- The layer lies over the bar and lets the pointer through, except while the card is open. At rest two
-- small invisible layers (layer_player_left/right.luau) report the pointer on the side pills, and
-- island.luau that on the main one. The card covers the main pill, so it shows a copy of it: the island
-- sends what it draws (state `pill_mirror`), and gets the pointer and the clicks back (`pill_mirror_act`).
--
-- Performance notes:
-- - Every label and glyph keeps a fixed fontSize/size and maxWidth during animations, so Noctalia's
--   Pango/Cairo text and glyph caches hit 100% of frames instead of re-rasterizing per frame.
-- - Album art stays fixed at 62x62 and animates via GPU scaleX/scaleY, so AsyncTextureCache never
--   re-decodes the image mid-animation.
-- - Frame ticks run strictly while springs are moving; hover dwell, leave delays, clock seconds and
--   next-lyric wakes use exact-deadline update timers instead of spinning at monitor refresh rate.

local common = require("./lib/common.luau")
local P = require("./lib/player.luau")
local S = require("./lib/settings.luau")
local V = require("./lib/pill_view.luau")

local W, H = 1240, 340 -- as in plugin.toml
local ART, CARD_ART, PAD = 22, 62, 6
local ART_SCALE = ART / CARD_ART
local SOUGHT_MS = 2000 -- until the player must have gone to the new second
local LOST_MS = 5000 -- a slider keeps the pointer to itself, so it is not known to be gone for a while
local PROBE_MS = 30 -- dwell before asking whether another panel is open, so quick crossings spawn nothing
local FAR = 400 -- how the way to the card is counted, in the pixels V.spring works with

local here = layer.outputName()
local track: { [string]: any }? = nil -- the last one, also while its pill goes
local lyrics: { any }? = nil -- its lines, also while they go
local playing = noctalia.state.get("player") -- nil when nothing does
local hasLyrics = false

local way, left, right = { at = 0, speed = 0 }, { at = 0, speed = 0 }, { at = 0, speed = 0 } -- 0 to FAR
local leftW, rightW, sung = { at = 0, speed = 0 }, { at = 0, speed = 0 }, { at = 0, speed = 0 }
local aside = { at = 0, speed = 0 } -- how far they make room for a message or the shelf

local on: { [string]: boolean } = {} -- the parts of the card under the pointer
local outside = false -- it was last seen next to the card
local pointedState: { [string]: boolean } = { player_left = false, player_right = false, player_main = false }
local msgOpen = noctalia.state.get("pill_message_open") == true
local shelfOpen = noctalia.state.get("pill_shelf_open") == true
local pillWidthNow = tonumber(noctalia.state.get("pill_width_now")) or tonumber(noctalia.state.get("pill_width")) or 112

local open = false
local pinned = false
local panelState = "idle" -- "idle" | "asking" | "free" | "blocked"
local sinceMs, sinceWant = 0, false
local volume: number? = nil
local volumeFetched = false
local volumeFetching = false
local drag: { [string]: number } = {} -- where the pointer moved the sliders
local given: { [string]: number } = {} -- and where the card put them

local lastMs, ticking, wasMoving = noctalia.nowMs(), false, false
local updateMs = -1
local lastRenderedSec, lastRenderedLine = -1, -1
local hitLeft, hitRight = "", ""
local leftShown, rightShown = false, false
local surfClickThrough, surfW, surfH = true, W, H

-- Cached layout & text metrics
local barTop: number?, barH: number = nil, 34
local outW, most, outWFound = W, 340, false
local transMs = 240
local mTitle, mArtist, mMost = "", "", 0
local titleW, artistW, wantLeft = 0, 0, 0
local mLine, mLyrics, mLineMost = -1, nil :: any, 0
local wantRight = 60

-- Cached mirrored pill tree (rebuilt only when `pill_mirror` changes)
local mirrorW = 112
local mirrorNode: any = nil

local render: () -> ()
local decide: (now: number) -> boolean
local armTimer: (now: number) -> ()

local function send(act: string, value: any?)
  common.sendServiceCmd("player", { act = act, value = value })
end

local function refreshLayout()
  barTop, barH = P.pillRow()
  outW = W
  outWFound = false
  for _, o in ipairs(noctalia.outputs() or {}) do
    if o.name == here then
      outW = o.width
      outWFound = true
      break
    end
  end
  most = common.clamp(outW * 0.16, 140, 340)
end

local function words(i: number): string
  local l = if lyrics ~= nil then lyrics[i] else nil
  return if l ~= nil and l[2] ~= "" then l[2] else "♪"
end

local function trackMetrics(t: { [string]: any })
  if t.title == mTitle and t.artist == mArtist and most == mMost then
    return
  end
  mTitle, mArtist, mMost = t.title, t.artist, most
  local room = most - PAD - ART - 8 - 13
  titleW = math.min(P.width(t.title, 13) + 3, room)
  artistW = math.min(P.width(t.artist, 12) + 3, room - titleW - 7)
  artistW = if t.artist ~= "" and artistW >= 36 then artistW else 0
  wantLeft = PAD + ART + 8 + titleW + (if artistW > 0 then 7 + artistW else 0) + 13
end

local function lyricMetrics(line: number)
  if line == mLine and lyrics == mLyrics and most == mLineMost then
    return
  end
  mLine, mLyrics, mLineMost = line, lyrics, most
  wantRight = math.min(P.width(words(line), 13) + 3 + 28, most)
end

-- ── Open or not ──────────────────────────────────────────────────────────────

local function wants(): boolean
  if playing == nil or msgOpen or shelfOpen then
    return false
  end
  if pinned then
    return true
  end
  for key, v in pairs(on) do
    if v and key ~= "outside" then
      return true
    end
  end
  return pointedState.player_left or pointedState.player_right or pointedState.player_main
end

local function syncSurface(ct: boolean, w: number, h: number)
  if ct == surfClickThrough and w == surfW and h == surfH then
    return
  end
  surfClickThrough, surfW, surfH = ct, w, h
  noctalia.layer.configure("player", { clickThrough = ct, width = w, height = h })
end

local function scheduleVisual(visual: boolean)
  local now = noctalia.nowMs()
  local changed = decide(now)
  if ticking then
    -- onFrameTick will draw on the very next vsync; avoid duplicate renders within one frame.
    return
  end
  if changed or visual then
    render()
  else
    armTimer(now)
  end
end

local function fetchVolume()
  if volumeFetching then
    return
  end
  volumeFetching = true
  noctalia.runAsync({ "wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@" }, function(res)
    volumeFetching = false
    local v = tonumber(string.match(res.stdout or "", "Volume: ([%d.]+)"))
    if v ~= nil then
      volume = v
      volumeFetched = true
      if open and drag.volume == nil then
        scheduleVisual(true)
      end
    end
  end)
end

local function setOpen(v: boolean)
  if open == v then
    return
  end
  open = v
  if v then
    syncSurface(false, surfW, surfH)
    noctalia.state.set("player_open", here)
    if playing ~= nil and playing.source == "pc" then
      fetchVolume()
    end
  else
    syncSurface(true, W, H)
    noctalia.state.set("player_open", nil)
    on = {}
    outside = false
    drag = {}
  end
end

-- Not over a panel the user has open: only one of the two can grow out of the pill.
-- Probed early during the hover dwell so the answer (and initial PC volume) are already ready at OPEN_MS.
local function askPanel()
  panelState = "asking"
  if playing ~= nil and playing.source == "pc" and not volumeFetched then
    fetchVolume()
  end
  noctalia.runAsync({ "noctalia", "msg", "status" }, function(res)
    local status = if res.exitCode == 0 then noctalia.json.decode(res.stdout or "") else nil
    panelState = if type(status) == "table" and status.panelOpen == true then "blocked" else "free"
    local now = noctalia.nowMs()
    if decide(now) and not ticking then
      render()
    else
      armTimer(now)
    end
  end, 2000)
end

decide = function(now: number): boolean
  local wasOpen = open
  if playing == nil then
    pinned = false
  end
  local want = wants()
  if want ~= sinceWant then
    if want and now - sinceMs >= P.LEAVE_MS then
      panelState = "idle"
    end
    sinceWant, sinceMs = want, now
  end
  local for_ = now - sinceMs
  if want and not open then
    if pinned and panelState ~= "blocked" then
      setOpen(true)
    else
      if panelState == "idle" and for_ >= PROBE_MS then
        askPanel()
      end
      if panelState == "free" and for_ >= P.OPEN_MS then
        setOpen(true)
      end
    end
  elseif not want and open then
    local leave = if outside then P.LEAVE_MS else LOST_MS
    if playing == nil or for_ >= leave then
      setOpen(false)
    end
  end
  if open and (panelState == "blocked" or msgOpen or shelfOpen) then
    setOpen(false)
  end
  return open ~= wasOpen
end

local function setInterval(ms: number)
  if ms ~= updateMs then
    updateMs = ms
    noctalia.setUpdateInterval(ms)
  end
end

armTimer = function(now: number)
  if ticking then
    setInterval(1000) -- onFrameTick drives every animated frame
    return
  end
  local nextMs = 5000
  local want = wants()
  if want and not open then
    if panelState == "idle" then
      nextMs = math.min(nextMs, math.max(16, PROBE_MS - (now - sinceMs)))
    elseif panelState == "free" then
      nextMs = math.min(nextMs, math.max(16, P.OPEN_MS - (now - sinceMs)))
    end
  elseif not want and open then
    local leave = if outside then P.LEAVE_MS else LOST_MS
    nextMs = math.min(nextMs, math.max(16, leave - (now - sinceMs)))
  end
  local t = track
  if t ~= nil and t.playing then
    local at = P.position(t, now)
    if open and t.lengthMs > 0 then
      local remSec = math.ceil((1000 - (at % 1000)) / t.rate)
      nextMs = math.min(nextMs, common.clamp(remSec, 25, 1000))
    end
    if drag.sought ~= nil then
      nextMs = math.min(nextMs, math.max(25, SOUGHT_MS - (now - drag.sought)))
    end
    if hasLyrics and lyrics ~= nil then
      local idx = P.lineAt(lyrics, at)
      local nxt = lyrics[idx + 1]
      if nxt ~= nil then
        local rem = math.ceil((nxt[1] - at) / t.rate)
        nextMs = math.min(nextMs, common.clamp(rem, 25, 2000))
      end
    end
  elseif open and drag.sought ~= nil then
    nextMs = math.min(nextMs, math.max(25, SOUGHT_MS - (now - drag.sought)))
  end
  setInterval(nextMs)
end

-- Every part that takes the pointer says so: only the innermost one under it hears of it.
local reportFns: { [string]: (any) -> () } = {}
local function reports(key: string): (any) -> ()
  local fn = reportFns[key]
  if fn == nil then
    local visual = key ~= "outside" and key ~= "from-left" and key ~= "from-right" and key ~= "card" and key ~= "pill"
    fn = function(entered)
      local v = tostring(entered) == "true"
      if on[key] == v then
        return
      end
      on[key] = v
      if v then
        outside = key == "outside"
      end
      scheduleVisual(visual)
    end
    reportFns[key] = fn
  end
  return fn
end

-- ── Drawing ──────────────────────────────────────────────────────────────────

-- The host tells of every new value, also of the ones it gets from here.
local function slider(key: string, max: number, value: number, moved: (number) -> (), done: (() -> ())?): any
  given[key] = math.floor(value + 0.5)
  return ui.slider({ key = key, min = 0, max = max, step = 1, value = given[key], controlSize = "sm", flexGrow = 1, onDragEnd = done, onChange = function(text)
    local v = tonumber(text) or 0
    if v ~= given[key] then
      sinceMs = noctalia.nowMs()
      moved(v)
      if not ticking then
        render()
      end
    end
  end })
end

local nodes: { any } = {}
local above = 0

-- Everything lies in one column and is moved to its place from there.
local function put(make: (any, any) -> any, x: number, y: number, w: number, h: number, props: { [string]: any }, children: { any }?)
  props.width, props.height, props.translateX, props.translateY = w, h, x, y - above
  above += h
  table.insert(nodes, make(props, children))
end

local function mix(a: number, b: number, t: number): number
  return a + (b - a) * t
end

local function chip(key: string, glyph: string, text: string, act: string): any
  return ui.row({ key = key, height = 30, paddingH = 11, gap = 6, radius = 15, align = "center", fill = if on[key] then "surface_container_highest" else "surface_container_high", onClick = function()
    send(act)
  end, onHover = reports(key) }, {
    ui.glyph({ key = "ico", name = glyph, size = 14, color = "on_surface" }),
    ui.label({ key = "lbl", text = text, fontSize = 12, fontWeight = "medium", color = "on_surface", maxLines = 1, maxWidth = 130 }),
  })
end

local function button(key: string, glyph: string, x: number, y: number, size: number, show: number, act: string)
  local main = key == "play"
  put(ui.row, x, y, size, size, {
    key = key,
    radius = size / 2,
    align = "center",
    justify = "center",
    opacity = show,
    fill = if main then (if on[key] then "primary/0.85" else "primary") elseif on[key] then "surface_container_highest" else "surface_container_highest/0",
    onClick = function()
      send(act)
    end,
    onHover = reports(key),
  }, { ui.glyph({ key = "ico", name = glyph, size = if main then 20 else 18, color = if main then "on_primary" else "on_surface" }) })
end

local function tellPill(act: any, a: any?, b: any?)
  noctalia.state.set("pill_mirror_act", { output = here, act = act, args = { a, b }, at = noctalia.nowMs() })
end

-- The main pill, as the island draws it. Its callbacks are numbers here.
local function mirrored(node: any): any
  local copy = table.clone(node)
  copy.props = table.clone(node.props or {})
  for name, v in pairs(copy.props) do
    if type(v) == "table" and v.act ~= nil then
      copy.props[name] = function(a, b)
        tellPill(v.act, a, b)
      end
    end
  end
  copy.children = {}
  for i, child in ipairs(node.children or {}) do
    copy.children[i] = mirrored(child)
  end
  return copy
end

local function cacheMirror(v: any)
  if type(v) == "table" and v.output == here and type(v.tree) == "table" then
    mirrorW = tonumber(v.w) or 112
    mirrorNode = mirrored(v.tree)
  elseif v == nil then
    mirrorNode = nil
  end
end

local pillClick = function()
  pinned = false
  panelState = "blocked" -- it opens a panel, and only one of the two can be there
  tellPill("click")
  scheduleVisual(false)
end

local togglePin = function()
  pinned = not pinned
  if pinned then
    outside = false
  end
  scheduleVisual(true)
end

local pillHover = function(entered)
  tellPill("over", tostring(entered) == "true")
  reports("pill")(entered)
end

render = function()
  local now = noctalia.nowMs()
  local ms = if wasMoving then common.clamp(now - lastMs, 0, 50) else 0
  lastMs = now
  if not outWFound then
    refreshLayout()
  end
  local top, h = barTop, barH
  if top == nil then
    layer.render(ui.column({ key = "empty" }, {}))
    wasMoving = false
    if ticking then
      ticking = false
      layer.setNeedsFrameTick(false)
    end
    setInterval(5000)
    return
  end
  decide(now)

  if playing ~= nil then
    if track == nil or track.title ~= playing.title or track.artist ~= playing.artist then
      drag = {}
    end
    track = playing
  end
  local t = track
  if t == nil then
    layer.render(ui.column({ key = "empty" }, {}))
    wasMoving = false
    if ticking then
      ticking = false
      layer.setNeedsFrameTick(false)
    end
    setInterval(5000)
    return
  end

  -- Sizes at rest (cached per track / lyric line)
  local pillW = pillWidthNow
  local panel = msgOpen or shelfOpen
  trackMetrics(t)
  local at = P.position(t, now)
  local line = if lyrics ~= nil then P.lineAt(lyrics, at) else 0
  lyricMetrics(line)
  lastRenderedSec = math.floor(at / 1000)
  lastRenderedLine = line

  -- Movement. A pill that was not there starts at its place and grows away from the main one.
  if left.at == 0 then
    leftW.at = h
  end
  if right.at == 0 then
    rightW.at, sung.at = h, line * 100
  elseif math.abs(sung.at - line * 100) > 300 then
    sung.at = line * 100 -- a jump, not the next line
  end
  local dur = transMs
  local moving = V.spring(way, if open then FAR else 0, ms, dur)
  moving = V.spring(aside, if panel then math.max(0, common.MESSAGE_W - pillW) else 0, ms, dur) or moving
  moving = V.spring(left, if playing ~= nil then FAR else 0, ms, dur) or moving
  local sings = playing ~= nil and hasLyrics and (t.playing or open) -- paused, only the card has them
  moving = V.spring(right, if sings then FAR else 0, ms, dur) or moving
  moving = V.spring(leftW, if left.at > 0 then wantLeft else h, ms, dur) or moving
  moving = V.spring(rightW, if right.at > 0 then wantRight else h, ms, dur) or moving
  moving = V.spring(sung, line * 100, ms, dur) or moving
  local p, l, r = way.at / FAR, left.at / FAR, right.at / FAR

  -- The card. While pinned and settled, shrink the layer to the exact card bounds so clicks outside pass through.
  local vol = if t.here then t.volume elseif t.source == "pc" then volume else nil
  local foot = vol ~= nil or t.here == true
  local cardW = P.CARD_W
  local targetCardH = 158 + (if sings then 82 else 0) + (if foot then 46 else 0)
  local needH = math.ceil(top + targetCardH + 2)
  if open and pinned then
    if surfW == cardW then
      syncSurface(false, cardW, if moving then math.max(surfH, needH) else needH)
    elseif not moving and p >= 0.999 then
      syncSurface(false, cardW, needH)
    else
      syncSurface(false, W, H)
    end
  else
    syncSurface(not open, W, H)
  end

  local stageW, stageH = surfW, surfH
  local mid = stageW / 2
  local cardH = mix(h, 158 + 82 * r + (if foot then 46 else 0), p)
  local cx, cy = mid - cardW / 2, top

  nodes, above = {}, 0
  local half = (pillW + aside.at) / 2 + P.GAP
  local lx, rx = mid - half - leftW.at, mid + half
  if open and not pinned then
    -- The only way out leads over this, so it tells when the pointer is gone.
    put(ui.box, 0, 0, stageW, stageH, { key = "outside", onHover = reports("outside") })
    -- The side pills leave the pointer behind when they go; their place still counts.
    put(ui.box, lx, top, leftW.at, h, { key = "from-left", onHover = reports("from-left") })
    if r > 0 then
      put(ui.box, rx, top, rightW.at, h, { key = "from-right", onHover = reports("from-right") })
    end
  end

  -- Side pills glide into the card and fade out as the unified card takes over (no 3x box overdraw at rest).
  local sideFade = 1 - p
  local function side(key: string, x: number, w: number, show: number)
    local alpha = show * sideFade
    if alpha > 0.005 then
      put(ui.box, mix(x, cx, p), top, mix(w, cardW, p), cardH, {
        key = key,
        radius = mix(h / 2, 26, p),
        fill = "surface_container/0.88",
        border = "outline_variant",
        borderWidth = 1,
        opacity = alpha,
      })
    end
  end
  side("left", lx, leftW.at, l)
  side("right", rx, rightW.at, r)
  if p > 0 then
    local w = mix(pillW, cardW, p)
    put(ui.column, mid - w / 2, cy, w, cardH, {
      key = "card",
      radius = mix(h / 2, 26, p),
      fill = "surface_container/0.97",
      border = "outline_variant",
      borderWidth = 1,
      opacity = common.clamp(p * 3, 0, 1),
      onHover = reports("card"),
    })
    if mirrorNode ~= nil then
      put(ui.row, mid - mirrorW / 2, cy, mirrorW, h, {
        key = "pill",
        opacity = common.clamp(p * 6, 0, 1),
        onClick = pillClick,
        onHover = pillHover,
      }, { mirrorNode })
    end
  end

  -- Album art stays at fixed 62x62 and scales smoothly via GPU transform around its center (zero image re-decodes).
  if l > 0 then
    local s = mix(ART_SCALE, 1, p)
    local acx = mix(lx + PAD + ART / 2, cx + 16 + CARD_ART / 2, p)
    local acy = mix(top + h / 2, cy + 46 + CARD_ART / 2, p)
    local ax, ay = acx - CARD_ART / 2, acy - CARD_ART / 2
    if t.art ~= "" then
      put(ui.image, ax, ay, CARD_ART, CARD_ART, { key = "art", path = t.art, radius = 14, fit = "cover", opacity = l, scaleX = s, scaleY = s })
    else
      put(ui.row, ax, ay, CARD_ART, CARD_ART, { key = "no-art", radius = 14, fill = "surface_container_highest", align = "center", justify = "center", opacity = l, scaleX = s, scaleY = s }, {
        ui.glyph({ key = "ico", name = "music", size = 34, color = "primary" }),
      })
    end

    -- Title and artist use fixed font sizes and fixed maxWidths, crossfading while gliding (100% Pango/Cairo cache hit).
    local textX = lx + PAD + ART + 8
    local inCard = cardW - 16 - CARD_ART - 14 - 140
    local pillA = l * common.clamp(1 - p * 2.5, 0, 1)
    if pillA > 0 then
      local metaKids = {
        ui.label({ key = "pill-title", text = t.title, fontSize = 13, fontWeight = "medium", color = "on_surface", maxLines = 1, maxWidth = titleW }),
      }
      if artistW > 0 then
        local artA = common.clamp(1 - p * 4, 0, 1)
        if artA > 0 then
          table.insert(metaKids, ui.label({ key = "pill-artist", text = t.artist, fontSize = 12, fontWeight = "medium", color = "on_surface_variant", maxLines = 1, maxWidth = artistW, opacity = artA }))
        end
      end
      local metaW = math.max(1, leftW.at - PAD - ART - 8 - 10)
      put(ui.row, mix(textX, cx + 92, p), mix(top, cy + 50, p), metaW, h, { key = "pill-meta", align = "center", gap = 7, clip = true, opacity = pillA }, metaKids)
    end
    local cardA = l * common.clamp((p - 0.15) * 2.2, 0, 1)
    if cardA > 0 then
      put(ui.row, mix(textX, cx + 92, p), mix(top + (h - 26) / 2, cy + 50, p), inCard, 26, { key = "card-title", align = "center", opacity = cardA }, {
        ui.label({ key = "lbl", text = t.title, fontSize = 17, fontWeight = "medium", color = "on_surface", maxLines = 1, maxWidth = inCard }),
      })
    end
    local cardArtA = l * common.clamp((p - 0.5) * 2.5, 0, 1)
    if t.artist ~= "" and cardArtA > 0 then
      put(ui.row, cx + 92, mix(top + 24, cy + 77, p), inCard, 22, { key = "card-artist", align = "center", opacity = cardArtA }, {
        ui.label({ key = "lbl", text = t.artist, fontSize = 14, fontWeight = "medium", color = "on_surface_variant", maxLines = 1, maxWidth = inCard }),
      })
    end
  end

  -- The line that is sung, in the card also the ones before and after it (fixed fontSize & maxWidth).
  if r > 0 then
    local mid = sung.at / 100
    local pillLyricA = r * common.clamp(1 - p * 2.5, 0, 1)
    if pillLyricA > 0 then
      local lyricPillMax = math.max(1, most - 28)
      local clipW = math.max(1, rightW.at - 26)
      local items = {}
      for i = math.floor(mid) - 1, math.ceil(mid) + 1 do
        local d = i - mid
        local sA = common.clamp(1 - math.abs(d) * 1.7, 0, 1)
        if sA > 0 and (i >= 1 or i == line) and (lyrics == nil or i <= #lyrics) then
          local idx = #items
          table.insert(items, ui.row({
            key = "pl-" .. i,
            width = lyricPillMax,
            height = h,
            align = "center",
            translateY = d * 12 - idx * h,
            opacity = sA,
          }, {
            ui.label({ key = "lbl", text = words(i), fontSize = 13, fontWeight = "medium", color = "on_surface", maxLines = 1, maxWidth = lyricPillMax }),
          }))
        end
      end
      if #items > 0 then
        put(ui.column, mix(rx + 14, cx + 18, p), mix(top, cy + 178, p), clipW, h, { key = "pill-lyrics", gap = 0, align = "start", clip = true, opacity = pillLyricA }, items)
      end
    end
    local cardLyricA = r * common.clamp((p - 0.15) * 2.2, 0, 1)
    if cardLyricA > 0 then
      local cardLyricW = cardW - 36
      for i = math.floor(mid) - 1, math.ceil(mid) + 1 do
        local d = i - mid
        local far = math.abs(d)
        local sA = common.clamp(if far < 1 then 1 - far * 0.58 else 0.42 * (2 - far), 0, 1) * cardLyricA
        if sA > 0 and (i >= 1 or i == line) and (lyrics == nil or i <= #lyrics) then
          put(ui.row, mix(rx + 14, cx + 18, p), mix(top + d * 12, cy + 178 + d * 24, p), cardLyricW, 24, { key = "cl-" .. i, align = "center", opacity = sA }, {
            ui.label({ key = "lbl", text = words(i), fontSize = 15, fontWeight = "medium", color = "on_surface", maxLines = 1, maxWidth = cardLyricW }),
          })
        end
      end
    end
  end

  -- What only the card has
  local show = common.clamp((p - 0.65) / 0.35, 0, 1)
  if show > 0 then
    local pinSize = 28
    put(ui.row, cx + cardW - 16 - pinSize, cy + math.max(6, math.floor((h - pinSize) / 2)), pinSize, pinSize, {
      key = "pin",
      radius = pinSize / 2,
      align = "center",
      justify = "center",
      opacity = show,
      tooltip = if pinned then "Unpin miniplayer" else "Pin miniplayer",
      fill = if pinned then (if on.pin then "primary/0.28" else "primary/0.20") elseif on.pin then "surface_container_highest" else "surface_container_highest/0",
      onClick = togglePin,
      onHover = reports("pin"),
    }, {
      ui.glyph({
        key = "ico",
        name = if pinned then "pinned" else "pin",
        size = 15,
        color = if pinned then "primary" elseif on.pin then "on_surface" else "on_surface_variant",
      }),
    })

    local by = cy + 56
    button("previous", "player-track-prev-filled", cx + cardW - 16 - 34 - 4 - 42 - 4 - 34, by + 4, 34, show, "previous")
    button("play", if t.playing then "player-pause-filled" else "player-play-filled", cx + cardW - 16 - 34 - 4 - 42, by, 42, show, "toggle")
    button("next", "player-track-next-filled", cx + cardW - 16 - 34, by + 4, 34, show, "next")

    if drag.sought ~= nil and now - drag.sought > SOUGHT_MS then
      drag.seek, drag.sought = nil, nil -- the player didn't go there
    end
    local shownAt = drag.seek or at
    local function time(key: string, value: number, justify: string): any
      return ui.row({ key = key, width = if t.lengthMs >= 3600000 then 44 else 30, justify = justify }, {
        ui.label({ key = "lbl", text = P.clock(value), fontSize = 11, fontWeight = "medium", color = "on_surface_variant", maxLines = 1 }),
      })
    end
    if t.lengthMs > 0 then
      put(ui.row, cx + 16, cy + 118, cardW - 32, 28, { key = "time", align = "center", gap = 8, opacity = show }, {
        time("at", shownAt, "start"),
        slider("seek", math.floor(t.lengthMs / 1000), math.floor(shownAt / 1000), function(v)
          drag.seek, drag.sought = v * 1000, nil
        end, function()
          if drag.seek ~= nil then
            drag.sought = noctalia.nowMs()
            send("seek", drag.seek)
          end
        end),
        time("length", t.lengthMs, "end"),
      })
    end

    if foot then
      local row = {}
      if t.here then
        local name = "Speaker"
        for _, s in ipairs(t.speakers) do
          name = if s.id == t.speaker then s.name else name
        end
        table.insert(row, chip("speaker", "device-speaker", name, "speaker"))
      else
        table.insert(row, ui.glyph({ key = "vol-ico", name = if vol == 0 then "volume-off" else "volume", size = 16, color = "on_surface_variant" }))
      end
      if vol ~= nil then
        table.insert(row, slider("volume", 100, (drag.volume or vol) * 100, function(v)
          drag.volume = v / 100
          if t.source == "pc" then
            volume = drag.volume
          end
          send("volume", drag.volume)
        end))
      else
        table.insert(row, ui.spacer({ key = "foot-sp", flexGrow = 1 }))
      end
      if t.here then
        table.insert(row, chip("back", "device-mobile", "Back to phone", "back"))
      end
      put(ui.row, cx + 16, cy + cardH - 44, cardW - 32, 30, { key = "foot", align = "center", gap = 8, opacity = show }, row)
    end
  end

  -- Center the stage inside the surface so resizing between 1240 and 452 never shifts a single pixel.
  layer.render(ui.column({ key = "root", flexGrow = 1, align = "center", gap = 0 }, {
    ui.column({ key = "all", width = stageW, height = stageH, gap = 0, align = "start" }, nodes),
  }))

  -- The invisible layers under the pointer, tracked independently so a lyric resize never touches player_left.
  -- Hidden while pinned so nothing outside the compact 452px card intercepts clicks on the bar.
  -- ponytail: one place for all monitors, right when they are equally wide
  if not moving then
    local hideHits = playing == nil or (open and pinned)
    local leftX, leftCeil = math.floor(outW / 2 - half - wantLeft + 0.5), math.ceil(wantLeft)
    local wantL = if hideHits then "" else string.format("%d %d %d %d", top, leftX, leftCeil, h)
    if wantL ~= hitLeft then
      hitLeft = wantL
      if wantL == "" then
        if leftShown then
          leftShown = false
          pointedState.player_left = false
          noctalia.layer.hide("player_left")
        end
      else
        noctalia.layer.configure("player_left", { anchors = { "top", "left" }, margins = { top = top, left = leftX }, width = leftCeil, height = h })
        if not leftShown then
          leftShown = true
          noctalia.layer.show("player_left")
        end
      end
    end

    local rightX, rightCeil = math.floor(outW / 2 + half + 0.5), math.ceil(wantRight)
    local wantR = if hideHits or not sings then "" else string.format("%d %d %d %d", top, rightX, rightCeil, h)
    if wantR ~= hitRight then
      hitRight = wantR
      if wantR == "" then
        if rightShown then
          rightShown = false
          pointedState.player_right = false
          noctalia.layer.hide("player_right")
        end
      else
        noctalia.layer.configure("player_right", { anchors = { "top", "left" }, margins = { top = top, left = rightX }, width = rightCeil, height = h })
        if not rightShown then
          rightShown = true
          noctalia.layer.show("player_right")
        end
      end
    end
  end

  wasMoving = moving
  if moving ~= ticking then
    ticking = moving
    layer.setNeedsFrameTick(moving)
  end
  armTimer(now)
end

function update()
  if ticking then
    return
  end
  local now = noctalia.nowMs()
  local need = decide(now)
  local t = track
  if not need and t ~= nil then
    if drag.sought ~= nil and now - drag.sought > SOUGHT_MS then
      need = true
    elseif t.playing then
      local at = P.position(t, now)
      if open and t.lengthMs > 0 and drag.seek == nil and math.floor(at / 1000) ~= lastRenderedSec then
        need = true
      elseif hasLyrics and lyrics ~= nil and P.lineAt(lyrics, at) ~= lastRenderedLine then
        need = true
      end
    end
  end
  if need then
    render()
  else
    armTimer(now)
  end
end

function onFrameTick(_ms)
  render()
end

function onConfigChanged()
  refreshLayout()
  hitLeft, hitRight = "", ""
  render()
end

S.onChange(function()
  transMs = S.get("transition_ms")
end)

for _, name in ipairs({ "player_left", "player_right", "player_main" }) do
  noctalia.state.watch(name, function(v)
    local isOn = type(v) == "table" and v.output == here and v.on == true
    if pointedState[name] == isOn then
      return
    end
    pointedState[name] = isOn
    scheduleVisual(false)
  end)
end

noctalia.state.watch("pill_mirror", function(v)
  if type(v) == "table" and v.output ~= here then
    return
  end
  cacheMirror(v)
  if open or way.at > 0 then
    scheduleVisual(true)
  end
end)

noctalia.state.watch("pill_width_now", function(v)
  local w = tonumber(v) or tonumber(noctalia.state.get("pill_width")) or 112
  if w == pillWidthNow then
    return
  end
  pillWidthNow = w
  if track ~= nil then
    scheduleVisual(true)
  end
end)

noctalia.state.watch("pill_message_open", function(v)
  local isOn = v == true
  if isOn == msgOpen then
    return
  end
  msgOpen = isOn
  if track ~= nil then
    scheduleVisual(true)
  end
end)

noctalia.state.watch("pill_shelf_open", function(v)
  local isOn = v == true
  if isOn == shelfOpen then
    return
  end
  shelfOpen = isOn
  if track ~= nil then
    scheduleVisual(true)
  end
end)

noctalia.state.watch("player", function(v)
  playing = if type(v) == "table" then v else nil
  if drag.sought ~= nil then
    drag.seek, drag.sought = nil, nil
  end
  if playing ~= nil and playing.source == "pc" and not volumeFetched then
    fetchVolume()
  end
  scheduleVisual(true)
end)

local function readLyrics(v: any)
  hasLyrics = type(v) == "table"
  if hasLyrics then
    lyrics = v.lines
    right.at = if playing ~= nil then right.at else 0
  end
end

noctalia.state.watch("player_lyrics", function(v)
  readLyrics(v)
  scheduleVisual(true)
end)

S.load()
transMs = S.get("transition_ms")
refreshLayout()
noctalia.layer.configure("player", { clickThrough = true, width = W, height = H }) -- also when reloaded while open/pinned
noctalia.state.set("player_open", nil)
cacheMirror(noctalia.state.get("pill_mirror"))
readLyrics(noctalia.state.get("player_lyrics"))
render()
