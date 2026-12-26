--!nonstrict
-- Shared Noctalia-styled UI primitives matching Control Center's exact
-- spacing, radius scale, card fills, typography, and native Settings affordance.

local common = require("./common.luau")

local U = {}

function U.metrics()
  local radiusScale = tonumber(noctalia.getSetting("shell.corner_radius_scale")) or 1.0
  local cardBorders = noctalia.getSetting("shell.card_borders") == true
  return {
    radiusScale = radiusScale,
    cardRadius = math.floor(12 * radiusScale + 0.5),
    itemRadius = math.floor(9 * radiusScale + 0.5),
    chipRadius = math.floor(6 * radiusScale + 0.5),
    cardBorders = cardBorders,
    dark = noctalia.isDarkMode(),
  }
end

function U.card(title: string?, opts: { [string]: any }?, children: { any })
  local m = U.metrics()
  local o = opts or {}
  local body = {}

  if title ~= nil and title ~= "" then
    local headerChildren = {}
    if o.glyph ~= nil and o.glyph ~= "" then
      table.insert(headerChildren, ui.glyph({
        name = o.glyph,
        size = 15,
        color = o.glyphColor or "primary",
      }))
    end
    table.insert(headerChildren, ui.label({
      text = title,
      fontSize = 13,
      fontWeight = "semibold",
      color = "on_surface",
      flexGrow = 1,
    }))
    if o.right ~= nil then
      table.insert(headerChildren, o.right)
    end
    table.insert(body, ui.row({
      align = "center",
      gap = 8,
    }, headerChildren))
  end

  for _, child in ipairs(children) do
    if child ~= nil then
      table.insert(body, child)
    end
  end

  local props: { [string]: any } = {
    key = o.key,
    gap = o.gap or 8,
    padding = o.padding or 14,
    fill = o.fill or "surface_container",
    radius = o.radius or m.cardRadius,
  }
  if m.cardBorders or o.border ~= nil then
    props.border = o.border or "outline_variant"
    props.borderWidth = o.borderWidth or 1
  end
  return ui.column(props, body)
end

function U.panelHeader(title: string, subtitle: string?, glyph: string?, extraRight: { any }?, onClose: (() -> ())?)
  local rightItems = {}
  if extraRight ~= nil then
    for _, item in ipairs(extraRight) do
      if item ~= nil then
        table.insert(rightItems, item)
      end
    end
  end
  table.insert(rightItems, ui.button({
    key = "hdr-settings",
    glyph = "settings",
    glyphSize = 15,
    variant = "ghost",
    controlSize = "sm",
    tooltip = "VorsShell settings",
    onClick = function()
      common.openHub("settings")
    end,
  }))
  if onClose ~= nil then
    table.insert(rightItems, ui.button({
      key = "hdr-close",
      glyph = "x",
      glyphSize = 15,
      variant = "ghost",
      controlSize = "sm",
      tooltip = "Close",
      onClick = onClose,
    }))
  end

  local titleCol = {
    ui.label({
      text = title,
      fontSize = 16,
      fontWeight = "bold",
      color = "on_surface",
    }),
  }
  if subtitle ~= nil and subtitle ~= "" then
    table.insert(titleCol, ui.label({
      text = subtitle,
      fontSize = 12,
      color = "on_surface_variant",
      maxLines = 1,
    }))
  end

  local leftItems = {}
  if glyph ~= nil and glyph ~= "" then
    table.insert(leftItems, ui.column({
      width = 30,
      height = 30,
      radius = 15,
      fill = "primary_container/0.55",
      align = "center",
      justify = "center",
    }, {
      ui.glyph({ name = glyph, size = 16, color = "primary" }),
    }))
  end
  table.insert(leftItems, ui.column({ gap = 1, flexGrow = 1 }, titleCol))

  return ui.row({
    align = "center",
    gap = 10,
  }, {
    ui.row({ align = "center", gap = 10, flexGrow = 1 }, leftItems),
    ui.row({ align = "center", gap = 4 }, rightItems),
  })
end

function U.badge(text: string, fill: string?, color: string?, key: string?)
  return ui.row({
    key = key,
    paddingH = 8,
    paddingV = 3,
    radius = 999,
    fill = fill or "primary_container/0.65",
    align = "center",
    justify = "center",
  }, {
    ui.label({
      text = text,
      fontSize = 11,
      fontWeight = "semibold",
      color = color or "primary",
      maxLines = 1,
    }),
  })
end

function U.metricRow(label: string, value: string, valueColor: string?, key: string?)
  return ui.row({
    key = key,
    align = "center",
    gap = 8,
  }, {
    ui.label({
      text = label,
      fontSize = 13,
      color = "on_surface_variant",
      flexGrow = 1,
      maxLines = 1,
    }),
    ui.label({
      text = value,
      fontSize = 13,
      fontWeight = "medium",
      color = valueColor or "on_surface",
      maxLines = 1,
    }),
  })
end

-- The line under a parked file that ffmpeg can convert: the formats to choose from, or what it is
-- being converted to now. Nil for anything else. `tight`: only the formats, for narrow places.
-- `reports(part)` gives the `onHover` of a part, for entries that must know where the pointer is.
function U.convertLine(item: { [string]: any }, tight: boolean?, reports: ((string) -> any)?): any
  local jobs = noctalia.state.get("shelf_jobs")
  local busy = if type(jobs) == "table" then jobs[tostring(item.id)] else nil
  if busy ~= nil then
    return ui.label({ text = (if tight then "To " else "Converting to ") .. string.upper(busy) .. "…", fontSize = 11, color = "primary", maxLines = 1 })
  end
  local formats = common.convertFormats(item)
  if #formats == 0 then
    return nil
  end
  local chips = if tight then {} else { ui.glyph({ name = "transform", size = 12, color = "on_surface_variant" }) }
  for _, to in ipairs(formats) do
    local same = to == common.fileExt(item.value)
    local key = "convert-" .. tostring(item.id) .. "-" .. to
    table.insert(chips, ui.row({
      key = key,
      paddingH = 5, -- three of them must fit in the hover card
      paddingV = 1,
      radius = 999,
      fill = "primary_container/0.65",
      align = "center",
      tooltip = if same then "Make a smaller copy" else "Convert to " .. string.upper(to),
      onClick = function()
        common.sendServiceCmd("shelf_convert", { id = item.id, to = to })
      end,
      onHover = if reports ~= nil then reports(key) else nil,
    }, {
      ui.label({ text = if same and not tight then "Shrink" else string.upper(to), fontSize = 10, fontWeight = "semibold", color = "primary", maxLines = 1 }),
    }))
  end
  return ui.row({ align = "center", gap = 3 }, chips)
end

function U.emptyState(glyph: string, title: string, subtitle: string?)
  local items = {
    ui.glyph({ name = glyph, size = 24, color = "on_surface_variant" }),
    ui.label({ text = title, fontSize = 13, fontWeight = "medium", color = "on_surface" }),
  }
  if subtitle ~= nil and subtitle ~= "" then
    table.insert(items, ui.label({
      text = subtitle,
      fontSize = 12,
      color = "on_surface_variant",
      textAlign = "center",
    }))
  end
  return ui.column({
    align = "center",
    justify = "center",
    gap = 6,
    paddingV = 16,
    paddingH = 12,
  }, items)
end

return U
