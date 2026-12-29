--!nonstrict
-- The pointer on the right pill of the player, see layer_player.luau.
-- Kept free of module requires so showing/hiding it never reloads common/settings/player.

local here = layer.outputName()
local function set(on: boolean)
  noctalia.state.set("player_right", { output = here, on = on })
end
set(false)
layer.render(ui.box({ key = "hit", flexGrow = 1, onHover = function(entered)
  set(tostring(entered) == "true")
end }))
