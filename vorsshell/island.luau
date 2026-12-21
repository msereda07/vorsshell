--!nonstrict
-- VorsShell center pill bar widget for Noctalia v5.
--
-- Draws the light (a pixel stream from scripts/pill_wave.c) and, on top of it, the text lanes the
-- user laid out for whatever is going on. Priority: finished > notification or connection > an
-- agent asks > agents work > lyrics > idle.
--
-- A click answers a waiting agent, opens the latest notification, or opens VorsShell. A right
-- click opens the settings.

local common = require("./lib/common.luau")
local S = require("./lib/settings.luau")
local pillView = require("./lib/pill_view.luau")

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
-- What the Settings tab shows for a moment, see lib/pill_view.luau.
local peek: { [string]: any }? = nil
local gamingState: { [string]: any } = noctalia.state.get("gaming_status") or { active = false }

local function isGamingActive(): boolean
  return type(gamingState) == "table" and gamingState.active == true
end

local currentWidth: number = 112
local targetWidth: number = 0
local lastTickMs: number = noctalia.nowMs()
local tickMs: number = 1000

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

-- Text for running and waiting agents may be limited to the first seconds; the clock then starts
-- again when another agent joins.
local shownSince = { working = 0, input = 0 }
local knownSessions: { [string]: { [string]: boolean } } = { working = {}, input = {} }

local function trackSessions(event: string, items: { any })
  local current = {}
  for i, item in ipairs(items) do
    local id = tostring(item.session or i)
    current[id] = true
    if not knownSessions[event][id] then
      shownSince[event] = noctalia.nowMs()
    end
  end
  knownSessions[event] = current
end

local function textVisible(event: string, now: number): boolean
  local sec = S.get("seconds_" .. event)
  return sec == 0 or now - shownSince[event] < sec * 1000
end

-- What the text is about right now; see lib/pill_view.luau for the fields.
local function currentText(now: number): { [string]: any }
  if isFinishVisible(now) then
    local f = finishState :: any
    return {
      event = "finish", glyph = "circle-check", color = S.get("color_finish"), message = f.message,
      items = { f }, count = 1, duration = f.duration,
    }
  end
  local event = visibleEvent(now)
  if event ~= nil then
    return {
      event = event.kind, glyph = event.glyph, color = event.color, message = event.message,
      app = event.app, up = event.up, items = {}, count = 0,
    }
  end
  local inCount, count = needsInputCount(), activeCount()
  if inCount > 0 and textVisible("input", now) then
    return { event = "input", glyph = "help-circle", color = S.get("color_input"), items = displayInputItems(), count = inCount }
  end
  if count > 0 and textVisible("working", now) then
    return { event = "working", glyph = "sparkles", color = visualsState.lightColor or "primary", items = displayLiveItems(), count = count }
  end
  return pillView.idleContext()
end

-- Is the light on for something the user gave an animation?
local function lightOn(now: number): boolean
  local function on(event: string): boolean
    return S.get("anim_" .. event) ~= "none"
  end
  local event = visibleEvent(now)
  return (activeCount() > 0 and on("working"))
    or (needsInputCount() > 0 and on("input"))
    or (isFinishVisible(now) and on("finish"))
    or (event ~= nil and on(event.kind))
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

local function lyricLayout(lyric: string): (number, (number, number, number) -> { any })
  return common.clamp(42 + common.len(lyric) * 7.4, S.get("idle_width"), S.get("max_width")), function(w: number, h: number, above: number)
    return { ui.row({ key = "lane-center", width = w, height = h, translateY = -above, align = "center", justify = "center", paddingH = 14 }, {
      ui.label({ key = "lyric", text = lyric, fontSize = 13, fontWeight = "medium", color = "on_surface", maxLines = 1, maxWidth = math.max(60, w - 28) }),
    }) }
  end
end

local function renderPill()
  local now = noctalia.nowMs()
  local count = activeCount()
  local inCount = needsInputCount()
  local pillH = capsuleHeight()
  local ctx = currentText(now)
  local peeking = pillView.peeking(peek, now)
  if peeking then
    ctx = pillView.applyPeek(ctx, peek :: any)
  end
  ctx.gaming = isGamingActive()
  ctx.now = now
  updateTooltip(count, inCount, ctx.event == "finish")

  -- Compact fallback on a vertical bar
  if barWidget.isVertical() then
    local idle = ctx.event == "idle"
    local col = if idle then "on_surface" else ctx.color
    barWidget.render(ui.column({ align = "center", justify = "center", gap = 3, paddingV = 6 }, {
      ui.glyph({ name = if idle then "clock" else ctx.glyph, size = 15, color = col }),
      ui.label({
        text = if ctx.event == "input" then ("?" .. tostring(inCount)) elseif ctx.event == "working" then tostring(count) else noctalia.formatTime("{:%H:%M}"),
        fontSize = 11,
        fontWeight = "semibold",
        color = col,
      }),
    }))
    return
  end

  local lyric = if ctx.event == "idle" and not peeking then lyricsLine() else nil
  local wanted, build
  if lyric ~= nil then
    wanted, build = lyricLayout(lyric)
  else
    wanted, build = pillView.layout(ctx)
  end
  if wanted ~= targetWidth then
    targetWidth = wanted
    noctalia.state.set("pill_width", wanted) -- the light draws its dots and bars for this width
  end

  currentWidth = pillView.ease(currentWidth, targetWidth, now - lastTickMs)
  local tick = if currentWidth ~= targetWidth then 24 elseif peeking then 100 else 1000
  if tick ~= tickMs then
    tickMs = tick
    noctalia.setUpdateInterval(tick)
  end
  lastTickMs = now

  local w = math.floor(currentWidth + 0.5)
  local r = pillH / 2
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
  end
  for _, lane in ipairs(build(w, pillH, #layers * pillH)) do
    table.insert(layers, lane)
  end

  local pillProps: { [string]: any } = {
    key = "pill",
    width = w,
    height = pillH,
    radius = r,
    gap = 0,
    clip = true,
  }
  -- The bar capsule has no border of its own (`capsule_border_width = 0.0`), so the idle one is
  -- drawn here and goes away the moment the light takes over.
  local capsuleBorder = tonumber(noctalia.getSetting("widget.vorsshell.capsule_border_width")) or 0
  if capsuleBorder <= 0 and not lightOn(now) then
    pillProps.border = "outline_variant"
    pillProps.borderWidth = 1
  end

  barWidget.render(ui.column(pillProps, layers))
end

-- ── Full message ─────────────────────────────────────────────────────────────

-- Opens the message panel, which the shell grows out of the pill to both sides and down. Only one
-- panel can be open, so while the user has one open the message stays a line in the pill.
local function openMessage(event: { [string]: any })
  -- With a pill on several monitors only the first instance to see the event acts on it.
  if (tonumber(noctalia.state.get("pill_message_claimed")) or 0) >= event.seq then
    return
  end
  noctalia.state.set("pill_message_claimed", event.seq)
  noctalia.runAsync({ "noctalia", "msg", "status" }, function(res)
    local status = if res.exitCode == 0 then noctalia.json.decode(res.stdout or "") else nil
    if type(status) == "table" and status.panelOpen == false and visibleEvent(noctalia.nowMs()) ~= nil then
      noctalia.togglePanel(common.PLUGIN_ID .. ":" .. common.messagePanel(event).id)
    end
  end, 2000)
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
    trackSessions("working", displayLiveItems())
    renderPill()
  end
end)

noctalia.state.watch("agents_input", function(val)
  if type(val) == "table" then
    inputState = val
    trackSessions("input", displayInputItems())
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
  if type(val) == "table" and val.full == true then
    openMessage(val)
  end
end)

noctalia.state.watch("pill_lyrics", function(val)
  lyricsState = val
  renderPill()
end)

noctalia.state.watch("pill_peek", function(val)
  peek = val
  renderPill()
end)

noctalia.state.watch("gaming_status", function(val)
  if type(val) == "table" then
    gamingState = val
    renderPill()
  end
end)

-- Toggled from this widget so that the panel grows out of the pill (the floating one does not).
local function toggleHub()
  local how = common.openAs()
  if how ~= "tab" then
    noctalia.togglePanel(common.hubPanelId(how))
    return
  end
  local extraId = common.mountedExtraTabId()
  if noctalia.togglePanelWithContext ~= nil then
    noctalia.togglePanelWithContext("control-center", extraId)
    return
  end
  -- Older shell: toggle Control Center from here so it still grows out of the pill, then switch
  -- it to our tab in place (`panel-open` on an open panel only changes its tab).
  local shown = noctalia.state.get("hub_embedded_open") == true
  noctalia.togglePanel("control-center")
  if not shown then
    noctalia.runAsync({ "noctalia", "msg", "panel-open", "control-center", extraId })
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
    toggleHub()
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

S.onChange(function()
  -- Show the text again, so a changed layout or time is visible right away.
  shownSince.working = noctalia.nowMs()
  shownSince.input = shownSince.working
  renderPill()
end)

function onClick()
  local now = noctalia.nowMs()
  local finished = isFinishVisible(now)
  local inCount = needsInputCount()
  local event = if finished then nil else visibleEvent(now)

  if event ~= nil and event.kind == "notification" then
    noctalia.runAsync({ "noctalia", "msg", "notification-invoke-latest" })
    common.sendServiceCmd("dismiss_event")
    return
  elseif event ~= nil and event.sticky then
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

  if finished and (finishState :: any).sticky then
    common.sendServiceCmd("dismiss_finish")
  end
  local hasActivity = (activeCount() > 0) or (inCount > 0) or finished
  if S.get("agent_popup_enabled") and hasActivity then
    noctalia.togglePanel(common.PLUGIN_ID .. ":menu")
    return
  end
  if hasActivity then
    common.requestHubTab("agents")
  end
  toggleHub()
end

function onRightClick()
  common.requestHubTab("settings")
  toggleHub()
end

-- Boot
S.load()
currentWidth = S.get("idle_width")
trackSessions("working", displayLiveItems())
trackSessions("input", displayInputItems())
noctalia.setUpdateInterval(1000)
renderPill()
