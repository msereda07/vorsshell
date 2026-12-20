--!nonstrict
-- Hardware tab view: Fan Control with profiles & per-fan manual override (sys-fanctl),
-- NVIDIA GPU Tuning & OpenRGB Lighting (sys-gcc), and Monitor DDC/CI.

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

local function optionIndex(list: { { label: string, value: string } }, val: string): number
  for i, p in ipairs(list) do
    if p.value == val then
      return i - 1
    end
  end
  return 0
end

local function profileIndex(name: string): number
  return optionIndex(FAN_PROFILES, name)
end

function M.create(onRedraw: () -> ())
  local pluginDir = noctalia.pluginDir() or "."
  local sysGcc = pluginDir .. "/scripts/sys-gcc"

  local state = {
    fan = noctalia.state.get("fan_status") or { available = false, profile = "auto", channels = {}, manualOverrides = {} },
    fanManualOpen = false,
    fanDraft = {} :: { [string]: number },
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
  }

  noctalia.state.watch("fan_status", function(v)
    if type(v) == "table" then
      state.fan = v
      onRedraw()
    end
  end)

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
    common.sendServiceCmd("fan_refresh")
    refreshGpu()
    refreshDdc()
  end

  function api.onClose() end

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
                refreshGpu()
          refreshDdc()
        end,
      }),
    }
  end

  function api.subtitle(): string
    return "Fans " .. tostring(state.fan.profile or "auto") .. " · GPU tuning, lighting & monitors"
  end

  function api.build()
    local sections = {}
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

    return ui.column({ gap = 10 }, sections)
  end

  return api
end

return M
