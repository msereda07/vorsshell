--!nonstrict
-- VorsShell Minimal Quick Agents & Limits popup (Noctalia v5).
--
-- Optional floating popup opened when clicking the center pill while an agent
-- is working, waiting for input, or finished (`agent_popup_enabled = true`).
-- Displays only active/waiting/finished agents and compact plan limit bars.

local common = require("./lib/common.luau")
local ui_h = require("./lib/ui_helpers.luau")

local PANEL_W = 360
local PANEL_PAD = 14
local INNER_W = PANEL_W - 2 * PANEL_PAD
-- Fixed on purpose: a `height = "content"` panel clips to its padding and cuts the glow off.
-- Keep equal to plugin.toml and to the menu surface in service.luau.
local PANEL_H = 360
local INNER_H = PANEL_H - 2 * PANEL_PAD

local isOpen = false
local menuWaveSocket: string = noctalia.state.get("menu_wave_socket") or ""
local liveState: { [string]: any } = noctalia.state.get("agents_live") or { count = 0, effectiveCount = 0, items = {}, displayItems = {} }
local inputState: { [string]: any } = noctalia.state.get("agents_input") or { count = 0, effectiveCount = 0, items = {}, displayItems = {} }
local visualsState: { [string]: any } = noctalia.state.get("agent_visuals") or {
  colors = { "#4285F4" },
  needsInputColor = "#FF9F0A",
  finishColor = "#30D158",
  menuGlow = true,
}
local usageState: { [string]: any }? = noctalia.state.get("agents_usage")
local finishState: { [string]: any }? = noctalia.state.get("agent_finish")

local render

local function activeCount(): number
  if type(liveState) ~= "table" then
    return 0
  end
  local eff = tonumber(liveState.effectiveCount)
  if eff ~= nil then
    return math.max(0, math.floor(eff))
  end
  return math.max(0, math.floor(tonumber(liveState.count) or 0))
end

local function needsInputCount(): number
  if type(inputState) ~= "table" then
    return 0
  end
  local eff = tonumber(inputState.effectiveCount)
  if eff ~= nil then
    return math.max(0, math.floor(eff))
  end
  return math.max(0, math.floor(tonumber(inputState.count) or 0))
end

local function displayLiveItems(): { any }
  if type(liveState) == "table" then
    if type(liveState.displayItems) == "table" then
      return liveState.displayItems
    end
    if type(liveState.items) == "table" then
      return liveState.items
    end
  end
  return {}
end

local function displayInputItems(): { any }
  if type(inputState) == "table" then
    if type(inputState.displayItems) == "table" then
      return inputState.displayItems
    end
    if type(inputState.items) == "table" then
      return inputState.items
    end
  end
  return {}
end

local function isFinishVisible(now: number): boolean
  return type(finishState) == "table"
    and type(finishState.message) == "string"
    and (tonumber(finishState.expiresAtMs) or 0) > now
end

local function isGlowEnabled(): boolean
  if type(visualsState) == "table" and type(visualsState.menuGlow) == "boolean" then
    return visualsState.menuGlow
  end
  return noctalia.getConfig("menu_glow") ~= false
end

local function winTitle(w: { [string]: any }): string
  if w.kind == "session" then
    local mins = tonumber(w.minutes)
    if mins ~= nil and mins > 0 then
      return tostring(math.floor(mins / 60 + 0.5)) .. "h window"
    end
    return "5h window"
  elseif w.kind == "weekly" then
    return "Weekly"
  end
  return tostring(w.label or "Limit")
end

local function limitColor(used: number): string
  if used >= 90 then
    return "error"
  elseif used >= 70 then
    return "#F59E0B"
  end
  return "primary"
end

local function limitProviders(): { any }
  local out = {}
  if type(usageState) == "table" and type(usageState.cards) == "table" then
    for _, c in ipairs(usageState.cards) do
      if type(c.windows) == "table" and #c.windows > 0 then
        table.insert(out, c)
      end
    end
  end
  return out
end

local function todaySummary(): (number, number)
  local cost = 0.0
  local tok = 0
  if type(usageState) == "table" and type(usageState.cards) == "table" then
    for _, c in ipairs(usageState.cards) do
      if type(c.today) == "table" then
        cost += tonumber(c.today.cost) or 0
        tok += tonumber(c.today.tokens) or 0
      end
    end
  end
  return cost, tok
end

local function openMainPanel()
  local prev = noctalia.state.get("hub_requested_tab")
  local seq = (if type(prev) == "table" and type(prev.seq) == "number" then prev.seq else 0) + 1
  noctalia.state.set("hub_requested_tab", { seq = seq, tab = "agents" })
  local extraId = common.mountedExtraTabId()
  if extraId ~= nil then
    panel.close()
    noctalia.runAsync({ "noctalia", "msg", "panel-toggle", "control-center", extraId })
  else
    noctalia.togglePanel(common.PLUGIN_ID .. ":hub")
  end
end

local function buildHeader(count: number, inCount: number, finished: boolean, glowOn: boolean)
  local finColor = tostring(visualsState.finishColor or "#30D158")
  local inColor = tostring(visualsState.needsInputColor or "#FF9F0A")
  local primaryAgentColor = if type(visualsState.colors) == "table" and visualsState.colors[1]
    then tostring(visualsState.colors[1])
    else "primary"

  local iconName = "sparkles"
  local iconCol = "primary"
  local title = "Agents & Limits"
  if finished and finishState ~= nil then
    iconName = "circle-check"
    iconCol = finColor
    title = tostring(finishState.message or "Agent finished")
  elseif inCount > 0 then
    iconName = "help-circle"
    iconCol = inColor
    title = if inCount == 1 then "1 agent waiting" else (tostring(inCount) .. " agents waiting")
  elseif count > 0 then
    iconName = "sparkles"
    iconCol = primaryAgentColor
    title = if count == 1 then "1 agent working" else (tostring(count) .. " agents working")
  end

  return ui.row({
    key = "menu-hdr",
    align = "center",
    gap = 8,
  }, {
    ui.glyph({ name = iconName, size = 15, color = iconCol }),
    ui.label({
      text = common.truncate(title, 26),
      fontSize = 13,
      fontWeight = "semibold",
      color = "on_surface",
      flexGrow = 1,
      maxLines = 1,
    }),
    ui.row({ align = "center", gap = 2 }, {
      ui.button({
        key = "menu-glow-toggle",
        glyph = "sparkles",
        glyphSize = 13,
        variant = if glowOn then "secondary" else "ghost",
        controlSize = "sm",
        tooltip = if glowOn then "Popup glowing border: ON" else "Popup glowing border: OFF",
        onClick = function()
          common.sendServiceCmd("set_menu_glow", { enabled = not glowOn })
        end,
      }),
      ui.button({
        key = "menu-refresh",
        glyph = "refresh",
        glyphSize = 13,
        variant = "ghost",
        controlSize = "sm",
        tooltip = "Refresh agents & limits",
        onClick = function()
          common.sendServiceCmd("refresh_agents")
        end,
      }),
      ui.button({
        key = "menu-open-hub",
        glyph = "layout-2",
        glyphSize = 13,
        variant = "ghost",
        controlSize = "sm",
        tooltip = "Open VorsShell panel",
        onClick = openMainPanel,
      }),
    }),
  })
end

local function buildBody(now: number, count: number, inCount: number, finished: boolean): { any }
  local m = ui_h.metrics()
  local sections = {}
  local finCol = tostring(visualsState.finishColor or "#30D158")
  local inCol = tostring(visualsState.needsInputColor or "#FF9F0A")

  -- ── Finished agent ──
  if finished and finishState ~= nil then
    table.insert(sections, ui.row({
      key = "menu-finish",
      align = "center",
      gap = 8,
      paddingH = 10,
      paddingV = 7,
      radius = m.itemRadius,
      fill = finCol .. "22",
      border = finCol .. "66",
      borderWidth = 1,
    }, {
      ui.glyph({ name = "circle-check", size = 15, color = finCol }),
      ui.column({ gap = 1, flexGrow = 1 }, {
        ui.label({
          text = tostring(finishState.message or "Agent finished"),
          fontSize = 12,
          fontWeight = "semibold",
          color = "on_surface",
          maxLines = 1,
        }),
        ui.label({
          text = tostring(finishState.who or "Agent")
            .. (if finishState.title and finishState.title ~= "" then (" · " .. tostring(finishState.title)) else ""),
          fontSize = 11,
          color = "on_surface_variant",
          maxLines = 1,
        }),
      }),
      ui.button({
        key = "menu-finish-dismiss",
        glyph = "x",
        glyphSize = 12,
        variant = "ghost",
        controlSize = "sm",
        tooltip = "Dismiss",
        onClick = function()
          common.sendServiceCmd("dismiss_finish")
        end,
      }),
    }))
  end

  -- ── Waiting / Needs input agents ──
  if inCount > 0 then
    local inItems = displayInputItems()
    for idx, item in ipairs(inItems) do
      table.insert(sections, ui.row({
        key = "menu-in-" .. tostring(item.session or idx),
        align = "center",
        gap = 8,
        paddingH = 10,
        paddingV = 7,
        radius = m.itemRadius,
        fill = inCol .. "20",
        border = inCol .. "55",
        borderWidth = 1,
      }, {
        ui.glyph({ name = "help-circle", size = 15, color = inCol }),
        ui.column({ gap = 1, flexGrow = 1 }, {
          ui.label({
            text = tostring(item.project or item.who or "Agent"),
            fontSize = 12,
            fontWeight = "semibold",
            color = "on_surface",
            maxLines = 1,
          }),
          ui.label({
            text = tostring(item.who or "Agent") .. " · " .. common.truncate(tostring(item.title or "Waiting for input"), 34),
            fontSize = 11,
            color = "on_surface_variant",
            maxLines = 1,
          }),
        }),
      }))
    end
  end

  -- ── Working agents ──
  local liveItems = displayLiveItems()
  if count > 0 and #liveItems > 0 then
    local cols = if type(visualsState.colors) == "table" and #visualsState.colors > 0 then visualsState.colors else { "#4285F4" }
    for idx, item in ipairs(liveItems) do
      local dotCol = tostring(item.color or cols[((idx - 1) % #cols) + 1] or "#4285F4")
      local proj = tostring(item.project or "")
      local who = tostring(item.who or "Agent")
      local title = tostring(item.title or "")
      local head = if proj ~= "" then (who .. " · " .. proj) else who
      local started = tonumber(item.start)
      local elapsed = if started ~= nil and started > 0
        then common.formatDuration((now / 1000) - started)
        elseif item.last ~= nil then common.formatAgo(tonumber(item.last))
        else nil

      table.insert(sections, ui.row({
        key = "menu-live-" .. tostring(item.session or idx),
        align = "center",
        gap = 8,
        paddingH = 10,
        paddingV = 7,
        radius = m.itemRadius,
        fill = "surface_container_high/0.72",
      }, {
        ui.box({
          width = 7,
          height = 7,
          radius = 4,
          fill = dotCol,
        }),
        ui.column({ gap = 1, flexGrow = 1 }, {
          ui.label({
            text = common.truncate(head, 30),
            fontSize = 12,
            fontWeight = "semibold",
            color = "on_surface",
            maxLines = 1,
          }),
          if title ~= "" and title ~= proj then ui.label({
            text = common.truncate(title, 36),
            fontSize = 11,
            color = "on_surface_variant",
            maxLines = 1,
          }) else nil,
        }),
        if elapsed ~= nil then ui.label({
          text = elapsed,
          fontSize = 11,
          fontWeight = "medium",
          color = dotCol,
          maxLines = 1,
        }) else nil,
      }))
    end
  end

  -- ── Plan Limits (minimal) ──
  local providers = limitProviders()
  if #providers > 0 then
    local limRows = {}
    for _, c in ipairs(providers) do
      local headTxt = tostring(c.name or c.id)
      local planTxt = if type(c.plan) == "string" and c.plan ~= "" then tostring(c.plan) else nil
      local winNodes = {
        ui.row({ align = "center", gap = 6 }, {
          ui.label({
            text = headTxt,
            fontSize = 11,
            fontWeight = "semibold",
            color = "on_surface",
            flexGrow = 1,
            maxLines = 1,
          }),
          if planTxt ~= nil then ui.label({
            text = planTxt,
            fontSize = 10,
            fontWeight = "medium",
            color = "on_surface_variant",
            maxLines = 1,
          }) else nil,
        }),
      }
      for wi, w in ipairs(c.windows) do
        local usedPct = common.clamp(tonumber(w.used) or 0, 0, 100)
        table.insert(winNodes, ui.column({ key = "lim-" .. tostring(c.id) .. "-" .. tostring(wi), gap = 3 }, {
          ui.row({ align = "center", gap = 6 }, {
            ui.label({
              text = winTitle(w) .. " · " .. tostring(math.floor(usedPct + 0.5)) .. "%",
              fontSize = 11,
              color = "on_surface_variant",
              flexGrow = 1,
              maxLines = 1,
            }),
            ui.label({
              text = common.formatResetUntil(w.resets),
              fontSize = 10,
              color = "on_surface_variant",
              maxLines = 1,
            }),
          }),
          ui.progress({
            progress = usedPct / 100.0,
            fill = limitColor(usedPct),
            track = "surface_container_highest",
            height = 5,
            radius = 3,
          }),
        }))
      end
      table.insert(limRows, ui.column({
        key = "lim-prov-" .. tostring(c.id),
        gap = 5,
        paddingH = 10,
        paddingV = 8,
        radius = m.itemRadius,
        fill = "surface_container_high/0.55",
      }, winNodes))
    end
    for _, r in ipairs(limRows) do
      table.insert(sections, r)
    end
  elseif count == 0 and inCount == 0 and not finished then
    local cost, tok = todaySummary()
    table.insert(sections, ui.label({
      text = if tok > 0 or cost > 0
        then ("Idle · Today " .. common.formatMoney(cost) .. " · " .. common.formatTokens(tok) .. " tok")
        else "All agents idle · No plan limits reported",
      fontSize = 12,
      color = "on_surface_variant",
      maxLines = 1,
    }))
  else
    local cost, tok = todaySummary()
    if tok > 0 or cost > 0 then
      table.insert(sections, ui.row({
        key = "menu-today-mini",
        align = "center",
        paddingH = 10,
        paddingV = 6,
        radius = m.itemRadius,
        fill = "surface_container_high/0.45",
      }, {
        ui.label({
          text = "Today",
          fontSize = 11,
          color = "on_surface_variant",
          flexGrow = 1,
        }),
        ui.label({
          text = common.formatMoney(cost) .. " · " .. common.formatTokens(tok) .. " tok",
          fontSize = 11,
          fontWeight = "medium",
          color = "on_surface",
        }),
      }))
    end
  end

  return sections
end

render = function()
  local now = noctalia.nowMs()
  local count = activeCount()
  local inCount = needsInputCount()
  local finished = isFinishVisible(now)
  local glowOn = isGlowEnabled()
  local radiusScale = tonumber(noctalia.getSetting("shell.corner_radius_scale")) or 1.0
  local panelRadius = common.clamp(math.floor(12 * radiusScale + 0.5), 0, 32)

  local sections = buildBody(now, count, inCount, finished)

  local contentChildren = {
    buildHeader(count, inCount, finished, glowOn),
    ui.scroll({
      key = "menu-scroll",
      flexGrow = 1,
      gap = 6,
    }, sections),
  }

  if glowOn and menuWaveSocket ~= "" then
    panel.render(ui.column({
      key = "menu-root",
      width = INNER_W,
      height = INNER_H,
      gap = 0,
    }, {
      ui.row({
        key = "menu-glow-wrap",
        width = INNER_W,
        height = PANEL_H,
        gap = 0,
      }, {
        ui.pixelStream({
          key = "menu-glow-stream",
          path = menuWaveSocket,
          width = PANEL_W,
          height = PANEL_H,
          radius = panelRadius,
          translateX = -PANEL_PAD,
          translateY = -PANEL_PAD,
          fit = "stretch",
        }),
      }),
      ui.column({
        key = "menu-content",
        width = INNER_W,
        height = INNER_H,
        translateY = -PANEL_H,
        gap = 8,
      }, contentChildren),
    }))
  else
    panel.render(ui.column({
      key = "menu-content",
      width = INNER_W,
      height = INNER_H,
      gap = 8,
    }, contentChildren))
  end
end

-- ── Reactive watches & lifecycle ─────────────────────────────────────────────

noctalia.state.watch("menu_wave_socket", function(val)
  if type(val) == "string" and val ~= "" then
    menuWaveSocket = val
    if isOpen then
      render()
    end
  end
end)

noctalia.state.watch("agents_live", function(val)
  if type(val) == "table" then
    liveState = val
    if isOpen then
      render()
    end
  end
end)

noctalia.state.watch("agents_input", function(val)
  if type(val) == "table" then
    inputState = val
    if isOpen then
      render()
    end
  end
end)

noctalia.state.watch("agent_visuals", function(val)
  if type(val) == "table" then
    visualsState = val
    if isOpen then
      render()
    end
  end
end)

noctalia.state.watch("agents_usage", function(val)
  usageState = val
  if isOpen then
    render()
  end
end)

noctalia.state.watch("agent_finish", function(val)
  finishState = val
  if isOpen then
    render()
  end
end)

function onOpen(_context)
  isOpen = true
  menuWaveSocket = noctalia.state.get("menu_wave_socket") or menuWaveSocket
  liveState = noctalia.state.get("agents_live") or liveState
  inputState = noctalia.state.get("agents_input") or inputState
  visualsState = noctalia.state.get("agent_visuals") or visualsState
  usageState = noctalia.state.get("agents_usage") or usageState
  finishState = noctalia.state.get("agent_finish")
  panel.setWantsSecondTicks(true)
  render()
end

function onClose()
  isOpen = false
  panel.setWantsSecondTicks(false)
end

function update()
  if isOpen then
    render()
  end
end

function onConfigChanged()
  if isOpen then
    render()
  end
end
