--!nonstrict
-- Agents tab view: Live working sessions, Needs-Input alerts, interactive
-- Center Pill light studio (animation variants, outline cut modes, agent colors),
-- API usage / cost / plan limits, and recent completions.

local common = require("./common.luau")
local ui_h = require("./ui_helpers.luau")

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

local function optionIndex(list: { { id: string, label: string } }, id: string): number
  for i, item in ipairs(list) do
    if item.id == id then
      return i - 1
    end
  end
  return 0
end

local function optionLabels(list: { { id: string, label: string } }): { string }
  local out = {}
  for _, item in ipairs(list) do
    table.insert(out, item.label)
  end
  return out
end

function M.create(onRedraw: () -> ())
  local state = {
    live = noctalia.state.get("agents_live") or { count = 0, effectiveCount = 0, items = {}, displayItems = {} },
    input = noctalia.state.get("agents_input") or { count = 0, effectiveCount = 0, items = {}, displayItems = {} },
    visuals = noctalia.state.get("agent_visuals") or {
      colors = { "#4285F4" },
      needsInputColor = "#FF9F0A",
      finishColor = "#30D158",
      animWorking = "wave_around",
      colorMode = "smooth_gradient",
      palette = {},
    },
    usage = noctalia.state.get("agents_usage"),
    finish = noctalia.state.get("agent_finish"),
    expandedCard = nil :: string?,
  }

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
  noctalia.state.watch("agent_finish", function(v)
    state.finish = v
    onRedraw()
  end)

  local api = {}

  function api.onOpen()
    state.live = noctalia.state.get("agents_live") or state.live
    state.input = noctalia.state.get("agents_input") or state.input
    state.visuals = noctalia.state.get("agent_visuals") or state.visuals
    state.usage = noctalia.state.get("agents_usage") or state.usage
    state.finish = noctalia.state.get("agent_finish")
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
      return if count == 1 then "1 agent actively working" else (tostring(count) .. " agents actively working")
    end
    return "All agents idle · live status & API usage"
  end

  function api.build()
    local enabled = noctalia.getConfig("agents_enabled") ~= false
    if not enabled then
      return ui_h.card("Agent monitoring disabled", { glyph = "robot" }, {
        ui_h.emptyState("robot", "Agent monitoring is turned off", "Enable it in VorsShell plugin settings."),
        ui.button({
          text = "Open Settings",
          glyph = "settings",
          variant = "primary",
          controlSize = "sm",
          onClick = function()
            noctalia.openSettings()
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
    local finCol = tostring(state.visuals.finishColor or "#30D158")
    local inCol = tostring(state.visuals.needsInputColor or "#FF9F0A")

    -- ── Finish banner (if active) ──
    if type(state.finish) == "table" and (tonumber(state.finish.expiresAtMs) or 0) > now then
      table.insert(sections, ui_h.card(nil, {
        key = "ag-finish-banner",
        fill = finCol .. "24",
        border = finCol .. "66",
        borderWidth = 1,
        padding = 12,
      }, {
        ui.row({ align = "center", gap = 10 }, {
          ui.glyph({ name = "circle-check", size = 18, color = finCol }),
          ui.column({ gap = 2, flexGrow = 1 }, {
            ui.label({
              text = tostring(state.finish.message or "Agent finished"),
              fontSize = 13,
              fontWeight = "semibold",
              color = "on_surface",
            }),
            ui.label({
              text = tostring(state.finish.who or "Agent") .. (if state.finish.title and state.finish.title ~= "" then (" · " .. tostring(state.finish.title)) else ""),
              fontSize = 12,
              color = "on_surface_variant",
              maxLines = 1,
            }),
          }),
          ui.button({
            glyph = "x",
            glyphSize = 13,
            variant = "ghost",
            controlSize = "sm",
            tooltip = "Dismiss",
            onClick = function()
              common.sendServiceCmd("dismiss_finish")
            end,
          }),
        }),
      }))
    end

    -- ── Needs Input Alert Card ──
    if effInput > 0 then
      local inRows = {}
      for idx, item in ipairs(inItems) do
        table.insert(inRows, ui.row({
          key = "need-in-" .. tostring(item.session or idx),
          align = "center",
          gap = 10,
          paddingH = 10,
          paddingV = 8,
          fill = inCol .. "20",
          border = inCol .. "55",
          borderWidth = 1,
          radius = ui_h.metrics().itemRadius,
        }, {
          ui.glyph({ name = "help-circle", size = 16, color = inCol }),
          ui.column({ gap = 1, flexGrow = 1 }, {
            ui.label({
              text = tostring(item.project or item.who or "Agent"),
              fontSize = 13,
              fontWeight = "semibold",
              color = "on_surface",
              maxLines = 1,
            }),
            ui.label({
              text = tostring(item.who or "Agent") .. " · " .. common.truncate(tostring(item.title or "Waiting for your input"), 40),
              fontSize = 11,
              color = "on_surface_variant",
              maxLines = 1,
            }),
          }),
          if state.input.demo == true then ui.button({
            text = "Clear",
            variant = "ghost",
            controlSize = "sm",
            onClick = function()
              common.sendServiceCmd("demo_input", { active = false })
            end,
          }) else nil,
        }))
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
            text = elapsed,
            fontSize = 12,
            fontWeight = "medium",
            color = col,
          }),
        }))
      end
    end

    local primaryDot = if type(state.visuals.colors) == "table" and state.visuals.colors[1] then tostring(state.visuals.colors[1]) else "#4285F4"
    local liveBadge = if effCount > 0 then ui_h.badge(tostring(effCount) .. (if state.live.demo then " preview" else " active"), primaryDot .. "28", primaryDot) else ui_h.badge("Idle", "surface_container_high", "on_surface_variant")
    table.insert(sections, ui_h.card("Live Sessions", {
      key = "ag-live-card",
      glyph = "activity",
      glyphColor = if effCount > 0 then primaryDot else "primary",
      right = liveBadge,
    }, liveChildren))

    -- ── Center Pill Light Studio (Preview & Quick Inspect) ──
    local pal = if type(state.visuals.palette) == "table" then state.visuals.palette else {}
    local swatchSpecs = {
      { label = "AG", col = tostring(pal.antigravity or "#4285F4"), tip = "Antigravity" },
      { label = "Claude", col = tostring(pal.claude or "#D97757"), tip = "Claude Code" },
      { label = "Codex", col = tostring(pal.codex or "#10A37F"), tip = "Codex" },
      { label = "OC", col = tostring(pal.opencode or "#06B6D4"), tip = "OpenCode" },
      { label = "Copilot", col = tostring(pal.copilot or "#A855F7"), tip = "Copilot" },
      { label = "Input", col = inCol, tip = "Needs input" },
      { label = "Done", col = finCol, tip = "Finished" },
    }
    local swatchNodes = {}
    for _, sw in ipairs(swatchSpecs) do
      table.insert(swatchNodes, ui.row({
        key = "sw-" .. sw.label,
        align = "center",
        gap = 4,
        paddingH = 6,
        paddingV = 3,
        radius = 999,
        fill = "surface_container_high/0.75",
        tooltip = sw.tip .. " (" .. sw.col .. ") — edit in Plugin Settings",
      }, {
        ui.box({ width = 7, height = 7, radius = 4, fill = sw.col }),
        ui.label({ text = sw.label, fontSize = 10, fontWeight = "medium", color = "on_surface_variant" }),
      }))
    end

    local anyPreview = state.live.demo == true or state.input.demo == true or state.visuals.previewAnim == true or state.visuals.previewColorMode == true
    local curAnim = tostring(state.visuals.animWorking or "wave_around")
    local curMode = tostring(state.visuals.colorMode or "smooth_gradient")

    local studioChildren = {
      ui.row({ gap = 6 }, {
        ui.column({ gap = 3, flexGrow = 1 }, {
          ui.label({ text = "Animation", fontSize = 11, color = "on_surface_variant" }),
          ui.select({
            key = "ag-preview-anim",
            options = optionLabels(common.ANIM_OPTIONS),
            selectedIndex = optionIndex(common.ANIM_OPTIONS, curAnim),
            controlSize = "sm",
            onChange = function(idx)
              local opt = common.ANIM_OPTIONS[(tonumber(idx) or 0) + 1]
              if opt ~= nil then
                common.sendServiceCmd("preview_anim", { anim = opt.id })
                if effCount == 0 then
                  common.sendServiceCmd("demo_working", { count = 3 })
                end
              end
            end,
          }),
        }),
        ui.column({ gap = 3, flexGrow = 1 }, {
          ui.label({ text = "Outline Cuts / Blend", fontSize = 11, color = "on_surface_variant" }),
          ui.select({
            key = "ag-preview-cm",
            options = optionLabels(common.COLOR_MODE_OPTIONS),
            selectedIndex = optionIndex(common.COLOR_MODE_OPTIONS, curMode),
            controlSize = "sm",
            onChange = function(idx)
              local opt = common.COLOR_MODE_OPTIONS[(tonumber(idx) or 0) + 1]
              if opt ~= nil then
                common.sendServiceCmd("preview_color_mode", { mode = opt.id })
                if effCount < 2 then
                  common.sendServiceCmd("demo_working", { count = 3 })
                end
              end
            end,
          }),
        }),
      }),
      ui.row({ gap = 6 }, {
        ui.button({
          key = "ag-demo-cycle",
          text = if state.live.demo == true then ("Agents: " .. tostring(effCount) .. " → +1") else "Preview Multi",
          glyph = "wave-sine",
          glyphSize = 13,
          variant = if state.live.demo then "primary" else "secondary",
          controlSize = "sm",
          flexGrow = 1,
          tooltip = "Cycle 1→5 simulated agents to preview color depth & outline splits",
          onClick = function()
            local cur = if state.live.demo == true then effCount else 0
            local nxt = if cur >= 5 then 0 else (cur + 1)
            common.sendServiceCmd("demo_working", { count = nxt })
          end,
        }),
        ui.button({
          key = "ag-test-input",
          text = if state.input.demo then "Input On" else "Test Input",
          glyph = "help-circle",
          glyphSize = 13,
          variant = if state.input.demo then "primary" else "secondary",
          controlSize = "sm",
          onClick = function()
            common.sendServiceCmd("demo_input", { active = not (state.input.demo == true) })
          end,
        }),
        ui.button({
          key = "ag-test-pulse",
          text = "Test Done",
          glyph = "circle-check",
          glyphSize = 13,
          variant = "secondary",
          controlSize = "sm",
          onClick = function()
            common.sendServiceCmd("test_done", { who = "Antigravity", message = "VorsShell", duration = 125 })
          end,
        }),
        if anyPreview then ui.button({
          key = "ag-clear-preview",
          glyph = "x",
          glyphSize = 13,
          variant = "outline",
          controlSize = "sm",
          tooltip = "Exit preview & restore configured defaults",
          onClick = function()
            common.sendServiceCmd("clear_previews")
          end,
        }) else nil,
      }),
      ui.row({ gap = 4, align = "center" }, swatchNodes),
    }

    table.insert(sections, ui_h.card("Center Pill Light", {
      key = "ag-studio-card",
      glyph = "sparkles",
      right = ui.button({
        key = "ag-studio-cfg",
        text = "Customize",
        glyph = "settings",
        glyphSize = 12,
        variant = "ghost",
        controlSize = "sm",
        tooltip = "Configure default animations, cuts, agent colors, and display mode",
        onClick = function()
          noctalia.openSettings()
        end,
      }),
    }, studioChildren))

    -- ── Usage & Plan Limit Cards ──
    local usage = state.usage
    if type(usage) ~= "table" then
      table.insert(sections, ui_h.card("Usage & Plan Limits", { glyph = "chart-line" }, {
        ui.label({ text = "Scanning local agent logs…", fontSize = 13, color = "on_surface_variant" }),
      }))
    else
      local cards = if type(usage.cards) == "table" then usage.cards else {}
      local shownAny = false
      for _, c in ipairs(cards) do
        local hasActivity = (type(c.all) == "table" and (tonumber(c.all.requests) or 0) > 0)
          or (type(c.windows) == "table" and #c.windows > 0)
        if hasActivity then
          shownAny = true
          local cardChildren = {}

          if type(c.windows) == "table" and #c.windows > 0 then
            for wi, w in ipairs(c.windows) do
              local usedPct = common.clamp(tonumber(w.used) or 0, 0, 100)
              table.insert(cardChildren, ui.column({ key = "win-" .. tostring(wi), gap = 4 }, {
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
          end

          local today = c.today or {}
          local week = c.week or {}
          local month = c.month or {}
          table.insert(cardChildren, ui_h.metricRow("Today", common.formatMoney(today.cost) .. " · " .. common.formatTokens(today.tokens) .. " tok", "on_surface", "m-today"))
          table.insert(cardChildren, ui_h.metricRow("Last 7 days", common.formatMoney(week.cost) .. " · " .. common.formatTokens(week.tokens) .. " tok", "on_surface", "m-7d"))
          table.insert(cardChildren, ui_h.metricRow("Last 30 days", common.formatMoney(month.cost) .. " · " .. common.formatTokens(month.tokens) .. " tok", "on_surface", "m-30d"))

          if (tonumber(month.saved) or 0) > 0.05 then
            table.insert(cardChildren, ui.label({
              text = "Prompt cache saved " .. common.formatMoney(month.saved) .. " (30d)",
              fontSize = 11,
              color = "#30D158",
            }))
          end

          if type(c.daily) == "table" and #c.daily >= 2 then
            local slice = {}
            local startIdx = math.max(1, #c.daily - 13)
            local peak = 0.0001
            for i = startIdx, #c.daily do
              local val = tonumber(c.daily[i].cost) or 0
              if val <= 0 then
                val = (tonumber(c.daily[i].tokens) or 0) / 1e6
              end
              if val > peak then
                peak = val
              end
              table.insert(slice, val)
            end
            local norm = {}
            for _, v in ipairs(slice) do
              table.insert(norm, common.clamp(math.sqrt(math.max(0, v) / peak), 0.05, 0.96))
            end
            while #norm < 4 do
              table.insert(norm, 1, 0.03)
            end
            table.insert(cardChildren, ui.graph({
              key = "graph-" .. tostring(c.id),
              values = norm,
              color = "primary",
              lineWidth = 2,
              fillOpacity = 0.22,
              height = 38,
            }))
          end

          local isExp = state.expandedCard == c.id
          local models = if type(c.models) == "table" then c.models else {}
          local projects = if type(c.projects) == "table" then c.projects else {}
          if #models > 0 or #projects > 0 then
            table.insert(cardChildren, ui.button({
              key = "exp-" .. tostring(c.id),
              text = if isExp then "Hide breakdown" else "Models & projects",
              glyph = if isExp then "chevron-down" else "chevron-right",
              glyphSize = 13,
              variant = "ghost",
              controlSize = "sm",
              contentAlign = "start",
              onClick = function()
                state.expandedCard = if isExp then nil else c.id
                onRedraw()
              end,
            }))
            if isExp then
              for mi = 1, math.min(4, #models) do
                local m = models[mi]
                table.insert(cardChildren, ui_h.metricRow(
                  "  " .. common.truncate(m.name or "model", 26),
                  common.formatMoney(m.cost) .. " · " .. common.formatTokens(m.tokens),
                  "on_surface_variant",
                  "mod-" .. tostring(mi)
                ))
              end
              for pi = 1, math.min(4, #projects) do
                local p = projects[pi]
                table.insert(cardChildren, ui_h.metricRow(
                  "  " .. common.truncate(p.name or "project", 26),
                  common.formatMoney(p.cost) .. " · " .. common.formatTokens(p.tokens),
                  "on_surface_variant",
                  "prj-" .. tostring(pi)
                ))
              end
            end
          end

          local planBadge = if type(c.plan) == "string" and c.plan ~= "" then ui_h.badge(c.plan) else nil
          table.insert(sections, ui_h.card(tostring(c.name or c.id), {
            key = "ag-card-" .. tostring(c.id),
            glyph = "robot",
            right = planBadge,
          }, cardChildren))
        end
      end

      if not shownAny then
        table.insert(sections, ui_h.card("Usage & Plan Limits", { glyph = "chart-line" }, {
          ui_h.emptyState("robot", "No agent usage logs found yet", "Claude Code, Codex, OpenCode, Copilot CLI, and T3 Code appear here automatically."),
        }))
      end

      local fin = if type(usage.finished) == "table" then usage.finished else {}
      if #fin > 0 then
        local finRows = {}
        local count = 0
        for i = #fin, 1, -1 do
          count += 1
          if count > 5 then
            break
          end
          local f = fin[i]
          local subj = if f.project and f.project ~= "" then f.project elseif f.title and f.title ~= "" then f.title else "task"
          table.insert(finRows, ui.row({ key = "fin-" .. tostring(i), align = "center", gap = 8 }, {
            ui.glyph({
              name = if f.completed ~= false then "circle-check" else "alert-triangle",
              size = 13,
              color = if f.completed ~= false then finCol else "#F59E0B",
            }),
            ui.label({
              text = tostring(f.who or "Agent") .. " · " .. common.truncate(subj, 28),
              fontSize = 12,
              color = "on_surface",
              flexGrow = 1,
              maxLines = 1,
            }),
            ui.label({
              text = common.formatDuration(f.duration) .. " · " .. common.formatAgo(f["end"]),
              fontSize = 11,
              color = "on_surface_variant",
            }),
          }))
        end
        table.insert(sections, ui_h.card("Recent Completions", {
          key = "ag-recent-card",
          glyph = "clock",
        }, finRows))
      end
    end

    return ui.column({ gap = 10 }, sections)
  end

  return api
end

return M
