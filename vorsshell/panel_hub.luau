--!nonstrict
-- Unified VorsShell Hub panel — mounted inside Noctalia Control Center as an
-- extra tab (context = "embedded") or opened standalone.
--
-- Features a second thin vertical pill rail on the left matching Noctalia's
-- compact sidebar geometry (40px capsule, 30px circular icon buttons, 3x14
-- active pill indicator, bottom plugin Settings gear), switching cleanly across
-- all VorsShell tweak sections:
--   Agents | Hardware | Sound | Windows | Utilities | Shelf | Tools

local tabAgentsMod = require("./lib/tab_agents.luau")
local tabSystemMod = require("./lib/tab_system.luau")
local tabSoundMod = require("./lib/tab_sound.luau")
local tabWindowsMod = require("./lib/tab_windows.luau")
local tabUtilitiesMod = require("./lib/tab_utilities.luau")
local tabShelfMod = require("./lib/tab_shelf.luau")
local tabToolsMod = require("./lib/tab_tools.luau")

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

  panel.render(ui.row({
    key = "hub-root",
    gap = 10,
    flexGrow = 1,
    align = "stretch",
  }, {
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
  }))
end

function onOpen(context)
  isOpen = true
  isEmbedded = false
  hoveredRailId = nil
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
