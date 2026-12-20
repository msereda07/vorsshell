--!nonstrict
-- One waiting agent: answer its question in place, or open its window when it
-- cannot be answered from here (terminal agents, approvals, several questions).

local common = require("./common.luau")
local ui_h = require("./ui_helpers.luau")

local M = {}

function M.create(onRedraw: () -> ())
  local answer: { [string]: any } = noctalia.state.get("agent_answer_state") or {}
  local drafts: { [string]: string } = {}

  noctalia.state.watch("agent_answer_state", function(v)
    if type(v) == "table" then
      answer = v
      onRedraw()
    end
  end)

  local api = {}

  function api.build(item: { [string]: any }, color: string): any
    local id = tostring(item.requestId or item.session or "")
    local title = tostring(item.title or "")
    local project = tostring(item.project or "")
    local q = if item.answerable == true and type(item.questions) == "table" then item.questions[1] else nil
    local status = if answer.requestId == id then answer.status else nil
    local locked = status == "sending" or status == "sent"

    local function send(text: string)
      text = noctalia.string.trim(text)
      if text == "" or locked then
        return
      end
      common.sendServiceCmd("agent_answer", { session = item.session, requestId = id, text = text })
    end

    local rows = {
      ui.row({ align = "center", gap = 6 }, {
        ui.glyph({ name = "help-circle", size = 13, color = color }),
        ui.label({
          text = tostring(item.who or "Agent") .. " · " .. (if title ~= "" then title else project),
          fontSize = 11,
          color = "on_surface_variant",
          flexGrow = 1,
          maxLines = 1,
        }),
      }),
    }

    if q == nil then
      local first = if type(item.questions) == "table" then item.questions[1] else nil
      local text = if first ~= nil and first.question ~= "" then first.question else "Waiting for you"
      table.insert(rows, ui.row({ align = "center", gap = 8 }, {
        ui.label({ text = text, fontSize = 13, fontWeight = "semibold", color = "on_surface", flexGrow = 1, maxLines = 2 }),
        ui.button({
          key = "q-open-" .. id,
          text = "Open window",
          glyph = "external-link",
          glyphSize = 12,
          variant = "secondary",
          controlSize = "sm",
          onClick = function()
            common.sendServiceCmd("agent_focus", { src = item.src, project = project })
          end,
        }),
      }))
    else
      table.insert(rows, ui.label({
        text = tostring(q.question),
        fontSize = 13,
        fontWeight = "semibold",
        color = "on_surface",
        maxLines = 8,
      }))

      for i, opt in ipairs(q.options or {}) do
        local desc = tostring(opt.description or "")
        local label = {
          ui.label({ text = tostring(opt.label), fontSize = 12, fontWeight = "medium", color = "on_surface", maxLines = 2 }),
        }
        if desc ~= "" then
          table.insert(label, ui.label({ text = desc, fontSize = 11, color = "on_surface_variant", maxLines = 3 }))
        end
        table.insert(rows, ui.column({
          key = "q-opt-" .. id .. "-" .. tostring(i),
          gap = 1,
          paddingH = 10,
          paddingV = 6,
          radius = ui_h.metrics().itemRadius,
          fill = "surface_container_highest/0.8",
          opacity = if locked then 0.5 else 1,
          onClick = function()
            send(tostring(opt.value))
          end,
        }, label))
      end

      table.insert(rows, ui.row({ align = "center", gap = 6 }, {
        ui.input({
          key = "q-input-" .. id,
          value = drafts[id] or "",
          placeholder = "Your own answer",
          flexGrow = 1,
          controlSize = "sm",
          enabled = not locked,
          onChange = function(v)
            drafts[id] = tostring(v)
          end,
          onSubmit = function(v)
            send(tostring(v))
          end,
        }),
        ui.button({
          key = "q-send-" .. id,
          glyph = "send",
          glyphSize = 13,
          variant = "primary",
          controlSize = "sm",
          tooltip = "Send answer",
          enabled = not locked,
          onClick = function()
            send(drafts[id] or "")
          end,
        }),
      }))

      if status ~= nil then
        table.insert(rows, ui.label({
          text = if status == "sending" then "Sending…" elseif status == "sent" then "Answer sent" else tostring(answer.error),
          fontSize = 11,
          color = if status == "error" then "error" else "on_surface_variant",
          maxLines = 2,
        }))
      end
    end

    return ui.column({
      key = "q-card-" .. id,
      gap = 6,
      paddingH = 10,
      paddingV = 9,
      radius = ui_h.metrics().itemRadius,
      fill = color .. "18",
      border = color .. "50",
      borderWidth = 1,
    }, rows)
  end

  return api
end

return M
