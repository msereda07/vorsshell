--!nonstrict
-- VorsShell center pill bar widget for Noctalia v5.
--
-- Draws the light (a pixel stream from scripts/pill_wave.c) and, on top of it, the text lanes the
-- user laid out for whatever is going on. Priority: finished > notification, connection or something
-- new in use > an agent asks > agents work > lyrics > idle. While the pointer is on the pill it shows
-- more about the same thing. The microphone, the camera and a recording keep an icon in every text.
--
-- A click opens the tab of the part it hits (`S.ITEMS`): the calendar for the clock, Hardware for the
-- CPU. Elsewhere it answers a waiting agent, opens the latest notification, or opens VorsShell. A
-- right click opens the settings.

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
local finishState: { [string]: any }? = noctalia.state.get("agent_finish")
local pillEvent: { [string]: any }? = noctalia.state.get("pill_event")
local captures: { any } = noctalia.state.get("pill_capture") or {}
-- Slot for the lyrics feature: whoever owns lyrics sets `pill_lyrics` = { active, text }.
local lyricsState: { [string]: any }? = noctalia.state.get("pill_lyrics")
-- What the Settings tab shows for a moment, see lib/pill_view.luau.
local peek: { [string]: any }? = nil
local gamingState: { [string]: any } = noctalia.state.get("gaming_status") or { active = false }

local function isGamingActive(): boolean
  return type(gamingState) == "table" and gamingState.active == true
end

local swap = pillView.swapper()
local targetWidth: number = 0
local tickMs: number = 1000

-- The pointer has to stay for a moment, so crossing the pill on the way elsewhere does nothing.
local ENTER_MS, LEAVE_MS = 80, 150
local onPill, onMessage = false, false -- the message panel covers the pill it grew out of
local onMark: string? = nil -- the button of a recording or a share it is on
local onPart: string? = nil -- the part of the text it is on, if a click on that opens something
local onShelf = false -- on the shelf's part of the pill, which keeps the pointer to itself
local shelfDueMs: number? = nil -- when the pointer has been there long enough to open the shelf
local shelfQuietMs = 0 -- until then the pill moves under the pointer, so that does not count
local cardShown: string? = nil -- the mark that the list of what is in use was told about, "" for none
local pointerIn = false -- on any of them, as far as the hover text goes
local pointerSinceMs = 0
local hovered = false
local openedByHover = false -- the message panel, which then closes when the pointer leaves
local askedSeq: any, blockedSeq: any = nil, nil -- the message to open; the one another panel keeps in the pill
local heldSeq: any = nil -- the message that stays because of the pointer

-- The service ends a message and brings the next one. Ending it here first would show the clock in
-- between, so only a message the service forgot (it was restarted) ends here.
local LATE_MS = 2000

local function isFinishVisible(now: number): boolean
  return finishState ~= nil and type(finishState.message) == "string" and (tonumber(finishState.expiresAtMs) or 0) + LATE_MS > now
end

local function visibleEvent(now: number): { [string]: any }?
  if pillEvent ~= nil and (tonumber(pillEvent.expiresAtMs) or 0) + LATE_MS > now then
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
    local id = tostring(item.session or i) .. (if item.waiting then " waits" else "")
    current[id] = true
    if not knownSessions[event][id] then
      shownSince[event] = noctalia.nowMs()
    end
  end
  knownSessions[event] = current
end

-- Running and waiting agents are in one list, so they share its time.
local function textVisible(event: string, now: number): boolean
  local sec = S.get("seconds_" .. event)
  return sec == 0 or now - shownSince[if event == "waiting" then "working" else event] < sec * 1000
end

-- Agents that wait count only when no agent works.
local function activeEvent(): string
  return if liveState.waiting then "waiting" else "working"
end

-- What the text is about right now; see lib/pill_view.luau for the fields.
local function currentText(now: number): { [string]: any }
  if isFinishVisible(now) then
    local f = finishState :: any
    return {
      event = "finish", seq = f.seq, glyph = "circle-check", color = S.get("color_finish"), message = f.message,
      items = { f }, count = 1, duration = f.duration,
    }
  end
  local event = visibleEvent(now)
  if event ~= nil and event.kind == "capture" then
    local ctx = pillView.captureContext(event.items)
    ctx.seq = event.seq
    return ctx
  elseif event ~= nil then
    return {
      event = event.kind, seq = event.seq, glyph = event.glyph, color = event.color, message = event.message,
      title = event.title, body = event.body, app = event.app, long = event.long, up = event.up, items = {}, count = 0,
    }
  end
  local inCount, count = needsInputCount(), activeCount()
  if inCount > 0 and (hovered or textVisible("input", now)) then
    return { event = "input", glyph = "help-circle", color = S.get("color_input"), items = displayInputItems(), count = inCount }
  end
  local active = activeEvent()
  if count > 0 and (hovered or textVisible(active, now)) then
    return { event = active, glyph = S.EVENT[active].glyph, color = visualsState.lightColor or "primary", items = displayLiveItems(), count = count }
  end
  local idle = pillView.idleContext()
  idle.lyric = lyricsLine()
  return idle
end

-- Is the light on for something the user gave an animation?
local function lightOn(now: number): boolean
  local function on(event: string): boolean
    return S.get("anim_" .. event) ~= "none"
  end
  local event = visibleEvent(now)
  return (activeCount() > 0 and on(activeEvent()))
    or (needsInputCount() > 0 and on("input"))
    or (isFinishVisible(now) and on("finish"))
    or (event ~= nil and on(event.kind))
end

local function updateTooltip(count: number, inCount: number, finished: boolean)
  local rows = {}
  if isGamingActive() then
    table.insert(rows, { key = "Gaming Mode", value = "Active" })
  end
  if #captures > 0 then
    local used = pillView.captureContext(captures)
    table.insert(rows, { key = "In use", value = common.truncate(used.message .. (if used.app ~= "" then " · " .. used.app else ""), 40) })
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
    local lbl = common.agentsText(count, liveState.waiting)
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

  local today = pillView.today()
  if today.cost ~= "" then
    table.insert(rows, { key = "Today", value = today.cost .. " · " .. today.tokens })
  end

  table.insert(rows, { key = "Date", value = noctalia.formatTime("{:%A, %b %d}") })
  barWidget.setTooltip(rows)
end

-- Tells the service to keep the message that is under the pointer.
local function holdMessage(ctx: { [string]: any })
  local seq = if pointerIn and ctx.message ~= nil then ctx.seq else nil
  if seq ~= heldSeq then
    heldSeq = seq
    common.sendServiceCmd("hold_message", { on = seq ~= nil })
  end
end

local openMessage: (event: { [string]: any }, byHover: boolean) -> ()
local pointerMoved: () -> ()

-- The pill does not hear of the pointer while it is on a button of its own.
local function markPointer(key: string, entered: boolean)
  if entered then
    onMark = key
  elseif onMark == key then
    onMark = nil
  end
  pointerMoved()
end

local function partPointer(id: string, entered: boolean)
  if entered then
    onPart = id
  elseif onPart == id then
    onPart = nil
  end
  pointerMoved()
end

local function stopCapture(item: { [string]: any })
  common.sendServiceCmd("stop_capture", { kind = item.kind, app = item.app })
end

local function shelfPrefs(): { [string]: any }
  local prefs = noctalia.state.get("shelf_prefs")
  return if type(prefs) == "table" then prefs else {}
end

-- How many items are parked, as a part of the pill's text, when the shelf lives in the pill.
local function shelfPart(event: string): { [string]: any }?
  local prefs, items = shelfPrefs(), noctalia.state.get("shelf_items")
  local brief = event ~= "idle" and event ~= "working" and event ~= "waiting" and event ~= "input"
  if brief or type(items) ~= "table" or #items == 0 or prefs.showBadge == false or prefs.openOn == "off" or not common.shelfInPill(prefs) then
    return nil
  end
  return {
    count = #items,
    over = onShelf,
    onClick = function()
      shelfDueMs = nil
      common.sendServiceCmd("shelf_overlay_toggle", { output = barWidget.outputName() })
    end,
    onHover = function(entered)
      onShelf = tostring(entered) == "true"
      local now = noctalia.nowMs()
      shelfDueMs = if onShelf and prefs.openOn ~= "drag" and now >= shelfQuietMs then now + (tonumber(prefs.dwellMs) or 120) else nil
      pointerMoved()
    end,
  }
end

-- The list of what is in use, below the pill. Without the hover text the tooltip is there instead.
local function showCard(event: string)
  local on = #captures > 0 and (hovered or onMark ~= nil) and not onMessage and event ~= "notification" and S.get("hover")
  local card = if on then (onMark or "") else nil
  if card ~= cardShown then
    cardShown = card
    local here = barWidget.outputName()
    local shown = noctalia.state.get("capture_card")
    if on then
      noctalia.state.set("capture_card", { output = here, pointed = onMark })
    elseif shown ~= nil and shown.output == here then -- not that of the pill on another monitor
      noctalia.state.set("capture_card", nil)
    end
  end
end

-- ── The card of the player ───────────────────────────────────────────────────

-- The card (layer_player.luau) covers the pill and shows a copy of it. Another script draws that one, so
-- it gets numbers for the callbacks and sends them back.
local hereOutput = barWidget.outputName()
local playerOpen = noctalia.state.get("player_open") == hereOutput
local mirrorCalls: { any } = {}
local inMirror = false -- the pointer is on the copy
local lastPlayerMain: boolean? = nil
local lastWidthNow: number? = nil
local lastMirror: { [string]: any }? = nil

local function mirrorOf(node: any): any
  local copy = { type = node.type, props = {}, children = {} }
  for name, v in pairs(node.props) do
    if type(v) == "function" then
      table.insert(mirrorCalls, v)
      v = { act = #mirrorCalls }
    end
    copy.props[name] = v
  end
  for _, child in ipairs(node.children) do
    table.insert(copy.children, mirrorOf(child))
  end
  return copy
end

local function sameValue(a: any, b: any): boolean
  if a == b then
    return true
  elseif type(a) ~= "table" or type(b) ~= "table" then
    return false
  end
  for k, v in pairs(a) do
    if not sameValue(v, b[k]) then
      return false
    end
  end
  for k in pairs(b) do
    if a[k] == nil then
      return false
    end
  end
  return true
end

-- Tells the player's layer how wide the pill is right now, whether the pointer on it opens the card, and
-- while that is open what the pill looks like. Something urgent and what is in use keep the pill.
local function showPlayer(event: string, w: number, pill: any, lit: boolean)
  local here = hereOutput
  local calm = event == "idle" or event == "working" or event == "waiting"
  local on = pointerIn and not onShelf and onMark == nil and calm and #captures == 0
  if on ~= lastPlayerMain then
    lastPlayerMain = on
    noctalia.state.set("player_main", { output = here, on = on })
  end
  if w ~= lastWidthNow then
    lastWidthNow = w
    noctalia.state.set("pill_width_now", w)
  end
  if playerOpen then
    mirrorCalls = {}
    local tree = mirrorOf(pill)
    tree.props.border, tree.props.borderWidth = nil, nil -- the card has one
    -- Omit the wave pixelStream when idle so hovering the player never connects a duplicate socket.
    if not lit and #tree.children == 2 and tree.children[1].props.key == "wave" then
      table.remove(tree.children, 1)
      if tree.children[1] ~= nil then
        tree.children[1].props.translateY = 0
      end
    end
    local nextMirror = { output = here, w = w, tree = tree }
    if not sameValue(nextMirror, lastMirror) then
      lastMirror = nextMirror
      noctalia.state.set("pill_mirror", nextMirror)
    end
  end
end

local function renderPill()
  local now = noctalia.nowMs()
  local count = activeCount()
  local inCount = needsInputCount()
  local pillH = common.capsuleHeight()
  if pointerIn ~= hovered and now - pointerSinceMs >= (if pointerIn then ENTER_MS else LEAVE_MS) then
    hovered = pointerIn
  end
  local ctx = currentText(now)
  local peeking = pillView.peeking(peek, now)
  if peeking then
    ctx = pillView.applyPeek(ctx, peek :: any)
  end
  ctx.gaming = isGamingActive()
  ctx.captures = captures
  ctx.now = now
  ctx.actions, ctx.pointed = hovered or onMark ~= nil, onMark
  ctx.onMark, ctx.onStop, ctx.onPart = markPointer, stopCapture, partPointer
  ctx.shelf = shelfPart(ctx.event)
  if ctx.shelf == nil then
    onShelf, shelfDueMs = false, nil
  elseif shelfDueMs ~= nil and now >= shelfDueMs then
    shelfDueMs = nil
    common.sendServiceCmd("shelf_overlay_open", { output = barWidget.outputName(), trigger = "hover" })
  end

  -- Compact fallback on a vertical bar
  if barWidget.isVertical() then
    updateTooltip(count, inCount, ctx.event == "finish")
    local idle = ctx.event == "idle"
    local col = if idle then "on_surface" else ctx.color
    local used = if idle and #captures > 0 then pillView.captureContext(captures) else nil
    barWidget.render(ui.column({ align = "center", justify = "center", gap = 3, paddingV = 6 }, {
      ui.glyph({ name = if used ~= nil then used.glyph elseif idle then "clock" else ctx.glyph, size = 15, color = if used ~= nil then used.color else col }),
      ui.label({
        text = if ctx.event == "input" then ("?" .. tostring(inCount)) elseif ctx.event == "working" or ctx.event == "waiting" then tostring(count) else noctalia.formatTime("{:%H:%M}"),
        fontSize = 11,
        fontWeight = "semibold",
        color = col,
      }),
    }))
    return
  end

  -- The hover text says what the tooltip says.
  if S.get("hover") then
    barWidget.clearTooltip()
  else
    updateTooltip(count, inCount, ctx.event == "finish")
  end

  holdMessage(ctx)
  showCard(ctx.event)
  local showMore = hovered
  if not hovered then
    askedSeq, blockedSeq = nil, nil
    if openedByHover then
      openedByHover = false
      noctalia.state.set("pill_message_close", now)
    end
  elseif ctx.event == "notification" and ctx.long and S.get("hover") and S.get("hover_size") == "full" then
    -- The hover text is only for a message that cannot open.
    showMore = blockedSeq == ctx.seq
    if askedSeq ~= ctx.seq then
      openMessage(visibleEvent(now) :: any, true)
    end
  end
  local moving = swap.step(pillView.view(ctx, pillView.peekHover(showMore, peek, now)), now)
  if swap.target() ~= targetWidth then
    targetWidth = swap.target()
    noctalia.state.set("pill_width", targetWidth) -- the light draws its dots and bars for this width
  end
  local tick = if moving or pointerIn ~= hovered or shelfDueMs ~= nil then 16 elseif peeking or cardShown ~= nil then 100 else 1000 -- the list ticks at the same moment
  if tick ~= tickMs then
    tickMs = tick
    noctalia.setUpdateInterval(tick)
  end

  local w = swap.width()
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
  table.insert(layers, swap.content(w, pillH, #layers * pillH))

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
  local lit = lightOn(now)
  local capsuleBorder = tonumber(noctalia.getSetting("widget.vorsshell.capsule_border_width")) or 0
  if capsuleBorder <= 0 and not lit then
    pillProps.border = "outline_variant"
    pillProps.borderWidth = 1
  end

  local pill = ui.column(pillProps, layers)
  barWidget.render(pill)
  showPlayer(ctx.event, w, pill, lit)
end

-- ── Full message ─────────────────────────────────────────────────────────────

-- Opens the message panel, which the shell grows out of the pill to both sides and down. Only one
-- panel can be open, so while the user has one open the message stays a line in the pill.
openMessage = function(event, byHover)
  local now = noctalia.nowMs()
  if not byHover then
    -- With a pill on several monitors only the first instance to see the event acts on it.
    if (tonumber(noctalia.state.get("pill_message_claimed")) or 0) >= event.seq then
      return
    end
    noctalia.state.set("pill_message_claimed", event.seq)
  end
  -- A second toggle, from an arrival and the pointer at the same time, would close it again.
  if noctalia.state.get("pill_message_open") == true or now - (tonumber(noctalia.state.get("pill_message_opening")) or 0) < 1000 then
    return
  end
  noctalia.state.set("pill_message_opening", now)
  if byHover then
    askedSeq = event.seq
  end
  noctalia.runAsync({ "noctalia", "msg", "status" }, function(res)
    local status = if res.exitCode == 0 then noctalia.json.decode(res.stdout or "") else nil
    local free = type(status) == "table" and status.panelOpen == false
    if free and visibleEvent(noctalia.nowMs()) ~= nil and (hovered or not byHover) then
      openedByHover = byHover
      noctalia.togglePanel(common.PLUGIN_ID .. ":" .. common.messagePanel(event).id)
      return
    end
    noctalia.state.set("pill_message_opening", 0)
    if byHover and not free then
      blockedSeq = event.seq
      renderPill()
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

noctalia.state.watch("agent_finish", function(val)
  finishState = val
  renderPill()
end)

noctalia.state.watch("pill_event", function(val)
  pillEvent = val
  -- Before drawing: a pointer that is already here must not count as what opened it.
  if type(val) == "table" and val.full == true then
    openMessage(val, false)
  end
  renderPill()
end)

noctalia.state.watch("pill_capture", function(val)
  captures = if type(val) == "table" then val else {}
  -- The host does not say that the pointer left a button that is gone.
  local there = false
  for _, item in ipairs(captures) do
    there = there or onMark == "mark-" .. item.kind .. "-" .. item.app
  end
  if onMark ~= nil and not there then
    onMark = nil
    shelfQuietMs = noctalia.nowMs() + 1000
  end
  pointerMoved()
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

-- Panels are toggled from this widget so that they grow out of the pill (the floating one does not).
local function toggleControlCenter(tab: string)
  if noctalia.togglePanelWithContext ~= nil then
    noctalia.togglePanelWithContext("control-center", tab)
    return
  end
  -- Older shell: toggle Control Center from here so it still grows out of the pill, then switch
  -- its tab in place (`panel-open` on an open panel only changes its tab).
  local shown = noctalia.state.get("hub_embedded_open") == true
  noctalia.togglePanel("control-center")
  if not shown then
    noctalia.runAsync({ "noctalia", "msg", "panel-open", "control-center", tab })
  end
end

local function toggleHub()
  local how = common.openAs()
  if how == "tab" then
    toggleControlCenter(common.mountedExtraTabId() :: string)
  else
    noctalia.togglePanel(common.hubPanelId(how))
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

-- ── The shelf in the pill ────────────────────────────────────────────────────

-- The service asks for it. It opens in the smallest panel that fits, or closes when it is open.
local shelfReq = noctalia.state.get("pill_shelf_request")
local shelfOpeningMs = 0
local lastShelfSeq: number = if type(shelfReq) == "table" then (tonumber(shelfReq.seq) or 0) else 0
noctalia.state.watch("pill_shelf_request", function(req)
  local seq = if type(req) == "table" then (tonumber(req.seq) or 0) else 0
  if seq <= lastShelfSeq then
    return
  end
  lastShelfSeq = seq
  local here = barWidget.outputName()
  if req.output ~= "" and here ~= nil and req.output ~= here then
    return
  end
  -- Without a monitor only the first pill to see the request acts on it.
  if (tonumber(noctalia.state.get("pill_shelf_claimed")) or 0) >= seq or noctalia.state.get("pill_shelf_open") == true then
    return
  end
  noctalia.state.set("pill_shelf_claimed", seq)
  local function open()
    -- A second toggle, before the panel is there, would close it again.
    local now = noctalia.nowMs()
    if now - shelfOpeningMs < 1000 then
      return
    end
    shelfOpeningMs = now
    local size = common.shelfPanelNow()
    noctalia.state.set("pill_shelf_panel", size)
    noctalia.togglePanel(common.PLUGIN_ID .. ":" .. size.id)
  end
  if req.trigger ~= "hover" then
    open()
    return
  end
  -- The pointer alone must not close what the user has open.
  noctalia.runAsync({ "noctalia", "msg", "status" }, function(res)
    local status = if res.exitCode == 0 then noctalia.json.decode(res.stdout or "") else nil
    if type(status) == "table" and status.panelOpen == false and onShelf then
      open()
    end
  end, 2000)
end)
noctalia.state.set("pill_shelf_open", false)
noctalia.state.set("shelf_pointer", false)
noctalia.state.watch("shelf_items", function()
  renderPill()
end)
noctalia.state.watch("shelf_prefs", function()
  renderPill()
end)

function update()
  renderPill()
end

pointerMoved = function()
  -- The button of a mark keeps the hover text, but does not ask for it: the pill would grow, and the
  -- button would move away from under the pointer.
  local there = onPill or onMessage or onShelf or onPart ~= nil or inMirror
  if common.shelfInPill(shelfPrefs()) and noctalia.state.get("shelf_pointer") ~= (there or onMark ~= nil) then
    noctalia.state.set("shelf_pointer", there or onMark ~= nil) -- scripts/shelf-drag then stays out of the way
  end
  if pointerIn ~= (there or (onMark ~= nil and hovered)) then
    pointerIn = not pointerIn
    pointerSinceMs = noctalia.nowMs()
  end
  renderPill()
end

function onHover(entered)
  onPill = entered == true
  pointerMoved()
end

noctalia.state.watch("pill_message_pointer", function(val)
  onMessage = val == true
  pointerMoved()
end)

noctalia.state.set("pill_message_open", false)
noctalia.state.watch("pill_message_open", function(val)
  if val ~= true then
    openedByHover = false
  end
end)

function onConfigChanged()
  renderPill()
end

S.onChange(function()
  -- Show the text again, so a changed layout or time is visible right away.
  shownSince.working = noctalia.nowMs()
  shownSince.input = shownSince.working
  pillView.wakeSensors()
  renderPill()
end)

function onClick()
  local now = noctalia.nowMs()
  local finished = isFinishVisible(now)
  local inCount = needsInputCount()
  local event = if finished then nil else visibleEvent(now)

  if event ~= nil and event.kind == "notification" then
    common.sendServiceCmd("open_message")
    return
  elseif event ~= nil and event.sticky then
    common.sendServiceCmd("dismiss_event")
    return
  end

  if finished and (finishState :: any).sticky then
    common.sendServiceCmd("dismiss_finish")
  end
  local part = if onPart ~= nil then S.ITEMS[onPart] else nil
  if part ~= nil and part.cc ~= nil then
    toggleControlCenter(part.cc)
    return
  elseif part ~= nil then
    common.requestHubTab(part.tab)
    toggleHub()
    return
  elseif event ~= nil and event.kind == "connection" then
    toggleControlCenter(if string.find(tostring(event.id), "^bluetooth/") then "bluetooth" else "network")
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

-- The pointer and the clicks on the copy of the pill in the player's card.
noctalia.state.set("pill_mirror_act", nil)
noctalia.state.watch("pill_mirror_act", function(val)
  if type(val) ~= "table" or val.output ~= barWidget.outputName() then
    return
  elseif val.act == "click" then
    onClick()
  elseif val.act == "over" then
    inMirror = val.args[1] == true
    pointerMoved()
  elseif mirrorCalls[val.act] ~= nil then
    mirrorCalls[val.act](val.args[1], val.args[2])
  end
end)
noctalia.state.watch("player_open", function(val)
  playerOpen = val == hereOutput
  if not playerOpen then
    inMirror = false
    lastMirror = nil
  end
  pointerMoved()
end)

-- Boot
S.load()
trackSessions("working", displayLiveItems())
trackSessions("input", displayInputItems())
noctalia.setUpdateInterval(1000)
pillView.wakeSensors()
renderPill()
