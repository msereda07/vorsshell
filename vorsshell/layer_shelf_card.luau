--!nonstrict
-- VorsShell Minimal Hover Shelf overlay card (Noctalia v5 `[[layer]]`).
--
-- Opened automatically when hovering the edge strip (or via click/IPC).
-- Intentionally minimal (matching the compact Agents & Limits popup):
-- shows only parked items with quick copy/open/pin/remove actions.
-- Full controls, settings, and TwinDesk-style device pairing/sync live in
-- the Shelf section of the main VorsShell panel.

local common = require("./lib/common.luau")
local ui_h = require("./lib/ui_helpers.luau")

local items: { any } = noctalia.state.get("shelf_items") or {}
local prefs: { [string]: any } = noctalia.state.get("shelf_prefs") or {
  edge = "right",
  autoHide = true,
  clearOnClose = false,
}
local overlayState: { [string]: any } = noctalia.state.get("shelf_overlay") or {
  open = true,
  trigger = "hover",
  keepOpen = false,
  openedAtMs = noctalia.nowMs(),
}
local syncState: { [string]: any } = noctalia.state.get("shelf_sync") or {
  enabled = false,
  deviceId = "",
  connectedCount = 0,
  pairedCount = 0,
  pendingPair = nil,
}

local isHovered = false
local everEntered = false
local leftAtMs = 0
local shownAtMs = noctalia.nowMs()

local function openShelfInPanel()
  local prev = noctalia.state.get("hub_requested_tab")
  local seq = (if type(prev) == "table" and type(prev.seq) == "number" then prev.seq else 0) + 1
  noctalia.state.set("hub_requested_tab", { seq = seq, tab = "shelf" })
  common.sendServiceCmd("shelf_overlay_close", { manual = false })
  local extraId = common.mountedExtraTabId()
  if extraId ~= nil then
    noctalia.runAsync({ "noctalia", "msg", "panel-toggle", "control-center", extraId })
  else
    noctalia.togglePanel(common.PLUGIN_ID .. ":hub")
  end
end

local function itemGlyph(kind: string?): string
  if kind == "link" then
    return "link"
  elseif kind == "image" then
    return "photo"
  elseif kind == "file" then
    return "folder"
  end
  return "clipboard"
end

local function render()
  local m = ui_h.metrics()
  local keepOpen = type(overlayState) == "table" and overlayState.keepOpen == true
  local connected = tonumber(syncState.connectedCount) or 0
  local paired = tonumber(syncState.pairedCount) or 0
  local hasPendingPair = type(syncState.pendingPair) == "table"
  local localDevId = tostring(syncState.deviceId or "")

  local headerLeft = {
    ui.glyph({ name = "box", size = 15, color = "primary" }),
    ui.label({
      text = "Shelf" .. (if #items > 0 then (" · " .. tostring(#items)) else ""),
      fontSize = 13,
      fontWeight = "semibold",
      color = "on_surface",
      maxLines = 1,
    }),
  }
  if hasPendingPair then
    table.insert(headerLeft, ui_h.badge("Pair!", "#FF9F0A28", "#FF9F0A"))
  elseif paired > 0 then
    table.insert(headerLeft, ui.box({
      key = "sh-ov-sync-dot",
      width = 6,
      height = 6,
      radius = 3,
      fill = if connected > 0 then "#30D158" else "on_surface_variant/0.55",
      tooltip = if connected > 0
        then (tostring(connected) .. " paired device(s) online")
        else (tostring(paired) .. " paired device(s) offline"),
    }))
  end

  local header = ui.row({
    key = "sh-ov-hdr",
    align = "center",
    gap = 6,
  }, {
    ui.row({ align = "center", gap = 6, flexGrow = 1 }, headerLeft),
    ui.row({ align = "center", gap = 2 }, {
      ui.button({
        key = "sh-ov-clip",
        glyph = "plus",
        glyphSize = 13,
        variant = "ghost",
        controlSize = "sm",
        tooltip = "Park clipboard",
        onClick = function()
          common.sendServiceCmd("shelf_add_clipboard")
        end,
      }),
      ui.button({
        key = "sh-ov-keep",
        glyph = if keepOpen then "pinned" else "pin",
        glyphSize = 13,
        variant = if keepOpen then "secondary" else "ghost",
        controlSize = "sm",
        tooltip = if keepOpen then "Keep open: ON (click to auto-hide)" else "Keep open",
        onClick = function()
          common.sendServiceCmd("shelf_overlay_keep", { keep = not keepOpen })
        end,
      }),
      ui.button({
        key = "sh-ov-panel",
        glyph = "settings",
        glyphSize = 13,
        variant = "ghost",
        controlSize = "sm",
        tooltip = "Shelf settings & device pairing",
        onClick = openShelfInPanel,
      }),
      ui.button({
        key = "sh-ov-close",
        glyph = "x",
        glyphSize = 13,
        variant = "ghost",
        controlSize = "sm",
        tooltip = if prefs.clearOnClose == true then "Close & clear unpinned" else "Close",
        onClick = function()
          common.sendServiceCmd("shelf_overlay_close", { manual = true })
        end,
      }),
    }),
  })

  local rows = {}
  if #items == 0 then
    table.insert(rows, ui.row({
      key = "sh-ov-empty",
      align = "center",
      gap = 8,
      paddingH = 8,
      paddingV = 8,
      radius = m.itemRadius,
      fill = "surface_container_high/0.50",
    }, {
      ui.label({
        text = "Shelf is empty",
        fontSize = 12,
        color = "on_surface_variant",
        flexGrow = 1,
      }),
      ui.button({
        key = "sh-ov-empty-clip",
        text = "Park Clipboard",
        glyph = "clipboard",
        glyphSize = 12,
        variant = "secondary",
        controlSize = "sm",
        onClick = function()
          common.sendServiceCmd("shelf_add_clipboard")
        end,
      }),
    }))
  else
    local ordered = {}
    for _, it in ipairs(items) do
      if it.pinned then
        table.insert(ordered, it)
      end
    end
    for _, it in ipairs(items) do
      if not it.pinned then
        table.insert(ordered, it)
      end
    end

    for i, item in ipairs(ordered) do
      local id = tostring(item.id or i)
      local val = tostring(item.value or "")
      local isRemote = type(item.originDevice) == "string"
        and item.originDevice ~= ""
        and localDevId ~= ""
        and item.originDevice ~= localDevId
      local sub = if isRemote and type(item.originName) == "string" and item.originName ~= ""
        then ("from " .. item.originName)
        else nil

      local acts = {
        ui.button({
          key = "sh-ov-cp-" .. id,
          glyph = "copy",
          glyphSize = 12,
          variant = "ghost",
          controlSize = "sm",
          tooltip = "Copy",
          onClick = function()
            common.sendServiceCmd("shelf_copy_item", { id = item.id })
          end,
        }),
      }
      if (item.kind == "file" or item.kind == "image") and val ~= "" then
        table.insert(acts, ui.button({
          key = "sh-ov-op-" .. id,
          glyph = "external-link",
          glyphSize = 12,
          variant = "ghost",
          controlSize = "sm",
          tooltip = "Open",
          onClick = function()
            noctalia.openPath(val)
          end,
        }))
      elseif item.kind == "link" and val ~= "" then
        table.insert(acts, ui.button({
          key = "sh-ov-op-" .. id,
          glyph = "external-link",
          glyphSize = 12,
          variant = "ghost",
          controlSize = "sm",
          tooltip = "Open URL",
          onClick = function()
            noctalia.runAsync({ "xdg-open", val })
          end,
        }))
      end
      table.insert(acts, ui.button({
        key = "sh-ov-pin-" .. id,
        glyph = if item.pinned then "pinned" else "pin",
        glyphSize = 12,
        variant = if item.pinned then "primary" else "ghost",
        controlSize = "sm",
        tooltip = if item.pinned then "Unpin" else "Pin",
        onClick = function()
          common.sendServiceCmd("shelf_toggle_pin", { id = item.id })
        end,
      }))
      table.insert(acts, ui.button({
        key = "sh-ov-rm-" .. id,
        glyph = "x",
        glyphSize = 12,
        variant = "ghost",
        controlSize = "sm",
        tooltip = "Remove",
        onClick = function()
          common.sendServiceCmd("shelf_remove", { id = item.id })
        end,
      }))

      table.insert(rows, ui.row({
        key = "sh-ov-row-" .. id,
        align = "center",
        gap = 7,
        paddingH = 8,
        paddingV = 6,
        radius = m.itemRadius,
        fill = if item.pinned then "primary_container/0.35" else "surface_container_high/0.62",
      }, {
        ui.glyph({ name = itemGlyph(item.kind), size = 14, color = "primary" }),
        ui.column({ gap = 0, flexGrow = 1 }, {
          ui.label({
            text = common.truncate(tostring(item.label or val), 28),
            fontSize = 12,
            fontWeight = "medium",
            color = "on_surface",
            maxLines = 1,
          }),
          if sub ~= nil then ui.label({
            text = sub,
            fontSize = 10,
            color = "on_surface_variant",
            maxLines = 1,
          }) else nil,
        }),
        ui.row({ align = "center", gap = 1 }, acts),
      }))
    end
  end

  local card = ui.column({
    key = "sh-ov-card",
    flexGrow = 1,
    gap = 6,
    padding = 10,
    radius = m.cardRadius,
    fill = "surface_container/0.94",
    border = "outline_variant/0.65",
    borderWidth = 1,
  }, {
    header,
    ui.scroll({
      key = "sh-ov-scroll",
      flexGrow = 1,
      gap = 5,
    }, rows),
  })

  -- Outer wrapper includes edge padding inside the hover hit-region so there is
  -- never a mouse-leave dead gap between screen edge and floating card.
  layer.render(ui.column({
    key = "sh-ov-wrap",
    flexGrow = 1,
    padding = 6,
    onHover = function(entered)
      local nowIn = (entered == "true")
      if nowIn then
        isHovered = true
        everEntered = true
        leftAtMs = 0
      else
        isHovered = false
        leftAtMs = noctalia.nowMs()
      end
    end,
  }, { card }))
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
  if prefs.autoHide == false then
    return
  end
  if type(overlayState) == "table" and overlayState.keepOpen == true then
    return
  end
  if isHovered then
    return
  end
  local now = noctalia.nowMs()
  if everEntered and leftAtMs > 0 and (now - leftAtMs) >= 340 then
    common.sendServiceCmd("shelf_overlay_close", { manual = false })
  elseif (not everEntered) and type(overlayState) == "table" and overlayState.trigger == "hover" and (now - shownAtMs) >= 1400 then
    common.sendServiceCmd("shelf_overlay_close", { manual = false })
  end
end

noctalia.setUpdateInterval(80)
render()
