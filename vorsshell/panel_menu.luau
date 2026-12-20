--!nonstrict
-- VorsShell Extended Pill Menu panel (Noctalia v5).
--
-- Opened directly from the center pill (`click_action = "menu"`). On shells
-- with Dynamic Island pill-morph, this floating panel expands smoothly out of
-- the bar pill and optionally keeps the active agent glowing outline flowing
-- around its outer border via the companion's synchronized menu stream.

local common = require("./lib/common.luau")
local ui_h = require("./lib/ui_helpers.luau")

local PANEL_W = 440
local PANEL_H = 400
local PANEL_PAD = 14
local INNER_W = PANEL_W - 2 * PANEL_PAD
local INNER_H = PANEL_H - 2 * PANEL_PAD

local QUICK_TABS = {
  { id = "agents", label = "Agents", glyph = "sparkles" },
  { id = "sound", label = "Sound", glyph = "volume" },
  { id = "shelf", label = "Shelf", glyph = "box" },
  { id = "tools", label = "Tools", glyph = "tool" },
  { id = "system", label = "Hardware", glyph = "cpu" },
  { id = "windows", label = "Windows", glyph = "layout-2" },
  { id = "utilities", label = "Utilities", glyph = "bolt" },
}

local isOpen = false
local menuWaveSocket: string = noctalia.state.get("menu_wave_socket") or ""
local liveState: { [string]: any } = noctalia.state.get("agents_live") or { count = 0, effectiveCount = 0, items = {}, displayItems = {} }
local inputState: { [string]: any } = noctalia.state.get("agents_input") or { count = 0, effectiveCount = 0, items = {}, displayItems = {} }
local visualsState: { [string]: any } = noctalia.state.get("agent_visuals") or {
  colors = { "#4285F4" },
  needsInputColor = "#FF9F0A",
  finishColor = "#30D158",
  animWorking = "wave_around",
  colorMode = "smooth_gradient",
  menuGlow = true,
}
local usageState: { [string]: any }? = noctalia.state.get("agents_usage")
local finishState: { [string]: any }? = noctalia.state.get("agent_finish")
local awakeState: { [string]: any } = noctalia.state.get("keep_awake") or { active = false }
local gamingState: { [string]: any } = noctalia.state.get("gaming_status") or { active = false, busy = false }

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

local function openHubSection(tabId: string?)
  if tabId ~= nil and tabId ~= "" then
    local prev = noctalia.state.get("hub_requested_tab")
    local seq = (if type(prev) == "table" and type(prev.seq) == "number" then prev.seq else 0) + 1
    noctalia.state.set("hub_requested_tab", { seq = seq, tab = tabId })
  end
  local extraId = common.mountedExtraTabId()
  if extraId ~= nil then
    panel.close()
    noctalia.runAsync({ "noctalia", "msg", "panel-toggle", "control-center", extraId })
  else
    noctalia.togglePanel(common.PLUGIN_ID .. ":hub")
  end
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

local function animLabel(id: string): string
  for _, opt in ipairs(common.ANIM_OPTIONS) do
    if opt.id == id then
      return opt.label
    end
  end
  return id
end

local function buildHeader(count: number, inCount: number, finished: boolean, glowOn: boolean)
  local finColor = tostring(visualsState.finishColor or "#30D158")
  local inColor = tostring(visualsState.needsInputColor or "#FF9F0A")
  local primaryAgentColor = if type(visualsState.colors) == "table" and visualsState.colors[1]
    then tostring(visualsState.colors[1])
    else "primary"

  local iconName = "sparkles"
  local iconCol = "primary"
  local title = "VorsShell"
  if finished and finishState ~= nil then
    iconName = "circle-check"
    iconCol = finColor
    title = tostring(finishState.message or "Agent finished")
  elseif inCount > 0 then
    iconName = "help-circle"
    iconCol = inColor
    title = if inCount == 1 then "1 agent needs input" else (tostring(inCount) .. " agents need input")
  elseif count > 0 then
    iconName = "sparkles"
    iconCol = primaryAgentColor
    title = if count == 1 then "1 agent working" else (tostring(count) .. " agents working")
  end

  local subtitle = noctalia.formatTime("{:%H:%M · %a, %b %d}")

  return ui.row({
    key = "menu-hdr",
    align = "center",
    gap = 8,
  }, {
    ui.column({
      width = 30,
      height = 30,
      radius = 15,
      fill = "surface_container_high",
      align = "center",
      justify = "center",
    }, {
      ui.glyph({ name = iconName, size = 16, color = iconCol }),
    }),
    ui.column({ gap = 1, flexGrow = 1 }, {
      ui.label({
        text = common.truncate(title, 26),
        fontSize = 14,
        fontWeight = "bold",
        color = "on_surface",
        maxLines = 1,
      }),
      ui.label({
        text = subtitle,
        fontSize = 11,
        color = "on_surface_variant",
        maxLines = 1,
      }),
    }),
    ui.row({ align = "center", gap = 4 }, {
      ui.button({
        key = "menu-glow-toggle",
        glyph = "sparkles",
        glyphSize = 14,
        variant = if glowOn then "secondary" else "ghost",
        controlSize = "sm",
        tooltip = if glowOn
          then "Menu glowing outline: ON (click to hide)"
          else "Menu glowing outline: OFF (click to show)",
        onClick = function()
          common.sendServiceCmd("set_menu_glow", { enabled = not glowOn })
        end,
      }),
      ui.button({
        key = "menu-refresh",
        glyph = "refresh",
        glyphSize = 14,
        variant = "ghost",
        controlSize = "sm",
        tooltip = "Refresh agent status",
        onClick = function()
          common.sendServiceCmd("refresh_agents")
        end,
      }),
      ui.button({
        key = "menu-open-hub",
        glyph = "layout-2",
        glyphSize = 14,
        variant = "ghost",
        controlSize = "sm",
        tooltip = "Open full VorsShell hub",
        onClick = function()
          openHubSection("agents")
        end,
      }),
      ui.button({
        key = "menu-settings",
        glyph = "settings",
        glyphSize = 14,
        variant = "ghost",
        controlSize = "sm",
        tooltip = "VorsShell settings",
        onClick = function()
          noctalia.openSettings()
        end,
      }),
    }),
  })
end

local function buildBody(now: number, count: number, inCount: number, finished: boolean)
  local m = ui_h.metrics()
  local sections = {}
  local finCol = tostring(visualsState.finishColor or "#30D158")
  local inCol = tostring(visualsState.needsInputColor or "#FF9F0A")

  -- ── Finish banner ──
  if finished and finishState ~= nil then
    table.insert(sections, ui.row({
      key = "menu-finish",
      align = "center",
      gap = 8,
      paddingH = 10,
      paddingV = 8,
      radius = m.itemRadius,
      fill = finCol .. "22",
      border = finCol .. "66",
      borderWidth = 1,
    }, {
      ui.glyph({ name = "circle-check", size = 16, color = finCol }),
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
        glyphSize = 13,
        variant = "ghost",
        controlSize = "sm",
        tooltip = "Dismiss",
        onClick = function()
          common.sendServiceCmd("dismiss_finish")
        end,
      }),
    }))
  end

  -- ── Needs input items ──
  if inCount > 0 then
    local inItems = displayInputItems()
    local rows = {}
    for idx, item in ipairs(inItems) do
      table.insert(rows, ui.row({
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
            text = tostring(item.who or "Agent") .. " · " .. common.truncate(tostring(item.title or "Waiting for input"), 36),
            fontSize = 11,
            color = "on_surface_variant",
            maxLines = 1,
          }),
        }),
      }))
    end
    table.insert(sections, ui_h.card("Needs Input", {
      key = "menu-in-card",
      glyph = "help-circle",
      glyphColor = inCol,
      padding = 10,
      gap = 6,
      right = ui_h.badge(tostring(inCount), inCol .. "28", inCol),
    }, rows))
  end

  -- ── Active working agents ──
  local liveItems = displayLiveItems()
  if count > 0 and #liveItems > 0 then
    local rows = {}
    local cols = if type(visualsState.colors) == "table" and #visualsState.colors > 0 then visualsState.colors else { "#4285F4" }
    for idx, item in ipairs(liveItems) do
      local dotCol = tostring(item.color or cols[((idx - 1) % #cols) + 1] or "#4285F4")
      local proj = tostring(item.project or "")
      local who = tostring(item.who or "Agent")
      local title = tostring(item.title or "")
      local head = if proj ~= "" then (who .. " · " .. proj) else who
      local age = if tonumber(item.age) ~= nil then common.formatDuration(tonumber(item.age)) else nil

      table.insert(rows, ui.row({
        key = "menu-live-" .. tostring(item.session or idx),
        align = "center",
        gap = 8,
        paddingH = 10,
        paddingV = 7,
        radius = m.itemRadius,
        fill = "surface_container_high/0.72",
      }, {
        ui.box({
          width = 8,
          height = 8,
          radius = 4,
          fill = dotCol,
        }),
        ui.column({ gap = 1, flexGrow = 1 }, {
          ui.label({
            text = common.truncate(head, 32),
            fontSize = 12,
            fontWeight = "semibold",
            color = "on_surface",
            maxLines = 1,
          }),
          if title ~= "" then ui.label({
            text = common.truncate(title, 40),
            fontSize = 11,
            color = "on_surface_variant",
            maxLines = 1,
          }) else nil,
        }),
        if age ~= nil then ui.label({
          text = age,
          fontSize = 11,
          color = "on_surface_variant",
          maxLines = 1,
        }) else nil,
      }))
    end

    local badgeTxt = if liveState.demo == true then (tostring(count) .. " preview") else (tostring(count) .. " active")
    table.insert(sections, ui_h.card("Working Agents", {
      key = "menu-live-card",
      glyph = "sparkles",
      padding = 10,
      gap = 6,
      right = ui_h.badge(badgeTxt),
    }, rows))
  elseif inCount == 0 and not finished then
    local cost, tok = todaySummary()
    local sub = if tok > 0 or cost > 0
      then ("Today: " .. common.formatMoney(cost) .. " · " .. common.formatTokens(tok) .. " tokens")
      else "No active AI agent sessions right now."
    table.insert(sections, ui_h.card(nil, {
      key = "menu-idle-card",
      padding = 12,
      gap = 4,
    }, {
      ui.row({ align = "center", gap = 10 }, {
        ui.glyph({ name = "circle-check", size = 18, color = "on_surface_variant" }),
        ui.column({ gap = 2, flexGrow = 1 }, {
          ui.label({
            text = "All agents idle",
            fontSize = 13,
            fontWeight = "semibold",
            color = "on_surface",
          }),
          ui.label({
            text = sub,
            fontSize = 11,
            color = "on_surface_variant",
            maxLines = 1,
          }),
        }),
      }),
    }))
  end

  -- ── Quick Hub Sections ──
  local chipRow1 = {}
  local chipRow2 = {}
  for idx, sec in ipairs(QUICK_TABS) do
    local sid = sec.id
    local btn = ui.button({
      key = "menu-sec-" .. sid,
      text = sec.label,
      glyph = sec.glyph,
      glyphSize = 13,
      variant = "secondary",
      controlSize = "sm",
      flexGrow = 1,
      onClick = function()
        openHubSection(sid)
      end,
    })
    if idx <= 4 then
      table.insert(chipRow1, btn)
    else
      table.insert(chipRow2, btn)
    end
  end
  table.insert(sections, ui_h.card("Jump to Section", {
    key = "menu-sec-card",
    glyph = "layout-2",
    padding = 10,
    gap = 6,
  }, {
    ui.row({ gap = 6 }, chipRow1),
    ui.row({ gap = 6 }, chipRow2),
  }))

  -- ── Today stats + Quick Actions ──
  local cost, tok = todaySummary()
  local awakeOn = type(awakeState) == "table" and awakeState.active == true
  local gamingOn = type(gamingState) == "table" and gamingState.active == true
  local gamingBusy = type(gamingState) == "table" and gamingState.busy == true
  local curAnim = tostring(visualsState.animWorking or "wave_around")
  local anyPreview = liveState.demo == true or inputState.demo == true or visualsState.previewAnim == true or visualsState.previewColorMode == true

  table.insert(sections, ui.row({
    key = "menu-quick-actions",
    gap = 6,
    align = "center",
  }, {
    ui.button({
      key = "menu-gaming-btn",
      text = if gamingBusy then "Gaming…" elseif gamingOn then "Gaming On" else "Gaming",
      glyph = "device-gamepad-2",
      glyphSize = 13,
      variant = if gamingOn then "primary" else "secondary",
      controlSize = "sm",
      flexGrow = 1,
      enabled = not gamingBusy,
      onClick = function()
        common.sendServiceCmd("gaming_toggle")
      end,
    }),
    ui.button({
      key = "menu-awake-btn",
      text = if awakeOn then "Awake On" else "Keep Awake",
      glyph = "coffee",
      glyphSize = 13,
      variant = if awakeOn then "primary" else "secondary",
      controlSize = "sm",
      flexGrow = 1,
      onClick = function()
        common.sendServiceCmd("keep_awake_toggle")
      end,
    }),
    ui.button({
      key = "menu-clean-url",
      text = "Clean URL",
      glyph = "link",
      glyphSize = 13,
      variant = "secondary",
      controlSize = "sm",
      flexGrow = 1,
      onClick = function()
        common.sendServiceCmd("clean_url")
      end,
    }),
    if anyPreview then ui.button({
      key = "menu-clear-preview",
      text = "Clear",
      glyph = "x",
      glyphSize = 13,
      variant = "outline",
      controlSize = "sm",
      tooltip = "Clear active preview overrides",
      onClick = function()
        common.sendServiceCmd("clear_previews")
      end,
    }) else nil,
  }))

  local footerLeft = if tok > 0 or cost > 0
    then ("Today " .. common.formatMoney(cost) .. " · " .. common.formatTokens(tok))
    else ("Style: " .. animLabel(curAnim))

  local footer = ui.row({
    key = "menu-footer",
    align = "center",
    gap = 8,
  }, {
    ui.label({
      text = footerLeft,
      fontSize = 11,
      color = "on_surface_variant",
      flexGrow = 1,
      maxLines = 1,
    }),
    ui.label({
      text = "Style: " .. animLabel(curAnim),
      fontSize = 11,
      color = "on_surface_variant",
      maxLines = 1,
      visible = (tok > 0 or cost > 0),
    }),
  })

  return sections, footer
end

render = function()
  local now = noctalia.nowMs()
  local count = activeCount()
  local inCount = needsInputCount()
  local finished = isFinishVisible(now)
  local glowOn = isGlowEnabled()
  local radiusScale = tonumber(noctalia.getSetting("shell.corner_radius_scale")) or 1.0
  local panelRadius = common.clamp(math.floor(12 * radiusScale + 0.5), 0, 32)

  local sections, footer = buildBody(now, count, inCount, finished)

  local contentChildren = {
    buildHeader(count, inCount, finished, glowOn),
    ui.scroll({
      key = "menu-scroll",
      flexGrow = 1,
      gap = 8,
    }, sections),
    footer,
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

noctalia.state.watch("keep_awake", function(val)
  if type(val) == "table" then
    awakeState = val
    if isOpen then
      render()
    end
  end
end)

noctalia.state.watch("gaming_status", function(val)
  if type(val) == "table" then
    gamingState = val
    if isOpen then
      render()
    end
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
  awakeState = noctalia.state.get("keep_awake") or awakeState
  gamingState = noctalia.state.get("gaming_status") or gamingState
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
