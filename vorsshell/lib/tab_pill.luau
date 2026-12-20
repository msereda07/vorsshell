--!nonstrict
-- Pill tab view: every center pill setting, grouped. Values are the same ones as
-- in the settings window; changes are written with `noctalia msg config-set`.

local common = require("./common.luau")
local ui_h = require("./ui_helpers.luau")

local M = {}

local function widgetOptions(key: string, ids: { string }): { any }
  local out = {}
  for _, id in ipairs(ids) do
    table.insert(out, { id = id, label = noctalia.tr("widget." .. key .. ".options." .. id) })
  end
  return out
end

-- Rows: t = bool | int | double | select | color | string. `widget` rows belong to the bar
-- widget and need their manifest default here. `when` hides a row while that bool is off.
local GROUPS = {
  {
    id = "general",
    label = "General",
    rows = {
      { key = "show_clock", t = "bool", widget = true, default = true },
      { key = "clock_format", t = "string", widget = true, default = "{:%H:%M:%S}", when = "show_clock" },
      { key = "idle_width", t = "int", widget = true, default = 112, min = 44, max = 260, step = 4 },
      { key = "active_width", t = "int", widget = true, default = 236, min = 140, max = 420, step = 8 },
      { key = "click_action", t = "select", widget = true, default = "auto", options = widgetOptions("click_action", { "auto", "hub", "control_center" }) },
      { key = "wave_intensity", t = "int", min = 30, max = 150, step = 5 },
      { key = "wave_speed", t = "double", min = 0.4, max = 2.5, step = 0.1 },
    },
  },
  {
    id = "agents",
    label = "Agents",
    tests = {
      { label = "Working", action = "demo_working", args = { count = 3 } },
      { label = "Question", action = "demo_input", args = { active = true } },
      { label = "Finished", action = "test_done" },
      { label = "Stop", action = "clear_previews" },
    },
    rows = {
      { key = "agents_enabled", t = "bool" },
      { key = "agent_display", t = "select", widget = true, default = "full", options = widgetOptions("agent_display", { "full", "number", "none" }) },
      { key = "show_project", t = "bool", widget = true, default = true },
      { key = "agent_popup_enabled", t = "bool" },
      { key = "menu_glow", t = "bool", when = "agent_popup_enabled" },
      { key = "panel_glow", t = "bool", unless = "agent_popup_enabled" },
      { key = "anim_working", t = "select", options = common.ANIM_OPTIONS },
      { key = "anim_needs_input", t = "select", options = common.ANIM_OPTIONS },
      { key = "anim_finish", t = "select", options = common.ANIM_OPTIONS },
      { key = "color_mode", t = "select", options = common.COLOR_MODE_OPTIONS },
      { key = "color_claude", t = "color" },
      { key = "color_codex", t = "color" },
      { key = "color_antigravity", t = "color" },
      { key = "color_opencode", t = "color" },
      { key = "color_copilot", t = "color" },
      { key = "color_default_agent", t = "color" },
      { key = "color_needs_input", t = "color" },
      { key = "color_finish", t = "color" },
      { key = "finish_min_seconds", t = "int", min = 0, max = 600, step = 5 },
      { key = "finish_display_seconds", t = "int", min = 3, max = 30, step = 1 },
      { key = "notify_on_finish", t = "bool" },
    },
  },
  {
    id = "notifications",
    label = "Notifications",
    tests = { { label = "Test notification", action = "test_notification" } },
    rows = {
      { key = "notif_pill_enabled", t = "bool" },
      { key = "notif_pill_show_text", t = "bool", when = "notif_pill_enabled" },
      { key = "notif_pill_seconds", t = "int", min = 3, max = 30, step = 1, when = "notif_pill_enabled" },
      { key = "anim_notification", t = "select", options = common.ANIM_OPTIONS, when = "notif_pill_enabled" },
      { key = "color_notification", t = "color", when = "notif_pill_enabled" },
      { key = "notif_ignore_apps", t = "string", when = "notif_pill_enabled" },
    },
  },
  {
    id = "connections",
    label = "Connections",
    tests = {
      { label = "Test connect", action = "test_connection", args = { up = true } },
      { label = "Test disconnect", action = "test_connection", args = { up = false } },
    },
    rows = {
      { key = "conn_pill_enabled", t = "bool" },
      { key = "conn_pill_network", t = "bool", when = "conn_pill_enabled" },
      { key = "conn_pill_bluetooth", t = "bool", when = "conn_pill_enabled" },
      { key = "conn_pill_seconds", t = "int", min = 3, max = 30, step = 1, when = "conn_pill_enabled" },
      { key = "anim_connection", t = "select", options = common.ANIM_OPTIONS, when = "conn_pill_enabled" },
      { key = "color_connection", t = "color", when = "conn_pill_enabled" },
    },
  },
  -- The lyrics branch adds its group here.
}

local ROWS: { [string]: any } = {}
for _, g in ipairs(GROUPS) do
  for _, r in ipairs(g.rows) do
    ROWS[r.key] = r
  end
end

-- Names of the bar widgets of this plugin, as used in `widget.<name>.<key>`.
local function pillWidgets(): { string }
  local out = {}
  local widgets = noctalia.getSetting("widget")
  if type(widgets) == "table" then
    for name, w in pairs(widgets) do
      if type(w) == "table" and w.type == common.PLUGIN_ID .. ":island" then
        table.insert(out, tostring(name))
      end
    end
  end
  return out
end

local function toToml(def: any, value: any): string
  if def.t == "bool" then
    return tostring(value == true)
  elseif def.t == "int" then
    return string.format("%d", value)
  elseif def.t == "double" then
    return string.format("%.2f", value)
  end
  return noctalia.json.encode(tostring(value)) or '""' -- a JSON string is a valid TOML string
end

function M.create(onRedraw: () -> ())
  local groupIdx = 1
  local previewing = false
  local drafts: { [string]: any } = {} -- shown until the saved value comes back

  local function get(key: string): any
    if drafts[key] ~= nil then
      return drafts[key]
    end
    local def = ROWS[key]
    if not def.widget then
      return noctalia.getConfig(key)
    end
    local name = pillWidgets()[1]
    local v = if name ~= nil then noctalia.getSetting("widget." .. name .. "." .. key) else nil
    return if v == nil then def.default else v
  end

  local function save(def: any, value: any)
    drafts[def.key] = value
    onRedraw()
    local paths = {}
    if def.widget then
      for _, name in ipairs(pillWidgets()) do
        table.insert(paths, string.format('widget."%s".%s', name, def.key))
      end
    else
      table.insert(paths, string.format('plugin_settings."%s".%s', common.PLUGIN_ID, def.key))
    end
    if #paths == 0 then
      drafts[def.key] = nil
      noctalia.notifyError("VorsShell", "The pill is not on the bar, so this setting has nowhere to go.")
      return
    end
    for _, path in ipairs(paths) do
      noctalia.runAsync({ "noctalia", "msg", "config-set", path, toToml(def, value) }, function(res)
        if res.exitCode ~= 0 then
          drafts[def.key] = nil
          onRedraw()
          noctalia.notifyError("VorsShell", "Could not save the setting. " .. noctalia.string.trim(tostring(res.stdout or "")))
        end
      end, 5000)
    end
  end

  local function control(def: any): any
    local value = get(def.key)
    if def.t == "bool" then
      return ui.toggle({
        key = "set-" .. def.key,
        checked = value == true,
        onChange = function(v)
          save(def, tostring(v) == "true")
        end,
      })
    elseif def.t == "int" or def.t == "double" then
      local num = tonumber(value) or def.min
      return ui.row({ align = "center", gap = 8 }, {
        ui.slider({
          key = "set-" .. def.key,
          width = 150,
          min = def.min,
          max = def.max,
          step = def.step,
          value = num,
          controlSize = "sm",
          onChange = function(v)
            local n = tonumber(v) or num
            drafts[def.key] = if def.t == "int" then math.floor(n + 0.5) else n
            onRedraw()
          end,
          onDragEnd = function()
            if drafts[def.key] ~= nil then
              save(def, drafts[def.key])
            end
          end,
        }),
        ui.label({
          text = if def.t == "int" then string.format("%d", num) else string.format("%.1f", num),
          width = 34,
          fontSize = 12,
          fontWeight = "medium",
          color = "on_surface",
        }),
      })
    elseif def.t == "select" then
      local labels, selected = {}, 0
      for i, opt in ipairs(def.options) do
        table.insert(labels, opt.label)
        if opt.id == value then
          selected = i - 1
        end
      end
      return ui.select({
        key = "set-" .. def.key,
        width = 190,
        options = labels,
        selectedIndex = selected,
        controlSize = "sm",
        onChange = function(idx)
          local opt = def.options[(tonumber(idx) or 0) + 1]
          if opt ~= nil then
            save(def, opt.id)
          end
        end,
      })
    elseif def.t == "color" then
      local hex = common.normalizeHex(value, "#888888")
      return ui.row({
        key = "set-" .. def.key,
        align = "center",
        gap = 8,
        onClick = function()
          noctalia.openColorPicker(hex, function(picked)
            if picked ~= nil then
              save(def, picked)
            end
          end)
        end,
      }, {
        ui.label({ text = hex, fontSize = 12, color = "on_surface_variant" }),
        ui.box({ width = 34, height = 20, radius = 10, fill = hex, border = "outline_variant", borderWidth = 1 }),
      })
    end
    return ui.input({
      key = "set-" .. def.key,
      width = 190,
      value = tostring(value or ""),
      placeholder = "Press Enter to save",
      controlSize = "sm",
      onSubmit = function(v)
        save(def, noctalia.string.trim(tostring(v)))
      end,
    })
  end

  local api = {}

  function api.onOpen()
    drafts = {}
  end

  function api.onClose()
    -- Animations started from the test buttons must not outlive the tab.
    if previewing then
      previewing = false
      common.sendServiceCmd("clear_previews")
    end
  end

  function api.onConfigChanged()
    drafts = {}
  end

  function api.subtitle(): string
    return "Animations, colors, clock & size"
  end

  function api.build()
    local tabs = {}
    for _, g in ipairs(GROUPS) do
      table.insert(tabs, { label = g.label, value = g.id })
    end
    local group = GROUPS[groupIdx]
    local nodes = {
      ui.segmented({
        key = "pill-groups",
        options = tabs,
        selectedIndex = groupIdx - 1,
        onChange = function(idx)
          groupIdx = common.clamp((tonumber(idx) or 0) + 1, 1, #GROUPS)
          onRedraw()
        end,
      }),
    }

    if group.tests ~= nil then
      local buttons = {}
      for i, test in ipairs(group.tests) do
        table.insert(buttons, ui.button({
          key = "pill-test-" .. group.id .. "-" .. tostring(i),
          text = test.label,
          variant = "secondary",
          controlSize = "sm",
          onClick = function()
            previewing = test.action ~= "clear_previews"
            common.sendServiceCmd(test.action, test.args)
          end,
        }))
      end
      table.insert(nodes, ui_h.card("Preview", { key = "pill-tests-" .. group.id, glyph = "player-play" }, {
        ui.row({ gap = 6 }, buttons),
      }))
    end

    local rows = {}
    for _, def in ipairs(group.rows) do
      local shown = (def.when == nil or get(def.when) == true) and (def.unless == nil or get(def.unless) ~= true)
      if shown then
        local scope = if def.widget then "widget." else "settings."
        -- The settings window prefixes these labels with the group; here the tab already says it.
        local label = string.gsub(noctalia.tr(scope .. def.key .. ".label"), "^%a+: ", "")
        table.insert(rows, ui.row({
          key = "row-" .. def.key,
          align = "center",
          gap = 10,
          height = 32,
          tooltip = noctalia.tr(scope .. def.key .. ".description"),
        }, {
          ui.label({
            text = string.upper(string.sub(label, 1, 1)) .. string.sub(label, 2),
            fontSize = 13,
            color = "on_surface",
            flexGrow = 1,
            maxLines = 1,
          }),
          control(def),
        }))
      end
    end
    table.insert(nodes, ui_h.card(group.label, { key = "pill-card-" .. group.id, glyph = "adjustments" }, rows))
    return ui.column({ gap = 10 }, nodes)
  end

  return api
end

return M
