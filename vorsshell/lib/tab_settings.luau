--!nonstrict
-- Settings tab: every VorsShell setting, one page per topic and nothing deeper. The Pill page has a
-- row per event in each of its cards; the other pages are plain cards of rows from lib/settings.luau.
-- An island in the header, a copy of the pill with the real light, shows what is being changed.

local common = require("./common.luau")
local S = require("./settings.luau")
local pillView = require("./pill_view.luau")
local ui_h = require("./ui_helpers.luau")

local M = {}

local PAGES = {
  { id = "pill", label = "Pill" },
  { id = "agents", label = "Agents" },
  { id = "hardware", label = "Hardware" },
  { id = "gaming", label = "Gaming" },
  { id = "tools", label = "Tools" },
}

-- What starts each event's preview.
local PLAY = {
  idle = { "clear_previews" },
  working = { "demo_working", { count = 3 } },
  input = { "demo_input", { active = true } },
  finish = { "test_done", { now = true } },
  notification = { "test_notification", { now = true } },
  connection = { "test_connection", { now = true } },
  capture = { "test_capture" },
}

M.ISLAND_H = 36
local PEEK_MS = 1500 -- about a second at full width, plus the way there
local SHOW_MS = 6000 -- how long the island shows an event that has no end of its own

local function flip(): { [string]: any }
  return { event = "idle", hover = if S.get("hover") then "flip" else nil }
end
-- Settings that show in the pill's size, clock or movement: what the pill does for a moment.
local PEEKS: { [string]: (any) -> { [string]: any } } = {
  idle_width = function(v)
    return { event = "idle", idleWidth = v }
  end,
  max_width = function(v)
    return { event = "idle", maxWidth = v, stretch = true }
  end,
  clock_format = function()
    return { event = "idle", layout = { left = {}, center = { "clock" }, right = {} } }
  end,
  date_format = function()
    return { event = "idle", layout = { left = {}, center = { "date", "clock" }, right = {} } }
  end,
  transition = flip,
  transition_ms = flip,
}
-- An event's setting, by the start of its key: the card it is in.
local CARDS = { anim = "anim", color = "anim", speed = "anim", strength = "anim", text = "text", seconds = "text", hover = "hover" }
local AGENT_COLORS = {
  color_claude = "claude",
  color_codex = "codex",
  color_antigravity = "antigravity",
  color_opencode = "opencode",
  color_copilot = "copilot",
  color_default_agent = "default",
}

local function indexOf(options: { any }, id: any): number
  for i, o in ipairs(options) do
    if o.id == id then
      return i - 1
    end
  end
  return 0
end

local function labels(options: { any }): { string }
  local out = {}
  for _, o in ipairs(options) do
    table.insert(out, o.label)
  end
  return out
end

local function mix(a: number, b: number, t: number): number
  return a + (b - a) * t
end

function M.create(onRedraw: () -> ())
  local page = "pill"
  local card, eventId = "text", "idle" -- what the island shows until `showUntil`; "mark" is what is in use, with the clock
  local showUntil = 0
  local openRow: string? = nil -- the row whose details are open, as "<card>_<event>"
  local previewing = false
  local addTo: string? = nil -- lane whose "Add" list is open
  local drafts: { [string]: any } = {} -- slider values while dragging
  local newSnippet = { name = "", text = "" }
  local peek: { [string]: any }? = nil -- what the island shows for a moment
  local onlyAgent: string? = nil -- family whose color was just changed
  local onlyCapture: string? = nil -- the same for what is in use
  local swap = pillView.swapper()
  local full, fullMs = 0, 0 -- how far a message is open
  local moving, peeking, animating = false, false, false
  local pointed = false -- the pointer is on the island

  local function animate()
    if not animating then
      animating = true
      panel.setNeedsFrameTick(true)
    end
  end

  -- What the island is about: the last thing touched, then the row that is open, then the clock.
  local function shown(now: number): (string, string)
    if page == "agents" then
      return "text", "working"
    elseif page == "pill" and now < showUntil then
      return card, eventId
    elseif page == "pill" and openRow ~= nil then
      local c, id = string.match(openRow, "^(%a+)_(%a+)$")
      return tostring(c), tostring(id)
    end
    return "text", "idle"
  end

  local function stop()
    onlyAgent, peek, showUntil = nil, nil, 0
    if previewing then
      previewing = false
      common.sendServiceCmd("clear_previews")
    end
  end

  local function play(id: string)
    if previewing then
      common.sendServiceCmd("clear_previews")
    end
    previewing = id ~= "idle"
    if id == "working" and onlyAgent ~= nil then
      common.sendServiceCmd("demo_working", { families = { onlyAgent } })
    elseif id == "capture" then
      common.sendServiceCmd("test_capture", { kind = onlyCapture, now = true, quiet = card == "mark" })
    else
      common.sendServiceCmd(PLAY[id][1], PLAY[id][2])
    end
  end

  -- Plays an event in the island, and on the pill in the bar where that is in view.
  local function show(inCard: string, id: string, capture: string?)
    local now = noctalia.nowMs()
    card, eventId, onlyAgent, onlyCapture, peek = inCard, id, nil, capture, nil
    local sec = if id == "idle" then 0 else S.get("seconds_" .. id)
    showUntil = now + (if sec == 0 then SHOW_MS else common.clamp(sec * 1000, 3000, 15000))
    play(id)
    noctalia.state.set("pill_peek", if inCard == "hover" then { event = if id == "idle" then id else nil, hover = true, untilMs = showUntil } else nil)
    animate()
  end

  -- Shows what a setting does. `dragging`: a slider is still held, so stay there.
  local function showEffect(key: string, value: any, dragging: boolean)
    if PEEKS[key] ~= nil then
      stop()
      local p = PEEKS[key](value)
      p.untilMs = noctalia.nowMs() + (if dragging then 4000 else PEEK_MS)
      peek = p
      noctalia.state.set("pill_peek", p)
      animate()
      return
    elseif dragging then
      return
    end
    local kind, id = string.match(key, "^(%a+)_(%a+)$")
    if AGENT_COLORS[key] ~= nil then
      onlyAgent = AGENT_COLORS[key]
      play("working")
    elseif S.EVENT[id] ~= nil and CARDS[kind] ~= nil then
      show(CARDS[kind], id)
    elseif kind == "color" and S.CAPTURE[id] ~= nil and card ~= "mark" then
      show("anim", "capture", id)
    elseif S.CAPTURE[id] ~= nil then
      show("mark", "capture", id)
    elseif key == "color_source" or key == "color_mode" or key == "panel_glow" then
      show("anim", "working")
    elseif key == "style" then
      show("anim", if eventId ~= "idle" then eventId else "working")
    elseif key == "hover_size" then
      show("hover", if value == "full" then "notification" else "idle")
    elseif key == "hover" then
      show("hover", "idle")
    end
  end

  local function save(key: string, value: any)
    drafts[key] = nil
    S.set(key, value)
    if page == "pill" or page == "agents" then
      showEffect(key, value, false)
    end
    onRedraw()
  end

  -- ── Rows ──

  local function pickColor(key: string, value: string)
    noctalia.openColorPicker(value, function(picked)
      if picked ~= nil then
        save(key, common.normalizeHex(picked, value))
      end
    end)
  end

  local function control(d: any): any
    local value = if drafts[d.key] ~= nil then drafts[d.key] else S.get(d.key)
    if d.t == "bool" then
      return ui.toggle({
        key = "set-" .. d.key,
        checked = value,
        onChange = function(v)
          save(d.key, tostring(v) == "true")
        end,
      })
    elseif d.t == "int" or d.t == "double" then
      local shown = if d.t == "int" then string.format("%d", value) else string.format("%.1f", value)
      return ui.row({ align = "center", gap = 8 }, {
        ui.slider({
          key = "set-" .. d.key,
          width = 120,
          min = d.min,
          max = d.max,
          step = d.step,
          value = value,
          controlSize = "sm",
          onChange = function(v)
            local n = tonumber(v) or value
            drafts[d.key] = if d.t == "int" then math.floor(n + 0.5) else n
            showEffect(d.key, drafts[d.key], true)
            onRedraw()
          end,
          onDragEnd = function()
            if drafts[d.key] ~= nil then
              save(d.key, drafts[d.key])
            end
          end,
        }),
        ui.row({ width = if d.zero ~= nil then 86 else 58 }, { ui.label({
          text = if value == 0 and d.zero ~= nil then d.zero else (shown .. (if d.unit ~= nil then (if #d.unit > 1 then " " else "") .. d.unit else "")),
          fontSize = 12,
          fontWeight = "medium",
          color = "on_surface",
          maxLines = 1,
        }) }),
      })
    elseif d.t == "select" then
      local options = if string.sub(d.key, 1, 5) == "anim_" then S.animOptions() else d.options
      return ui.select({
        key = "set-" .. d.key,
        width = 170,
        options = labels(options),
        selectedIndex = indexOf(options, value),
        controlSize = "sm",
        onChange = function(idx)
          local o = options[(tonumber(idx) or 0) + 1]
          if o ~= nil and o.id ~= value then
            save(d.key, o.id)
          end
        end,
      })
    elseif d.t == "color" then
      return ui.row({
        key = "set-" .. d.key,
        align = "center",
        gap = 8,
        onClick = function()
          pickColor(d.key, value)
        end,
      }, {
        ui.label({ text = value, fontSize = 12, color = "on_surface_variant" }),
        ui.box({ width = 34, height = 20, radius = 10, fill = value, border = "outline_variant", borderWidth = 1 }),
      })
    end
    return ui.input({
      key = "set-" .. d.key,
      width = 190,
      value = value,
      placeholder = "Press Enter to save",
      controlSize = "sm",
      onSubmit = function(v)
        save(d.key, noctalia.string.trim(tostring(v)))
      end,
    })
  end

  local function rowOf(key: string, label: string, hint: string?, right: any): any
    return ui.row({ key = "row-" .. key, align = "center", gap = 10, minHeight = 32 }, {
      ui.column({ gap = 1, flexGrow = 1 }, {
        ui.label({ text = label, fontSize = 13, color = "on_surface", maxLines = 1 }),
        if hint ~= nil then ui.label({ text = hint, fontSize = 11, color = "on_surface_variant", maxLines = 3 }) else nil,
      }),
      right,
    })
  end

  -- Snippets: name and text, one row each, plus a row to add one.
  local function mapRows(d: any): { any }
    local map = table.clone(S.get(d.key))
    local names = {}
    for name in pairs(map) do
      table.insert(names, name)
    end
    table.sort(names)
    local out = { ui.label({ text = d.hint, fontSize = 11, color = "on_surface_variant", maxLines = 2 }) }
    for _, name in ipairs(names) do
      table.insert(out, ui.row({ key = "map-" .. name, align = "center", gap = 8 }, {
        ui.row({ width = 90 }, { ui.label({ text = name, fontSize = 13, color = "on_surface", maxLines = 1 }) }),
        ui.input({
          key = "map-text-" .. name,
          flexGrow = 1,
          value = tostring(map[name]),
          placeholder = "Press Enter to save",
          controlSize = "sm",
          onSubmit = function(v)
            map[name] = tostring(v)
            save(d.key, map)
          end,
        }),
        ui.button({
          key = "map-del-" .. name,
          glyph = "trash",
          glyphSize = 14,
          variant = "ghost",
          controlSize = "sm",
          tooltip = "Delete",
          onClick = function()
            map[name] = nil
            save(d.key, map)
          end,
        }),
      }))
    end
    local function add()
      local name = noctalia.string.trim(newSnippet.name)
      if name ~= "" and newSnippet.text ~= "" then
        map[name] = newSnippet.text
        newSnippet = { name = "", text = "" }
        save(d.key, map)
      end
    end
    local count = tostring(#names) -- a new key gives empty inputs after adding
    table.insert(out, ui.row({ key = "map-new", align = "center", gap = 8 }, {
      ui.input({ key = "map-new-name-" .. count, width = 90, placeholder = "Name", controlSize = "sm", onChange = function(v)
        newSnippet.name = tostring(v)
      end }),
      ui.input({ key = "map-new-text-" .. count, flexGrow = 1, placeholder = "Text", controlSize = "sm", onChange = function(v)
        newSnippet.text = tostring(v)
      end, onSubmit = add }),
      ui.button({ key = "map-add", glyph = "plus", glyphSize = 14, variant = "secondary", controlSize = "sm", tooltip = "Add", onClick = add }),
    }))
    return out
  end

  local function rows(defs: { any }): { any }
    local out = {}
    for _, d in ipairs(defs) do
      if d.t == "map" then
        for _, node in ipairs(mapRows(d)) do
          table.insert(out, node)
        end
      elseif d.when == nil or S.get(d.when) then
        table.insert(out, rowOf(d.key, d.label, d.hint, control(d)))
      end
    end
    return out
  end

  -- ── Text lanes ──

  local function setLane(key: string, change: ({ [string]: { string } }) -> ())
    local cur = S.get(key)
    local copy = { left = table.clone(cur.left), center = table.clone(cur.center), right = table.clone(cur.right) }
    change(copy)
    save(key, copy)
  end

  local function removeItem(lanes: { [string]: { string } }, item: string)
    for _, lane in ipairs(S.LANES) do
      local at = table.find(lanes[lane], item)
      if at ~= nil then
        table.remove(lanes[lane], at)
      end
    end
  end

  -- `key`: the text being edited.
  local function laneEditor(key: string): { any }
    local layout = S.get(key)
    local m = ui_h.metrics()
    -- `target`: "<lane>|<item it goes before>", or "<lane>|" for the end.
    local function onDrop(item: string, target: string)
      local lane, before = string.match(target, "^(%a+)|(.*)$")
      if lane == nil or before == item then
        return
      end
      setLane(key, function(lanes)
        removeItem(lanes, item)
        table.insert(lanes[lane], table.find(lanes[lane], before) or #lanes[lane] + 1, item)
      end)
    end
    local columns = {}
    local used = {}
    for _, lane in ipairs(S.LANES) do
      local function gap(before: string): any
        return ui.dropZone({
          key = "gap-" .. lane .. "-" .. before,
          accepts = { "pill-item" },
          value = lane .. "|" .. before,
          onDrop = onDrop,
          height = 3,
          expandOnDrag = true,
          hitSlop = 14,
        })
      end
      local cards = {}
      for _, item in ipairs(layout[lane]) do
        used[item] = true
        table.insert(cards, gap(item))
        table.insert(cards, ui.row({
          key = "item-" .. item,
          align = "center",
          gap = 5,
          paddingH = 6,
          height = 28,
          radius = m.chipRadius,
          fill = "surface_container_highest",
        }, {
          ui.dragSource({ key = "grip-" .. item, dragType = "pill-item", payload = item, previewAncestor = 1, liftFromLayout = true, width = 14, height = 24, align = "center", justify = "center" }, {
            ui.glyph({ name = "menu-2", size = 12, color = "on_surface_variant" }),
          }),
          ui.glyph({ name = S.ITEMS[item].glyph, size = 13, color = "primary" }),
          ui.label({ text = S.ITEMS[item].label, fontSize = 12, color = "on_surface", flexGrow = 1, maxLines = 1 }),
          ui.row({
            key = "remove-" .. item,
            width = 18,
            height = 24,
            align = "center",
            justify = "center",
            tooltip = "Remove",
            onClick = function()
              setLane(key, function(lanes)
                removeItem(lanes, item)
              end)
            end,
          }, { ui.glyph({ name = "x", size = 12, color = "on_surface_variant" }) }),
        }))
      end
      table.insert(cards, gap(""))
      table.insert(cards, ui.button({
        key = "add-" .. lane,
        text = "Add",
        glyph = if addTo == lane then "chevron-up" else "plus",
        glyphSize = 12,
        fontSize = 12,
        variant = if addTo == lane then "secondary" else "ghost",
        controlSize = "sm",
        onClick = function()
          addTo = if addTo == lane then nil else lane
          onRedraw()
        end,
      }))
      table.insert(columns, ui.column({ key = "lane-col-" .. lane, flexGrow = 1, minWidth = 110, gap = 4 }, {
        ui.label({ text = string.upper(string.sub(lane, 1, 1)) .. string.sub(lane, 2), fontSize = 11, color = "on_surface_variant" }),
        ui.dropZone({
          key = "lane-drop-" .. lane,
          accepts = { "pill-item" },
          value = lane .. "|",
          onDrop = onDrop,
          gap = 1,
          padding = 5,
          radius = m.itemRadius,
          fill = "surface_container_high/0.6",
        }, cards),
      }))
    end

    local out = { ui.row({ key = "lanes", gap = 6, align = "stretch" }, columns) }
    if addTo ~= nil then
      local chips, line = {}, {}
      for _, item in ipairs(S.EVENT_ITEMS[S.DEFS[key].event]) do
        if not used[item] then
          table.insert(line, ui.button({
            key = "pick-" .. item,
            text = S.ITEMS[item].label,
            glyph = S.ITEMS[item].glyph,
            glyphSize = 12,
            fontSize = 12,
            variant = "outline",
            controlSize = "sm",
            onClick = function()
              local lane = addTo
              addTo = nil
              setLane(key, function(lanes)
                table.insert(lanes[lane], item)
              end)
            end,
          }))
          if #line == 4 then
            table.insert(chips, ui.row({ gap = 6 }, line))
            line = {}
          end
        end
      end
      if #line > 0 then
        table.insert(chips, ui.row({ gap = 6 }, line))
      end
      if #chips == 0 then
        table.insert(chips, ui.label({ text = "Everything is already in the pill.", fontSize = 12, color = "on_surface_variant" }))
      end
      table.insert(out, ui.column({ key = "picks", gap = 6 }, chips))
    end
    return out
  end

  -- ── Island ──

  local function agentColor(family: string): string
    local d = S.DEFS["color_" .. family]
    return S.get(if d ~= nil then d.key else "color_default_agent")
  end

  local function sampleCaptures(now: number): { any }
    local used = {}
    for _, kind in ipairs(if onlyCapture ~= nil then { onlyCapture } else { "camera", "mic" }) do
      table.insert(used, { kind = kind, app = if kind == "screen" then "" else "Firefox", start = now / 1000 - 134 })
    end
    return used
  end

  local function sample(eventId: string, now: number): { [string]: any }
    if eventId == "capture" then
      local ctx = pillView.captureContext(sampleCaptures(now))
      ctx.seq, ctx.now = 0, now
      return ctx
    end
    local items = {}
    for i, agent in ipairs(common.DEMO_AGENTS) do
      local wanted = if eventId == "working" and onlyAgent ~= nil then agent.family == onlyAgent else i <= (if eventId == "working" then 3 else 1)
      if wanted then
        local a = table.clone(agent)
        a.color = agentColor(a.family)
        a.start = now / 1000 - 60 * i
        a.createdAt = now / 1000 - 40
        table.insert(items, a)
      end
    end
    local ctx: { [string]: any } = { event = eventId, items = items, count = #items, now = now, gaming = false, glyph = "sparkles", color = "primary" }
    if eventId == "input" then
      ctx.glyph = "help-circle"
    elseif eventId == "finish" then
      ctx.glyph, ctx.message, ctx.duration = "circle-check", "shop finished · 2m 14s", 134
    elseif eventId == "notification" then
      ctx.glyph, ctx.app, ctx.message = "bell", "Messages", "Alex: Are we still on for lunch tomorrow?"
      ctx.title, ctx.body = "Alex", "Are we still on for lunch tomorrow? I booked a table for half past twelve."
    elseif eventId == "connection" then
      ctx.glyph, ctx.message = "headphones", "Headphones"
    end
    if S.DEFS["color_" .. eventId] ~= nil then
      ctx.color = S.get("color_" .. eventId)
    end
    return ctx
  end

  -- Is the light of the shown event on right now?
  local function lit(id: string): boolean
    -- The clock has no light. It can be back a moment before `onTick` ends the preview.
    if not previewing or id == "idle" or S.get("anim_" .. id) == "none" then
      return false
    elseif id == "finish" then
      return noctalia.state.get("agent_finish") ~= nil
    end
    return id == "working" or id == "input" or noctalia.state.get("pill_event") ~= nil
  end

  -- The open message, as panel_message.luau draws it.
  local function message(ctx: { [string]: any }, h: number): any
    return ui.row({ width = common.MESSAGE_W, height = h, padding = 14, gap = 12, align = "start" }, {
      ui.column({ width = 32, height = 32, radius = 16, fill = tostring(ctx.color) .. "33", align = "center", justify = "center" }, {
        ui.glyph({ name = ctx.glyph, size = 17, color = ctx.color }),
      }),
      ui.column({ gap = 2, flexGrow = 1 }, {
        ui.label({ text = ctx.app, fontSize = 11, color = "on_surface_variant", maxLines = 1 }),
        ui.label({ text = ctx.title, fontSize = 13, fontWeight = "semibold", color = "on_surface", maxLines = 1 }),
        ui.label({ text = ctx.body, fontSize = 13, color = "on_surface", maxLines = 3, maxWidth = common.MESSAGE_W - 88 }),
      }),
    })
  end

  local api = {}

  -- The pill in the panel's header, for a line that is `room` wide and keeps `side` free at both
  -- ends. It lies over the page, so a message can open down over it. Returns the node, its width,
  -- and how far a message is open (0 to 1).
  function api.island(room: number, side: number): (any, number, number)
    local now = noctalia.nowMs()
    local inCard, id = shown(now)
    local ctx = sample(if inCard == "mark" then "idle" else id, now)
    if pillView.peeking(peek, now) then
      ctx = pillView.applyPeek(ctx, peek :: any)
      ctx.now = now
    end
    local held = inCard == "hover"
    local hovered = pillView.peekHover((pointed or held) and S.get("hover"), peek, now)
    ctx.captures = if id == "capture" and peek == nil then sampleCaptures(now) else nil
    ctx.actions = pointed or held
    local opens = ctx.event == "notification"
      and ((hovered and S.get("hover_size") == "full") or (not held and now < showUntil and S.get("full_message")))
    -- On its way to full it keeps its usual text.
    moving = swap.step(pillView.view(ctx, hovered and not opens), now)

    local goal = if opens then 1 else 0
    if full ~= goal then
      local step = common.clamp(now - fullMs, 0, 50) / (S.get("transition_ms") * 1.2)
      full = if noctalia.getSetting("shell.animation.enabled") == false then goal else common.clamp(full + (if opens then step else -step), 0, 1)
      moving = moving or full ~= goal
    end
    fullMs = now
    if moving then
      animate()
    end

    local open = full * full * (3 - 2 * full)
    -- While it closes, the pill is already about something else.
    local msg = if ctx.event == "notification" then ctx else sample("notification", now)
    local size = common.messagePanel(msg)
    local w = math.floor(mix(swap.width(), common.MESSAGE_W, open) + 0.5)
    local h = math.floor(mix(M.ISLAND_H, size.h, open) + 0.5)
    local radius = mix(M.ISLAND_H / 2, ui_h.metrics().cardRadius, open)
    local on = lit(ctx.event)
    local layers, above = {}, 0
    local function layer(node: any)
      table.insert(layers, node)
      above += h
    end
    local socket = tostring(noctalia.state.get("wave_socket") or "")
    if on and socket ~= "" then
      layer(ui.pixelStream({ key = "island-wave", path = socket, width = w, height = h, radius = radius, fit = "stretch", opacity = 1 - open }))
      if open > 0 and S.get("panel_glow") then
        layer(ui.pixelStream({ key = "island-glow", path = noctalia.pluginDataDir() .. "/" .. size.id .. "-wave.sock", width = w, height = h, radius = radius, fit = "stretch", opacity = open, translateY = -above }))
      end
    end
    layer(ui.column({ key = "island-text", width = w, height = h, gap = 0, translateY = -above, opacity = common.clamp(1 - 2 * open, 0, 1) }, { swap.content(w, M.ISLAND_H, 0) }))
    if open > 0 then
      layer(ui.column({ key = "island-message", width = w, height = h, gap = 0, align = "center", translateY = -above, opacity = common.clamp(2 * open - 1, 0, 1) }, { message(msg, size.h) }))
    end
    -- On top: the light would keep the pointer to itself.
    layer(ui.box({ key = "island-pointer", width = w, height = h, translateY = -above, onHover = function(entered)
      pointed = tostring(entered) == "true"
      onRedraw()
    end }))

    -- Wider than its line: shown smaller.
    local scale = math.min(1, (room - 2 * side) / w)
    return ui.column({
      key = "island",
      width = w,
      height = h,
      translateX = (room - w) / 2,
      scale = scale,
      radius = radius,
      gap = 0,
      clip = true,
      fill = "surface_container",
      border = if on then nil else "outline_variant",
      borderWidth = if on then 0 else 1,
    }, layers), w * scale, open
  end

  -- ── Pill page ──

  local function openAsCard(): any
    local d = S.DEFS.open_as
    local options = {}
    for _, o in ipairs(d.options) do
      table.insert(options, { label = o.label, value = o.id, glyph = o.glyph })
    end
    return ui_h.card(nil, { key = "card-open", padding = 8 }, {
      ui.row({ align = "center", gap = 10, paddingH = 6 }, {
        ui.label({ text = d.label, fontSize = 13, fontWeight = "semibold", color = "on_surface", flexGrow = 1, maxLines = 1 }),
        ui.segmented({
          key = "set-open_as",
          options = options,
          selectedIndex = indexOf(d.options, S.get("open_as")),
          onChange = function(idx)
            save("open_as", d.options[(tonumber(idx) or 0) + 1].id)
          end,
        }),
      }),
    })
  end

  local function styleCard(): any
    local cur = S.style()
    local m = ui_h.metrics()
    local cards = {}
    for _, st in ipairs(S.STYLES) do
      local on = st.id == cur.id
      table.insert(cards, ui.column({
        key = "style-" .. st.id,
        flexGrow = 1,
        height = 56,
        gap = 5,
        align = "center",
        justify = "center",
        radius = m.itemRadius,
        fill = if on then "primary/0.18" else "surface_container_high/0.6",
        border = if on then "primary" else "outline_variant/0.4",
        borderWidth = if on then 2 else 1,
        tooltip = st.hint,
        onClick = function()
          openRow, addTo = nil, nil
          save("style", st.id)
        end,
      }, {
        ui.glyph({ name = st.glyph, size = 18, color = if on then "primary" else "on_surface" }),
        ui.label({ text = st.label, fontSize = 12, fontWeight = if on then "semibold" else "medium", color = "on_surface", maxLines = 1 }),
      }))
    end
    return ui_h.card("Style", {
      key = "card-style",
      glyph = "palette",
      right = if S.styleChanged() then ui.button({
        key = "style-reset",
        text = "Reset",
        glyph = "arrow-back-up",
        glyphSize = 13,
        variant = "ghost",
        controlSize = "sm",
        tooltip = "Undo your changes to " .. cur.label,
        onClick = function()
          S.resetStyle()
          showEffect("style", cur.id, false)
          onRedraw()
        end,
      }) else nil,
    }, { ui.row({ gap = 6 }, cards) })
  end

  local function iconButton(key: string, glyph: string, tooltip: string, onClick: () -> (), on: boolean?): any
    return ui.button({ key = key, glyph = glyph, glyphSize = 14, variant = if on then "secondary" else "ghost", controlSize = "sm", tooltip = tooltip, onClick = onClick })
  end

  -- One event in a card: its name, where a click shows it in the island, and its controls. With
  -- `details` a last button opens them under the row; one row is open at a time.
  local function eventRow(inCard: string, e: any, controls: { any }, details: (() -> { any })?): any
    local id = inCard .. "_" .. e.id
    local now = noctalia.nowMs()
    local open = openRow == id
    local on = open or (now < showUntil and card == inCard and eventId == e.id)
    local row = {
      ui.row({ key = "show-" .. id, flexGrow = 1, height = 34, align = "center", gap = 8, onClick = function()
        show(inCard, e.id)
        onRedraw()
      end }, {
        ui.glyph({ name = e.glyph, size = 15, color = if on then "primary" else "on_surface_variant" }),
        ui.label({ text = e.label, fontSize = 13, fontWeight = if on then "semibold" else "normal", color = "on_surface", maxLines = 1 }),
      }),
    }
    table.move(controls, 1, #controls, 2, row)
    if details ~= nil then
      table.insert(row, iconButton("open-" .. id, if open then "chevron-up" elseif inCard == "anim" then "adjustments-horizontal" else "pencil", if inCard == "anim" then "Colors, speed and strength" else "Change its parts", function()
        addTo = nil
        openRow = if open then nil else id
        show(inCard, e.id)
        onRedraw()
      end, open))
    else
      table.insert(row, ui.box({ width = 32, height = 1, fill = "#00000000" })) -- keeps the columns straight
    end
    local nodes = { ui.row({ key = "row-" .. id, align = "center", gap = 6, paddingH = 8, radius = ui_h.metrics().itemRadius, fill = if on then "primary/0.10" else "#00000000" }, row) }
    if open and details ~= nil then
      table.insert(nodes, ui.column({ key = "details-" .. id, gap = 8, paddingH = 8, paddingV = 4 }, details()))
    end
    return ui.column({ key = "event-" .. id, gap = 4 }, nodes)
  end

  -- The rows of a card, without the events the pill does not show at all.
  local function eventRows(inCard: string, row: (any) -> any): { any }
    local out = {}
    for _, e in ipairs(S.EVENTS) do
      local switch = S.EVENT_SWITCH[e.id]
      if (inCard == "text" or switch == nil or S.get(switch)) and (inCard ~= "anim" or e.id ~= "idle") then
        table.insert(out, row(e))
      end
    end
    return out
  end

  local function swatch(key: string): any
    local value = S.get(key)
    return ui.row({ key = "set-" .. key, height = 28, align = "center", tooltip = "Color", onClick = function()
      pickColor(key, value)
    end }, { ui.box({ width = 34, height = 20, radius = 10, fill = value, border = "outline_variant", borderWidth = 1 }) })
  end

  -- What the pill shows for as long as something is in use.
  local function marksCard(): any
    local nodes = {}
    for _, c in ipairs(S.CAPTURES) do
      local on = card == "mark" and onlyCapture == c.id and noctalia.nowMs() < showUntil
      local side = S.DEFS["side_" .. c.id]
      local sides = {}
      for _, o in ipairs(side.options) do
        table.insert(sides, { label = o.label, value = o.id })
      end
      table.insert(nodes, ui.row({ key = "row-mark_" .. c.id, align = "center", gap = 6, paddingH = 8, radius = ui_h.metrics().itemRadius, fill = if on then "primary/0.10" else "#00000000" }, {
        ui.row({ key = "show-mark_" .. c.id, flexGrow = 1, height = 34, align = "center", gap = 8, onClick = function()
          show("mark", "capture", c.id)
          onRedraw()
        end }, {
          ui.glyph({ name = c.glyph, size = 15, color = if on then "primary" else "on_surface_variant" }),
          ui.label({ text = c.label, fontSize = 13, fontWeight = if on then "semibold" else "normal", color = "on_surface", maxLines = 1 }),
        }),
        swatch("color_" .. c.id),
        control(S.DEFS["mark_" .. c.id]),
        ui.segmented({ key = "set-side_" .. c.id, options = sides, selectedIndex = indexOf(side.options, S.get(side.key)), onChange = function(idx)
          save(side.key, side.options[(tonumber(idx) or 0) + 1].id)
        end }),
      }))
    end
    table.insert(nodes, ui.label({ key = "marks-hint", text = "Shown for as long as it is in use. Point at the pill and click the mark of a recording or a shared screen to stop it. The camera and microphone of the same app are in that mark.", fontSize = 11, color = "on_surface_variant", maxLines = 3 }))
    return ui_h.card("In use", { key = "card-marks", glyph = "microphone", gap = 4 }, nodes)
  end

  local function animRow(e: any): any
    local color = S.DEFS["color_" .. e.id]
    local controls = { control(S.DEFS["anim_" .. e.id]), iconButton("play-" .. e.id, "player-play", "Play", function()
      show("anim", e.id)
      onRedraw()
    end) }
    if color ~= nil then
      table.insert(controls, 1, swatch(color.key))
    end
    return eventRow("anim", e, controls, function()
      local list = { S.DEFS["speed_" .. e.id], S.DEFS["strength_" .. e.id] }
      if e.id == "working" then
        table.insert(list, 1, S.DEFS.color_source)
        table.insert(list, 2, S.DEFS.color_mode)
      elseif e.id == "capture" then
        for i, c in ipairs(S.CAPTURES) do
          table.insert(list, i, S.DEFS["color_" .. c.id])
        end
      end
      return rows(list)
    end)
  end

  -- What the pill shows for an event (`inCard` "text"), or while the pointer is on it ("hover").
  local function textRow(inCard: string, e: any): any
    local key = inCard .. "_" .. e.id
    local usual = inCard == "text"
    if not usual and e.id == "notification" and S.get("hover_size") == "full" then
      return eventRow(inCard, e, { ui.label({ text = "The whole message", fontSize = 12, color = "on_surface_variant" }) })
    end
    local switch = if usual then S.EVENT_SWITCH[e.id] else nil
    local off = switch ~= nil and not S.get(switch)
    local dots = if not usual and e.id == "working" then S.get("hover_dots") else "off"
    local cur = S.get(key)
    local expanded = usual and e.id == "notification" and S.get("full_message")

    local names, picks, selected = {}, {}, nil
    local function option(label: string, on: boolean, pick: () -> ())
      table.insert(names, label)
      table.insert(picks, pick)
      if on and selected == nil then
        selected = #names - 1
      end
    end
    local function setText(value: any, whole: boolean)
      if switch ~= nil then
        S.set(switch, true)
      end
      if usual and e.id == "notification" then
        S.set("full_message", whole)
      elseif not usual and e.id == "working" then
        S.set("hover_dots", "off")
      end
      save(key, value)
    end
    if not usual and e.id == "working" then
      for _, o in ipairs(S.DEFS.hover_dots.options) do
        if o.id ~= "off" then
          option(o.label, dots == o.id, function()
            S.set("hover_dots", o.id)
            openRow = nil
            show(inCard, e.id)
          end)
        end
      end
    end
    for _, l in ipairs((if usual then S.LAYOUTS else S.HOVER_LAYOUTS)[e.id]) do
      local on = if expanded then l.full == true else l.value ~= nil and S.sameLanes(l.value, cur)
      option(l.label, on and not off and dots == "off", function()
        setText(l.value or cur, l.full == true)
      end)
    end
    option("Your own", not off and dots == "off" and selected == nil, function()
      openRow, addTo = key, nil
      setText(cur, false)
    end)
    if switch ~= nil then
      option("Off", off, function()
        openRow = nil
        S.set(switch, false)
        stop()
      end)
    end

    local picker = ui.select({
      key = "layout-" .. key,
      width = 204,
      options = names,
      selectedIndex = selected or 0,
      controlSize = "sm",
      onChange = function(idx)
        local i = tonumber(idx) or 0
        if picks[i + 1] ~= nil and i ~= selected then
          addTo = nil
          picks[i + 1]()
          onRedraw()
        end
      end,
    })
    return eventRow(inCard, e, { picker }, if off or expanded or dots ~= "off" then nil else function()
      return laneEditor(key)
    end)
  end

  local function hoverCard(): any
    local on = S.get("hover")
    local nodes = {}
    if on then
      local d, options, hint = S.DEFS.hover_size, {}, ""
      for _, o in ipairs(d.options) do
        table.insert(options, { label = o.label, value = o.id })
        hint = if o.id == S.get(d.key) then o.hint else hint
      end
      nodes = eventRows("hover", function(e)
        return textRow("hover", e)
      end)
      table.insert(nodes, 1, ui.row({ key = "row-hover_size", align = "center", gap = 10, paddingH = 8 }, {
        ui.column({ gap = 1, flexGrow = 1 }, {
          ui.label({ text = d.label, fontSize = 13, color = "on_surface", maxLines = 1 }),
          ui.label({ text = hint, fontSize = 11, color = "on_surface_variant", maxLines = 2 }),
        }),
        ui.segmented({ key = "set-hover_size", options = options, selectedIndex = indexOf(d.options, S.get(d.key)), onChange = function(idx)
          save(d.key, d.options[(tonumber(idx) or 0) + 1].id)
        end }),
      }))
    end
    return ui_h.card("Hover", { key = "card-hover", glyph = "pointer", gap = 4, right = control(S.DEFS.hover) }, nodes)
  end

  local function behaviorCard(): any
    local nodes = {}
    for _, group in ipairs(S.BEHAVIOR) do
      table.insert(nodes, ui.label({ key = "group-" .. group.title, text = group.title, fontSize = 12, fontWeight = "semibold", color = "primary" }))
      for _, node in ipairs(rows(group.rows)) do
        table.insert(nodes, node)
      end
    end
    return ui_h.card("Behavior", { key = "card-behavior", glyph = "adjustments-horizontal" }, nodes)
  end

  -- ── Tab ──

  function api.showPage(id: string)
    for _, p in ipairs(PAGES) do
      if p.id == id and page ~= id then
        page = id
        stop()
      end
    end
  end

  function api.page(): string
    return page
  end

  function api.onOpen()
    drafts, peek, pointed, openRow = {}, nil, false, nil
    showUntil, full = 0, 0
    swap = pillView.swapper()
    pillView.wakeSensors()
  end

  -- An event is over in the island as it would be in the bar, unless it is being pointed at or tuned.
  function api.onTick()
    local now = noctalia.nowMs()
    if page ~= "pill" or not previewing then
      return
    elseif pointed or openRow == "anim_" .. eventId then
      showUntil = math.max(showUntil, now + 1500)
    elseif now >= showUntil then
      stop()
    end
  end

  -- One step of the island's movement. Returns whether it has to be drawn again.
  function api.onFrame(): boolean
    local now = noctalia.nowMs()
    local wasPeeking = peeking
    peeking = pillView.peeking(peek, now)
    if peek ~= nil and now >= peek.untilMs then
      peek = nil
    end
    if peek == nil and not moving and peeking == wasPeeking then
      animating = false
      panel.setNeedsFrameTick(false)
    end
    return moving or peeking ~= wasPeeking
  end

  function api.onClose()
    animating = false
    panel.setNeedsFrameTick(false)
    stop() -- animations started here must not outlive the tab
  end

  function api.subtitle(): string
    return "Style: " .. S.style().label
  end

  -- The pages, always in view under the header.
  function api.pinned(): any
    local tabs = {}
    for _, p in ipairs(PAGES) do
      table.insert(tabs, { label = p.label, value = p.id })
    end
    return ui.segmented({
      key = "settings-pages",
      options = tabs,
      selectedIndex = indexOf(PAGES, page),
      onChange = function(idx)
        api.showPage(PAGES[(tonumber(idx) or 0) + 1].id)
        onRedraw()
      end,
    })
  end

  function api.build()
    local nodes = {}
    if page == "pill" then
      nodes = {
        openAsCard(),
        styleCard(),
        ui_h.card("Animations", { key = "card-anim", glyph = "wave-sine", gap = 4, right = ui.button({
          key = "event-try",
          text = "Try on the bar",
          glyph = "eye",
          glyphSize = 13,
          variant = "ghost",
          controlSize = "sm",
          tooltip = "Closes this panel and shows the last one on the real pill",
          onClick = function()
            common.sendServiceCmd("try_event", { event = if eventId ~= "idle" then eventId else "working" })
            panel.close()
          end,
        }) }, eventRows("anim", animRow)),
        ui_h.card("Default", { key = "card-text", glyph = "capsule-horizontal", gap = 4 }, eventRows("text", function(e)
          return textRow("text", e)
        end)),
        hoverCard(),
        marksCard(),
        behaviorCard(),
      }
    else
      for _, group in ipairs(S.PAGES[page]) do
        table.insert(nodes, ui_h.card(group.title, { key = "card-" .. group.title, glyph = group.glyph }, rows(group.rows)))
      end
    end
    return ui.column({ gap = 10 }, nodes)
  end

  return api
end

return M
