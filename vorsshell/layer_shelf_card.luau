--!nonstrict
-- The shelf as a card at a screen edge (Noctalia v5 `[[layer]]`). It opens from the edge strip, from a
-- file that is dragged there, or by a command. What it shows is drawn by lib/shelf_view.luau; all
-- controls and settings are in the hub's Shelf tab.

local common = require("./lib/common.luau")
local shelfView = require("./lib/shelf_view.luau")
local ui_h = require("./lib/ui_helpers.luau")

local EDGE, PAD = 6, 10 -- around the card, and in it

local shelf: { [string]: any }

local function render()
  local w, h = common.SHELF_CARD_W, common.shelfCardHeight()
  -- The space around the card belongs to it, so the pointer is never lost between screen edge and card.
  layer.render(ui.column({ key = "sh-ov-wrap", flexGrow = 1, padding = EDGE, onHover = shelf.reports("wrap") }, {
    ui.column({
      key = "sh-ov-card",
      flexGrow = 1,
      padding = PAD,
      radius = ui_h.metrics().cardRadius,
      fill = "surface_container/0.94",
      border = if (noctalia.state.get("shelf_drag") or {}).active == true then "primary" else "outline_variant/0.65",
      borderWidth = 1,
    }, { shelf.build(w - 2 * (EDGE + PAD), h - 2 * (EDGE + PAD)) }),
  }))
end

shelf = shelfView.create({
  redraw = render,
  trigger = function()
    return (noctalia.state.get("shelf_overlay") or {}).trigger
  end,
  close = function(manual)
    common.sendServiceCmd("shelf_overlay_close", { manual = manual })
  end,
})

function update()
  shelf.tick()
end

noctalia.setUpdateInterval(80)
shelf.opened()
render()
noctalia.state.set("shelf_layer_up", noctalia.nowMs())
