--!nonstrict
-- Utilities tab view: Keep Awake timers and Gaming Mode.
-- `section` limits the view to one card (the hub shows one at a time); nil shows all.

local common = require("./common.luau")
local ui_h = require("./ui_helpers.luau")
local gamingMod = require("./tab_gaming.luau")

local M = {}

function M.create(onRedraw: () -> ())
  local state = {
    keepAwake = noctalia.state.get("keep_awake") or { active = false, untilMs = 0, label = "" },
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
  end

  function api.onClose() end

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
    if #parts > 0 then
      return table.concat(parts, " · ")
    end
    return "Keep awake & gaming"
  end

  function api.build(section: string?)
    local sections = {}
    local function add(id: string, card: any)
      if section == nil or section == id then
        table.insert(sections, card)
      end
    end
    local now = noctalia.nowMs()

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

    add("gaming", gaming.build())

    return ui.column({ gap = 10 }, sections)
  end

  return api
end

return M
