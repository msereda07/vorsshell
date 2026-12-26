--!nonstrict
-- Tools tab view: listening ports and the programs behind them.

local ui_h = require("./ui_helpers.luau")

local M = {}

function M.create(onRedraw: () -> ())
  local pluginDir = noctalia.pluginDir() or "."
  local toolSys = pluginDir .. "/scripts/tool-sys"

  local state = {
    ports = nil :: { any }?,
    portsBusy = false,
  }

  local function scanPorts()
    if state.portsBusy then
      return
    end
    state.portsBusy = true
    onRedraw()
    noctalia.runAsync({ "python3", "-I", toolSys, "ports" }, function(res)
      state.portsBusy = false
      if res.exitCode == 0 and res.stdout then
        local d = noctalia.json.decode(res.stdout)
        if type(d) == "table" then
          table.sort(d, function(a, b)
            local pa = (tonumber(a.pid) or 0) > 0
            local pb = (tonumber(b.pid) or 0) > 0
            if pa ~= pb then
              return pa
            end
            return (tonumber(a.port) or 0) < (tonumber(b.port) or 0)
          end)
          state.ports = d
        end
      end
      onRedraw()
    end, 8000)
  end

  local api = {}

  function api.onOpen()
    scanPorts()
  end

  function api.onClose() end

  function api.headerActions()
    return {
      ui.button({
        key = "tools-refresh",
        glyph = "refresh",
        glyphSize = 15,
        variant = "ghost",
        controlSize = "sm",
        tooltip = "Refresh",
        onClick = scanPorts,
      }),
    }
  end

  function api.subtitle(): string
    if type(state.ports) == "table" then
      return tostring(#state.ports) .. " listening ports"
    end
    return "Listening ports"
  end

  function api.build()
    local portChildren = {}
    if state.portsBusy then
      table.insert(portChildren, ui.label({ text = "Scanning listening ports…", fontSize = 12, color = "on_surface_variant" }))
    elseif type(state.ports) ~= "table" or #state.ports == 0 then
      table.insert(portChildren, ui.label({ text = "No user listening TCP/UDP ports found.", fontSize = 12, color = "on_surface_variant" }))
    else
      for i = 1, math.min(10, #state.ports) do
        local p = state.ports[i]
        local pid = tonumber(p.pid)
        table.insert(portChildren, ui.row({
          key = "port-" .. tostring(p.port or i) .. "-" .. tostring(pid or i),
          align = "center",
          gap = 8,
          paddingH = 8,
          paddingV = 5,
          fill = "surface_container_high/0.55",
          radius = ui_h.metrics().chipRadius,
        }, {
          ui_h.badge(":" .. tostring(p.port or "?"), "primary_container/0.65", "primary"),
          ui.column({ gap = 0, flexGrow = 1 }, {
            ui.label({
              text = if p.proc and p.proc ~= "" then tostring(p.proc) else "system service",
              fontSize = 12,
              fontWeight = "medium",
              color = "on_surface",
              maxLines = 1,
            }),
            ui.label({
              text = tostring(p.proto or "tcp") .. " · " .. tostring(p.addr or "*") .. (if pid ~= nil and pid > 0 then (" · PID " .. tostring(pid)) else ""),
              fontSize = 11,
              color = "on_surface_variant",
              maxLines = 1,
            }),
          }),
          if pid ~= nil and pid > 0 then ui.button({
            glyph = "x",
            glyphSize = 13,
            variant = "ghost",
            controlSize = "sm",
            tooltip = "Terminate PID " .. tostring(pid),
            onClick = function()
              noctalia.runAsync({ "kill", "-TERM", tostring(pid) }, function()
                noctalia.osd.show("plug", "Terminated PID " .. tostring(pid))
                scanPorts()
              end)
            end,
          }) else nil,
        }))
      end
    end
    return ui.column({ gap = 10 }, {
      ui_h.card("Listening Ports", { key = "tools-ports", glyph = "plug" }, portChildren),
    })
  end

  return api
end

return M
