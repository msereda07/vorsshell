--!nonstrict
-- Utilities tab view: Keep Awake timers, Night Light & Kelvin temperature override,
-- URL Cleaner & Clipboard tools, Text Snippets, Quick System Actions, and Gaming Mode.
-- `section` limits the view to one card (the hub shows one at a time); nil shows all.

local common = require("./common.luau")
local ui_h = require("./ui_helpers.luau")
local gamingMod = require("./tab_gaming.luau")

local M = {}

function M.create(onRedraw: () -> ())
  local state = {
    keepAwake = noctalia.state.get("keep_awake") or { active = false, untilMs = 0, label = "" },
    nl = noctalia.nightlight.state(),
    nlWatchId = nil :: number?,
    tempDraft = 4200,
  }

  noctalia.state.watch("keep_awake", function(v)
    if type(v) == "table" then
      state.keepAwake = v
      onRedraw()
    end
  end)

  local gaming = gamingMod.create(onRedraw)
  local api = {}

  function api.onOpen(section: string?)
    if section == nil or section == "gaming" then
      gaming.onOpen()
    end
    state.keepAwake = noctalia.state.get("keep_awake") or state.keepAwake
    state.nl = noctalia.nightlight.state()
    if state.nl.currentTemperature and state.nl.currentTemperature > 1000 then
      state.tempDraft = state.nl.currentTemperature
    elseif state.nl.nightTemperature and state.nl.nightTemperature > 1000 then
      state.tempDraft = state.nl.nightTemperature
    end
    if state.nlWatchId == nil then
      state.nlWatchId = noctalia.nightlight.watch(function(snap)
        state.nl = snap
        if snap.temperatureOverride and snap.temperatureOverride > 1000 then
          state.tempDraft = snap.temperatureOverride
        end
        onRedraw()
      end)
    end
  end

  function api.onClose()
    if state.nlWatchId ~= nil then
      noctalia.nightlight.unwatch(state.nlWatchId)
      state.nlWatchId = nil
    end
  end

  function api.headerActions()
    return {}
  end

  function api.subtitle(): string
    local parts = {}
    if gaming.isActive() then
      table.insert(parts, "Gaming mode on")
    end
    if state.keepAwake.active then
      table.insert(parts, "Keep awake on")
    end
    if state.nl and state.nl.active then
      table.insert(parts, "Night light " .. tostring(state.nl.currentTemperature or "") .. "K")
    end
    if #parts > 0 then
      return table.concat(parts, " · ")
    end
    return "Keep awake, night light, clipboard, snippets & gaming"
  end

  function api.build(section: string?)
    local sections = {}
    local function add(id: string, card: any)
      if section == nil or section == id then
        table.insert(sections, card)
      end
    end
    local now = noctalia.nowMs()
    local nl = state.nl or noctalia.nightlight.state()

    -- ── Keep Awake Card ──
    local kaBadge = nil
    if state.keepAwake.active then
      local rem = ""
      if (tonumber(state.keepAwake.untilMs) or 0) > now then
        rem = common.formatDuration((state.keepAwake.untilMs - now) / 1000) .. " left"
      else
        rem = "Active"
      end
      kaBadge = ui_h.badge(rem, "#30D15828", "#30D158")
    else
      kaBadge = ui_h.badge("Off", "surface_container_high", "on_surface_variant")
    end

    add("awake", ui_h.card("Keep Awake", {
      key = "util-ka",
      glyph = "coffee",
      glyphColor = if state.keepAwake.active then "#30D158" else "primary",
      right = kaBadge,
    }, {
      ui.row({ gap = 6 }, {
        ui.button({
          key = "ka-toggle",
          text = if state.keepAwake.active then "Stop" else "Indefinite",
          variant = if state.keepAwake.active then "destructive" else "primary",
          controlSize = "sm",
          onClick = function()
            if state.keepAwake.active then
              common.sendServiceCmd("keep_awake_stop")
            else
              common.sendServiceCmd("keep_awake_start", { minutes = 0 })
            end
          end,
        }),
        ui.button({
          key = "ka-15",
          text = "15m",
          variant = "secondary",
          controlSize = "sm",
          onClick = function() common.sendServiceCmd("keep_awake_start", { minutes = 15 }) end,
        }),
        ui.button({
          key = "ka-30",
          text = "30m",
          variant = "secondary",
          controlSize = "sm",
          onClick = function() common.sendServiceCmd("keep_awake_start", { minutes = 30 }) end,
        }),
        ui.button({
          key = "ka-60",
          text = "1h",
          variant = "secondary",
          controlSize = "sm",
          onClick = function() common.sendServiceCmd("keep_awake_start", { minutes = 60 }) end,
        }),
        ui.button({
          key = "ka-120",
          text = "2h",
          variant = "secondary",
          controlSize = "sm",
          onClick = function() common.sendServiceCmd("keep_awake_start", { minutes = 120 }) end,
        }),
      }),
    }))

    -- ── Night Light & Kelvin Temperature Card ──
    local hasOverride = (tonumber(nl.temperatureOverride) or -1) > 0
    local curK = if hasOverride then nl.temperatureOverride elseif (tonumber(nl.currentTemperature) or -1) > 0 then nl.currentTemperature else state.tempDraft
    local nlBadge = if nl.active then ui_h.badge(tostring(curK) .. "K", "#FF9F0A28", "#FF9F0A") else ui_h.badge("Off", "surface_container_high", "on_surface_variant")

    add("night", ui_h.card("Night Light & Display Warmth", {
      key = "util-nl",
      glyph = if nl.active then "moon" else "sun",
      glyphColor = if nl.active then "#FF9F0A" else "primary",
      right = nlBadge,
    }, {
      ui.row({ gap = 6 }, {
        ui.button({
          key = "nl-toggle",
          text = if nl.enabled then "Disable" else "Enable",
          glyph = if nl.enabled then "moon" else "sun",
          variant = if nl.enabled then "primary" else "secondary",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function()
            noctalia.nightlight.toggle()
          end,
        }),
        ui.button({
          key = "nl-force",
          text = if nl.force then "Forced On" else "Force Night",
          variant = if nl.force then "primary" else "secondary",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function()
            noctalia.nightlight.toggleForce()
          end,
        }),
        if hasOverride then ui.button({
          key = "nl-clr",
          text = "Auto",
          variant = "outline",
          controlSize = "sm",
          tooltip = "Clear manual Kelvin override",
          onClick = function()
            noctalia.nightlight.setTemperature(nil)
          end,
        }) else nil,
      }),
      ui.column({ gap = 3 }, {
        ui_h.metricRow("Color Temperature", tostring(state.tempDraft) .. " K"),
        ui.slider({
          key = "nl-temp-sl",
          min = 2000,
          max = 6500,
          step = 100,
          value = common.clamp(state.tempDraft, 2000, 6500),
          controlSize = "sm",
          onChange = function(v)
            local k = math.floor((tonumber(v) or state.tempDraft) + 0.5)
            state.tempDraft = k
            if not nl.enabled then
              noctalia.nightlight.setEnabled(true)
            end
            noctalia.nightlight.setTemperature(k)
            onRedraw()
          end,
        }),
      }),
    }))

    -- ── Clipboard & Quick System Actions Card ──
    local autoClean = noctalia.getConfig("auto_clean_url") == true
    local clearSec = tonumber(noctalia.getConfig("clipboard_autoclear_seconds")) or 0
    local btSleep = noctalia.getConfig("bluetooth_sleep_off") == true
    local hintParts = {
      if autoClean then "Auto-clean URLs on" else "Manual URL clean",
    }
    if clearSec > 0 then
      table.insert(hintParts, "Auto-clear " .. tostring(clearSec) .. "s")
    end
    if btSleep then
      table.insert(hintParts, "BT sleep-off active")
    end

    add("clipboard", ui_h.card("Clipboard & Quick Actions", {
      key = "util-quick",
      glyph = "bolt",
    }, {
      ui.row({ gap = 6 }, {
        ui.button({
          key = "act-clean-url",
          text = "Clean URL",
          glyph = "link",
          variant = "secondary",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function() common.sendServiceCmd("clean_url") end,
        }),
        ui.button({
          key = "act-plain-clip",
          text = "Strip Format",
          glyph = "clipboard",
          variant = "secondary",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function()
            local t = noctalia.clipboardText()
            if t and t ~= "" then
              noctalia.copyToClipboard(t, "text/plain")
              noctalia.osd.show("clipboard", "Plain text copied")
            end
          end,
        }),
        ui.button({
          key = "act-clear-clip",
          text = "Clear",
          glyph = "trash",
          variant = "outline",
          controlSize = "sm",
          onClick = function()
            noctalia.copyToClipboard("", "text/plain")
            noctalia.osd.show("clipboard", "Clipboard cleared", { inactive = true })
          end,
        }),
      }),
      ui.row({ gap = 6 }, {
        ui.button({
          key = "act-lock",
          text = "Lock Screen",
          glyph = "lock",
          variant = "secondary",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function()
            noctalia.runAsync({ "noctalia", "msg", "lock" })
          end,
        }),
        ui.button({
          key = "act-trash",
          text = "Empty Trash",
          glyph = "trash",
          variant = "outline",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function()
            noctalia.runAsync({ "gio", "trash", "--empty" }, function(r)
              if r.exitCode == 0 then
                noctalia.osd.show("trash", "Trash emptied")
              end
            end)
          end,
        }),
      }),
      ui.label({ text = table.concat(hintParts, " · "), fontSize = 11, color = "on_surface_variant" }),
    }))

    -- ── Text Snippets Card ──
    local snippets = noctalia.getConfig("snippets_list")
    local snipChildren = {}
    if type(snippets) == "table" then
      local keys = {}
      for k in pairs(snippets) do
        table.insert(keys, tostring(k))
      end
      table.sort(keys)
      for _, k in ipairs(keys) do
        local tpl = tostring(snippets[k] or "")
        table.insert(snipChildren, ui.row({
          key = "snip-" .. k,
          align = "center",
          gap = 8,
        }, {
          ui.column({ gap = 1, flexGrow = 1 }, {
            ui.label({ text = k, fontSize = 13, fontWeight = "medium", color = "on_surface" }),
            ui.label({ text = common.truncate(tpl, 42), fontSize = 11, color = "on_surface_variant", maxLines = 1 }),
          }),
          ui.button({
            text = "Copy",
            glyph = "copy",
            glyphSize = 13,
            variant = "secondary",
            controlSize = "sm",
            onClick = function()
              local expanded = common.expandSnippet(tpl, noctalia.clipboardText())
              noctalia.copyToClipboard(expanded, "text/plain")
              noctalia.osd.show("copy", "Copied snippet: " .. k)
            end,
          }),
        }))
      end
    end
    if #snipChildren == 0 then
      table.insert(snipChildren, ui.label({
        text = "Add snippets in VorsShell plugin settings.",
        fontSize = 12,
        color = "on_surface_variant",
      }))
    end
    add("snippets", ui_h.card("Text Snippets", {
      key = "util-snippets",
      glyph = "scissors",
    }, snipChildren))

    add("gaming", gaming.build())

    return ui.column({ gap = 10 }, sections)
  end

  return api
end

return M
