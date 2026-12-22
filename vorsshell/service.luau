--!nonstrict
-- VorsShell background service for Noctalia v5.
--
-- Responsibilities:
--   1. Fast AI agent liveness, needs-input, & completion tracking
--      (T3 Code + Claude + Codex + OpenCode + Copilot)
--   2. Full incremental usage, API cost & plan-limit aggregation
--   3. Managing the pill-wave companion stream (multi-animation, per-agent colors,
--      outline cut modes, needs-input & completion pulse)
--   4. Notification & connection effects on the pill, answering agent questions from it
--   5. Fan control (sys-fanctl), Keep Awake (systemd-inhibit), Auto URL Cleaner,
--      Clipboard Auto-Clear, Bluetooth-on-sleep, and Shelf persistence.

local common = require("./lib/common.luau")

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
local notifiedKeys: { [string]: boolean } = {}
local pulseSeq = 0

local demoWorkingCount: number? = nil
local demoWorkingFamilies: { string }? = nil
local demoInputItem: { [string]: any }? = nil
local previewAnimWork: string? = nil
local previewColorMode: string? = nil
local menuGlowOverride: boolean? = nil
local panelGlowOverride: boolean? = nil

local liveData: { [string]: any } = { count = 0, effectiveCount = 0, items = {}, updatedAt = 0, demo = false }
local inputData: { [string]: any } = { count = 0, effectiveCount = 0, items = {}, demo = false }
local usageData: { [string]: any }? = nil
local activeFinish: { [string]: any }? = nil
local pillEvent: { [string]: any }? = nil
local pillEventsRunning = false

local lastClipboardSeen = ""
local lastClipboardChangedMs = 0

local keepAwakeActive = false
local keepAwakeUntilMs = 0
local keepAwakeLabel = ""
local keepAwakePid: number? = nil

local btTurnedOffByUs = false
local waveRunning = false

local fanProfile = "auto"
local fanManualOverrides: { [string]: number } = {}
local fanStatus: { [string]: any } = { available = false, profile = "auto", channels = {}, message = "Idle (BIOS Auto)" }
local fanPidPath = dataDir .. "/fanctl.pid"

local gamingPrefsPath = dataDir .. "/gaming-prefs.json"
local gamingOverrides: { [string]: any } = {}
local lastPluginGamingCfg: { [string]: any } = {}
local gamingActive = false
local gamingBusy = false
local gamingState: { [string]: any } = {}
local gamingCaps: { [string]: any } = {}
local gamingApplied: { string } = {}
local gamingWarnings: { string } = {}
local gamingError = ""
local gamingAwakePid: number? = nil
local gamingPython = "python3"

local shelfItems: { any } = {}
local shelfTombstones: { [string]: any } = {}
local shelfPrefs: { [string]: any } = {
  hoverEnabled = true,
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
local SHELF_MAX_ITEMS = 100 -- keep equal to MAX_ITEMS in scripts/shelf-sync
local SHELF_TOMB_TTL_MS = 7 * 24 * 3600 * 1000

local DEMO_FAMILIES_ORDER = { "antigravity", "claude", "codex", "opencode", "copilot", "default" }
local DEMO_WHO_NAMES = {
  antigravity = "Antigravity",
  claude = "Claude Code",
  codex = "Codex",
  opencode = "OpenCode",
  copilot = "Copilot",
  default = "Agent",
}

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
    agentsEnabled = noctalia.getConfig("agents_enabled") ~= false,
    trackT3Code = noctalia.getConfig("track_t3code") ~= false,
    fastPollMs = common.clamp(tonumber(noctalia.getConfig("fast_poll_ms")) or 2000, 1000, 15000),
    usagePollMs = common.clamp(tonumber(noctalia.getConfig("usage_poll_minutes")) or 5, 1, 60) * 60000,
    finishMinSec = common.clamp(tonumber(noctalia.getConfig("finish_min_seconds")) or 15, 0, 600),
    finishDisplaySec = common.clamp(tonumber(noctalia.getConfig("finish_display_seconds")) or 9, 3, 30),
    notifyOnFinish = noctalia.getConfig("notify_on_finish") == true,
    animWorking = tostring(noctalia.getConfig("anim_working") or "wave_around"),
    animNeedsInput = tostring(noctalia.getConfig("anim_needs_input") or "pulse"),
    animFinish = tostring(noctalia.getConfig("anim_finish") or "pulse"),
    colorMode = tostring(noctalia.getConfig("color_mode") or "smooth_gradient"),
    colorAntigravity = common.normalizeHex(noctalia.getConfig("color_antigravity"), "#4285F4"),
    colorClaude = common.normalizeHex(noctalia.getConfig("color_claude"), "#D97757"),
    colorCodex = common.normalizeHex(noctalia.getConfig("color_codex"), "#10A37F"),
    colorOpencode = common.normalizeHex(noctalia.getConfig("color_opencode"), "#06B6D4"),
    colorCopilot = common.normalizeHex(noctalia.getConfig("color_copilot"), "#A855F7"),
    colorDefault = common.normalizeHex(noctalia.getConfig("color_default_agent"), "#0A84FF"),
    colorNeedsInput = common.normalizeHex(noctalia.getConfig("color_needs_input"), "#FF9F0A"),
    colorFinish = common.normalizeHex(noctalia.getConfig("color_finish"), "#30D158"),
    notifPill = noctalia.getConfig("notif_pill_enabled") ~= false,
    notifShowText = noctalia.getConfig("notif_pill_show_text") ~= false,
    notifSec = common.clamp(tonumber(noctalia.getConfig("notif_pill_seconds")) or 6, 3, 30),
    notifIgnoreApps = splitCsv(noctalia.getConfig("notif_ignore_apps")),
    animNotification = tostring(noctalia.getConfig("anim_notification") or "stretch"),
    colorNotification = common.normalizeHex(noctalia.getConfig("color_notification"), "#0A84FF"),
    connPill = noctalia.getConfig("conn_pill_enabled") ~= false,
    connNetwork = noctalia.getConfig("conn_pill_network") ~= false,
    connBluetooth = noctalia.getConfig("conn_pill_bluetooth") ~= false,
    connSec = common.clamp(tonumber(noctalia.getConfig("conn_pill_seconds")) or 4, 3, 30),
    animConnection = tostring(noctalia.getConfig("anim_connection") or "pulse"),
    colorConnection = common.normalizeHex(noctalia.getConfig("color_connection"), "#06B6D4"),
    waveIntensity = common.clamp(tonumber(noctalia.getConfig("wave_intensity")) or 100, 30, 150) / 100.0,
    waveSpeed = common.clamp(tonumber(noctalia.getConfig("wave_speed")) or 1.0, 0.4, 2.5),
    agentPopupEnabled = noctalia.getConfig("agent_popup_enabled") ~= false,
    menuGlow = noctalia.getConfig("menu_glow") ~= false,
    panelGlow = noctalia.getConfig("panel_glow") ~= false,
    extraClaudeHomes = splitCsv(noctalia.getConfig("extra_claude_homes")),
    extraCodexHomes = splitCsv(noctalia.getConfig("extra_codex_homes")),
    fanEnabled = noctalia.getConfig("fan_control_enabled") ~= false,
    fanProfileDefault = tostring(noctalia.getConfig("fan_profile") or "auto"),
    fanCritCpu = common.clamp(tonumber(noctalia.getConfig("fan_crit_cpu")) or 85, 65, 100),
    fanCritGpu = common.clamp(tonumber(noctalia.getConfig("fan_crit_gpu")) or 90, 70, 105),
    fanPkexec = noctalia.getConfig("fan_pkexec_fallback") ~= false,
    autoCleanUrl = noctalia.getConfig("auto_clean_url") == true,
    clipClearSec = common.clamp(tonumber(noctalia.getConfig("clipboard_autoclear_seconds")) or 0, 0, 600),
    btSleepOff = noctalia.getConfig("bluetooth_sleep_off") == true,
    gamingFanProfile = tostring(if noctalia.getConfig("gaming_fan_profile") ~= nil then noctalia.getConfig("gaming_fan_profile") else "performance"),
    gamingDocker = tostring(if noctalia.getConfig("gaming_docker") ~= nil then noctalia.getConfig("gaming_docker") else "containers"),
    gamingStopAnimations = noctalia.getConfig("gaming_stop_animations") ~= false,
    gamingDisableBlur = noctalia.getConfig("gaming_disable_blur") ~= false,
    gamingDnd = noctalia.getConfig("gaming_dnd") ~= false,
    gamingKeepAwake = noctalia.getConfig("gaming_keep_awake") ~= false,
    gamingHideWidgets = noctalia.getConfig("gaming_hide_widgets") == true,
    gamingGpuRgbOff = noctalia.getConfig("gaming_gpu_rgb_off") == true,
    gamingCpuGovernor = tostring(noctalia.getConfig("gaming_cpu_governor") or "unchanged"),
    gamingPowerProfile = tostring(noctalia.getConfig("gaming_power_profile") or "unchanged"),
    gamingStopServices = tostring(noctalia.getConfig("gaming_stop_services") or ""),
    gamingCloseApps = tostring(noctalia.getConfig("gaming_close_apps") or ""),
    gamingOnEnableCmd = tostring(noctalia.getConfig("gaming_on_enable_cmd") or ""),
    gamingOnDisableCmd = tostring(noctalia.getConfig("gaming_on_disable_cmd") or ""),
  }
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
    local fams = demoWorkingFamilies
    for i = 1, math.min(8, demoWorkingCount) do
      local fam = if type(fams) == "table" and #fams > 0 then fams[((i - 1) % #fams) + 1] else DEMO_FAMILIES_ORDER[((i - 1) % #DEMO_FAMILIES_ORDER) + 1]
      table.insert(cols, familyHex(cfg, fam, fam))
    end
  else
    for _, item in ipairs(liveData.items or {}) do
      if #cols >= 8 then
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

local function writeWaveState()
  local cfg = readCfg()
  local effectiveCount = if demoWorkingCount ~= nil then demoWorkingCount else (liveData.count or 0)
  local effectiveInput = if demoInputItem ~= nil then 1 else (inputData.count or 0)
  local dark = if noctalia.isDarkMode() then 1 else 0

  local effAnimWork = previewAnimWork or cfg.animWorking
  local effColorMode = previewColorMode or cfg.colorMode

  local aw = common.ANIM_INDEX[effAnimWork] or 0
  local ai = common.ANIM_INDEX[cfg.animNeedsInput] or 1
  -- One pulse, shared: an agent finishing wins over a notification or connection event.
  local pulse = if activeFinish == nil and pillEvent ~= nil
    then pillEvent
    else { anim = cfg.animFinish, color = cfg.colorFinish, seconds = cfg.finishDisplaySec }
  local af = common.ANIM_INDEX[pulse.anim] or 1
  local cm = common.COLOR_MODE_INDEX[effColorMode] or 5

  local colors = collectActiveColors(cfg)
  local hexParts = {}
  for _, hx in ipairs(colors) do
    table.insert(hexParts, common.stripHash(hx))
  end

  local line = string.format(
    "%d %d %d %.2f %.3f %.3f %d %d %d %d %d %s %s %d %s\n",
    effectiveCount,
    effectiveInput,
    pulseSeq,
    pulse.seconds,
    cfg.waveIntensity,
    cfg.waveSpeed,
    dark,
    aw,
    ai,
    af,
    cm,
    common.stripHash(cfg.colorNeedsInput),
    common.stripHash(pulse.color),
    #hexParts,
    table.concat(hexParts, " ")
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
    finishColor = cfg.colorFinish,
    animWorking = effAnimWork,
    animNeedsInput = cfg.animNeedsInput,
    animFinish = cfg.animFinish,
    colorMode = effColorMode,
    agentPopupEnabled = cfg.agentPopupEnabled,
    menuGlow = if menuGlowOverride ~= nil then menuGlowOverride else cfg.menuGlow,
    panelGlow = if panelGlowOverride ~= nil then panelGlowOverride else cfg.panelGlow,
    previewAnim = previewAnimWork ~= nil,
    previewColorMode = previewColorMode ~= nil,
    palette = {
      antigravity = cfg.colorAntigravity,
      claude = cfg.colorClaude,
      codex = cfg.colorCodex,
      opencode = cfg.colorOpencode,
      copilot = cfg.colorCopilot,
      default = cfg.colorDefault,
    },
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
  local script = pluginDir .. "/scripts/pill-wave.py"
  local cmd = string.format(
    "python3 -I %q %q %q %q %d %d %d %q %d %d %d %q %d %d %d",
    script,
    waveSockPath,
    waveStatePath,
    menuWaveSockPath,
    360,
    360,
    panelRadius,
    hubWaveSockPath,
    680,
    580,
    panelRadius,
    ccWaveSockPath,
    ccW,
    ccH,
    panelRadius
  )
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

-- ── Agent Finish Pulse & Message ─────────────────────────────────────────────

local function triggerFinishPulse(info: { [string]: any })
  local cfg = readCfg()
  local now = noctalia.nowMs()
  pulseSeq += 1
  local who = tostring(info.who or "Agent")
  local proj = tostring(info.project or "")
  local title = tostring(info.title or "")
  local durStr = common.formatDuration(info.duration or 0)
  local subject = if proj ~= "" then proj elseif title ~= "" then title else who
  local shortMsg = string.format("%s finished · %s", common.truncate(subject, 20), durStr)
  if info.completed == false then
    shortMsg = string.format("%s stopped · %s", common.truncate(subject, 20), durStr)
  end

  activeFinish = {
    seq = pulseSeq,
    key = tostring(info.key or ("pulse-" .. tostring(pulseSeq))),
    who = who,
    project = proj,
    title = title,
    duration = tonumber(info.duration) or 0,
    tokens = tonumber(info.tokens) or 0,
    completed = info.completed ~= false,
    message = shortMsg,
    startedAtMs = now,
    expiresAtMs = now + cfg.finishDisplaySec * 1000,
  }
  noctalia.state.set("agent_finish", activeFinish)
  writeWaveState()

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
    local extraId = common.mountedExtraTabId()
    if extraId ~= nil then
      noctalia.runAsync({ "noctalia", "msg", "panel-toggle", "control-center", extraId })
    else
      noctalia.togglePanel("msereda07/vorsshell:hub")
    end
  end
end

local function dismissFinishPulse()
  if activeFinish ~= nil then
    activeFinish = nil
    noctalia.state.set("agent_finish", nil)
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

local function setPillEvent(ev: { [string]: any }?)
  pillEvent = ev
  if ev ~= nil then
    ev.expiresAtMs = noctalia.nowMs() + ev.seconds * 1000
    if activeFinish == nil then
      pulseSeq += 1
    end
  end
  noctalia.state.set("pill_event", ev)
  writeWaveState()
end

-- `ev` is one line from `pill-tool events`.
local function handlePillEvent(ev: { [string]: any })
  local cfg = readCfg()
  if ev.t == "notify" and cfg.notifPill then
    local app, title, body = tostring(ev.app or ""), tostring(ev.title or ""), tostring(ev.body or "")
    for _, skip in ipairs(cfg.notifIgnoreApps) do
      if string.lower(skip) == string.lower(app) then
        return
      end
    end
    local message = if app ~= "" then app else "Notification"
    if cfg.notifShowText then
      message = if body ~= "" then (title .. ": " .. body) else title
    end
    setPillEvent({
      kind = "notification",
      glyph = "bell",
      message = common.truncate(message, 38),
      color = cfg.colorNotification,
      anim = cfg.animNotification,
      seconds = cfg.notifSec,
    })
  elseif ev.t == "conn" and cfg.connPill then
    local allowed = if ev.kind == "bluetooth" then cfg.connBluetooth else cfg.connNetwork
    local name = tostring(ev.name or "")
    local glyph = connGlyph(tostring(ev.kind), name)
    if not allowed or glyph == nil then
      return
    end
    setPillEvent({
      kind = "connection",
      glyph = glyph,
      up = ev.up == true,
      message = common.truncate(name, 24),
      color = cfg.colorConnection,
      anim = cfg.animConnection,
      seconds = cfg.connSec,
    })
  end
end

-- A stream cannot be stopped from here, so turning the effects off only ignores its events.
local function ensurePillEvents()
  local cfg = readCfg()
  if pillEventsRunning or not (cfg.notifPill or cfg.connPill) then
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
    local fams = demoWorkingFamilies
    for i = 1, demoWorkingCount do
      local fam = if type(fams) == "table" and #fams > 0 then fams[((i - 1) % #fams) + 1] else DEMO_FAMILIES_ORDER[((i - 1) % #DEMO_FAMILIES_ORDER) + 1]
      table.insert(displayItems, {
        session = "demo-" .. tostring(i),
        family = fam,
        who = DEMO_WHO_NAMES[fam] or fam,
        project = "Preview #" .. tostring(i),
        title = "Simulated agent session",
        color = familyHex(cfg, fam, fam),
      })
    end
  else
    for _, item in ipairs(displayItems) do
      item.color = familyHex(cfg, item.family or item.src, item.who)
    end
  end

  liveData.effectiveCount = effCount
  liveData.demo = demoWorkingCount ~= nil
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

local function processAgentPayload(d: { [string]: any }, isFull: boolean)
  local cfg = readCfg()
  local live = if type(d.live) == "table" then d.live else {}
  local needsIn = if type(d.needsInput) == "table" then d.needsInput else {}
  local finished = if type(d.finished) == "table" then d.finished else {}

  local prevCount = liveData.count or 0
  local prevInCount = inputData.count or 0
  local liveChanged = (#live ~= prevCount) or (#needsIn ~= prevInCount)
  if not liveChanged then
    local prevItems = liveData.items or {}
    for i, item in ipairs(live) do
      local p = prevItems[i]
      if p == nil or p.session ~= item.session or p.project ~= item.project or p.family ~= item.family then
        liveChanged = true
        break
      end
    end
  end

  liveData = {
    count = #live,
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

  if isFull then
    usageData = d
    noctalia.state.set("agents_usage", d)
  elseif (liveChanged or newestTrigger ~= nil) and not fullPollBusy then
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
  noctalia.runAsync(buildAgentArgv(true), function(res)
    fastPollBusy = false
    if res.exitCode ~= 0 or not res.stdout or res.stdout == "" then
      return
    end
    local parsed = noctalia.json.decode(res.stdout)
    if type(parsed) == "table" then
      processAgentPayload(parsed, false)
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
  noctalia.runAsync(buildAgentArgv(false), function(res)
    fullPollBusy = false
    if res.exitCode ~= 0 or not res.stdout or res.stdout == "" then
      return
    end
    local parsed = noctalia.json.decode(res.stdout)
    if type(parsed) == "table" then
      processAgentPayload(parsed, true)
    end
  end, 20000)
end

local function toolError(res: any): string
  local msg = noctalia.string.trim(tostring(res.stdout or ""))
  return if msg ~= "" then msg else "Something went wrong."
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

local function stopKeepAwake()
  if keepAwakePid ~= nil then
    noctalia.runAsync({ "kill", tostring(keepAwakePid) })
    keepAwakePid = nil
  end
  keepAwakeActive = false
  keepAwakeUntilMs = 0
  keepAwakeLabel = ""
  publishKeepAwake()
end

local function startKeepAwake(minutes: number?)
  stopKeepAwake()
  local mins = tonumber(minutes) or 0
  local cmd = "systemd-inhibit --what=idle:sleep --who=VorsShell --why='Keep awake' sleep infinity & echo $!; wait"
  if mins > 0 then
    local secs = math.floor(mins * 60)
    cmd = string.format("systemd-inhibit --what=idle:sleep --who=VorsShell --why='Keep awake' sleep %d & echo $!; wait", secs)
    keepAwakeUntilMs = noctalia.nowMs() + secs * 1000
    keepAwakeLabel = tostring(math.floor(mins)) .. "m"
  else
    keepAwakeUntilMs = 0
    keepAwakeLabel = "On"
  end
  keepAwakeActive = true
  publishKeepAwake()
  noctalia.runStream(cmd, function(line)
    local pid = tonumber(noctalia.string.trim(line))
    if pid ~= nil and pid > 1 then
      keepAwakePid = pid
    end
  end)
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

local function computeShelfCardHeight(nItems: number): number
  -- Header and paddings, then one row per item; scrolls past six.
  return 81 + common.clamp(nItems, 1, 6) * 53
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

local function configureShelfStripLayer()
  if type(noctalia.layer) ~= "table" then
    return
  end
  if shelfPrefs.hoverEnabled ~= true then
    noctalia.layer.hide("shelf_strip")
    if shelfOverlayOpen then
      shelfOverlayOpen = false
      noctalia.layer.hide("shelf_card")
      publishShelfOverlay()
    end
    return
  end
  local edge = tostring(shelfPrefs.edge or "right")
  local pos = tostring(shelfPrefs.position or "center")
  local anchors, margins = shelfAnchorsAndMargins(edge, pos, false)
  local horiz = (edge == "top" or edge == "bottom")
  local showBadge = (shelfPrefs.showBadge ~= false) and (#shelfItems > 0) and (not shelfOverlayOpen)
  local w: number
  local h: number
  if showBadge then
    if horiz then
      w, h = 68, 28
    else
      w, h = 28, 68
    end
  else
    local len = common.clamp(tonumber(shelfPrefs.stripLength) or 200, 60, 600)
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
end

local function configureShelfCardLayer()
  if type(noctalia.layer) ~= "table" or not shelfOverlayOpen then
    return
  end
  local edge = tostring(shelfPrefs.edge or "right")
  local pos = tostring(shelfPrefs.position or "center")
  local anchors, margins = shelfAnchorsAndMargins(edge, pos, true)
  local h = computeShelfCardHeight(#shelfItems)
  noctalia.layer.configure("shelf_card", {
    anchors = anchors,
    margins = margins,
    width = 332,
    height = h,
    exclusiveZone = 0,
    keyboard = "on_demand",
    output = if shelfOverlayOutput ~= "" then shelfOverlayOutput else "focused",
  })
end

local function openShelfOverlay(outputName: string?, trigger: string?)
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
  if not shelfOverlayOpen then
    return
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

local function shelfAddClipboard()
  local shelfTool = pluginDir .. "/scripts/shelf-tool"
  noctalia.runAsync({ "python3", "-I", shelfTool, "clip", shelfStoreDir }, function(res)
    if res.exitCode == 0 and res.stdout and res.stdout ~= "" then
      local d = noctalia.json.decode(res.stdout)
      if type(d) == "table" and not d.error then
        if d.kind == "files" and type(d.paths) == "table" and #d.paths > 0 then
          local argv = { "python3", "-I", shelfTool, "import", shelfStoreDir }
          for _, p in ipairs(d.paths) do
            table.insert(argv, tostring(p))
          end
          noctalia.runAsync(argv, function(ir)
            local imported = if ir.exitCode == 0 and ir.stdout then noctalia.json.decode(ir.stdout) else nil
            local added = 0
            if type(imported) == "table" then
              for _, entry in ipairs(imported) do
                if type(entry) == "table" and entry.ok and type(entry.path) == "string" then
                  shelfAdd(entry.path, nil)
                  added += 1
                end
              end
            end
            if added > 0 then
              noctalia.osd.show("pin", string.format("Parked %d file%s to Shelf", added, if added == 1 then "" else "s"))
            end
          end, 10000)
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

function onShelfNotifyAction(actionId, _ctx)
  if actionId == "open_shelf" then
    local prev = noctalia.state.get("hub_requested_tab")
    local seq = (if type(prev) == "table" and type(prev.seq) == "number" then prev.seq else 0) + 1
    noctalia.state.set("hub_requested_tab", { seq = seq, tab = "shelf" })
    local extraId = common.mountedExtraTabId()
    if extraId ~= nil then
      noctalia.runAsync({ "noctalia", "msg", "panel-toggle", "control-center", extraId })
    else
      noctalia.togglePanel("msereda07/vorsshell:hub")
    end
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

local function publishFanStatus()
  noctalia.state.set("fan_status", fanStatus)
end

local function probeFanStatus()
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
  end, 4000)
end

local function stopFanHelper()
  local raw = noctalia.readFile(fanPidPath)
  if raw ~= nil and raw ~= "" then
    local pid = tonumber(noctalia.string.trim(raw))
    if pid ~= nil and pid > 1 then
      noctalia.runAsync({ "kill", "-TERM", tostring(pid) })
    end
    noctalia.removeFile(fanPidPath)
  end
end

local function applyFanProfile(profile: string, keepManual: boolean?)
  local cfg = readCfg()
  if not cfg.fanEnabled then
    return
  end
  if not keepManual then
    fanManualOverrides = {}
  end
  fanProfile = profile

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

  local needRoot = false
  for _, ch in ipairs(fanStatus.channels or {}) do
    if ch.writable == false then
      needRoot = true
      break
    end
  end

  stopFanHelper()
  local runner = string.format("python3 -I %q", script)
  if needRoot then
    if not cfg.fanPkexec or not noctalia.commandExists("pkexec") then
      noctalia.notifyError("Fan control", "PWM files are not writable and pkexec is disabled or unavailable.")
      fanProfile = "auto"
      fanManualOverrides = {}
      fanStatus.profile = "auto"
      fanStatus.manualOverrides = {}
      publishFanStatus()
      return
    end
    runner = string.format("pkexec python3 -I %q", script)
  end

  local cmd = string.format(
    "(echo $$ > %q; printf '%%s\\n' %q; while sleep 5; do printf '{\"cmd\":\"hb\"}\\n'; done) | %s",
    fanPidPath,
    payload,
    runner
  )
  fanStatus.profile = profile
  fanStatus.manualOverrides = fanManualOverrides
  publishFanStatus()
  noctalia.runStream(cmd, function(line)
    local msg = noctalia.json.decode(line)
    if type(msg) == "table" and msg.t == "status" and type(msg.chans) == "table" then
      local list = {}
      for _, ch in ipairs(msg.chans) do
        table.insert(list, {
          id = ch.id,
          hwmon = ch.chip or "",
          index = tostring(ch.pwmIdx or ""),
          pct = math.floor((tonumber(ch.pct) or 0) + 0.5),
          rpm = math.floor((tonumber(ch.rpm) or 0) + 0.5),
          state = ch.state or profile,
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
  end)
end

-- ── Gaming Mode controller (scripts/sys-gaming + fan profile + keep-awake) ───

local GAMING_PREF_KEYS = {
  "fanProfile",
  "docker",
  "stopAnimations",
  "disableBlur",
  "dnd",
  "keepAwake",
  "hideDesktopWidgets",
  "gpuRgbOff",
  "cpuGovernor",
  "powerProfile",
  "stopServices",
  "closeApps",
  "onEnableCmd",
  "onDisableCmd",
}

local function pluginGamingPrefs(cfg: { [string]: any }): { [string]: any }
  return {
    fanProfile = cfg.gamingFanProfile,
    docker = cfg.gamingDocker,
    stopAnimations = cfg.gamingStopAnimations,
    disableBlur = cfg.gamingDisableBlur,
    dnd = cfg.gamingDnd,
    keepAwake = cfg.gamingKeepAwake,
    hideDesktopWidgets = cfg.gamingHideWidgets,
    gpuRgbOff = cfg.gamingGpuRgbOff,
    cpuGovernor = cfg.gamingCpuGovernor,
    powerProfile = cfg.gamingPowerProfile,
    stopServices = cfg.gamingStopServices,
    closeApps = cfg.gamingCloseApps,
    onEnableCmd = cfg.gamingOnEnableCmd,
    onDisableCmd = cfg.gamingOnDisableCmd,
  }
end

local function effectiveGamingPrefs(cfg: { [string]: any }?): { [string]: any }
  local base = pluginGamingPrefs(cfg or readCfg())
  local out = {}
  for _, k in ipairs(GAMING_PREF_KEYS) do
    if gamingOverrides[k] ~= nil then
      out[k] = gamingOverrides[k]
    else
      out[k] = base[k]
    end
  end
  return out
end

local function loadGamingPrefs()
  lastPluginGamingCfg = pluginGamingPrefs(readCfg())
  local raw = noctalia.readFile(gamingPrefsPath)
  if raw ~= nil and raw ~= "" then
    local decoded = noctalia.json.decode(raw)
    if type(decoded) == "table" then
      gamingOverrides = decoded
    end
  end
end

local function saveGamingPrefs()
  local encoded = noctalia.json.encode(gamingOverrides)
  if encoded ~= nil then
    noctalia.writeFile(gamingPrefsPath, encoded)
  end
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
    prefs = effectiveGamingPrefs(),
  })
end

local function stopGamingAwake()
  if gamingAwakePid ~= nil then
    noctalia.runAsync({ "kill", tostring(gamingAwakePid) })
    gamingAwakePid = nil
  end
end

local function startGamingAwake()
  stopGamingAwake()
  if not noctalia.commandExists("systemd-inhibit") then
    return false
  end
  local cmd = "systemd-inhibit --what=idle:sleep --who=VorsShell --why='Gaming mode' sleep infinity & echo $!; wait"
  noctalia.runStream(cmd, function(line)
    local pid = tonumber(noctalia.string.trim(line))
    if pid ~= nil and pid > 1 then
      gamingAwakePid = pid
    end
  end)
  return true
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
  stopGamingAwake()
  if snap.keepAwake == true then
    table.insert(restored, "Keep awake: off")
  end
  if type(snap.fanProfile) == "string" and snap.fanProfile ~= "" then
    applyFanProfile(snap.fanProfile, false)
    table.insert(restored, "Fans: " .. snap.fanProfile)
  end
  if type(snap.rgbMode) == "string" and snap.rgbMode ~= "" then
    local sysGcc = pluginDir .. "/scripts/sys-gcc"
    noctalia.runAsync({ "python3", "-I", sysGcc, "rgb-set", snap.rgbMode, "0A84FF", "80", "50" }, function() end, 15000)
    table.insert(restored, "GPU lighting: " .. snap.rgbMode)
  end
  return restored
end

local function refreshGamingStatus()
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
      if svc.keepAwake == true and gamingAwakePid == nil then
        startGamingAwake()
      end
    else
      gamingApplied = {}
      stopGamingAwake()
    end
    publishGamingStatus()
  end)
end

local function gamingEnter()
  if gamingBusy or gamingActive then
    return
  end
  local cfg = readCfg()
  local eff = effectiveGamingPrefs(cfg)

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
    elseif fanProfile ~= eff.fanProfile then
      svcSnap.fanProfile = fanProfile
      svcSnap.fanSet = eff.fanProfile
      applyFanProfile(eff.fanProfile, false)
      table.insert(svcApplied, "Fans: " .. eff.fanProfile)
    else
      table.insert(svcApplied, "Fans: already " .. eff.fanProfile)
    end
  end

  -- 2. Keep awake (dedicated systemd-inhibit process)
  if eff.keepAwake == true then
    if startGamingAwake() then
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
  local eff = effectiveGamingPrefs()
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

local function handleCommand(action: string, args: { [string]: any })
  local cfg = readCfg()
  if action == "refresh_agents" then
    pollAgentsFast()
    pollAgentsFull()
  elseif action == "test_done" then
    local customMsg = args.message
    triggerFinishPulse({
      key = "test-" .. tostring(noctalia.nowMs()),
      who = tostring(args.who or "Antigravity"),
      project = if type(customMsg) == "string" and customMsg ~= "" then customMsg else "VorsShell",
      title = "Task completed",
      duration = tonumber(args.duration) or 134,
      tokens = 428000,
      completed = true,
    })
  elseif action == "demo_working" then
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
        family = "antigravity",
        who = tostring(args.who or "Antigravity"),
        project = tostring(args.project or "VorsShell"),
        title = tostring(args.title or "Preview question"),
        color = cfg.colorNeedsInput,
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
    setPillEvent(nil)
  elseif action == "test_notification" then
    handlePillEvent({ t = "notify", app = "VorsShell", title = "VorsShell", body = "Test notification" })
  elseif action == "test_connection" then
    handlePillEvent({ t = "conn", kind = "bluetooth", name = "Headphones", up = args.up ~= false })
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
  elseif action == "set_menu_glow" then
    if args.enabled == nil then
      local cur = if menuGlowOverride ~= nil then menuGlowOverride else cfg.menuGlow
      menuGlowOverride = not cur
    else
      menuGlowOverride = args.enabled == true
    end
    writeWaveState()
  elseif action == "set_panel_glow" then
    if args.enabled == nil then
      local cur = if panelGlowOverride ~= nil then panelGlowOverride else cfg.panelGlow
      panelGlowOverride = not cur
    else
      panelGlowOverride = args.enabled == true
    end
    writeWaveState()
  elseif action == "clear_previews" then
    demoWorkingCount = nil
    demoWorkingFamilies = nil
    demoInputItem = nil
    previewAnimWork = nil
    previewColorMode = nil
    menuGlowOverride = nil
    panelGlowOverride = nil
    dismissFinishPulse()
    publishLiveAndInput(cfg)
    writeWaveState()
  elseif action == "dismiss_finish" then
    dismissFinishPulse()
    writeWaveState()
  elseif action == "clean_url" then
    local clip = noctalia.clipboardText()
    local cleaned, changed = common.cleanUrl(clip)
    if changed then
      noctalia.copyToClipboard(cleaned, "text/plain")
      noctalia.osd.show("link", "Cleaned URL")
    else
      noctalia.osd.show("link", "URL already clean")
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
  elseif action == "gaming_set_pref" then
    local k = tostring(args.key or "")
    if k ~= "" then
      gamingOverrides[k] = args.value
      saveGamingPrefs()
      publishGamingStatus()
    end
  elseif action == "gaming_reset_prefs" then
    gamingOverrides = {}
    saveGamingPrefs()
    publishGamingStatus()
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
    if shelfOverlayOpen then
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

-- ── Clipboard automation ─────────────────────────────────────────────────────

local function tickClipboard(now: number)
  local cfg = readCfg()
  if not cfg.autoCleanUrl and cfg.clipClearSec <= 0 then
    return
  end
  local clip = noctalia.clipboardText() or ""
  if clip ~= lastClipboardSeen then
    lastClipboardSeen = clip
    lastClipboardChangedMs = now
    if cfg.autoCleanUrl and clip ~= "" then
      local cleaned, changed = common.cleanUrl(clip)
      if changed then
        lastClipboardSeen = cleaned
        noctalia.copyToClipboard(cleaned, "text/plain")
        noctalia.osd.show("link", "Cleaned URL")
      end
    end
  elseif cfg.clipClearSec > 0 and clip ~= "" and lastClipboardChangedMs > 0 then
    if now - lastClipboardChangedMs >= cfg.clipClearSec * 1000 then
      lastClipboardSeen = ""
      lastClipboardChangedMs = 0
      noctalia.copyToClipboard("", "text/plain")
      noctalia.osd.show("clipboard", "Clipboard cleared", { inactive = true })
    end
  end
end

-- ── Lifecycle callbacks ──────────────────────────────────────────────────────

function update()
  local now = noctalia.nowMs()
  local cfg = readCfg()

  if activeFinish ~= nil and now >= (activeFinish.expiresAtMs or 0) then
    dismissFinishPulse()
  end

  if pillEvent ~= nil and now >= pillEvent.expiresAtMs then
    setPillEvent(nil)
  end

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

  tickClipboard(now)
end

function onConfigChanged()
  local cfg = readCfg()
  previewAnimWork = nil
  previewColorMode = nil
  menuGlowOverride = nil
  panelGlowOverride = nil
  local newPluginGaming = pluginGamingPrefs(cfg)
  local ovChanged = false
  for _, k in ipairs(GAMING_PREF_KEYS) do
    if newPluginGaming[k] ~= lastPluginGamingCfg[k] and gamingOverrides[k] ~= nil then
      gamingOverrides[k] = nil
      ovChanged = true
    end
  end
  lastPluginGamingCfg = newPluginGaming
  if ovChanged then
    saveGamingPrefs()
  end
  publishGamingStatus()
  publishLiveAndInput(cfg)
  writeWaveState()
  ensurePillEvents()
  if cfg.fanProfileDefault ~= fanProfile and fanProfile == "auto" and cfg.fanProfileDefault ~= "auto" then
    applyFanProfile(cfg.fanProfileDefault, false)
  end
  if cfg.agentsEnabled then
    pollAgentsFast()
  end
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
  elseif event == "preview-anim" then
    handleCommand("preview_anim", { anim = noctalia.string.trim(tostring(payload or "")) })
  elseif event == "preview-color-mode" then
    handleCommand("preview_color_mode", { mode = noctalia.string.trim(tostring(payload or "")) })
  elseif event == "clear-previews" then
    handleCommand("clear_previews", {})
  elseif event == "dismiss" then
    handleCommand("dismiss_finish", {})
  elseif event == "clean-url" then
    handleCommand("clean_url", {})
  elseif event == "keep-awake" then
    if payload == "stop" or payload == "off" then
      handleCommand("keep_awake_stop", {})
    elseif payload == "toggle" or payload == "" then
      handleCommand("keep_awake_toggle", {})
    else
      handleCommand("keep_awake_start", { minutes = tonumber(payload) or 0 })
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
      local prev = noctalia.state.get("hub_requested_tab")
      local seq = (if type(prev) == "table" and type(prev.seq) == "number" then prev.seq else 0) + 1
      noctalia.state.set("hub_requested_tab", { seq = seq, tab = tab })
    end
  end
end

function onExit(_signal, _reason)
  stopKeepAwake()
  stopGamingAwake()
  stopFanHelper()
  if type(noctalia.layer) == "table" then
    noctalia.layer.hide("shelf_card")
    noctalia.layer.hide("shelf_strip")
  end
end

-- ── Boot ─────────────────────────────────────────────────────────────────────

noctalia.setUpdateInterval(1000)
loadShelfPrefs()
loadShelf()
publishShelfOverlay()
configureShelfStripLayer()
ensureShelfSyncDaemon()
loadGamingPrefs()
publishKeepAwake()
publishGamingStatus()
local bootCfg = readCfg()
publishLiveAndInput(bootCfg)
noctalia.state.set("pill_event", nil)
ensureWaveCompanion()
ensurePillEvents()
probeFanStatus()

noctalia.runAsync({ "sh", "-c", 'readlink -f "$(command -v python3)"' }, function(res)
  if res.exitCode == 0 and res.stdout then
    local p = noctalia.string.trim(res.stdout)
    if p ~= "" then
      gamingPython = p
    end
  end
  refreshGamingStatus()
end, 4000)

if bootCfg.agentsEnabled then
  pollAgentsFast()
  pollAgentsFull()
end
if bootCfg.fanEnabled and bootCfg.fanProfileDefault ~= "auto" then
  applyFanProfile(bootCfg.fanProfileDefault, false)
end
