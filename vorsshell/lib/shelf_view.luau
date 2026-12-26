--!nonstrict
-- Draws the shelf: its items as a list, compact rows or tiles, the small pictures of these views for
-- the settings, and the whole shelf for the two places it opens in: the card at a screen edge
-- (layer_shelf_card.luau) and the panel that grows out of the pill (panel_shelf.luau).

local common = require("./common.luau")
local ui_h = require("./ui_helpers.luau")

local M = {}

M.VIEWS = {
  { id = "list", label = "List" },
  { id = "compact", label = "Compact" },
  { id = "tiles", label = "Tiles" },
}

local GLYPHS = { link = "link", image = "photo", file = "folder" }

-- Pinned items first.
function M.ordered(items: { any }): { any }
  local out = {}
  for _, pinned in ipairs({ true, false }) do
    for _, item in ipairs(items) do
      if (item.pinned == true) == pinned then
        table.insert(out, item)
      end
    end
  end
  return out
end

-- The items as nodes for a column. opts: view, width, prefix (of the keys), device (this one's id),
-- reports (see U.convertLine), full (roomy rows that show the path too), extra(item) -> more buttons,
-- picking (id of the item that shows its formats instead of its buttons), pick(id or nil).
function M.items(items: { any }, opts: { [string]: any }): { any }
  local m = ui_h.metrics()
  local reports = opts.reports or function(_part: string): any
    return nil
  end
  local small = opts.view == "compact" or opts.view == "tiles"
  local glyphSize = if opts.full and not small then 13 else 12

  local function button(id: string, what: string, glyph: string, tooltip: string, onClick: () -> (), variant: string?)
    local key = opts.prefix .. what .. "-" .. id
    return ui.button({
      key = key,
      glyph = glyph,
      glyphSize = glyphSize,
      variant = variant or "ghost",
      controlSize = "sm",
      width = if small then 22 else nil,
      height = if small then 22 else nil,
      tooltip = tooltip,
      onClick = onClick,
      onHover = reports(key),
    })
  end

  local nodes, tiles = {}, {}
  local columns = common.shelfColumns(opts.width)
  local tileW = math.floor((opts.width - (columns - 1) * 6) / columns)

  for i, item in ipairs(M.ordered(items)) do
    local id, value = tostring(item.id or i), tostring(item.value or "")
    local label = tostring(item.label or value)
    local isFile = item.kind == "file" or item.kind == "image"
    local fill = if item.pinned then "primary_container/0.35" else "surface_container_high/0.62"

    local function copy()
      common.sendServiceCmd("shelf_copy_item", { id = item.id })
    end
    local open: (() -> ())? = nil
    if isFile and value ~= "" then
      open = function()
        noctalia.openPath(value)
      end
    elseif item.kind == "link" and value ~= "" then
      open = function()
        noctalia.runAsync({ "xdg-open", value })
      end
    end

    local acts = { button(id, "copy", "copy", if isFile then "Copy the file" else "Copy", copy) }
    if not small then
      if open ~= nil then
        table.insert(acts, button(id, "open", "external-link", if isFile then "Open" else "Open the link", open))
      end
      for _, extra in ipairs(if opts.extra ~= nil then opts.extra(item) else {}) do
        table.insert(acts, button(id, extra.what, extra.glyph, extra.tooltip, extra.onClick))
      end
    end
    table.insert(acts, button(id, "pin", if item.pinned then "pinned" else "pin", if item.pinned then "Unpin" else "Pin", function()
      common.sendServiceCmd("shelf_toggle_pin", { id = item.id })
    end, if item.pinned then "primary" else nil))
    table.insert(acts, button(id, "remove", "x", "Remove", function()
      common.sendServiceCmd("shelf_remove", { id = item.id })
    end))

    -- There is no room for the formats next to the buttons, so one button shows them instead.
    if small then
      local jobs = noctalia.state.get("shelf_jobs")
      local busy = type(jobs) == "table" and jobs[id] ~= nil
      local formats = common.convertFormats(item)
      if #formats > 0 and not busy then
        table.insert(acts, 1, button(id, "convert", "transform", "Convert to " .. string.upper(table.concat(formats, ", ")), function()
          opts.pick(id)
        end, "secondary"))
      end
      if busy then
        acts = { ui_h.convertLine(item, true) }
      elseif opts.picking == id and #formats > 0 then
        acts = { ui_h.convertLine(item, true, reports), button(id, "back", "arrow-back-up", "Back", function()
          opts.pick(nil)
        end) }
      end
    end

    local rowKey = opts.prefix .. "row-" .. id
    if opts.view == "tiles" then
      local thumbKey = opts.prefix .. "thumb-" .. id
      local thumb = {
        key = thumbKey,
        width = tileW - 12,
        height = 46,
        radius = 8,
        tooltip = label .. (if open ~= nil then " · click to open" else " · click to copy"),
        onClick = open or copy,
        onHover = reports(thumbKey),
      }
      if item.kind == "image" then
        thumb.path, thumb.fit = value, "cover"
      else
        thumb.fill, thumb.align, thumb.justify = "surface_container_highest/0.55", "center", "center"
      end
      table.insert(tiles, ui.column({
        key = rowKey,
        width = tileW,
        height = common.SHELF_TILE_H,
        padding = 6,
        gap = 3,
        radius = m.itemRadius,
        fill = fill,
        onHover = reports(rowKey),
      }, {
        if item.kind == "image" then ui.image(thumb) else ui.column(thumb, { ui.glyph({ name = GLYPHS[item.kind] or "clipboard", size = 22, color = "primary" }) }),
        ui.label({ text = label, fontSize = 11, fontWeight = "medium", color = "on_surface", maxLines = 1, maxWidth = tileW - 12 }),
        ui.row({ height = 22, align = "center", justify = "center", gap = 0 }, acts),
      }))
    else
      local info = { ui.label({ text = label, fontSize = 12, fontWeight = "medium", color = "on_surface", maxLines = 1 }) }
      if not small then
        local device = tostring(opts.device or "")
        local sub = {}
        if device ~= "" and type(item.originDevice) == "string" and item.originDevice ~= "" and item.originDevice ~= device and tostring(item.originName or "") ~= "" then
          table.insert(sub, "from " .. item.originName)
        end
        if opts.full and value ~= "" and label ~= value then
          table.insert(sub, common.truncate(value, 40))
        end
        if #sub > 0 then
          table.insert(info, ui.label({ text = table.concat(sub, " · "), fontSize = if opts.full then 11 else 10, color = "on_surface_variant", maxLines = 1 }))
        end
        table.insert(info, ui_h.convertLine(item, false, reports))
      end
      table.insert(nodes, ui.row({
        key = rowKey,
        align = "center",
        gap = if small then 6 else 7,
        paddingH = 8,
        paddingV = if small then 3 else 6,
        radius = m.itemRadius,
        fill = fill,
        onHover = reports(rowKey),
        onClick = if small then (open or copy) else nil,
        tooltip = if small then (if open ~= nil then "Click to open" else "Click to copy") else nil,
      }, {
        ui.glyph({ name = GLYPHS[item.kind] or "clipboard", size = if small then 13 else 14, color = "primary" }),
        ui.column({ gap = 1, flexGrow = 1 }, info),
        ui.row({ align = "center", gap = if small then 0 else 1 }, acts),
      }))
    end
  end

  for i = 1, #tiles, columns do
    table.insert(nodes, ui.row({ key = opts.prefix .. "tiles-" .. tostring(i), gap = 6, align = "start" }, table.move(tiles, i, math.min(i + columns - 1, #tiles), 1, {})))
  end
  return nodes
end

-- ── Small pictures for the settings ──────────────────────────────────────────

-- A view in small: bars and blocks where its texts, icons and buttons are.
function M.mini(view: string, w: number, h: number, key: string): any
  local rows = {}
  local function block(bw: number, bh: number, fill: string, radius: number?)
    return ui.box({ width = bw, height = bh, radius = radius or 2, fill = fill })
  end
  local line, button, item = "on_surface/0.70", "on_surface_variant/0.45", "surface_container_highest/0.85"
  if view == "tiles" then
    local tw, th = math.floor((w - 8) / 3), math.floor((h - 4) / 2)
    for r = 1, 2 do
      local row = {}
      for c = 1, 3 do
        table.insert(row, ui.column({ width = tw, height = th, radius = 3, padding = 2, gap = 2, align = "center", justify = "center", fill = item }, {
          block(tw - 6, math.max(3, th - 11), if r == 1 and c == 2 then "tertiary/0.70" else "primary/0.55"),
          block(tw - 10, 2, line, 1),
        }))
      end
      table.insert(rows, ui.row({ gap = 4, align = "start" }, row))
    end
  else
    local n = if view == "compact" then 5 else 3
    local rh = math.floor((h - (n - 1) * 3) / n)
    for r = 1, n do
      local dot = math.min(6, rh - 2)
      local texts = { block(w * (0.30 + 0.07 * (r % 3)), 2.5, line, 1) }
      if view ~= "compact" then
        table.insert(texts, block(w * 0.22, 2, button, 1))
      end
      table.insert(rows, ui.row({ width = w, height = rh, radius = 3, paddingH = 4, gap = 4, align = "center", fill = item }, {
        block(dot, dot, "primary/0.75"),
        ui.column({ gap = 2, flexGrow = 1, justify = "center", align = "start" }, texts),
        block(3, 3, button),
        block(3, 3, button),
      }))
    end
  end
  return ui.column({ key = key, width = w, height = h, gap = if view == "tiles" then 4 else 3, align = "start" }, rows)
end

-- A small screen with the bar, the pill, and the open shelf where these settings put it.
function M.screen(prefs: { [string]: any }, inPill: boolean, w: number, h: number): any
  local edge, position = tostring(prefs.edge or "right"), tostring(prefs.position or "center")
  local sw, sh = 78, 62
  local along = if position == "start" then 0.12 elseif position == "end" then 0.88 else 0.5
  local x, y
  if inPill then
    x, y = (w - sw) / 2, 5
  elseif edge == "left" or edge == "right" then
    x, y = if edge == "left" then 3 else w - sw - 3, 14 + (h - sh - 17) * along
  else
    x, y = 3 + (w - sw - 6) * along, if edge == "top" then 16 else h - sh - 3
  end
  -- The strip that opens it; in the pill, the pill does.
  local strip = if edge == "left" or edge == "right"
    then { if edge == "left" then 0 else w - 3, y + sh / 2 - 12, 3, 24 }
    else { x + sw / 2 - 14, if edge == "top" then 13 else h - 3, 28, 3 }
  local off = prefs.openOn == "off"

  local layers = {}
  local function put(px: number, py: number, pw: number, ph: number, node: any)
    -- Every layer is as high as the screen and drawn over the one before it.
    table.insert(layers, ui.column({ width = pw, height = h, align = "start", translateX = px, translateY = py - #layers * h }, { node }))
  end
  put(5, 5, w - 10, 7, ui.box({ width = w - 10, height = 7, radius = 3.5, fill = "surface_container_highest/0.70" }))
  put((w - 34) / 2, 5, 34, 7, ui.box({ key = "mini-pill", width = 34, height = 7, radius = 3.5, fill = if inPill and not off then "primary" else "on_surface_variant/0.60" }))
  if not off then
    if not inPill then
      put(strip[1], strip[2], strip[3], strip[4], ui.box({ key = "mini-strip", width = strip[3], height = strip[4], radius = 1.5, fill = "primary" }))
    end
    put(x, y, sw, sh, ui.column({ key = "mini-shelf", width = sw, height = sh, radius = 7, padding = 5, gap = 4, align = "start", fill = "surface_container", border = "primary/0.60", borderWidth = 1 }, {
      ui.box({ width = 22, height = 3, radius = 1.5, fill = "primary/0.80" }),
      M.mini(tostring(prefs.view or "list"), sw - 10, sh - 17, "mini-view"),
    }))
  end
  return ui.column({ key = "shelf-preview", width = w, height = h, radius = 10, gap = 0, align = "start", clip = true, fill = "surface", border = "outline_variant/0.65", borderWidth = 1 }, layers)
end

-- ── The open shelf ───────────────────────────────────────────────────────────

-- opts: redraw(), trigger() -> what opened it ("hover", "drag", or by hand), close(manual), and for a
-- place without its own fast ticks countdown(on): whether `tick` is needed now.
function M.create(opts: { [string]: any })
  local function shared(name: string): { [string]: any }
    local v = noctalia.state.get(name)
    return if type(v) == "table" then v else {}
  end
  local picking: string? = nil
  local over: { [string]: boolean } = {} -- the parts under the pointer
  local parts: { [string]: boolean } = {} -- all that are drawn
  local idleMs = 0 -- since when nobody needs it
  local waitMs = math.huge -- how long it then stays
  local api = {}

  local function inUse(): boolean
    return next(over) ~= nil or shared("shelf_drag").active == true
  end
  local function countdown()
    if inUse() then
      idleMs = 0
    end
    if opts.countdown ~= nil then
      opts.countdown(waitMs ~= math.huge and not inUse())
    end
  end

  -- Only the innermost part under the pointer hears of it, so every part reports for the whole shelf.
  function api.reports(part: string): (any) -> ()
    parts[part] = true
    return function(entered)
      over[part] = if tostring(entered) == "true" then true else nil
      if next(over) ~= nil then
        waitMs = 340
      end
      countdown()
    end
  end

  function api.opened()
    over, picking, idleMs = {}, nil, 0
    local how = opts.trigger()
    waitMs = if how == "hover" or how == "drag" then 1400 else math.huge
    countdown()
  end

  -- Call it often. Closes the shelf some time after the pointer, or the dragged file, left it.
  function api.tick()
    local now = noctalia.nowMs()
    if shared("shelf_prefs").autoHide == false or shared("shelf_overlay").keepOpen == true or inUse() then
      idleMs = 0
    elseif idleMs == 0 then
      idleMs = now
    elseif now - idleMs >= waitMs then
      waitMs = math.huge
      opts.close(false)
    end
  end

  function api.build(w: number, h: number): any
    parts = {}
    local items, prefs, sync = shared("shelf_items"), shared("shelf_prefs"), shared("shelf_sync")
    local keepOpen, dragged = shared("shelf_overlay").keepOpen == true, shared("shelf_drag").active == true
    local online, paired = tonumber(sync.connectedCount) or 0, tonumber(sync.pairedCount) or 0

    local title = {
      ui.glyph({ name = "box", size = 15, color = "primary" }),
      ui.label({ text = "Shelf" .. (if #items > 0 then (" · " .. tostring(#items)) else ""), fontSize = 13, fontWeight = "semibold", color = "on_surface", maxLines = 1 }),
    }
    if type(sync.pendingPair) == "table" then
      table.insert(title, ui_h.badge("Pair!", "#FF9F0A28", "#FF9F0A"))
    elseif paired > 0 then
      table.insert(title, ui.box({
        key = "shelf-sync-dot",
        width = 6,
        height = 6,
        radius = 3,
        fill = if online > 0 then "#30D158" else "on_surface_variant/0.55",
        tooltip = if online > 0 then (tostring(online) .. " paired device(s) online") else (tostring(paired) .. " paired device(s) offline"),
        onHover = api.reports("shelf-sync-dot"),
      }))
    end
    local function button(key: string, glyph: string, tooltip: string, onClick: () -> (), on: boolean?)
      return ui.button({ key = key, glyph = glyph, glyphSize = 13, variant = if on then "secondary" else "ghost", controlSize = "sm", tooltip = tooltip, onClick = onClick, onHover = api.reports(key) })
    end
    local header = ui.row({ key = "shelf-header", width = w, height = 32, align = "center", gap = 6 }, {
      ui.row({ align = "center", gap = 6, flexGrow = 1 }, title),
      ui.row({ align = "center", gap = 2 }, {
        button("shelf-clip", "plus", "Park clipboard", function()
          common.sendServiceCmd("shelf_add_clipboard")
        end),
        button("shelf-keep", if keepOpen then "pinned" else "pin", if keepOpen then "Stays open. Click to let it close by itself" else "Keep open", function()
          common.sendServiceCmd("shelf_overlay_keep", { keep = not keepOpen })
        end, keepOpen),
        button("shelf-settings", "settings", "Shelf settings", function()
          opts.close(false)
          common.openHub("shelf:settings")
        end),
        button("shelf-close", "x", if prefs.clearOnClose == true then "Close and clear unpinned" else "Close", function()
          opts.close(true)
        end),
      }),
    })

    -- A scroll area keeps 4px free at its sides and 8px above and below, so it sticks out by that.
    local listH = h - 40
    local rows = {}
    local need = common.shelfListHeight(prefs.view, #items, w)
    if dragged then
      need += common.SHELF_DROP_H + 6
      table.insert(rows, ui.row({ key = "shelf-drop", height = common.SHELF_DROP_H, align = "center", justify = "center", gap = 7, radius = 10, fill = "primary_container/0.55", border = "primary", borderWidth = 1 }, {
        ui.glyph({ name = "download", size = 15, color = "primary" }),
        ui.label({ text = "Drop it here to park it", fontSize = 12, fontWeight = "semibold", color = "primary", maxLines = 1 }),
      }))
    end
    if #items > 0 then
      local drawn = M.items(items, {
        view = prefs.view,
        width = if need > listH then w - 14 else w, -- less the scroll bar
        prefix = "shelf-",
        device = sync.deviceId,
        reports = api.reports,
        picking = picking,
        pick = function(id)
          picking = id
          opts.redraw()
        end,
      })
      table.move(drawn, 1, #drawn, #rows + 1, rows)
    elseif not dragged then
      table.insert(rows, ui.row({ key = "shelf-empty", align = "center", gap = 8, paddingH = 8, paddingV = 8, radius = 10, fill = "surface_container_high/0.50" }, {
        ui.label({ text = "Drop a file here, or", fontSize = 12, color = "on_surface_variant", flexGrow = 1, maxLines = 1 }),
        ui.button({
          key = "shelf-empty-clip",
          text = "Park Clipboard",
          glyph = "clipboard",
          glyphSize = 12,
          variant = "secondary",
          controlSize = "sm",
          onClick = function()
            common.sendServiceCmd("shelf_add_clipboard")
          end,
          onHover = api.reports("shelf-empty-clip"),
        }),
      }))
    end

    local children = {
      header,
      ui.row({ key = "shelf-list", width = w + 8, height = listH + 16, translateX = -4 }, { ui.scroll({ key = "shelf-scroll", flexGrow = 1, padding = 0 }, {
        ui.column({ key = "shelf-rows", minHeight = listH, gap = if prefs.view == "compact" then 4 elseif prefs.view == "tiles" then 6 else 5, onHover = api.reports("shelf-rows") }, rows),
      }) }),
    }
    if need > listH then
      -- Over the scroll bar, which keeps the pointer to itself.
      table.insert(children, ui.box({ key = "shelf-bar", width = 20, height = listH, translateX = w - 14, translateY = -(listH + 8), onHover = api.reports("shelf-bar") }))
    end
    for part in pairs(over) do
      if not parts[part] then
        over[part] = nil -- it is gone, and will not say so
      end
    end
    return ui.column({ key = "shelf", width = w, height = h, gap = 0, align = "start", onHover = api.reports("shelf") }, children)
  end

  for _, name in ipairs({ "shelf_items", "shelf_jobs", "shelf_prefs", "shelf_overlay", "shelf_sync" }) do
    noctalia.state.watch(name, function()
      opts.redraw()
    end)
  end
  noctalia.state.watch("shelf_drag", function(v)
    if type(v) == "table" and v.active ~= true and waitMs ~= math.huge then
      waitMs = if v.dropped then 1400 else 340
    end
    countdown()
    opts.redraw()
  end)

  return api
end

return M
