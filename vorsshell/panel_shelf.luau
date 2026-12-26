--!nonstrict
-- The shelf as a part of the pill: the shell grows this panel out of it, to both sides and down.
-- island.luau opens it; it closes itself when the pointer or the dragged file is gone.
-- What it shows is drawn by lib/shelf_view.luau.

local common = require("./lib/common.luau")
local S = require("./lib/settings.luau")
local shelfView = require("./lib/shelf_view.luau")

local W, PAD = common.MESSAGE_W, 14 -- the padding is the shell's

local isOpen = false
local size: { [string]: any } = common.SHELF_PANELS[1]
local shelf: { [string]: any }

local function render()
  if not isOpen then
    return
  end
  local innerW, innerH = W - 2 * PAD, size.h - 2 * PAD
  local content = shelf.build(innerW, innerH)
  local layers = {}
  if S.get("panel_glow") then
    -- As in panel_message.luau: a stream exactly as big as the panel becomes its border.
    table.insert(layers, ui.row({ key = "shelf-glow", width = innerW, height = size.h, gap = 0 }, {
      ui.pixelStream({
        key = "shelf-glow-stream",
        path = (noctalia.pluginDataDir() or "/tmp/vorsshell") .. "/" .. size.glow .. "-wave.sock",
        width = W,
        height = size.h,
        radius = common.clamp(math.floor(12 * (tonumber(noctalia.getSetting("shell.corner_radius_scale")) or 1.0) + 0.5), 0, 32),
        translateX = -PAD,
        translateY = -PAD,
        fit = "stretch",
      }),
    }))
  end
  -- The panel's edge, above the light, which would keep the pointer to itself. In a row, because a
  -- column would not let it be wider than itself.
  table.insert(layers, ui.row({ key = "shelf-edge", width = innerW, height = size.h, gap = 0, translateY = -PAD - #layers * size.h }, {
    ui.box({ key = "shelf-edge-box", width = W, height = size.h, translateX = -PAD, onHover = shelf.reports("edge") }),
  }))
  table.insert(layers, ui.column({ key = "shelf-lift", width = innerW, height = innerH, translateY = -#layers * size.h, gap = 0 }, { content }))
  panel.render(ui.column({ key = "shelf-root", width = innerW, height = innerH, gap = 0, align = "start" }, layers))
end

shelf = shelfView.create({
  redraw = render,
  trigger = function()
    return (noctalia.state.get("pill_shelf_request") or {}).trigger
  end,
  close = function(manual)
    common.sendServiceCmd("shelf_overlay_close", { manual = manual }) -- sets `pill_shelf_close`
  end,
  countdown = function(on)
    panel.setNeedsFrameTick(isOpen and on)
  end,
})

noctalia.state.watch("pill_shelf_close", function()
  if isOpen then
    panel.close()
  end
end)

function onOpen(_context)
  isOpen = true
  noctalia.state.set("pill_shelf_open", true)
  size = noctalia.state.get("pill_shelf_panel") or common.shelfPanelNow()
  shelf.opened()
  render()
end

function onClose()
  isOpen = false
  panel.setNeedsFrameTick(false)
  noctalia.state.set("pill_shelf_open", false)
end

function onFrameTick()
  if isOpen then
    shelf.tick()
  end
end
