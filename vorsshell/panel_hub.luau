--!nonstrict
-- Unified VorsShell Hub panel — mounted inside Noctalia Control Center as an
-- extra tab (context = "embedded") or opened standalone.
--
-- Features a second thin vertical pill rail on the left matching Noctalia's
-- compact sidebar geometry (40px capsule, 30px circular icon buttons, 3x14
-- active pill indicator, bottom plugin Settings gear), switching cleanly across
-- all VorsShell tweak sections:
--   Agents | Hardware | Sound | Windows | Utilities | Shelf | Tools

local common = require("./lib/common.luau")
local tabAgentsMod = require("./lib/tab_agents.luau")
local tabSystemMod = require("./lib/tab_system.luau")
local tabSoundMod = require("./lib/tab_sound.luau")
local tabWindowsMod = require("./lib/tab_windows.luau")
local tabUtilitiesMod = require("./lib/tab_utilities.luau")
local tabShelfMod = require("./lib/tab_shelf.luau")
local tabToolsMod = require("./lib/tab_tools.luau")

local PANEL_W = 680
local PANEL_H = 580
local PANEL_PAD = 14
local INNER_W = PANEL_W - 2 * PANEL_PAD
local INNER_H = PANEL_H - 2 * PANEL_PAD

local SECTIONS = {
  { id = "agents", label = "Agents", glyph = "sparkles" },
  { id = "system", label = "Hardware", glyph = "cpu" },
  { id = "sound", label = "Sound", glyph = "volume" },
  { id = "windows", label = "Windows", glyph = "layout-2" },
  { id = "utilities", label = "Utilities", glyph = "bolt" },
  { id = "shelf", label = "Shelf", glyph = "box" },
  { id = "tools", label = "Tools", glyph = "tool" },
}

local activeTab = "agents"
local isOpen = false
local isEmbedded = false
local hoveredRailId: string? = nil

local hubWaveSocket: string = noctalia.state.get("hub_wave_socket") or ""
local visualsState: { [string]: any } = noctalia.state.get("agent_visuals") or {
  colors = { "#4285F4" },
  needsInputColor = "#FF9F0A",
  finishColor = "#30D158",
  agentPopupEnabled = true,
  panelGlow = true,
}
local liveState: { [string]: any } = noctalia.state.get("agents_live") or { count = 0, effectiveCount = 0 }
local inputState: { [string]: any } = noctalia.state.get("agents_input") or { count = 0, effectiveCount = 0 }
local finishState: { [string]: any }? = noctalia.state.get("agent_finish")

local render

local views = {
  agents = tabAgentsMod.create(function() if isOpen then render() end end),
  system = tabSystemMod.create(function() if isOpen then render() end end),
  sound = tabSoundMod.create(function() if isOpen then render() end end),
  windows = tabWindowsMod.create(function() if isOpen then render() end end),
  utilities = tabUtilitiesMod.create(function() if isOpen then render() end end),
  shelf = tabShelfMod.create(function() if isOpen then render() end end),
  tools = tabToolsMod.create(function() if isOpen then render() end end),
}

local function sectionMeta(id: string)
  for _, s in ipairs(SECTIONS) do
    if s.id == id then
      return s
    end
  end
  return SECTIONS[1]
end

local function switchTab(nextId: string)
  if views[nextId] == nil or nextId == activeTab then
    return
  end
  if isOpen and views[activeTab].onClose then
    views[activeTab].onClose()
  end
  activeTab = nextId
  if isOpen and views[activeTab].onOpen then
    views[activeTab].onOpen()
  end
  render()
end

noctalia.state.watch("hub_requested_tab", function(req)
  if type(req) == "table" and type(req.tab) == "string" and views[req.tab] ~= nil then
    if isOpen then
      switchTab(req.tab)
    else
      activeTab = req.tab
    end
  end
end)

noctalia.state.watch("hub_wave_socket", function(val)
  if type(val) == "string" and val ~= "" then
    hubWaveSocket = val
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

noctalia.state.watch("agent_finish", function(val)
  finishState = val
  if isOpen then
    render()
  end
end)

local function isAgentPopupEnabled(): boolean
  if type(visualsState) == "table" and type(visualsState.agentPopupEnabled) == "boolean" then
    return visualsState.agentPopupEnabled
  end
  return noctalia.getConfig("agent_popup_enabled") ~= false
end

local function isPanelGlowEnabled(): boolean
  if type(visualsState) == "table" and type(visualsState.panelGlow) == "boolean" then
    return visualsState.panelGlow
  end
  return noctalia.getConfig("panel_glow") ~= false
end

local function activeBorderColor(now: number): string?
  if type(finishState) == "table" and (tonumber(finishState.expiresAtMs) or 0) > now then
    return tostring(visualsState.finishColor or "#30D158")
  end
  local inCount = tonumber(inputState.effectiveCount or inputState.count) or 0
  if inCount > 0 then
    return tostring(visualsState.needsInputColor or "#FF9F0A")
  end
  local count = tonumber(liveState.effectiveCount or liveState.count) or 0
  if count > 0 then
    if type(visualsState.colors) == "table" and visualsState.colors[1] then
      return tostring(visualsState.colors[1])
    end
    return "#4285F4"
  end
  return nil
end

local function buildRailButton(id: string, glyph: string, label: string, selected: boolean, onActivate: () -> ())
  local hovered = (hoveredRailId == id)
  local circleFill = if selected then "primary" elseif hovered then "on_surface/0.10" else "#00000000"
  local iconColor = if selected then "on_primary" elseif hovered then "on_surface" else "on_surface_variant"
  local pillFill = if selected then "primary" else "#00000000"

  return ui.row({
    key = "rail-slot-" .. id,
    width = 40,
    height = 30,
    paddingH = 2,
    align = "center",
    justify = "center",
    gap = 0,
  }, {
    ui.box({
      key = "rail-pill-" .. id,
      width = 3,
      height = 14,
      radius = 1.5,
      fill = pillFill,
    }),
    ui.row({
      key = "rail-btn-" .. id,
      width = 30,
      height = 30,
      radius = 15,
      fill = circleFill,
      align = "center",
      justify = "center",
      tooltip = label,
      onClick = onActivate,
      onHover = function(entered)
        local isIn = (entered == "true")
        if isIn then
          if hoveredRailId ~= id then
            hoveredRailId = id
            render()
          end
        elseif hoveredRailId == id then
          hoveredRailId = nil
          render()
        end
      end,
    }, {
      ui.glyph({
        key = "rail-ico-" .. id,
        name = glyph,
        size = 17,
        color = iconColor,
      }),
    }),
    ui.box({
      width = 3,
      height = 1,
      fill = "#00000000",
    }),
  })
end

local function buildVerticalRail()
  local railChildren = {}
  for _, sec in ipairs(SECTIONS) do
    local sid = sec.id
    table.insert(railChildren, buildRailButton(sid, sec.glyph, sec.label, activeTab == sid, function()
      switchTab(sid)
    end))
  end

  table.insert(railChildren, ui.spacer({ flexGrow = 1 }))
  table.insert(railChildren, ui.row({
    width = 40,
    height = 6,
    align = "center",
    justify = "center",
  }, {
    ui.box({
      width = 16,
      height = 1,
      radius = 0.5,
      fill = "outline_variant/0.45",
    }),
  }))
  table.insert(railChildren, buildRailButton("_settings", "settings", "VorsShell Plugin Settings", false, function()
    noctalia.openSettings()
  end))

  return ui.column({
    key = "vors-rail",
    width = 40,
    radius = 20,
    fill = "surface_container_high/0.85",
    border = "outline_variant/0.35",
    borderWidth = 1,
    paddingV = 6,
    paddingH = 0,
    gap = 4,
    align = "center",
  }, railChildren)
end

render = function()
  local cur = views[activeTab]
  local meta = sectionMeta(activeTab)
  local headerActions = if cur.headerActions then cur.headerActions() else {}

  local rightActions = {}
  for _, item in ipairs(headerActions) do
    if item ~= nil then
      table.insert(rightActions, item)
    end
  end
  local popupEnabled = isAgentPopupEnabled()
  local panelGlow = isPanelGlowEnabled()
  if not popupEnabled then
    table.insert(rightActions, ui.button({
      key = "hub-glow-toggle",
      glyph = "sparkles",
      glyphSize = 15,
      variant = if panelGlow then "secondary" else "ghost",
      controlSize = "sm",
      tooltip = if panelGlow
        then "Main panel glowing outline: ON (click to hide)"
        else "Main panel glowing outline: OFF (click to show)",
      onClick = function()
        common.sendServiceCmd("set_panel_glow", { enabled = not panelGlow })
      end,
    }))
  end
  if not isEmbedded then
    table.insert(rightActions, ui.button({
      key = "hub-hdr-settings",
      glyph = "settings",
      glyphSize = 15,
      variant = "ghost",
      controlSize = "sm",
      tooltip = "VorsShell Plugin Settings",
      onClick = function()
        noctalia.openSettings()
      end,
    }))
    table.insert(rightActions, ui.button({
      key = "hub-hdr-close",
      glyph = "x",
      glyphSize = 15,
      variant = "ghost",
      controlSize = "sm",
      tooltip = "Close",
      onClick = function()
        panel.close()
      end,
    }))
  end

  local sectionHeader = ui.row({
    key = "hub-sec-hdr",
    align = "center",
    gap = 8,
  }, {
    ui.row({ align = "center", gap = 8, flexGrow = 1 }, {
      ui.glyph({ name = meta.glyph, size = 16, color = "primary" }),
      ui.column({ gap = 1, flexGrow = 1 }, {
        ui.label({
          text = meta.label,
          fontSize = 14,
          fontWeight = "semibold",
          color = "on_surface",
          maxLines = 1,
        }),
        ui.label({
          text = cur.subtitle(),
          fontSize = 11,
          color = "on_surface_variant",
          maxLines = 1,
        }),
      }),
    }),
    if #rightActions > 0 then ui.row({ align = "center", gap = 4 }, rightActions) else nil,
  })

  local radiusScale = tonumber(noctalia.getSetting("shell.corner_radius_scale")) or 1.0
  local panelRadius = common.clamp(math.floor(12 * radiusScale + 0.5), 0, 32)
  local showMainGlow = (not popupEnabled) and panelGlow

  local hubBodyChildren = {
    buildVerticalRail(),
    ui.column({
      key = "hub-content",
      gap = 10,
      flexGrow = 1,
    }, {
      sectionHeader,
      ui.scroll({
        key = "hub-scroll-" .. activeTab,
        flexGrow = 1,
        gap = 10,
      }, {
        cur.build(),
      }),
    }),
  }

  if (not isEmbedded) and showMainGlow and hubWaveSocket ~= "" then
    panel.render(ui.column({
      key = "hub-glow-root",
      width = INNER_W,
      height = INNER_H,
      gap = 0,
    }, {
      ui.row({
        key = "hub-glow-wrap",
        width = INNER_W,
        height = PANEL_H,
        gap = 0,
      }, {
        ui.pixelStream({
          key = "hub-glow-stream",
          path = hubWaveSocket,
          width = PANEL_W,
          height = PANEL_H,
          radius = panelRadius,
          translateX = -PANEL_PAD,
          translateY = -PANEL_PAD,
          fit = "stretch",
        }),
      }),
      ui.row({
        key = "hub-root",
        width = INNER_W,
        height = INNER_H,
        translateY = -PANEL_H,
        gap = 10,
        align = "stretch",
      }, hubBodyChildren),
    }))
  else
    local rootProps: { [string]: any } = {
      key = "hub-root",
      gap = 10,
      flexGrow = 1,
      align = "stretch",
    }
    if isEmbedded and showMainGlow then
      local accent = activeBorderColor(noctalia.nowMs())
      if accent ~= nil then
        rootProps.border = accent
        rootProps.borderWidth = 2
        rootProps.radius = panelRadius
        rootProps.padding = 6
      end
    end
    panel.render(ui.row(rootProps, hubBodyChildren))
  end
end

function onOpen(context)
  isOpen = true
  isEmbedded = false
  hoveredRailId = nil
  hubWaveSocket = noctalia.state.get("hub_wave_socket") or hubWaveSocket
  visualsState = noctalia.state.get("agent_visuals") or visualsState
  liveState = noctalia.state.get("agents_live") or liveState
  inputState = noctalia.state.get("agents_input") or inputState
  finishState = noctalia.state.get("agent_finish")
  if type(context) == "string" and context ~= "" then
    if context == "embedded" then
      isEmbedded = true
    elseif string.sub(context, 1, 9) == "embedded:" then
      isEmbedded = true
      local sub = string.sub(context, 10)
      if views[sub] ~= nil then
        activeTab = sub
      end
    elseif views[context] ~= nil then
      activeTab = context
    end
  end
  if views[activeTab].onOpen then
    views[activeTab].onOpen()
  end
  panel.setWantsSecondTicks(true)
  render()
end

function onClose()
  isOpen = false
  hoveredRailId = nil
  panel.setWantsSecondTicks(false)
  if views[activeTab].onClose then
    views[activeTab].onClose()
  end
end

function update()
  if not isOpen then
    return
  end
  if activeTab == "system" and views.system.tick then
    views.system.tick()
  end
  render()
end

function onConfigChanged()
  if isOpen then
    render()
  end
end
