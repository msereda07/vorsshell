--!nonstrict
-- Every VorsShell setting: defaults, limits, labels, the pill styles, and the store behind them.
--
-- The store is our own `settings.json`, not Noctalia's config: a config change makes the shell
-- reload the plugin, which closes the panel the setting was just changed in.
--
-- `look` settings belong to a pill style. Each style has its own preset values, and the user's
-- changes are kept per style, so switching styles never loses anything.

local common = require("./common.luau")

local S = {}

local STATE = "settings"

-- ── Pill events, text items, animations ──────────────────────────────────────

S.EVENTS = {
  { id = "idle", label = "Clock", glyph = "clock" },
  { id = "working", label = "Agent works", glyph = "sparkles" },
  { id = "waiting", label = "Agent waits", glyph = "hourglass" }, -- for its subagents or background work, not for the user
  { id = "input", label = "Agent asks", glyph = "help-circle" },
  { id = "finish", label = "Agent is done", glyph = "circle-check" },
  { id = "notification", label = "Message", glyph = "bell" },
  { id = "connection", label = "Device connects", glyph = "plug-connected" },
  { id = "capture", label = "Mic, camera, screen", glyph = "microphone" },
}

-- What can be in use, the most important first. Each has a switch (`capture_<id>`), a color, and a
-- mark in the pill for as long as it is in use: how it looks (`mark_<id>`) and where (`side_<id>`).
S.CAPTURES = {
  { id = "screen", label = "Recording", glyph = "player-record-filled", color = "#FF453A", mark = "time", setting = "Screen recording and sharing" },
  { id = "camera", label = "Camera", glyph = "video", color = "#30D158", mark = "icon", setting = "Camera" },
  { id = "mic", label = "Microphone", glyph = "microphone", color = "#FF9F0A", mark = "icon", setting = "Microphone" },
}
S.CAPTURE = {}
for _, c in ipairs(S.CAPTURES) do
  S.CAPTURE[c.id] = c
end

-- What a text is made of. A click on a part opens `tab` of VorsShell or `cc` of Control Center; a part
-- without either does what a click on the rest of the pill does.
S.ITEMS = {
  clock = { label = "Clock", glyph = "clock", cc = "calendar" },
  date = { label = "Date", glyph = "calendar", cc = "calendar" },
  logo = { label = "Logo", glyph = "sparkles" },
  gaming = { label = "Gaming", glyph = "device-gamepad-2", tab = "gaming" },
  icons = { label = "Agent icons", glyph = "robot" },
  dots = { label = "Dots", glyph = "dots" },
  count = { label = "Count", glyph = "number" },
  names = { label = "Agents", glyph = "user" },
  threads = { label = "Threads", glyph = "message-circle" },
  project = { label = "Project", glyph = "folder" },
  status = { label = "Status", glyph = "activity" },
  elapsed = { label = "Time spent", glyph = "hourglass" },
  icon = { label = "Icon", glyph = "circle-dot" },
  message = { label = "Text", glyph = "message" },
  app = { label = "App", glyph = "apps" },
  sender = { label = "Sender", glyph = "user" },
  state = { label = "On / off", glyph = "plug-connected" },
  fulltext = { label = "Two lines", glyph = "article" },
  cpu = { label = "CPU heat", glyph = "temperature", tab = "system" },
  load = { label = "CPU load", glyph = "cpu", tab = "system" },
  ram = { label = "Memory", glyph = "stack-2", tab = "system" },
  cost = { label = "Cost today", glyph = "coin", tab = "agents" },
  tokens = { label = "Tokens today", glyph = "coins", tab = "agents" },
  limit = { label = "Plan limit", glyph = "gauge", tab = "agents" },
  gpu = { label = "GPU heat", glyph = "flame", tab = "system" },
  down = { label = "Download", glyph = "arrow-down", cc = "network" },
  up = { label = "Upload", glyph = "arrow-up", cc = "network" },
  disk = { label = "Free disk", glyph = "database", tab = "system" },
  uptime = { label = "Uptime", glyph = "clock-up", tab = "system" },
  longdate = { label = "Full date", glyph = "calendar-month", cc = "calendar" },
  week = { label = "Week", glyph = "calendar-week", cc = "calendar" },
  agenda = { label = "Next event", glyph = "calendar-event", cc = "calendar" },
  music = { label = "Music", glyph = "music", cc = "media" },
  lastrun = { label = "Last agent", glyph = "history", tab = "agents" },
}

local AGENT_ITEMS = { "icons", "dots", "count", "names", "threads", "project", "status", "elapsed", "clock", "date" }
S.EVENT_ITEMS = {
  idle = { "clock", "date", "logo", "gaming" },
  working = AGENT_ITEMS,
  waiting = AGENT_ITEMS,
  input = { "icon", table.unpack(AGENT_ITEMS) },
  finish = { "icon", "message", "icons", "names", "threads", "project", "elapsed", "clock", "date" },
  notification = { "icon", "message", "app", "sender", "clock", "date" },
  connection = { "icon", "message", "state", "status", "clock", "date" },
  capture = { "icon", "message", "app", "elapsed", "clock", "date" },
}
table.insert(S.EVENT_ITEMS.notification, 3, "fulltext")
for _, items in pairs(S.EVENT_ITEMS) do
  for _, stat in ipairs({ "cpu", "gpu", "load", "ram", "disk", "down", "up", "uptime", "longdate", "week", "agenda", "music", "cost", "tokens", "limit", "lastrun" }) do
    if table.find(items, stat) == nil then -- working and input share one list
      table.insert(items, stat)
    end
  end
end

S.LANES = { "left", "center", "right" }

local function lanes(left: { string }, center: { string }, right: { string }): { [string]: { string } }
  return { left = left, center = center, right = right }
end

-- A layout with `full` instead of a `value` opens the whole message out of the pill; the parts stay
-- as they are, for when another panel is in the way.
S.LAYOUTS = {
  idle = {
    { label = "Clock", value = lanes({}, { "gaming", "clock" }, {}) },
    { label = "Clock and date", value = lanes({}, { "gaming", "date", "clock" }, {}) },
    { label = "Logo", value = lanes({}, { "logo" }, {}) },
    { label = "Empty", value = lanes({}, {}, {}) },
  },
  working = {
    { label = "Clock in the center", value = lanes({ "icons" }, { "clock" }, { "count" }) },
    { label = "Clock on the right", value = lanes({ "icons" }, {}, { "clock" }) },
    { label = "Dots and clock", value = lanes({ "dots" }, { "clock" }, {}) },
    { label = "Names, no clock", value = lanes({ "icons" }, { "names" }, {}) },
    { label = "Thread names", value = lanes({ "dots" }, { "threads" }, {}) },
    { label = "Status, no clock", value = lanes({ "dots" }, { "status" }, {}) },
    { label = "Count and clock", value = lanes({}, { "dots", "count", "clock" }, {}) },
    { label = "Only the clock", value = lanes({}, { "clock" }, {}) },
    { label = "Only the light", value = lanes({}, {}, {}) },
  },
  waiting = {
    { label = "Status and clock", value = lanes({ "icons" }, { "status" }, { "clock" }) },
    { label = "Status and wait time", value = lanes({ "icons" }, { "status" }, { "elapsed" }) },
    { label = "Clock and wait time", value = lanes({ "icons" }, { "clock" }, { "elapsed" }) },
    { label = "Thread and wait time", value = lanes({ "icons" }, { "threads" }, { "elapsed" }) },
    { label = "Status, no clock", value = lanes({ "icons" }, { "status" }, {}) },
    { label = "Only the clock", value = lanes({}, { "clock" }, {}) },
    { label = "Only the light", value = lanes({}, {}, {}) },
  },
  input = {
    { label = "Status, no clock", value = lanes({ "icon" }, { "status" }, {}) },
    { label = "Status and wait time", value = lanes({ "icon" }, { "status" }, { "elapsed" }) },
    { label = "Status and clock", value = lanes({ "icon" }, { "status" }, { "clock" }) },
    { label = "Icon and clock", value = lanes({ "icon" }, { "clock" }, {}) },
    { label = "Names, no clock", value = lanes({ "icons" }, { "names" }, {}) },
    { label = "Thread names", value = lanes({ "icon" }, { "threads" }, {}) },
    { label = "Only the clock", value = lanes({}, { "clock" }, {}) },
    { label = "Only the light", value = lanes({}, {}, {}) },
  },
  finish = {
    { label = "Message", value = lanes({}, { "icon", "message" }, {}) },
    { label = "Message and clock", value = lanes({ "icon" }, { "message" }, { "clock" }) },
    { label = "Thread name", value = lanes({ "icon" }, { "threads" }, {}) },
    { label = "Project", value = lanes({ "icon" }, { "project" }, {}) },
    { label = "Icon and clock", value = lanes({ "icon" }, { "clock" }, {}) },
  },
  notification = {
    { label = "Just the app", value = lanes({}, { "icon", "app" }, {}) },
    { label = "App and sender", value = lanes({}, { "icon", "app", "sender" }, {}) },
    { label = "Compact", value = lanes({}, { "icon", "message" }, {}) },
    { label = "Expanded", full = true },
    { label = "Compact and clock", value = lanes({ "icon" }, { "message" }, { "clock" }) },
    { label = "Icon and clock", value = lanes({ "icon" }, { "clock" }, {}) },
  },
  connection = {
    { label = "Name", value = lanes({ "icon", "message" }, {}, { "state" }) },
    { label = "Icons", value = lanes({ "icon" }, {}, { "state" }) },
    { label = "Icons and clock", value = lanes({ "icon" }, { "clock" }, { "state" }) },
  },
  capture = {
    { label = "What and which app", value = lanes({ "icon", "message" }, {}, { "app" }) },
    { label = "Only what", value = lanes({}, { "icon", "message" }, {}) },
    { label = "What and clock", value = lanes({ "icon" }, { "message" }, { "clock" }) },
    { label = "Icons and clock", value = lanes({ "icon" }, { "clock" }, {}) },
  },
}

-- What the pill shows while the pointer is on it. The first one is the default.
S.HOVER_LAYOUTS = {
  idle = {
    { label = "Heat, date, cost", value = lanes({ "cpu" }, { "date" }, { "cost" }) },
    { label = "Full date", value = lanes({}, { "longdate" }, { "week" }) },
    { label = "Date and clock", value = lanes({}, { "date", "clock" }, {}) },
    { label = "Next event", value = lanes({}, { "agenda" }, { "clock" }) },
    { label = "Music", value = lanes({}, { "music" }, { "clock" }) },
    { label = "Computer", value = lanes({ "cpu" }, { "load" }, { "ram" }) },
    { label = "CPU and GPU heat", value = lanes({ "cpu" }, { "clock" }, { "gpu" }) },
    { label = "Network", value = lanes({ "down" }, { "clock" }, { "up" }) },
    { label = "Disk and uptime", value = lanes({ "disk" }, { "clock" }, { "uptime" }) },
    { label = "Agent usage", value = lanes({ "limit" }, { "cost" }, { "tokens" }) },
    { label = "Last agent", value = lanes({}, { "lastrun" }, { "cost" }) },
    { label = "Nothing", value = lanes({}, {}, {}) },
  },
  working = {
    { label = "Names, time, cost", value = lanes({ "icons" }, { "names", "elapsed" }, { "cost" }) },
    { label = "Thread and time", value = lanes({ "icons" }, { "threads" }, { "elapsed" }) },
    { label = "Agent usage", value = lanes({ "limit" }, { "cost" }, { "tokens" }) },
    { label = "Nothing", value = lanes({}, {}, {}) },
  },
  waiting = {
    { label = "Who and how long", value = lanes({ "icons" }, { "names", "project" }, { "elapsed" }) },
    { label = "Thread and time", value = lanes({ "icons" }, { "threads" }, { "elapsed" }) },
    { label = "Agent usage", value = lanes({ "limit" }, { "cost" }, { "tokens" }) },
    { label = "Nothing", value = lanes({}, {}, {}) },
  },
  input = {
    { label = "Who and how long", value = lanes({ "icons" }, { "names", "project" }, { "elapsed" }) },
    { label = "Thread and time", value = lanes({ "icons" }, { "threads" }, { "elapsed" }) },
    { label = "Nothing", value = lanes({}, {}, {}) },
  },
  finish = {
    { label = "Thread and time", value = lanes({ "icon" }, { "threads" }, { "elapsed" }) },
    { label = "Who and where", value = lanes({ "icons" }, { "names", "project" }, { "elapsed" }) },
    { label = "Nothing", value = lanes({}, {}, {}) },
  },
  notification = {
    { label = "App and two lines", value = lanes({}, { "icon", "app", "fulltext" }, {}) },
    { label = "Two lines", value = lanes({}, { "icon", "fulltext" }, {}) },
    { label = "Nothing", value = lanes({}, {}, {}) },
  },
  connection = {
    { label = "Name and state", value = lanes({ "icon" }, { "message", "status" }, {}) },
    { label = "Nothing", value = lanes({}, {}, {}) },
  },
  capture = {
    { label = "What, app, time", value = lanes({ "icon" }, { "message", "app" }, { "elapsed" }) },
    { label = "App and time", value = lanes({ "icon" }, { "app" }, { "elapsed" }) },
    { label = "Nothing", value = lanes({}, {}, {}) },
  },
}

-- ── Styles ───────────────────────────────────────────────────────────────────

-- `anims`: what the style's pickers offer. `static_outline` and `none` fit every style.
S.STYLES = {
  {
    id = "google",
    label = "Google",
    glyph = "brand-google",
    hint = "Colored waves and glow around the pill",
    anims = { "wave_around", "player_wave", "wiggly_outline", "ocean_wave", "gemini_glow" },
    set = {
      color_source = "google",
      color_mode = "smooth_gradient",
      anim_working = "wave_around",
      anim_input = "gemini_glow",
      anim_finish = "ocean_wave",
      anim_notification = "player_wave",
      anim_connection = "wiggly_outline",
      anim_capture = "wiggly_outline",
      color_input = "#FBBC05",
      color_finish = "#34A853",
      color_notification = "#4285F4",
      color_connection = "#4285F4",
      color_screen = "#EA4335",
      color_camera = "#34A853",
      color_mic = "#FBBC05",
    },
  },
  {
    id = "google_old",
    label = "Google old",
    glyph = "wave-sine",
    hint = "Assistant lines, dots and bars under the text",
    anims = { "wavy_line", "wavy_line_voice", "wavy_line_pulse", "wavy_line_stretch", "wavy_line_outline", "wavy_line_static", "bouncing_dots", "voice_bars" },
    set = {
      color_source = "google",
      color_mode = "gradient",
      anim_working = "wavy_line",
      anim_input = "bouncing_dots",
      anim_finish = "wavy_line_stretch",
      anim_notification = "wavy_line_pulse",
      anim_connection = "voice_bars",
      anim_capture = "voice_bars",
      color_input = "#FBBC05",
      color_finish = "#34A853",
      color_notification = "#4285F4",
      color_connection = "#4285F4",
      color_screen = "#EA4335",
      color_camera = "#34A853",
      color_mic = "#FBBC05",
      text_working = lanes({ "icons" }, { "names" }, {}),
      seconds_working = 6,
    },
  },
  {
    id = "apple",
    label = "Apple",
    glyph = "brand-apple",
    hint = "Siri glow and Dynamic Island text",
    anims = { "siri_glow", "siri_wave", "pulse", "orbit_comet", "aurora_sweep", "stretch" },
    set = {
      color_source = "siri",
      color_mode = "smooth_gradient",
      anim_working = "siri_glow",
      anim_input = "siri_wave",
      anim_finish = "pulse",
      anim_notification = "stretch",
      anim_connection = "stretch",
      anim_capture = "pulse",
      color_connection = "#64D2FF",
      text_working = lanes({ "icons" }, {}, { "clock" }),
    },
  },
  {
    id = "minimal",
    label = "Minimal",
    glyph = "capsule-horizontal",
    hint = "Just the pill. Messages open sideways and down",
    anims = { "pulse", "orbit_comet" },
    set = {
      color_source = "agents",
      color_mode = "splits",
      anim_working = "static_outline",
      anim_input = "pulse",
      anim_finish = "static_outline",
      anim_notification = "none",
      anim_connection = "none",
      anim_capture = "static_outline",
      strength_working = 70,
      strength_input = 70,
      strength_finish = 70,
      strength_capture = 70,
      text_working = lanes({ "dots" }, { "clock" }, {}),
      text_input = lanes({ "icon" }, { "clock" }, {}),
      text_finish = lanes({ "icon" }, { "project" }, {}),
      text_connection = lanes({ "icon" }, { "clock" }, { "state" }),
      text_capture = lanes({ "icon" }, { "clock" }, {}),
      full_message = true,
    },
  },
  {
    id = "custom",
    label = "Custom",
    glyph = "adjustments",
    hint = "Every animation, your own mix",
    set = {},
  },
}
S.STYLE = {}
for _, st in ipairs(S.STYLES) do
  S.STYLE[st.id] = st
end

-- Light colors when they come from the style instead of the agents.
S.PALETTES = {
  google = { "#4285F4", "#EA4335", "#FBBC05", "#34A853" },
  gemini = { "#4285F4", "#9B72CB", "#D96570" },
  siri = { "#0A84FF", "#64D2FF", "#BF5AF2", "#FF375F", "#FF9F0A" },
}

-- ── Setting definitions ──────────────────────────────────────────────────────

-- t = bool | int | double | select | color | string | map | lanes. `when`: only shown while that
-- bool setting is on. `like`: until it is set itself, it has the value of that other setting.
local DEFS: { [string]: any } = {}
S.DEFS = DEFS

local function def(d: { [string]: any }): { [string]: any }
  DEFS[d.key] = d
  return d
end

local function opts(list: { { string } }): { any }
  local out = {}
  for _, o in ipairs(list) do
    table.insert(out, { id = o[1], label = o[2] })
  end
  return out
end

local STYLE_OPTIONS = {}
for _, st in ipairs(S.STYLES) do
  table.insert(STYLE_OPTIONS, { id = st.id, label = st.label })
end
def({ key = "style", t = "select", default = "google", options = STYLE_OPTIONS })

def({ key = "color_source", t = "select", look = true, default = "agents", label = "Light colors", hint = "The agents' own colors, or one set of colors for everything",
  options = opts({ { "agents", "From the agents" }, { "google", "Google" }, { "gemini", "Gemini" }, { "siri", "Siri" } }) })
def({ key = "color_mode", t = "select", look = true, default = "smooth_gradient", label = "Color blend", hint = "How several colors share the outline", options = common.COLOR_MODE_OPTIONS })
-- "Expanded" in the layouts of a message that arrives. On hover `hover_size` decides.
def({ key = "full_message", t = "bool", look = true, default = false })

local EVENT = {}
for _, e in ipairs(S.EVENTS) do
  EVENT[e.id] = e
end
S.EVENT = EVENT

local EVENT_DEFAULTS = {
  idle = { text = lanes({}, { "gaming", "clock" }, {}) },
  working = { text = lanes({ "icons" }, { "clock" }, { "count" }), anim = "wave_around", seconds = 0 },
  waiting = { text = lanes({ "icons" }, { "status" }, { "clock" }), anim = "static_outline", seconds = 0, like = "working" },
  input = { text = lanes({ "icon" }, { "status" }, {}), anim = "pulse", seconds = 0, color = "#FF9F0A" },
  finish = { text = lanes({}, { "icon", "message" }, {}), anim = "pulse", seconds = 9, color = "#30D158" },
  notification = { text = lanes({}, { "icon", "message" }, {}), anim = "stretch", seconds = 6, color = "#0A84FF" },
  connection = { text = lanes({ "icon", "message" }, {}, { "state" }), anim = "pulse", seconds = 4, color = "#06B6D4" },
  capture = { text = lanes({ "icon", "message" }, {}, { "app" }), anim = "pulse", seconds = 5 }, -- its colors are below
}
for id, d in pairs(EVENT_DEFAULTS) do
  def({ key = "text_" .. id, t = "lanes", look = true, default = d.text, event = id })
  def({ key = "hover_" .. id, t = "lanes", look = true, default = S.HOVER_LAYOUTS[id][1].value, event = id })
  if d.anim ~= nil then
    local lasting = id == "working" or id == "waiting" or id == "input"
    local function like(key: string): string?
      return if d.like ~= nil then key .. "_" .. d.like else nil
    end
    def({ key = "anim_" .. id, t = "select", look = true, default = d.anim, label = "Animation", options = common.ANIM_OPTIONS })
    def({ key = "seconds_" .. id, t = "int", look = true, default = d.seconds, like = like("seconds"), min = 0, max = 60, step = 1, unit = "s", label = EVENT[id].label,
      zero = if lasting then "While active" else "Until you click",
      hint = if lasting then "After that the clock is back and only the light goes on" else nil })
    def({ key = "speed_" .. id, t = "double", look = true, default = 1, like = like("speed"), min = 0.4, max = 2.5, step = 0.1, unit = "×", label = "Speed", hint = "Animation speed" })
    def({ key = "strength_" .. id, t = "int", look = true, default = 100, like = like("strength"), min = 30, max = 150, step = 5, unit = "%", label = "Light strength", hint = "How bright the light is" })
  end
  if d.color ~= nil then
    def({ key = "color_" .. id, t = "color", look = true, default = d.color, label = "Color", hint = "Light and icon color" })
  end
end
for _, c in ipairs(S.CAPTURES) do
  def({ key = "color_" .. c.id, t = "color", look = true, default = c.color, label = c.setting, hint = "Light and icon color" })
  def({ key = "capture_" .. c.id, t = "bool", default = true, label = c.setting })
  def({ key = "mark_" .. c.id, t = "select", look = true, default = c.mark, options = opts({ { "dot", "Dot" }, { "icon", "Icon" }, { "time", "Icon and time" }, { "name", "Icon and name" }, { "app", "Icon and app" }, { "none", "No mark" } }) })
  def({ key = "side_" .. c.id, t = "select", look = true, default = "right", options = opts({ { "left", "Left" }, { "right", "Right" } }) })
end

def({ key = "open_as", t = "select", default = "tab", label = "Open as", options = {
  { id = "tab", label = "Control Center", glyph = "layout-sidebar" },
  { id = "pill", label = "From the pill", glyph = "capsule-horizontal" },
  { id = "float", label = "Floating", glyph = "app-window" },
} })
def({ key = "idle_width", t = "int", default = 112, min = 44, max = 260, step = 4, unit = "px", label = "Smallest pill", hint = "Width of the pill while idle" })
def({ key = "max_width", t = "int", default = 360, min = 160, max = 600, step = 10, unit = "px", label = "Widest pill", hint = "Longer text is cut off here" })
def({ key = "clock_format", t = "string", default = "{:%H:%M:%S}", label = "Clock format", hint = "For example {:%H:%M} or {:%I:%M %p}. Empty follows the shell." })
def({ key = "date_format", t = "string", default = "{:%a %d}", label = "Date format", hint = "For example {:%a %d} or {:%d.%m}" })
def({ key = "panel_glow", t = "bool", default = true, label = "Light around the panel", hint = "The pill's light continues around the open panel" })

def({ key = "hover", t = "bool", default = true })
-- The two ways to grow. Only a message has more to show than one line, so only it opens in full.
def({ key = "hover_size", t = "select", default = "full", label = "Expansion", options = {
  { id = "fit", label = "Stays inside", hint = "It keeps its size and shows what fits" },
  { id = "expand", label = "Sideways", hint = "It gets wider" },
  { id = "full", label = "Full", hint = "It gets wider, and a message opens completely, also downwards" },
} })
-- The events whose agents can spread as dots, and the setting that says how.
S.DOTS = { working = "hover_dots", waiting = "hover_dots_waiting" }
local DOT_OPTIONS = opts({ { "time", "Dots with times" }, { "name", "Dots with agents" }, { "project", "Dots with projects" }, { "project_time", "Dots, project and time" }, { "off", "Text, no dots" } })
def({ key = "hover_dots", t = "select", default = "time", options = DOT_OPTIONS })
def({ key = "hover_dots_waiting", t = "select", default = "time", like = "hover_dots", options = DOT_OPTIONS })
def({ key = "transition", t = "select", default = "updown", label = "Transition", hint = "How one text makes room for the next", options = opts({ { "updown", "Up and down" }, { "slide", "Slide sideways" }, { "sides", "Apart to the sides" }, { "vanish", "Vanish" } }) })
def({ key = "transition_ms", t = "int", default = 320, min = 120, max = 900, step = 20, unit = "ms", label = "Transition time" })

def({ key = "min_seconds", t = "int", default = 3, min = 1, max = 15, step = 1, unit = "s", label = "When several arrive", hint = "Each one stays at least this long before the next one takes its place" })

-- Chosen in the Docker tab itself.
def({ key = "docker_view", t = "select", default = "grouped", options = opts({ { "grouped", "Grouped" }, { "list", "List" } }) })
def({ key = "docker_sort", t = "select", default = "status", options = opts({ { "status", "Running first" }, { "name", "Name" }, { "newest", "Newest" }, { "port", "Port" }, { "image", "Image" } }) })

-- Switches that turn an event off altogether: "Off" in its list of texts.
S.EVENT_SWITCH = { notification = "notif_pill_enabled", connection = "conn_pill_enabled", capture = "capture_pill_enabled" }
for _, key in pairs(S.EVENT_SWITCH) do
  def({ key = key, t = "bool", default = true })
end

-- The Behavior card of the Pill page: groups of rows.
S.BEHAVIOR = {
  { title = "Movement", rows = { DEFS.transition, DEFS.transition_ms } },
  { title = "How long the text stays", rows = { DEFS.seconds_working, DEFS.seconds_waiting, DEFS.seconds_input, DEFS.seconds_finish, DEFS.seconds_notification, DEFS.seconds_connection, DEFS.seconds_capture, DEFS.min_seconds } },
  { title = "Size and clock", rows = { DEFS.idle_width, DEFS.max_width, DEFS.clock_format, DEFS.date_format, DEFS.panel_glow } },
  { title = "Player", rows = {
    def({ key = "player", t = "bool", default = true, label = "Show what plays", hint = "A pill left of this one with the title and the artist, a card with the controls when you point at it" }),
    def({ key = "player_lyrics", t = "bool", default = true, label = "Synced lyrics", hint = "The line that is sung, in a pill on the right. Artist and title go to lrclib.net to find them", when = "player" }),
  } },
  { title = "What it reacts to", rows = {
    def({ key = "finish_min_seconds", t = "int", default = 15, min = 0, max = 600, step = 5, unit = "s", label = "Shortest run to report", hint = "Agents that finish sooner do so silently" }),
    def({ key = "notify_on_finish", t = "bool", default = false, label = "Notify when an agent is done", hint = "Also send a normal desktop notification" }),
    def({ key = "notif_ignore_apps", t = "string", default = "", label = "Ignore messages from", hint = "App names, separated by commas" }),
    def({ key = "conn_pill_network", t = "bool", default = true, label = "Wi-Fi, Ethernet and VPN" }),
    def({ key = "conn_pill_bluetooth", t = "bool", default = true, label = "Bluetooth devices" }),
    DEFS.capture_mic,
    DEFS.capture_camera,
    DEFS.capture_screen,
    def({ key = "capture_ignore_apps", t = "string", default = "", label = "Ignore use by", hint = "Apps whose microphone, camera or screen use is not shown, separated by commas" }),
  } },
}

local FAN_OPTIONS = { { "auto", "Auto (BIOS)" }, { "silent", "Silent" }, { "balanced", "Balanced" }, { "performance", "Performance" }, { "full", "Full speed" } }

-- The plain pages: cards of rows.
S.PAGES = {
  agents = {
    { title = "Agents", glyph = "robot", rows = {
      def({ key = "agents_enabled", t = "bool", default = true, label = "Watch agents", hint = "Show running, waiting and finished AI agents, usage and plan limits" }),
      def({ key = "track_t3code", t = "bool", default = true, label = "Include T3 Code", hint = "Also read runs and questions from T3 Code", when = "agents_enabled" }),
      def({ key = "agent_popup_enabled", t = "bool", default = false, label = "Small popup on click", hint = "While an agent is active, a click opens a small list instead of the panel" }),
      def({ key = "menu_glow", t = "bool", default = true, label = "Light around the popup", hint = "The pill's light continues around the popup", when = "agent_popup_enabled" }),
    } },
    { title = "Agent colors", glyph = "palette", rows = {
      def({ key = "color_claude", t = "color", default = "#D97757", label = "Claude Code" }),
      def({ key = "color_codex", t = "color", default = "#10A37F", label = "Codex" }),
      def({ key = "color_antigravity", t = "color", default = "#4285F4", label = "Antigravity and Gemini" }),
      def({ key = "color_opencode", t = "color", default = "#06B6D4", label = "OpenCode" }),
      def({ key = "color_copilot", t = "color", default = "#A855F7", label = "Copilot" }),
      def({ key = "color_default_agent", t = "color", default = "#0A84FF", label = "Other agents" }),
    } },
    { title = "Checks and folders", glyph = "refresh", rows = {
      def({ key = "fast_poll_ms", t = "int", default = 2000, min = 1000, max = 15000, step = 500, unit = "ms", label = "Check agents every", hint = "How often to look for running, waiting and finished agents" }),
      def({ key = "usage_poll_minutes", t = "int", default = 5, min = 1, max = 60, step = 1, unit = "min", label = "Check usage every", hint = "How often to count tokens, cost and plan limits" }),
      def({ key = "extra_claude_homes", t = "string", default = "", label = "Extra Claude folders", hint = "Claude config folders to scan, separated by commas" }),
      def({ key = "extra_codex_homes", t = "string", default = "", label = "Extra Codex folders", hint = "CODEX_HOME folders to scan, separated by commas" }),
    } },
  },
  hardware = {
    { title = "Fans", glyph = "propeller", rows = {
      def({ key = "fan_control_enabled", t = "bool", default = true, label = "Fan control", hint = "Control the fans, and give them back to the BIOS on exit" }),
      def({ key = "fan_profile", t = "select", default = "auto", label = "Profile at start", options = opts(FAN_OPTIONS), when = "fan_control_enabled" }),
      def({ key = "gpu_fans", t = "select", default = "gaming", label = "GPU fans follow the profile", hint = "NVIDIA only. Asks for your password, so Noctalia's Polkit Agent must be on.", when = "fan_control_enabled", options = opts({ { "off", "Never" }, { "gaming", "In Gaming Mode" }, { "always", "Always" } }) }),
      def({ key = "fan_crit_cpu", t = "int", default = 85, min = 65, max = 100, step = 1, unit = "°C", label = "CPU emergency limit", hint = "All fans go to 100% at this CPU temperature", when = "fan_control_enabled" }),
      def({ key = "fan_crit_gpu", t = "int", default = 90, min = 70, max = 105, step = 1, unit = "°C", label = "GPU emergency limit", hint = "All fans go to 100% at this GPU temperature", when = "fan_control_enabled" }),
      def({ key = "fan_pkexec_fallback", t = "bool", default = true, label = "Ask for the password", hint = "When the fans need administrator rights", when = "fan_control_enabled" }),
    } },
    { title = "Graphics and monitors", glyph = "device-desktop", rows = {
      def({ key = "gpu_control_enabled", t = "bool", default = true, label = "GPU tuning and lighting", hint = "NVIDIA tuning and OpenRGB" }),
      def({ key = "ddc_control_enabled", t = "bool", default = true, label = "Monitor controls", hint = "Brightness, contrast and input of external monitors (DDC/CI)" }),
    } },
    { title = "Bluetooth", glyph = "bluetooth", rows = {
      def({ key = "bluetooth_sleep_off", t = "bool", default = false, label = "Bluetooth off during sleep", hint = "Turned on again on wake-up" }),
    } },
  },
  gaming = {
    { title = "While Gaming Mode is on", glyph = "device-gamepad-2", rows = {
      def({ key = "gaming_fan_profile", t = "select", default = "performance", label = "Cooling", hint = "Case, CPU and GPU fans", options = opts({ { "unchanged", "Leave as is" }, FAN_OPTIONS[3], FAN_OPTIONS[4], FAN_OPTIONS[5] }) }),
      def({ key = "gaming_docker", t = "select", default = "containers", label = "Docker", hint = "Stopping the service needs the password", options = opts({ { "off", "Keep running" }, { "containers", "Stop containers" }, { "service", "Stop the service" } }) }),
      def({ key = "gaming_cpu_governor", t = "select", default = "unchanged", label = "CPU governor", options = opts({ { "unchanged", "Leave as is" }, { "performance", "Performance" } }) }),
      def({ key = "gaming_power_profile", t = "select", default = "unchanged", label = "Power profile", options = opts({ { "unchanged", "Leave as is" }, { "performance", "Performance" }, { "balanced", "Balanced" } }) }),
      def({ key = "gaming_stop_animations", t = "bool", default = true, label = "Stop animations", hint = "Umbriel and Noctalia animations" }),
      def({ key = "gaming_disable_blur", t = "bool", default = true, label = "Turn off blur and shadows" }),
      def({ key = "gaming_dnd", t = "bool", default = true, label = "Do Not Disturb" }),
      def({ key = "gaming_keep_awake", t = "bool", default = true, label = "Keep awake" }),
      def({ key = "gaming_hide_widgets", t = "bool", default = false, label = "Hide desktop widgets" }),
      def({ key = "gaming_gpu_rgb_off", t = "bool", default = false, label = "GPU lighting off" }),
    } },
    { title = "Services, apps and commands", glyph = "terminal-2", rows = {
      def({ key = "gaming_stop_services", t = "string", default = "", label = "Stop services", hint = "systemd units, separated by commas. Prefix user: or system: if needed. Restarted afterwards." }),
      def({ key = "gaming_close_apps", t = "string", default = "", label = "Close apps", hint = "App ids, separated by commas. Not restarted afterwards." }),
      def({ key = "gaming_on_enable_cmd", t = "string", default = "", label = "Command at start" }),
      def({ key = "gaming_on_disable_cmd", t = "string", default = "", label = "Command at end" }),
    } },
  },
}

-- ── Store ────────────────────────────────────────────────────────────────────

local cache: { [string]: any }? = nil
local listeners: { () -> () } = {}

local function path(): string
  return (noctalia.pluginDataDir() or "/tmp/vorsshell") .. "/settings.json"
end

local function save()
  local encoded = noctalia.json.encode(cache, true)
  if encoded == nil then
    return
  end
  local tmp = path() .. ".tmp"
  if not (noctalia.writeFile(tmp, encoded) and noctalia.renameFile(tmp, path())) then
    noctalia.notifyError("VorsShell", "Could not save the settings.")
  end
end

-- Old name -> new name, for settings from before this file existed.
local MOVED = {
  color_mode = { "color_mode" },
  anim_working = { "anim_working" },
  anim_needs_input = { "anim_input" },
  anim_finish = { "anim_finish" },
  anim_notification = { "anim_notification" },
  anim_connection = { "anim_connection" },
  color_needs_input = { "color_input" },
  color_finish = { "color_finish" },
  color_notification = { "color_notification" },
  color_connection = { "color_connection" },
  finish_display_seconds = { "seconds_finish" },
  notif_pill_seconds = { "seconds_notification" },
  conn_pill_seconds = { "seconds_connection" },
  wave_speed = { "speed_working", "speed_input", "speed_finish", "speed_notification", "speed_connection" },
  wave_intensity = { "strength_working", "strength_input", "strength_finish", "strength_notification", "strength_connection" },
}

-- First start: take over what was set in Noctalia's settings, as the Custom style.
local function import(): { [string]: any }
  local old = {}
  local plugin = noctalia.getSetting("plugin_settings." .. common.PLUGIN_ID)
  local widgets = noctalia.getSetting("widget")
  for k, v in pairs(if type(plugin) == "table" then plugin else {}) do
    old[k] = v
  end
  for _, w in pairs(if type(widgets) == "table" then widgets else {}) do
    if type(w) == "table" and w.type == common.PLUGIN_ID .. ":island" then
      for _, k in ipairs({ "show_clock", "clock_format", "agent_display", "show_project", "click_action", "idle_width" }) do
        old[k] = w[k]
      end
    end
  end
  if next(old) == nil then
    return { styles = {} }
  end

  local out: { [string]: any } = { style = "custom", styles = { custom = {} } }
  local look = out.styles.custom
  for k, v in pairs(old) do
    if MOVED[k] ~= nil then
      for _, new in ipairs(MOVED[k]) do
        look[new] = v
      end
    elseif DEFS[k] ~= nil and not DEFS[k].look then
      out[k] = v
    end
  end
  if old.click_action == "hub" then
    out.open_as = "pill"
  end
  local clock = if old.show_clock == false then {} else { "clock" }
  if old.show_clock == false then
    look.text_idle = lanes({}, { "gaming", "logo" }, {})
  end
  if old.agent_display == "none" then
    look.text_working = lanes({}, clock, {})
    look.text_input = lanes({}, clock, {})
  elseif old.agent_display == "number" then
    look.text_working = lanes({}, { "dots", "count", table.unpack(clock) }, {})
    look.text_input = lanes({}, { "icon", "count", table.unpack(clock) }, {})
  else
    look.text_working = lanes({}, { "dots", if old.show_project == false then "status" else "project", table.unpack(clock) }, {})
    look.text_input = lanes({}, { "icon", "status", table.unpack(clock) }, {})
  end
  if old.notif_pill_show_text == false then
    look.text_notification = lanes({}, { "icon", "app" }, {})
  end
  return out
end

-- `fresh`: read the file again even when another entry already published the settings.
function S.load(fresh: boolean?)
  local shared = noctalia.state.get(STATE)
  if type(shared) == "table" and not fresh then
    cache = shared
    return
  end
  local raw = noctalia.readFile(path())
  local decoded = if type(raw) == "string" and raw ~= "" then noctalia.json.decode(raw) else nil
  if type(decoded) == "table" then
    cache = decoded
  else
    if type(raw) == "string" and raw ~= "" then
      noctalia.renameFile(path(), path() .. ".bad") -- a typo from editing by hand must not cost everything
    end
    cache = import()
    save()
  end
  noctalia.state.set(STATE, cache)
end

noctalia.state.watch(STATE, function(v)
  if type(v) == "table" then
    cache = v
    for _, f in ipairs(listeners) do
      f()
    end
  end
end)

-- Called after any setting changed, from whichever part of the plugin.
function S.onChange(f: () -> ())
  table.insert(listeners, f)
end

local function data(): { [string]: any }
  if cache == nil then
    S.load()
  end
  return cache or {}
end

-- The value when it is usable, else nil.
local function clean(d: { [string]: any }, v: any): any
  if v == nil then
    return nil
  elseif d.t == "bool" then
    return if type(v) == "boolean" then v else nil
  elseif d.t == "int" or d.t == "double" then
    local n = tonumber(v)
    if n == nil or n ~= n then
      return nil
    end
    n = common.clamp(n, d.min, d.max)
    return if d.t == "int" then math.floor(n + 0.5) else n
  elseif d.t == "select" then
    for _, o in ipairs(d.options) do
      if o.id == v then
        return v
      end
    end
    return nil
  elseif d.t == "color" then
    local hex = common.normalizeHex(v, "")
    return if hex ~= "" then hex else nil
  elseif d.t == "string" then
    return if type(v) == "string" then v else nil
  elseif type(v) ~= "table" then
    return nil
  elseif d.t == "lanes" then
    local out = lanes({}, {}, {})
    local seen = {}
    for _, lane in ipairs(S.LANES) do
      for _, item in ipairs(if type(v[lane]) == "table" then v[lane] else {}) do
        if not seen[item] and table.find(S.EVENT_ITEMS[d.event], item) ~= nil then
          seen[item] = true
          table.insert(out[lane], item)
        end
      end
    end
    return out
  end
  return v
end

function S.style(): { [string]: any }
  return S.STYLE[data().style] or S.STYLE[DEFS.style.default]
end

function S.get(key: string): any
  local d = assert(DEFS[key], "unknown setting " .. key)
  local all = data()
  local function default(): any
    return if d.like ~= nil then S.get(d.like) else d.default
  end
  if not d.look then
    local v = clean(d, all[key])
    return if v == nil then default() else v
  end
  local style = S.style()
  local changed = if type(all.styles) == "table" then all.styles[style.id] else nil
  local v = if type(changed) == "table" then clean(d, changed[key]) else nil
  if v == nil then
    v = style.set[key]
  end
  return if v == nil then default() else v
end

function S.set(key: string, value: any)
  local d = assert(DEFS[key], "unknown setting " .. key)
  data()
  -- Start from the shared copy: another entry may have changed something since our last update.
  local all = noctalia.state.get(STATE) or cache
  if d.look then
    local id = S.style().id
    all.styles = if type(all.styles) == "table" then all.styles else {}
    all.styles[id] = if type(all.styles[id]) == "table" then all.styles[id] else {}
    all.styles[id][key] = value
  else
    all[key] = value
  end
  cache = all
  save()
  noctalia.state.set(STATE, all)
end

-- Has the user changed anything in the current style?
function S.styleChanged(): boolean
  local styles = data().styles
  local changed = if type(styles) == "table" then styles[S.style().id] else nil
  return type(changed) == "table" and next(changed) ~= nil
end

function S.resetStyle()
  local all = noctalia.state.get(STATE) or data()
  if type(all.styles) == "table" then
    all.styles[S.style().id] = nil
  end
  cache = all
  save()
  noctalia.state.set(STATE, all)
end

-- Animations the current style offers.
function S.animOptions(): { any }
  local ids = S.style().anims
  if ids == nil then
    return common.ANIM_OPTIONS
  end
  local out = {}
  for _, o in ipairs(common.ANIM_OPTIONS) do
    if table.find(ids, o.id) ~= nil or o.id == "static_outline" or o.id == "none" then
      table.insert(out, o)
    end
  end
  return out
end

function S.laneText(lanes: any): string
  return table.concat(lanes.left, ",") .. "|" .. table.concat(lanes.center, ",") .. "|" .. table.concat(lanes.right, ",")
end

function S.sameLanes(a: any, b: any): boolean
  return S.laneText(a) == S.laneText(b)
end

return S
