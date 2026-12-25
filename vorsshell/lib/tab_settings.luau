--!nonstrict
-- Settings tab: every VorsShell setting. The first page is the pill, built around styles and
-- events (what the pill shows when); the others are plain cards of rows from lib/settings.luau.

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
  finish = { "test_done" },
  notification = { "test_notification" },
  connection = { "test_connection" },
}

local PREVIEW_H = 36
local PEEK_MS = 1500 -- about a second at full width, plus the way there

-- Settings that show in the pill's size or clock: what the pill does for a moment.
local PEEKS: { [string]: (any) -> { [string]: any } } = {
  idle_width = function(v)
    return { event = "idle", idleWidth = v }
  end,
  max_width = function(v)
    return { maxWidth = v, stretch = true }
  end,
  clock_format = function()
    return { event = "idle", layout = { left = {}, center = { "clock" }, right = {} } }
  end,
  date_format = function()
    return { event = "idle", layout = { left = {}, center = { "date", "clock" }, right = {} } }
  end,
  text_idle = function()
    return { event = "idle" }
  end,
}
-- Settings that show when the pointer comes and goes.
for _, d in ipairs(S.HOVER_ROWS) do
  PEEKS[d.key] = function()
    return if S.get("hover") then { hover = "flip" } else { event = "idle" }
  end
end
for _, e in ipairs(S.EVENTS) do
  PEEKS["hover_" .. e.id] = function()
    return { hover = true }
  end
end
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

function M.create(onRedraw: () -> ())
  local page = "pill"
  local eventId = "working"
  local previewing = false
  local expanded: { [string]: boolean } = {} -- "Additional" sections, by id
  local onHover = false -- the text editor is about the hover text
  local addTo: string? = nil -- lane whose "Add" list is open
  local drafts: { [string]: any } = {} -- slider values while dragging
  local newSnippet = { name = "", text = "" }
  local peek: { [string]: any }? = nil -- what the preview shows for a moment
  local onlyAgent: string? = nil -- family whose color was just changed
  local swap = pillView.swapper()
  local moving, peeking, animating = false, false, false
  local pointed = false -- the pointer is on the preview

  local function animate()
    if not animating then
      animating = true
      panel.setNeedsFrameTick(true)
    end
  end

  -- The Agents page is about working agents, whatever was open on the Pill page.
  local function shownEvent(): string
    return if page == "agents" then "working" else eventId
  end

  local function play(id: string)
    peek = nil
    if previewing then
      common.sendServiceCmd("clear_previews")
    end
    previewing = id ~= "idle"
    if id == "working" and onlyAgent ~= nil then
      common.sendServiceCmd("demo_working", { families = { onlyAgent } })
    else
      common.sendServiceCmd(PLAY[id][1], PLAY[id][2])
    end
  end

  local function stop()
    onlyAgent, peek = nil, nil
    if previewing then
      previewing = false
      common.sendServiceCmd("clear_previews")
    end
  end

  -- Lets the preview, and the pill in the bar, show what a setting does. `dragging`: a slider is
  -- still held, so stay there.
  local function showEffect(key: string, value: any, dragging: boolean)
    if key == "hover_dots" and not (previewing and eventId == "working") then
      eventId = "working" -- the dots are its agents
      play("working")
    end
    local now = noctalia.nowMs()
    local event = shownEvent()
    peek = nil
    if PEEKS[key] ~= nil then
      local p = PEEKS[key](value)
      p.untilMs = now + (if dragging then 4000 else PEEK_MS)
      peek = p
      noctalia.state.set("pill_peek", p)
    elseif dragging then
      return
    elseif AGENT_COLORS[key] ~= nil then
      onlyAgent = AGENT_COLORS[key]
      play("working")
    elseif event ~= "idle" and (S.DEFS[key].look or key == "panel_glow") then
      -- Working and asking agents stay on; the others are over after a moment.
      if not previewing or (event ~= "working" and event ~= "input") then
        play(event)
      end
      if key == "seconds_" .. event and value > 0 and value <= 15 then
        -- The bar does this by itself; the preview goes back to the clock at the same time.
        peek = { event = "idle", fromMs = now + value * 1000, untilMs = now + value * 1000 + PEEK_MS }
      end
    end
    if peek ~= nil then
      animate()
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
          noctalia.openColorPicker(value, function(picked)
            if picked ~= nil then
              save(d.key, common.normalizeHex(picked, value))
            end
          end)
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

  -- A "More settings" line that opens and closes what is under it.
  local function additional(id: string, build: () -> { any }): any
    local open = expanded[id] == true
    local children = {
      ui.row({
        key = "more-" .. id,
        align = "center",
        gap = 6,
        minHeight = 28,
        onClick = function()
          expanded[id] = not open
          onRedraw()
        end,
      }, {
        ui.glyph({ name = if open then "chevron-down" else "chevron-right", size = 14, color = "on_surface_variant" }),
        ui.label({ text = "Additional", fontSize = 13, fontWeight = "medium", color = "on_surface_variant", flexGrow = 1 }),
      }),
    }
    if open then
      for _, node in ipairs(build()) do
        table.insert(children, node)
      end
    end
    return ui.column({ key = "additional-" .. id, gap = 8 }, children)
  end

  -- ── Text lanes ──

  local function hoverText(): boolean
    return onHover and S.get("hover")
  end

  -- The text being edited: the usual one, or the one on hover.
  local function textKey(): string
    return (if hoverText() then "hover_" else "text_") .. eventId
  end

  local function setLane(change: ({ [string]: { string } }) -> ())
    local key = textKey()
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

  -- `target`: "<lane>|<item it goes before>", or "<lane>|" for the end.
  local function onDrop(item: string, target: string)
    local lane, before = string.match(target, "^(%a+)|(.*)$")
    if lane == nil or before == item then
      return
    end
    setLane(function(lanes)
      removeItem(lanes, item)
      table.insert(lanes[lane], table.find(lanes[lane], before) or #lanes[lane] + 1, item)
    end)
  end

  local function laneEditor(): { any }
    local layout = S.get(textKey())
    local m = ui_h.metrics()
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
              setLane(function(lanes)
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
      for _, item in ipairs(S.EVENT_ITEMS[eventId]) do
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
              setLane(function(lanes)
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

  -- The setting behind "Expanded".
  local function fullKey(): string?
    return if eventId ~= "notification" then nil elseif hoverText() then "full_hover" else "full_message"
  end

  local function opensFull(): boolean
    local key = fullKey()
    return key ~= nil and S.get(key)
  end

  local function layoutPicker(): any
    local layouts = (if hoverText() then S.HOVER_LAYOUTS else S.LAYOUTS)[eventId]
    local cur, full = S.get(textKey()), opensFull()
    local names, selected = labels(layouts), #layouts
    for i, l in ipairs(layouts) do
      if if full then l.full else (l.value ~= nil and S.sameLanes(l.value, cur)) then
        selected = i - 1
      end
    end
    if selected == #layouts then
      table.insert(names, "Your own")
    end
    return ui.select({
      key = "layout-" .. eventId,
      width = 170,
      options = names,
      selectedIndex = selected,
      controlSize = "sm",
      onChange = function(idx)
        local l = layouts[(tonumber(idx) or 0) + 1]
        if l == nil or idx == selected then
          return
        end
        addTo = nil
        local key = fullKey()
        if key ~= nil then
          S.set(key, l.full == true)
        end
        save(textKey(), l.value or cur)
      end,
    })
  end

  local function hasClock(lanes: { [string]: { string } }): boolean
    return table.find(lanes.left, "clock") ~= nil or table.find(lanes.center, "clock") ~= nil or table.find(lanes.right, "clock") ~= nil
  end

  local function clockRow(): any
    local on = hasClock(S.get(textKey()))
    return rowOf("clock", "Show the clock", "Next to the text above", ui.toggle({
      key = "event-clock",
      checked = on,
      onChange = function(v)
        if (tostring(v) == "true") ~= on then
          setLane(function(lanes)
            if on then
              removeItem(lanes, "clock")
            else
              table.insert(lanes.right, "clock")
            end
          end)
        end
      end,
    }))
  end

  -- ── Preview ──

  local function agentColor(family: string): string
    local d = S.DEFS["color_" .. family]
    return S.get(if d ~= nil then d.key else "color_default_agent")
  end

  local function sample(): { [string]: any }
    local now = noctalia.nowMs()
    local eventId = shownEvent()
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

  -- The bar's pill hides while a panel grows out of it, so the tab keeps its own copy with the
  -- real light above the settings. `room`: the width there is.
  local function preview(room: number): any
    local ctx = sample()
    local lit = previewing and ctx.event ~= "idle" and S.get("anim_" .. ctx.event) ~= "none"
    local socket = noctalia.state.get("wave_socket")
    local streamed = ctx.event ~= "idle" and type(socket) == "string" and socket ~= ""
    local now = noctalia.nowMs()
    if pillView.peeking(peek, now) then
      ctx = pillView.applyPeek(ctx, peek :: any)
      ctx.now = now
    end
    local hovered = pillView.peekHover(pointed or (hoverText() and page == "pill"), peek, now)
    moving = swap.step(pillView.view(ctx, hovered), now)
    if moving then
      animate()
    end
    local w = swap.width()
    local layers = {}
    if streamed then
      table.insert(layers, ui.pixelStream({ key = "preview-wave", path = socket, width = w, height = PREVIEW_H, radius = PREVIEW_H / 2, fit = "stretch" }))
    end
    for _, lane in ipairs(swap.lanes(w, PREVIEW_H, #layers * PREVIEW_H)) do
      table.insert(layers, lane)
    end
    -- A pill wider than the panel is shown smaller. It is laid out from the left edge (a row
    -- cannot center what does not fit), so move its middle to the middle.
    local fits = room - 16
    return ui.row({
      key = "preview",
      width = room,
      height = PREVIEW_H + 20,
      align = "center",
      justify = "start",
      clip = true,
      radius = ui_h.metrics().itemRadius,
      fill = "surface/0.7",
    }, {
      ui.column({
        key = "preview-pill",
        width = w,
        height = PREVIEW_H,
        translateX = (room - w) / 2,
        scale = math.min(1, fits / w),
        radius = PREVIEW_H / 2,
        gap = 0,
        clip = true,
        fill = "surface_container",
        border = if lit then nil else "outline_variant",
        borderWidth = if lit then 0 else 1,
        onHover = function(entered)
          pointed = tostring(entered) == "true"
          onRedraw()
        end,
      }, layers),
    })
  end

  -- ── Pill page ──

  local function openAsCard(): any
    local d = S.DEFS.open_as
    local options = {}
    for _, o in ipairs(d.options) do
      table.insert(options, { label = o.label, value = o.id, glyph = o.glyph })
    end
    return ui_h.card(d.label, { key = "card-open", glyph = "app-window" }, {
      ui.segmented({
        key = "set-open_as",
        options = options,
        selectedIndex = indexOf(d.options, S.get("open_as")),
        onChange = function(idx)
          save("open_as", d.options[(tonumber(idx) or 0) + 1].id)
        end,
      }),
      ui.label({
        text = "The pill hides while a panel grows out of it. With the floating window you see it while you change things here.",
        fontSize = 11,
        color = "on_surface_variant",
        maxLines = 2,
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
        height = 62,
        gap = 6,
        align = "center",
        justify = "center",
        radius = m.itemRadius,
        fill = if on then "primary/0.18" else "surface_container_high/0.6",
        border = if on then "primary" else "outline_variant/0.4",
        borderWidth = if on then 2 else 1,
        tooltip = st.hint,
        onClick = function()
          addTo = nil
          onlyAgent = nil
          save("style", st.id)
          if eventId ~= "idle" then
            play(eventId)
          end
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
          if eventId ~= "idle" then
            play(eventId)
          end
          onRedraw()
        end,
      }) else nil,
    }, {
      ui.row({ gap = 6 }, cards),
      ui.label({ text = cur.hint .. ". What you change below is kept for this style.", fontSize = 11, color = "on_surface_variant", maxLines = 2 }),
    })
  end

  local function eventCard(): any
    local tabs, hint = {}, ""
    for _, e in ipairs(S.EVENTS) do
      table.insert(tabs, { label = e.label, value = e.id, tooltip = e.hint })
      if e.id == eventId then
        hint = e.hint
      end
    end
    local nodes = {
      ui.segmented({
        key = "event-tabs",
        options = tabs,
        selectedIndex = indexOf(S.EVENTS, eventId),
        onChange = function(idx)
          onlyAgent = nil
          eventId = S.EVENTS[(tonumber(idx) or 0) + 1].id
          addTo = nil
          play(eventId)
          onRedraw()
        end,
      }),
      ui.row({ align = "center", gap = 6 }, {
        ui.label({ text = hint, fontSize = 12, color = "on_surface_variant", flexGrow = 1, maxLines = 1 }),
        if eventId ~= "idle" then ui.button({
          key = "event-play",
          text = "Play",
          glyph = "player-play",
          glyphSize = 13,
          variant = "secondary",
          controlSize = "sm",
          onClick = function()
            onlyAgent = nil
            play(eventId)
            onRedraw()
          end,
        }) else nil,
        if eventId ~= "idle" then ui.button({
          key = "event-try",
          text = "Try on the bar",
          glyph = "eye",
          glyphSize = 13,
          variant = "ghost",
          controlSize = "sm",
          tooltip = "Closes this panel and shows it on the real pill",
          onClick = function()
            common.sendServiceCmd("try_event", { event = eventId })
            panel.close()
          end,
        }) else nil,
      }),
    }
    local function add(list: { any })
      for _, node in ipairs(list) do
        table.insert(nodes, node)
      end
    end

    local switch = S.EVENT_SWITCH[eventId]
    if switch ~= nil then
      add(rows({ switch }))
    end
    if switch == nil or S.get(switch.key) then
      if eventId ~= "idle" then
        add(rows({ S.DEFS["anim_" .. eventId] }))
        add(rows(S.EVENT_MAIN[eventId]))
      end
      if S.get("hover") then
        table.insert(nodes, ui.segmented({
          key = "text-when",
          options = { { label = "Usual text", value = "usual" }, { label = "On hover", value = "hover" } },
          selectedIndex = if onHover then 1 else 0,
          onChange = function(idx)
            onHover = tonumber(idx) == 1
            addTo = nil
            onRedraw()
          end,
        }))
      end
      if hoverText() and eventId == "working" and S.get("hover_dots") ~= "off" then
        table.insert(nodes, ui.label({
          text = "The agents' dots spread over the pill. What stands under them, or text instead, is under Hover and transitions below.",
          fontSize = 11,
          color = "on_surface_variant",
          maxLines = 2,
        }))
      else
        table.insert(nodes, rowOf("text", "Text", if opensFull()
          then "The whole message opens out of the pill; Try on the bar shows it. The parts below are for when another panel is open."
          else "Drag the parts, or pick a ready-made layout", layoutPicker()))
        add(laneEditor())
      end
      if eventId ~= "idle" then
        table.insert(nodes, additional(eventId, function()
          local more = rows({ S.DEFS["seconds_" .. eventId] })
          if not hoverText() then
            table.insert(more, clockRow())
          end
          for _, node in ipairs(rows({ S.DEFS["speed_" .. eventId], S.DEFS["strength_" .. eventId] })) do
            table.insert(more, node)
          end
          for _, node in ipairs(rows(S.EVENT_MORE[eventId] or {})) do
            table.insert(more, node)
          end
          return more
        end))
      end
    end
    return ui_h.card("What the pill shows", { key = "card-event", glyph = "capsule-horizontal" }, nodes)
  end

  -- ── Tab ──

  local api = {}

  function api.showPage(id: string)
    for _, p in ipairs(PAGES) do
      if p.id == id and page ~= id then
        page = id
        stop()
      end
    end
  end

  function api.onOpen()
    drafts = {}
    peek, pointed, onHover = nil, false, false
    swap = pillView.swapper()
  end

  api.pinned = function(room: number): any
    return if page == "pill" or page == "agents" then preview(room) else nil
  end

  -- One step of the preview's width. Returns whether it has to be drawn again.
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

  function api.build()
    local tabs = {}
    for _, p in ipairs(PAGES) do
      table.insert(tabs, { label = p.label, value = p.id })
    end
    local nodes = {
      ui.segmented({
        key = "settings-pages",
        options = tabs,
        selectedIndex = indexOf(PAGES, page),
        onChange = function(idx)
          api.showPage(PAGES[(tonumber(idx) or 0) + 1].id)
          onRedraw()
        end,
      }),
    }
    if page == "pill" then
      table.insert(nodes, openAsCard())
      table.insert(nodes, styleCard())
      table.insert(nodes, eventCard())
      table.insert(nodes, ui_h.card("Hover and transitions", { key = "card-hover", glyph = "pointer" }, rows(S.HOVER_ROWS)))
      table.insert(nodes, ui_h.card("Size and clock", { key = "card-size", glyph = "ruler" }, rows(S.PILL_ROWS)))
    else
      for _, card in ipairs(S.PAGES[page]) do
        if card.more then
          table.insert(nodes, ui_h.card(nil, { key = "card-" .. card.id }, { additional(card.id, function()
            return rows(card.rows)
          end) }))
        else
          table.insert(nodes, ui_h.card(card.title, { key = "card-" .. card.title, glyph = card.glyph }, rows(card.rows)))
        end
      end
    end
    return ui.column({ gap = 10 }, nodes)
  end

  return api
end

return M
