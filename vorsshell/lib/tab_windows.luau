--!nonstrict
-- Windows & Layout tab view: Live Umbriel window switcher, real app icons,
-- search filter, window snap/region/monitor layout tweaks via noctalia.umbriel.action,
-- and quick close / force-kill controls.

local common = require("./common.luau")
local ui_h = require("./ui_helpers.luau")

local M = {}

function M.create(onRedraw: () -> ())
  local iconCache: { [string]: string } = {}
  local state = {
    subId = nil :: number?,
    windows = {} :: { any },
    workspaces = {} :: { any },
    query = "",
    compositor = noctalia.compositor.name(),
  }

  local function resolveIcon(appId: string): string?
    if appId == "" then
      return nil
    end
    local cached = iconCache[appId]
    if cached ~= nil then
      return if cached ~= "" then cached else nil
    end
    local p = noctalia.appIconPath(appId, 24)
    iconCache[appId] = p or ""
    return p
  end

  local function workspaceLabel(wsId: any): string
    local id = tostring(wsId or "")
    for _, ws in ipairs(state.workspaces) do
      if tostring(ws.id or "") == id then
        local nm = tostring(ws.name or ws.index or id)
        return "WS " .. nm
      end
    end
    if id ~= "" then
      return id
    end
    return ""
  end

  local function doUmbriel(req: { [string]: any }, osdLabel: string?)
    noctalia.umbriel.action(req, function(ok, err)
      if ok and osdLabel ~= nil then
        noctalia.osd.show("layout-2", osdLabel)
      elseif not ok and err then
        noctalia.notifyError("Window action", err)
      end
    end)
  end

  local api = {}

  function api.onOpen()
    if state.subId == nil then
      state.subId = noctalia.compositor.subscribe({ events = { "windows", "workspaces" } }, function(event, data)
        if event == "windows" and type(data) == "table" then
          state.windows = data
          onRedraw()
        elseif event == "workspaces" and type(data) == "table" then
          state.workspaces = data
          onRedraw()
        elseif event == "reset" then
          state.windows = {}
          state.workspaces = {}
          onRedraw()
        end
      end)
    end
  end

  function api.onClose()
    if state.subId ~= nil then
      noctalia.compositor.unsubscribe(state.subId)
      state.subId = nil
    end
  end

  function api.headerActions()
    return {}
  end

  function api.subtitle(): string
    local n = #state.windows
    if n > 0 then
      return tostring(n) .. " open " .. (if n == 1 then "window" else "windows") .. " · Umbriel layout & snap"
    end
    return "Live window switcher & Umbriel layout tweaks"
  end

  function api.build()
    local sections = {}

    if state.compositor ~= "umbriel" then
      table.insert(sections, ui_h.card("Compositor", { glyph = "layout-2" }, {
        ui_h.emptyState("layout-2", "Umbriel IPC not active", "Detected compositor: " .. tostring(state.compositor)),
      }))
      return ui.column({ gap = 10 }, sections)
    end

    -- ── Focused Window Layout & Snap Card ──
    local focusedWin = nil
    for _, w in ipairs(state.windows) do
      if w.focused == true then
        focusedWin = w
        break
      end
    end

    local focusTitle = if focusedWin ~= nil then common.truncate(tostring(focusedWin.title or focusedWin.app_id or "Focused"), 30) else "No focused window"
    table.insert(sections, ui_h.card("Focused Window Tweaks", {
      key = "win-tweaks-card",
      glyph = "layout-2",
      right = ui_h.badge(focusTitle, "surface_container_high", "on_surface_variant"),
    }, {
      ui.row({ gap = 6 }, {
        ui.button({
          key = "wt-center",
          text = "Center",
          variant = "secondary",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function() doUmbriel({ action = "window-center" }, "Centered window") end,
        }),
        ui.button({
          key = "wt-float",
          text = if focusedWin and focusedWin.floating then "Tile" else "Float",
          variant = if focusedWin and focusedWin.floating then "primary" else "secondary",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function() doUmbriel({ action = "window-toggle-floating" }, "Toggled floating") end,
        }),
        ui.button({
          key = "wt-max",
          text = "Maximize",
          variant = if focusedWin and focusedWin.maximized then "primary" else "secondary",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function() doUmbriel({ action = "window-toggle-maximize" }, "Toggled maximize") end,
        }),
        ui.button({
          key = "wt-tab",
          text = "Tabbed",
          variant = if focusedWin and focusedWin.tabbed then "primary" else "secondary",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function() doUmbriel({ action = "column-toggle-tabbed" }, "Toggled tabbed") end,
        }),
      }),
      ui.row({ gap = 6 }, {
        ui.button({
          key = "wt-snap-l",
          text = "Left",
          variant = "outline",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function() doUmbriel({ action = "window-set-region", region = "left" }, "Snapped Left") end,
        }),
        ui.button({
          key = "wt-snap-r",
          text = "Right",
          variant = "outline",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function() doUmbriel({ action = "window-set-region", region = "right" }, "Snapped Right") end,
        }),
        ui.button({
          key = "wt-snap-t",
          text = "Top",
          variant = "outline",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function() doUmbriel({ action = "window-set-region", region = "top" }, "Snapped Top") end,
        }),
        ui.button({
          key = "wt-snap-b",
          text = "Bottom",
          variant = "outline",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function() doUmbriel({ action = "window-set-region", region = "bottom" }, "Snapped Bottom") end,
        }),
        ui.button({
          key = "wt-snap-clr",
          text = "Clear",
          variant = "ghost",
          controlSize = "sm",
          tooltip = "Clear snap region",
          onClick = function() doUmbriel({ action = "window-clear-region" }, "Cleared region") end,
        }),
      }),
      ui.row({ gap = 6 }, {
        ui.button({
          key = "wt-width",
          text = "Cycle Width",
          glyph = "arrows-maximize",
          glyphSize = 13,
          variant = "secondary",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function() doUmbriel({ action = "window-cycle-primary-extent" }) end,
        }),
        ui.button({
          key = "wt-mon-prev",
          text = "Prev Monitor",
          variant = "outline",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function() doUmbriel({ action = "window-move-to-output-previous" }, "Moved to previous monitor") end,
        }),
        ui.button({
          key = "wt-mon-next",
          text = "Next Monitor",
          variant = "outline",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function() doUmbriel({ action = "window-move-to-output-next" }, "Moved to next monitor") end,
        }),
      }),
    }))

    -- ── Open Windows List Card ──
    local listChildren = {
      ui.input({
        key = "win-filter-input",
        value = state.query,
        placeholder = "Filter open windows…",
        controlSize = "sm",
        onChange = function(v)
          state.query = tostring(v or "")
          onRedraw()
        end,
      }),
    }

    local q = string.lower(noctalia.string.trim(state.query))
    local sorted = {}
    for _, w in ipairs(state.windows) do
      local title = tostring(w.title or "")
      local appId = tostring(w.app_id or "")
      if q == ""
        or string.find(string.lower(title), q, 1, true)
        or string.find(string.lower(appId), q, 1, true)
        or string.find(string.lower(tostring(w.output or "")), q, 1, true)
      then
        table.insert(sorted, w)
      end
    end
    table.sort(sorted, function(a, b)
      if (a.focused == true) ~= (b.focused == true) then
        return a.focused == true
      end
      local wa = tostring(a.workspace or "")
      local wb = tostring(b.workspace or "")
      if wa ~= wb then
        return wa < wb
      end
      return tostring(a.app_id or "") < tostring(b.app_id or "")
    end)

    if #sorted == 0 then
      table.insert(listChildren, ui_h.emptyState("app-window", "No matching windows", if q ~= "" then "Try clearing the filter." else nil))
    else
      for _, w in ipairs(sorted) do
        local wid = tostring(w.id or "")
        local appId = tostring(w.app_id or "")
        local title = tostring(w.title or appId)
        local isFocused = w.focused == true
        local iconPath = resolveIcon(appId)
        local meta = workspaceLabel(w.workspace)
        if w.output and w.output ~= "" then
          meta = (if meta ~= "" then (meta .. " · ") else "") .. tostring(w.output)
        end
        if w.floating then
          meta = meta .. " · Float"
        end

        local leftParts = {}
        if iconPath ~= nil then
          table.insert(leftParts, ui.image({ path = iconPath, width = 20, height = 20, radius = 4 }))
        else
          table.insert(leftParts, ui.glyph({ name = "app-window", size = 16, color = if isFocused then "primary" else "on_surface_variant" }))
        end
        table.insert(leftParts, ui.column({ gap = 1, flexGrow = 1 }, {
          ui.label({
            text = common.truncate(title, 38),
            fontSize = 12,
            fontWeight = if isFocused then "semibold" else "medium",
            color = "on_surface",
            maxLines = 1,
          }),
          ui.label({
            text = common.truncate(appId, 24) .. (if meta ~= "" then (" · " .. meta) else ""),
            fontSize = 11,
            color = "on_surface_variant",
            maxLines = 1,
          }),
        }))

        table.insert(listChildren, ui.row({
          key = "win-row-" .. wid,
          align = "center",
          gap = 8,
          paddingH = 9,
          paddingV = 7,
          fill = if isFocused then "primary_container/0.45" else "surface_container_high/0.55",
          border = if isFocused then "primary/0.45" else nil,
          borderWidth = if isFocused then 1 else nil,
          radius = ui_h.metrics().itemRadius,
          onClick = function()
            doUmbriel({ action = "window-focus", id = wid })
          end,
        }, {
          ui.row({ align = "center", gap = 8, flexGrow = 1 }, leftParts),
          ui.button({
            key = "win-cls-" .. wid,
            glyph = "x",
            glyphSize = 13,
            variant = "ghost",
            controlSize = "sm",
            tooltip = "Close window",
            onClick = function()
              doUmbriel({ action = "window-close", id = wid })
            end,
          }),
          ui.button({
            key = "win-kill-" .. wid,
            glyph = "flame",
            glyphSize = 13,
            variant = "ghost",
            controlSize = "sm",
            tooltip = "Force kill window",
            onClick = function()
              doUmbriel({ action = "window-kill", id = wid }, "Killed " .. common.truncate(appId, 20))
            end,
          }),
        }))
      end
    end

    table.insert(sections, ui_h.card("Open Windows", {
      key = "win-list-card",
      glyph = "app-window",
      right = ui_h.badge(tostring(#state.windows)),
    }, listChildren))

    return ui.column({ gap = 10 }, sections)
  end

  return api
end

return M
