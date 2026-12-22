--!nonstrict
-- The full text of a notification. The shell grows this panel out of the pill, to both sides and
-- down; island.luau opens it and it closes itself when the message is over.

local common = require("./lib/common.luau")
local S = require("./lib/settings.luau")

local W = common.MESSAGE_W
local PAD = 14

local isOpen = false
local size: { [string]: any } = common.MESSAGE_PANELS[1]
local event: { [string]: any }? = nil

local function dismiss()
  common.sendServiceCmd("dismiss_event")
  panel.close()
end

local function render()
  local ev = event :: any
  local innerW, innerH = W - 2 * PAD, size.h - 2 * PAD
  local texts = {
    ui.label({ key = "msg-app", text = tostring(ev.app or ""), fontSize = 11, color = "on_surface_variant", maxLines = 1 }),
    ui.label({ key = "msg-title", text = tostring(ev.title or ""), fontSize = 13, fontWeight = "semibold", color = "on_surface", maxLines = 1 }),
  }
  if ev.body ~= nil and ev.body ~= "" then
    table.insert(texts, ui.label({ key = "msg-body", text = tostring(ev.body), fontSize = 13, color = "on_surface", maxLines = size.lines, maxWidth = innerW - 80 }))
  end
  local content = ui.row({
    key = "msg-content",
    width = innerW,
    height = innerH,
    gap = 12,
    align = "start",
    onClick = function()
      noctalia.runAsync({ "noctalia", "msg", "notification-invoke-latest" })
      dismiss()
    end,
  }, {
    ui.column({ width = 32, height = 32, radius = 16, fill = tostring(ev.color) .. "33", align = "center", justify = "center" }, {
      ui.glyph({ name = ev.glyph, size = 17, color = ev.color }),
    }),
    ui.column({ gap = 2, flexGrow = 1 }, texts),
    ui.button({ key = "msg-dismiss", glyph = "x", glyphSize = 13, variant = "ghost", controlSize = "sm", tooltip = "Dismiss", onClick = dismiss }),
  })
  if not S.get("panel_glow") then
    panel.render(content)
    return
  end
  -- As in panel_menu.luau: a stream exactly as big as the panel becomes its border.
  local radiusScale = tonumber(noctalia.getSetting("shell.corner_radius_scale")) or 1.0
  panel.render(ui.column({ key = "msg-root", width = innerW, height = innerH, gap = 0 }, {
    ui.row({ key = "msg-glow", width = innerW, height = size.h, gap = 0 }, {
      ui.pixelStream({
        key = "msg-glow-stream",
        path = (noctalia.pluginDataDir() or "/tmp/vorsshell") .. "/" .. size.id .. "-wave.sock",
        width = W,
        height = size.h,
        radius = common.clamp(math.floor(12 * radiusScale + 0.5), 0, 32),
        translateX = -PAD,
        translateY = -PAD,
        fit = "stretch",
      }),
    }),
    ui.column({ key = "msg-lift", width = innerW, height = innerH, translateY = -size.h, gap = 0 }, { content }),
  }))
end

-- Another message may take over the open panel; anything else, or nothing, closes it.
local function take(ev: any): boolean
  if type(ev) == "table" and ev.kind == "notification" and (tonumber(ev.expiresAtMs) or 0) > noctalia.nowMs() then
    event = ev
    return true
  end
  panel.close()
  return false
end

noctalia.state.watch("pill_event", function(ev)
  if isOpen and take(ev) then
    render()
  end
end)

function onOpen(_context)
  isOpen = true
  panel.setWantsSecondTicks(true)
  local ev = noctalia.state.get("pill_event")
  if take(ev) then
    size = common.messagePanel(ev)
    render()
  end
end

function onClose()
  isOpen = false
  panel.setWantsSecondTicks(false)
end

function update()
  if isOpen then
    take(event)
  end
end
