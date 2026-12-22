--!nonstrict
-- Draws the pill's text lanes (left, center, right) from the user's layout. Shared by the bar
-- widget and the preview in the Settings tab.

local common = require("./common.luau")
local S = require("./settings.luau")

local V = {}

local PAD = 14
local GAP = 6
local LANE_GAP = 10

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
  elseif ctx.event == "input" then
    return if ctx.count <= 1 then "Needs input" else (tostring(ctx.count) .. " need input")
  end
  return if ctx.count <= 1 then "Working" else (tostring(ctx.count) .. " working")
end

local function elapsed(ctx: { [string]: any }): string
  if ctx.duration ~= nil then
    return common.formatDuration(ctx.duration)
  end
  local first: number? = nil
  for _, item in ipairs(ctx.items) do
    local start = tonumber(item.start) or 0
    if start > 0 then
      first = math.min(first or start, start)
    end
  end
  return if first ~= nil then common.formatDuration(ctx.now / 1000 - first) else ""
end

-- One lane item as pieces of { w = estimated width, node = (maxWidth) -> node, flex = may be cut }.
-- ponytail: widths are estimated from the character count, the host cannot measure text here.
local function pieces(id: string, ctx: { [string]: any }): { any }
  local function glyph(key: string, name: string, color: string)
    return { w = 16, node = function()
      return ui.glyph({ key = key, name = name, size = 15, color = color })
    end }
  end
  local function text(value: string, perChar: number?, weight: string?)
    if value == "" then
      return nil
    end
    local w = common.len(value) * (perChar or 7.6) + 2
    return { w = w, text = true, flex = perChar == nil, node = function(maxWidth: number)
      return ui.label({
        key = "pill-" .. id,
        text = value,
        fontSize = if id == "clock" and ctx.event == "idle" then 14 else 13,
        fontWeight = weight or "semibold",
        color = ctx.textColor,
        shadow = ctx.shadow,
        maxLines = 1,
        maxWidth = maxWidth,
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
    return { glyph("pill-icon", ctx.glyph, ctx.iconColor) }
  elseif id == "state" then
    return { glyph("pill-state", if ctx.up == false then "plug-connected-x" else "plug-connected", if ctx.up == false then "error" else ctx.iconColor) }
  elseif id == "message" then
    return { text(ctx.message or "") }
  elseif id == "app" then
    return { text(ctx.app or "") }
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
    for i = 1, math.min(4, math.max(1, ctx.count)) do
      local item = ctx.items[i]
      table.insert(dots, ui.box({ key = "dot-" .. tostring(i), width = 6, height = 6, radius = 3, fill = tostring(if item ~= nil and item.color then item.color else ctx.color) }))
    end
    return { { w = #dots * 9 - 3, node = function()
      return ui.row({ key = "pill-dots", align = "center", gap = 3 }, dots)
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
    return { text(elapsed(ctx), 8, "medium") }
  end
  return {}
end

-- The width on its way to `target`, `ms` after it was `cur`.
function V.ease(cur: number, target: number, ms: number): number
  local diff = target - cur
  return if math.abs(diff) < 1 then target else cur + diff * (1 - math.exp(-common.clamp(ms, 10, 100) * 0.0115))
end

function V.idleContext(): { [string]: any }
  return { event = "idle", glyph = "sparkles", color = "primary", items = {}, count = 0 }
end

-- A "peek" shows for a moment what a setting does, while the user changes it in the Settings tab:
-- { fromMs, untilMs, event = "idle"?, layout?, idleWidth?, maxWidth?, stretch? }
function V.peeking(peek: any, now: number): boolean
  return type(peek) == "table" and now >= (peek.fromMs or 0) and now < peek.untilMs
end

-- `ctx` as the peek wants it.
function V.applyPeek(ctx: { [string]: any }, peek: { [string]: any }): { [string]: any }
  local out = if peek.event == "idle" then V.idleContext() else ctx
  out.layout, out.idleWidth, out.maxWidth, out.stretch = peek.layout, peek.idleWidth, peek.maxWidth, peek.stretch
  return out
end

-- ctx: event, count, items (agents), glyph, color, message, app, up, duration, gaming, now, and
-- from a peek: layout, idleWidth, maxWidth, stretch (as wide as allowed).
-- Returns the width the pill wants and a function that builds the lanes for any width, stacked
-- so that the first one starts `above` pixels above its place in the column.
function V.layout(ctx: { [string]: any }): (number, (number, number, number) -> { any })
  local light = ctx.event ~= "idle"
  local dark = noctalia.isDarkMode()
  ctx.shadow = light and dark
  ctx.textColor = if light and dark then "#F8FAFC" else "on_surface"
  -- On the light an icon in the light's own color would be hard to see.
  ctx.iconColor = if light and S.get("anim_" .. ctx.event) ~= "none" then ctx.textColor else ctx.color
  local fmt = S.get("clock_format")
  ctx.clock = noctalia.formatTime(if fmt == "" then (noctalia.timeFormat() or "{:%H:%M}") else fmt)

  local layout = ctx.layout or S.get("text_" .. ctx.event)
  local built = {}
  for _, lane in ipairs(S.LANES) do
    local row = {}
    for _, id in ipairs(layout[lane]) do
      for _, piece in ipairs(pieces(id, ctx)) do
        local prev = row[#row]
        if prev ~= nil and prev.text and piece.text then
          table.insert(row, { w = 4, node = function()
            return ui.label({ key = "pill-sep-" .. id, text = "·", fontSize = 12, color = ctx.textColor, opacity = 0.6 })
          end })
        end
        table.insert(row, piece)
      end
    end
    built[lane] = row
  end

  -- Width of the whole pill when cuttable text is scaled by `k`. The center stays centered, so
  -- both sides need as much room as the wider one.
  local function wanted(k: number): number
    local w = {}
    for lane, row in pairs(built) do
      local sum = math.max(0, #row - 1) * GAP
      for _, piece in ipairs(row) do
        sum += if piece.flex then piece.w * k else piece.w
      end
      w[lane] = sum
    end
    local side = math.max(w.left, w.right)
    local inner = if #built.center > 0
      then w.center + (if side > 0 then 2 * (side + LANE_GAP) else 0)
      else w.left + w.right + (if w.left > 0 and w.right > 0 then LANE_GAP + 4 else 0)
    return inner + 2 * PAD
  end

  local narrowest = ctx.idleWidth or S.get("idle_width")
  local widest = math.max(ctx.maxWidth or S.get("max_width"), narrowest)
  local k = 1
  while k > 0.02 and wanted(k) > widest do
    k *= 0.97
  end
  local width = if ctx.stretch then widest else common.clamp(math.ceil(wanted(k)), narrowest, widest)

  return width, function(w: number, h: number, above: number): { any }
    local out = {}
    for _, lane in ipairs(S.LANES) do
      local row = built[lane]
      if #row > 0 then
        local nodes = {}
        for _, piece in ipairs(row) do
          table.insert(nodes, piece.node(if piece.flex and k < 1 then math.max(24, piece.w * k + 8) else nil))
        end
        table.insert(out, ui.row({
          key = "lane-" .. lane,
          width = w,
          height = h,
          translateY = -(above + #out * h),
          align = "center",
          justify = if lane == "left" then "start" elseif lane == "right" then "end" else "center",
          paddingH = PAD,
          gap = GAP,
        }, nodes))
      end
    end
    return out
  end
end

return V
