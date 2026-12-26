#!/usr/bin/env python3
"""Renders every entry against a fake Noctalia host. Needs `luau` (nix shell nixpkgs#luau)."""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "vorsshell")

HOST = r"""
local S, W, CMDS, RUNS = {}, {}, {}, {}
local NOW = 1e12
local trees = {}
local function check(node, path)
  assert(type(node) == "table" and node.kind, "bad node at " .. path)
  local n = 0
  for k in pairs(node.children or {}) do n = math.max(n, k) end
  for i = 1, n do
    local at = path .. "/" .. tostring(node.props.key or node.kind) .. "#" .. i
    assert(node.children[i] ~= nil, "a nil between children: " .. at)
    check(node.children[i], at)
  end
end
ui = setmetatable({}, { __index = function(_, kind)
  return function(props, children) return { kind = kind, props = props or {}, children = children } end
end })
local function host(tree) check(tree, ""); trees[1] = tree end
panel = { render = host, close = function() end, setWantsSecondTicks = function() end, setNeedsFrameTick = function(v) FRAMES = v end }
layer = { render = host, outputName = function() return "DP-1" end, setNeedsFrameTick = function() end }
barWidget = { render = host, isVertical = function() return VERTICAL end, setTooltip = function() end }
shortcut = { setLabel = function(v) S.label = v end, setIcon = function() end, setActive = function(v) S.active = v end, setEnabled = function() end }
launcher = { setResults = function(_, r) trees.results = r end }
local FILE, OLD = nil, nil -- settings.json, and what Noctalia's config had before it existed
noctalia = {
  state = {
    get = function(k) return S[k] end,
    set = function(k, v) S[k] = v; for _, f in ipairs(W[k] or {}) do f(v) end end,
    watch = function(k, f) W[k] = W[k] or {}; table.insert(W[k], f) end,
  },
  json = { encode = function(v) return v end, decode = function(v) return if type(v) == "table" then v else nil end },
  string = { trim = function(s) return (string.gsub(string.gsub(s, "^%s+", ""), "%s+$", "")) end },
  getSetting = function(k)
    if OLD and k == "widget" then return { vs = OLD.widget } end
    if OLD and k == "plugin_settings.msereda07/vorsshell" then return OLD.plugin end
    if k == "control_center.extra_tabs" then return EXTRA_TABS end
    if k == "control_center.width" then return 800 end
    return nil
  end,
  nowMs = function() return NOW end,
  runAsync = function(a) table.insert(RUNS, if type(a) == "table" then table.concat(a, " ") else a); return true end,
  runStream = function(c) table.insert(RUNS, c); return true end,
  togglePanel = function(id) table.insert(RUNS, "toggle " .. id) end,
  togglePanelWithContext = function(id, c) table.insert(RUNS, "toggle " .. id .. " " .. c) end,
  pluginDir = function() return "/p" end, pluginDataDir = function() return "/d" end,
  commandExists = function() return false end, isDarkMode = function() return true end,
  timeFormat = function() return "{:%H:%M}" end, formatTime = function() return "12:34" end,
  writeFile = function(p, s) if string.find(p, "settings.json", 1, true) then FILE = table.clone(s) elseif string.find(p, "pill-state", 1, true) then S._wave = s end; return true end, renameFile = function() return true end,
  readFile = function(p) return if string.find(p, "settings.json", 1, true) then FILE else nil end, fileExists = function() return false end, listDir = function() return {} end,
  clipboardText = function() return "" end, setUpdateInterval = function() end,
  osd = { show = function() end }, notify = function() end, notifyError = function(_, b) table.insert(RUNS, "error " .. b) end,
  openColorPicker = function(_, cb) cb("#112233"); return true end,
  fuzzyScore = function() return 1 end, compositor = { name = function() return "umbriel" end },
  layer = { show = function() end, hide = function() end, configure = function() end },
}
setmetatable(noctalia, { __index = function(_, k) return function() return nil end end })
local function find(pred, node)
  node = node or trees[1]
  if pred(node) then return node end
  for _, c in pairs(node.children or {}) do local r = find(pred, c); if r then return r end end
  return nil
end
local function goTab(t) S._tab = (S._tab or 0) + 1; noctalia.state.set("hub_requested_tab", { seq = S._tab, tab = t }) end
local function key(k) return (find(function(n) return n.props.key == k end)) end
local function text(t) return (find(function(n) return n.props.text and string.find(n.props.text, t, 1, true) ~= nil end)) end
local function put(k, v) -- change one plain setting
  local all = table.clone(S.settings or {}); all[k] = v; noctalia.state.set("settings", all)
end
local function look(style, values) -- select a style with these changes
  local all = table.clone(S.settings or {}); all.style = style; all.styles = { [style] = values or {} }; noctalia.state.set("settings", all)
end
local function ran(t) for _, r in ipairs(RUNS) do if string.find(r, t, 1, true) then return true end end return false end
local Q = { session = "t1", requestId = "r1", who = "Claude Code", title = "Fix login", project = "shop", src = "t3:claude",
  answerable = true, questions = { { question = "Which one?", options = { { label = "Yes", description = "", value = "1" } } } } }
local CLI = { session = "c1", who = "Codex", title = "", project = "api", src = "codex" }
local USAGE = { cards = { { id = "claude", name = "Claude", plan = "Max", windows = { { kind = "weekly", used = 71, resets = 2e9 } } } } }
local LIVE = { count = 1, effectiveCount = 1, items = {}, displayItems = { { session = "x", who = "Codex", project = "api", title = "T", start = 1 } } }
"""

# What a parked file can become is offered on its row, in the hub's tab and in the hover card.
SHELF = r"""
%s
noctalia.state.set("shelf_items", { { id = "a", kind = "file", value = "/v/Clip.MOV" }, { id = "b", kind = "file", value = "/v/x.mp4" }, { id = "c", kind = "image", value = "/v/s.png" },
  { id = "d", kind = "file", value = "/v/index.ts" }, { id = "e", kind = "text", value = "see clip.mov" }, { id = "f", kind = "link", value = "https://x.y/clip.mov" }, { id = "g", kind = "file", value = "/v/folder" } })
assert(not key("convert-a-mp4"), "no ffmpeg, no offer")
noctalia.commandExists = function(c) return c == "ffmpeg" end; noctalia.state.set("shelf_jobs", {})
assert(key("convert-a-mp4") and key("convert-a-mp3") and key("convert-a-gif") and key("convert-c-jpg") and key("convert-c-webp"))
assert(key("convert-a-mp4").children[1].props.text == "MP4" and key("convert-b-mp4").children[1].props.text == "Shrink")
for _, id in ipairs({ "d", "e", "f", "g" }) do assert(not find(function(n) return string.find(tostring(n.props.key), "convert-" .. id .. "-", 1, true) ~= nil end), id) end
key("convert-a-gif").props.onClick(); assert(S.service_cmd.action == "shelf_convert" and S.service_cmd.args.id == "a" and S.service_cmd.args.to == "gif")
noctalia.state.set("shelf_jobs", { a = "gif" }); assert(text("Converting to GIF") and not key("convert-a-mp4") and key("convert-b-mp4"))
"""

CASES = {
    "import": ("panel_hub.luau", r"""
FILE, OLD = nil, { plugin = { anim_finish = "ocean_wave", color_notification = "#074381", wave_intensity = 105, finish_display_seconds = 5, usage_poll_minutes = 4, snippets_list = { a = "b" }, gone = 1 },
  widget = { type = "msereda07/vorsshell:island", agent_display = "number", idle_width = 108, click_action = "hub" } }
S.settings = nil; onOpen("")
local s = FILE; local c = s.styles.custom
assert(s.style == "custom" and s.usage_poll_minutes == 4 and s.idle_width == 108 and s.open_as == "pill" and s.snippets_list == nil and s.gone == nil)
assert(c.anim_finish == "ocean_wave" and c.color_notification == "#074381" and c.seconds_finish == 5 and c.strength_working == 105 and c.strength_connection == 105)
assert(table.concat(c.text_working.center, ",") == "dots,count,clock" and c.anim_working == nil)
"""),
    "service": ("service.luau", r"""
assert(ran("pill-tool\" events") or ran("pill-tool events"), "event stream not started")
local cmd = function(a, x) noctalia.state.set("service_cmd", { seq = 1, action = a, args = x or {} }) end
local function wave(i) local t = {}; for w in string.gmatch(S._wave, "%S+") do table.insert(t, w) end; return t[i] end
assert(FILE and S.settings, "a new install must write its settings")
look("custom")
cmd("test_notification")
assert(S.pill_event.kind == "notification" and S.pill_event.title == "Alex" and S.pill_event.full == false)
assert(string.find(S._wave, "0A84FF", 1, true), "notification colour not sent to the light")
cmd("test_connection", { up = false })
assert(S.pill_event.message == "Headphones" and S.pill_event.glyph == "headphones" and S.pill_event.up == false)
cmd("test_done")
assert(string.find(S._wave, "30D158", 1, true), "a finished agent must win over an event")
NOW += 60000; update()
assert(S.pill_event == nil and S.agent_finish == nil, "event did not expire")
assert(wave(4) == "0.00", "the light must end with the message")
put("notif_ignore_apps", "Other, messages"); cmd("test_notification"); assert(S.pill_event == nil, "ignored app was shown")
put("notif_ignore_apps", "")
look("custom", { seconds_notification = 0, speed_notification = 2, strength_notification = 50, anim_notification = "siri_wave" }); cmd("test_notification")
assert(wave(10) == "19:0.500:2.000", wave(10)); NOW += 3.6e6; update(); assert(S.pill_event, "0 seconds: stay until clicked")
cmd("dismiss_event"); assert(not S.pill_event and wave(4) == "0.00")
look("minimal"); cmd("test_notification"); assert(S.pill_event.full == true); cmd("dismiss_event")
look("google"); cmd("demo_working", { count = 1 })
assert(wave(14) == "4" and wave(15) == "4285F4" and #S.agent_visuals.colors == 1, "style colors for the light, agent colors for the text")
cmd("clear_previews")
cmd("demo_input", { active = true }); assert(S.agents_input.displayItems[1].answerable)
cmd("agent_answer", { session = "demo-input", requestId = "x", text = "1" }); assert(S.agents_input.effectiveCount == 0)
cmd("agent_answer", { session = "t1", requestId = "r1", text = "1" })
assert(ran("answer t1 r1 1") and S.agent_answer_state.status == "sending")
cmd("agent_focus", { src = "codex", project = "api" }); assert(ran("focus codex api"))
cmd("set_panel_glow", {}); assert(FILE.panel_glow == false)
"""),
    "fans": ("service.luau", r"""
-- What the host does: at most 4 streams, files on disk, and answers that come later.
local FILES, STREAMS, SHELL, LATER, REPLY = {}, {}, {}, {}, nil
noctalia.json.decode = function(v) return if v == "reply" then REPLY elseif type(v) == "table" then v else nil end
local write = noctalia.writeFile
noctalia.json.encode = function(v) return setmetatable(v, { __concat = function(a) return a end }) end
noctalia.writeFile = function(p, t) FILES[p] = t; return write(p, t) end
noctalia.removeFile = function(p) FILES[p] = nil; return true end
noctalia.fileExists = function(p) return p == "/dev/nvidia0" end
noctalia.commandExists = function(c) return c == "run0" or c == "pkexec" or c == "systemd-inhibit" end
noctalia.runStream = function(c, cb) if #STREAMS >= 4 then return false end; table.insert(STREAMS, { cmd = c, cb = cb }); return true end
noctalia.runAsync = function(a, cb)
  local c = ""; for _, w in ipairs(a) do c ..= tostring(w) .. " " end; table.insert(SHELL, c)
  if not cb then return true end
  if string.find(c, "/sys/class/hwmon", 1, true) then table.insert(LATER, function() cb({ exitCode = 0, stdout = { available = true, channels = { { id = "it:1", writable = true } } } }) end)
  elseif string.find(c, "sys-gaming", 1, true) then table.insert(LATER, function()
    if a[6] == "enter" then ENTERED = a[7] end
    REPLY = { ok = true, active = false, state = { service = SERVICE }, service = SERVICE }; cb({ exitCode = 0, stdout = "reply" }) end)
  elseif a[1] == "sleep" then table.insert(LATER, function() cb({ exitCode = 0 }) end) end
  return true
end
local function later() while #LATER > 0 do table.remove(LATER, 1)() end end
local function file(kind) for p, t in pairs(FILES) do if string.find(p, kind, 1, true) then return t end end return nil end
local function fanStreams() local n = 0; for _, st in ipairs(STREAMS) do if string.find(st.cmd, "sys-fanctl", 1, true) then n += 1 end end return n end
local function shell(t) for _, c in ipairs(SHELL) do if string.find(c, t, 1, true) then return true end end return false end
local cmd = function(a, x) noctalia.state.set("service_cmd", { seq = 1, action = a, args = x or {} }) end
STREAMS = { { cmd = "" }, { cmd = "" }, { cmd = "" } } -- the light, pill events and shelf sync
-- a profile asked for before the fans are known is applied once they are
S.fan_status = nil; cmd("fan_profile", { profile = "balanced" }); later()
assert(fanStreams() == 1 and file("fanctl-").chans["it:1"].curve[1][2] == 35, "no config for the fans")
-- another profile reaches the running helper; a second one would be the 5th stream
cmd("fan_profile", { profile = "performance" }); assert(#STREAMS == 4 and file("fanctl-").chans["it:1"].curve[1][2] == 45, "the profile did not change")
cmd("fan_profile", { profile = "balanced" }); assert(not shell("sys-gcc"), "no password for the GPU outside Gaming Mode")
-- Gaming Mode: case and GPU fans, and Keep awake without a stream
SHELL = {}; cmd("gaming_on"); later()
assert(file("fanctl-").chans["it:1"].curve[1][2] == 45, "gaming: case fans"); assert(shell("run0 python3 -I") and shell("gpu-fans") and file("gpufans-").curve[1][2] == 40, "gaming: GPU fans")
assert(shell("systemd-inhibit") and #STREAMS == 4 and S.gaming_status.active)
SERVICE = ENTERED.service; assert(SERVICE.fanProfile == "balanced" and SERVICE.fanSet == "performance" and SERVICE.gpuFans)
cmd("gaming_off"); later(); assert(file("fanctl-").chans["it:1"].curve[1][2] == 35 and not file("gpufans-"), "gaming off: back to before")
-- the password was refused
cmd("gaming_on"); later(); local gone; for p in pairs(FILES) do if string.find(p, "gpufans-", 1, true) then gone = p end end
onIpc("gpu-fans-failed", "/d/gpufans-0.json"); assert(file("gpufans-"), "an older helper failed"); onIpc("gpu-fans-failed", gone); assert(not file("gpufans-") and #S.gaming_status.warnings == 1)
cmd("gaming_off"); later()
-- the helper dies by itself: say so, do not pretend; then stop and start while the old stream still counts
STREAMS[4].cb({ t = "exit" }); later(); assert(S.fan_status.profile == "auto" and not file("fanctl-"))
cmd("fan_profile", { profile = "full" }); assert(fanStreams() == 1 and file("fanctl-")); STREAMS[4] = nil; later(); assert(fanStreams() == 1, "no retry")
cmd("fan_profile", { profile = "auto" }); assert(not file("fanctl-"), "auto must end the helper")
"""),
    "island": ("island.luau", r"""
local function width() for _ = 1, 60 do NOW += 50; update() end return key("pill").props.width end
look("custom")
local idle = width(); assert(key("pill-clock") and S.pill_width == idle)
noctalia.state.set("pill_lyrics", { active = true, text = "La la la la la la" }); width(); assert(key("lyric"))
noctalia.state.set("agents_live", LIVE); width(); assert(key("pill-count") and key("pill-agent-brand-openai") and not key("lyric"))
noctalia.state.set("pill_lyrics", nil)
-- a setting shows what it does for a moment: the widest pill, then the idle one, then back
local before = width(); noctalia.state.set("pill_peek", { maxWidth = 500, stretch = true, untilMs = NOW + 1500 })
for _ = 1, 25 do NOW += 24; update() end; assert(key("pill").props.width == 500 and key("pill-count"))
NOW += 1000; assert(width() == before)
noctalia.state.set("pill_peek", { event = "idle", idleWidth = 200, untilMs = NOW + 1500 })
for _ = 1, 25 do NOW += 24; update() end; assert(key("pill").props.width == 200 and key("pill-clock") and not key("pill-count")); NOW += 1000; width()
-- lanes: thread names without a clock, then too long to fit
look("custom", { text_working = { left = { "dots" }, center = { "threads" }, right = {} } })
width(); assert(key("pill-threads").props.text == "T" and not key("pill-clock"))
noctalia.state.set("agents_live", { count = 1, displayItems = { { session = "y", who = "Claude Code", title = string.rep("long ", 40) } } })
local cut = width(); assert(cut > 340 and cut <= 360 and key("pill-threads").props.maxWidth < cut, "long text must be cut at the widest pill")
-- text for 5 s, then the clock again; the light keeps running
look("custom", { seconds_working = 5, text_working = { left = {}, center = { "names" }, right = {} } })
update(); assert(key("pill-names").props.text == "Claude"); NOW += 6000; width(); assert(key("pill-clock") and not key("pill-names") and not key("pill").props.border)
noctalia.state.set("agents_live", { count = 2, displayItems = { { session = "y", who = "Claude Code" }, { session = "z", who = "Codex" } } })
assert(key("pill-names").props.text == "Claude, Codex", "a new agent shows the text again")
look("custom", { anim_working = "none" }); assert(key("pill").props.border, "no light: the pill keeps its own border")
look("custom"); noctalia.state.set("agents_live", { count = 0 })
noctalia.state.set("pill_event", { kind = "connection", seq = 1, glyph = "wifi", up = false, message = "Home Wi-Fi 5G", color = "#06B6D4", expiresAtMs = NOW + 1e6 })
local cw = width()
assert(cw > idle, `connection {cw} vs idle {idle}`); assert(key("pill-message") and not key("pill-clock"), "connection text"); assert(key("pill-state").props.name == "plug-connected-x", "connection state")
look("minimal"); width(); assert(key("pill-icon") and key("pill-state") and not key("pill-message"), "minimal: icons only")
look("custom")
noctalia.state.set("pill_event", { kind = "notification", seq = 2, glyph = "bell", message = "Hi", color = "#06B6D4", expiresAtMs = NOW + 1e6 })
assert(not ran("msg status")); width(); onClick(); assert(ran("notification-invoke-latest"))
-- full message: only when no panel is open
local open = false
noctalia.runAsync = function(a, cb) table.insert(RUNS, table.concat(a, " ")); if cb and a[3] == "status" then cb({ exitCode = 0, stdout = { panelOpen = open } }) end; return true end
local function full(seq, body) noctalia.state.set("pill_event", { kind = "notification", seq = seq, full = true, glyph = "bell", message = "Hi", body = body, color = "#06B6D4", expiresAtMs = NOW + 1e6 }) end
full(3, "short"); assert(ran("toggle msereda07/vorsshell:message_s")); full(4, string.rep("x", 100)); assert(ran("toggle msereda07/vorsshell:message_m"))
RUNS = {}; open = true; full(5, "short"); assert(not ran("toggle"), "never close a panel the user has open")
VERTICAL = true; update(); VERTICAL = false
noctalia.state.set("pill_event", nil)
noctalia.state.set("agents_input", { count = 1, displayItems = { CLI } }); onClick()
assert(S.service_cmd.action == "agent_focus" and S.service_cmd.args.project == "api")
noctalia.state.set("agents_input", { count = 1, displayItems = { Q } })
put("agent_popup_enabled", true); onClick(); assert(ran("toggle msereda07/vorsshell:menu"))
put("agent_popup_enabled", false); onClick(); assert(ran("toggle msereda07/vorsshell:hub") and S.hub_requested_tab.tab == "agents")
EXTRA_TABS = { { id = "vors", panel = "msereda07/vorsshell:hub" } }
onClick(); assert(ran("toggle control-center vors"), "click must open Control Center on our tab")
put("open_as", "float"); onRightClick(); assert(ran("toggle msereda07/vorsshell:float") and S.hub_requested_tab.tab == "settings")
put("open_as", "tab")
noctalia.togglePanelWithContext = false; noctalia.togglePanelWithContext = nil; setmetatable(noctalia, nil)
onClick(); assert(ran("toggle control-center") and ran("noctalia msg panel-open control-center vors"), "older shell: morph, then switch tab")
RUNS = {}; noctalia.state.set("hub_embedded_open", true); onClick()
assert(ran("toggle control-center") and not ran("panel-open"), "a click while our tab shows must only close it")
"""),
    "message": ("panel_message.luau", r"""
local closed = 0; panel.close = function() closed += 1 end
local function ev(body) return { kind = "notification", glyph = "bell", app = "Chat", title = "Alex", body = body, color = "#0A84FF", expiresAtMs = NOW + 5000 } end
noctalia.state.set("pill_event", ev(string.rep("hello ", 30))); onOpen(""); assert(text("hello") and key("msg-glow-stream").props.height == 178 and closed == 0)
noctalia.state.set("pill_event", ev("second")); assert(text("second") and closed == 0, "the next message takes over")
key("msg-content").props.onClick(); assert(ran("notification-invoke-latest") and S.service_cmd.action == "dismiss_event" and closed == 1)
NOW += 6000; update(); assert(closed == 2, "closes itself")
"""),
    "menu": ("panel_menu.luau", r"""
noctalia.state.set("agents_usage", USAGE); noctalia.state.set("agents_live", LIVE)
noctalia.state.set("agents_input", { count = 2, displayItems = { Q, CLI } }); onOpen()
assert(text("Claude Code · Fix login") and text("Which one?"))
key("q-opt-r1-1").props.onClick(); assert(S.service_cmd.action == "agent_answer" and S.service_cmd.args.text == "1")
key("q-input-r1").props.onChange("mine"); key("q-send-r1").props.onClick(); assert(S.service_cmd.args.text == "mine")
noctalia.state.set("agent_answer_state", { requestId = "r1", status = "error", error = "No longer waiting" }); assert(text("No longer waiting"))
key("q-open-c1").props.onClick(); assert(S.service_cmd.action == "agent_focus")
"""),
    "hub": ("panel_hub.luau", r"""
noctalia.state.set("agents_usage", USAGE); noctalia.state.set("agents_live", LIVE)
noctalia.state.set("agents_input", { count = 1, displayItems = { Q } })
S.hub_requested_tab = { seq = 99, tab = "ports" }; onOpen(""); assert(key("hub-scroll-ports"), "asked for before this panel existed"); goTab("agents")
assert(text("Weekly limit · 71%") and text("Which one?") and not text("Last 30 days"))
assert(key("rail-btn-gaming") and key("rail-btn-ports") and not key("rail-btn-media"))
for _, id in ipairs({ "awake", "gaming", "docker", "ports", "system", "shelf", "agents" }) do
  key("rail-btn-" .. id).props.onClick(); assert(key("hub-scroll-" .. id), id); update()
end
key("rail-btn-gaming").props.onClick(); assert(text("Gaming Mode") and not key("ka-toggle"))
for _, old in ipairs({ "sound", "windows", "clipboard", "nope" }) do goTab(old) end; assert(key("hub-scroll-gaming"))
goTab("tools"); assert(key("hub-scroll-ports"))
-- Settings: a change is saved without Noctalia's config, which would reload the plugin and close the panel
key("rail-btn-settings").props.onClick(); assert(key("hub-scroll-settings") and key("set-open_as"))
key("set-open_as").props.onChange(2); assert(FILE.open_as == "float" and not ran("config-set"))
key("style-minimal").props.onClick(); assert(FILE.style == "minimal" and not key("style-reset"))
key("event-tabs").props.onChange(4); assert(S.service_cmd.action == "test_notification" and key("set-full_message").props.checked)
key("style-apple").props.onClick(); assert(#key("set-anim_notification").props.options == 8)
key("set-anim_notification").props.onChange(0); assert(FILE.styles.apple.anim_notification == "pulse" and key("style-reset"), "pulse is first in the shared list")
key("set-notif_pill_enabled").props.onChange("false"); assert(FILE.notif_pill_enabled == false and not key("set-anim_notification"))
key("event-tabs").props.onChange(1); assert(key("preview-pill") and key("item-icons") and not key("set-seconds_working"))
key("lane-drop-center").props.onDrop("clock", "center|"); assert(FILE.styles.apple.text_working.center[1] == "clock" and #FILE.styles.apple.text_working.right == 0)
key("add-left").props.onClick(); key("pick-threads").props.onClick(); assert(table.concat(FILE.styles.apple.text_working.left, ",") == "icons,threads")
key("gap-left-icons").props.onDrop("threads", "left|icons"); assert(table.concat(FILE.styles.apple.text_working.left, ",") == "threads,icons")
key("remove-threads").props.onClick(); key("more-working").props.onClick()
key("set-seconds_working").props.onChange(6); assert(FILE.styles.apple.seconds_working == nil); key("set-seconds_working").props.onDragEnd(); assert(FILE.styles.apple.seconds_working == 6)
key("event-clock").props.onChange("false"); assert(#FILE.styles.apple.text_working.center == 0)
key("layout-working").props.onChange(4); assert(FILE.styles.apple.text_working.center[1] == "threads")
key("style-google").props.onClick(); assert(key("item-count")); key("style-apple").props.onClick(); assert(key("item-threads"), "changes are kept per style")
-- the pinned preview follows a slider while it is held, and goes back after a moment
local function frames(ms) for _ = 1, ms / 16 do if FRAMES then NOW += 16; onFrameTick("16") end end return key("preview-pill").props.width end
local rest = frames(9000); assert(not FRAMES, "still ticking")
key("set-max_width").props.onChange(520); assert(FILE.max_width == nil and S.pill_peek.maxWidth == 520, "peek"); assert(frames(800) == 520, "held")
key("set-max_width").props.onDragEnd(); local held = frames(800); assert(FILE.max_width == 520 and held == 520, held); held = frames(1600); assert(held == rest and not FRAMES, held .. " " .. rest)
key("set-idle_width").props.onChange(260); local iw = frames(800); assert(iw == 260, iw); assert(key("pill-clock"), "clock"); assert(not key("pill-threads"), "icons"); key("set-idle_width").props.onDragEnd(); frames(3000); assert(key("pill-threads"), "back")
put("idle_width", 112); put("max_width", 360)
goTab("settings:agents"); key("set-color_opencode").props.onClick(); assert(S.service_cmd.action == "demo_working" and S.service_cmd.args.families[1] == "opencode" and text("Update packages"))
key("settings-pages").props.onChange(0); assert(S.service_cmd.action == "clear_previews" and not text("Update packages"))
key("set-anim_working").props.onChange(1); assert(S.service_cmd.action == "demo_working", "a new animation plays by itself")
for _, st in ipairs({ "google_old", "minimal", "custom", "google" }) do
  key("style-" .. st).props.onClick()
  for i = 0, 5 do key("event-tabs").props.onChange(i); local l = find(function(n) return n.kind == "select" and string.find(n.props.key, "layout-", 1, true) ~= nil end); assert(not l or not table.find(l.props.options, "Your own"), st .. " " .. i) end
end
key("event-tabs").props.onChange(1); key("style-apple").props.onClick()
key("style-reset").props.onClick(); assert(not key("item-threads") and not key("style-reset"))
for i = 0, 5 do key("event-tabs").props.onChange(i); assert(key("lanes") or i == 4, "event " .. i) end
for i = 1, 3 do key("settings-pages").props.onChange(i); assert(find(function(n) return n.kind == "toggle" end), "page " .. i) end
goTab("settings:gaming"); assert(key("set-gaming_dnd"))
goTab("pill"); assert(key("hub-scroll-settings"))
onConfigChanged(); onClose(); onOpen("embedded:gaming"); assert(key("hub-scroll-gaming"))
noctalia.state.set("agent_visuals", { colors = { "#4285F4" } }); put("panel_glow", true)
noctalia.state.set("cc_wave_socket", "/d/cc.sock"); update()
local glow = key("hub-cc-glow-stream"); assert(glow and glow.props.width == 680 and glow.props.height == 520 and glow.props.opacity == 0)
assert(key("hub-scroll-gaming") and not key("hub-root").props.border)
"""),
    "convert": ("service.luau", r"""
local cmd = function(a, x) noctalia.state.set("service_cmd", { seq = 1, action = a, args = x or {} }) end
noctalia.fileExists = function() return true end; noctalia.expandPath = function(p) return p end
cmd("shelf_add", { value = "/v/clip.mov" }); local id = S.shelf_items[1].id
cmd("shelf_convert", { id = id, to = "mp4" }); assert(not ran("shelf-converted") and not next(S.shelf_jobs), "no ffmpeg")
noctalia.commandExists = function() return true end
cmd("shelf_convert", { id = id, to = "exe" }); assert(not ran("shelf-converted"), "unknown format")
cmd("shelf_convert", { id = id, to = "mp4" }); assert(ran("/v/clip.mov mp4 msereda07/vorsshell:service " .. id) and S.shelf_jobs[id] == "mp4")
RUNS = {}; cmd("shelf_convert", { id = id, to = "gif" }); assert(#RUNS == 0, "one at a time per file")
noctalia.json.decode = function(v) return if v == "OK" then { path = "/v/my clip.mp4" } else { error = "It has no sound" } end
onIpc("shelf-converted", id .. " OK"); assert(#S.shelf_items == 2 and S.shelf_items[1].label == "my clip.mp4" and not S.shelf_jobs[id])
cmd("shelf_convert", { id = id, to = "mp3" }); onIpc("shelf-converted", id .. " BAD"); assert(ran("error clip.mov: It has no sound") and #S.shelf_items == 2 and not S.shelf_jobs[id])
cmd("shelf_convert", { id = id, to = "mp3" }); onIpc("shelf-converted", id .. " "); assert(ran("error clip.mov: The converter stopped") and not S.shelf_jobs[id], "killed without an answer")
onIpc("shelf-converted", "")
"""),
    "shelf tab": ("panel_hub.luau", SHELF % 'onOpen("shelf")'),
    "shelf card": ("layer_shelf_card.luau", SHELF % ""),
    "shortcut": ("shortcut_gaming.luau", r"""
noctalia.state.set("gaming_status", { active = true }); assert(S.active == true)
onClick(); assert(S.service_cmd.action == "gaming_toggle"); onRightClick(); assert(S.hub_requested_tab.tab == "gaming")
"""),
    "docker": ("panel_hub.luau", r"""
-- What sys-docker would print, by command. Answers come at once unless HOLD is set.
local OUT, FORM, HOLD, LATE = {}, nil, false, {}
local write = noctalia.writeFile
noctalia.writeFile = function(p, t) if string.find(p, "docker-form", 1, true) then FORM = t; return true end return write(p, t) end
noctalia.commandExists = function() return true end
noctalia.runInTerminal = function(c) table.insert(RUNS, "term " .. c); return true end
noctalia.runAsync = function(a, cb)
  table.insert(RUNS, table.concat(a, " "))
  if a[3] ~= "/p/scripts/sys-docker" or not cb then return true end
  local answer = function() cb({ exitCode = 0, stdout = OUT[a[4]] or { ok = true } }) end
  if HOLD then table.insert(LATE, answer) else answer() end
  return true
end
local function c(id, name, project, st, more)
  local t = { id = id, name = name, project = project, state = st, status = if st == "running" then "Up 2 hours" else "Exited (0)", image = "img:" .. id, health = "", created = 1, exit = 0, service = "", file = "",
    copy = false, oneoff = false, temporary = false, restart = "no", networks = { "net" }, volumes = { { from = "data", to = "/data" } }, ports = {}, open = {}, canPorts = true }
  for k, v in pairs(more or {}) do t[k] = v end
  return t
end
local web = c("w1", "shop-web-1", "shop", "running", { file = "/shop/compose.yml", created = 5, ports = { { host = "127.0.0.1:80", target = "80/tcp" } },
  open = { { host = "127.0.0.1:80", target = "80/tcp", port = 80, lan = false, url = "http://localhost:80" } } })
OUT.list = { ok = true, containers = { c("z1", "alone", "", "exited", { created = 9 }), c("d1", "shop-db-1", "shop", "exited"), web, c("b1", "blog-1", "blog", "exited"), c("t1", "temp", "", "running", { temporary = true }) } }
local function order() -- container and group keys, top to bottom
  local o = {}
  local function walk(n) local k = tostring(n.props.key); local g = string.match(k, "^dk%-group%-(.*)$") or string.match(k, "^dk%-head%-(.*)$"); if g then table.insert(o, g) end; for i = 1, #(n.children or {}) do walk(n.children[i]) end end
  walk(trees[1]); return table.concat(o, " ")
end
local function click(k) assert(key(k), "missing " .. k).props.onClick() end
OUT.list, S._ok = { ok = false, kind = "down", error = "Docker is not running." }, OUT.list
onOpen("docker"); assert(text("Docker is not running.") and key("dk-new").props.enabled == false)
click("dk-start-service"); assert(ran("systemctl start docker.service")); OUT.list = S._ok
NOW += 1000; update(); assert(text("Docker is not running."), "too early to ask again"); NOW += 5000; update()
-- grouped is the default: running first, containers without a project last
assert(order() == "shop w1 d1 blog b1  t1 z1", order()); assert(text("1/2 running") and text("2 running · 3 not running"))
key("dk-sort").props.onChange(1); assert(order() == "blog b1 shop d1 w1  z1 t1", order()); assert(FILE.docker_sort == "name")
key("dk-sort").props.onChange(2); assert(order() == "shop w1 d1 blog b1  z1 t1", order())
key("dk-sort").props.onChange(3); key("dk-view").props.onChange("1", "list"); assert(order() == "w1 z1 b1 d1 t1", order()); assert(FILE.docker_view == "list")
key("dk-view").props.onChange("0", "grouped"); key("dk-sort").props.onChange(0)
click("dk-group-shop"); assert(order() == "shop blog b1  t1 z1", order()); click("dk-group-shop")
-- start, stop, whole groups
click("dk-power-w1"); assert(ran("sys-docker stop w1")); click("dk-power-d1"); assert(ran("sys-docker start d1"))
click("dk-all-start-shop"); click("dk-all-stop-shop"); assert(not key("dk-all-stop-") and not key("dk-all-start-"), "unrelated containers have no group buttons")
HOLD = true; click("dk-power-w1"); assert(text("Stopping…") and not key("dk-power-w1").props.enabled); HOLD = false; for _, f in ipairs(LATE) do f() end; assert(key("dk-power-w1").props.enabled)
click("dk-chip-w1-1"); assert(ran("xdg-open http://localhost:80"))
-- removing takes two confirmations, on different sides
RUNS = {}; click("dk-head-w1"); click("dk-remove-w1"); assert(text("Remove shop-web-1?") and text("stopped first") and not ran("sys-docker remove"))
assert(key("dk-confirm-row").children[2] == key("dk-confirm-1")); click("dk-confirm-1"); assert(not ran("sys-docker remove") and key("dk-confirm-row").children[2] == key("dk-confirm-cancel"))
click("dk-confirm-cancel"); assert(not key("dk-confirm")); click("dk-remove-w1"); assert(key("dk-confirm-1"), "starts over"); click("dk-confirm-1"); click("dk-confirm-2"); assert(ran("sys-docker remove w1") and not key("dk-confirm"))
click("dk-remove-w1"); click("dk-confirm-1"); goTab("ports"); goTab("docker"); assert(not key("dk-confirm"), "leaving the tab cancels")
RUNS = {}; click("dk-power-t1"); assert(not ran("stop t1") and text("Remove temp?"), "stopping a --rm container deletes it"); click("dk-confirm-cancel")
click("dk-all-prune-shop"); click("dk-confirm-1"); click("dk-confirm-2"); assert(ran("sys-docker prune d1") and not ran("w1"), "only stopped ones")
-- ports: shows what happens, asks once, keeps the form when it fails
click("dk-head-w1"); click("dk-ports-w1"); assert(text("is replaced") and key("dk-compose-file")); click("dk-port-add")
local hosts = {}; find(function(n) if n.kind == "input" and string.find(n.props.key, "dk-host-", 1, true) then table.insert(hosts, n) end return false end); assert(#hosts == 2 and hosts[1].props.value == "127.0.0.1:80")
hosts[1].props.onChange("81"); OUT.apply = { ok = false, kind = "error", error = "Port 81 is taken." }; click("dk-form-ok"); assert(not FORM); click("dk-form-ok")
assert(FORM.op == "ports" and FORM.id == "w1" and FORM.ports[1].host == "81" and #FORM.ports == 2 and ran("apply /d/docker-form.json")); assert(text("Port 81 is taken.") and not ran("81"), "values stay out of the arguments")
OUT.apply = nil; click("dk-form-ok"); click("dk-form-ok"); assert(not key("dk-form"))
-- another instance, and a new container
click("dk-head-d1"); if not key("dk-clone-d1") then click("dk-head-d1") end
OUT.draft = { ok = true, name = "shop-db-2", ports = { { host = "127.0.0.1:81", target = "80/tcp" } }, shared = { "data" } }
click("dk-clone-d1"); assert(text("Uses the same data as shop-db-1: data")); click("dk-form-ok"); assert(FORM.op == "clone" and FORM.name == "shop-db-2" and FORM.ports[1].host == "127.0.0.1:81")
click("dk-new"); find(function(n) return string.find(tostring(n.props.key), "dk-image-", 1, true) ~= nil end).props.onChange(" redis:8 ")
OUT.apply = { ok = false, kind = "noimage", error = "Not here" }; click("dk-form-ok"); click("dk-pull"); assert(ran("term docker pull redis:8;"))
click("dk-form-cancel"); click("dk-head-w1"); if not key("dk-logs-w1") then click("dk-head-w1") end; click("dk-logs-w1"); click("dk-shell-w1"); assert(ran("term docker logs") and ran("term docker exec -it w1 sh"))
OUT.list = { ok = true, containers = {} }; click("dk-refresh"); assert(text("No containers"))
"""),
    "launcher": ("launcher.luau", r"""onQuery(""); assert(#trees.results > 10); onActivate("hub:settings"); assert(S.hub_requested_tab.tab == "settings")"""),
}
for _p in ("agents", "system", "utilities", "tools"):
    CASES["panel " + _p] = ("panel_%s.luau" % _p, 'onOpen(""); if update then update() end; onConfigChanged(); onClose(); assert(trees[1])')


def bundle(entry):
    """One chunk: the CLI's `require` gives modules their own globals, which would hide the host."""
    mods, order = {}, []

    def load(path):
        src = open(os.path.join(ROOT, path), encoding="utf-8").read()

        def repl(m):
            dep = os.path.normpath(os.path.join(os.path.dirname(path), m.group(1)))
            if dep not in mods:
                mods[dep] = None
                mods[dep] = load(dep)
                order.append(dep)
            return "MOD[%s]" % json.dumps(dep)
        return re.sub(r'require\("([^"]+)"\)', repl, src)

    main = load(entry)
    libs = "".join("MOD[%s] = (function()\n%s\nend)()\n" % (json.dumps(d), mods[d]) for d in order)
    return "local MOD = {}\n" + libs + ";(function()\n" + main + "\nend)()\n"


def main():
    luau = shutil.which("luau")
    if not luau:
        sys.exit("SKIPPED: luau not found (run inside `nix shell nixpkgs#luau`)")
    head = "VERTICAL = false\nEXTRA_TABS = nil\nFRAMES = false\nSERVICE = nil\nENTERED = nil\n"
    failed = False
    for name, (entry, body) in CASES.items():
        with tempfile.NamedTemporaryFile("w", suffix=".luau", encoding="utf-8") as f:
            f.write(head + HOST + bundle(entry) + body)
            f.flush()
            r = subprocess.run([luau, f.name], capture_output=True, text=True, timeout=60)
        bad = r.returncode != 0 or r.stderr.strip()
        failed |= bool(bad)
        print(("FAIL " if bad else "ok   ") + name + (("\n" + r.stdout + r.stderr) if bad else ""))
    sys.exit(failed)


if __name__ == "__main__":
    main()
