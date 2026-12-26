--!nonstrict
-- VorsShell Shelf edge hot-strip layer (Noctalia v5 `[[layer]]`).
--
-- Thin edge trigger along the configured screen edge. Hovering over the strip for `dwellMs` opens
-- the floating Shelf card, unless it should only open for a dragged file (scripts/shelf-drag notices
-- those); clicking toggles it immediately. When items are parked and `showBadge` is on, renders a
-- compact edge count pill instead of an invisible strip.

local common = require("./lib/common.luau")

local items: { any } = noctalia.state.get("shelf_items") or {}
local prefs: { [string]: any } = noctalia.state.get("shelf_prefs") or {
  openOn = "hover",
  edge = "right",
  stripLength = 200,
  stripThickness = 4,
  dwellMs = 120,
  showBadge = true,
}
local overlayState: { [string]: any } = noctalia.state.get("shelf_overlay") or { open = false }
local syncState: { [string]: any } = noctalia.state.get("shelf_sync") or { connectedCount = 0 }

local isHovered = false
local hoverStartedMs = 0
local triggeredThisHover = false

local function myOutput(): string
  if type(layer) == "table" and type(layer.outputName) == "function" then
    return tostring(layer.outputName() or "")
  end
  return ""
end

local function triggerOpen(trigger: string)
  common.sendServiceCmd("shelf_overlay_open", {
    output = myOutput(),
    trigger = trigger,
  })
end

local function render()
  local edge = tostring(prefs.edge or "right")
  local horiz = (edge == "top" or edge == "bottom")
  local n = #items
  local isOpen = type(overlayState) == "table" and overlayState.open == true
  local showBadge = (prefs.showBadge ~= false) and (n > 0) and (not isOpen)
  local synced = (tonumber(syncState.connectedCount) or 0) > 0

  local function onHoverCb(entered)
    local nowIn = (entered == "true")
    if nowIn then
      if not isHovered then
        isHovered = true
        hoverStartedMs = noctalia.nowMs()
        triggeredThisHover = false
        noctalia.state.set("shelf_pointer", true)
        local dwell = math.max(0, tonumber(prefs.dwellMs) or 120)
        if prefs.openOn == "drag" then
          triggeredThisHover = true
        elseif dwell == 0 then
          triggeredThisHover = true
          triggerOpen("hover")
        else
          noctalia.setUpdateInterval(30)
        end
        render()
      end
    else
      if isHovered then
        isHovered = false
        noctalia.state.set("shelf_pointer", false)
        triggeredThisHover = false
        noctalia.setUpdateInterval(1000)
        render()
      end
    end
  end

  local function onClickCb()
    triggeredThisHover = true
    common.sendServiceCmd("shelf_overlay_toggle", { output = myOutput() })
  end

  if showBadge then
    local badgeInner = if horiz
      then ui.row({
        key = "sh-badge-in",
        align = "center",
        justify = "center",
        gap = 4,
      }, {
        ui.glyph({ name = "box", size = 13, color = "primary" }),
        ui.label({
          text = tostring(n),
          fontSize = 11,
          fontWeight = "semibold",
          color = "on_surface",
        }),
        if synced then ui.box({ width = 5, height = 5, radius = 3, fill = "#30D158" }) else nil,
      })
      else ui.column({
        key = "sh-badge-in",
        align = "center",
        justify = "center",
        gap = 3,
      }, {
        ui.glyph({ name = "box", size = 13, color = "primary" }),
        ui.label({
          text = tostring(n),
          fontSize = 11,
          fontWeight = "semibold",
          color = "on_surface",
        }),
        if synced then ui.box({ width = 5, height = 5, radius = 3, fill = "#30D158" }) else nil,
      })

    layer.render(ui.column({
      key = "sh-strip-badge",
      flexGrow = 1,
      align = "center",
      justify = "center",
      radius = 12,
      fill = if isHovered then "primary_container/0.92" else "surface_container/0.86",
      border = if isHovered then "primary" else "outline_variant/0.65",
      borderWidth = 1,
      tooltip = "Click to open the shelf (" .. tostring(n) .. ")",
      onHover = onHoverCb,
      onClick = onClickCb,
    }, { badgeInner }))
    return
  end

  -- Minimal edge hot-strip: nearly invisible until hovered
  local stripFill = if isHovered then "primary/0.82" else "#00000001"
  layer.render(ui.column({
    key = "sh-strip-sensor",
    flexGrow = 1,
    radius = 3,
    fill = stripFill,
    onHover = onHoverCb,
    onClick = onClickCb,
  }, {}))
end

noctalia.state.watch("shelf_items", function(v)
  if type(v) == "table" then
    items = v
    render()
  end
end)

noctalia.state.watch("shelf_prefs", function(v)
  if type(v) == "table" then
    prefs = v
    render()
  end
end)

noctalia.state.watch("shelf_overlay", function(v)
  if type(v) == "table" then
    overlayState = v
    render()
  end
end)

noctalia.state.watch("shelf_sync", function(v)
  if type(v) == "table" then
    syncState = v
    render()
  end
end)

function update()
  if isHovered and not triggeredThisHover then
    local dwell = math.max(0, tonumber(prefs.dwellMs) or 120)
    if (noctalia.nowMs() - hoverStartedMs) >= dwell then
      triggeredThisHover = true
      noctalia.setUpdateInterval(1000)
      triggerOpen("hover")
    end
  end
end

noctalia.setUpdateInterval(1000)
render()
noctalia.state.set("shelf_layer_up", noctalia.nowMs())
