--!nonstrict
-- Unified VorsShell Hub panel — mounted inside Noctalia Control Center as an
-- extra tab (context = "embedded") or opened standalone (`hub` out of the pill, `float` in the
-- middle of the screen).
--
-- Features a second thin vertical pill rail on the left matching Noctalia's
-- compact sidebar geometry (40px capsule, 30px circular icon buttons, 3x14
-- active pill indicator, bottom Settings gear). Every tool is its own rail item:
--   Agents | Hardware | Shelf | -- | Keep awake | Night light | ... | Packages | -- | Settings

local common = require("./lib/common.luau")
local S = require("./lib/settings.luau")
local tabAgentsMod = require("./lib/tab_agents.luau")
local tabSystemMod = require("./lib/tab_system.luau")
local tabSettingsMod = require("./lib/tab_settings.luau")
local tabUtilitiesMod = require("./lib/tab_utilities.luau")
local tabShelfMod = require("./lib/tab_shelf.luau")
local tabToolsMod = require("./lib/tab_tools.luau")
local tabDockerMod = require("./lib/tab_docker.luau")

local PANEL_W = 680
local PANEL_H = 580
local PANEL_PAD = 14
local INNER_W = PANEL_W - 2 * PANEL_PAD
local INNER_H = PANEL_H - 2 * PANEL_PAD

local SECTIONS = {
  { id = "agents", label = "Agents", glyph = "sparkles" },
  { id = "system", label = "Hardware", glyph = "cpu" },
  { id = "shelf", label = "Shelf", glyph = "box" },
}

-- Each tool with a `view` is one section of that shared view.
local TOOLS = {
  { id = "awake", view = "utilities", label = "Keep Awake", hint = "Prevent idle sleep", glyph = "coffee" },
  { id = "night", view = "utilities", label = "Night Light", hint = "Display warmth", glyph = "moon" },
  { id = "clipboard", view = "utilities", label = "Clipboard", hint = "URL cleaner & quick actions", glyph = "clipboard" },
  { id = "snippets", view = "utilities", label = "Snippets", hint = "Reusable text", glyph = "scissors" },
  { id = "gaming", view = "utilities", label = "Gaming Mode", hint = "Cooling, Docker, animations & more", glyph = "device-gamepad-2" },
  { id = "capture", view = "tools", label = "Capture", hint = "Screenshots & screen recording", glyph = "camera" },
  { id = "media", view = "tools", label = "Media", hint = "Convert and compress with ffmpeg", glyph = "movie" },
  { id = "docker", label = "Docker", glyph = "brand-docker" },
  { id = "ports", view = "tools", label = "Ports", hint = "Listening ports", glyph = "plug" },
  { id = "cleaner", view = "tools", label = "Cleaner", hint = "Nix store, journal & old downloads", glyph = "trash" },
  { id = "packages", view = "tools", label = "Packages", hint = "Nix profile & Flatpak apps", glyph = "package" },
}

local META = {
  settings = { id = "settings", label = "Settings", glyph = "settings" },
}
for _, s in ipairs(SECTIONS) do
  META[s.id] = s
end
for _, t in ipairs(TOOLS) do
  META[t.id] = t
end
-- Tab ids from before Tools and Utilities were merged and Pill became Settings.
local ALIASES = { utilities = "awake", tools = "capture", pill = "settings" }

local activeTab = "agents"
local isOpen = false
local isEmbedded = false
local ownHeader = true -- the title line and its close button are ours, not Control Center's
local hoveredRailId: string? = nil

local hubWaveSocket: string = noctalia.state.get("hub_wave_socket") or ""
local visualsState: { [string]: any } = noctalia.state.get("agent_visuals") or {
  colors = { "#4285F4" },
  needsInputColor = "#FF9F0A",
  finishColor = "#30D158",
}
local liveState: { [string]: any } = noctalia.state.get("agents_live") or { count = 0, effectiveCount = 0 }
local inputState: { [string]: any } = noctalia.state.get("agents_input") or { count = 0, effectiveCount = 0 }
local finishState: { [string]: any }? = noctalia.state.get("agent_finish")

local render

local views = {
  agents = tabAgentsMod.create(function() if isOpen then render() end end),
  system = tabSystemMod.create(function() if isOpen then render() end end),
  settings = tabSettingsMod.create(function() if isOpen then render() end end),
  utilities = tabUtilitiesMod.create(function() if isOpen then render() end end),
  shelf = tabShelfMod.create(function() if isOpen then render() end end),
  tools = tabToolsMod.create(function() if isOpen then render() end end),
  docker = tabDockerMod.create(function() if isOpen then render() end end),
}

local function currentView(): any
  return views[META[activeTab].view or activeTab]
end

-- "settings:<page>" also opens that page. Returns nil for an unknown tab.
local function tabId(id: string): string?
  local base, sub = string.match(id, "^([^:]+):?(.*)$")
  base = ALIASES[base] or base
  if base == "settings" and sub ~= "" then
    views.settings.showPage(sub)
  end
  return if META[base] ~= nil then base else nil
end

local function setActive(id: string)
  activeTab = tabId(id) or activeTab
end

local function switchTab(nextId: string)
  local id = tabId(nextId)
  if id == nil then
    return
  end
  if id ~= activeTab then
    currentView().onClose()
    activeTab = id
    currentView().onOpen(META[id].view and id)
  end
  render()
end

-- Also run when the panel opens: a request made before its first open reaches no watcher.
local lastRequest = 0
local function applyRequest(req: any)
  if type(req) ~= "table" or type(req.tab) ~= "string" or req.seq == lastRequest then
    return
  end
  lastRequest = req.seq
  if isOpen then
    switchTab(req.tab)
  else
    setActive(req.tab)
  end
end
noctalia.state.watch("hub_requested_tab", applyRequest)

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

-- `inList`: the button sits in the rail's scroll, whose content lands 2px right of center.
local function buildRailButton(id: string, glyph: string, label: string, selected: boolean, onActivate: () -> (), inList: boolean?)
  local d = 30
  local hovered = (hoveredRailId == id)
  local circleFill = if selected then "primary" elseif hovered then "on_surface/0.10" else "#00000000"
  local iconColor = if selected then "on_primary" elseif hovered then "on_surface" else "on_surface_variant"
  local pillFill = if selected then "primary" else "#00000000"

  return ui.row({
    key = "rail-slot-" .. id,
    width = 40,
    height = d,
    paddingH = if inList then 0 else 2,
    align = "center",
    justify = "center",
    gap = 0,
  }, {
    ui.box({
      key = "rail-pill-" .. id,
      width = 3,
      height = math.floor(d * 0.47),
      radius = 1.5,
      fill = pillFill,
    }),
    ui.row({
      key = "rail-btn-" .. id,
      width = d,
      height = d,
      radius = d / 2,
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
      width = if inList then 7 else 3,
      height = 1,
      fill = "#00000000",
    }),
  })
end

local function railDivider()
  return ui.row({ width = 40, height = 6, align = "center", justify = "center" }, {
    ui.box({ width = 16, height = 1, radius = 0.5, fill = "outline_variant/0.45" }),
  })
end

local function buildVerticalRail()
  local items = {}
  for _, sec in ipairs(SECTIONS) do
    table.insert(items, buildRailButton(sec.id, sec.glyph, sec.label, activeTab == sec.id, function()
      switchTab(sec.id)
    end, true))
  end
  table.insert(items, railDivider())
  for _, t in ipairs(TOOLS) do
    table.insert(items, buildRailButton(t.id, t.glyph, t.label, activeTab == t.id, function()
      switchTab(t.id)
    end, true))
  end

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
  }, {
    -- Sections and tools don't all fit in Control Center's height, so the list scrolls. The
    -- scroll is wider than its clipped row, which hides the scrollbar gutter (3 + 8 px) and
    -- keeps the icons centered; a row lets its child overflow along the main axis only.
    ui.row({ key = "vors-rail-list", width = 40, flexGrow = 1, clip = true, align = "stretch", gap = 0 }, {
      ui.scroll({ key = "vors-rail-scroll", width = 40 + 11, gap = 4, align = "start" }, items),
    }),
    railDivider(),
    buildRailButton("settings", "settings", "Settings", activeTab == "settings", function()
      switchTab("settings")
    end),
  })
end

render = function()
  local cur = currentView()
  local meta = META[activeTab]
  local section = if meta.view ~= nil then activeTab else nil
  local headerActions = if cur.headerActions then cur.headerActions(section) else {}

  local rightActions = {}
  for _, item in ipairs(headerActions) do
    if item ~= nil then
      table.insert(rightActions, item)
    end
  end
  local popupEnabled = S.get("agent_popup_enabled")
  local panelGlow = S.get("panel_glow")
  if not popupEnabled and cur.island == nil then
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
        S.set("panel_glow", not panelGlow)
      end,
    }))
  end
  if ownHeader then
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

  local radiusScale = tonumber(noctalia.getSetting("shell.corner_radius_scale")) or 1.0
  local panelRadius = common.clamp(math.floor(12 * radiusScale + 0.5), 0, 32)
  local showMainGlow = (not popupEnabled) and panelGlow

  -- What the rail, the paddings and (in Control Center) its sidebar leave.
  local contentW = if isEmbedded then (common.controlCenterSize()) - 136 else INNER_W - 50

  -- The Settings tab keeps an island, its copy of the pill, in the middle of the header line. The
  -- title makes room when it gets wide, and the page steps back when it opens down over it.
  local island, islandW, islandOpen = nil, 0, 0
  if cur.island ~= nil then
    island, islandW, islandOpen = cur.island(contentW, if ownHeader then 40 else 0)
  end
  local titles = {}
  local at = 0 -- where the next part ends, from the character count
  local function title(text: string, size: number, weight: string, color: string)
    at += common.len(text) * size * 0.55 + 7
    table.insert(titles, ui.label({
      key = "hub-title-" .. tostring(#titles),
      text = text,
      fontSize = size,
      fontWeight = weight,
      color = color,
      maxLines = 1,
      opacity = if island == nil then 1 else (1 - islandOpen) * common.clamp(((contentW - islandW) / 2 - at) / 8, 0, 1),
    }))
  end
  if ownHeader then
    title("VorsShell", 16, "bold", "primary")
  end
  title((if ownHeader then "· " else "") .. meta.label, 14, "semibold", "on_surface")

  local header = ui.row({ key = "hub-sec-hdr", align = "center", gap = 8, minHeight = 36 }, {
    ui.column({ gap = 1, flexGrow = 1 }, {
      ui.row({ align = "center", gap = 7 }, titles),
      if island == nil then ui.label({
        text = meta.hint or cur.subtitle(),
        fontSize = 11,
        color = "on_surface_variant",
        maxLines = 1,
      }) else nil,
    }),
    if #rightActions > 0 then ui.row({ align = "center", gap = 4 }, rightActions) else nil,
  })

  local behind = 1 - 0.7 * islandOpen
  local content = { header }
  if cur.pinned ~= nil then
    table.insert(content, ui.column({ key = "hub-pinned", gap = 0, opacity = behind }, { cur.pinned() }))
  end
  -- A page of its own scrolls from its own top.
  local scrollKey = "hub-scroll-" .. activeTab .. (if cur.page ~= nil then "-" .. cur.page() else "")
  table.insert(content, ui.scroll({ key = scrollKey, flexGrow = 1, gap = 10, opacity = behind }, { cur.build(section) }))

  local hubBodyChildren = {
    buildVerticalRail(),
    ui.row({ key = "hub-body", gap = 0, flexGrow = 1, align = "stretch" }, {
      ui.column({ key = "hub-content", gap = 10, flexGrow = 1 }, content),
      -- After the page, so it lies on top. It takes no width: a row lets its child stick out.
      if island ~= nil then ui.row({ key = "hub-island", width = 1, gap = 0, align = "start", translateX = -contentW }, { island }) else nil,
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
    local ccWaveSocket = tostring(noctalia.state.get("cc_wave_socket") or "")
    if isEmbedded and showMainGlow and ccWaveSocket ~= "" and noctalia.togglePanelWithContext ~= nil then
      -- The patched shell lifts a panel-sized stream out of the tab and paints it around the
      -- whole Control Center. Invisible here, so it can never show up cropped inside the tab.
      local ccW, ccH = common.controlCenterSize()
      panel.render(ui.column({ key = "hub-embedded-root", gap = 0, flexGrow = 1, align = "stretch" }, {
        -- Takes 1px: a flex child may overflow its parent only along the main axis.
        ui.column({ key = "hub-cc-glow", height = 1, gap = 0 }, {
          ui.row({ width = 1, height = ccH, gap = 0 }, {
            ui.pixelStream({
              key = "hub-cc-glow-stream",
              path = ccWaveSocket,
              width = ccW,
              height = ccH,
              radius = panelRadius,
              opacity = 0,
              fit = "stretch",
            }),
          }),
        }),
        ui.row(rootProps, hubBodyChildren),
      }))
      return
    end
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
  applyRequest(noctalia.state.get("hub_requested_tab"))
  isOpen = true
  isEmbedded, ownHeader = false, true
  hoveredRailId = nil
  hubWaveSocket = noctalia.state.get("hub_wave_socket") or hubWaveSocket
  visualsState = noctalia.state.get("agent_visuals") or visualsState
  liveState = noctalia.state.get("agents_live") or liveState
  inputState = noctalia.state.get("agents_input") or inputState
  finishState = noctalia.state.get("agent_finish")
  if type(context) == "string" and context ~= "" then
    if context == "embedded" or string.sub(context, 1, 9) == "embedded:" then
      -- "embedded:bare" is Control Center without its own title line, see the README.
      isEmbedded, ownHeader = true, context == "embedded:bare"
      setActive(string.sub(context, 10))
    else
      setActive(context)
    end
  end
  currentView().onOpen(META[activeTab].view and activeTab)
  panel.setWantsSecondTicks(true)
  noctalia.state.set("hub_embedded_open", isEmbedded)
  render()
end

function onClose()
  isOpen = false
  noctalia.state.set("hub_embedded_open", false)
  hoveredRailId = nil
  panel.setWantsSecondTicks(false)
  currentView().onClose()
end

function update()
  if not isOpen then
    return
  end
  local view = currentView()
  if view.onTick then
    view.onTick()
  end
  render()
end

function onFrameTick()
  local view = currentView()
  if isOpen and view.onFrame and view.onFrame() then
    render()
  end
end

S.onChange(function()
  if isOpen then
    render()
  end
end)

function onConfigChanged()
  if isOpen then
    render()
  end
end
