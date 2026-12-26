--!nonstrict
-- The full text of a notification. The shell grows this panel out of the pill, to both sides and
-- down; island.luau opens it and it closes itself when the message is over. It covers the pill, so
-- it reports the pointer; the pill keeps the message meanwhile, and closes a panel it opened on hover.

local common = require("./lib/common.luau")
local S = require("./lib/settings.luau")

local W = common.MESSAGE_W
local PAD = 14

local isOpen = false
local size: { [string]: any } = common.MESSAGE_PANELS[1]
local event: { [string]: any }? = nil

-- Only the topmost part under the pointer hears of it, so every part reports for the whole panel.
local over: { [string]: boolean } = {}

local function setPointer(part: string, on: boolean)
  over[part] = if on then true else nil
  noctalia.state.set("pill_message_pointer", next(over) ~= nil)
end

local function reports(part: string): (any) -> ()
  return function(entered)
    setPointer(part, tostring(entered) == "true")
  end
end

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
  local function open()
    noctalia.runAsync({ "noctalia", "msg", "notification-invoke-latest" })
    dismiss()
  end
  local long = common.messageLines(ev) > size.lines
  if ev.body ~= nil and ev.body ~= "" then
    local body = ui.label({ key = "msg-body", text = tostring(ev.body), fontSize = 13, color = "on_surface", maxLines = if long then 99 else size.lines, maxWidth = innerW - 80 })
    table.insert(texts, if long
      then ui.scroll({ key = "msg-scroll", flexGrow = 1, padding = 0 }, { ui.column({ key = "msg-text", onHover = reports("text"), onClick = open }, { body }) })
      else body)
  end
  local content = ui.row({
    key = "msg-content",
    width = innerW,
    height = innerH,
    gap = 12,
    align = "start",
    onHover = reports("content"),
    onClick = open,
  }, {
    ui.column({ width = 32, height = 32, radius = 16, fill = tostring(ev.color) .. "33", align = "center", justify = "center" }, {
      ui.glyph({ name = ev.glyph, size = 17, color = ev.color }),
    }),
    ui.column({ gap = 2, flexGrow = 1, height = innerH }, texts),
    ui.button({ key = "msg-dismiss", glyph = "x", glyphSize = 13, variant = "ghost", controlSize = "sm", tooltip = "Dismiss", onHover = reports("dismiss"), onClick = dismiss }),
  })
  local radiusScale = tonumber(noctalia.getSetting("shell.corner_radius_scale")) or 1.0
  local layers = {}
  if S.get("panel_glow") then
    -- As in panel_menu.luau: a stream exactly as big as the panel becomes its border.
    table.insert(layers, ui.row({ key = "msg-glow", width = innerW, height = size.h, gap = 0 }, {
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
    }))
  end
  -- The panel's edge. Above the light, which would keep the pointer to itself. It takes clicks too:
  -- while the panel still grows, the pointer is only on this.
  table.insert(layers, ui.box({ key = "msg-edge", width = W, height = size.h, translateX = -PAD, translateY = -PAD - #layers * size.h, onHover = reports("edge"), onClick = open }))
  table.insert(layers, ui.column({ key = "msg-lift", width = innerW, height = innerH, translateY = -#layers * size.h, gap = 0 }, { content }))
  if long then
    -- Over the scroll bar, which keeps the pointer to itself too.
    table.insert(layers, ui.box({ key = "msg-bar", width = 14, height = size.h, translateX = innerW - 58, translateY = -PAD - #layers * size.h + 2 * PAD, onHover = reports("bar") }))
  end
  panel.render(ui.column({ key = "msg-root", width = innerW, height = innerH, gap = 0, align = "start" }, layers)) -- not stretched: the bar must not cover the button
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

noctalia.state.watch("pill_message_close", function()
  if isOpen then
    panel.close()
  end
end)

function onOpen(_context)
  isOpen = true
  noctalia.state.set("pill_message_open", true)
  panel.setWantsSecondTicks(true)
  local ev = noctalia.state.get("pill_event")
  if take(ev) then
    size = common.messagePanel(ev)
    render()
  end
end

function onClose()
  isOpen = false
  over = {}
  noctalia.state.set("pill_message_pointer", false)
  noctalia.state.set("pill_message_open", false)
  panel.setWantsSecondTicks(false)
end

function update()
  if isOpen then
    take(event)
  end
end
