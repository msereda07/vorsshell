--!nonstrict
-- Control Center tile: toggles Gaming Mode; right click opens its options in the hub.

local common = require("./lib/common.luau")

local function refresh(status: any)
  local st = if type(status) == "table" then status else {}
  shortcut.setLabel("Gaming Mode")
  shortcut.setIcon("device-gamepad-2")
  shortcut.setActive(st.active == true)
  shortcut.setEnabled(st.busy ~= true)
end

noctalia.state.watch("gaming_status", refresh)
refresh(noctalia.state.get("gaming_status"))

function onClick()
  common.sendServiceCmd("gaming_toggle")
end

function onRightClick()
  common.openHub("gaming")
end
