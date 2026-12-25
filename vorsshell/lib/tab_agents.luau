--!nonstrict
-- Agents tab view: agents waiting for an answer, running agents, and plan limits.

local common = require("./common.luau")
local S = require("./settings.luau")
local ui_h = require("./ui_helpers.luau")
local questionCard = require("./question_card.luau")

local M = {}

local function winTitle(w: { [string]: any }): string
  if w.kind == "session" then
    local mins = tonumber(w.minutes)
    if mins ~= nil and mins > 0 then
      return tostring(math.floor(mins / 60 + 0.5)) .. "-hour window"
    end
    return "5-hour window"
  elseif w.kind == "weekly" then
    return "Weekly limit"
  end
  return tostring(w.label or "Plan limit")
end

local function limitColor(used: number): string
  if used >= 90 then
    return "error"
  elseif used >= 70 then
    return "#F59E0B"
  end
  return "primary"
end

function M.create(onRedraw: () -> ())
  local state = {
    live = noctalia.state.get("agents_live") or { count = 0, effectiveCount = 0, items = {}, displayItems = {} },
    input = noctalia.state.get("agents_input") or { count = 0, effectiveCount = 0, items = {}, displayItems = {} },
    visuals = noctalia.state.get("agent_visuals") or { colors = { "#4285F4" }, needsInputColor = "#FF9F0A" },
    usage = noctalia.state.get("agents_usage"),
  }
  local questions = questionCard.create(onRedraw)

  noctalia.state.watch("agents_live", function(v)
    if type(v) == "table" then
      state.live = v
      onRedraw()
    end
  end)
  noctalia.state.watch("agents_input", function(v)
    if type(v) == "table" then
      state.input = v
      onRedraw()
    end
  end)
  noctalia.state.watch("agent_visuals", function(v)
    if type(v) == "table" then
      state.visuals = v
      onRedraw()
    end
  end)
  noctalia.state.watch("agents_usage", function(v)
    state.usage = v
    onRedraw()
  end)
  local api = {}

  function api.onOpen()
    state.live = noctalia.state.get("agents_live") or state.live
    state.input = noctalia.state.get("agents_input") or state.input
    state.visuals = noctalia.state.get("agent_visuals") or state.visuals
    state.usage = noctalia.state.get("agents_usage") or state.usage
  end

  function api.onClose() end

  function api.headerActions()
    return {
      ui.button({
        key = "ag-refresh",
        glyph = "refresh",
        glyphSize = 15,
        variant = "ghost",
        controlSize = "sm",
        tooltip = "Refresh agent sessions & usage",
        onClick = function()
          common.sendServiceCmd("refresh_agents")
        end,
      }),
    }
  end

  function api.subtitle(): string
    local inCount = tonumber(state.input.effectiveCount or state.input.count) or 0
    local count = tonumber(state.live.effectiveCount or state.live.count) or 0
    if inCount > 0 then
      return tostring(inCount) .. (if inCount == 1 then " agent needs input" else " agents need input")
    end
    if count > 0 then
      return common.agentsText(count, state.live.waiting)
    end
    return "All agents idle"
  end

  function api.build()
    local enabled = S.get("agents_enabled")
    if not enabled then
      return ui_h.card("Agent monitoring disabled", { glyph = "robot" }, {
        ui_h.emptyState("robot", "Agent monitoring is turned off", "Turn it on in the settings."),
        ui.button({
          text = "Open Settings",
          glyph = "settings",
          variant = "primary",
          controlSize = "sm",
          onClick = function()
            common.requestHubTab("settings:agents")
          end,
        }),
      })
    end

    local sections = {}
    local now = noctalia.nowMs()
    local liveItems = if type(state.live.displayItems) == "table" then state.live.displayItems elseif type(state.live.items) == "table" then state.live.items else {}
    local effCount = tonumber(state.live.effectiveCount or state.live.count) or #liveItems
    local inItems = if type(state.input.displayItems) == "table" then state.input.displayItems elseif type(state.input.items) == "table" then state.input.items else {}
    local effInput = tonumber(state.input.effectiveCount or state.input.count) or #inItems
    local inCol = tostring(state.visuals.needsInputColor or "#FF9F0A")

    -- ── Needs Input Alert Card ──
    if effInput > 0 then
      local inRows = {}
      for _, item in ipairs(inItems) do
        table.insert(inRows, questions.build(item, inCol))
      end
      table.insert(sections, ui_h.card("Needs Input", {
        key = "ag-input-card",
        glyph = "help-circle",
        glyphColor = inCol,
        right = ui_h.badge(tostring(effInput) .. " waiting", inCol .. "28", inCol),
      }, inRows))
    end

    -- ── Live Working Sessions Card ──
    local liveChildren = {}
    if #liveItems == 0 and effCount == 0 then
      table.insert(liveChildren, ui.label({
        text = "No agents are working right now.",
        fontSize = 13,
        color = "on_surface_variant",
      }))
    else
      for idx, item in ipairs(liveItems) do
        local col = tostring(item.color or "#4285F4")
        local started = tonumber(item.start)
        local elapsed = if started and started > 0 then common.formatDuration((now / 1000) - started) elseif item.last then common.formatAgo(item.last) else "preview"
        table.insert(liveChildren, ui.row({
          key = "live-" .. tostring(item.session or idx),
          align = "center",
          gap = 10,
          paddingH = 10,
          paddingV = 8,
          fill = col .. "18",
          border = col .. "38",
          borderWidth = 1,
          radius = ui_h.metrics().itemRadius,
        }, {
          ui.box({ width = 8, height = 8, radius = 4, fill = col }),
          ui.column({ gap = 1, flexGrow = 1 }, {
            ui.label({
              text = tostring(item.project or item.title or "Active session"),
              fontSize = 13,
              fontWeight = "semibold",
              color = "on_surface",
              maxLines = 1,
            }),
            ui.label({
              text = tostring(item.who or "Agent") .. (if item.title and item.title ~= "" and item.title ~= item.project then (" · " .. common.truncate(item.title, 40)) else ""),
              fontSize = 11,
              color = "on_surface_variant",
              maxLines = 1,
            }),
          }),
          ui.label({
            text = if item.waiting then "Waiting" else elapsed,
            fontSize = 12,
            fontWeight = "medium",
            color = col,
          }),
        }))
      end
    end

    local primaryDot = if type(state.visuals.colors) == "table" and state.visuals.colors[1] then tostring(state.visuals.colors[1]) else "#4285F4"
    local liveBadge = if effCount > 0 then ui_h.badge(tostring(effCount) .. (if state.live.demo then " preview" elseif state.live.waiting then " waiting" else " active"), primaryDot .. "28", primaryDot) else ui_h.badge("Idle", "surface_container_high", "on_surface_variant")
    table.insert(sections, ui_h.card("Live Sessions", {
      key = "ag-live-card",
      glyph = "activity",
      glyphColor = if effCount > 0 then primaryDot else "primary",
      right = liveBadge,
    }, liveChildren))

    -- ── Plan Limit Cards ──
    local shownAny = false
    for _, c in ipairs(if type(state.usage) == "table" and type(state.usage.cards) == "table" then state.usage.cards else {}) do
      if type(c.windows) == "table" and #c.windows > 0 then
        shownAny = true
        local rows = {}
        for wi, w in ipairs(c.windows) do
          local usedPct = common.clamp(tonumber(w.used) or 0, 0, 100)
          table.insert(rows, ui.column({ key = "win-" .. tostring(wi), gap = 4 }, {
            ui.row({ align = "center" }, {
              ui.label({
                text = winTitle(w) .. " · " .. tostring(math.floor(usedPct + 0.5)) .. "%",
                fontSize = 12,
                fontWeight = "medium",
                color = "on_surface",
                flexGrow = 1,
              }),
              ui.label({
                text = common.formatResetUntil(w.resets),
                fontSize = 11,
                color = "on_surface_variant",
              }),
            }),
            ui.progress({
              progress = usedPct / 100.0,
              fill = limitColor(usedPct),
              track = "surface_container_highest",
              height = 6,
              radius = 3,
            }),
          }))
        end
        table.insert(sections, ui_h.card(tostring(c.name or c.id), {
          key = "ag-card-" .. tostring(c.id),
          glyph = "robot",
          right = if type(c.plan) == "string" and c.plan ~= "" then ui_h.badge(c.plan) else nil,
        }, rows))
      end
    end
    if not shownAny then
      table.insert(sections, ui_h.card("Plan Limits", { glyph = "chart-line" }, {
        ui.label({
          text = if type(state.usage) == "table" then "No plan limits reported." else "Scanning local agent logs…",
          fontSize = 13,
          color = "on_surface_variant",
        }),
      }))
    end

    return ui.column({ gap = 10 }, sections)
  end

  return api
end

return M
