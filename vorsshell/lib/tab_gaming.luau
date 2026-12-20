--!nonstrict
-- Gaming Mode view: one-click toggle plus its quick configuration.

local common = require("./common.luau")
local ui_h = require("./ui_helpers.luau")

local M = {}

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

function M.create(onRedraw: () -> ())
  local sysGcc = (noctalia.pluginDir() or ".") .. "/scripts/sys-gcc"
  local state = {
    gaming = noctalia.state.get("gaming_status") or { active = false, busy = false, applied = {}, warnings = {}, error = "", caps = {}, prefs = {} },
    gamingConfigOpen = false,
    rgb = nil :: { [string]: any }?,
  }

  noctalia.state.watch("gaming_status", function(v)
    if type(v) == "table" then
      state.gaming = v
      onRedraw()
    end
  end)

  local api = {}

  function api.onOpen()
    state.gaming = noctalia.state.get("gaming_status") or state.gaming
    common.sendServiceCmd("gaming_refresh")
    if state.rgb == nil and noctalia.getConfig("gpu_control_enabled") ~= false then
      noctalia.runAsync({ "python3", "-I", sysGcc, "rgb" }, function(res)
        local d = if res.exitCode == 0 and res.stdout then noctalia.json.decode(res.stdout) else nil
        if type(d) == "table" then
          state.rgb = d
          onRedraw()
        end
      end, 6000)
    end
  end

  function api.isActive(): boolean
    return type(state.gaming) == "table" and state.gaming.active == true
  end

  function api.build()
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

    return ui_h.card("Gaming Mode", {
      key = "sys-gaming",
      glyph = "device-gamepad-2",
      glyphColor = if gActive then "primary" else "on_surface_variant",
      right = ui_h.badge(
        if gActive then "ON" else "OFF",
        if gActive then "primary_container" else "surface_container_high",
        if gActive then "primary" else "on_surface_variant"
      ),
    }, gmChildren)
  end

  return api
end

return M
