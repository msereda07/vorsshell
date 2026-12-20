--!nonstrict
-- Hardware / System tab view: Live telemetry (Noctalia native systemStats + GPU),
-- Fan Control with profiles & per-fan manual override (sys-fanctl), NVIDIA GPU
-- Tuning & OpenRGB Lighting (sys-gcc), Monitor DDC/CI, and Public IP / Speedtest.

local common = require("./common.luau")
local ui_h = require("./ui_helpers.luau")

local M = {}

local FAN_PROFILES = {
  { label = "Auto", value = "auto" },
  { label = "Silent", value = "silent" },
  { label = "Balanced", value = "balanced" },
  { label = "Perf", value = "performance" },
  { label = "Full", value = "full" },
}

local GAMING_FAN_OPTIONS = {
  { label = "Keep", value = "unchanged" },
  { label = "Balanced", value = "balanced" },
  { label = "Perf", value = "performance" },
  { label = "Full", value = "full" },
}

local GAMING_DOCKER_OPTIONS = {
  { label = "Keep", value = "off" },
  { label = "Containers", value = "containers" },
  { label = "Service", value = "service" },
}

local function optionIndex(list: { { label: string, value: string } }, val: string): number
  for i, p in ipairs(list) do
    if p.value == val then
      return i - 1
    end
  end
  return 0
end

local function listHas(list: any, target: string): boolean
  if type(list) ~= "table" then
    return false
  end
  for _, v in ipairs(list) do
    if tostring(v) == target then
      return true
    end
  end
  return false
end

local function profileIndex(name: string): number
  return optionIndex(FAN_PROFILES, name)
end

function M.create(onRedraw: () -> ())
  local pluginDir = noctalia.pluginDir() or "."
  local sysGcc = pluginDir .. "/scripts/sys-gcc"

  local state = {
    fan = noctalia.state.get("fan_status") or { available = false, profile = "auto", channels = {}, manualOverrides = {} },
    gaming = noctalia.state.get("gaming_status") or { active = false, busy = false, applied = {}, warnings = {}, error = "", caps = {}, prefs = {} },
    gamingConfigOpen = false,
    fanManualOpen = false,
    fanDraft = {} :: { [string]: number },
    cpuHist = { 0.05, 0.05, 0.05, 0.05 } :: { number },
    ramHist = { 0.05, 0.05, 0.05, 0.05 } :: { number },
    gpu = nil :: { [string]: any }?,
    gpuErr = "",
    gpuPower = 0,
    gpuCore = 0,
    gpuMem = 0,
    gpuFan = -1,
    rgb = nil :: { [string]: any }?,
    rgbColor = "#0A84FF",
    rgbModeIdx = 0,
    rgbBri = 80,
    rgbSpd = 50,
    ddc = nil :: { [string]: any }?,
    ddcBusy = false,
    publicIp = "",
    ipBusy = false,
    speedtest = nil :: { dl: number, ul: number, ping: number, server: string }?,
    speedBusy = false,
    speedErr = "",
  }

  noctalia.state.watch("fan_status", function(v)
    if type(v) == "table" then
      state.fan = v
      onRedraw()
    end
  end)

  noctalia.state.watch("gaming_status", function(v)
    if type(v) == "table" then
      state.gaming = v
      onRedraw()
    end
  end)

  local function pushHist(list: { number }, val: number)
    table.insert(list, common.clamp(val, 0.02, 1.0))
    while #list > 24 do
      table.remove(list, 1)
    end
  end

  local function fetchPublicIp()
    if state.ipBusy then
      return
    end
    state.ipBusy = true
    noctalia.http({ url = "https://api.ipify.org?format=json", method = "GET" }, function(res)
      state.ipBusy = false
      if res.ok and res.body then
        local d = noctalia.json.decode(res.body)
        if type(d) == "table" and type(d.ip) == "string" then
          state.publicIp = d.ip
          onRedraw()
        end
      end
    end)
  end

  local function runSpeedtest()
    if state.speedBusy or not noctalia.commandExists("speedtest-cli") then
      return
    end
    state.speedBusy = true
    state.speedErr = ""
    onRedraw()
    noctalia.runAsync({ "speedtest-cli", "--json" }, function(res)
      state.speedBusy = false
      if res.exitCode == 0 and res.stdout then
        local d = noctalia.json.decode(res.stdout)
        if type(d) == "table" then
          local srv = if type(d.server) == "table" then tostring(d.server.sponsor or d.server.name or "") else ""
          state.speedtest = {
            dl = (tonumber(d.download) or 0) / 1e6,
            ul = (tonumber(d.upload) or 0) / 1e6,
            ping = tonumber(d.ping) or 0,
            server = srv,
          }
          onRedraw()
          return
        end
      end
      state.speedErr = "Speedtest failed"
      onRedraw()
    end, 55000)
  end

  local function refreshGpu()
    if noctalia.getConfig("gpu_control_enabled") == false then
      return
    end
    noctalia.runAsync({ "python3", "-I", sysGcc, "gpu" }, function(res)
      if res.exitCode == 0 and res.stdout then
        local d = noctalia.json.decode(res.stdout)
        if type(d) == "table" then
          if d.ok == false or d.error then
            state.gpuErr = tostring(d.error or "Unavailable")
            state.gpu = nil
          else
            state.gpu = d
            state.gpuErr = ""
            local pwr = if type(d.power) == "table" then d.power else {}
            local core = if type(d.core) == "table" then d.core else {}
            local mem = if type(d.mem) == "table" then d.mem else {}
            state.gpuPower = math.floor((tonumber(pwr.cur) or tonumber(pwr.def) or 0) + 0.5)
            state.gpuCore = math.floor((tonumber(core.cur) or 0) + 0.5)
            state.gpuMem = math.floor((tonumber(mem.cur) or 0) + 0.5)
            local f0 = if type(d.fans) == "table" then d.fans[1] else nil
            state.gpuFan = if type(f0) == "table" and f0.manual == true then math.floor(tonumber(f0.target) or 50) else -1
          end
          onRedraw()
        end
      end
    end, 6000)

    noctalia.runAsync({ "python3", "-I", sysGcc, "rgb" }, function(res)
      if res.exitCode == 0 and res.stdout then
        local d = noctalia.json.decode(res.stdout)
        if type(d) == "table" and type(d.devices) == "table" and #d.devices > 0 then
          state.rgb = d
          onRedraw()
        end
      end
    end, 6000)
  end

  local function refreshDdc()
    if noctalia.getConfig("ddc_control_enabled") == false or state.ddcBusy then
      return
    end
    state.ddcBusy = true
    noctalia.runAsync({ "python3", "-I", sysGcc, "ddc" }, function(res)
      state.ddcBusy = false
      if res.exitCode == 0 and res.stdout then
        local d = noctalia.json.decode(res.stdout)
        if type(d) == "table" then
          state.ddc = d
          onRedraw()
        end
      end
    end, 12000)
  end

  local api = {}

  function api.onOpen()
    noctalia.setGpuMonitoring(true)
    common.sendServiceCmd("fan_refresh")
    common.sendServiceCmd("gaming_refresh")
    refreshGpu()
    refreshDdc()
    if state.publicIp == "" then
      fetchPublicIp()
    end
  end

  function api.onClose()
    noctalia.setGpuMonitoring(false)
  end

  function api.tick()
    local s = noctalia.systemStats()
    if type(s) == "table" then
      if type(s.cpu) == "table" then
        pushHist(state.cpuHist, (tonumber(s.cpu.usagePercent) or 0) / 100.0)
      end
      if type(s.ram) == "table" then
        pushHist(state.ramHist, (tonumber(s.ram.usagePercent) or 0) / 100.0)
      end
    end
  end

  function api.headerActions()
    return {
      ui.button({
        key = "sys-refresh",
        glyph = "refresh",
        glyphSize = 15,
        variant = "ghost",
        controlSize = "sm",
        tooltip = "Refresh hardware sensors",
        onClick = function()
          common.sendServiceCmd("fan_refresh")
          common.sendServiceCmd("gaming_refresh")
          refreshGpu()
          refreshDdc()
          fetchPublicIp()
        end,
      }),
    }
  end

  function api.subtitle(): string
    local s = noctalia.systemStats()
    if type(s) == "table" and type(s.cpu) == "table" then
      local cpu = math.floor((tonumber(s.cpu.usagePercent) or 0) + 0.5)
      local ram = if type(s.ram) == "table" then math.floor((tonumber(s.ram.usagePercent) or 0) + 0.5) else 0
      return string.format("CPU %d%% · RAM %d%% · Fans, GPU & DDC", cpu, ram)
    end
    return "Live telemetry, fans, GPU tuning & monitor DDC"
  end

  function api.build()
    local sections = {}
    local stats = noctalia.systemStats()

    -- ── Gaming Mode Card ──
    do
      local gm = if type(state.gaming) == "table" then state.gaming else {}
      local gActive = gm.active == true
      local gBusy = gm.busy == true
      local gPrefs = if type(gm.prefs) == "table" then gm.prefs else {}
      local gCaps = if type(gm.caps) == "table" then gm.caps else {}
      local dkCaps = if type(gCaps.docker) == "table" then gCaps.docker else {}
      local cpuCaps = if type(gCaps.cpuGovernor) == "table" then gCaps.cpuGovernor else {}
      local ppCaps = if type(gCaps.powerProfiles) == "table" then gCaps.powerProfiles else {}

      local fanSel = if gPrefs.fanProfile == nil then "performance" elseif gPrefs.fanProfile == "" then "unchanged" else tostring(gPrefs.fanProfile)
      local dkSel = tostring(if gPrefs.docker ~= nil then gPrefs.docker else "containers")
      local animSel = gPrefs.stopAnimations ~= false
      local blurSel = gPrefs.disableBlur ~= false
      local dndSel = gPrefs.dnd ~= false
      local awakeSel = gPrefs.keepAwake ~= false
      local widSel = gPrefs.hideDesktopWidgets == true
      local rgbSel = gPrefs.gpuRgbOff == true
      local govSel = tostring(gPrefs.cpuGovernor or "unchanged")
      local ppSel = tostring(gPrefs.powerProfile or "unchanged")

      local summaryText = ""
      if gActive then
        local app = if type(gm.applied) == "table" then gm.applied else {}
        summaryText = if #app > 0 then table.concat(app, "  ·  ") else "Active"
      else
        local planned = {}
        if fanSel ~= "" and fanSel ~= "unchanged" then
          table.insert(planned, "fans → " .. fanSel)
        end
        if dkSel == "containers" then
          local n = tonumber(dkCaps.runningContainers)
          if n ~= nil then
            table.insert(planned, string.format("stop %d Docker container%s", n, if n == 1 then "" else "s"))
          else
            table.insert(planned, "stop Docker containers")
          end
        elseif dkSel == "service" then
          table.insert(planned, "stop Docker service")
        end
        if animSel then table.insert(planned, "animations off") end
        if blurSel then table.insert(planned, "blur & shadows off") end
        if dndSel then table.insert(planned, "DND") end
        if awakeSel then table.insert(planned, "keep awake") end
        if widSel then table.insert(planned, "hide widgets") end
        if govSel ~= "" and govSel ~= "unchanged" then table.insert(planned, "CPU " .. govSel) end
        if ppSel ~= "" and ppSel ~= "unchanged" then table.insert(planned, "power " .. ppSel) end
        if rgbSel then table.insert(planned, "GPU RGB off") end
        if tostring(gPrefs.stopServices or "") ~= "" then table.insert(planned, "stop services") end
        if tostring(gPrefs.closeApps or "") ~= "" then table.insert(planned, "close apps") end
        summaryText = if #planned > 0 then ("Will: " .. table.concat(planned, " · ")) else "No tweaks enabled — click Configure or Plugin Settings"
      end

      local btnText = if gBusy
        then (if gActive then "Restoring…" else "Applying…")
        else (if gActive then "Turn Off Gaming Mode" else "Enable Gaming Mode")

      local gmChildren = {
        ui.row({ align = "center", gap = 6 }, {
          ui.button({
            key = "gm-toggle-btn",
            text = btnText,
            glyph = "device-gamepad-2",
            glyphSize = 15,
            variant = if gActive then "primary" else "secondary",
            controlSize = "sm",
            flexGrow = 1,
            enabled = not gBusy,
            onClick = function()
              common.sendServiceCmd("gaming_toggle")
            end,
          }),
          ui.button({
            key = "gm-cfg-btn",
            glyph = "adjustments",
            glyphSize = 15,
            variant = if state.gamingConfigOpen then "secondary" else "ghost",
            controlSize = "sm",
            tooltip = "Configure Gaming Mode tweaks",
            onClick = function()
              state.gamingConfigOpen = not state.gamingConfigOpen
              onRedraw()
            end,
          }),
        }),
        ui.label({
          key = "gm-summary",
          text = summaryText,
          fontSize = 12,
          color = if gActive then "on_surface" else "on_surface_variant",
        }),
      }

      if type(gm.error) == "string" and gm.error ~= "" then
        table.insert(gmChildren, ui.label({
          key = "gm-err",
          text = gm.error,
          fontSize = 11,
          color = "error",
        }))
      end
      if type(gm.warnings) == "table" and #gm.warnings > 0 then
        table.insert(gmChildren, ui.label({
          key = "gm-warn",
          text = table.concat(gm.warnings, "\n"),
          fontSize = 11,
          color = "tertiary",
        }))
      end

      if state.gamingConfigOpen then
        local function prefBtn(key: string, label: string, active: boolean, prefKey: string, nextVal: any, tooltip: string?)
          return ui.button({
            key = key,
            text = label,
            variant = if active then "primary" else "secondary",
            controlSize = "sm",
            flexGrow = 1,
            tooltip = tooltip,
            onClick = function()
              common.sendServiceCmd("gaming_set_pref", { key = prefKey, value = nextVal })
            end,
          })
        end

        local dkHint = if dkCaps.installed == true
          then (if dkCaps.canContainers == true then (tostring(dkCaps.runningContainers or 0) .. " running") else "no user socket")
            .. (if dkCaps.serviceActive == true then ", service active" else ", service stopped")
          else "not installed"

        local extraRow = {}
        if listHas(cpuCaps.available, "performance") then
          local govTip = if cpuCaps.writable == true
            then "Set cpufreq scaling_governor to performance"
            else "Set cpufreq scaling_governor to performance (uses pkexec)"
          table.insert(extraRow, prefBtn("gm-p-gov", "CPU Perf" .. (if cpuCaps.writable == true then "" else " (pkexec)"), govSel == "performance", "cpuGovernor", if govSel == "performance" then "unchanged" else "performance", govTip))
        end
        if listHas(ppCaps.available, "performance") then
          table.insert(extraRow, prefBtn("gm-p-pp", "Power Perf", ppSel == "performance", "powerProfile", if ppSel == "performance" then "unchanged" else "performance", "Switch powerprofilesctl to performance"))
        end
        if type(state.rgb) == "table" and type(state.rgb.devices) == "table" and #state.rgb.devices > 0 then
          table.insert(extraRow, prefBtn("gm-p-rgb", "GPU RGB Off", rgbSel, "gpuRgbOff", not rgbSel, "Turn OpenRGB GPU lighting off while gaming"))
        end

        local cfgNodes = {
          ui.column({ gap = 4 }, {
            ui.label({
              text = "Cooling profile" .. (if gActive then " (applies next toggle)" else ""),
              fontSize = 11,
              color = "on_surface_variant",
            }),
            ui.segmented({
              key = "gm-fan-seg",
              options = GAMING_FAN_OPTIONS,
              selectedIndex = optionIndex(GAMING_FAN_OPTIONS, fanSel),
              onChange = function(_idx, val)
                common.sendServiceCmd("gaming_set_pref", { key = "fanProfile", value = tostring(val) })
              end,
            }),
          }),
          ui.column({ gap = 4 }, {
            ui.label({
              text = "Docker (" .. dkHint .. ")",
              fontSize = 11,
              color = "on_surface_variant",
            }),
            ui.segmented({
              key = "gm-dk-seg",
              options = GAMING_DOCKER_OPTIONS,
              selectedIndex = optionIndex(GAMING_DOCKER_OPTIONS, dkSel),
              onChange = function(_idx, val)
                common.sendServiceCmd("gaming_set_pref", { key = "docker", value = tostring(val) })
              end,
            }),
          }),
          ui.row({ gap = 6 }, {
            prefBtn("gm-p-anim", "Animations Off", animSel, "stopAnimations", not animSel, "Disable Umbriel & Noctalia animations"),
            prefBtn("gm-p-blur", "Blur/Shadow Off", blurSel, "disableBlur", not blurSel, "Disable Umbriel compositor blur & shadows"),
          }),
          ui.row({ gap = 6 }, {
            prefBtn("gm-p-dnd", "Do Not Disturb", dndSel, "dnd", not dndSel, "Silence Noctalia notifications"),
            prefBtn("gm-p-awake", "Keep Awake", awakeSel, "keepAwake", not awakeSel, "Hold systemd-inhibit idle/sleep lock"),
            prefBtn("gm-p-wid", "Hide Widgets", widSel, "hideDesktopWidgets", not widSel, "Hide Noctalia desktop widgets while gaming"),
          }),
        }
        if #extraRow > 0 then
          table.insert(cfgNodes, ui.row({ gap = 6 }, extraRow))
        end
        table.insert(cfgNodes, ui.row({ align = "center", gap = 8 }, {
          ui.label({
            text = "Services, apps to close & custom commands:",
            fontSize = 11,
            color = "on_surface_variant",
            flexGrow = 1,
          }),
          ui.button({
            key = "gm-open-settings",
            text = "Plugin Settings",
            glyph = "settings",
            glyphSize = 12,
            variant = "ghost",
            controlSize = "sm",
            onClick = function()
              noctalia.openSettings()
            end,
          }),
        }))

        table.insert(gmChildren, ui.column({
          key = "gm-cfg-box",
          gap = 8,
          padding = 10,
          radius = ui_h.metrics().itemRadius,
          fill = "surface_container_high/0.65",
        }, cfgNodes))
      end

      table.insert(sections, ui_h.card("Gaming Mode", {
        key = "sys-gaming",
        glyph = "device-gamepad-2",
        glyphColor = if gActive then "primary" else "on_surface_variant",
        right = ui_h.badge(
          if gActive then "ON" else "OFF",
          if gActive then "primary_container" else "surface_container_high",
          if gActive then "primary" else "on_surface_variant"
        ),
      }, gmChildren))
    end

    -- ── Live Telemetry Card ──
    local telChildren = {}
    if type(stats) == "table" then
      local cpu = stats.cpu or {}
      local ram = stats.ram or {}
      local gpu = stats.gpu or {}
      local net = stats.net or {}

      local cpuPct = common.clamp((tonumber(cpu.usagePercent) or 0) / 100.0, 0, 1)
      local ramPct = common.clamp((tonumber(ram.usagePercent) or 0) / 100.0, 0, 1)
      local gpuPct = if gpu.usagePercent ~= nil then common.clamp((tonumber(gpu.usagePercent) or 0) / 100.0, 0, 1) else nil

      local gauges = {
        ui.row({ key = "g-cpu", align = "center", gap = 10, flexGrow = 1 }, {
          ui.ring({ progress = cpuPct, fill = "primary", track = "surface_container_highest", thickness = 4, width = 34, height = 34 }),
          ui.column({ gap = 1 }, {
            ui.label({ text = "CPU " .. tostring(math.floor(cpuPct * 100 + 0.5)) .. "%", fontSize = 13, fontWeight = "semibold" }),
            ui.label({
              text = if cpu.tempC ~= nil then string.format("%.0f°C", cpu.tempC) else "—",
              fontSize = 11,
              color = "on_surface_variant",
            }),
          }),
        }),
        ui.row({ key = "g-ram", align = "center", gap = 10, flexGrow = 1 }, {
          ui.ring({ progress = ramPct, fill = "secondary", track = "surface_container_highest", thickness = 4, width = 34, height = 34 }),
          ui.column({ gap = 1 }, {
            ui.label({ text = "RAM " .. tostring(math.floor(ramPct * 100 + 0.5)) .. "%", fontSize = 13, fontWeight = "semibold" }),
            ui.label({
              text = string.format("%.1f / %.0fG", (tonumber(ram.usedMb) or 0) / 1024, (tonumber(ram.totalMb) or 0) / 1024),
              fontSize = 11,
              color = "on_surface_variant",
            }),
          }),
        }),
      }
      if gpuPct ~= nil then
        table.insert(gauges, ui.row({ key = "g-gpu", align = "center", gap = 10, flexGrow = 1 }, {
          ui.ring({ progress = gpuPct, fill = "tertiary", track = "surface_container_highest", thickness = 4, width = 34, height = 34 }),
          ui.column({ gap = 1 }, {
            ui.label({ text = "GPU " .. tostring(math.floor(gpuPct * 100 + 0.5)) .. "%", fontSize = 13, fontWeight = "semibold" }),
            ui.label({
              text = if gpu.tempC ~= nil then string.format("%.0f°C", gpu.tempC) else "—",
              fontSize = 11,
              color = "on_surface_variant",
            }),
          }),
        }))
      end

      table.insert(telChildren, ui.row({ align = "center", gap = 10 }, gauges))
      table.insert(telChildren, ui.graph({
        key = "sys-graph",
        values = state.cpuHist,
        values2 = state.ramHist,
        color = "primary",
        color2 = "secondary",
        lineWidth = 2,
        fillOpacity = 0.18,
        height = 42,
      }))
      table.insert(telChildren, ui_h.metricRow(
        "Network",
        "↓ " .. common.formatRate(net.rxBytesPerSec) .. "   ↑ " .. common.formatRate(net.txBytesPerSec),
        "on_surface",
        "m-net"
      ))
      local mounts = noctalia.diskMounts()
      if type(mounts) == "table" and #mounts > 0 then
        local rootDisk = noctalia.diskStats(mounts[1].path)
        if type(rootDisk) == "table" then
          table.insert(telChildren, ui_h.metricRow(
            "Disk (" .. tostring(mounts[1].path) .. ")",
            string.format("%.0f%% · %s free", tonumber(rootDisk.usagePercent) or 0, common.formatBytes(rootDisk.availableBytes)),
            "on_surface",
            "m-disk"
          ))
        end
      end
    else
      table.insert(telChildren, ui.label({ text = "System monitor is disabled in Noctalia config.", fontSize = 13, color = "on_surface_variant" }))
    end
    table.insert(sections, ui_h.card("System Overview", { key = "sys-overview", glyph = "cpu" }, telChildren))

    -- ── Fan Control Card ──
    if noctalia.getConfig("fan_control_enabled") ~= false then
      local fanChildren = {}
      local curProf = tostring(state.fan.profile or "auto")
      table.insert(fanChildren, ui.segmented({
        key = "fan-prof-seg",
        options = FAN_PROFILES,
        selectedIndex = profileIndex(curProf),
        onChange = function(_idx, val)
          state.fanDraft = {}
          common.sendServiceCmd("fan_profile", { profile = tostring(val) })
        end,
      }))
      if state.fan.failsafe == true then
        table.insert(fanChildren, ui_h.badge("FAILSAFE ACTIVE — 100% FAN SPEED", "error_container", "error"))
      end
      local chans = if type(state.fan.channels) == "table" then state.fan.channels else {}
      local overrides = if type(state.fan.manualOverrides) == "table" then state.fan.manualOverrides else {}
      if #chans == 0 then
        table.insert(fanChildren, ui.label({
          text = if state.fan.message and state.fan.message ~= "" then tostring(state.fan.message) else "No PWM fan channels detected.",
          fontSize = 12,
          color = "on_surface_variant",
        }))
      else
        for i, ch in ipairs(chans) do
          local cid = tostring(ch.id or ("pwm" .. tostring(i)))
          local pct = tonumber(ch.pct) or 0
          local rpm = tonumber(ch.rpm) or 0
          local ov = overrides[cid]
          local perm = if ch.writable == false then " (pkexec)" else ""
          local tag = if ov ~= nil then (" · Manual " .. tostring(ov) .. "%") else ""
          local rowNodes = {
            ui_h.metricRow(
              cid .. perm .. tag,
              string.format("%d%% · %d RPM", pct, rpm),
              if ov ~= nil then "primary" else "on_surface"
            ),
            ui.progress({
              progress = common.clamp(pct / 100.0, 0, 1),
              fill = "primary",
              track = "surface_container_highest",
              height = 5,
              radius = 3,
            }),
          }
          if state.fanManualOpen then
            local draftVal = state.fanDraft[cid] or (tonumber(ov) or math.max(30, pct))
            table.insert(rowNodes, ui.row({ align = "center", gap = 6 }, {
              ui.slider({
                key = "fan-man-sl-" .. cid,
                min = 25,
                max = 100,
                step = 5,
                value = common.clamp(draftVal, 25, 100),
                flexGrow = 1,
                controlSize = "sm",
                onChange = function(v)
                  state.fanDraft[cid] = math.floor((tonumber(v) or draftVal) + 0.5)
                  onRedraw()
                end,
                onDragEnd = function(v)
                  local nv = math.floor((tonumber(v) or draftVal) + 0.5)
                  state.fanDraft[cid] = nv
                  common.sendServiceCmd("fan_manual", { id = cid, pct = nv })
                end,
              }),
              if ov ~= nil then ui.button({
                key = "fan-man-rst-" .. cid,
                text = "Auto",
                variant = "ghost",
                controlSize = "sm",
                onClick = function()
                  state.fanDraft[cid] = nil
                  common.sendServiceCmd("fan_manual", { id = cid, pct = -1 })
                end,
              }) else ui.label({ text = tostring(draftVal) .. "%", fontSize = 11, color = "on_surface_variant", width = 34, textAlign = "end" }),
            }))
          end
          table.insert(fanChildren, ui.column({ key = "fan-" .. cid, gap = 3 }, rowNodes))
        end
        table.insert(fanChildren, ui.row({ gap = 6 }, {
          ui.button({
            key = "fan-manual-tog",
            text = if state.fanManualOpen then "Hide Manual Sliders" else "Per-Fan Manual %",
            glyph = "adjustments",
            glyphSize = 13,
            variant = "ghost",
            controlSize = "sm",
            onClick = function()
              state.fanManualOpen = not state.fanManualOpen
              onRedraw()
            end,
          }),
        }))
      end
      table.insert(sections, ui_h.card("Fan Control", {
        key = "sys-fans",
        glyph = "propeller",
        right = ui_h.badge(string.upper(curProf)),
      }, fanChildren))
    end

    -- ── NVIDIA GPU Tuning & OpenRGB Lighting Card ──
    if noctalia.getConfig("gpu_control_enabled") ~= false then
      if type(state.gpu) == "table" then
        local g = state.gpu
        local pwr = if type(g.power) == "table" then g.power else {}
        local core = if type(g.core) == "table" then g.core else {}
        local mem = if type(g.mem) == "table" then g.mem else {}
        local f0 = if type(g.fans) == "table" then g.fans[1] else nil
        local pMin = math.floor((tonumber(pwr.min) or 100) + 0.5)
        local pMax = math.max(pMin + 10, math.floor((tonumber(pwr.max) or 350) + 0.5))
        local cMin = math.max(-250, math.floor(tonumber(core.min) or -200))
        local cMax = math.min(300, math.floor(tonumber(core.max) or 250))
        local mMin = math.max(-500, math.floor(tonumber(mem.min) or -500))
        local mMax = math.min(1500, math.floor(tonumber(mem.max) or 1500))
        local fanStr = if type(f0) == "table" and f0.pct ~= nil then (tostring(f0.pct) .. "%") else "—"
        local gpuChildren = {
          ui_h.metricRow("Power / Temp", string.format("%.0fW · %.0f°C · Fan %s", tonumber(pwr.draw) or 0, tonumber(g.temp) or 0, fanStr)),
          ui.column({ gap = 4 }, {
            ui_h.metricRow("Power Limit", string.format("%d W", state.gpuPower)),
            ui.slider({
              key = "gpu-pwr-sl",
              min = pMin,
              max = pMax,
              step = 5,
              value = common.clamp(state.gpuPower, pMin, pMax),
              controlSize = "sm",
              onChange = function(v)
                state.gpuPower = math.floor((tonumber(v) or pMin) + 0.5)
                onRedraw()
              end,
            }),
          }),
          ui.column({ gap = 4 }, {
            ui_h.metricRow("Core Offset", string.format("%+d MHz", state.gpuCore)),
            ui.slider({
              key = "gpu-core-sl",
              min = cMin,
              max = cMax,
              step = 15,
              value = common.clamp(state.gpuCore, cMin, cMax),
              controlSize = "sm",
              onChange = function(v)
                state.gpuCore = math.floor((tonumber(v) or 0) + 0.5)
                onRedraw()
              end,
            }),
          }),
          ui.column({ gap = 4 }, {
            ui_h.metricRow("Memory Offset", string.format("%+d MHz", state.gpuMem)),
            ui.slider({
              key = "gpu-mem-sl",
              min = mMin,
              max = mMax,
              step = 50,
              value = common.clamp(state.gpuMem, mMin, mMax),
              controlSize = "sm",
              onChange = function(v)
                state.gpuMem = math.floor((tonumber(v) or 0) + 0.5)
                onRedraw()
              end,
            }),
          }),
          ui.row({ gap = 8 }, {
            ui.button({
              key = "gpu-apply",
              text = "Apply Tuning",
              glyph = "check",
              variant = "primary",
              controlSize = "sm",
              flexGrow = 1,
              onClick = function()
                local argv = {
                  "pkexec", "python3", "-I", sysGcc, "gpu-set",
                  "power=" .. tostring(state.gpuPower),
                  "core=" .. tostring(state.gpuCore),
                  "mem=" .. tostring(state.gpuMem),
                }
                noctalia.runAsync(argv, function(r)
                  if r.exitCode == 0 then
                    noctalia.osd.show("cpu", "GPU tuning applied")
                    refreshGpu()
                  else
                    noctalia.notifyError("GPU Tuning", r.stderr or "Failed to apply settings")
                  end
                end, 15000)
              end,
            }),
            ui.button({
              key = "gpu-reset",
              text = "Reset",
              variant = "outline",
              controlSize = "sm",
              onClick = function()
                noctalia.runAsync({ "pkexec", "python3", "-I", sysGcc, "gpu-set", "power=0", "core=0", "mem=0", "fan=-1" }, function(r)
                  if r.exitCode == 0 then
                    noctalia.osd.show("cpu", "GPU defaults restored")
                    refreshGpu()
                  end
                end, 15000)
              end,
            }),
          }),
        }
        table.insert(sections, ui_h.card(tostring(g.name or "NVIDIA GPU Tuning"), {
          key = "sys-gpu",
          glyph = "flame",
        }, gpuChildren))
      end

      if type(state.rgb) == "table" and type(state.rgb.devices) == "table" and #state.rgb.devices > 0 then
        local dev = state.rgb.devices[1]
        local modes = { "Off" }
        for _, m in ipairs(dev.modes or {}) do
          table.insert(modes, tostring(m))
        end
        table.insert(sections, ui_h.card("GPU Lighting (OpenRGB)", {
          key = "sys-rgb",
          glyph = "palette",
          right = ui_h.badge(tostring(dev.name or "GPU")),
        }, {
          ui.select({
            key = "rgb-mode",
            options = modes,
            selectedIndex = common.clamp(state.rgbModeIdx, 0, #modes - 1),
            controlSize = "sm",
            onChange = function(idx)
              state.rgbModeIdx = tonumber(idx) or 0
              onRedraw()
            end,
          }),
          ui.colorPicker({
            key = "rgb-picker",
            value = state.rgbColor,
            inputs = "hex",
            swatches = { "#0A84FF", "#30D158", "#FF453A", "#BF5AF2", "#FF9F0A", "#64D2FF", "#FFFFFF" },
            onChange = function(c)
              state.rgbColor = c
            end,
            onChangeEnd = function(c)
              state.rgbColor = c
              onRedraw()
            end,
          }),
          ui.button({
            key = "rgb-apply",
            text = "Apply Lighting",
            glyph = "bulb",
            variant = "primary",
            controlSize = "sm",
            onClick = function()
              local modeName = modes[state.rgbModeIdx + 1] or "Static"
              local hex = string.gsub(state.rgbColor, "^#", "")
              noctalia.runAsync({
                "python3", "-I", sysGcc, "rgb-set", modeName, hex, tostring(state.rgbBri), tostring(state.rgbSpd),
              }, function(r)
                if r.exitCode == 0 then
                  noctalia.osd.show("bulb", "GPU RGB: " .. modeName)
                else
                  noctalia.notifyError("GPU RGB", r.stderr or "OpenRGB failed")
                end
              end, 8000)
            end,
          }),
        }))
      end
    end

    -- ── Monitor DDC/CI Card ──
    if noctalia.getConfig("ddc_control_enabled") ~= false and type(state.ddc) == "table" then
      local displays = if type(state.ddc.displays) == "table" then state.ddc.displays else {}
      for di, disp in ipairs(displays) do
        local dChildren = {}
        local sliders = if type(disp.sliders) == "table" then disp.sliders else {}
        for si, sl in ipairs(sliders) do
          local curVal = tonumber(sl.cur) or 50
          local maxVal = math.max(1, tonumber(sl.max) or 100)
          table.insert(dChildren, ui.column({ key = "ddc-sl-" .. tostring(di) .. "-" .. tostring(si), gap = 3 }, {
            ui_h.metricRow(tostring(sl.name or sl.code), tostring(curVal)),
            ui.slider({
              min = 0,
              max = maxVal,
              step = 5,
              value = common.clamp(curVal, 0, maxVal),
              controlSize = "sm",
              onDragEnd = function(v)
                local nv = math.floor((tonumber(v) or curVal) + 0.5)
                sl.cur = nv
                noctalia.runAsync({ "python3", "-I", sysGcc, "ddc-set", tostring(disp.display or di), tostring(sl.code), tostring(nv) })
                onRedraw()
              end,
            }),
          }))
        end
        local choices = if type(disp.choices) == "table" then disp.choices else {}
        for ci, ch in ipairs(choices) do
          local vals = if type(ch.values) == "table" then ch.values else {}
          if #vals > 0 then
            local labels = {}
            local selIdx = 0
            for vi, entry in ipairs(vals) do
              table.insert(labels, tostring(entry.name or entry.v))
              if tonumber(entry.v) == tonumber(ch.cur) then
                selIdx = vi - 1
              end
            end
            table.insert(dChildren, ui.column({ key = "ddc-ch-" .. tostring(di) .. "-" .. tostring(ci), gap = 3 }, {
              ui.label({ text = tostring(ch.name or ch.code), fontSize = 12, color = "on_surface_variant" }),
              ui.select({
                options = labels,
                selectedIndex = selIdx,
                controlSize = "sm",
                onChange = function(idx)
                  local picked = vals[(tonumber(idx) or 0) + 1]
                  if picked ~= nil then
                    ch.cur = picked.v
                    noctalia.runAsync({ "python3", "-I", sysGcc, "ddc-set", tostring(disp.display or di), tostring(ch.code), tostring(picked.v) })
                    onRedraw()
                  end
                end,
              }),
            }))
          end
        end
        if #dChildren > 0 then
          table.insert(sections, ui_h.card(tostring(disp.model or disp.name or ("Monitor " .. tostring(di))), {
            key = "sys-ddc-" .. tostring(di),
            glyph = "device-desktop",
          }, dChildren))
        end
      end
    end

    -- ── Network, Public IP & Speedtest Card ──
    local netChildren = {
      ui.row({ align = "center", gap = 8 }, {
        ui.label({ text = "Public IP", fontSize = 13, color = "on_surface_variant", flexGrow = 1 }),
        ui.label({
          text = if state.publicIp ~= "" then state.publicIp elseif state.ipBusy then "Checking…" else "—",
          fontSize = 13,
          fontWeight = "medium",
          color = "on_surface",
        }),
        if state.publicIp ~= "" then ui.button({
          key = "ip-copy",
          glyph = "copy",
          glyphSize = 13,
          variant = "ghost",
          controlSize = "sm",
          tooltip = "Copy public IP",
          onClick = function()
            noctalia.copyToClipboard(state.publicIp, "text/plain")
            noctalia.osd.show("world", "Copied " .. state.publicIp)
          end,
        }) else nil,
      }),
    }
    if state.speedtest ~= nil then
      table.insert(netChildren, ui_h.metricRow(
        "Speedtest" .. (if state.speedtest.server ~= "" then (" (" .. common.truncate(state.speedtest.server, 18) .. ")") else ""),
        string.format("↓ %.0f · ↑ %.0f Mbps · %.0f ms", state.speedtest.dl, state.speedtest.ul, state.speedtest.ping),
        "primary"
      ))
    elseif state.speedErr ~= "" then
      table.insert(netChildren, ui.label({ text = state.speedErr, fontSize = 11, color = "error" }))
    end
    table.insert(netChildren, ui.row({ gap = 6 }, {
      ui.button({
        key = "net-speed-btn",
        text = if state.speedBusy then "Running Speedtest…" else "Run Speedtest",
        glyph = "gauge",
        variant = "secondary",
        controlSize = "sm",
        flexGrow = 1,
        enabled = not state.speedBusy and noctalia.commandExists("speedtest-cli"),
        onClick = runSpeedtest,
      }),
      ui.button({
        key = "net-ip-ref",
        glyph = "refresh",
        glyphSize = 13,
        variant = "outline",
        controlSize = "sm",
        tooltip = "Refresh Public IP",
        onClick = fetchPublicIp,
      }),
    }))
    table.insert(sections, ui_h.card("Network & Speedtest", {
      key = "sys-net",
      glyph = "world",
    }, netChildren))

    return ui.column({ gap = 10 }, sections)
  end

  return api
end

return M
