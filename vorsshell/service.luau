--!nonstrict
-- VorsShell background service for Noctalia v5.
--
-- Responsibilities:
--   1. Fast AI agent liveness, needs-input, & completion tracking
--      (T3 Code + Claude + Codex + OpenCode + Copilot)
--   2. Full incremental usage, API cost & plan-limit aggregation
--   3. Managing the pill-wave companion stream (multi-animation, per-agent colors,
--      outline cut modes, needs-input & completion pulse)
--   4. Notification, connection & microphone/camera/recording effects on the pill, answering
--      agent questions from it
--   5. Fan control (sys-fanctl), Keep Awake (systemd-inhibit), Bluetooth-on-sleep,
--      and Shelf persistence and file conversion.

local common = require("./lib/common.luau")
local S = require("./lib/settings.luau")
local player = require("./lib/player.luau")

local pluginDir = noctalia.pluginDir() or "."
local dataDir = noctalia.pluginDataDir() or "/tmp/vorsshell"
local waveSockPath = dataDir .. "/pill-wave.sock"
local menuWaveSockPath = dataDir .. "/menu-wave.sock"
local hubWaveSockPath = dataDir .. "/hub-wave.sock"
local ccWaveSockPath = dataDir .. "/cc-wave.sock"
local waveStatePath = dataDir .. "/pill-state.txt"
local pillTool = pluginDir .. "/scripts/pill-tool"
local shelfPath = dataDir .. "/shelf.json"
local shelfStoreDir = dataDir .. "/shelf-store"
local shelfPrefsPath = dataDir .. "/shelf-prefs.json"
local shelfTombsPath = dataDir .. "/sync/tombstones.json"

-- ── Runtime state ────────────────────────────────────────────────────────────

local fastPollBusy = false
local fullPollBusy = false
local lastFullPollMs = 0
local lastFastPollMs = 0

local baselined = false
local agentsWereEnabled = true
local notifiedKeys: { [string]: boolean } = {}
local pulseSeq = 0
local eventSeq = noctalia.nowMs() -- not 0: the shared state remembers the last one across restarts

local demoWorkingCount: number? = nil
local demoWorkingFamilies: { string }? = nil
local demoWaiting = false -- the preview agents only wait
local demoInputItem: { [string]: any }? = nil
local previewAnimWork: string? = nil
local previewColorMode: string? = nil

local liveData: { [string]: any } = { count = 0, effectiveCount = 0, items = {}, updatedAt = 0, demo = false }
local inputData: { [string]: any } = { count = 0, effectiveCount = 0, items = {}, demo = false }
local usageData: { [string]: any }? = nil
local message: { [string]: any }? = nil -- the one-off message in the pill, see "Messages"
local lastPulse: { [string]: any }? = nil -- what the light shows until its fade-out is over
local pillEventsRunning = false
local captures: { any } = {} -- what `pill-tool events` sees in use: { kind, app, start }
local shownCaptures: { [string]: boolean } = {} -- the ones the pill already shows
local demoCaptures: { any }? = nil
local stopping: { [string]: boolean } = {} -- recordings and shares that were asked to end

local keepAwakeActive = false
local keepAwakeUntilMs = 0
local keepAwakeLabel = ""

local btTurnedOffByUs = false
local waveRunning = false

local fanProfile = "auto"
local fanManualOverrides: { [string]: number } = {}
local fanStatus: { [string]: any } = { available = false, profile = "auto", channels = {}, message = "Idle (BIOS Auto)" }
local fanCfgPath: string? = nil -- config file of the running sys-fanctl, see feedCommand
local gpuFanCfgPath: string? = nil -- the same for sys-gcc gpu-fans
local gamingCooling = false -- Gaming Mode chose the fan profile

local gamingActive = false
local gamingBusy = false
local gamingState: { [string]: any } = {}
local gamingCaps: { [string]: any } = {}
local gamingApplied: { string } = {}
local gamingWarnings: { string } = {}
local gamingError = ""
local gamingPython = "python3"

local shelfItems: { any } = {}
local shelfTombstones: { [string]: any } = {}
local shelfPrefs: { [string]: any } = {
  openOn = "hover", -- "drag": only for a file that is dragged there; "off": only by hand
  view = "list", -- see VIEWS in lib/shelf_view.luau
  inPill = true, -- at the top edge, be a part of the pill
  edge = "right",
  position = "center",
  stripLength = 200,
  stripThickness = 4,
  dwellMs = 120,
  showBadge = true,
  autoHide = true,
  clearOnClose = false,
}
local shelfOverlayOpen = false
local shelfOverlayOutput = ""
local shelfOverlayTrigger = "click"
local shelfKeepOpen = false
local shelfDragCfgPath: string? = nil -- config file of the running shelf-drag
local shelfRaise = 0
local pillShelfSeq = noctalia.nowMs() -- not 0: the shared state remembers the last one across restarts
local shelfSyncRunning = false
local shelfSyncRetryAtMs = 0
local shelfSyncStatus: { [string]: any } = {
  enabled = false,
  listening = false,
  error = "",
  deviceId = "",
  deviceName = "",
  fingerprint = "",
  port = 47850,
  discoveryPort = 47851,
  addresses = {},
  autoSync = true,
  syncFiles = true,
  maxFileMb = 25,
  connectedCount = 0,
  pairedCount = 0,
  paired = {},
  nearby = {},
  pendingPair = nil,
}
local shelfIdSeq = 0
local shelfJobs: { [string]: string } = {} -- item id -> format it is being converted to
local SHELF_MAX_ITEMS = 100 -- keep equal to MAX_ITEMS in scripts/shelf-sync
local SHELF_TOMB_TTL_MS = 7 * 24 * 3600 * 1000

-- The i-th preview agent: from the families the user asked for, else one of each.
local function demoAgent(i: number): { [string]: any }
  local fams = demoWorkingFamilies
  if type(fams) == "table" and #fams > 0 then
    local fam = fams[((i - 1) % #fams) + 1]
    for _, a in ipairs(common.DEMO_AGENTS) do
      if a.family == fam then
        return a
      end
    end
    return { family = fam, who = fam, project = "Preview", title = "Preview" }
  end
  return common.DEMO_AGENTS[((i - 1) % #common.DEMO_AGENTS) + 1]
end

-- ── Config helpers ───────────────────────────────────────────────────────────

local function splitCsv(s: any): { string }
  local out = {}
  if type(s) ~= "string" or s == "" then
    return out
  end
  for part in string.gmatch(s, "[^,]+") do
    local t = noctalia.string.trim(part)
    if t ~= "" then
      table.insert(out, t)
    end
  end
  return out
end

local function readCfg()
  return {
    agentsEnabled = S.get("agents_enabled"),
    trackT3Code = S.get("track_t3code"),
    fastPollMs = S.get("fast_poll_ms"),
    usagePollMs = S.get("usage_poll_minutes") * 60000,
    finishMinSec = S.get("finish_min_seconds"),
    notifyOnFinish = S.get("notify_on_finish"),
    colorAntigravity = S.get("color_antigravity"),
    colorClaude = S.get("color_claude"),
    colorCodex = S.get("color_codex"),
    colorOpencode = S.get("color_opencode"),
    colorCopilot = S.get("color_copilot"),
    colorDefault = S.get("color_default_agent"),
    colorNeedsInput = S.get("color_input"),
    notifPill = S.get("notif_pill_enabled"),
    notifIgnoreApps = splitCsv(S.get("notif_ignore_apps")),
    connPill = S.get("conn_pill_enabled"),
    connNetwork = S.get("conn_pill_network"),
    connBluetooth = S.get("conn_pill_bluetooth"),
    capturePill = S.get("capture_pill_enabled"),
    captureIgnoreApps = splitCsv(S.get("capture_ignore_apps")),
    extraClaudeHomes = splitCsv(S.get("extra_claude_homes")),
    extraCodexHomes = splitCsv(S.get("extra_codex_homes")),
    fanEnabled = S.get("fan_control_enabled"),
    fanProfileDefault = S.get("fan_profile"),
    fanCritCpu = S.get("fan_crit_cpu"),
    fanCritGpu = S.get("fan_crit_gpu"),
    fanPkexec = S.get("fan_pkexec_fallback"),
    btSleepOff = S.get("bluetooth_sleep_off"),
  }
end

-- How long a one-off message stays. 0 seconds means until it is clicked; a day is close enough.
local function messageSeconds(event: string): number
  local sec = S.get("seconds_" .. event)
  return if sec == 0 then 86400 else math.max(2, sec)
end

local function familyHex(cfg: { [string]: any }, family: any, who: any): string
  local f = string.lower(tostring(family or ""))
  local w = string.lower(tostring(who or ""))
  if f == "antigravity" or string.find(w, "antigravity", 1, true) or string.find(w, "gemini", 1, true) then
    return cfg.colorAntigravity
  elseif f == "claude" or string.find(w, "claude", 1, true) then
    return cfg.colorClaude
  elseif f == "codex" or string.find(w, "codex", 1, true) or string.find(w, "openai", 1, true) then
    return cfg.colorCodex
  elseif f == "opencode" or string.find(w, "opencode", 1, true) then
    return cfg.colorOpencode
  elseif f == "copilot" or string.find(w, "copilot", 1, true) then
    return cfg.colorCopilot
  end
  return cfg.colorDefault
end

local function collectActiveColors(cfg: { [string]: any }): { string }
  local cols = {}
  if demoWorkingCount ~= nil and demoWorkingCount > 0 then
    for i = 1, math.min(8, demoWorkingCount) do
      local agent = demoAgent(i)
      table.insert(cols, familyHex(cfg, agent.family, agent.who))
    end
  else
    for _, item in ipairs(liveData.items or {}) do
      if #cols >= math.min(8, liveData.count or 0) then
        break
      end
      table.insert(cols, familyHex(cfg, item.family or item.src, item.who))
    end
  end
  if #cols == 0 then
    table.insert(cols, cfg.colorDefault)
  end
  return cols
end

-- ── Wave companion sync ──────────────────────────────────────────────────────

-- One event's light: animation, strength and speed, as `pill_wave.c` reads them.
local function layerToken(event: string, anim: string?): string
  return string.format("%d:%.3f:%.3f", common.ANIM_INDEX[anim or S.get("anim_" .. event)], S.get("strength_" .. event) / 100, S.get("speed_" .. event))
end

local function writeWaveState()
  local cfg = readCfg()
  local effectiveCount = if demoWorkingCount ~= nil then demoWorkingCount else (liveData.count or 0)
  local effectiveInput = if demoInputItem ~= nil then 1 else (inputData.count or 0)
  local active = if liveData.waiting then "waiting" else "working"

  -- One pulse, for whatever message is shown. After it ended, 0 seconds lets the light fade out in
  -- the color it had.
  local pulse = { event = "finish", seconds = 0, colorKey = "color_finish" }
  if message ~= nil then
    pulse = { event = message.kind, seconds = message.seconds, colorKey = message.colorKey }
    lastPulse = pulse
  elseif lastPulse ~= nil then
    pulse = { event = lastPulse.event, seconds = 0, colorKey = lastPulse.colorKey }
  end
  local effColorMode = previewColorMode or S.get("color_mode")

  local colors = collectActiveColors(cfg)
  local light = S.PALETTES[S.get("color_source")] or colors
  local hexParts = {}
  for _, hx in ipairs(light) do
    table.insert(hexParts, common.stripHash(hx))
  end

  local line = string.format(
    "%d %d %d %.2f %.3f %.3f %d %s %s %s %d %s %s %d %s %d\n",
    effectiveCount,
    effectiveInput,
    pulseSeq,
    pulse.seconds,
    S.get("strength_" .. active) / 100,
    S.get("speed_" .. active),
    if noctalia.isDarkMode() then 1 else 0,
    layerToken(active, previewAnimWork),
    layerToken("input"),
    layerToken(pulse.event),
    common.COLOR_MODE_INDEX[effColorMode],
    common.stripHash(cfg.colorNeedsInput),
    common.stripHash(S.get(pulse.colorKey)),
    #hexParts,
    table.concat(hexParts, " "),
    tonumber(noctalia.state.get("pill_width")) or 0
  )

  local tmp = waveStatePath .. ".tmp"
  if noctalia.writeFile(tmp, line) then
    noctalia.renameFile(tmp, waveStatePath)
  else
    noctalia.writeFile(waveStatePath, line)
  end

  noctalia.state.set("agent_visuals", {
    colors = colors,
    needsInputColor = cfg.colorNeedsInput,
    finishColor = S.get("color_finish"),
    lightColor = light[1],
  })
end

local function ensureWaveCompanion()
  if waveRunning then
    return
  end
  waveRunning = true
  writeWaveState()
  noctalia.state.set("wave_socket", waveSockPath)
  noctalia.state.set("menu_wave_socket", menuWaveSockPath)
  noctalia.state.set("hub_wave_socket", hubWaveSockPath)
  noctalia.state.set("cc_wave_socket", ccWaveSockPath)
  local radiusScale = tonumber(noctalia.getSetting("shell.corner_radius_scale")) or 1.0
  local panelRadius = common.clamp(math.floor(12 * radiusScale + 0.5), 0, 32)
  local ccW, ccH = common.controlCenterSize()
  -- One outline per panel size: socket, width, height, corner radius.
  local surfaces = { { menuWaveSockPath, 360, 360 }, { hubWaveSockPath, 680, 580 }, { ccWaveSockPath, ccW, ccH } }
  for _, p in ipairs(common.MESSAGE_PANELS) do
    table.insert(surfaces, { dataDir .. "/" .. p.id .. "-wave.sock", common.MESSAGE_W, p.h })
  end
  for _, p in ipairs(common.SHELF_PANELS) do
    if p.glow == p.id then
      table.insert(surfaces, { dataDir .. "/" .. p.id .. "-wave.sock", common.MESSAGE_W, p.h })
    end
  end
  local cmd = string.format("python3 -I %q %q %q", pluginDir .. "/scripts/pill-wave.py", waveSockPath, waveStatePath)
  for _, sf in ipairs(surfaces) do
    cmd ..= string.format(" %q %d %d %d", sf[1], sf[2], sf[3], panelRadius)
  end
  noctalia.runStream(cmd, function(line)
    if line == "ready" then
      noctalia.state.set("wave_socket", waveSockPath)
      noctalia.state.set("menu_wave_socket", menuWaveSockPath)
      noctalia.state.set("hub_wave_socket", hubWaveSockPath)
      noctalia.state.set("cc_wave_socket", ccWaveSockPath)
      writeWaveState()
    end
  end)
end

-- ── Messages ─────────────────────────────────────────────────────────────────
-- A finished agent, a notification, a connection and something new in use take turns in the pill:
-- each stays its own time, but only `min_seconds` while another one waits. One that stays until it
-- is clicked steps aside for the others and comes back after them.

local MAX_WAITING = 5
local UPDATE_MS = 1000
local PLAYER_MS = 500 -- while something plays
local waiting: { any } = {} -- not shown yet, the oldest first
local kept: { any } = {} -- stepped aside, the newest last
local quietUntilMs = 0 -- a click leaves the pill empty for a moment, and a panel the time to close

local function push(list: { any }, msg: { [string]: any })
  table.insert(list, msg)
  if #list > MAX_WAITING then
    table.remove(list, 1)
  end
end

local pace = UPDATE_MS
local playing = false -- a player, here or on the phone
local function setPace()
  local ms = if #waiting > 0 or (message ~= nil and not message.sticky) then 200 elseif playing then PLAYER_MS else UPDATE_MS
  if ms ~= pace then
    pace = ms
    noctalia.setUpdateInterval(ms)
  end
end

local function publishMessage()
  local finish = if message ~= nil and message.kind == "finish" then message else nil
  local event = if finish == nil then message else nil
  -- The new one first, or the pill would start to show the clock in between.
  if finish ~= nil then
    noctalia.state.set("agent_finish", finish)
    noctalia.state.set("pill_event", nil)
  else
    noctalia.state.set("pill_event", event)
    noctalia.state.set("agent_finish", nil)
  end
  writeWaveState()
  setPace()
end

local function showMessage(msg: { [string]: any }?)
  message = msg
  if msg ~= nil then
    msg.startedAtMs = noctalia.nowMs()
    msg.expiresAtMs = msg.startedAtMs + msg.seconds * 1000
    msg.dueMs = nil
    -- Only the first time: one that comes back has been read, so the next need not wait for it.
    msg.turnUntilMs = msg.turnUntilMs or msg.startedAtMs + S.get("min_seconds") * 1000
    pulseSeq += 1
  end
  publishMessage()
end

-- Gives the next message its turn, if it is time.
local function nextMessage()
  local now = noctalia.nowMs()
  local cur = message
  if cur == nil then
    if now < quietUntilMs or #waiting + #kept == 0 then
      return
    end
  elseif now < cur.expiresAtMs then
    if #waiting == 0 or now < math.max(cur.turnUntilMs, cur.heldUntilMs or 0) then
      return
    elseif cur.sticky and (cur.id == nil or cur.id ~= waiting[1].id) then
      push(kept, cur)
    end
  end
  showMessage(table.remove(waiting, 1) or table.remove(kept))
end

-- Takes messages back before their time.
local function dropMessages(which: ({ [string]: any }) -> boolean)
  for _, list in ipairs({ waiting, kept }) do
    for i = #list, 1, -1 do
      if which(list[i]) then
        table.remove(list, i)
      end
    end
  end
  if message ~= nil and which(message) then
    message = nil
    nextMessage()
    if message == nil then
      publishMessage()
    end
  end
end

-- msg: kind (as in S.EVENTS), what the pill shows, and optionally colorKey; id (a newer message with
-- the same one replaces it); update (it does so at once, for progress); test (a preview, which
-- `clear_previews` ends) and now (a preview that does not wait for its turn).
local function addMessage(msg: { [string]: any })
  eventSeq += 1
  msg.seq = eventSeq
  msg.seconds = messageSeconds(msg.kind)
  msg.sticky = S.get("seconds_" .. msg.kind) == 0
  msg.colorKey = msg.colorKey or ("color_" .. msg.kind)
  msg.color = msg.color or S.get(msg.colorKey)
  local cur = message
  if msg.now then
    if cur ~= nil and not cur.test then
      if cur.sticky then
        push(kept, cur)
      else
        table.insert(waiting, 1, cur)
      end
    end
    message = nil
    dropMessages(function(m)
      return m.test == true
    end)
    showMessage(msg)
    return
  end
  if msg.id ~= nil then
    for _, list in ipairs({ waiting, kept }) do
      for i = #list, 1, -1 do
        if list[i].id == msg.id then
          table.remove(list, i)
        end
      end
    end
    if msg.update and cur ~= nil and cur.id == msg.id then
      showMessage(msg)
      return
    end
  end
  -- ponytail: when more wait, the oldest is not shown. Noctalia's own history still has it.
  push(waiting, msg)
  nextMessage()
  setPace()
end

local function dismissMessage()
  message = nil
  quietUntilMs = noctalia.nowMs() + 400
  publishMessage()
end

-- A message stays while the pointer is on the pill, and a moment longer, so there is time to read
-- it. At most a minute: a pill that is gone never says that the pointer left.
local function holdMessage(on: boolean)
  local now = noctalia.nowMs()
  local msg = message
  if msg == nil or now >= msg.expiresAtMs then
    return
  end
  msg.heldUntilMs = now + (if on then 60000 else 1500)
  if not msg.sticky then
    msg.dueMs = msg.dueMs or msg.expiresAtMs
    msg.expiresAtMs = math.max(msg.dueMs, msg.heldUntilMs)
    msg.seconds = (msg.expiresAtMs - msg.startedAtMs) / 1000 -- the light stays as long
    publishMessage()
  end
end

-- ── The player ───────────────────────────────────────────────────────────────

-- The layer that draws it is only there while there is something to draw, and a moment longer.
local playerLayer = false
local playerSeenMs = 0

local function feedPlayer()
  local now = noctalia.nowMs()
  playing = player.feed(now)
  setPace()
  if type(noctalia.layer) ~= "table" then
    return
  elseif noctalia.state.get("player") ~= nil then
    playerSeenMs = now
    if not playerLayer and (tonumber(noctalia.state.get("pill_width")) or 0) > 0 then
      playerLayer = true
      noctalia.layer.show("player")
    end
  elseif playerLayer and now - playerSeenMs > 2000 then
    playerLayer = false
    for _, id in ipairs({ "player", "player_left", "player_right" }) do
      noctalia.layer.hide(id)
    end
  end
end

-- ── A finished agent ─────────────────────────────────────────────────────────

local function triggerFinishPulse(info: { [string]: any })
  local cfg = readCfg()
  local who = tostring(info.who or "Agent")
  local proj = tostring(info.project or "")
  local title = tostring(info.title or "")
  local durStr = common.formatDuration(info.duration or 0)
  local subject = if proj ~= "" then proj elseif title ~= "" then title else who
  local shortMsg = string.format("%s finished · %s", common.truncate(subject, 20), durStr)
  if info.completed == false then
    shortMsg = string.format("%s stopped · %s", common.truncate(subject, 20), durStr)
  end

  addMessage({
    kind = "finish",
    key = tostring(info.key),
    who = who,
    project = proj,
    title = title,
    duration = tonumber(info.duration) or 0,
    tokens = tonumber(info.tokens) or 0,
    completed = info.completed ~= false,
    message = shortMsg,
    family = info.family,
    color = familyHex(cfg, info.family, who),
    test = info.test,
    now = info.now,
  })

  if cfg.notifyOnFinish then
    local body = who .. " · " .. (if proj ~= "" then proj else (if title ~= "" then title else "task")) .. " (" .. durStr .. ")"
    noctalia.notify(who .. " finished", body, {
      actions = { { id = "open", label = "View Agents" } },
      onAction = "onAgentNotifyAction",
      context = "agents",
    })
  end
end

function onAgentNotifyAction(actionId, _ctx)
  if actionId == "open" then
    common.openHub("agents")
  end
end

-- ── Notification & connection events ─────────────────────────────────────────

local CONN_GLYPHS = { wifi = "wifi", ethernet = "network", vpn = "shield-lock", bluetooth = "bluetooth" }

-- ponytail: Bluetooth device type guessed from its name; read `bluetoothctl info`'s Icon if it misses.
local BT_NAME_GLYPHS = {
  { "airpods", "device-airpods" },
  { "head", "headphones" }, -- headphones, headset
  { "buds", "headphones" },
  { "^wh%-", "headphones" },
  { "^wf%-", "headphones" },
  { "controller", "device-gamepad-2" },
  { "gamepad", "device-gamepad-2" },
  { "dualsense", "device-gamepad-2" },
  { "dualshock", "device-gamepad-2" },
  { "xbox", "device-gamepad-2" },
  { "mouse", "mouse" },
  { "mx master", "mouse" },
  { "keyboard", "keyboard" },
  { "keys", "keyboard" },
  { "speaker", "device-speaker" },
  { "soundbar", "device-speaker" },
  { "watch", "device-watch" },
  { "phone", "device-mobile" },
  { "pixel", "device-mobile" },
  { "galaxy", "device-mobile" },
}

local function connGlyph(kind: string, name: string): string?
  if kind == "bluetooth" then
    local lower = string.lower(name)
    for _, pair in ipairs(BT_NAME_GLYPHS) do
      if string.find(lower, pair[1]) then
        return pair[2]
      end
    end
  end
  return CONN_GLYPHS[kind]
end

local function isListed(apps: { string }, app: string): boolean
  for _, name in ipairs(apps) do
    if string.lower(name) == string.lower(app) then
      return true
    end
  end
  return false
end

-- The list of what is in use, where the pill asks for it.
local captureCardOpen = false
local function placeCaptureCard()
  local card, items = noctalia.state.get("capture_card"), noctalia.state.get("pill_capture")
  local open = type(card) == "table" and type(items) == "table" and #items > 0
  if type(noctalia.layer) ~= "table" or not (open or captureCardOpen) then
    return
  end
  if not open then
    captureCardOpen = false
    noctalia.layer.hide("captures")
    return
  end
  local apps, n = {}, 0
  for _, item in ipairs(items) do
    n += if apps[item.app] then 0 else 1
    apps[item.app] = true
  end
  -- ponytail: takes the pill to be in the middle of the bar, the host does not say where it is
  noctalia.layer.configure("captures", {
    anchors = { if noctalia.getSetting("bar.default.position") == "bottom" then "bottom" else "top" },
    margins = { top = 6, right = 0, bottom = 6, left = 0 },
    width = common.CAPTURE_W,
    height = 2 * common.CAPTURE_PAD + n * common.CAPTURE_TITLE_H + #items * common.CAPTURE_ROW_H,
    exclusiveZone = 0,
    output = if tostring(card.output or "") ~= "" then card.output else "focused",
  })
  if not captureCardOpen then
    captureCardOpen = true
    noctalia.layer.show("captures")
  end
end
noctalia.state.set("capture_card", nil)
noctalia.state.watch("capture_card", placeCaptureCard)
noctalia.state.watch("pill_capture", placeCaptureCard)

local function captureId(item: { [string]: any }): string
  return tostring(item.kind) .. "|" .. tostring(item.app)
end

-- One message per app. What it starts bit by bit, like its camera and then its microphone, goes into
-- the message that is there already. `new`: captureId -> true, the others of `items` are not new.
local function showCaptures(items: { any }, new: { [string]: boolean })
  local told = table.clone(new)
  for _, list in ipairs({ { message }, waiting, kept }) do
    for _, msg in ipairs(list) do
      for _, item in ipairs(if msg.kind == "capture" and not msg.test then msg.items else {}) do
        told[captureId(item)] = true
      end
    end
  end
  local done = {}
  for _, first in ipairs(items) do
    if new[captureId(first)] and not done[first.app] then
      done[first.app] = true
      local used = {}
      for _, item in ipairs(items) do
        if item.app == first.app and told[captureId(item)] then
          table.insert(used, item)
        end
      end
      addMessage({ kind = "capture", id = "capture/" .. first.app, update = true, items = used, colorKey = "color_" .. used[1].kind })
    end
  end
end

-- The pill keeps an icon for everything in use (state `pill_capture`). Something new also gets the
-- light and its text for a few seconds.
local function publishCaptures()
  local cfg = readCfg()
  local items, new, shown = {}, {}, {}
  for _, c in ipairs(S.CAPTURES) do
    for _, item in ipairs(if cfg.capturePill and S.get("capture_" .. c.id) then captures else {}) do
      if item.kind == c.id and not isListed(cfg.captureIgnoreApps, tostring(item.app)) then
        shown[captureId(item)] = true
        item.stopping = stopping[captureId(item)]
        table.insert(items, item)
        if not shownCaptures[captureId(item)] then
          new[captureId(item)] = true
        end
      end
    end
  end
  shownCaptures = shown
  noctalia.state.set("pill_capture", demoCaptures or items)
  showCaptures(items, new)
  -- What is over before its text is, or before its turn.
  dropMessages(function(msg)
    if msg.kind ~= "capture" or msg.test then
      return false
    end
    for _, item in ipairs(msg.items) do
      if not shown[captureId(item)] then
        return true
      end
    end
    return false
  end)
end

local function toolError(res: any): string
  local msg = noctalia.string.trim(tostring(res.stdout or ""))
  return if msg ~= "" then msg else "Something went wrong."
end

-- Ends a recording, or an app's screen share.
local function stopCapture(item: { [string]: any })
  local id = captureId(item)
  if demoCaptures ~= nil or stopping[id] then
    return
  end
  stopping[id] = true
  publishCaptures()
  noctalia.runAsync({ "python3", "-I", pillTool, "stop", tostring(item.app or "") }, function(res)
    stopping[id] = nil
    if res.exitCode == 0 then
      -- `pill-tool events` notices it too, but looks for recorders only every 2 seconds.
      for i = #captures, 1, -1 do
        if captureId(captures[i]) == id then
          table.remove(captures, i)
        end
      end
    else
      noctalia.notifyError("VorsShell", toolError(res))
    end
    publishCaptures()
  end, 20000)
end

-- `ev` is one line from `pill-tool events`. `test` and `now`: see addMessage.
local function handlePillEvent(ev: { [string]: any })
  local cfg = readCfg()
  if ev.t == "capture" then
    captures = if type(ev.items) == "table" then ev.items else {}
    publishCaptures()
    return
  end
  if ev.t == "notify" and cfg.notifPill then
    local app, title, body = tostring(ev.app or ""), tostring(ev.title or ""), tostring(ev.body or "")
    if isListed(cfg.notifIgnoreApps, app) then
      return
    end
    local long = body ~= "" or common.len(title) > 34
    local replaces = tonumber(ev.replaces) or 0
    addMessage({
      kind = "notification",
      id = if replaces > 0 then app .. "/" .. tostring(replaces) else nil,
      update = true,
      test = ev.test,
      now = ev.now,
      glyph = "bell",
      app = if app ~= "" then app else "Notification",
      title = title,
      body = body,
      message = common.truncate(if body ~= "" then (title .. ": " .. body) else title, 80),
      long = long, -- there is more to it than one line
      full = long and S.get("full_message"),
    })
  elseif ev.t == "conn" and cfg.connPill then
    local allowed = if ev.kind == "bluetooth" then cfg.connBluetooth else cfg.connNetwork
    local name = tostring(ev.name or "")
    local glyph = connGlyph(tostring(ev.kind), name)
    if not allowed or glyph == nil then
      return
    end
    addMessage({
      kind = "connection",
      id = tostring(ev.kind) .. "/" .. name,
      test = ev.test,
      now = ev.now,
      glyph = glyph,
      up = ev.up == true,
      message = common.truncate(name, 24),
    })
  end
end

-- A stream cannot be stopped from here, so turning the effects off only ignores its events.
local function ensurePillEvents()
  local cfg = readCfg()
  if pillEventsRunning or not (cfg.notifPill or cfg.connPill or cfg.capturePill) then
    return
  end
  pillEventsRunning = true
  noctalia.runStream(string.format("exec python3 -I %q events", pillTool), function(line)
    local ev = noctalia.json.decode(line)
    if type(ev) == "table" then
      handlePillEvent(ev)
    end
  end)
end

-- ── Agent Scanner ────────────────────────────────────────────────────────────

local function buildAgentArgv(fast: boolean): { string }
  local cfg = readCfg()
  local argv = {
    "python3",
    "-I",
    pluginDir .. "/scripts/agent-usage.py",
    "--prices",
    pluginDir .. "/resources/agent-prices.json",
  }
  if fast then
    table.insert(argv, "--fast")
  end
  if not cfg.trackT3Code then
    table.insert(argv, "--no-t3code")
  end
  for _, h in ipairs(cfg.extraClaudeHomes) do
    table.insert(argv, "--claude-home")
    table.insert(argv, h)
  end
  for _, h in ipairs(cfg.extraCodexHomes) do
    table.insert(argv, "--codex-home")
    table.insert(argv, h)
  end
  return argv
end

local function publishLiveAndInput(cfg: { [string]: any })
  local effCount = if demoWorkingCount ~= nil then demoWorkingCount else (liveData.count or 0)
  local displayItems = liveData.items or {}
  if demoWorkingCount ~= nil and demoWorkingCount > 0 then
    displayItems = {}
    for i = 1, demoWorkingCount do
      local agent = demoAgent(i)
      table.insert(displayItems, {
        session = "demo-" .. tostring(i),
        family = agent.family,
        who = agent.who,
        project = agent.project,
        title = agent.title,
        start = noctalia.nowMs() / 1000 - 60 * i,
        waiting = demoWaiting,
        waitingSince = noctalia.nowMs() / 1000 - 40 * i,
        color = familyHex(cfg, agent.family, agent.who),
      })
    end
  else
    for _, item in ipairs(displayItems) do
      item.color = familyHex(cfg, item.family or item.src, item.who)
    end
  end

  liveData.effectiveCount = effCount
  liveData.demo = demoWorkingCount ~= nil
  -- Working agents come first in the list.
  liveData.waiting = effCount > 0 and displayItems[1].waiting == true
  liveData.displayItems = displayItems
  noctalia.state.set("agents_live", liveData)

  local inItems = {}
  if demoInputItem ~= nil then
    table.insert(inItems, demoInputItem)
  else
    for _, item in ipairs(inputData.items or {}) do
      item.color = familyHex(cfg, item.family or item.src, item.who)
      table.insert(inItems, item)
    end
  end
  inputData.effectiveCount = #inItems
  inputData.demo = demoInputItem ~= nil
  inputData.displayItems = inItems
  noctalia.state.set("agents_input", inputData)
end

-- A full scan takes seconds, so fast ones that started later may answer first.
local pollSeq, appliedPoll = 0, 0

local function processAgentPayload(d: { [string]: any }, isFull: boolean, seq: number)
  if isFull then
    usageData = d
    noctalia.state.set("agents_usage", d)
  end
  if seq < appliedPoll then
    return
  end
  appliedPoll = seq
  local cfg = readCfg()
  local live = if type(d.live) == "table" then d.live else {}
  local needsIn = if type(d.needsInput) == "table" then d.needsInput else {}
  local finished = if type(d.finished) == "table" then d.finished else {}

  local liveChanged = (#live ~= #(liveData.items or {})) or (#needsIn ~= (inputData.count or 0))
  if not liveChanged then
    local prevItems = liveData.items or {}
    for i, item in ipairs(live) do
      local p = prevItems[i]
      if p == nil or p.session ~= item.session or p.project ~= item.project or p.family ~= item.family or p.waiting ~= item.waiting then
        liveChanged = true
        break
      end
    end
  end

  -- Agents that only wait for background work are listed, but count only when nobody works.
  local working = 0
  for _, item in ipairs(live) do
    working += if item.waiting then 0 else 1
  end
  liveData = {
    count = if working > 0 then working else #live,
    items = live,
    updatedAt = tonumber(d.generated) or (noctalia.nowMs() / 1000),
  }
  inputData = {
    count = #needsIn,
    items = needsIn,
    updatedAt = liveData.updatedAt,
  }
  publishLiveAndInput(cfg)

  -- Detect newly finished agent turns
  local newestTrigger: { [string]: any }? = nil
  for _, f in ipairs(finished) do
    local k = tostring(f.src or "") .. "|" .. tostring(f.session or "") .. "|" .. tostring(math.floor((tonumber(f["end"]) or 0) + 0.5))
    if not notifiedKeys[k] then
      notifiedKeys[k] = true
      local dur = tonumber(f.duration) or 0
      if baselined and f.completed ~= false and dur >= cfg.finishMinSec then
        if newestTrigger == nil or (tonumber(f["end"]) or 0) > (tonumber(newestTrigger["end"]) or 0) then
          newestTrigger = {
            key = k,
            who = f.who or "Agent",
            project = f.project or "",
            title = f.title or "",
            family = f.family or f.src,
            duration = dur,
            tokens = tonumber(f.tokens) or 0,
            completed = f.completed ~= false,
            ["end"] = tonumber(f["end"]) or 0,
          }
        end
      end
    end
  end
  baselined = true

  if newestTrigger ~= nil then
    triggerFinishPulse(newestTrigger)
  elseif liveChanged then
    writeWaveState()
  end

  if not isFull and (liveChanged or newestTrigger ~= nil) and not fullPollBusy then
    lastFullPollMs = 0
  end
end

local function pollAgentsFast()
  local cfg = readCfg()
  if not cfg.agentsEnabled or fastPollBusy then
    return
  end
  fastPollBusy = true
  lastFastPollMs = noctalia.nowMs()
  pollSeq += 1
  local seq = pollSeq
  noctalia.runAsync(buildAgentArgv(true), function(res)
    fastPollBusy = false
    if res.exitCode ~= 0 or not res.stdout or res.stdout == "" then
      return
    end
    local parsed = noctalia.json.decode(res.stdout)
    if type(parsed) == "table" then
      processAgentPayload(parsed, false, seq)
    end
  end, 8000)
end

local function pollAgentsFull()
  local cfg = readCfg()
  if not cfg.agentsEnabled or fullPollBusy then
    return
  end
  fullPollBusy = true
  lastFullPollMs = noctalia.nowMs()
  pollSeq += 1
  local seq = pollSeq
  noctalia.runAsync(buildAgentArgv(false), function(res)
    fullPollBusy = false
    if res.exitCode ~= 0 or not res.stdout or res.stdout == "" then
      return
    end
    local parsed = noctalia.json.decode(res.stdout)
    if type(parsed) == "table" then
      processAgentPayload(parsed, true, seq)
    end
  end, 20000)
end

local function answerAgent(session: string, requestId: string, text: string)
  if demoInputItem ~= nil and session == demoInputItem.session then
    demoInputItem = nil
    publishLiveAndInput(readCfg())
    writeWaveState()
    return
  end
  noctalia.state.set("agent_answer_state", { requestId = requestId, status = "sending" })
  noctalia.runAsync({ "python3", "-I", pillTool, "answer", session, requestId, text }, function(res)
    local ok = res.exitCode == 0
    noctalia.state.set("agent_answer_state", {
      requestId = requestId,
      status = if ok then "sent" else "error",
      error = if ok then nil else toolError(res),
    })
    pollAgentsFast()
  end, 55000)
end

local function focusAgent(src: string, project: string)
  noctalia.runAsync({ "python3", "-I", pillTool, "focus", src, project }, function(res)
    if res.exitCode ~= 0 then
      noctalia.notifyError("VorsShell", toolError(res))
    end
  end, 8000)
end

-- ── Keep Awake (systemd-inhibit) ─────────────────────────────────────────────

local function publishKeepAwake()
  noctalia.state.set("keep_awake", {
    active = keepAwakeActive,
    untilMs = keepAwakeUntilMs,
    label = keepAwakeLabel,
  })
end

-- Holds a sleep lock until stopped or until Noctalia is gone. Not a `runStream`: the host allows a
-- service 4 of them, and the light, pill events, shelf sync and the fans use those.
local function newInhibitor(why: string)
  local self = {}
  local group: number? = nil
  local turn = 0 -- a process that reports late, after stop(), must end too

  local function kill(pgid: number)
    noctalia.runAsync({ "kill", "--", "-" .. tostring(pgid) })
  end

  function self.stop()
    turn += 1
    self.active = false
    if group ~= nil then
      kill(group)
      group = nil
    end
  end

  function self.start()
    self.stop()
    self.active = true
    local mine = turn
    local cmd = "systemd-inhibit --what=idle:sleep --who=VorsShell --why='" .. why
      .. "' sh -c 'while kill -0 $0 2>/dev/null; do sleep 5; done' $PPID >/dev/null 2>&1 & echo $$"
    noctalia.runAsync({ "/bin/sh", "-c", cmd }, function(res)
      local pgid = tonumber(noctalia.string.trim(tostring(res.stdout or "")))
      if pgid == nil or pgid <= 1 then
        return
      elseif turn == mine then
        group = pgid
      else
        kill(pgid)
      end
    end, 5000)
  end

  return self
end

local keepAwake = newInhibitor("Keep awake")
local gamingAwake = newInhibitor("Gaming mode")

local function stopKeepAwake()
  keepAwake.stop()
  keepAwakeActive = false
  keepAwakeUntilMs = 0
  keepAwakeLabel = ""
  publishKeepAwake()
end

local function startKeepAwake(minutes: number?)
  local mins = tonumber(minutes) or 0
  keepAwake.start()
  if mins > 0 then -- update() ends it
    keepAwakeUntilMs = noctalia.nowMs() + math.floor(mins * 60) * 1000
    keepAwakeLabel = tostring(math.floor(mins)) .. "m"
  else
    keepAwakeUntilMs = 0
    keepAwakeLabel = "On"
  end
  keepAwakeActive = true
  publishKeepAwake()
end

-- ── Shelf persistence, hover overlay & TwinDesk-style P2P sync ───────────────

local function sendShelfSyncCtl(cmdObj: { [string]: any }, cb: ((any) -> ())?)
  local syncScript = pluginDir .. "/scripts/shelf-sync"
  local payload = noctalia.json.encode(cmdObj)
  if not payload then
    return
  end
  noctalia.runAsync({ "python3", "-I", syncScript, "ctl", dataDir, payload }, function(res)
    if cb ~= nil then
      local parsed = if res.stdout and res.stdout ~= "" then noctalia.json.decode(res.stdout) else nil
      cb(parsed)
    end
  end, 12000)
end

local function shelfAnchorsAndMargins(edge: string, position: string, isCard: boolean): ({ string }, { [string]: number })
  local e = if edge == "left" or edge == "right" or edge == "top" or edge == "bottom" then edge else "right"
  local p = if position == "start" or position == "end" then position else "center"
  local anchors = { e }
  local margins = { top = 0, right = 0, bottom = 0, left = 0 }
  local endOffset = if isCard then 56 else 72
  if e == "left" or e == "right" then
    if p == "start" then
      table.insert(anchors, "top")
      margins.top = endOffset
    elseif p == "end" then
      table.insert(anchors, "bottom")
      margins.bottom = endOffset
    end
  else
    if p == "start" then
      table.insert(anchors, "left")
      margins.left = endOffset
    elseif p == "end" then
      table.insert(anchors, "right")
      margins.right = endOffset
    end
  end
  return anchors, margins
end

local function publishShelfOverlay()
  noctalia.state.set("shelf_overlay", {
    open = shelfOverlayOpen,
    output = shelfOverlayOutput,
    trigger = shelfOverlayTrigger,
    keepOpen = shelfKeepOpen,
    openedAtMs = noctalia.nowMs(),
  })
end

local function stripLength(): number
  return common.clamp(tonumber(shelfPrefs.stripLength) or 200, 60, 600)
end

local function stopShelfDrag()
  if shelfDragCfgPath ~= nil then
    noctalia.removeFile(shelfDragCfgPath)
    shelfDragCfgPath = nil
  end
end

-- Keeps scripts/shelf-drag running, which notices files dragged to the shelf's place, and tells it
-- where that is: an invisible surface over the edge strip or the pill, and over the shelf once it is open.
local function updateShelfDrag()
  if shelfPrefs.openOn == "off" then
    stopShelfDrag()
    return
  end
  local cfg: { [string]: any }
  if common.shelfInPill(shelfPrefs) then
    local bar = (tonumber(noctalia.getSetting("bar.default.margin_edge")) or 0) + (tonumber(noctalia.getSetting("bar.default.thickness")) or 38)
    local pill = (tonumber(noctalia.state.get("pill_width")) or 0) + 16
    local w = math.max(common.MESSAGE_W, pill)
    -- ponytail: takes the pill to be in the middle of the screen, the host does not say where it is.
    -- A little further down than the bar, so that a fast drag from below is not missed.
    cfg = { w = w, h = bar + common.SHELF_PANELS[#common.SHELF_PANELS].h, anchor = { "top" }, margin = { 0, 0, 0, 0 }, zone = -1, sensor = { (w - pill) // 2, 0, pill, bar + 6 } }
  else
    local edge, pos = tostring(shelfPrefs.edge or "right"), tostring(shelfPrefs.position or "center")
    local anchor, m = shelfAnchorsAndMargins(edge, pos, true)
    local level = edge == "top" or edge == "bottom"
    local cardH = common.shelfCardHeight()
    local shift = if pos == "center" then 0 else 16 -- the strip starts further in than the card
    local len, thick = stripLength(), 12
    local along = math.max(if level then common.SHELF_CARD_W else cardH, len + shift)
    local across = if level then cardH else common.SHELF_CARD_W
    local from = if pos == "center" then (along - len) // 2 elseif pos == "end" then along - len - shift else shift
    local depth = if edge == "left" or edge == "top" then 0 else across - thick
    cfg = {
      w = if level then along else across,
      h = if level then across else along,
      anchor = anchor,
      margin = { m.top, m.right, m.bottom, m.left },
      zone = 0,
      sensor = if level then { from, depth, len, thick } else { depth, from, thick, len },
    }
  end
  cfg.hover = noctalia.state.get("shelf_pointer") == true
  cfg.raise = shelfRaise
  local json = noctalia.json.encode(cfg)
  if json == nil then
    return
  end
  if shelfDragCfgPath ~= nil then
    noctalia.writeFile(shelfDragCfgPath, json)
    return
  end
  local path = string.format("%s/shelfdrag-%d.json", dataDir, noctalia.nowMs())
  shelfDragCfgPath = path
  noctalia.writeFile(path, json)
  noctalia.runAsync({
    "/bin/sh",
    "-c",
    [[(python3 -I "$1" "$2" "$3" $PPID || noctalia msg plugin "$3:service" all shelf-drag failed) </dev/null >/dev/null 2>&1 &]],
    "sh",
    pluginDir .. "/scripts/shelf-drag",
    path,
    common.PLUGIN_ID,
  }, function() end, 5000)
end

local function configureShelfStripLayer()
  if type(noctalia.layer) ~= "table" then
    return
  end
  local badge = shelfPrefs.showBadge ~= false and #shelfItems > 0 and not shelfOverlayOpen
  -- With nothing to show or to point at, the edge belongs to the windows.
  if shelfPrefs.openOn == "off" or common.shelfInPill(shelfPrefs) or (shelfPrefs.openOn == "drag" and not badge) then
    noctalia.layer.hide("shelf_strip")
    if not common.shelfInPill(shelfPrefs) then
      noctalia.state.set("shelf_pointer", false) -- a strip that is gone cannot say so
    end
    updateShelfDrag()
    return
  end
  local edge = tostring(shelfPrefs.edge or "right")
  local pos = tostring(shelfPrefs.position or "center")
  local anchors, margins = shelfAnchorsAndMargins(edge, pos, false)
  local horiz = (edge == "top" or edge == "bottom")
  local w: number
  local h: number
  if badge then
    if horiz then
      w, h = 68, 28
    else
      w, h = 28, 68
    end
  else
    local len = stripLength()
    local thick = common.clamp(tonumber(shelfPrefs.stripThickness) or 4, 2, 12)
    if horiz then
      w, h = len, thick
    else
      w, h = thick, len
    end
  end
  noctalia.layer.configure("shelf_strip", {
    anchors = anchors,
    margins = margins,
    width = w,
    height = h,
    exclusiveZone = 0,
    keyboard = "none",
    output = "all",
  })
  noctalia.layer.show("shelf_strip")
  updateShelfDrag()
end

local function configureShelfCardLayer()
  if type(noctalia.layer) ~= "table" or not shelfOverlayOpen then
    return
  end
  local edge = tostring(shelfPrefs.edge or "right")
  local pos = tostring(shelfPrefs.position or "center")
  local anchors, margins = shelfAnchorsAndMargins(edge, pos, true)
  local h = common.shelfCardHeight()
  noctalia.layer.configure("shelf_card", {
    anchors = anchors,
    margins = margins,
    width = common.SHELF_CARD_W,
    height = h,
    exclusiveZone = 0,
    -- Taking the keyboard ends a drag, and on hover it would take it from the window being typed in.
    keyboard = if shelfOverlayTrigger == "click" then "on_demand" else "none",
    output = if shelfOverlayOutput ~= "" then shelfOverlayOutput else "focused",
  })
end

local function openShelfOverlay(outputName: string?, trigger: string?)
  if common.shelfInPill(shelfPrefs) then
    -- The bar widget has to open it, or it would not grow out of the pill.
    pillShelfSeq += 1
    noctalia.state.set("pill_shelf_request", { seq = pillShelfSeq, output = tostring(outputName or ""), trigger = tostring(trigger or "click") })
    return
  end
  if type(noctalia.layer) ~= "table" then
    return
  end
  shelfOverlayOutput = tostring(outputName or "")
  shelfOverlayTrigger = tostring(trigger or "click")
  shelfOverlayOpen = true
  configureShelfCardLayer()
  noctalia.layer.show("shelf_card")
  publishShelfOverlay()
  configureShelfStripLayer()
end

local function saveShelf(pushToSync: boolean?)
  local now = noctalia.nowMs()
  for id, t in pairs(shelfTombstones) do
    if type(t) ~= "table" or now - (tonumber(t.updatedAt) or 0) > SHELF_TOMB_TTL_MS then
      shelfTombstones[id] = nil
    end
  end
  for path, value in pairs({ [shelfPath] = shelfItems, [shelfTombsPath] = shelfTombstones }) do
    local encoded = noctalia.json.encode(value)
    if encoded ~= nil then
      noctalia.writeFile(path, encoded)
    end
  end
  noctalia.state.set("shelf_items", shelfItems)
  configureShelfStripLayer()
  if shelfOverlayOpen then
    configureShelfCardLayer()
  end
  if pushToSync ~= false and shelfSyncRunning and shelfSyncStatus.enabled == true then
    sendShelfSyncCtl({ cmd = "reload" })
  end
end

-- Replaces the list and deletes the private copies (shelf-store) nothing refers to any more.
-- `shelf-tool rm` refuses every path outside the store, so the user's own files are never touched.
local function setShelfItems(newItems: { any }, pushToSync: boolean?)
  local inUse = {}
  for _, item in ipairs(newItems) do
    inUse[tostring(item.value)] = true
  end
  local argv = { "python3", "-I", pluginDir .. "/scripts/shelf-tool", "rm", shelfStoreDir }
  local fixed = #argv
  for _, item in ipairs(shelfItems) do
    local v = tostring(item.value)
    if (item.kind == "file" or item.kind == "image") and not inUse[v] and string.sub(v, 1, #shelfStoreDir + 1) == shelfStoreDir .. "/" then
      table.insert(argv, v)
    end
  end
  shelfItems = newItems
  saveShelf(pushToSync)
  if #argv > fixed then
    noctalia.runAsync(argv)
  end
end

-- A change must outrank the version it replaces even when that came from a device with a fast clock.
local function nextVersion(item: { [string]: any }): number
  return math.max(noctalia.nowMs(), (tonumber(item.updatedAt) or 0) + 1)
end

local function removeShelfItems(shouldRemove: ({ [string]: any }) -> boolean)
  local kept = {}
  for _, item in ipairs(shelfItems) do
    if not shouldRemove(item) then
      table.insert(kept, item)
    elseif item.id then
      shelfTombstones[tostring(item.id)] = { updatedAt = nextVersion(item), originDevice = tostring(shelfSyncStatus.deviceId or "") }
    end
  end
  if #kept ~= #shelfItems then
    setShelfItems(kept, true)
  end
end

local function isUnpinned(item: { [string]: any }): boolean
  return not item.pinned
end

-- The daemon's merge may predate an edit it has not read yet: keep newer and unknown local items.
local function applyMergedShelf(items: { any }, tombs: { [string]: any })
  local mergedAt = {}
  for i, item in ipairs(items) do
    mergedAt[tostring(item.id)] = i
  end
  for id, t in pairs(shelfTombstones) do
    local other = tombs[id]
    if type(other) ~= "table" or (tonumber(other.updatedAt) or 0) < (tonumber(t.updatedAt) or 0) then
      tombs[id] = t
    end
  end
  local out = {}
  for _, item in ipairs(shelfItems) do
    local i = mergedAt[tostring(item.id)]
    if i == nil then
      if tombs[tostring(item.id)] == nil then
        table.insert(out, item)
      end
    elseif (tonumber(item.updatedAt) or 0) > (tonumber(items[i].updatedAt) or 0) then
      items[i] = item
    end
  end
  for _, item in ipairs(items) do
    local t = tombs[tostring(item.id)]
    if t == nil or (tonumber(t.updatedAt) or 0) < (tonumber(item.updatedAt) or 0) then
      table.insert(out, item)
    end
  end
  shelfTombstones = tombs
  setShelfItems(out, false)
end

local function closeShelfOverlay(manualClose: boolean?)
  local pillOpen = noctalia.state.get("pill_shelf_open") == true
  if not shelfOverlayOpen and not pillOpen then
    return
  end
  if pillOpen then
    noctalia.state.set("pill_shelf_close", noctalia.nowMs())
  end
  shelfOverlayOpen = false
  shelfKeepOpen = false
  if type(noctalia.layer) == "table" then
    noctalia.layer.hide("shelf_card")
  end
  if manualClose == true and shelfPrefs.clearOnClose == true then
    removeShelfItems(isUnpinned)
  end
  publishShelfOverlay()
  configureShelfStripLayer()
end

local function loadShelfPrefs()
  local raw = noctalia.readFile(shelfPrefsPath)
  if raw ~= nil and raw ~= "" then
    local decoded = noctalia.json.decode(raw)
    if type(decoded) == "table" then
      for k, v in pairs(decoded) do
        shelfPrefs[k] = v
      end
      if shelfPrefs.hoverEnabled == false then -- its name before `openOn`
        shelfPrefs.openOn = "off"
      end
      shelfPrefs.hoverEnabled = nil
    end
  end
  noctalia.state.set("shelf_prefs", shelfPrefs)
end

local function saveShelfPrefs()
  local encoded = noctalia.json.encode(shelfPrefs)
  if encoded ~= nil then
    noctalia.writeFile(shelfPrefsPath, encoded)
  end
  noctalia.state.set("shelf_prefs", shelfPrefs)
  if shelfOverlayOpen and common.shelfInPill(shelfPrefs) then
    closeShelfOverlay(false)
  end
  configureShelfStripLayer()
  if shelfOverlayOpen then
    configureShelfCardLayer()
  end
end

local function loadShelf()
  local raw = noctalia.readFile(shelfPath)
  if raw ~= nil and raw ~= "" then
    local decoded = noctalia.json.decode(raw)
    if type(decoded) == "table" then
      shelfItems = decoded
    end
  end
  local traw = noctalia.readFile(shelfTombsPath)
  if traw ~= nil and traw ~= "" then
    local tdec = noctalia.json.decode(traw)
    if type(tdec) == "table" then
      shelfTombstones = tdec
    end
  end
  noctalia.state.set("shelf_items", shelfItems)
end

local function nextShelfId(): string
  shelfIdSeq += 1
  local dev = tostring(shelfSyncStatus.deviceId or "local")
  return string.format("%s-%d-%d", dev, noctalia.nowMs(), shelfIdSeq)
end

local function shelfAdd(text: string?, kind: string?)
  if type(text) ~= "string" then
    return
  end
  local trimmed = noctalia.string.trim(text)
  if trimmed == "" then
    return
  end
  local k = kind
  if k == nil or k == "" then
    if string.sub(trimmed, 1, 7) == "http://" or string.sub(trimmed, 1, 8) == "https://" then
      k = "link"
    elseif (string.sub(trimmed, 1, 1) == "/" or string.sub(trimmed, 1, 2) == "~/") and noctalia.fileExists(trimmed) then
      trimmed = noctalia.expandPath(trimmed)
      local lower = string.lower(trimmed)
      if string.match(lower, "%.png$") or string.match(lower, "%.jpe?g$") or string.match(lower, "%.webp$") or string.match(lower, "%.gif$") then
        k = "image"
      else
        k = "file"
      end
    else
      k = "text"
    end
  end
  local label = trimmed
  local fileName: string? = nil
  if k == "file" or k == "image" then
    fileName = string.match(trimmed, "([^/]+)$") or trimmed
    label = fileName
  end
  local now = noctalia.nowMs()
  table.insert(shelfItems, 1, {
    id = nextShelfId(),
    kind = k,
    value = trimmed,
    label = common.truncate(label, 64),
    fileName = fileName,
    pinned = false,
    addedAt = now,
    updatedAt = now,
    originDevice = tostring(shelfSyncStatus.deviceId or ""),
    originName = tostring(shelfSyncStatus.deviceName or ""),
  })
  local excess = #shelfItems - SHELF_MAX_ITEMS
  if excess > 0 then
    local evict = {}
    for i = #shelfItems, 2, -1 do
      if excess > 0 and not shelfItems[i].pinned then
        evict[shelfItems[i]] = true
        excess -= 1
      end
    end
    removeShelfItems(function(item)
      return evict[item] == true
    end)
  end
  saveShelf(true)
end

-- Parks files; what lies in a temporary folder is copied first. `links`: web links to park too.
local function shelfAddFiles(paths: { any }, links: { any }?)
  local argv = { "python3", "-I", pluginDir .. "/scripts/shelf-tool", "import", shelfStoreDir }
  for _, p in ipairs(paths) do
    table.insert(argv, tostring(p))
  end
  noctalia.runAsync(argv, function(ir)
    local imported = if ir.exitCode == 0 and ir.stdout then noctalia.json.decode(ir.stdout) else nil
    local added, last = 0, ""
    for _, entry in ipairs(if type(imported) == "table" then imported else {}) do
      if type(entry) == "table" and entry.ok and type(entry.path) == "string" then
        shelfAdd(entry.path, nil)
        added += 1
        last = string.match(entry.path, "([^/]+)/*$") or entry.path
      end
    end
    for _, link in ipairs(links or {}) do
      shelfAdd(link, "link")
      added += 1
      last = link
    end
    if added > 0 and (shelfOverlayOpen or noctalia.state.get("pill_shelf_open") == true) then
      return -- it is there to see
    elseif added > 0 then
      noctalia.osd.show("pin", if added == 1 then ("Parked " .. common.truncate(last, 40)) else ("Parked " .. tostring(added) .. " items"))
    else
      noctalia.osd.show("pin", "Nothing to park", { inactive = true })
    end
  end, 30000)
end

-- What scripts/shelf-drag reports: "enter MONITOR", "leave", "drop <JSON list>" or "failed".
local function shelfDrag(payload: string)
  local what, rest = string.match(payload, "^(%a+)%s*(.*)$")
  if what == "enter" then
    noctalia.state.set("shelf_drag", { active = true })
    openShelfOverlay(rest, "drag")
  elseif what == "leave" then
    noctalia.state.set("shelf_drag", { active = false })
  elseif what == "drop" then
    noctalia.state.set("shelf_drag", { active = false, dropped = true })
    local files, links = {}, {}
    local list = noctalia.json.decode(rest)
    for _, v in ipairs(if type(list) == "table" then list else {}) do
      table.insert(if string.match(tostring(v), "^https?://") then links else files, v)
    end
    shelfAddFiles(files, links)
  elseif what == "failed" then
    stopShelfDrag()
    noctalia.state.set("shelf_drag", { active = false, failed = true })
  end
  if shelfOverlayOpen then
    configureShelfCardLayer() -- room for one more while the file is there
  end
end

local function shelfAddClipboard()
  local shelfTool = pluginDir .. "/scripts/shelf-tool"
  noctalia.runAsync({ "python3", "-I", shelfTool, "clip", shelfStoreDir }, function(res)
    if res.exitCode == 0 and res.stdout and res.stdout ~= "" then
      local d = noctalia.json.decode(res.stdout)
      if type(d) == "table" and not d.error then
        if d.kind == "files" and type(d.paths) == "table" and #d.paths > 0 then
          shelfAddFiles(d.paths)
          return
        elseif d.kind == "image" and type(d.path) == "string" and d.path ~= "" then
          shelfAdd(d.path, "image")
          noctalia.osd.show("photo", "Parked image to Shelf")
          return
        elseif d.kind == "text" and type(d.text) == "string" and noctalia.string.trim(d.text) ~= "" then
          shelfAdd(d.text, nil)
          noctalia.osd.show("pin", "Saved to Shelf")
          return
        end
      end
    end
    local clip = noctalia.clipboardText()
    if clip and noctalia.string.trim(clip) ~= "" then
      shelfAdd(clip, nil)
      noctalia.osd.show("pin", "Saved to Shelf")
    else
      noctalia.osd.show("clipboard", "Clipboard is empty", { inactive = true })
    end
  end, 8000)
end

local function shelfCopyItem(item: { [string]: any })
  local val = tostring(item.value or "")
  if val == "" then
    return
  end
  local shelfTool = pluginDir .. "/scripts/shelf-tool"
  if item.kind == "image" and noctalia.fileExists(val) then
    noctalia.runAsync({ "python3", "-I", shelfTool, "copy-image", val }, function(r)
      if r.exitCode == 0 then
        noctalia.osd.show("copy", "Copied image from Shelf")
      else
        noctalia.copyToClipboard(val, "text/plain")
        noctalia.osd.show("copy", "Copied path from Shelf")
      end
    end, 5000)
  elseif item.kind == "file" and noctalia.fileExists(val) then
    noctalia.runAsync({ "python3", "-I", shelfTool, "copy-uri", val }, function(r)
      if r.exitCode == 0 then
        noctalia.osd.show("copy", "Copied file from Shelf")
      else
        noctalia.copyToClipboard(val, "text/plain")
        noctalia.osd.show("copy", "Copied path from Shelf")
      end
    end, 5000)
  else
    noctalia.copyToClipboard(val, "text/plain")
    noctalia.osd.show("copy", "Copied from Shelf")
  end
end

local function setShelfJob(id: string, to: string?)
  shelfJobs[id] = to
  noctalia.state.set("shelf_jobs", shelfJobs)
end

-- In the background, because the host ends a command after 60 s. The answer comes through onIpc.
local function shelfConvert(item: { [string]: any }, to: string)
  local id = tostring(item.id)
  if shelfJobs[id] ~= nil or table.find(common.convertFormats(item), to) == nil then
    return
  end
  setShelfJob(id, to)
  noctalia.runAsync({
    "/bin/sh",
    "-c",
    [[(out=$(python3 -I "$1" convert "$2" "$3" "$4"); noctalia msg plugin "$5" all shelf-converted "$6 $out") </dev/null >/dev/null 2>&1 &]],
    "sh",
    pluginDir .. "/scripts/shelf-tool",
    shelfStoreDir,
    tostring(item.value),
    to,
    common.PLUGIN_ID .. ":service",
    id,
  }, function() end, 5000)
end

-- `payload`: the item's id and what `shelf-tool convert` printed (nothing when it was killed).
local function shelfConverted(payload: string)
  local id, json = string.match(payload, "^(%S+)%s*(.*)$")
  if id == nil then
    return
  end
  setShelfJob(id, nil)
  local res = if json ~= "" then noctalia.json.decode(json) else nil
  if type(res) == "table" and type(res.path) == "string" then
    shelfAdd(res.path, nil)
    noctalia.osd.show("transform", "Converted to " .. (string.match(res.path, "([^/]+)$") or res.path))
    return
  end
  local name = "File"
  for _, item in ipairs(shelfItems) do
    if tostring(item.id) == id then
      name = tostring(item.label)
    end
  end
  noctalia.notifyError("Shelf", name .. ": " .. (if type(res) == "table" and res.error then tostring(res.error) else "The converter stopped"))
end

function onShelfNotifyAction(actionId, _ctx)
  if actionId == "open_shelf" then
    common.openHub("shelf")
  end
end

local function ensureShelfSyncDaemon()
  if shelfSyncRunning then
    return
  end
  shelfSyncRunning = true
  local syncScript = pluginDir .. "/scripts/shelf-sync"
  local cmd = string.format("python3 -I %q daemon --data-dir %q; echo '{\"event\":\"exit\"}'", syncScript, dataDir)
  noctalia.runStream(cmd, function(line)
    if type(line) ~= "string" or line == "" then
      return
    end
    local msg = noctalia.json.decode(line)
    if type(msg) ~= "table" then
      return
    end
    local ev = tostring(msg.event or "")
    if ev == "exit" then
      shelfSyncRunning = false
      shelfSyncRetryAtMs = noctalia.nowMs() + 15000
      shelfSyncStatus.listening = false
      shelfSyncStatus.error = "Sync helper stopped, retrying"
      noctalia.state.set("shelf_sync", shelfSyncStatus)
    elseif ev == "status" and type(msg.status) == "table" then
      shelfSyncStatus = msg.status
      noctalia.state.set("shelf_sync", shelfSyncStatus)
    elseif ev == "pairing_pending" and type(msg.pending) == "table" then
      local pend = msg.pending
      shelfSyncStatus.pendingPair = pend
      noctalia.state.set("shelf_sync", shelfSyncStatus)
      local codeTxt = tostring(pend.codeFormatted or pend.code or "")
      local peerName = tostring(pend.peerName or "Device")
      noctalia.notify(
        "Shelf Pairing: " .. peerName,
        "Verify 6-digit code " .. codeTxt .. " matches on both devices, then confirm in Shelf.",
        {
          actions = { { id = "open_shelf", label = "Open Shelf" } },
          onAction = "onShelfNotifyAction",
          context = "shelf",
        }
      )
    elseif ev == "pairing_done" then
      if msg.ok == true then
        noctalia.osd.show("link", "Paired Shelf with " .. tostring(msg.peerName or "device"))
      else
        noctalia.notifyError("Shelf Pairing", tostring(msg.error or "Pairing failed"))
      end
    elseif ev == "items_merged" and type(msg.items) == "table" then
      applyMergedShelf(msg.items, if type(msg.tombstones) == "table" then msg.tombstones else {})
      noctalia.osd.show("box", "Shelf synced")
    end
  end)
end

-- ── Fan control helper bridge ────────────────────────────────────────────────

local FAN_PRESETS: { [string]: { { number } } } = {
  silent = { { 40, 28 }, { 60, 42 }, { 75, 65 }, { 85, 100 } },
  balanced = { { 35, 35 }, { 55, 52 }, { 72, 78 }, { 82, 100 } },
  performance = { { 30, 45 }, { 50, 68 }, { 68, 92 }, { 78, 100 } },
}
-- By GPU temperature, which runs higher than the CPU's under load.
local GPU_FAN_PRESETS: { [string]: { { number } } } = {
  silent = { { 50, 30 }, { 65, 40 }, { 78, 60 }, { 86, 100 } },
  balanced = { { 45, 30 }, { 60, 45 }, { 74, 70 }, { 84, 100 } },
  performance = { { 40, 40 }, { 55, 60 }, { 68, 80 }, { 78, 100 } },
  full = { { 0, 100 } },
}

local function publishFanStatus()
  noctalia.state.set("fan_status", fanStatus)
end

local function probeFanStatus(onDone: (() -> ())?)
  local cfg = readCfg()
  if not cfg.fanEnabled then
    fanStatus = { available = false, profile = "auto", channels = {}, message = "Disabled in plugin settings" }
    publishFanStatus()
    return
  end
  local py = [[
import glob, json, os
def rd(p):
  try: return open(p).read().strip()
  except OSError: return None
chans = []
for hw in sorted(glob.glob('/sys/class/hwmon/hwmon*')):
  name = rd(os.path.join(hw, 'name')) or os.path.basename(hw)
  for pwm in sorted(glob.glob(os.path.join(hw, 'pwm[0-9]*'))):
    base = os.path.basename(pwm)
    if not base[3:].isdigit(): continue
    idx = base[3:]
    val = rd(pwm)
    en = rd(pwm + '_enable')
    rpm = rd(os.path.join(hw, 'fan' + idx + '_input'))
    writable = os.access(pwm, os.W_OK)
    chans.append({
      'id': f'{name}:{idx}', 'hwmon': name, 'index': idx,
      'pwm': int(val) if val and val.isdigit() else 0,
      'pct': round((int(val) / 255.0) * 100) if val and val.isdigit() else 0,
      'enable': int(en) if en and en.isdigit() else 2,
      'rpm': int(rpm) if rpm and rpm.isdigit() else 0,
      'writable': writable,
    })
print(json.dumps({'available': len(chans) > 0, 'channels': chans}))
]]
  noctalia.runAsync({ "python3", "-I", "-c", py }, function(res)
    if res.exitCode == 0 and res.stdout then
      local parsed = noctalia.json.decode(res.stdout)
      if type(parsed) == "table" then
        fanStatus = {
          available = parsed.available == true,
          profile = fanProfile,
          channels = parsed.channels or {},
          manualOverrides = fanManualOverrides,
          message = if parsed.available then "" else "No hwmon PWM channels found",
        }
        publishFanStatus()
      end
    end
    if onDone ~= nil then
      onDone()
    end
  end, 4000)
end

-- Shell command that feeds a fan helper: the config file whenever it changed, else a heartbeat. It
-- ends when the file is removed or Noctalia is gone, and the helper then gives the fans back. A new
-- profile only rewrites the file, so nothing restarts and no password is asked again.
local function feedCommand(cfgPath: string): string
  return string.format(
    [[(f=%q; last=; while kill -0 $PPID && [ -e "$f" ]; do if read -r now < "$f" && [ "$now" != "$last" ]; then last=$now; printf '%%s\n' "$now"; else echo '{"cmd":"hb"}'; fi || exit; sleep 1; done) 2>/dev/null]],
    cfgPath
  )
end

local function stopFanHelper()
  if fanCfgPath ~= nil then
    noctalia.removeFile(fanCfgPath)
    fanCfgPath = nil
  end
end

local function stopGpuFans()
  if gpuFanCfgPath ~= nil then
    noctalia.removeFile(gpuFanCfgPath)
    gpuFanCfgPath = nil
  end
end

-- The GPU's fans follow the profile too, when the `gpu_fans` setting says so. NVML only lets root
-- set them, so starting the helper asks for the password. Returns whether they follow it now.
local GPU_FANS_REFUSED = "GPU fans: no permission, the driver keeps control. If no password prompt came up, turn on Settings > Privacy & Security > Polkit Agent."
local function updateGpuFans(): boolean
  local cfg = readCfg()
  local when = S.get("gpu_fans")
  local curve = GPU_FAN_PRESETS[fanProfile]
  local wanted = curve ~= nil
    and cfg.fanEnabled
    and (when == "always" or (when == "gaming" and gamingCooling))
    and noctalia.fileExists("/dev/nvidia0")
  if not wanted then
    stopGpuFans()
    return false
  end
  local payload = (noctalia.json.encode({ cmd = "config", curve = curve }) or "") .. "\n"
  if gpuFanCfgPath ~= nil then
    noctalia.writeFile(gpuFanCfgPath, payload)
    return true
  end
  local path = string.format("%s/gpufans-%d.json", dataDir, noctalia.nowMs())
  gpuFanCfgPath = path
  noctalia.writeFile(path, payload)
  -- In the background, without one of the 4 streams; a failure comes back through onIpc.
  local cmd = string.format(
    "(%s | %s python3 -I %q gpu-fans || noctalia msg plugin %s:service all gpu-fans-failed %q) </dev/null >/dev/null 2>&1 &",
    feedCommand(path),
    common.rootRunner() or "pkexec",
    pluginDir .. "/scripts/sys-gcc",
    common.PLUGIN_ID,
    path
  )
  noctalia.runAsync({ "/bin/sh", "-c", cmd }, function() end, 5000)
  return true
end

local function fanHelperEnded(message: string)
  stopFanHelper()
  fanProfile = "auto"
  fanManualOverrides = {}
  updateGpuFans()
  noctalia.notifyError("Fan control", message)
  probeFanStatus()
end

local function onFanLine(path: string, line: string)
  local msg = noctalia.json.decode(line)
  if type(msg) ~= "table" or fanCfgPath ~= path then
    return
  elseif msg.t == "exit" then
    fanHelperEnded("The fan helper stopped. The motherboard controls the fans again.")
  elseif msg.t == "status" and type(msg.chans) == "table" then
    local list = {}
    for _, ch in ipairs(msg.chans) do
      table.insert(list, {
        id = ch.id,
        hwmon = ch.chip or "",
        index = tostring(ch.pwmIdx or ""),
        pct = math.floor((tonumber(ch.pct) or 0) + 0.5),
        rpm = math.floor((tonumber(ch.rpm) or 0) + 0.5),
        state = ch.state or fanProfile,
        temp = ch.temp,
        writable = true,
      })
    end
    fanStatus = {
      available = #list > 0,
      profile = fanProfile,
      channels = list,
      manualOverrides = fanManualOverrides,
      failsafe = msg.failsafe == true,
      message = msg.error or "",
    }
    publishFanStatus()
  end
end

-- The host refuses a 5th stream, and one that is just ending still counts: try again for a while.
local function startFanStream(path: string, cmd: string, tries: number)
  if fanCfgPath ~= path then
    return
  end
  local ok = noctalia.runStream(cmd, function(line)
    onFanLine(path, line)
  end)
  if ok ~= false then
    return
  elseif tries <= 0 then
    fanHelperEnded("Noctalia did not start the fan helper.")
    return
  end
  noctalia.runAsync({ "sleep", "1" }, function()
    startFanStream(path, cmd, tries - 1)
  end, 5000)
end

local applyFanProfile
applyFanProfile = function(profile: string, keepManual: boolean?)
  local cfg = readCfg()
  if not cfg.fanEnabled then
    return
  end
  if not keepManual then
    fanManualOverrides = {}
  end
  fanProfile = profile
  updateGpuFans()

  local hasManual = false
  for _ in pairs(fanManualOverrides) do
    hasManual = true
    break
  end

  if profile == "auto" and not hasManual then
    stopFanHelper()
    fanStatus.profile = "auto"
    fanStatus.manualOverrides = {}
    publishFanStatus()
    probeFanStatus()
    return
  end

  if #(fanStatus.channels or {}) == 0 then
    -- Right after the start the fans are not known yet. The profile may have changed again by then.
    probeFanStatus(function()
      if #(fanStatus.channels or {}) > 0 then
        applyFanProfile(fanProfile, true)
      end
    end)
    return
  end

  local script = pluginDir .. "/scripts/sys-fanctl"
  local curve = FAN_PRESETS[profile]
  local mode = if profile == "full" then "manual" elseif profile == "auto" then "auto" else "curve"
  local pct = if profile == "full" then 100 else 50

  local chansCfg: { [string]: any } = {}
  for _, ch in ipairs(fanStatus.channels or {}) do
    if ch.id then
      local ov = fanManualOverrides[ch.id]
      if ov ~= nil then
        chansCfg[ch.id] = {
          mode = "manual",
          pct = common.clamp(math.floor(ov + 0.5), 25, 100),
          minPwm = 64,
          stoppable = false,
        }
      elseif mode ~= "auto" then
        chansCfg[ch.id] = {
          mode = mode,
          pct = pct,
          curve = curve or FAN_PRESETS.balanced,
          src = { "cpu" },
          minPwm = 77,
          stoppable = false,
        }
      end
    end
  end

  local payload = noctalia.json.encode({
    cmd = "config",
    chans = chansCfg,
    crit = { cpu = cfg.fanCritCpu, gpu = cfg.fanCritGpu },
  })
  if not payload then
    return
  end
  payload ..= "\n"
  fanStatus.profile = profile
  fanStatus.manualOverrides = fanManualOverrides
  publishFanStatus()
  if fanCfgPath ~= nil then
    noctalia.writeFile(fanCfgPath, payload)
    return
  end

  local needRoot = false
  for _, ch in ipairs(fanStatus.channels or {}) do
    if ch.writable == false then
      needRoot = true
      break
    end
  end

  local runner = string.format("python3 -I %q", script)
  if needRoot then
    local root = common.rootRunner()
    if not cfg.fanPkexec or root == nil then
      noctalia.notifyError("Fan control", "The fans need administrator rights, and asking for the password is off or not possible.")
      fanProfile = "auto"
      fanManualOverrides = {}
      fanStatus.profile = "auto"
      fanStatus.manualOverrides = {}
      publishFanStatus()
      return
    end
    runner = string.format("%s python3 -I %q", root, script)
  end

  local path = string.format("%s/fanctl-%d.json", dataDir, noctalia.nowMs())
  fanCfgPath = path
  noctalia.writeFile(path, payload)
  startFanStream(path, feedCommand(path) .. " | " .. runner .. "; echo '{\"t\":\"exit\"}'", 8)
end

-- ── Gaming Mode controller (scripts/sys-gaming + fan profile + keep-awake) ───

local function gamingPrefs(): { [string]: any }
  return {
    fanProfile = S.get("gaming_fan_profile"),
    docker = S.get("gaming_docker"),
    stopAnimations = S.get("gaming_stop_animations"),
    disableBlur = S.get("gaming_disable_blur"),
    dnd = S.get("gaming_dnd"),
    keepAwake = S.get("gaming_keep_awake"),
    hideDesktopWidgets = S.get("gaming_hide_widgets"),
    gpuRgbOff = S.get("gaming_gpu_rgb_off"),
    cpuGovernor = S.get("gaming_cpu_governor"),
    powerProfile = S.get("gaming_power_profile"),
    stopServices = S.get("gaming_stop_services"),
    closeApps = S.get("gaming_close_apps"),
    onEnableCmd = S.get("gaming_on_enable_cmd"),
    onDisableCmd = S.get("gaming_on_disable_cmd"),
  }
end

local function publishGamingStatus()
  noctalia.state.set("gaming_status", {
    active = gamingActive,
    busy = gamingBusy,
    applied = gamingApplied,
    warnings = gamingWarnings,
    error = gamingError,
    caps = gamingCaps,
    state = gamingState,
  })
end

local function gamingSummaryFromState(st: { [string]: any }): { string }
  if type(st) ~= "table" or st.active ~= true then
    return {}
  end
  local out = {}
  local svc = if type(st.service) == "table" then st.service else {}
  if type(svc.fanProfile) == "string" and svc.fanProfile ~= "" then
    table.insert(out, "Fans: " .. tostring(svc.fanSet or fanProfile))
  end
  if svc.gpuFans == true then
    table.insert(out, "GPU fans: " .. tostring(svc.fanSet or fanProfile))
  end
  if svc.keepAwake == true then
    table.insert(out, "Keep awake: on")
  end
  if type(svc.rgbMode) == "string" and svc.rgbMode ~= "" then
    table.insert(out, "GPU lighting: off")
  end
  local umb = if type(st.umbrielUnset) == "table" then st.umbrielUnset else {}
  local noc = if type(st.noctalia) == "table" then st.noctalia else {}
  if #umb > 0 or noc.shellAnimPrev == true then
    table.insert(out, "Animations / effects: reduced")
  end
  if noc.dndPrev == false then
    table.insert(out, "DND: on")
  end
  if noc.desktopWidgetsHidden == true then
    table.insert(out, "Desktop widgets: hidden")
  end
  local dk = if type(st.docker) == "table" then st.docker else {}
  if dk.mode == "containers" and type(dk.containers) == "table" and #dk.containers > 0 then
    table.insert(out, string.format("Docker: %d container%s stopped", #dk.containers, if #dk.containers == 1 then "" else "s"))
  elseif dk.mode == "service" and type(dk.units) == "table" and #dk.units > 0 then
    table.insert(out, "Docker service: stopped")
  end
  if type(st.powerProfile) == "table" and st.powerProfile.set then
    table.insert(out, "Power profile: " .. tostring(st.powerProfile.set))
  end
  if type(st.cpuGovernor) == "table" and st.cpuGovernor.set then
    table.insert(out, "CPU governor: " .. tostring(st.cpuGovernor.set))
  end
  local sv = if type(st.services) == "table" then st.services else {}
  local stoppedUnits = {}
  for _, u in ipairs(sv.user or {}) do
    table.insert(stoppedUnits, tostring(u))
  end
  for _, u in ipairs(sv.system or {}) do
    table.insert(stoppedUnits, tostring(u))
  end
  if #stoppedUnits > 0 then
    table.insert(out, "Services stopped: " .. table.concat(stoppedUnits, ", "))
  end
  return out
end

local function runGamingHelper(args: { string }, cb: (any, number) -> ())
  local argv = { "python3", "-I", pluginDir .. "/scripts/sys-gaming", "--python", gamingPython }
  for _, a in ipairs(args) do
    table.insert(argv, a)
  end
  noctalia.runAsync(argv, function(res)
    local parsed = nil
    if type(res.stdout) == "string" and res.stdout ~= "" then
      local lastLine = ""
      for ln in string.gmatch(res.stdout, "[^\r\n]+") do
        lastLine = ln
      end
      parsed = noctalia.json.decode(lastLine)
    end
    cb(parsed, tonumber(res.exitCode) or 1)
  end, 120000)
end

local function rollbackServiceGaming(snap: { [string]: any }?): { string }
  local restored = {}
  if type(snap) ~= "table" then
    return restored
  end
  gamingAwake.stop()
  if snap.keepAwake == true then
    table.insert(restored, "Keep awake: off")
  end
  gamingCooling = false
  if type(snap.fanProfile) == "string" and snap.fanProfile ~= "" then
    applyFanProfile(snap.fanProfile, false)
    table.insert(restored, "Fans: " .. snap.fanProfile)
  else
    updateGpuFans()
  end
  if type(snap.rgbMode) == "string" and snap.rgbMode ~= "" then
    local sysGcc = pluginDir .. "/scripts/sys-gcc"
    noctalia.runAsync({ "python3", "-I", sysGcc, "rgb-set", snap.rgbMode, "0A84FF", "80", "50" }, function() end, 15000)
    table.insert(restored, "GPU lighting: " .. snap.rgbMode)
  end
  return restored
end

-- `boot`: Gaming Mode may still be on from before a shell restart; take its fan profile again.
local function refreshGamingStatus(boot: boolean?)
  runGamingHelper({ "status" }, function(j, _code)
    if type(j) ~= "table" or j.ok ~= true then
      return
    end
    gamingActive = j.active == true
    gamingState = if type(j.state) == "table" then j.state else {}
    if type(j.restored) == "table" then
      -- the helper found a backup from before a reboot and undid it
      local restored = rollbackServiceGaming(j.service)
      for _, r in ipairs(j.restored) do
        table.insert(restored, tostring(r))
      end
      if #restored > 0 then
        noctalia.notify("Gaming Mode restored after reboot", table.concat(restored, "\n"))
      end
    end
    gamingCaps = if type(j.caps) == "table" then j.caps else {}
    if gamingActive then
      if #gamingApplied == 0 then
        gamingApplied = gamingSummaryFromState(gamingState)
      end
      local svc = if type(gamingState.service) == "table" then gamingState.service else {}
      if boot and type(svc.fanSet) == "string" and svc.fanSet ~= "" then
        gamingCooling = true
        applyFanProfile(svc.fanSet, false)
      end
      if svc.keepAwake == true and not gamingAwake.active then
        gamingAwake.start()
      end
    else
      gamingApplied = {}
      gamingAwake.stop()
    end
    publishGamingStatus()
  end)
end

local function gamingEnter()
  if gamingBusy or gamingActive then
    return
  end
  local cfg = readCfg()
  local eff = gamingPrefs()

  gamingBusy = true
  gamingError = ""
  gamingWarnings = {}
  publishGamingStatus()

  local svcSnap: { [string]: any } = {}
  local svcApplied: { string } = {}
  local svcWarnings: { string } = {}

  -- 1. Cooling / fan profile
  if type(eff.fanProfile) == "string" and eff.fanProfile ~= "" and eff.fanProfile ~= "unchanged" then
    if not cfg.fanEnabled then
      table.insert(svcWarnings, "Fans: fan control is disabled in settings")
    else
      gamingCooling = true
      svcSnap.fanSet = eff.fanProfile
      if fanProfile ~= eff.fanProfile then
        svcSnap.fanProfile = fanProfile
        applyFanProfile(eff.fanProfile, false)
        table.insert(svcApplied, "Fans: " .. eff.fanProfile)
      else
        table.insert(svcApplied, "Fans: already " .. eff.fanProfile)
      end
      if updateGpuFans() then
        svcSnap.gpuFans = true
        table.insert(svcApplied, "GPU fans: " .. eff.fanProfile)
      end
    end
  end

  -- 2. Keep awake (dedicated systemd-inhibit process)
  if eff.keepAwake == true then
    if noctalia.commandExists("systemd-inhibit") then
      gamingAwake.start()
      svcSnap.keepAwake = true
      table.insert(svcApplied, "Keep awake: on")
    else
      table.insert(svcWarnings, "Keep awake: systemd-inhibit not found")
    end
  end

  local function runHelperEnter()
    local plan = {
      docker = tostring(eff.docker or "off"),
      stopAnimations = eff.stopAnimations == true,
      disableBlur = eff.disableBlur == true,
      dnd = eff.dnd == true,
      hideDesktopWidgets = eff.hideDesktopWidgets == true,
      powerProfile = if tostring(eff.powerProfile or "") == "unchanged" then "" else tostring(eff.powerProfile or ""),
      cpuGovernor = if tostring(eff.cpuGovernor or "") == "unchanged" then "" else tostring(eff.cpuGovernor or ""),
      stopServices = tostring(eff.stopServices or ""),
      closeApps = tostring(eff.closeApps or ""),
      onEnableCmd = tostring(eff.onEnableCmd or ""),
      service = svcSnap,
    }
    local encoded = noctalia.json.encode(plan) or "{}"
    runGamingHelper({ "enter", encoded }, function(j, code)
      gamingBusy = false
      if type(j) ~= "table" or j.ok ~= true then
        rollbackServiceGaming(svcSnap)
        gamingError = if type(j) == "table" and j.error then tostring(j.error) else ("Gaming helper failed (" .. tostring(code) .. ")")
        publishGamingStatus()
        noctalia.notifyError("Gaming Mode", gamingError)
        return
      end
      gamingActive = true
      gamingState = if type(j.state) == "table" then j.state else {}
      if type(j.caps) == "table" then
        gamingCaps = j.caps
      end
      gamingApplied = {}
      for _, s in ipairs(svcApplied) do
        table.insert(gamingApplied, s)
      end
      for _, s in ipairs(j.applied or {}) do
        table.insert(gamingApplied, tostring(s))
      end
      gamingWarnings = {}
      for _, w in ipairs(svcWarnings) do
        table.insert(gamingWarnings, w)
      end
      if svcSnap.gpuFans and gpuFanCfgPath == nil then
        table.insert(gamingWarnings, GPU_FANS_REFUSED) -- refused while the rest was being set up
      end
      for _, w in ipairs(j.warnings or {}) do
        table.insert(gamingWarnings, tostring(w))
      end
      gamingError = ""
      publishGamingStatus()
      noctalia.osd.show("device-gamepad-2", "Gaming Mode On")
    end)
  end

  -- 3. Optional GPU RGB off (probe current mode before switching Off)
  if eff.gpuRgbOff == true then
    local sysGcc = pluginDir .. "/scripts/sys-gcc"
    noctalia.runAsync({ "python3", "-I", sysGcc, "rgb" }, function(r)
      if r.exitCode == 0 and r.stdout then
        local d = noctalia.json.decode(r.stdout)
        local dev = if type(d) == "table" and type(d.devices) == "table" then d.devices[1] else nil
        local prevMode = if type(dev) == "table" then tostring(dev.mode or "") else ""
        if prevMode ~= "" and string.lower(prevMode) ~= "off" then
          svcSnap.rgbMode = prevMode
          noctalia.runAsync({ "python3", "-I", sysGcc, "rgb-set", "Off", "000000", "0", "0" }, function() end, 15000)
          table.insert(svcApplied, "GPU lighting: off")
        end
      end
      runHelperEnter()
    end, 8000)
  else
    runHelperEnter()
  end
end

local function gamingLeave()
  if gamingBusy or not gamingActive then
    return
  end
  local eff = gamingPrefs()
  local cachedSvc = if type(gamingState.service) == "table" then gamingState.service else {}
  gamingBusy = true
  gamingError = ""
  publishGamingStatus()

  local opts = noctalia.json.encode({ onDisableCmd = tostring(eff.onDisableCmd or "") }) or "{}"
  runGamingHelper({ "leave", opts }, function(j, code)
    gamingBusy = false
    local snap = if type(j) == "table" and type(j.service) == "table" and next(j.service) ~= nil then j.service else cachedSvc
    rollbackServiceGaming(snap)
    gamingActive = false
    gamingState = {}
    if type(j) == "table" and type(j.caps) == "table" then
      gamingCaps = j.caps
    end
    gamingApplied = {}
    gamingWarnings = {}
    if type(j) == "table" then
      for _, w in ipairs(j.warnings or {}) do
        table.insert(gamingWarnings, tostring(w))
      end
    end
    gamingError = if type(j) ~= "table" or j.ok ~= true then (if type(j) == "table" and j.error then tostring(j.error) else ("Gaming helper failed (" .. tostring(code) .. ")")) else ""
    publishGamingStatus()
    noctalia.osd.show("device-gamepad-2", "Gaming Mode Off", { inactive = true })
  end)
end

local function gamingToggle()
  if gamingActive then
    gamingLeave()
  else
    gamingEnter()
  end
end

-- ── Command handler (shared by state channel + IPC) ──────────────────────────

local TRY_ACTIONS = {
  working = { "demo_working", { count = 3 } },
  waiting = { "demo_working", { count = 1, waiting = true } },
  input = { "demo_input", { active = true } },
  finish = { "test_done", { now = true } },
  notification = { "test_notification", { now = true } },
  connection = { "test_connection", { now = true } },
  capture = { "test_capture", { now = true } },
}

local handleCommand
handleCommand = function(action: string, args: { [string]: any })
  local cfg = readCfg()
  if action == "refresh_agents" then
    pollAgentsFast()
    pollAgentsFull()
  elseif action == "test_done" then
    local customMsg = args.message
    triggerFinishPulse({
      key = "test-" .. tostring(noctalia.nowMs()),
      who = tostring(args.who or "Claude Code"),
      family = "claude",
      project = if type(customMsg) == "string" and customMsg ~= "" then customMsg else "shop",
      title = "Fix the login page",
      duration = tonumber(args.duration) or 134,
      tokens = 428000,
      completed = true,
      test = true,
      now = args.now,
    })
  elseif action == "demo_working" then
    demoWaiting = args.waiting == true
    local fams = args.families
    if type(fams) == "table" and #fams > 0 then
      demoWorkingFamilies = fams
      demoWorkingCount = math.floor(common.clamp(#fams, 1, 8))
    else
      local n = tonumber(args.count)
      if n == nil or n <= 0 then
        demoWorkingCount = nil
        demoWorkingFamilies = nil
      else
        demoWorkingFamilies = nil
        demoWorkingCount = math.floor(common.clamp(n, 1, 6))
      end
    end
    publishLiveAndInput(cfg)
    writeWaveState()
  elseif action == "demo_input" then
    local on = args.active == true or (tonumber(args.active) or 0) > 0
    if on then
      demoInputItem = {
        session = "demo-input",
        family = "claude",
        who = tostring(args.who or "Claude Code"),
        project = tostring(args.project or "shop"),
        title = tostring(args.title or "Fix the login page"),
        color = cfg.colorNeedsInput,
        createdAt = noctalia.nowMs() / 1000 - 40,
        requestId = "demo-" .. tostring(noctalia.nowMs()),
        answerable = true,
        questions = {
          {
            question = "Which approach should I take?",
            options = {
              { label = "Keep it simple", description = "Smallest change that works", value = "1" },
              { label = "Refactor first", description = "", value = "2" },
            },
          },
        },
      }
    else
      demoInputItem = nil
    end
    publishLiveAndInput(cfg)
    writeWaveState()
  elseif action == "agent_answer" then
    answerAgent(tostring(args.session or ""), tostring(args.requestId or ""), tostring(args.text or ""))
  elseif action == "agent_focus" then
    focusAgent(tostring(args.src or ""), tostring(args.project or ""))
  elseif action == "dismiss_event" then
    if message ~= nil and message.kind ~= "finish" then
      dismissMessage()
    end
  elseif action == "open_message" then
    -- Noctalia can only open its newest notification. That may be one that still waits here.
    local newer = false
    for _, msg in ipairs(waiting) do
      newer = newer or msg.kind == "notification"
    end
    if not newer then
      noctalia.runAsync({ "noctalia", "msg", "notification-invoke-latest" })
    end
    dismissMessage()
  elseif action == "stop_capture" then
    stopCapture(args)
  elseif action == "hold_message" then
    holdMessage(args.on == true)
  elseif action == "test_notification" then
    handlePillEvent({
      t = "notify",
      test = true,
      now = args.now,
      app = "Messages",
      title = "Alex",
      body = "Are we still on for lunch tomorrow? I booked a table for half past twelve, and the others will come a bit later.",
    })
  elseif action == "test_connection" then
    handlePillEvent({ t = "conn", kind = "bluetooth", name = "Headphones", up = args.up ~= false, test = true, now = args.now })
  elseif action == "test_capture" then
    -- Stays until "clear_previews", as the real one does until the app stops.
    demoCaptures = {}
    for _, kind in ipairs(if S.CAPTURE[args.kind] ~= nil then { args.kind } else { "camera", "mic" }) do
      table.insert(demoCaptures :: any, { kind = kind, app = if kind == "screen" then "" else "Firefox", start = noctalia.nowMs() / 1000 })
    end
    publishCaptures()
    if args.quiet then
      dropMessages(function(msg) -- only the marks
        return msg.test == true
      end)
    else
      local items = demoCaptures :: any
      addMessage({ kind = "capture", items = items, colorKey = "color_" .. items[1].kind, test = true, now = args.now })
    end
  elseif action == "try_event" then
    -- From the Settings tab: wait until its panel is closed, so the real pill shows the event.
    noctalia.runAsync({ "sleep", "0.8" }, function()
      local demo = TRY_ACTIONS[args.event]
      if demo ~= nil then
        handleCommand(demo[1], demo[2])
        if args.event == "working" or args.event == "waiting" or args.event == "input" or args.event == "capture" then
          noctalia.runAsync({ "sleep", "8" }, function()
            handleCommand("clear_previews", {})
          end, 10000)
        end
      end
    end, 3000)
  elseif action == "preview_anim" then
    local v = tostring(args.anim or "")
    if v == "" or v == "clear" or common.ANIM_INDEX[v] == nil then
      previewAnimWork = nil
    else
      previewAnimWork = v
    end
    writeWaveState()
  elseif action == "preview_color_mode" then
    local v = tostring(args.mode or "")
    if v == "" or v == "clear" or common.COLOR_MODE_INDEX[v] == nil then
      previewColorMode = nil
    else
      previewColorMode = v
    end
    writeWaveState()
  elseif action == "set_menu_glow" or action == "set_panel_glow" then
    local key = string.sub(action, 5)
    if args.enabled == nil then
      S.set(key, not S.get(key))
    else
      S.set(key, args.enabled == true)
    end
  elseif action == "clear_previews" then
    demoWorkingCount = nil
    demoWorkingFamilies = nil
    demoInputItem = nil
    previewAnimWork = nil
    previewColorMode = nil
    if demoCaptures ~= nil then
      demoCaptures = nil
      publishCaptures()
    end
    dropMessages(function(msg)
      return msg.test == true
    end)
    publishLiveAndInput(cfg)
    writeWaveState()
  elseif action == "dismiss_finish" then
    if message ~= nil and message.kind == "finish" then
      dismissMessage()
    end
  elseif action == "keep_awake_start" then
    startKeepAwake(tonumber(args.minutes) or 0)
    noctalia.osd.show("coffee", if (tonumber(args.minutes) or 0) > 0 then ("Keep awake " .. tostring(args.minutes) .. "m") else "Keep awake on")
  elseif action == "keep_awake_stop" then
    stopKeepAwake()
    noctalia.osd.show("coffee", "Keep awake off", { inactive = true })
  elseif action == "keep_awake_toggle" then
    if keepAwakeActive then
      stopKeepAwake()
      noctalia.osd.show("coffee", "Keep awake off", { inactive = true })
    else
      startKeepAwake(0)
      noctalia.osd.show("coffee", "Keep awake on")
    end
  elseif action == "fan_profile" then
    applyFanProfile(tostring(args.profile or "auto"), false)
  elseif action == "fan_manual" then
    local id = tostring(args.id or "")
    local pct = tonumber(args.pct)
    if id ~= "" then
      if pct == nil or pct < 0 then
        fanManualOverrides[id] = nil
      else
        fanManualOverrides[id] = common.clamp(pct, 25, 100)
      end
      applyFanProfile(fanProfile, true)
    end
  elseif action == "fan_refresh" then
    probeFanStatus()
  elseif action == "gaming_toggle" then
    gamingToggle()
  elseif action == "gaming_on" then
    gamingEnter()
  elseif action == "gaming_off" then
    gamingLeave()
  elseif action == "gaming_refresh" then
    refreshGamingStatus()
  elseif action == "shelf_add" then
    shelfAdd(args.value, args.kind)
  elseif action == "shelf_add_clipboard" then
    shelfAddClipboard()
  elseif action == "shelf_copy_item" then
    for _, item in ipairs(shelfItems) do
      if item.id == args.id then
        shelfCopyItem(item)
        break
      end
    end
  elseif action == "shelf_convert" then
    for _, item in ipairs(shelfItems) do
      if item.id == args.id then
        shelfConvert(item, tostring(args.to))
        break
      end
    end
  elseif action == "shelf_toggle_pin" then
    for _, item in ipairs(shelfItems) do
      if item.id == args.id then
        item.pinned = not item.pinned
        item.updatedAt = nextVersion(item)
        break
      end
    end
    saveShelf(true)
  elseif action == "shelf_remove" then
    removeShelfItems(function(item)
      return item.id == args.id
    end)
  elseif action == "shelf_clear" then
    removeShelfItems(isUnpinned)
  elseif action == "shelf_set_pref" then
    local k = tostring(args.key or "")
    if k ~= "" then
      shelfPrefs[k] = args.value
      saveShelfPrefs()
    end
  elseif action == "shelf_overlay_open" then
    openShelfOverlay(args.output, args.trigger)
  elseif action == "shelf_overlay_close" then
    closeShelfOverlay(args.manual == true)
  elseif action == "shelf_overlay_toggle" then
    if shelfOverlayOpen or noctalia.state.get("pill_shelf_open") == true then
      closeShelfOverlay(true)
    else
      openShelfOverlay(args.output, "click")
    end
  elseif action == "shelf_overlay_keep" then
    if args.keep == nil then
      shelfKeepOpen = not shelfKeepOpen
    else
      shelfKeepOpen = args.keep == true
    end
    publishShelfOverlay()
  elseif action == "shelf_sync_config" then
    local payload: { [string]: any } = { cmd = "set_config" }
    for _, k in ipairs({ "enabled", "deviceName", "port", "discoveryPort", "autoSync", "syncFiles", "maxFileMb" }) do
      if args[k] ~= nil then
        payload[k] = args[k]
      end
    end
    sendShelfSyncCtl(payload, function(r)
      if type(r) == "table" and type(r.status) == "table" then
        shelfSyncStatus = r.status
        noctalia.state.set("shelf_sync", shelfSyncStatus)
      end
    end)
  elseif action == "shelf_sync_pair" then
    sendShelfSyncCtl({ cmd = "pair_start", peerId = args.peerId, address = args.address }, function(r)
      if type(r) == "table" and r.ok == false and r.error then
        noctalia.notifyError("Shelf Pairing", tostring(r.error))
      end
    end)
  elseif action == "player" then
    player.act(args, feedPlayer)
  elseif action == "shelf_sync_confirm" then
    sendShelfSyncCtl({ cmd = "pair_confirm", token = args.token })
  elseif action == "shelf_sync_reject" then
    sendShelfSyncCtl({ cmd = "pair_reject", token = args.token })
  elseif action == "shelf_sync_forget" then
    sendShelfSyncCtl({ cmd = "forget", peerId = args.peerId }, function(r)
      if type(r) == "table" and r.ok == true then
        noctalia.osd.show("link-off", "Forgot paired device", { inactive = true })
      end
    end)
  elseif action == "shelf_sync_now" then
    sendShelfSyncCtl({ cmd = "sync_now", peerId = args.peerId }, function(r)
      if type(r) == "table" and r.ok == true then
        noctalia.osd.show("refresh", "Shelf synced")
      elseif type(r) == "table" and r.error and r.error ~= "" then
        noctalia.notifyError("Shelf Sync", tostring(r.error))
      end
    end)
  end
end

noctalia.state.watch("service_cmd", function(cmd)
  if type(cmd) == "table" and type(cmd.action) == "string" then
    handleCommand(cmd.action, if type(cmd.args) == "table" then cmd.args else {})
  end
end)

-- ── Lifecycle callbacks ──────────────────────────────────────────────────────

function update()
  local now = noctalia.nowMs()
  local cfg = readCfg()

  nextMessage()
  feedPlayer()

  if keepAwakeActive and keepAwakeUntilMs > 0 and now >= keepAwakeUntilMs then
    stopKeepAwake()
  end

  if cfg.agentsEnabled then
    if now - lastFastPollMs >= cfg.fastPollMs then
      pollAgentsFast()
    end
    if now - lastFullPollMs >= cfg.usagePollMs then
      pollAgentsFull()
    end
  end

  if not shelfSyncRunning and now >= shelfSyncRetryAtMs then
    ensureShelfSyncDaemon()
  end
end

local function applySettings()
  local cfg = readCfg()
  if not cfg.agentsEnabled then
    liveData = { count = 0, items = {}, updatedAt = 0 }
    inputData = { count = 0, items = {} }
  elseif not agentsWereEnabled then
    pollAgentsFast()
  end
  agentsWereEnabled = cfg.agentsEnabled
  publishGamingStatus()
  publishLiveAndInput(cfg)
  publishCaptures()
  feedPlayer()
  writeWaveState()
  ensurePillEvents()
  if cfg.fanProfileDefault ~= fanProfile and fanProfile == "auto" and cfg.fanProfileDefault ~= "auto" then
    applyFanProfile(cfg.fanProfileDefault, false)
  else
    updateGpuFans()
  end
end
S.onChange(applySettings)
local shelfWasInPill = common.shelfInPill(shelfPrefs)
noctalia.state.watch("pill_width", function()
  writeWaveState()
  if common.shelfInPill(shelfPrefs) ~= shelfWasInPill then -- the pill came after the service
    shelfWasInPill = not shelfWasInPill
    configureShelfStripLayer()
  elseif shelfWasInPill then
    updateShelfDrag()
  end
end)
noctalia.state.watch("shelf_pointer", updateShelfDrag)
-- The strip and the card come above shelf-drag's surface, which must get the drop.
noctalia.state.watch("shelf_layer_up", function()
  shelfRaise += 1
  updateShelfDrag()
end)

function onConfigChanged()
  applySettings()
end

function onSuspend()
  local cfg = readCfg()
  if cfg.btSleepOff and noctalia.commandExists("bluetoothctl") then
    noctalia.runAsync({ "bluetoothctl", "show" }, function(res)
      if res.exitCode == 0 and res.stdout and string.find(res.stdout, "Powered: yes", 1, true) then
        btTurnedOffByUs = true
        noctalia.runAsync({ "bluetoothctl", "power", "off" })
      end
    end, 2000)
  end
end

function onResume()
  if btTurnedOffByUs and noctalia.commandExists("bluetoothctl") then
    btTurnedOffByUs = false
    noctalia.runAsync({ "bluetoothctl", "power", "on" })
  end
  lastFastPollMs = 0
  lastFullPollMs = 0
  pollAgentsFast()
  if fanProfile ~= "auto" then
    applyFanProfile(fanProfile, true)
  end
end

function onIpc(event, payload)
  if event == "refresh" then
    handleCommand("refresh_agents", {})
  elseif event == "test-done" then
    handleCommand("test_done", { message = payload or "" })
  elseif event == "demo-working" then
    local p = noctalia.string.trim(tostring(payload or ""))
    local num = tonumber(p)
    if num ~= nil then
      handleCommand("demo_working", { count = num })
    elseif p == "" or p == "off" then
      handleCommand("demo_working", { count = 0 })
    else
      handleCommand("demo_working", { families = splitCsv(p) })
    end
  elseif event == "demo-waiting" then
    handleCommand("demo_working", { count = tonumber(payload) or 0, waiting = true })
  elseif event == "demo-input" then
    local p = noctalia.string.trim(tostring(payload or ""))
    if p == "" or p == "0" or p == "off" or p == "false" then
      handleCommand("demo_input", { active = false })
    elseif p == "1" or p == "on" or p == "true" then
      handleCommand("demo_input", { active = true })
    else
      handleCommand("demo_input", { active = true, project = p })
    end
  elseif event == "test-notification" then
    handleCommand("test_notification", {})
  elseif event == "test-connection" then
    handleCommand("test_connection", { up = noctalia.string.trim(tostring(payload or "")) ~= "off" })
  elseif event == "test-capture" then
    handleCommand("test_capture", { kind = noctalia.string.trim(tostring(payload or "")) })
  elseif event == "preview-anim" then
    handleCommand("preview_anim", { anim = noctalia.string.trim(tostring(payload or "")) })
  elseif event == "preview-color-mode" then
    handleCommand("preview_color_mode", { mode = noctalia.string.trim(tostring(payload or "")) })
  elseif event == "clear-previews" then
    handleCommand("clear_previews", {})
  elseif event == "dismiss" then
    handleCommand("dismiss_finish", {})
  elseif event == "keep-awake" then
    if payload == "stop" or payload == "off" then
      handleCommand("keep_awake_stop", {})
    elseif payload == "toggle" or payload == "" then
      handleCommand("keep_awake_toggle", {})
    else
      handleCommand("keep_awake_start", { minutes = tonumber(payload) or 0 })
    end
  elseif event == "gpu-fans-failed" then
    if payload ~= nil and payload == gpuFanCfgPath then
      stopGpuFans()
      if gamingActive then
        table.insert(gamingWarnings, GPU_FANS_REFUSED)
        publishGamingStatus()
      end
      noctalia.notifyError("Fan control", GPU_FANS_REFUSED)
    end
  elseif event == "fan-profile" then
    handleCommand("fan_profile", { profile = payload or "auto" })
  elseif event == "gaming-toggle" then
    handleCommand("gaming_toggle", {})
  elseif event == "gaming-on" then
    handleCommand("gaming_on", {})
  elseif event == "gaming-off" then
    handleCommand("gaming_off", {})
  elseif event == "gaming-status" then
    handleCommand("gaming_refresh", {})
    noctalia.osd.show("device-gamepad-2", if gamingActive then "Gaming Mode: On" else "Gaming Mode: Off", { inactive = not gamingActive })
  elseif event == "menu-glow" then
    local p = noctalia.string.trim(tostring(payload or ""))
    if p == "on" or p == "true" or p == "1" then
      handleCommand("set_menu_glow", { enabled = true })
    elseif p == "off" or p == "false" or p == "0" then
      handleCommand("set_menu_glow", { enabled = false })
    else
      handleCommand("set_menu_glow", {})
    end
  elseif event == "panel-glow" then
    local p = noctalia.string.trim(tostring(payload or ""))
    if p == "on" or p == "true" or p == "1" then
      handleCommand("set_panel_glow", { enabled = true })
    elseif p == "off" or p == "false" or p == "0" then
      handleCommand("set_panel_glow", { enabled = false })
    else
      handleCommand("set_panel_glow", {})
    end
  elseif event == "phone-media" then
    player.phone(tostring(payload or ""))
    feedPlayer()
  elseif event == "shelf-drag" then
    shelfDrag(tostring(payload or ""))
  elseif event == "shelf-converted" then
    shelfConverted(tostring(payload or ""))
  elseif event == "shelf-toggle" then
    handleCommand("shelf_overlay_toggle", {})
  elseif event == "shelf-open" then
    handleCommand("shelf_overlay_open", { trigger = "ipc" })
  elseif event == "shelf-close" then
    handleCommand("shelf_overlay_close", { manual = true })
  elseif event == "menu" then
    -- Ask the island widget to toggle its drop-down menu. Going through the bar widget (instead
    -- of `noctalia msg panel-toggle`) lets the shell grow the panel straight out of the pill.
    local prev = noctalia.state.get("pill_menu_request")
    local seq = (if type(prev) == "table" and type(prev.seq) == "number" then prev.seq else 0) + 1
    noctalia.state.set("pill_menu_request", { seq = seq, target = noctalia.string.trim(tostring(payload or "")) })
  elseif event == "hub-tab" then
    local tab = noctalia.string.trim(tostring(payload or ""))
    if tab ~= "" then
      common.requestHubTab(tab)
    end
  end
end

function onExit(_signal, _reason)
  stopKeepAwake()
  gamingAwake.stop()
  stopFanHelper()
  stopGpuFans()
  stopShelfDrag()
  if type(noctalia.layer) == "table" then
    noctalia.layer.hide("shelf_card")
    noctalia.layer.hide("shelf_strip")
    noctalia.layer.hide("player")
    noctalia.layer.hide("player_left")
    noctalia.layer.hide("player_right")
  end
end

-- ── Boot ─────────────────────────────────────────────────────────────────────

S.load(true)
noctalia.setUpdateInterval(UPDATE_MS)
loadShelfPrefs()
loadShelf()
noctalia.state.set("shelf_jobs", shelfJobs)
noctalia.state.set("shelf_drag", { active = false })
publishShelfOverlay()
configureShelfStripLayer()
ensureShelfSyncDaemon()
publishKeepAwake()
publishGamingStatus()
local bootCfg = readCfg()
agentsWereEnabled = bootCfg.agentsEnabled
publishLiveAndInput(bootCfg)
noctalia.state.set("pill_event", nil)
noctalia.state.set("agent_finish", nil)
noctalia.state.set("pill_capture", {})
ensureWaveCompanion()
ensurePillEvents()
player.start()
-- Configs of helpers that a crash left behind; without them those end.
for _, name in ipairs(noctalia.listDir(dataDir) or {}) do
  if string.match(name, "^fanctl[-.]") or string.match(name, "^gpufans%-") or (string.match(name, "^shelfdrag%-") and dataDir .. "/" .. name ~= shelfDragCfgPath) then
    noctalia.removeFile(dataDir .. "/" .. name)
  end
end
probeFanStatus()

noctalia.runAsync({ "sh", "-c", 'readlink -f "$(command -v python3)"' }, function(res)
  if res.exitCode == 0 and res.stdout then
    local p = noctalia.string.trim(res.stdout)
    if p ~= "" then
      gamingPython = p
    end
  end
  refreshGamingStatus(true)
end, 4000)

if bootCfg.agentsEnabled then
  pollAgentsFast()
  pollAgentsFull()
end
if bootCfg.fanEnabled and bootCfg.fanProfileDefault ~= "auto" then
  applyFanProfile(bootCfg.fanProfileDefault, false)
end
