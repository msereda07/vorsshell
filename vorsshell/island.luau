--!nonstrict
-- VorsShell Center Pill bar widget for Noctalia v5.
--
-- Features:
--   - Styled frosted blur matching Noctalia's system pill (no liquid glass chrome)
--   - Google-style glowing wave around the pill (plus 6 selectable animation variants)
--   - Per-agent colors & selectable outline segmentation/cuts (mono, splits,
--     mono_splits, splits_gradient, gradient, smooth_gradient)
--   - Configurable agent count display mode: full | number | none
--   - Needs-input highlight + customizable completion animation & inline message
--   - Notifications and connection changes expand the pill briefly
--   - Left click answers a waiting agent, opens the latest notification, or opens VorsShell directly inside Noctalia Control Center (or Hub)
--   - Right click opens VorsShell plugin settings directly

local common = require("./lib/common.luau")

local waveSocket: string = noctalia.state.get("wave_socket") or ""
local liveState: { [string]: any } = noctalia.state.get("agents_live") or { count = 0, effectiveCount = 0, items = {}, displayItems = {} }
local inputState: { [string]: any } = noctalia.state.get("agents_input") or { count = 0, effectiveCount = 0, items = {}, displayItems = {} }
local visualsState: { [string]: any } = noctalia.state.get("agent_visuals") or {
  colors = { "#4285F4" },
  needsInputColor = "#FF9F0A",
  finishColor = "#30D158",
}
local usageState: { [string]: any }? = noctalia.state.get("agents_usage")
local finishState: { [string]: any }? = noctalia.state.get("agent_finish")
local pillEvent: { [string]: any }? = noctalia.state.get("pill_event")
-- Slot for the lyrics feature: whoever owns lyrics sets `pill_lyrics` = { active, text }.
local lyricsState: { [string]: any }? = noctalia.state.get("pill_lyrics")
local gamingState: { [string]: any } = noctalia.state.get("gaming_status") or { active = false }

local function isGamingActive(): boolean
  return type(gamingState) == "table" and gamingState.active == true
end

local currentWidth: number = 112
local targetWidth: number = 112
local lastTickMs: number = noctalia.nowMs()
local animatingWidth: boolean = false

local function readCfg()
  local showClock = noctalia.getConfig("show_clock")
  if showClock == nil then
    showClock = true
  end
  local showProject = noctalia.getConfig("show_project")
  if showProject == nil then
    showProject = true
  end
  local agentDisplay = tostring(noctalia.getConfig("agent_display") or "full")
  if agentDisplay ~= "full" and agentDisplay ~= "number" and agentDisplay ~= "none" then
    agentDisplay = "full"
  end
  local clickAction = tostring(noctalia.getConfig("click_action") or "auto")
  local agentPopupEnabled = noctalia.getConfig("agent_popup_enabled") ~= false
  local idleW = common.clamp(tonumber(noctalia.getConfig("idle_width")) or 112, 44, 260)
  local activeW = common.clamp(tonumber(noctalia.getConfig("active_width")) or 236, 140, 420)
  local fmt = tostring(noctalia.getConfig("clock_format") or "")
  if fmt == "" then
    fmt = noctalia.timeFormat() or "{:%H:%M}"
  end
  return {
    showClock = showClock == true,
    clockFormat = fmt,
    agentDisplay = agentDisplay,
    showProject = showProject == true,
    clickAction = clickAction,
    agentPopupEnabled = agentPopupEnabled,
    idleWidth = idleW,
    activeWidth = activeW,
  }
end

local function capsuleHeight(): number
  local thickness = tonumber(noctalia.getSetting("bar.default.thickness")) or 38
  local ratio = tonumber(noctalia.getSetting("bar.default.capsule_thickness")) or 0.92
  return math.max(24, math.floor(thickness * ratio + 0.5))
end

local function isFinishVisible(now: number): boolean
  return finishState ~= nil and type(finishState.message) == "string" and (tonumber(finishState.expiresAtMs) or 0) > now
end

local function visibleEvent(now: number): { [string]: any }?
  if pillEvent ~= nil and (tonumber(pillEvent.expiresAtMs) or 0) > now then
    return pillEvent
  end
  return nil
end

local function lyricsLine(): string?
  if type(lyricsState) == "table" and lyricsState.active == true and type(lyricsState.text) == "string" and lyricsState.text ~= "" then
    return lyricsState.text
  end
  return nil
end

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

local function workingLabel(cfg: { [string]: any }, count: number): string
  if count == 1 and cfg.showProject then
    local first = displayLiveItems()[1]
    if first ~= nil then
      local proj = tostring(first.project or "")
      local who = tostring(first.who or "Agent")
      return common.truncate(if proj ~= "" then (who .. " · " .. proj) else (who .. " working"), 24)
    end
    return "1 working"
  end
  return tostring(count) .. " working"
end

local function inputLabel(inCount: number): string
  local first = displayInputItems()[1]
  if inCount == 1 and first ~= nil then
    local proj = tostring(first.project or first.who or "")
    if proj ~= "" then
      return common.truncate("Input · " .. proj, 24)
    end
  end
  return if inCount == 1 then "Needs input" else (tostring(inCount) .. " need input")
end

local function computeTargetWidth(cfg: { [string]: any }, count: number, inCount: number, finished: boolean, event: { [string]: any }?): number
  if finished then
    local msg = if finishState ~= nil then tostring(finishState.message or "") else ""
    return common.clamp(math.max(cfg.activeWidth, 78 + #msg * 7.6), cfg.activeWidth, 360)
  end

  if event ~= nil then
    if event.kind == "connection" then
      -- Room for the connected / disconnected icon on the right, and a short name never ellipsized.
      return common.clamp(92 + common.len(event.message) * 8.6, cfg.idleWidth, 360)
    end
    return common.clamp(56 + common.len(event.message) * 7.4, cfg.idleWidth, 360)
  end

  if cfg.agentDisplay == "none" and (count > 0 or inCount > 0) then
    return cfg.idleWidth + (if isGamingActive() then 20 else 0)
  end

  if inCount > 0 then
    if cfg.agentDisplay == "number" then
      local clockExtra = if cfg.showClock then 66 else 0
      return common.clamp(math.max(cfg.idleWidth + 24, 62 + clockExtra), cfg.idleWidth, 200)
    end
    local lbl = inputLabel(inCount)
    local clockExtra = if cfg.showClock then 62 else 0
    return common.clamp(math.max(cfg.activeWidth, 60 + #lbl * 7.6 + clockExtra), cfg.activeWidth, 340)
  end

  if count > 0 then
    if cfg.agentDisplay == "number" then
      local dotsW = math.min(4, count) * 9
      local clockExtra = if cfg.showClock then 66 else 0
      return common.clamp(math.max(cfg.idleWidth + 18, 48 + dotsW + clockExtra), cfg.idleWidth, 210)
    end
    local lbl = workingLabel(cfg, count)
    local dotsW = math.min(4, count) * 8
    local clockExtra = if cfg.showClock then 64 else 0
    return common.clamp(math.max(cfg.activeWidth, 54 + dotsW + #lbl * 7.6 + clockExtra), cfg.activeWidth, 350)
  end

  local lyric = lyricsLine()
  if lyric ~= nil then
    return common.clamp(42 + common.len(lyric) * 7.4, cfg.idleWidth, 360)
  end

  return cfg.idleWidth + (if isGamingActive() then 20 else 0)
end

local function updateTooltip(count: number, inCount: number, finished: boolean)
  local rows = {}
  if isGamingActive() then
    table.insert(rows, { key = "Gaming Mode", value = "Active" })
  end
  if finished and finishState ~= nil then
    table.insert(rows, { key = "Finished", value = tostring(finishState.message or "Done") })
  end
  if inCount > 0 then
    local first = displayInputItems()[1]
    local val = if first ~= nil then (tostring(first.who or "Agent") .. " · " .. tostring(first.project or first.title or "waiting")) else (tostring(inCount) .. " waiting")
    table.insert(rows, { key = "Needs input", value = common.truncate(val, 28) })
  end
  if count > 0 then
    local lbl = if count == 1 then "1 agent working" else (tostring(count) .. " agents working")
    if liveState.demo == true then
      lbl = lbl .. " (preview)"
    end
    table.insert(rows, { key = "Status", value = lbl })
    for i, item in ipairs(displayLiveItems()) do
      if i > 4 then
        break
      end
      local who = tostring(item.who or "Agent")
      local proj = tostring(item.project or item.title or "session")
      table.insert(rows, { key = who, value = common.truncate(proj, 28) })
    end
  elseif inCount == 0 then
    table.insert(rows, { key = "Agents", value = "Idle" })
  end

  if type(usageState) == "table" and type(usageState.cards) == "table" then
    local todayCost = 0.0
    local todayTok = 0
    for _, c in ipairs(usageState.cards) do
      if type(c.today) == "table" then
        todayCost += tonumber(c.today.cost) or 0
        todayTok += tonumber(c.today.tokens) or 0
      end
    end
    if todayTok > 0 or todayCost > 0 then
      table.insert(rows, {
        key = "Today",
        value = common.formatMoney(todayCost) .. " · " .. common.formatTokens(todayTok),
      })
    end
  end

  table.insert(rows, { key = "Date", value = noctalia.formatTime("{:%A, %b %d}") })
  barWidget.setTooltip(rows)
end

local function buildAgentDots(count: number)
  local cols = if type(visualsState.colors) == "table" and #visualsState.colors > 0 then visualsState.colors else { "#4285F4" }
  local nDots = math.min(4, math.max(1, count))
  local dots = {}
  for i = 1, nDots do
    local col = cols[((i - 1) % #cols) + 1] or "#4285F4"
    table.insert(dots, ui.box({
      key = "ag-dot-" .. tostring(i),
      width = 6,
      height = 6,
      radius = 3,
      fill = col,
    }))
  end
  return ui.row({ key = "ag-dots", align = "center", gap = 3 }, dots)
end

local function appendClockSuffix(children: { any }, cfg: { [string]: any }, useShadow: boolean)
  if not cfg.showClock then
    return
  end
  local clockStr = noctalia.formatTime("{:%H:%M}")
  table.insert(children, ui.label({
    key = "pill-sep",
    text = "·",
    fontSize = 12,
    color = if useShadow then "#FFFFFF99" else "on_surface_variant",
  }))
  table.insert(children, ui.label({
    key = "pill-clock",
    text = clockStr,
    fontSize = 13,
    fontWeight = "medium",
    color = if useShadow then "#FFFFFFCC" else "on_surface_variant",
    shadow = useShadow,
    maxLines = 1,
  }))
end

local function buildIdleOverlay(children: { any }, cfg: { [string]: any }, shadowed: boolean)
  if isGamingActive() then
    table.insert(children, ui.glyph({
      key = "idle-gaming",
      name = "device-gamepad-2",
      size = 14,
      color = "primary",
    }))
  end
  if cfg.showClock then
    table.insert(children, ui.label({
      key = "idle-clock",
      text = noctalia.formatTime(cfg.clockFormat),
      fontSize = 14,
      fontWeight = "medium",
      color = if shadowed then "#F8FAFC" else "on_surface",
      shadow = shadowed,
      maxLines = 1,
    }))
  else
    table.insert(children, ui.glyph({
      key = "idle-glyph",
      name = "sparkles",
      size = 14,
      color = if shadowed then "#F8FAFC" else "on_surface_variant",
    }))
    table.insert(children, ui.label({
      key = "idle-label",
      text = "Vors",
      fontSize = 13,
      fontWeight = "medium",
      color = if shadowed then "#F8FAFC" else "on_surface",
      shadow = shadowed,
      maxLines = 1,
    }))
  end
end

local function renderPill()
  local now = noctalia.nowMs()
  local cfg = readCfg()
  local count = activeCount()
  local inCount = needsInputCount()
  local finished = isFinishVisible(now)
  local event = if finished then nil else visibleEvent(now)
  local lyric = lyricsLine()
  local pillH = capsuleHeight()
  local finColor = tostring(visualsState.finishColor or "#30D158")
  local inColor = tostring(visualsState.needsInputColor or "#FF9F0A")
  local primaryAgentColor = if type(visualsState.colors) == "table" and visualsState.colors[1] then tostring(visualsState.colors[1]) else "#4285F4"

  -- Vertical side-bar compact fallback
  if barWidget.isVertical() then
    local glyph = if finished then "circle-check" elseif event ~= nil then event.glyph elseif inCount > 0 then "help-circle" elseif count > 0 then "sparkles" else "clock"
    local col = if finished then finColor elseif event ~= nil then event.color elseif inCount > 0 then inColor elseif count > 0 then primaryAgentColor else "on_surface"
    local txt = noctalia.formatTime("{:%H:%M}")
    if cfg.agentDisplay ~= "none" then
      if inCount > 0 then
        txt = "?" .. tostring(inCount)
      elseif count > 0 then
        txt = tostring(count)
      end
    end
    barWidget.render(ui.column({ align = "center", justify = "center", gap = 3, paddingV = 6 }, {
      ui.glyph({ name = glyph, size = 15, color = col }),
      ui.label({
        text = txt,
        fontSize = 11,
        fontWeight = "semibold",
        color = col,
      }),
    }))
    updateTooltip(count, inCount, finished)
    return
  end

  targetWidth = computeTargetWidth(cfg, count, inCount, finished, event)
  local diff = targetWidth - currentWidth
  if math.abs(diff) < 1.0 then
    currentWidth = targetWidth
    if animatingWidth then
      animatingWidth = false
      noctalia.setUpdateInterval(1000)
    end
  else
    local dt = common.clamp((now - lastTickMs) / 1000.0, 0.01, 0.1)
    local step = 1.0 - math.exp(-dt * 11.5)
    currentWidth = currentWidth + diff * step
    if not animatingWidth then
      animatingWidth = true
      noctalia.setUpdateInterval(24)
    end
  end
  lastTickMs = now

  local w = math.floor(currentWidth + 0.5)
  local r = pillH / 2
  local dark = noctalia.isDarkMode()

  local overlayChildren = {}

  if finished and finishState ~= nil then
    local textCol = if dark then "#FFFFFF" else "#052E16"
    table.insert(overlayChildren, ui.glyph({
      key = "done-icon",
      name = "circle-check",
      size = 15,
      color = finColor,
    }))
    table.insert(overlayChildren, ui.label({
      key = "done-msg",
      text = tostring(finishState.message or "Agent finished"),
      fontSize = 13,
      fontWeight = "semibold",
      color = textCol,
      shadow = dark,
      maxLines = 1,
      maxWidth = math.max(60, w - 42),
    }))
  elseif event ~= nil then
    -- Connection: device icon + name on the left, connected / disconnected icon on the right.
    local isConn = event.kind == "connection"
    table.insert(overlayChildren, ui.glyph({ key = "event-icon", name = event.glyph, size = 15, color = event.color }))
    table.insert(overlayChildren, ui.label({
      key = "event-msg",
      text = event.message,
      fontSize = 13,
      fontWeight = "semibold",
      color = if dark then "#FFFFFF" else "on_surface",
      shadow = dark,
      maxLines = 1,
      maxWidth = math.max(40, w - 49 - (if isConn then 27 else 0)),
    }))
    if isConn then
      table.insert(overlayChildren, ui.spacer({ key = "event-gap", flexGrow = 1 }))
      table.insert(overlayChildren, ui.glyph({
        key = "event-state",
        name = if event.up == false then "plug-connected-x" else "plug-connected",
        size = 15,
        color = if event.up == false then "error" else event.color,
      }))
    end
  elseif cfg.agentDisplay == "none" and (count > 0 or inCount > 0) then
    -- Light-only mode: keep compact clock pill while animations flow cleanly around it
    buildIdleOverlay(overlayChildren, cfg, dark)
  elseif inCount > 0 then
    local textCol = if dark then "#FFFBEB" else "#451A03"
    table.insert(overlayChildren, ui.glyph({
      key = "input-icon",
      name = "help-circle",
      size = 15,
      color = inColor,
    }))
    if cfg.agentDisplay == "number" then
      table.insert(overlayChildren, ui.label({
        key = "input-num",
        text = tostring(inCount),
        fontSize = 13,
        fontWeight = "bold",
        color = textCol,
        shadow = dark,
        maxLines = 1,
      }))
    else
      local reserveRight = if cfg.showClock then 56 else 26
      table.insert(overlayChildren, ui.label({
        key = "input-lbl",
        text = inputLabel(inCount),
        fontSize = 13,
        fontWeight = "semibold",
        color = textCol,
        shadow = dark,
        maxLines = 1,
        maxWidth = math.max(52, w - reserveRight - 28),
      }))
    end
    appendClockSuffix(overlayChildren, cfg, dark)
  elseif count > 0 then
    local textCol = if dark then "#F8FAFC" else (if count >= 3 then "#FFFFFF" else "#0F172A")
    local useShadow = dark or count >= 3

    table.insert(overlayChildren, buildAgentDots(count))

    if cfg.agentDisplay == "number" then
      table.insert(overlayChildren, ui.label({
        key = "live-num",
        text = tostring(count),
        fontSize = 13,
        fontWeight = "semibold",
        color = textCol,
        shadow = useShadow,
        maxLines = 1,
      }))
    else
      local statusText = workingLabel(cfg, count)
      local reserveRight = if cfg.showClock then 56 else 24
      table.insert(overlayChildren, ui.label({
        key = "live-label",
        text = common.truncate(statusText, 24),
        fontSize = 13,
        fontWeight = "semibold",
        color = textCol,
        shadow = useShadow,
        maxLines = 1,
        maxWidth = math.max(52, w - reserveRight - 26),
      }))
    end
    appendClockSuffix(overlayChildren, cfg, useShadow)
  elseif lyric ~= nil then
    table.insert(overlayChildren, ui.label({
      key = "lyric",
      text = lyric,
      fontSize = 13,
      fontWeight = "medium",
      color = "on_surface",
      maxLines = 1,
      maxWidth = math.max(60, w - 28),
    }))
  else
    buildIdleOverlay(overlayChildren, cfg, false)
  end

  local layers = {}
  if waveSocket ~= "" then
    table.insert(layers, ui.pixelStream({
      key = "wave",
      path = waveSocket,
      width = w,
      height = pillH,
      radius = r,
      fit = "stretch",
    }))
    table.insert(layers, ui.row({
      key = "overlay",
      width = w,
      height = pillH,
      translateY = -pillH,
      align = "center",
      justify = "center",
      paddingH = 14,
      gap = 6,
    }, overlayChildren))
  else
    table.insert(layers, ui.row({
      key = "overlay",
      width = w,
      height = pillH,
      align = "center",
      justify = "center",
      paddingH = 14,
      gap = 6,
    }, overlayChildren))
  end

  -- Replace the default pill border with the animated outline while active; when the bar
  -- capsule has no static border (`capsule_border_width = 0.0`), draw the idle border here
  -- so it vanishes cleanly the moment an agent outline takes over.
  local hasActiveOutline = (count > 0) or (inCount > 0) or finished or event ~= nil
  local barCapBorderW = tonumber(noctalia.getSetting("widget.vorsshell.capsule_border_width")) or 0
  local showIdleBorder = (not hasActiveOutline) and (barCapBorderW <= 0)

  local pillProps: { [string]: any } = {
    key = "pill",
    width = w,
    height = pillH,
    radius = r,
    gap = 0,
    clip = true,
  }
  if showIdleBorder then
    pillProps.border = "outline_variant"
    pillProps.borderWidth = 1
  end

  barWidget.render(ui.column(pillProps, layers))

  updateTooltip(count, inCount, finished)
end

-- ── Reactive watches & pointer callbacks ─────────────────────────────────────

noctalia.state.watch("wave_socket", function(val)
  if type(val) == "string" and val ~= "" then
    waveSocket = val
    renderPill()
  end
end)

noctalia.state.watch("agents_live", function(val)
  if type(val) == "table" then
    liveState = val
    renderPill()
  end
end)

noctalia.state.watch("agents_input", function(val)
  if type(val) == "table" then
    inputState = val
    renderPill()
  end
end)

noctalia.state.watch("agent_visuals", function(val)
  if type(val) == "table" then
    visualsState = val
    renderPill()
  end
end)

noctalia.state.watch("agents_usage", function(val)
  usageState = val
  updateTooltip(activeCount(), needsInputCount(), isFinishVisible(noctalia.nowMs()))
end)

noctalia.state.watch("agent_finish", function(val)
  finishState = val
  renderPill()
end)

noctalia.state.watch("pill_event", function(val)
  pillEvent = val
  renderPill()
end)

noctalia.state.watch("pill_lyrics", function(val)
  lyricsState = val
  renderPill()
end)

noctalia.state.watch("gaming_status", function(val)
  if type(val) == "table" then
    gamingState = val
    renderPill()
  end
end)

-- Control Center on our tab when it is mounted there, so every panel is one click away in its
-- sidebar; else the standalone hub. Toggled from this widget so it grows out of the pill.
local function toggleHub(clickAction: string)
  local extraId = common.mountedExtraTabId()
  if clickAction ~= "hub" and extraId ~= nil then
    if noctalia.togglePanelWithContext ~= nil then
      noctalia.togglePanelWithContext("control-center", extraId)
    else
      -- Older shell: toggle Control Center from here so it still grows out of the pill, then
      -- switch it to our tab in place (`panel-open` on an open panel only changes its tab).
      local shown = noctalia.state.get("hub_embedded_open") == true
      noctalia.togglePanel("control-center")
      if not shown then
        noctalia.runAsync({ "noctalia", "msg", "panel-open", "control-center", extraId })
      end
    end
  elseif clickAction == "control_center" then
    noctalia.togglePanel("control-center")
  else
    noctalia.togglePanel(common.PLUGIN_ID .. ":hub")
  end
end

-- `noctalia msg plugin msereda07/vorsshell:service all menu` (e.g. from a keybind) lands here so
-- the panel is still toggled by this widget and can morph out of the pill.
local menuReq = noctalia.state.get("pill_menu_request")
local lastMenuSeq: number = if type(menuReq) == "table" then (tonumber(menuReq.seq) or 0) else 0
noctalia.state.watch("pill_menu_request", function(val)
  if type(val) ~= "table" then
    return
  end
  local seq = tonumber(val.seq) or 0
  if seq <= lastMenuSeq then
    return
  end
  lastMenuSeq = seq
  -- With a pill on several monitors only the first instance to see the request acts on it.
  local claimed = tonumber(noctalia.state.get("pill_menu_claimed")) or 0
  if claimed >= seq then
    return
  end
  noctalia.state.set("pill_menu_claimed", seq)
  local target = tostring(val.target or "")
  if target == "hub" then
    toggleHub(readCfg().clickAction)
  else
    noctalia.togglePanel(common.PLUGIN_ID .. ":menu")
  end
end)

function update()
  renderPill()
end

function onConfigChanged()
  renderPill()
end

function onClick()
  local now = noctalia.nowMs()
  local cfg = readCfg()
  local finished = isFinishVisible(now)
  local inCount = needsInputCount()
  local event = if finished then nil else visibleEvent(now)

  if event ~= nil and event.kind == "notification" then
    noctalia.runAsync({ "noctalia", "msg", "notification-invoke-latest" })
    common.sendServiceCmd("dismiss_event")
    return
  end

  if inCount > 0 and not finished then
    local first = displayInputItems()[1]
    if inCount == 1 and first ~= nil and first.answerable ~= true then
      common.sendServiceCmd("agent_focus", { src = first.src, project = first.project })
      return
    end
  end

  local hasActivity = (activeCount() > 0) or (inCount > 0) or finished

  if cfg.agentPopupEnabled and hasActivity then
    -- Minimal Working Agents & Limits popup: only opens on click while an agent
    -- is working, waiting for input, or finished. Keep finish banner intact so
    -- the user can see the completed agent inside the popup.
    noctalia.togglePanel(common.PLUGIN_ID .. ":menu")
    return
  end

  if hasActivity then
    common.requestHubTab("agents")
  end
  toggleHub(cfg.clickAction)
end

function onRightClick()
  noctalia.openSettings()
end

-- Boot
local bootCfg = readCfg()
currentWidth = bootCfg.idleWidth
targetWidth = bootCfg.idleWidth
noctalia.setUpdateInterval(1000)
renderPill()
