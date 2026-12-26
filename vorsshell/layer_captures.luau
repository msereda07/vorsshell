--!nonstrict
-- What is in use, app by app and since when: a list below the pill while the pointer is on it. The
-- pill stays as it is, so the button that stops a recording is still under the pointer. island.luau
-- asks for the list (state `capture_card`), service.luau places it.

local common = require("./lib/common.luau")
local S = require("./lib/settings.luau")
local pillView = require("./lib/pill_view.luau")
local ui_h = require("./lib/ui_helpers.luau")

local function render()
  local card = noctalia.state.get("capture_card") or {}
  local now = noctalia.nowMs()
  local rows = {}
  for i, group in ipairs(pillView.captureGroups(noctalia.state.get("pill_capture") or {})) do
    local hint = if group.stopping then "Stopping…" elseif card.pointed ~= nil and card.pointed == group.mark then "Click to stop" else ""
    table.insert(rows, ui.row({ key = "app-" .. i, height = common.CAPTURE_TITLE_H, gap = 8, align = "center" }, {
      ui.label({ key = "name", text = group.name, fontSize = 13, fontWeight = "semibold", color = "on_surface", maxLines = 1, flexGrow = 1 }),
      ui.label({ key = "hint", text = hint, fontSize = 11, color = S.get("color_screen"), maxLines = 1 }),
    }))
    for _, item in ipairs(group.items) do
      table.insert(rows, ui.row({ key = "use-" .. i .. "-" .. item.kind, height = common.CAPTURE_ROW_H, gap = 8, align = "center" }, {
        ui.glyph({ name = "circle-filled", size = 9, color = S.get("color_" .. item.kind) }),
        ui.label({ key = "what", text = if item.kind == "screen" then "Screen" else S.CAPTURE[item.kind].label, fontSize = 12, color = "on_surface_variant", maxLines = 1, flexGrow = 1 }),
        ui.label({ key = "time", text = pillView.stopwatch(now / 1000 - item.start), fontSize = 12, fontWeight = "medium", color = "on_surface", maxLines = 1 }),
      }))
    end
  end
  layer.render(ui.column({
    key = "captures",
    flexGrow = 1,
    padding = common.CAPTURE_PAD,
    gap = 0,
    radius = ui_h.metrics().cardRadius,
    fill = "surface_container/0.94",
    border = "outline_variant/0.65",
    borderWidth = 1,
  }, rows))
end

function update()
  render()
end

noctalia.state.watch("capture_card", render)
noctalia.state.watch("pill_capture", render)
noctalia.setUpdateInterval(200)
render()
