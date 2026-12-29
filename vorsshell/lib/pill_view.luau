--!nonstrict
-- Draws the pill's text lanes (left, center, right) from the user's layout, and swaps one text for
-- another smoothly. Shared by the bar widget and the preview in the Settings tab.

local common = require("./common.luau")
local S = require("./settings.luau")

local V = {}

local PAD = 14
local GAP = 6
local LANE_GAP = 10
local DOT = 6
local DOT_STEP = 9 -- from one dot to the next while they sit together
local MAX_DOTS = 4

-- Tabler has no Claude, OpenCode or Antigravity mark, so those get the closest shape.
local FAMILY_GLYPHS = {
  { "claude", "asterisk" },
  { "codex", "brand-openai" },
  { "openai", "brand-openai" },
  { "copilot", "brand-github-copilot" },
  { "opencode", "terminal-2" },
  { "antigravity", "sparkles" },
  { "gemini", "sparkles" },
}

function V.agentGlyph(item: { [string]: any }): string
  local name = string.lower(tostring(item.family or "") .. " " .. tostring(item.src or "") .. " " .. tostring(item.who or ""))
  for _, pair in ipairs(FAMILY_GLYPHS) do
    if string.find(name, pair[1], 1, true) then
      return pair[2]
    end
  end
  return "robot"
end

local function shortWho(item: { [string]: any }): string
  local who = tostring(item.who or "")
  return if who == "" then "Agent" elseif who == "Claude Code" then "Claude" else who
end

-- "a, b +2" from the different values `pick` returns.
local function list(items: { any }, pick: (any) -> string, max: number): string
  local seen, out = {}, {}
  for _, item in ipairs(items) do
    local v = pick(item)
    if v ~= "" and not seen[v] then
      seen[v] = true
      table.insert(out, v)
    end
  end
  local rest = #out - max
  local text = table.concat(out, ", ", 1, math.min(max, #out))
  return if rest > 0 then (text .. " +" .. tostring(rest)) else text
end

local function project(item: { [string]: any }): string
  return tostring(item.project or "")
end

-- Command line agents often have no title; their project says more than nothing.
local function thread(item: { [string]: any }): string
  local title = tostring(item.title or "")
  return if title ~= "" then title elseif project(item) ~= "" then project(item) else shortWho(item)
end

local function statusText(ctx: { [string]: any }): string
  if ctx.event == "finish" then
    return "Finished"
  elseif ctx.event == "connection" then
    return if ctx.up == false then "Disconnected" else "Connected"
  elseif ctx.event == "input" then
    return if ctx.count <= 1 then "Needs input" else (tostring(ctx.count) .. " need input")
  elseif ctx.event == "waiting" then
    return if ctx.count <= 1 then "Waiting" else (tostring(ctx.count) .. " waiting")
  end
  return if ctx.count <= 1 then "Working" else (tostring(ctx.count) .. " working")
end

-- When the agent started, or for one that asks or waits, when that began. 0: not known.
local function since(item: { [string]: any }, event: string): number
  return tonumber(if event == "input" then (item.createdAt or item.last or item.start) elseif event == "waiting" then item.waitingSince else item.start) or 0
end

-- What is in use, in words. An app that records may also just share the screen.
local function captureText(item: { [string]: any }): string
  return if item.kind == "screen" and item.app ~= "" then "Screen shared" else S.CAPTURE[item.kind].label
end

-- What the pill says about `items` = { { kind, app, start } } in use, ordered as S.CAPTURES.
function V.captureContext(items: { any }): { [string]: any }
  local first = S.CAPTURE[items[1].kind]
  return {
    event = "capture", items = items, count = #items, glyph = first.glyph, color = S.get("color_" .. first.id),
    message = list(items, captureText, #S.CAPTURES),
    app = list(items, function(item)
      return item.app
    end, 1),
  }
end

local function markKey(item: { [string]: any }): string
  return "mark-" .. item.kind .. (if item.kind == "screen" then "-" .. item.app else "")
end

-- What is in use, app by app: { { name, items, mark (key of the mark that stops it), stopping } }.
function V.captureGroups(captures: { any }): { any }
  local groups, byApp = {}, {}
  for _, item in ipairs(captures) do
    local group = byApp[item.app]
    if group == nil then
      group = { name = item.name or (if item.app ~= "" then item.app else S.CAPTURE[item.kind].label), items = {} }
      byApp[item.app] = group
      table.insert(groups, group)
    end
    table.insert(group.items, 1, item) -- the microphone first
    if item.kind == "screen" then
      group.mark, group.stopping = markKey(item), item.stopping
    end
  end
  return groups
end

local function stopwatch(sec: number): string
  local s = math.max(0, math.floor(sec))
  local text = string.format("%d:%02d", math.floor(s / 60) % 60, s % 60)
  return if s >= 3600 then string.format("%d:%s", math.floor(s / 3600), if #text < 5 then "0" .. text else text) else text
end

V.stopwatch = stopwatch

local function elapsed(ctx: { [string]: any }): string
  if ctx.duration ~= nil then
    return common.formatDuration(ctx.duration)
  end
  local first: number? = nil
  for _, item in ipairs(ctx.items) do
    local start = since(item, ctx.event)
    if start > 0 then
      first = math.min(first or start, start)
    end
  end
  return if first ~= nil then common.formatDuration(ctx.now / 1000 - first) else ""
end

-- Today's cost and tokens over all agents, and the plan limit that is closest to its end.
local today = { cost = "", tokens = "", limit = "" }
local lastRun: { [string]: any }? = nil

local function readUsage(usage: any)
  local runs = if type(usage) == "table" then usage.finished else nil
  lastRun = if type(runs) == "table" then runs[#runs] else nil
  local cards = if type(usage) == "table" then usage.cards else nil
  if type(cards) ~= "table" then
    return
  end
  local cost, tokens, limit = 0, 0, nil
  for _, card in ipairs(cards) do
    if type(card.today) == "table" then
      cost += tonumber(card.today.cost) or 0
      tokens += tonumber(card.today.tokens) or 0
    end
    for _, window in ipairs(if type(card.windows) == "table" then card.windows else {}) do
      limit = math.max(limit or 0, tonumber(window.used) or 0)
    end
  end
  today = {
    cost = common.formatMoney(cost),
    tokens = common.formatTokens(tokens),
    limit = if limit ~= nil then string.format("%.0f%%", limit) else "",
  }
end
readUsage(noctalia.state.get("agents_usage"))
noctalia.state.watch("agents_usage", readUsage)

function V.today(): { [string]: string }
  return today
end

-- A sensor's text, or "" when there is none.
local function sensor(id: string): string
  local stats = noctalia.systemStats()
  if type(stats) ~= "table" then
    return ""
  end
  if id == "ram" then
    local used = tonumber((stats.ram or {}).usagePercent)
    return if used ~= nil then string.format("%.0f%%", used) else ""
  end
  if id == "down" or id == "up" then
    local rate = tonumber((stats.net or {})[if id == "down" then "rxBytesPerSec" else "txBytesPerSec"])
    return if rate == nil then "" elseif rate >= 1e6 then string.format("%.1f MB/s", rate / 1e6) else string.format("%.0f KB/s", rate / 1e3)
  end
  local part = (if id == "gpu" then stats.gpu else stats.cpu) or {}
  local v = tonumber(if id == "load" then part.usagePercent else part.tempC)
  return if v ~= nil then string.format(if id == "load" then "%.0f%%" else "%.0f°", v) else ""
end

local function freeDisk(): string
  local disk = noctalia.diskStats("/")
  return if type(disk) == "table" then string.format("%.0f GB", (tonumber(disk.availableBytes) or 0) / 1e9) else ""
end

local function uptime(): string
  local sec = tonumber(string.match(tostring(noctalia.readFile("/proc/uptime") or ""), "^%d+"))
  return if sec ~= nil then common.formatDuration(sec) else ""
end

-- The next event, or the one that is going on, and how long until it starts. An all-day event that
-- has begun does not count: it would hide the day's appointments.
local function agenda(now: number): string
  local soon: { [string]: any }? = nil
  for _, e in ipairs(noctalia.calendarEvents() or {}) do
    if e.endMs > now and not (e.allDay and e.startMs <= now) and (soon == nil or e.startMs < (soon :: any).startMs) then
      soon = e
    end
  end
  if soon == nil then
    return "Nothing planned"
  end
  -- Only the largest unit: 6d, 4h, 30m.
  local m = math.max(0, math.ceil((soon.startMs - now) / 6e4))
  local left = if m <= 0 then "now" elseif m >= 1440 then math.floor(m / 1440) .. "d" elseif m >= 60 then math.floor(m / 60) .. "h" else m .. "m"
  return tostring(soon.title) .. " · " .. left
end

-- Some sensors only start once they are asked for, so do that before the pointer comes. The GPU's
-- would keep a sleeping card awake: on only while a text shows it.
function V.wakeSensors()
  local gpu = false
  for _, e in ipairs(S.EVENTS) do
    gpu = gpu or string.find(S.laneText(S.get("text_" .. e.id)) .. "," .. S.laneText(S.get("hover_" .. e.id)), "gpu", 1, true) ~= nil
  end
  noctalia.systemStats()
  noctalia.setGpuMonitoring(gpu)
end

local STAT_GLYPHS = { cpu = "temperature", gpu = "flame", load = "cpu", ram = "stack-2", down = "arrow-down", up = "arrow-up", disk = "database", uptime = "clock-up", tokens = "coins", limit = "gauge" }

-- One lane item as pieces of { w = estimated width, node = (maxWidth, dx, hideDots) -> node,
-- flex = may be cut, wrap = always needs its maxWidth }.
-- ponytail: widths are estimated from the character count, the host cannot measure text here.
local function pieces(id: string, ctx: { [string]: any }): { any }
  local size = if ctx.small then 0.85 else 1
  local function glyph(key: string, name: string, color: string)
    return { w = 16 * size, node = function(_, dx: number)
      return ui.glyph({ key = key, name = name, size = 15 * size, color = color, translateX = dx })
    end }
  end
  local function text(value: string, perChar: number?, weight: string?)
    if value == "" then
      return nil
    end
    local w = common.len(value) * (perChar or 7.6) * size + 2
    return { w = w, text = true, flex = perChar == nil, node = function(maxWidth: number, dx: number)
      return ui.label({
        key = "pill-" .. id,
        text = value,
        fontSize = (if id == "clock" and ctx.event == "idle" then 14 else 13) * size,
        fontWeight = weight or "semibold",
        color = ctx.textColor,
        shadow = ctx.shadow,
        maxLines = 1,
        maxWidth = maxWidth,
        translateX = dx,
      })
    end }
  end
  local function stat(value: string)
    if value == "" then
      return nil
    end
    return { w = 17 * size + common.len(value) * 7.8 * size + 2, node = function(_, dx: number)
      return ui.row({ key = "pill-" .. id, align = "center", gap = 3, translateX = dx }, {
        ui.glyph({ name = STAT_GLYPHS[id], size = 14 * size, color = ctx.textColor }),
        ui.label({ key = "value", text = value, fontSize = 13 * size, fontWeight = "medium", color = ctx.textColor, shadow = ctx.shadow, maxLines = 1 }),
      })
    end }
  end

  if id == "clock" then
    return { text(ctx.clock, 8, "medium") }
  elseif id == "date" then
    return { text(noctalia.formatTime(S.get("date_format")), 7.6, "medium") }
  elseif id == "logo" then
    return { glyph("pill-logo", "sparkles", ctx.textColor) }
  elseif id == "gaming" then
    return if ctx.gaming then { glyph("pill-gaming", "device-gamepad-2", "primary") } else {}
  elseif id == "icon" then
    if ctx.event == "capture" then
      -- What has a mark has its icon there. On the light all are white, as `ctx.iconColor` is.
      local lit = ctx.seq ~= nil and S.get("anim_capture") ~= "none"
      local out, seen = {}, {}
      for _, item in ipairs(ctx.items) do
        if S.get("mark_" .. item.kind) == "none" and not seen[item.kind] then
          seen[item.kind] = true
          table.insert(out, glyph("pill-capture-" .. item.kind, S.CAPTURE[item.kind].glyph, if lit then ctx.textColor else S.get("color_" .. item.kind)))
        end
      end
      return out
    end
    return { glyph("pill-icon", ctx.glyph, ctx.iconColor) }
  elseif id == "state" then
    return { glyph("pill-state", if ctx.up == false then "plug-connected-x" else "plug-connected", if ctx.up == false then "error" else ctx.iconColor) }
  elseif id == "cpu" or id == "gpu" or id == "load" or id == "ram" or id == "down" or id == "up" then
    return { stat(sensor(id)) }
  elseif id == "disk" then
    return { stat(freeDisk()) }
  elseif id == "uptime" then
    return { stat(uptime()) }
  elseif id == "longdate" then
    return { text(noctalia.formatTime("{:%A, %d %B}"), 7.4, "medium") }
  elseif id == "week" then
    return { text("Week " .. tostring(tonumber(noctalia.formatTime("{:%V}")) or ""), 7.4, "medium") }
  elseif id == "agenda" then
    return { glyph("pill-agenda-icon", "calendar-event", "primary"), text(agenda(ctx.now), nil, "medium") }
  elseif id == "music" then
    local player = noctalia.mediaPlayer()
    if type(player) ~= "table" or tostring(player.title or "") == "" then
      return { glyph("pill-music-icon", "music", ctx.textColor), text("Nothing playing", nil, "medium") }
    end
    local artist = table.concat(player.artists or {}, ", ")
    return { glyph("pill-music-icon", if player.status == "Playing" then "music" else "player-pause", "primary"), text((if artist ~= "" then artist .. " – " else "") .. player.title) }
  elseif id == "lastrun" then
    return if lastRun ~= nil
      then { glyph("pill-lastrun-icon", V.agentGlyph(lastRun), ctx.textColor), text(project(lastRun) .. " · " .. common.formatAgo(lastRun["end"]), nil, "medium") }
      else {}
  elseif id == "tokens" or id == "limit" then
    return { stat(today[id]) }
  elseif id == "cost" then
    return { text(today.cost, 8, "medium") }
  elseif id == "lyric" then
    return { text(ctx.lyric, nil, "medium") }
  elseif id == "message" then
    return { text(ctx.message or "") }
  elseif id == "fulltext" then
    -- Long text takes two small lines.
    local title, body = tostring(ctx.title or ""), tostring(ctx.body or "")
    local value = if body ~= "" then (if title ~= "" then (title .. ": " .. body) else body) else (ctx.message or "")
    value = string.gsub(value, "%s+", " ")
    if common.len(value) <= 40 then
      return { text(value) }
    end
    return { { w = common.len(value) * 3.4 + 24, text = true, flex = true, wrap = true, node = function(maxWidth: number, dx: number)
      return ui.label({ key = "pill-fulltext", text = value, fontSize = 11, fontWeight = "medium", color = ctx.textColor, shadow = ctx.shadow, maxLines = 2, maxWidth = maxWidth, translateX = dx })
    end } }
  elseif id == "app" then
    -- A usual name is never cut: the message next to it gives way.
    local app = ctx.app or ""
    return { text(app, if common.len(app) <= 16 then 7.6 else nil) }
  elseif id == "sender" then
    -- Some apps put their own name there.
    return if ctx.title == ctx.app then {} else { text(ctx.title or "") }
  elseif id == "icons" then
    local out, seen = {}, {}
    for _, item in ipairs(ctx.items) do
      local name = V.agentGlyph(item)
      if not seen[name] and #out < 4 then
        seen[name] = true
        table.insert(out, glyph("pill-agent-" .. name, name, tostring(item.color or ctx.color)))
      end
    end
    return out
  elseif id == "dots" then
    local dots = {}
    for i = 1, math.min(MAX_DOTS, math.max(1, ctx.count)) do
      local item = ctx.items[i]
      table.insert(dots, ui.box({ key = "dot-" .. tostring(i), width = DOT, height = DOT, radius = DOT / 2, fill = tostring(if item ~= nil and item.color then item.color else ctx.color) }))
    end
    return { { w = #dots * DOT_STEP - (DOT_STEP - DOT), dots = true, node = function(_, dx: number, hide: boolean)
      return ui.row({ key = "pill-dots", align = "center", gap = DOT_STEP - DOT, translateX = dx, opacity = if hide then 0 else 1 }, dots)
    end } }
  elseif id == "count" then
    return { text(tostring(ctx.count), 8) }
  elseif id == "names" then
    return { text(list(ctx.items, shortWho, 2)) }
  elseif id == "threads" then
    return { text(list(ctx.items, thread, 1)) }
  elseif id == "project" then
    return { text(list(ctx.items, project, 1)) }
  elseif id == "status" then
    return { text(statusText(ctx)) }
  elseif id == "elapsed" then
    for _, item in ipairs(ctx.items) do
      if ctx.event == "capture" and S.get("mark_" .. item.kind) == "time" then
        return {} -- its mark shows it
      end
    end
    return { text(elapsed(ctx), 8, "medium") }
  elseif id == "shelf" then
    -- Not a part to choose: the shelf puts it there itself when it lives in the pill.
    local shelf = ctx.shelf
    local value = tostring(shelf.count)
    return { { w = 8 + 17 * size + #value * 7.8 * size + 2, node = function(_, dx: number)
      return ui.row({ key = "pill-shelf", height = 22, paddingH = 4, radius = 11, align = "center", gap = 3, translateX = dx, fill = if shelf.over then "on_surface/0.14" else nil, onClick = shelf.onClick, onHover = shelf.onHover }, {
        ui.glyph({ name = "box", size = 14 * size, color = ctx.textColor }),
        ui.label({ key = "value", text = value, fontSize = 13 * size, fontWeight = "medium", color = ctx.textColor, shadow = ctx.shadow, maxLines = 1 }),
      })
    end } }
  end
  return {}
end

function V.idleContext(): { [string]: any }
  return { event = "idle", glyph = "sparkles", color = "primary", items = {}, count = 0 }
end

-- A "peek" shows for a moment what a setting does, while the user changes it in the Settings tab:
-- { fromMs, untilMs, event = "idle"?, layout?, idleWidth?, maxWidth?, stretch?, hover? }
-- hover: true shows the hover text, "flip" shows it only if the pointer is not on the pill.
function V.peeking(peek: any, now: number): boolean
  return type(peek) == "table" and now >= (peek.fromMs or 0) and now < peek.untilMs
end

-- `ctx` as the peek wants it.
function V.applyPeek(ctx: { [string]: any }, peek: { [string]: any }): { [string]: any }
  local out = if peek.event == "idle" then V.idleContext() else ctx
  out.layout, out.idleWidth, out.maxWidth, out.stretch = peek.layout, peek.idleWidth, peek.maxWidth, peek.stretch
  return out
end

function V.peekHover(hovered: boolean, peek: any, now: number): boolean
  if not V.peeking(peek, now) or peek.hover == nil then
    return hovered
  end
  return if peek.hover == "flip" then not hovered else true
end

local function side(i: number, n: number): number
  return math.sign(i - (n + 1) / 2)
end

-- ── Marks ────────────────────────────────────────────────────────────────────

local MARK_EDGE = 4 -- free above, below and next to a mark
local MARK_PAD = 7

-- The marks at one side of the pill, for what is in use. They stay while the texts change. What a
-- click can end is a button: it gets a small pill of its own while the pointer is on the pill. The
-- camera and microphone of an app that records or shares are in its mark.
-- ctx: captures, actions (the pointer is there), pointed (key of the mark it is on), onMark(key,
-- entered) and onStop(item), both only where a click does something.
local function marksAt(where: string, ctx: { [string]: any }): { [string]: any }
  local nodes, seen, width = {}, {}, 0
  local captures = ctx.captures or {}
  local owners = {}
  for _, item in ipairs(captures) do
    if item.kind == "screen" and S.get("mark_screen") ~= "none" then
      owners[item.app] = true
    end
  end
  for _, item in ipairs(captures) do
    local how = S.get("mark_" .. item.kind)
    local button = item.kind == "screen" -- each recording and each share is one, a microphone is a microphone
    local key = markKey(item)
    if how ~= "none" and S.get("side_" .. item.kind) == where and not seen[key] and (button or not owners[item.app]) then
      seen[key] = true
      local color = S.get("color_" .. item.kind)
      local shared = button and item.app ~= ""
      local armed = button and ctx.actions == true and not item.stopping
      local words = if how == "time" then stopwatch(ctx.now / 1000 - item.start)
        elseif how == "name" then captureText(item)
        elseif how == "app" then common.truncate(if item.app ~= "" then item.app else S.CAPTURE[item.kind].label, 16)
        else ""
      local size = if how == "dot" then 9 else 15
      local parts = { ui.glyph({
        key = "icon",
        name = if armed then "player-stop-filled" elseif how == "dot" then "circle-filled" elseif shared then "screen-share" else S.CAPTURE[item.kind].glyph,
        size = size,
        color = color,
      }) }
      local w = size + 1 + 2 * MARK_PAD
      if words ~= "" then
        table.insert(parts, ui.label({ key = "text", text = words, fontSize = 13, fontWeight = "medium", color = ctx.textColor, shadow = ctx.shadow, maxLines = 1 }))
        w += 5 + common.len(words) * (if how == "time" then 8 else 7.6) + 2
      end
      for _, other in ipairs(if button then captures else {}) do
        local look = S.get("mark_" .. other.kind)
        if other.kind ~= "screen" and other.app == item.app and look ~= "none" then
          local otherSize = if look == "dot" then 9 else 15
          table.insert(parts, ui.glyph({
            key = other.kind,
            name = if look == "dot" then "circle-filled" else S.CAPTURE[other.kind].glyph,
            size = otherSize,
            color = S.get("color_" .. other.kind),
          }))
          w += 5 + otherSize + 1
        end
      end
      width += w
      table.insert(nodes, function(h: number): any
        return ui.row({
          key = key,
          height = h - 2 * MARK_EDGE,
          radius = h / 2 - MARK_EDGE,
          paddingH = MARK_PAD,
          gap = 5,
          align = "center",
          fill = color .. (if not armed then "00" elseif ctx.pointed == key then "80" else "2E"),
          border = color .. (if armed then "B3" else "00"),
          borderWidth = 1,
          opacity = if item.stopping then 0.4 else 1,
          onHover = if button and ctx.onMark ~= nil then function(entered)
            ctx.onMark(key, tostring(entered) == "true")
          end else nil,
          onClick = if button and ctx.onStop ~= nil then function()
            ctx.onStop(item)
          end else nil,
        }, parts)
      end)
    end
  end
  -- The texts keep a distance to their edge, so a mark may come closer.
  return { nodes = nodes, width = if #nodes > 0 then width + MARK_EDGE + 2 * (#nodes - 1) - (PAD - MARK_PAD) else 0, drawn = width + MARK_EDGE + 2 * math.max(0, #nodes - 1) }
end

-- ── Views ────────────────────────────────────────────────────────────────────

-- A view is one text the pill can show: { key (another key: another text), level (1: the hover
-- text), width (what it wants), build(w, h, above, motion) -> lanes, dotsAt(w) -> x of its dots,
-- flies (its dots come from the other text's dots) }. The lanes are stacked so that the first one
-- starts `above` pixels above its place in the column.
-- Motion: { opacity, dx, dy, part (how far the left and right halves are apart), hideDots, from
-- (the other text's `dotsAt`), at (0 = still the other text, 1 = fully here), slot }.

-- ctx: event, seq, count, items (agents), glyph, color, message, title, body, app, up, duration,
-- lyric, gaming, now, onPart(id, entered) (the pointer is on a part that opens something), room (what the marks take from the pill's width), shelf ({ count, over, onClick,
-- onHover } when it is a part of the pill), and from a peek: layout, idleWidth, maxWidth, stretch (as
-- wide as allowed).
local function laneView(ctx: { [string]: any }, layout: { [string]: { string } }): { [string]: any }
  local fmt = S.get("clock_format")
  ctx.clock = noctalia.formatTime(if fmt == "" then (noctalia.timeFormat() or "{:%H:%M}") else fmt)
  if ctx.shelf ~= nil then
    layout = { left = layout.left, center = layout.center, right = table.clone(layout.right) }
    table.insert(layout.right, "shelf")
  end
  local key = ctx.event .. tostring(ctx.seq or "") .. tostring(ctx.lyric or "") .. "/" .. S.laneText(layout)
  local pad = PAD
  if ctx.small then
    -- One row: lanes would cost twice the room, because the center has to stay in the middle.
    local all = {}
    for _, lane in ipairs(S.LANES) do
      table.move(layout[lane], 1, #layout[lane], #all + 1, all)
    end
    layout, pad = { left = {}, center = all, right = {} }, 8
  end

  local built = {}
  for _, lane in ipairs(S.LANES) do
    local row = {}
    for _, id in ipairs(layout[lane]) do
      for _, piece in ipairs(pieces(id, ctx)) do
        local prev = row[#row]
        if prev ~= nil and prev.text and piece.text then
          table.insert(row, { w = 4, sep = true, node = function(_, dx: number)
            return ui.label({ key = "pill-sep-" .. id, text = "·", fontSize = 12, color = ctx.textColor, opacity = 0.6, translateX = dx })
          end, id = id })
        end
        piece.id = id
        table.insert(row, piece)
      end
    end
    built[lane] = row
  end

  -- With cuttable text scaled by `k`, or at its shortest.
  local function rowWidth(row: { any }, k: number?): number
    local sum = math.max(0, #row - 1) * GAP
    for _, piece in ipairs(row) do
      sum += if not piece.flex then piece.w elseif k ~= nil then piece.w * k else math.min(piece.w, 44)
    end
    return sum
  end

  -- Width of the whole pill. The center stays centered, so both sides need as much room as the
  -- wider one.
  local function wanted(k: number): number
    local left, center, right = rowWidth(built.left, k), rowWidth(built.center, k), rowWidth(built.right, k)
    local sides = math.max(left, right)
    local inner = if #built.center > 0
      then center + (if sides > 0 then 2 * (sides + LANE_GAP) else 0)
      else left + right + (if left > 0 and right > 0 then LANE_GAP + 4 else 0)
    return inner + 2 * pad
  end

  local narrowest = math.max(0, (ctx.idleWidth or S.get("idle_width")) - ctx.room)
  local widest = math.max((ctx.maxWidth or S.get("max_width")) - ctx.room, narrowest)
  if ctx.small then
    -- Nothing may grow here, so what does not fit is left out, from the end.
    local row = built.center
    while #row > 1 and rowWidth(row) + 2 * pad > widest do
      table.remove(row)
      if row[#row].sep then
        table.remove(row)
      end
    end
  end
  local k = 1
  while k > 0.02 and wanted(k) > widest do
    k *= 0.97
  end

  local view: { [string]: any } = {
    key = key,
    level = 0,
    width = if ctx.stretch then widest else common.clamp(math.ceil(wanted(k)), narrowest, widest),
    empty = #built.left + #built.center + #built.right == 0,
  }

  for _, lane in ipairs(S.LANES) do
    local before = 0
    for _, piece in ipairs(built[lane]) do
      if piece.dots then
        local all = rowWidth(built[lane], k)
        view.dotsAt = function(w: number): number
          return before + (if lane == "left" then pad elseif lane == "right" then w - pad - all else (w - all) / 2)
        end
        break
      end
      before += (if piece.flex then piece.w * k else piece.w) + GAP
    end
  end

  view.build = function(w: number, h: number, above: number, m: { [string]: any }): { any }
    local out = {}
    -- Only the topmost lane under the pointer hears of it. So the center goes first, as wide as the
    -- pill, and the sides lie over it with no more than the room next to its text.
    local center = rowWidth(built.center, k)
    for _, lane in ipairs({ "center", "left", "right" }) do
      local row = built[lane]
      if #row > 0 then
        local laneW = w
        if lane ~= "center" then
          local other = built[if lane == "left" then "right" else "left"]
          local free = if center > 0 then (w - center - LANE_GAP) / 2
            elseif lane == "right" and #other > 0 then 0
            else w - (if #other > 0 then rowWidth(other, k) + pad + LANE_GAP / 2 else 0)
          laneW = math.min(w, math.max(free, rowWidth(row, k) + pad + LANE_GAP / 2))
        end
        -- One box per part, as high as the pill and with half of the gaps in it, so that the pointer is
        -- always on one of them. Without `onClick` a click still goes to the pill, right clicks too.
        local nodes, parts = {}, nil
        for i, piece in ipairs(row) do
          local cut = if piece.wrap then piece.w * k elseif piece.flex and k < 1 then math.max(24, piece.w * k + 8) else nil
          if i == 1 or row[i - 1].id ~= piece.id then
            local id = piece.id
            local item = S.ITEMS[id]
            parts = {}
            table.insert(nodes, ui.row({
              key = "part-" .. id,
              height = h,
              align = "center",
              paddingH = GAP / 2,
              gap = GAP,
              onHover = if ctx.onPart ~= nil and item ~= nil and (item.tab or item.cc) ~= nil then function(entered)
                ctx.onPart(id, tostring(entered) == "true")
              end else nil,
            }, parts))
          end
          table.insert(parts, piece.node(cut, if lane == "center" then side(i, #row) * m.part else 0, m.hideDots))
        end
        table.insert(out, ui.row({
          key = "lane-" .. lane .. m.slot,
          width = laneW,
          height = h,
          translateX = m.dx + (if lane == "left" then -m.part elseif lane == "right" then w - laneW + m.part else 0),
          translateY = m.dy - (above + #out * h),
          opacity = m.opacity,
          align = "center",
          justify = if lane == "left" then "start" elseif lane == "right" then "end" else "center",
          paddingH = pad - GAP / 2,
          gap = 0,
        }, nodes))
      end
    end
    return out
  end
  return view
end

-- Short enough to stand under a dot.
local function underDot(item: { [string]: any }, what: string, ctx: { [string]: any }): string
  if what == "name" then
    return shortWho(item)
  elseif what == "project" then
    return if project(item) ~= "" then project(item) else shortWho(item)
  end
  local start = since(item, ctx.event)
  if start <= 0 then
    return shortWho(item)
  end
  local sec = ctx.now / 1000 - start
  local text = common.formatDuration(sec)
  return if sec < 3600 then (string.match(text, "^%S+") or text) else text
end

-- The agents' dots spread over the whole pill, a little higher, each with a word under it. With
-- "project_time" the project slides out of the dot and the time stands under the project.
local function spreadView(ctx: { [string]: any }, what: string, base: number, fit: boolean): { [string]: any }
  local edge = 8
  local both = what == "project_time"
  local lead = DOT + 4 -- from the dot to its project
  local narrow = if both then (if fit then 44 else 60) elseif fit then 26 else 44
  local widest = if fit then base else math.max(S.get("max_width") - ctx.room, base)
  local room = math.floor(common.clamp((widest - 2 * edge) / narrow, 2, 8))
  -- The last column says how many more there are.
  local shown = if #ctx.items > room then room - 1 else #ctx.items
  local words, names, sizes = {}, {}, {}
  local longest = 0
  for i = 1, shown do
    words[i] = underDot(ctx.items[i], if both then "time" else what, ctx)
    names[i] = if both then underDot(ctx.items[i], "project", ctx) else ""
    sizes[i] = math.max(common.len(words[i]) * 6, common.len(names[i]) * 6.9) + (if both then lead else 0)
    longest = math.max(longest, sizes[i])
  end
  if #ctx.items > shown then
    table.insert(words, "+" .. tostring(#ctx.items - shown))
  end
  local cols = #words
  local width = if fit then base else common.clamp(math.ceil(cols * common.clamp(longest + 16, narrow, 130) + 2 * edge), base, widest)
  -- Words are cut for the final width, not again and again while the pill changes its size.
  local colAtRest = (width - 2 * edge) / cols
  return {
    key = "spread/" .. what,
    level = 1,
    flies = true,
    width = width,
    build = function(w: number, h: number, above: number, m: { [string]: any }): { any }
      local col = (w - 2 * edge) / cols
      local from = if m.from ~= nil then m.from(w) else nil
      local labels, dots, projects = {}, {}, {}
      local nameW = math.max(16, col - lead - 5)
      for i, word in ipairs(words) do
        local apart = side(i, cols) * m.part
        local left = if both and i <= shown then math.max(0, (col - sizes[i]) / 2) else nil -- of dot and project
        table.insert(labels, ui.row({ key = "under-" .. tostring(i), width = col, justify = if left ~= nil then "start" else "center", translateX = apart + (if left ~= nil then left + lead else 0) }, {
          ui.label({
            key = "word",
            text = word,
            fontSize = 10.5,
            fontWeight = "medium",
            color = ctx.textColor,
            shadow = ctx.shadow,
            maxLines = 1,
            maxWidth = math.max(16, colAtRest - 3),
            translateY = if i <= shown then h * 0.21 else 0,
          }),
        }))
        if i <= shown then
          local x = edge + col * (i - 1) + (left or (col - DOT) / 2)
          local y = h * (if both then 0.3 else 0.27) - DOT / 2
          if from ~= nil then
            local x0 = from + (math.min(i, MAX_DOTS) - 1) * DOT_STEP
            x, y = x0 + (x - x0) * m.at, h / 2 - DOT / 2 + (y - h / 2 + DOT / 2) * m.at
          else
            x += m.dx + apart
            y += m.dy
          end
          table.insert(dots, ui.box({
            key = "fly-" .. tostring(i),
            width = DOT,
            height = DOT,
            radius = DOT / 2,
            fill = tostring(ctx.items[i].color or ctx.color),
            opacity = if from ~= nil then 1 else m.opacity,
            translateX = x - (i - 1) * DOT, -- the row already put it after the others
            translateY = y,
          }))
          if both then
            -- It hides behind its left edge, at the dot, until the dot has gone some of the way.
            local out = common.clamp((m.at - 0.3) / 0.7, 0, 1)
            table.insert(projects, ui.row({
              key = "from-" .. tostring(i),
              width = nameW,
              height = 16,
              clip = true,
              align = "center",
              opacity = if from ~= nil then out else m.opacity * out,
              translateX = x + lead - (i - 1) * nameW,
              translateY = y + DOT / 2 - 8,
            }, {
              ui.label({ key = "word", text = names[i], fontSize = 10.5, fontWeight = "semibold", color = ctx.textColor, shadow = ctx.shadow, maxLines = 1, maxWidth = math.max(16, colAtRest - lead - 5), translateX = (out - 1) * math.min(90, sizes[i]) }),
            }))
          end
        end
      end
      return {
        ui.row({ key = "lane-under" .. m.slot, width = w, height = h, translateX = m.dx, translateY = m.dy - above, opacity = m.opacity, align = "center", paddingH = edge, gap = 0 }, labels),
        ui.row({ key = "lane-dots" .. m.slot, width = w, height = h, translateY = -(above + h), align = "start", gap = 0 }, dots),
        if both then ui.row({ key = "lane-from" .. m.slot, width = w, height = h, translateY = -(above + 2 * h), align = "start", gap = 0 }, projects) else nil,
      }
    end,
  }
end

local function textView(ctx: { [string]: any }, hovered: boolean): { [string]: any }
  local lanes = ctx.layout or (if ctx.lyric ~= nil then { left = {}, center = { "lyric" }, right = {} } else S.get("text_" .. ctx.event))
  local normal = laneView(ctx, lanes)
  if not hovered or not S.get("hover") then
    return normal
  end
  local fit = S.get("hover_size") == "fit"
  local what = if S.DOTS[ctx.event] ~= nil then S.get(S.DOTS[ctx.event]) else "off"
  if what ~= "off" and #ctx.items > 0 then
    return spreadView(ctx, what, normal.width, fit)
  end
  local more = S.get("hover_" .. ctx.event)
  if S.sameLanes(more, lanes) then
    return normal
  end
  local over = table.clone(ctx)
  -- Never narrower than before, or the pill would slip away from under the pointer.
  over.idleWidth, over.stretch = normal.width + ctx.room, nil
  if fit then
    over.maxWidth, over.small = over.idleWidth, true
  end
  local view = laneView(over, more)
  view.key = "hover/" .. view.key
  view.level = 1
  return if view.empty then normal else view
end

-- The text for `ctx`, or its hover text, together with the marks of what is in use.
function V.view(ctx: { [string]: any }, hovered: boolean): { [string]: any }
  local light = ctx.event ~= "idle"
  local dark = noctalia.isDarkMode()
  ctx.shadow = light and dark
  ctx.textColor = if light and dark then "#F8FAFC" else "on_surface"
  -- On the light an icon in the light's own color would be hard to see.
  ctx.iconColor = if light and S.get("anim_" .. ctx.event) ~= "none" then ctx.textColor else ctx.color
  local marks = { left = marksAt("left", ctx), right = marksAt("right", ctx) }
  ctx.room = marks.left.width + marks.right.width
  local view = textView(ctx, hovered)
  view.marks = marks
  return view
end

-- ── Swapping texts ───────────────────────────────────────────────────────────

-- A critically damped spring: starts and stops softly, also when the target changes. Returns
-- whether it still moves.
function V.spring(s: { [string]: number }, target: number, ms: number, durationMs: number?): boolean
  local w = 6.6 / (durationMs or S.get("transition_ms"))
  local off = s.at - target
  local push = (s.speed + w * off) * ms
  local fade = math.exp(-w * ms)
  s.at, s.speed = target + (off + push) * fade, (s.speed - w * push) * fade
  if math.abs(s.at - target) < 0.5 and math.abs(s.speed) < 0.02 then
    s.at, s.speed = target, 0
  end
  return s.at ~= target
end

-- Shows one view at a time and moves from one to the next the way the user chose, together with
-- the pill's width. The marks stay where they are meanwhile.
function V.swapper()
  local cur: { [string]: any }? = nil
  local old: { [string]: any }? = nil -- on its way out
  local t = 1 -- of the way to `cur`
  local dir = 1 -- the hover text comes from below and goes back down
  local size = { at = 0, speed = 0 } -- the width of the text
  local sides = { left = { at = 0, speed = 0 }, right = { at = 0, speed = 0 } } -- and of the marks
  local marks: { [string]: any } = {}
  local target, lastMs, moving = 0, 0, false
  local api = {}

  -- Returns whether there is more to come, so that the caller draws again soon.
  function api.step(view: { [string]: any }, now: number): boolean
    local ms = if moving then common.clamp(now - lastMs, 0, 50) else 0
    lastMs = now
    local still = noctalia.getSetting("shell.animation.enabled") == false
    local wants = view.marks
    for where in pairs(sides) do
      if marks[where] == nil or wants[where].width > 0 then
        marks[where] = wants[where] -- else the old ones, until they are gone
      end
    end
    if cur == nil or still then
      view.slot = ""
      cur, old, t = view, nil, 1
      size, moving = { at = view.width, speed = 0 }, false
      for where, s in pairs(sides) do
        s.at, s.speed = wants[where].width, 0
      end
      return false
    end

    local time = S.get("transition_ms")
    if old ~= nil then
      t = math.min(1, t + ms / time)
    end
    if view.key == cur.key then
      view.slot = cur.slot
      cur = view
    elseif old ~= nil and view.key == old.key then
      -- Back again before it was over: the same way backwards.
      view.slot = old.slot
      old, cur, t, dir = cur, view, 1 - t, -dir
    elseif old == nil or t >= 1 then
      view.slot = if cur.slot == "" then "-b" else ""
      old, cur, t, dir = cur, view, 0, if view.level < cur.level then -1 else 1
    end -- else: a third text waits for this swap
    if t >= 1 then
      old = nil
    end

    local grows = V.spring(size, (cur :: any).width, ms)
    for where, s in pairs(sides) do
      grows = V.spring(s, wants[where].width, ms) or grows
    end
    target = (cur :: any).width + wants.left.width + wants.right.width
    moving = old ~= nil or grows or view.key ~= (cur :: any).key
    return moving
  end

  function api.width(): number
    return math.floor(size.at + sides.left.at + sides.right.at + 0.5)
  end

  function api.target(): number
    return target
  end

  local function textLanes(w: number, h: number): { any }
    local s = t * t * (3 - 2 * t)
    local kind = S.get("transition")
    local function lanes(view: any, other: any, rest: number, sign: number, over: number): { any }
      local m = { opacity = 1, dx = 0, dy = 0, part = 0, at = 1 - rest, slot = view.slot, hideDots = false }
      if other ~= nil then
        m.opacity = common.clamp(1 - rest * (if kind == "vanish" then 2 else 1.7), 0, 1)
        m.from = other.dotsAt
        m.hideDots = other.flies == true
        if kind == "updown" then
          m.dy = sign * rest * h * 0.75
        elseif kind == "slide" then
          m.dx = sign * rest * w * 0.5
        elseif kind == "sides" then
          m.part = rest * w * 0.4
        end
      end
      return view.build(w, h, over, m)
    end
    local out = if old ~= nil then lanes(old, cur, s, -dir, 0) else {}
    for _, lane in ipairs(lanes(cur, old, 1 - s, dir, #out * h)) do
      table.insert(out, lane)
    end
    return out
  end

  -- Everything over the light, for a pill of this size, as one node that starts `above` pixels too
  -- low. It is as big as the pill, because the light under it would keep the pointer to itself.
  function api.content(w: number, h: number, above: number): any
    local left, right = sides.left.at, sides.right.at
    local inner = math.max(0, w - left - right)
    local nodes = { ui.column({ key = "pill-text", width = inner, height = h, gap = 0, translateX = left }, textLanes(inner, h)) }
    for _, where in ipairs({ "left", "right" }) do
      local m, at = marks[where], sides[where].at
      if m ~= nil and #m.nodes > 0 and at > 0.5 then
        local row = {}
        for _, build in ipairs(m.nodes) do
          table.insert(row, build(h))
        end
        table.insert(nodes, ui.row({
          key = "marks-" .. where,
          width = m.drawn,
          height = h,
          gap = 2,
          align = "center",
          justify = if where == "left" then "end" else "start",
          translateX = if where == "left" then 0 else w - m.drawn,
          translateY = -#nodes * h,
          opacity = common.clamp(at / math.max(1, m.width), 0, 1),
        }, row))
      end
    end
    return ui.column({ key = "pill-content", width = w, height = h, gap = 0, align = "start", translateY = -above }, nodes)
  end

  return api
end

return V
