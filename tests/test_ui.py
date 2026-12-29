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
local S, W, CMDS, RUNS, CALLS, STREAMED = {}, {}, {}, {}, {}, {}
local NOW = 1e12
local trees = {}
local function check(node, path)
  assert(type(node) == "table" and node.kind, "bad node at " .. path)
  assert(node.kind ~= "label" or node.props.text ~= nil, "a label without text at " .. path)
  local n = 0
  for k in pairs(node.children or {}) do n = math.max(n, k) end
  for i = 1, n do
    local at = path .. "/" .. tostring(node.props.key or node.kind) .. "#" .. i
    assert(node.children[i] ~= nil, "a nil between children: " .. at)
    check(node.children[i], at)
  end
end
ui = setmetatable({}, { __index = function(_, kind)
  return function(props, children) return { kind = kind, type = kind, props = props or {}, children = children or {} } end
end })
local function host(tree) check(tree, ""); trees[1] = tree end
panel = { render = host, close = function() end, setWantsSecondTicks = function() end, setNeedsFrameTick = function(v) FRAMES = v end }
layer = { render = host, outputName = function() return "DP-1" end, setNeedsFrameTick = function() end }
barWidget = { render = host, outputName = function() return "DP-1" end, isVertical = function() return VERTICAL end, setTooltip = function(v) TOOLTIP = v end, clearTooltip = function() TOOLTIP = nil end }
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
  runAsync = function(a, cb)
    local w = if type(a) == "table" then a else { a }; local c = {}; for i, x in ipairs(w) do c[i] = tostring(x) end
    c = table.concat(c, " "); table.insert(RUNS, c); table.insert(CALLS, { cmd = c, cb = cb, last = w[#w] }); return true
  end,
  runStream = function(c, cb) table.insert(RUNS, c); table.insert(STREAMED, { cmd = c, cb = cb }); return true end,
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
    "island in the card": ("island.luau", r"""
local function rest() for _ = 1, 60 do NOW += 50; update() end end
rest(); assert(S.pill_width_now == key("pill").props.width and S.pill_mirror == nil); onHover(true); assert(S.player_main.on); onHover(false); assert(not S.player_main.on)
-- open, the card gets a copy without functions, omits the wave stream while idle, and skips duplicate writes
noctalia.state.set("wave_socket", "/tmp/wave.sock")
local mirrorSets = 0; noctalia.state.watch("pill_mirror", function() mirrorSets += 1 end)
noctalia.state.set("player_open", "DP-1"); rest()
local function plain(n) for _, v in pairs(n.props) do assert(type(v) ~= "function") end; assert(n.kind ~= "pixelStream", "idle mirror must omit wave stream"); for _, c in ipairs(n.children) do plain(c) end end; plain(S.pill_mirror.tree)
local before = mirrorSets; NOW += 1000; update(); assert(mirrorSets == before, "unchanged idle tick must not republish pill_mirror")
noctalia.state.set("pill_mirror_act", { output = "DP-1", act = "over", args = { true } }); rest(); assert(not key("pill-clock"), "hover text"); noctalia.state.set("pill_mirror_act", { output = "HDMI-1", act = "over", args = { false } }); rest(); assert(not key("pill-clock"), "another monitor")
RUNS = {}; noctalia.state.set("pill_mirror_act", { output = "DP-1", act = "click", args = {} }); assert(#RUNS > 0, "a click"); noctalia.state.set("player_open", nil); rest(); assert(key("pill-clock"))
-- what is in use keeps the pill
noctalia.state.set("pill_capture", { { kind = "mic", app = "Firefox", start = NOW / 1000 } }); onHover(true); rest(); assert(not S.player_main.on)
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
cmd("test_connection", { up = false }); assert(S.pill_event.kind == "notification", "the first one keeps its time"); NOW += 3000; update()
assert(S.pill_event.message == "Headphones" and S.pill_event.glyph == "headphones" and S.pill_event.up == false)
cmd("test_done", { now = true })
assert(string.find(S._wave, "30D158", 1, true) and S.agent_finish and not S.pill_event, "a preview does not wait")
NOW += 60000; update()
assert(S.pill_event == nil and S.agent_finish == nil, "event did not expire")
assert(wave(4) == "0.00", "the light must end with the message")
put("notif_ignore_apps", "Other, messages"); cmd("test_notification"); assert(S.pill_event == nil, "ignored app was shown")
put("notif_ignore_apps", "")
look("custom", { seconds_notification = 0, speed_notification = 2, strength_notification = 50, anim_notification = "siri_wave" }); cmd("test_notification")
assert(wave(10) == "19:0.500:2.000", wave(10)); NOW += 3.6e6; update(); assert(S.pill_event, "0 seconds: stay until clicked")
cmd("dismiss_event"); assert(not S.pill_event and wave(4) == "0.00")
look("custom"); NOW += 500; cmd("test_notification"); NOW += 3000; cmd("hold_message", { on = true }); NOW += 20000; update(); assert(S.pill_event and wave(4) == "63.00", "the pointer keeps a message")
cmd("hold_message", { on = false }); NOW += 1000; update(); assert(S.pill_event); NOW += 1000; update(); assert(not S.pill_event, "let go")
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
    "messages": ("service.luau", r"""
-- Messages take turns: each has the pill for at least `min_seconds`, and one that stays until it is clicked comes back.
local cmd = function(a, x) noctalia.state.set("service_cmd", { seq = 1, action = a, args = x or {} }) end
local tell, used; for _, c in ipairs(STREAMED) do if string.find(c.cmd, "events", 1, true) then tell = c.cb end end
local EVERY; noctalia.setUpdateInterval = function(ms) EVERY = ms end
local function say(title, more) local e = { t = "notify", app = "Chat", title = title, body = "", replaces = 0 }; for k, v in pairs(more or {}) do e[k] = v end; tell(e) end
local function conn(name, up) tell({ t = "conn", kind = "bluetooth", name = name, up = up ~= false }) end
local function shown() return if S.agent_finish then "finish" elseif S.pill_event then S.pill_event.title or S.pill_event.message else "" end
local function after(s) NOW += s * 1000; update(); return shown() end
look("custom", { seconds_notification = 6, seconds_finish = 6 }) -- min_seconds is 3
say("a"); say("b"); assert(shown() == "a" and EVERY == 200, "the first one stays"); assert(after(2.8) == "a" and after(0.2) == "b", "3 seconds"); assert(after(5) == "b" and after(1) == "", "the last one has all its time")
say("a"); after(4); say("b"); assert(shown() == "b", "it had its time already"); cmd("test_done"); assert(shown() == "b"); assert(after(3) == "finish" and not S.pill_event, "a finished agent takes its turn too"); say("c"); assert(after(3) == "c" and not S.agent_finish); after(9)
-- the pill never shows the clock between two messages
local empty = 0; local function watch() if not S.pill_event and not S.agent_finish then empty += 1 end end
say("a"); cmd("test_done"); noctalia.state.watch("pill_event", watch); noctalia.state.watch("agent_finish", watch); after(3); assert(shown() == "finish"); say("b"); after(3); assert(shown() == "b" and empty == 0, "a gap"); after(9)
-- a static one steps aside and comes back, also from under several others, until it is clicked
look("custom", { seconds_connection = 0, seconds_notification = 6 }); conn("Buds"); assert(shown() == "Buds" and EVERY == 200 or EVERY == 1000); assert(after(100) == "Buds"); local first = S.pill_event.seq
say("a"); assert(shown() == "a"); say("b"); assert(after(3) == "b" and after(6) == "Buds" and S.pill_event.seq == first, "back again"); say("c"); assert(shown() == "c", "it was read before, so nobody waits for it"); after(6)
conn("Mouse"); assert(shown() == "Mouse"); say("a"); after(3); after(6); assert(shown() == "Mouse"); cmd("dismiss_event"); assert(shown() == "" and after(0.2) == "" and after(0.3) == "Buds", "then the one before it, after a moment")
conn("Buds", false); assert(shown() == "Buds" and S.pill_event.up == false, "the same device"); cmd("dismiss_event"); assert(after(1) == "" and EVERY == 1000, "not the old news")
-- the pointer on a message holds back the next one
say("a"); cmd("hold_message", { on = true }); say("b"); assert(after(20) == "a"); cmd("hold_message", { on = false }); assert(after(1) == "a" and after(0.6) == "b"); after(9)
-- progress replaces itself, and a flood does not take forever
say("10%", { replaces = 7 }); say("20%", { replaces = 7 }); assert(shown() == "20%"); say("x"); say("30%", { replaces = 7 }); assert(shown() == "30%"); assert(after(3) == "x"); after(9)
for i = 1, 30 do say("n" .. i) end; local n = 1; while after(3) ~= "" do n += 1 end; assert(n <= 8 and shown() == "", n)
-- a click opens the newest notification, so not while a newer one waits
RUNS = {}; say("a"); say("b"); cmd("open_message"); assert(not ran("invoke-latest") and after(1) == "b"); cmd("open_message"); assert(ran("invoke-latest") and shown() == "")
-- previews: at once, and what they covered comes back
NOW += 1000; conn("Buds"); cmd("test_notification", { now = true }); assert(shown() == "Alex"); cmd("test_done", { now = true }); assert(shown() == "finish"); cmd("clear_previews"); assert(shown() == "Buds")
"""),
    "capture": ("service.luau", r"""
local cmd = function(a, x) noctalia.state.set("service_cmd", { seq = 1, action = a, args = x or {} }) end
local function wave(i) local t = {}; for w in string.gmatch(S._wave, "%S+") do table.insert(t, w) end; return t[i] end
local tell; for _, c in ipairs(STREAMED) do if string.find(c.cmd, "events", 1, true) then tell = c.cb end end
local function used(...) local items = {}; for _, i in ipairs({ ... }) do table.insert(items, { kind = i[1], app = i[2], start = NOW / 1000 }) end; tell({ t = "capture", items = items }) end
local function event() return S.pill_event and S.pill_event.kind == "capture" and S.pill_event or nil end
local MIC, CAM, REC = { "mic", "Firefox" }, { "camera", "Zoom" }, { "screen", "" }
look("custom"); assert(#S.pill_capture == 0)
used(MIC); assert(event() and #S.pill_capture == 1 and wave(13) == "FF9F0A" and wave(4) == "5.00", "the microphone gets its own light")
NOW += 6000; update(); assert(not event() and #S.pill_capture == 1 and wave(13) == "FF9F0A" and wave(4) == "0.00", "the icon stays, the light fades in its color")
used(MIC, REC); assert(event().color == "#FF453A" and S.pill_capture[1].kind == "screen", "what is new gives the color, the most important comes first")
NOW += 6000; update(); used(REC); assert(not event() and #S.pill_capture == 1, "something ended: no light")
used(REC, CAM); assert(#event().items == 1 and event().items[1].kind == "camera", "the text is about what is new"); used(REC); assert(not event(), "its text goes with it");
used(REC, CAM); used(CAM); assert(event(), "something else ended"); NOW += 6000; update(); used(); assert(#S.pill_capture == 0)
-- a preview neither hides nor repeats what is really in use
used(MIC); NOW += 6000; update(); cmd("test_capture", { kind = "screen" }); assert(event() and S.pill_capture[1].kind == "screen"); cmd("clear_previews"); assert(not event() and S.pill_capture[1].kind == "mic")
put("capture_ignore_apps", "x, firefox"); assert(#S.pill_capture == 0); put("capture_ignore_apps", ""); assert(event() and #S.pill_capture == 1)
put("capture_mic", false); assert(#S.pill_capture == 0 and not event()); put("capture_mic", true); put("capture_pill_enabled", false); assert(#S.pill_capture == 0); used(CAM); assert(not event())
put("capture_pill_enabled", true); used(); NOW += 60000; update(); cmd("test_done"); used(MIC); assert(wave(13) == "30D158", "a finished agent keeps the light"); used(); NOW += 3000; update(); assert(not event(), "over before its turn")
-- what one app starts bit by bit is one message, and another app has its own
do
  NOW += 60000; update(); local kinds = function() local k = {}; for _, i in ipairs(event().items) do table.insert(k, i.kind .. i.app) end; return table.concat(k, " ") end
  used({ "mic", "Meet" }); local seq = event().seq; NOW += 200; update(); used({ "camera", "Meet" }, { "mic", "Meet" }); assert(kinds() == "cameraMeet micMeet" and event().seq ~= seq, "at once")
  used({ "screen", "" }, { "camera", "Meet" }, { "mic", "" }, { "mic", "Meet" }); assert(kinds() == "cameraMeet micMeet"); NOW += 3000; update(); assert(kinds() == "screen mic", "in turn"); NOW += 60000; update()
  used({ "screen", "Meet" }, { "screen", "" }, { "camera", "Meet" }, { "mic", "" }, { "mic", "Meet" }); assert(kinds() == "screenMeet", "only what is new"); used(); assert(not event()); NOW += 60000; update()
end
-- only the marks, for the settings
NOW += 60000; update(); cmd("test_capture", { kind = "mic", quiet = true }); assert(not event() and #S.pill_capture == 1); cmd("clear_previews"); assert(#S.pill_capture == 0)
-- one click ends a recording or a share, and only that one
local MEET = { "screen", "Meet" }; used(REC, MEET, MIC); RUNS = {}; cmd("stop_capture", { kind = "screen", app = "Meet" }); cmd("stop_capture", { kind = "screen", app = "Meet" })
local n, call = 0, nil; for _, c in ipairs(CALLS) do if string.find(c.cmd, "pill-tool stop", 1, true) then n += 1; call = c end end; assert(n == 1 and string.find(call.cmd, "stop Meet", 1, true), "asked once"); assert(S.pill_capture[2].stopping and not S.pill_capture[1].stopping)
call.cb({ exitCode = 0, stdout = "" }); assert(#S.pill_capture == 2 and S.pill_capture[1].app == "" and S.pill_capture[2].kind == "mic", "gone at once")
cmd("stop_capture", { kind = "screen", app = "" }); for _, c in ipairs(CALLS) do if string.find(c.cmd, "pill-tool stop", 1, true) then call = c end end; call.cb({ exitCode = 1, stdout = "The recorder does not stop." }); assert(ran("error The recorder does not stop.") and #S.pill_capture == 2 and not S.pill_capture[1].stopping)
"""),
    "agents": ("service.luau", r"""
local function answer(fast, live)
  for i, c in ipairs(CALLS) do if string.find(c.cmd, "agent-usage.py", 1, true) and (string.find(c.cmd, "--fast", 1, true) ~= nil) == fast then
    table.remove(CALLS, i); c.cb({ exitCode = 0, stdout = { live = live, needsInput = {}, finished = {}, cards = {} } }); return
  end end
  error("no such poll")
end
local function fast(live) NOW += 2000; update(); answer(true, live) end
local function wave(i) local t = {}; for w in string.gmatch(S._wave, "%S+") do table.insert(t, w) end; return t[i] end
local function agent(id, waiting) return { session = id, who = "Claude", family = "claude", project = "p", waiting = waiting } end
local A, B, W = agent("a"), agent("b"), agent("w", true)
-- the slow full scan started first and answers last: it must not bring the old count back
update(); answer(true, { A, B }); fast({ A }); answer(false, { A, B })
assert(S.agents_live.effectiveCount == 1 and S.agents_usage, "an older scan replaced a newer one")
-- an agent that waits is not a working one, and is still there when nothing else is
fast({ A, W }); assert(S.agents_live.effectiveCount == 1 and not S.agents_live.waiting and #S.agents_live.displayItems == 2)
assert(#S.agent_visuals.colors == 1, "the light shows one part per working agent")
local moving = wave(8)
fast({ W }); assert(S.agents_live.effectiveCount == 1 and S.agents_live.waiting and wave(1) == "1")
assert(wave(8) ~= moving, "waiting must look different from working")
look("custom", { anim_waiting = "pulse", strength_working = 70, speed_waiting = 2 }); assert(wave(8) == "1:0.700:2.000", "its own light, and what is not set is like working: " .. wave(8)); look("custom")
fast({ agent("w") }); assert(not S.agents_live.waiting and wave(8) == moving, "the same agent works again")
onIpc("demo-waiting", "2"); assert(S.agents_live.waiting and S.agents_live.effectiveCount == 2 and S.agents_live.displayItems[1].waitingSince and wave(8) ~= moving); onIpc("clear-previews"); assert(not S.agents_live.waiting and wave(8) == moving)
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
noctalia.state.set("pill_lyrics", { active = true, text = "La la la la la la" }); width(); assert(key("pill-lyric"))
noctalia.state.set("agents_live", LIVE); width(); assert(key("pill-count") and key("pill-agent-brand-openai") and not key("pill-lyric"))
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
-- it starts to wait: said in words whatever the text for work is, again for the first seconds
NOW += 6000; width(); noctalia.state.set("agents_live", { count = 1, waiting = true, displayItems = { { session = "y", who = "Claude Code", waiting = true } } })
width(); assert(key("pill-status").props.text == "Waiting", "the wait state is not shown")
noctalia.state.set("agents_live", { count = 1, waiting = true, displayItems = { { session = "y", who = "Claude Code", project = "shop", waiting = true } } }); onHover(true); width(); assert(key("fly-1") and key("under-1"), "waiting agents spread too"); onHover(false); width(); assert(key("pill-clock") and not key("fly-1"), "its 5 s are over")
look("custom", { anim_waiting = "none" }); assert(key("pill").props.border, "no light: the pill keeps its own border")
-- how long it waits, not how long ago it started; under its dot too
noctalia.state.set("agents_live", { count = 1, waiting = true, displayItems = { { session = "y", who = "Claude Code", project = "shop", waiting = true, start = NOW / 1000 - 7200, waitingSince = NOW / 1000 - 184 } } })
look("custom", { text_waiting = { left = { "icons" }, center = { "status" }, right = { "elapsed" } } }); width(); assert(key("pill-status").props.text == "Waiting" and string.match(key("pill-elapsed").props.text, "^3m"), key("pill-elapsed").props.text)
onHover(true); width(); assert(key("under-1").children[1].props.text == "3m"); put("hover_dots", "project"); width(); assert(key("under-1").children[1].props.text == "shop", "like working agents"); put("hover_dots_waiting", "off"); width(); assert(key("pill-project") and key("pill-elapsed") and not key("fly-1"), "until it has its own"); put("hover_dots_waiting", nil); put("hover_dots", nil); onHover(false); width()
look("custom"); noctalia.state.set("agents_live", { count = 0 })
noctalia.state.set("pill_event", { kind = "connection", seq = 1, glyph = "wifi", up = false, message = "Home Wi-Fi 5G", color = "#06B6D4", expiresAtMs = NOW + 1e6 })
local cw = width()
assert(cw > idle, `connection {cw} vs idle {idle}`); assert(key("pill-message") and not key("pill-clock"), "connection text"); assert(key("pill-state").props.name == "plug-connected-x", "connection state")
look("minimal"); width(); assert(key("pill-icon") and key("pill-state") and not key("pill-message"), "minimal: icons only")
look("custom")
noctalia.state.set("pill_event", { kind = "notification", seq = 2, glyph = "bell", message = "Hi", color = "#06B6D4", expiresAtMs = NOW + 1e6 })
assert(not ran("msg status")); width(); onClick(); assert(S.service_cmd.action == "open_message")
-- full message: only when no panel is open
local open = false
noctalia.runAsync = function(a, cb) table.insert(RUNS, table.concat(a, " ")); if cb and a[3] == "status" then cb({ exitCode = 0, stdout = { panelOpen = open } }) end; return true end
local function full(seq, body) noctalia.state.set("pill_event", { kind = "notification", seq = seq, full = true, glyph = "bell", message = "Hi", body = body, color = "#06B6D4", expiresAtMs = NOW + 1e6 }) end
full(3, "short"); assert(ran("toggle msereda07/vorsshell:message_s")); NOW += 1000; full(4, string.rep("x", 100)); assert(ran("toggle msereda07/vorsshell:message_m"))
RUNS = {}; open = true; NOW += 1000; full(5, "short"); assert(not ran("toggle"), "never close a panel the user has open")
-- the whole message on hover: opens once, stays while the pointer is on the pill or on the panel over it, then closes
local function msg(seq, more) local e = { kind = "notification", seq = seq, long = true, glyph = "bell", app = "Chat", title = "Alex", message = "Alex: Hi", body = "Hi", color = "#06B6D4", expiresAtMs = NOW + 1e6 }; for k, v in pairs(more or {}) do e[k] = v end; NOW += 1000; RUNS = {}; noctalia.state.set("pill_event", e) end
local function count(s) local n = 0; for _, r in ipairs(RUNS) do if string.find(r, s, 1, true) then n += 1 end end return n end
local function panelIs(on) open = on; noctalia.state.set("pill_message_open", on); if not on then noctalia.state.set("pill_message_pointer", false) end end
open = false; look("custom"); put("hover_size", "expand"); msg(6); onHover(true); width(); assert(count("toggle") == 0 and key("pill-fulltext"), "off: the hover text"); onHover(false); width()
put("hover_size", "full"); msg(7); onHover(true); NOW += 40; update(); assert(count("toggle") == 0, "not when only crossing"); width(); assert(count("toggle msereda07/vorsshell:message_s") == 1 and not key("pill-fulltext"))
panelIs(true); onHover(false); noctalia.state.set("pill_message_pointer", true); width(); assert(S.pill_message_close == nil and S.service_cmd.action == "hold_message" and S.service_cmd.args.on, "it covers the pill: not left yet")
noctalia.state.set("pill_message_pointer", false); NOW += 100; update(); assert(S.pill_message_close == nil); width(); assert(S.pill_message_close and not S.service_cmd.args.on and count("toggle") == 1, "left")
panelIs(false); NOW += 1000; onHover(true); width(); assert(count("toggle") == 2, "again"); panelIs(true); panelIs(false); onHover(false); width()
-- opened on arrival: the pointer neither toggles it again nor closes it
S.pill_message_close = nil; onHover(true); width(); msg(8, { full = true }); update(); panelIs(true); width(); assert(count("toggle") == 1, "arrived under the pointer: " .. count("toggle")); onHover(false); width(); assert(count("toggle") == 1 and S.pill_message_close == nil, "opened on arrival: " .. count("toggle") .. tostring(S.pill_message_close)); panelIs(false)
-- another panel is open, or there is nothing more to read: the hover text
open = true; msg(9); onHover(true); width(); assert(count("toggle") == 0 and count("msg status") == 1 and key("pill-fulltext"), "in the way"); onHover(false); width(); open = false
msg(10, { long = false, body = "" }); onHover(true); width(); assert(count("msg status") == 0 and text("Hi"), "nothing more to read"); onHover(false); width()
look("custom", { text_notification = { left = {}, center = { "icon", "app", "sender" }, right = {} } }); msg(11); width(); assert(key("pill-sender").props.text == "Alex" and key("pill-app") and not text("Hi")); msg(12, { title = "Chat" }); width(); assert(not key("pill-sender"), "the app twice")
-- hover: stats grow out of the text, the way back starts from wherever it is, crossing does nothing
STATS = { cpu = { tempC = 51.6, usagePercent = 12 }, ram = { usagePercent = 40 } }; noctalia.systemStats = function() return STATS end
noctalia.state.set("pill_event", nil); noctalia.state.set("agents_live", { count = 0 }); noctalia.state.set("agents_usage", { cards = { { today = { cost = 3.5, tokens = 2e6 }, windows = { { used = 71 }, { used = 20 } } } } })
look("custom"); local rest = width(); onHover(true); NOW += 40; update(); onHover(false); assert(width() == rest and key("pill-clock"), "only crossing")
assert(TOOLTIP == nil, "no tooltip next to the hover text"); put("hover", false); onHover(true); assert(width() == rest and TOOLTIP, "hover off"); put("hover", true)
assert(width() > rest and key("pill-cpu").children[2].props.text == "52°" and key("pill-cost").props.text == "$3.50" and key("pill-date") and not key("pill-clock"))
onHover(false); assert(width() == rest and key("pill-clock") and not key("pill-cost"))
local function lane(k) local n = find(function(n) return n.props.key and string.find(n.props.key, "lane-", 1, true) ~= nil and find(function(c) return c.props.key == k end, n) ~= nil end); return n and n.props end
for _, how in ipairs({ "updown", "slide", "sides", "vanish" }) do
  put("transition", how); width(); onHover(true)
  local pos, w = { 0, 1 }, rest
  for i = 1, 60 do
    if i == 12 then onHover(false) elseif i == 24 then onHover(true) end -- turn around on the way
    NOW += 16; update()
    local l = assert(lane("pill-clock") or lane("pill-date")); local c = lane("pill-clock")
    if c then
      local now = { c.translateX, c.opacity }
      assert(math.abs(now[1] - pos[1]) < 14 and math.abs(now[2] - pos[2]) < 0.25, how .. " jumps at " .. i .. ": " .. now[2] .. " " .. pos[2]); pos = now
    end
    assert(math.abs(key("pill").props.width - w) < 26, how .. " width jumps at " .. i); w = key("pill").props.width
  end
  assert(not key("pill-clock") and lane("pill-date").opacity == 1 and lane("pill-date").translateX == 0, how); onHover(false); width()
end
put("transition", "updown")
-- stay inside: same width, and only what fits
put("hover_size", "fit"); put("idle_width", 100); rest = width(); onHover(true); assert(width() == rest and key("pill-cpu") and not key("pill-cost"), "fit"); onHover(false); put("hover_size", "expand"); width()
-- the dots fly from where they are to their place and get a word
local three = {}; for i, who in ipairs({ "Claude Code", "Codex", "Agent" }) do three[i] = { session = "s" .. i, who = who, color = "#11223" .. i, start = NOW / 1000 - 200 * i } end
look("custom", { text_working = { left = { "dots" }, center = { "clock" }, right = { "count" } }, seconds_working = 5 }); noctalia.state.set("agents_live", { count = 3, displayItems = three }); width()
NOW += 9000; width(); assert(key("pill-clock") and not key("pill-dots"), "text is over"); onHover(true); width(); assert(key("fly-1"), "hover asks for it again"); onHover(false); width()
look("custom", { text_working = { left = { "dots" }, center = { "clock" }, right = { "count" } } }); width(); assert(key("pill-dots").props.opacity == 1)
onHover(true); NOW += 100; update(); assert(key("pill-dots").props.opacity == 0 and key("fly-2").props.translateX + 6 == 14 + 9 and key("fly-2").props.translateY == 14.5, "start where the dots are")
width(); assert(not key("pill-dots") and key("under-1").children[1].props.text == "3m" and key("under-3").children[1].props.text == "10m" and key("fly-3").props.translateX + 12 > key("pill").props.width * 0.7 and key("fly-1").props.translateY < 10)
put("hover_dots", "name"); width(); assert(key("under-1").children[1].props.text == "Claude");
-- the project slides out of its dot, the time stands under the project
for i, p in ipairs({ "shop", "a-very-long-project-name-that-never-fits", "" }) do three[i].project = p end
put("hover_dots", "project_time"); onHover(false); width(); onHover(true); NOW += 100; update(); assert(key("from-1").props.opacity == 0 and key("from-1").children[1].props.translateX < -20, "still inside the dot")
local slid = key("from-1").children[1].props.translateX
for _ = 1, 40 do NOW += 16; update(); local x = key("from-1").children[1].props.translateX; assert(x >= slid and math.abs(key("from-1").props.translateX - key("fly-1").props.translateX - 10) < 0.01, "stays at its dot, never turns back"); slid = x end
width(); local from2, col = key("from-2"), key("under-2").props.width; assert(slid == 0 and key("from-1").props.opacity == 1 and key("from-1").children[1].props.text == "shop" and key("under-1").children[1].props.text == "3m" and key("from-3").children[1].props.text == "Agent")
assert(from2.children[1].props.maxWidth < col - 10 and key("pill").props.width <= 360, "long names are cut"); assert(key("under-1").props.translateX == key("from-1").props.translateX - 8, "lined up")
put("hover_dots", "off"); width(); assert(not key("from-1") and key("pill-names") and key("pill-elapsed") and not key("fly-1")); put("hover_dots", "time")
for i = 4, 12 do three[i] = { session = "s" .. i, who = "Agent" } end; noctalia.state.set("agents_live", { count = 12, displayItems = three }); width(); assert(key("under-7").children[1].props.text == "+6" and not key("fly-7") and key("pill").props.width <= 360)
-- a message says it in full and stays while the pointer is on it
S.service_cmd = nil; noctalia.state.set("pill_event", { kind = "notification", seq = 20, glyph = "bell", app = "Chat", title = "Alex", body = string.rep("word ", 20), message = "Alex: word", color = "#06B6D4", expiresAtMs = NOW + 1e6 })
width(); assert(S.service_cmd.action == "hold_message" and S.service_cmd.args.on and key("pill-fulltext").props.maxLines == 2 and key("pill-app").props.text == "Chat")
onHover(false); width(); assert(S.service_cmd.args.on == false and key("pill-message")); noctalia.state.set("agents_live", { count = 0 }); noctalia.state.set("pill_event", nil); width()
-- in use: a mark at the side the user chose, with every text, and it stays while the texts change
look("custom"); put("hover_size", "expand"); local empty = width(); local REC, MEET, MIC = { kind = "screen", app = "", start = NOW / 1000 - 3725 }, { kind = "screen", app = "Meet", start = NOW / 1000 }, { kind = "mic", app = "Firefox", start = NOW / 1000 - 60 }
local function mark(k) local m = key("mark-" .. k); return m and m.children[1].props, m and m.children[2] and m.children[2].props.text, m and m.props end
local function sides() return key("marks-left") ~= nil, key("marks-right") ~= nil end
noctalia.state.set("pill_capture", { MIC }); assert(width() == empty and key("pill-clock") and mark("mic").color == "#FF9F0A" and not select(2, mark("mic")) and key("pill").props.border and select(2, sides()) and not sides(), "room enough")
local row = key("marks-right").props; assert(row.translateX + row.width == empty and row.translateY == -key("pill").props.height, "at the edge")
noctalia.state.set("pill_capture", { REC, MIC }); local wide = width(); assert(wide > empty and string.match(select(2, mark("screen-")), "^1:02:%d%d$"), select(2, mark("screen-")))
look("custom", { side_screen = "left", mark_mic = "app" }); assert(width() > wide and sides() and select(2, sides()) and select(2, mark("mic")) == "Firefox" and key("pill-text").props.translateX > 60, "left and right")
look("custom", { mark_screen = "none", mark_mic = "dot" }); width(); assert(not mark("screen-") and mark("mic").name == "circle-filled"); look("custom", { mark_mic = "name" }); width(); assert(select(2, mark("mic")) == "Microphone"); look("custom")
noctalia.state.set("agents_live", LIVE); width(); assert(key("pill-count") and mark("screen-"), "with other texts too"); noctalia.state.set("agents_live", { count = 0 }); width()
noctalia.state.set("pill_event", { kind = "capture", seq = 30, items = { MIC }, color = "#FF9F0A", expiresAtMs = NOW + 1e6 }); NOW += 100; update(); assert(mark("mic") and mark("screen-") and key("marks-right").props.opacity == 1, "the marks do not take part in the swap"); width()
assert(key("pill-message").props.text == "Microphone" and not key("pill-capture-mic") and mark("mic").color == "#FF9F0A" and not key("pill-clock") and not key("pill").props.border, "the icon once, at its side"); look("custom", { mark_mic = "none" }); width(); assert(key("pill-capture-mic").props.color == "#F8FAFC", "on the light"); look("custom"); noctalia.state.set("pill_event", nil); width()
-- what a click can end is a button: with the pointer on the pill it gets a pill of its own
assert(mark("screen-").name == "player-record-filled" and select(3, mark("screen-")).border == "#FF453A00"); onHover(true); width(); assert(mark("screen-").name == "player-stop-filled" and select(3, mark("screen-")).border == "#FF453AB3" and select(3, mark("mic")).border == "#FF9F0A00" and not select(3, mark("mic")).onClick)
assert(key("pill-cost") and not key("pill-message") and S.capture_card.output == "DP-1" and not S.capture_card.pointed, "what is in use is in the list below")
local at = width(); onHover(false); select(3, mark("screen-")).onHover("true"); assert(S.capture_card.pointed == "mark-screen-"); assert(width() == at and key("pill-cost") and select(3, mark("screen-")).fill == "#FF453A80", "on the button: nothing moves"); select(3, mark("screen-")).onHover("false"); assert(width() == wide and key("pill-clock") and mark("screen-").name == "player-record-filled" and not S.capture_card)
noctalia.state.set("capture_card", { output = "HDMI-1" }); onHover(true); width(); noctalia.state.set("capture_card", { output = "HDMI-1" }); onHover(false); width(); assert(S.capture_card, "leaves the list of another monitor alone"); noctalia.state.set("capture_card", nil)
onHover(true); NOW += 40; update(); onHover(false); select(3, mark("screen-")).onHover("true"); assert(width() == wide and key("pill-clock") and mark("screen-").name == "player-stop-filled", "straight to the button: the pill must not grow away from under it")
select(3, mark("screen-")).onClick(); assert(S.service_cmd.action == "stop_capture" and S.service_cmd.args.kind == "screen" and S.service_cmd.args.app == ""); REC.stopping = true; noctalia.state.set("pill_capture", { REC, MIC }); assert(select(3, mark("screen-")).opacity == 0.4 and mark("screen-").name == "player-record-filled")
REC.stopping = nil; noctalia.state.set("pill_capture", { MIC }); width(); noctalia.state.set("pill_capture", { REC, MIC }); assert(width() == wide and mark("screen-").name == "player-record-filled", "the button went away from under the pointer")
noctalia.state.set("pill_capture", { REC, MEET, MIC }); width(); select(3, mark("screen-Meet")).onClick(); assert(S.service_cmd.args.app == "Meet" and mark("screen-Meet").name == "screen-share" and mark("screen-"), "each has its own")
-- the camera and the microphone of an app that records or shares are in its mark; those of others are not
do
  local own = { kind = "mic", app = "Meet", start = NOW / 1000 }; local cam = { kind = "camera", app = "Meet", start = NOW / 1000 }
  noctalia.state.set("pill_capture", { MEET, cam, own }); local w = width(); local m = key("mark-screen-Meet"); assert(#m.children == 4 and m.children[3].props.color == "#30D158" and m.children[4].props.name == "microphone" and not mark("mic") and not mark("camera"), "one mark")
  noctalia.state.set("pill_capture", { MEET, cam, own, MIC }); assert(width() > w and mark("mic") and #key("mark-screen-Meet").children == 4, "another app's microphone has its own")
  look("custom", { mark_camera = "none", mark_mic = "dot" }); noctalia.state.set("pill_capture", { MEET, cam, own }); width(); m = key("mark-screen-Meet"); assert(#m.children == 3 and m.children[3].props.name == "circle-filled", "each keeps its look")
  look("custom", { mark_screen = "none" }); width(); assert(not key("mark-screen-Meet") and mark("mic") and mark("camera")); look("custom"); noctalia.state.set("pill_capture", { REC, MEET, MIC }); width()
end
put("hover_size", "fit"); onHover(true); width(); onHover(false); put("hover_size", "expand"); width(); VERTICAL = true; update(); assert(find(function(n) return n.props.name == "player-record-filled" end)); VERTICAL = false
put("hover", false); update(); assert(TOOLTIP); onHover(true); width(); assert(mark("screen-").name == "player-stop-filled", "also without the hover text"); onHover(false); put("hover", true); noctalia.state.set("pill_capture", { MEET }); onHover(true); width(); assert(S.capture_card); noctalia.state.set("pill_event", { kind = "notification", seq = 31, glyph = "bell", message = "Hi", color = "#06B6D4", expiresAtMs = NOW + 1e6 }); width(); assert(not S.capture_card, "a message opens there"); noctalia.state.set("pill_event", nil); onHover(false); width()
noctalia.state.set("pill_capture", {}); NOW += 16; update(); NOW += 60; update(); assert(key("marks-right") and key("marks-right").props.opacity < 1, "fades"); assert(width() == empty and not key("marks-right"))
-- a click opens the tab of the part it hits; the pill does not hear of the pointer on a part, and a click there is still its own
do
  local CC; local real = noctalia.togglePanelWithContext; noctalia.togglePanelWithContext = function(id, tab) assert(id == "control-center"); CC = tab end
  local function click(id) onHover(false); local p = key("part-" .. id); assert(p and p.props.onHover and not p.props.onClick, id); p.props.onHover("true"); CC = nil; RUNS = {}; onClick(); p.props.onHover("false") end
  STATS.net = { rxBytesPerSec = 1e6, txBytesPerSec = 1e3 }
  -- the host gives the pointer to the topmost lane there, whatever that has under it
  local function lanesApart(l, r) l, r = key("lane-" .. l) or key("lane-" .. l .. "-b"), key("lane-" .. r) or key("lane-" .. r .. "-b"); return l.props.translateX + l.props.width <= r.props.translateX end
  for _, c in ipairs({ { "longdate" }, {} }) do look("custom", { hover_idle = { left = { "limit" }, center = c, right = { "cpu" } } }); onHover(true); width(); assert(lanesApart("left", "right"), "the lanes cover each other"); local mid, right = key("lane-center") or key("lane-center-b"), key("lane-right") or key("lane-right-b"); assert(#c == 0 or (mid.props.translateY > right.props.translateY and right.props.translateX > key("pill").props.width / 2), "the center is not free"); onHover(false); width() end
  look("custom", { hover_idle = { left = { "limit" }, center = { "longdate" }, right = { "cpu", "agenda", "down", "music" } } }); put("max_width", 520); width()
  click("clock"); assert(CC == "calendar"); onHover(true); width()
  local seq = S.hub_requested_tab and S.hub_requested_tab.seq or 0
  click("cpu"); assert(S.hub_requested_tab.tab == "system" and S.hub_requested_tab.seq > seq and ran("toggle msereda07/vorsshell:hub") and not CC); click("limit"); assert(S.hub_requested_tab.tab == "agents")
  click("longdate"); assert(CC == "calendar"); click("agenda"); assert(CC == "calendar" and #key("part-agenda").children == 2, "icon and text are one part"); click("down"); assert(CC == "network"); click("music"); assert(CC == "media")
  -- it holds the hover text, and when it goes the next click is the pill's own again
  key("part-agenda").props.onHover("true"); width(); assert(key("part-agenda"), "still on the pill"); key("part-agenda").props.onHover("false"); width(); assert(key("part-clock") and not key("part-agenda"))
  seq = S.hub_requested_tab.seq; CC = nil; RUNS = {}; onClick(); assert(ran("toggle msereda07/vorsshell:hub") and not CC and S.hub_requested_tab.seq == seq, "next to the parts")
  -- the clock next to working agents, the agents themselves, and a connection
  noctalia.state.set("agents_live", LIVE); width(); click("clock"); assert(CC == "calendar"); assert(key("part-count") and not key("part-count").props.onHover); CC = nil; onClick(); assert(not CC and S.hub_requested_tab.tab == "agents"); noctalia.state.set("agents_live", { count = 0 })
  for kind, tab in pairs({ bluetooth = "bluetooth", wifi = "network" }) do noctalia.state.set("pill_event", { kind = "connection", id = kind .. "/x", seq = if kind == "wifi" then 40 else 41, glyph = "wifi", up = true, message = "x", color = "#06B6D4", expiresAtMs = NOW + 1e6 }); width(); CC = nil; onClick(); assert(CC == tab, kind) end
  noctalia.state.set("pill_event", nil); noctalia.togglePanelWithContext = real; put("max_width", 360); look("custom"); width()
end
-- the service ends a message; the pill does not show the clock before the next one
noctalia.state.set("pill_event", { kind = "notification", seq = 40, glyph = "bell", message = "Hi", color = "#06B6D4", expiresAtMs = NOW + 1000 }); NOW += 1500; update(); assert(key("pill-message")); NOW += 2000; width(); assert(key("pill-clock"), "but it does not stay forever"); noctalia.state.set("pill_event", nil); width()
VERTICAL = true; update(); VERTICAL = false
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
-- the pointer: on any part of it, until it is on none
assert(S.pill_message_open); key("msg-edge").props.onHover("true"); assert(S.pill_message_pointer and key("msg-edge").props.width == 380); key("msg-content").props.onHover("true"); key("msg-edge").props.onHover("false"); assert(S.pill_message_pointer, "only moved on"); key("msg-content").props.onHover("false"); assert(S.pill_message_pointer == false)
assert(not key("msg-scroll")); noctalia.state.set("pill_event", ev(string.rep("hello ", 90))); assert(key("msg-scroll") and key("msg-body").props.maxLines > 20, "all of it can be read"); assert(key("msg-text").props.onHover and key("msg-bar").props.onHover and key("msg-root").props.align == "start", "a scroll area reports no pointer by itself"); put("panel_glow", false); noctalia.state.set("pill_event", ev("no glow")); assert(key("msg-edge") and not key("msg-glow-stream"))
-- until the panel is fully out, the pointer is on the edge layer only
key("msg-edge").props.onClick(); assert(S.service_cmd.action == "open_message" and closed == 1, "a quick click"); S.service_cmd = nil; closed = 0
key("msg-content").props.onClick(); assert(S.service_cmd.action == "open_message" and closed == 1)
NOW += 6000; update(); assert(closed == 2, "closes itself")
noctalia.state.set("pill_message_close", 1); assert(closed == 3); onClose(); assert(S.pill_message_open == false and S.pill_message_pointer == false); noctalia.state.set("pill_message_close", 2); assert(closed == 3)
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
  key("rail-btn-" .. id).props.onClick(); assert(key("hub-scroll-" .. id .. (if id == "shelf" then "-items" else "")), id); update()
end
key("rail-btn-gaming").props.onClick(); assert(text("Gaming Mode") and not key("ka-toggle"))
for _, old in ipairs({ "sound", "windows", "clipboard", "nope" }) do goTab(old) end; assert(key("hub-scroll-gaming"))
goTab("tools"); assert(key("hub-scroll-ports"))
-- Settings: a change is saved without Noctalia's config, which would reload the plugin and close the panel
key("rail-btn-settings").props.onClick(); assert(key("hub-scroll-settings-pill") and key("set-open_as") and key("hub-title-0").props.text == "VorsShell" and key("hub-title-1").props.text == "· Settings" and key("hub-hdr-close") and not key("hub-glow-toggle"))
key("set-open_as").props.onChange(2); assert(FILE.open_as == "float" and not ran("config-set"))
local function mine() return FILE.styles[FILE.style] end
local function frames(ms) for _ = 1, ms / 16 do if FRAMES then NOW += 16; onFrameTick("16") end end return key("island").props.width end
local function wait(ms) for _ = 1, ms / 1000 do NOW += 1000; update(); frames(900) end end
local function options(k) return key(k).props.options end
local function pick(k, label) local i = table.find(options(k), label); assert(i, k .. " has no " .. label); key(k).props.onChange(i - 1) end
local function picked(k) local p = key(k).props; return p.options[p.selectedIndex + 1] end
wait(9000); local rest = frames(100); assert(key("pill-clock") and rest == 112 and not FRAMES, "starts as the clock")
key("style-minimal").props.onClick(); assert(FILE.style == "minimal" and not key("style-reset") and S.service_cmd.action == "demo_working", "a style shows its light")
-- one row per event in every card, and a click on its name shows it for a while
for _, c in ipairs({ "anim", "text", "hover" }) do for _, e in ipairs({ "idle", "working", "waiting", "input", "finish", "notification", "connection", "capture" }) do assert(key("show-" .. c .. "_" .. e) or (c == "anim" and e == "idle"), c .. e) end end
key("show-anim_connection").props.onClick(); assert(S.service_cmd.action == "test_connection"); frames(900); assert(key("pill-icon") and key("row-anim_connection").props.fill == "primary/0.10"); wait(9000); assert(key("pill-clock") and S.service_cmd.action == "clear_previews" and not FRAMES, "and then the clock again")
-- the preview is over a moment before the next tick ends it: Noctalia disables a panel that fails five times
key("show-anim_connection").props.onClick(); frames(900); NOW += 9000; noctalia.state.set("agents_live", LIVE); assert(key("pill-clock") and S.service_cmd.action == "test_connection"); frames(100); wait(2000); assert(S.service_cmd.action == "clear_previews")
-- a message: just the app, app and sender, compact, expanded or none; expanded keeps the parts
local L = "layout-text_notification"
assert(picked(L) == "Expanded" and not key("open-text_notification"), "the Minimal style's default"); pick(L, "App and sender"); assert(picked(L) == "App and sender" and mine().full_message == false and #mine().text_notification.center == 3)
pick(L, "Expanded"); assert(mine().full_message == true and picked(L) == "Expanded"); frames(900); assert(key("island").props.height == 124 and key("island").props.width == 380 and text("half past twelve") and key("hub-title-0").props.opacity == 0 and key("hub-pinned").props.opacity < 0.4, "opens in the island, over the page"); NOW += 9000; update(); frames(60); assert(key("island").props.height > 36 and text("half past twelve"), "keeps its text while it closes"); wait(9000); assert(key("island").props.height == 36 and key("hub-title-0").props.opacity == 1 and key("hub-pinned").props.opacity == 1)
pick(L, "Off"); assert(FILE.notif_pill_enabled == false and picked(L) == "Off" and not key("show-anim_notification") and not key("show-hover_notification")); pick(L, "Compact"); assert(FILE.notif_pill_enabled and picked(L) == "Compact" and key("show-anim_notification"))
key("style-apple").props.onClick(); assert(#options("set-anim_notification") == 8)
key("set-anim_notification").props.onChange(0); assert(FILE.styles.apple.anim_notification == "pulse" and key("style-reset"), "pulse is first in the shared list"); wait(9000)
-- the parts open under the row, one row at a time, and stay in the island while they are open
assert(not key("item-icons")); key("open-text_working").props.onClick(); wait(9000); assert(key("details-text_working") and key("item-icons") and key("pill-agent-asterisk"), "still shown")
key("lane-drop-center").props.onDrop("clock", "center|"); assert(mine().text_working.center[1] == "clock" and #mine().text_working.right == 0)
key("add-left").props.onClick(); key("pick-threads").props.onClick(); assert(table.concat(mine().text_working.left, ",") == "icons,threads" and picked("layout-text_working") == "Your own")
key("gap-left-icons").props.onDrop("threads", "left|icons"); assert(table.concat(mine().text_working.left, ",") == "threads,icons")
key("remove-threads").props.onClick(); assert(table.concat(mine().text_working.left, ",") == "icons")
pick("layout-text_working", "Thread names"); assert(mine().text_working.center[1] == "threads" and key("item-threads")); pick("layout-text_working", "Your own"); assert(mine().text_working.center[1] == "threads", "starts from what is there")
key("style-google").props.onClick(); assert(not key("item-threads") and picked("layout-text_working") == "Clock in the center"); key("style-apple").props.onClick(); assert(picked("layout-text_working") == "Thread names", "changes are kept per style")
key("open-text_working").props.onClick(); key("open-anim_working").props.onClick(); assert(not key("details-text_working") and key("set-color_mode") and key("set-speed_working") and not key("set-speed_input")); wait(9000); assert(S.service_cmd.action == "demo_working", "the light stays on while it is tuned"); key("set-anim_working").props.onChange(1); assert(S.service_cmd.action == "demo_working"); key("open-anim_working").props.onClick(); wait(9000); assert(S.service_cmd.action == "clear_previews")
key("set-seconds_working").props.onChange(6); assert(mine().seconds_working == nil); key("set-seconds_working").props.onDragEnd(); assert(mine().seconds_working == 6); wait(12000)
-- the island follows a slider while it is held, and goes back after a moment
key("set-max_width").props.onChange(520); assert(FILE.max_width == nil and S.pill_peek.maxWidth == 520, "peek"); assert(frames(800) == 520, "held"); assert(key("hub-title-0").props.opacity == 0 and key("hub-title-1").props.opacity == 0, "the title makes room")
key("set-max_width").props.onDragEnd(); local held = frames(800); assert(FILE.max_width == 520 and held == 520, held); held = frames(1600); assert(held == rest and not FRAMES and key("hub-title-1").props.opacity == 1, held .. " " .. rest)
key("set-idle_width").props.onChange(260); local iw = frames(800); assert(iw == 260, iw); key("set-idle_width").props.onDragEnd(); frames(3000)
put("idle_width", 112); put("max_width", 360)
-- hover: two ways to grow, and the clock has more to say
STATS = { cpu = { tempC = 51.6, usagePercent = 12 }, ram = { usagePercent = 40 }, gpu = { tempC = 44 }, net = { rxBytesPerSec = 1.25e6, txBytesPerSec = 3e4 } }; noctalia.systemStats = function() return STATS end
local GPU; noctalia.setGpuMonitoring = function(v) GPU = v end
noctalia.state.set("agents_usage", { cards = USAGE.cards, finished = { { who = "Codex", project = "api", ["end"] = NOW / 1000 - 600 } } })
key("show-hover_idle").props.onClick(); frames(900); assert(key("pill-cpu") and key("pill-date") and S.pill_peek.hover == true); wait(8000); assert(key("pill-clock") and not key("pill-cpu"))
key("island-pointer").props.onHover("true"); frames(900); assert(key("pill-cpu"), "points at the island itself"); key("island-pointer").props.onHover("false"); frames(900)
pick("layout-hover_idle", "Network"); frames(900); assert(key("pill-down").children[2].props.text == "1.2 MB/s" and key("pill-up").children[2].props.text == "30 KB/s" and not GPU)
pick("layout-hover_idle", "Last agent"); frames(900); assert(text("api · 10m ago")); pick("layout-hover_idle", "Music"); frames(900); assert(text("Nothing playing"))
noctalia.mediaPlayer = function() return { title = "Song", artists = { "Band" }, status = "Playing" } end; update(); assert(text("Band – Song"))
noctalia.calendarEvents = function() return { { title = "Late", startMs = NOW + 9e6, endMs = NOW + 9.9e6 }, { title = "Trip", allDay = true, startMs = NOW, endMs = NOW + 9e7 }, { title = "Standup", startMs = NOW + 3e6, endMs = NOW + 4e6 }, { title = "Gone", startMs = NOW - 9e6, endMs = NOW - 8e6 } } end
pick("layout-hover_idle", "Next event"); frames(900); assert(text("Standup · 50m") and not text("Gone"), "the next one, and how soon")
do local all = noctalia.calendarEvents; noctalia.calendarEvents = function() return { { title = "Today", allDay = true, startMs = NOW - 1e7, endMs = NOW + 7e7 }, { title = "Far", startMs = NOW + 11 * 864e5, endMs = NOW + 12 * 864e5 }, { title = "Holiday", allDay = true, startMs = NOW + 8.4 * 864e5, endMs = NOW + 9.4 * 864e5 } } end
update(); frames(900); assert(text("Holiday · 8d"), "all-day and more than a week away"); noctalia.calendarEvents = all; update(); frames(900) end
for _, l in ipairs(options("layout-hover_idle")) do if l ~= "Your own" then pick("layout-hover_idle", l); frames(700) end end; wait(8000)
key("open-hover_idle").props.onClick(); key("add-left").props.onClick(); key("pick-gpu").props.onClick(); assert(key("pill-gpu").children[2].props.text == "44°"); key("open-hover_idle").props.onClick(); onOpen(""); assert(GPU == true, "asks for the GPU only when it is shown")
assert(text("The whole message") and not key("layout-hover_notification")); key("show-hover_notification").props.onClick(); frames(900); assert(key("island").props.height == 124, "full is the default"); wait(8000)
key("set-hover_size").props.onChange(1); assert(FILE.hover_size == "expand" and key("layout-hover_notification")); key("show-hover_notification").props.onClick(); frames(900); assert(key("island").props.height == 36 and key("island").props.width > 200 and key("pill-fulltext"), "sideways"); wait(8000)
key("set-hover_size").props.onChange(0); assert(FILE.hover_size == "fit"); frames(900); assert(key("island").props.width == rest and not key("pill-clock"), "inside"); key("set-hover_size").props.onChange(2); assert(S.service_cmd.action == "test_notification"); wait(8000)
-- the dots of working agents are choices like the others
assert(picked("layout-hover_working") == "Dots with times" and not key("open-hover_working")); pick("layout-hover_working", "Dots, project and time"); frames(900); assert(FILE.hover_dots == "project_time" and key("from-1")); pick("layout-hover_working", "Agent usage"); frames(900); assert(FILE.hover_dots == "off" and key("pill-limit") and key("open-hover_working")); pick("layout-hover_working", "Dots with times"); assert(FILE.hover_dots == "time"); wait(9000)
-- an agent that waits has its own text, light and hover
pick("layout-text_waiting", "Status and wait time"); assert(mine().text_waiting.right[1] == "elapsed" and S.service_cmd.action == "demo_working" and S.service_cmd.args.waiting); frames(900); assert(key("pill-status").props.text == "Waiting" and key("pill-elapsed"))
key("open-text_waiting").props.onClick(); assert(text("Wait time") and not text("Time spent")); key("open-text_waiting").props.onClick(); key("open-anim_waiting").props.onClick(); assert(key("set-speed_waiting") and not key("set-color_mode")); key("open-anim_waiting").props.onClick()
pick("layout-hover_waiting", "Who and how long"); assert(FILE.hover_dots_waiting == "off" and FILE.hover_dots == "time"); pick("layout-hover_waiting", "Dots with agents"); assert(FILE.hover_dots_waiting == "name"); wait(9000)
key("open-anim_capture").props.onClick(); assert(S.service_cmd.action == "test_capture" and text("Camera, Microphone")); key("set-color_screen").props.onClick(); assert(mine().color_screen == "#112233" and S.service_cmd.args.kind == "screen"); frames(900); assert(text("Recording") and key("mark-screen-")); key("open-anim_capture").props.onClick(); wait(20000); assert(S.service_cmd.action == "clear_previews" and not key("marks-right"))
-- the marks: a row for each, shown next to the clock while it is changed, as a button under the pointer
key("set-side_mic").props.onChange(0); assert(mine().side_mic == "left" and S.service_cmd.args.kind == "mic" and S.service_cmd.args.quiet); frames(900); assert(key("marks-left") and key("mark-mic") and key("pill-clock") and key("row-mark_mic").props.fill == "primary/0.10")
pick("set-mark_mic", "Icon and app"); frames(900); assert(mine().mark_mic == "app" and text("Firefox")); pick("set-mark_screen", "Icon and name"); frames(900); assert(key("mark-screen-") and not key("mark-mic") and key("mark-screen-").children[1].props.name == "player-record-filled"); key("island-pointer").props.onHover("true"); frames(900); assert(key("mark-screen-").children[1].props.name == "player-stop-filled"); key("island-pointer").props.onHover("false"); wait(20000); assert(not key("marks-right"))
key("set-min_seconds").props.onChange(5); key("set-min_seconds").props.onDragEnd(); assert(FILE.min_seconds == 5)
key("set-transition").props.onChange(2); assert(S.pill_peek.hover == "flip"); frames(700); assert(not key("pill-clock"), "shows the change"); frames(3000); assert(not FRAMES)
key("set-hover").props.onChange("false"); assert(not key("set-hover_size") and not key("show-hover_idle"), "nothing to edit while it is off"); key("set-hover").props.onChange("true"); wait(9000)
goTab("settings:agents"); assert(key("hub-scroll-settings-agents")); key("set-color_opencode").props.onClick(); assert(S.service_cmd.action == "demo_working" and S.service_cmd.args.families[1] == "opencode" and text("Update packages"))
key("settings-pages").props.onChange(0); assert(S.service_cmd.action == "clear_previews"); wait(2000); assert(not text("Update packages"))
for _, st in ipairs({ "google_old", "minimal", "custom", "google" }) do
  key("style-" .. st).props.onClick()
  for _, c in ipairs({ "text", "hover" }) do for _, e in ipairs({ "idle", "working", "waiting", "input", "finish", "notification", "connection", "capture" }) do local l = key("layout-" .. c .. "_" .. e); assert(not l or picked("layout-" .. c .. "_" .. e) ~= "Your own", st .. " " .. e) end end
end
key("style-apple").props.onClick(); key("style-reset").props.onClick(); assert(picked("layout-text_working") == "Clock on the right" and not key("style-reset"))
for _, e in ipairs({ "text_idle", "text_working", "text_waiting", "text_input", "text_finish", "text_notification", "text_connection", "text_capture", "hover_capture", "hover_idle", "hover_input", "hover_finish", "hover_connection" }) do key("open-" .. e).props.onClick(); assert(key("lanes"), e) end
for i = 1, 3 do key("settings-pages").props.onChange(i); assert(find(function(n) return n.kind == "toggle" end), "page " .. i) end
goTab("settings:gaming"); assert(key("set-gaming_dnd"))
goTab("pill"); assert(key("settings-pages"))
onConfigChanged(); onClose(); onOpen("embedded:gaming"); assert(key("hub-scroll-gaming") and not key("hub-hdr-close") and key("hub-title-0").props.text == "Gaming Mode", "Control Center has its own title")
onClose(); onOpen("embedded:bare"); assert(key("hub-scroll-gaming") and key("hub-hdr-close") and key("hub-title-0").props.text == "VorsShell", "or leaves it to us")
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
    "shelf settings": ("panel_hub.luau", r"""
-- The gear leads right to them, and every setting changes the pictures.
local prefs = {}
noctalia.state.watch("service_cmd", function(c) if c.action == "shelf_set_pref" then prefs = table.clone(prefs); prefs[c.args.key] = c.args.value; noctalia.state.set("shelf_prefs", prefs) end end)
noctalia.state.set("shelf_prefs", prefs); noctalia.state.set("pill_width", 160)
onOpen("shelf:settings"); assert(key("hub-scroll-shelf-settings") and key("shelf-preview"))
for _, v in ipairs({ "list", "compact", "tiles" }) do key("sh-view-" .. v).props.onClick(); assert(prefs.view == v and key("sh-view-" .. v).props.border == "primary" and key("mini-" .. v)) end
assert(text("Point at the right edge") and not key("sh-p-inPill"))
prefs.edge = "top"; noctalia.state.set("shelf_prefs", prefs); assert(key("sh-p-inPill") and text("number in the pill") and not text("Position along the edge"))
key("sh-p-inPill").props.onClick(); assert(prefs.inPill == false and text("Position along the edge") and text("top edge"))
for _, how in ipairs({ "drag", "off", "hover" }) do prefs.openOn = how; noctalia.state.set("shelf_prefs", prefs); assert(key("shelf-preview") and (text("Delay (") ~= nil) == (how == "hover"), how) end
noctalia.state.set("shelf_drag", { failed = true }); noctalia.state.set("shelf_prefs", prefs); assert(text("the compositor lacks a protocol"))
onClose(); onOpen("shelf"); assert(key("hub-scroll-shelf-items") and not key("shelf-preview"))
"""),
    "shelf views": ("panel_shelf.luau", r"""
local closed = 0; panel.close = function() closed += 1; onClose() end
noctalia.commandExists = function() return true end; noctalia.fileExists = function() return true end
local list = {}; for i, n in ipairs({ "a.mov", "b.png", "c.txt", "d.wav", "e.pdf" }) do list[i] = { id = n, kind = if n == "b.png" then "image" else "file", value = "/v/" .. n } end
noctalia.state.set("shelf_items", list); noctalia.state.set("pill_shelf_request", { seq = 1, trigger = "hover" })
local function frames(ms) for _ = 1, ms / 16 do NOW += 16; if FRAMES then onFrameTick("16") end end end
onOpen(""); assert(S.pill_shelf_open and key("shelf-row-a.mov") and key("convert-a.mov-mp4"), "the list has the formats in the row")
for _, view in ipairs({ "compact", "tiles" }) do
  noctalia.state.set("shelf_prefs", { view = view })
  assert(key("shelf-row-e.pdf") and not key("convert-a.mov-mp4") and not key("shelf-convert-c.txt"), view)
  key("shelf-convert-a.mov").props.onClick(); assert(key("convert-a.mov-mp4") and not key("shelf-copy-a.mov") and key("shelf-copy-b.png"), view)
  key("shelf-back-a.mov").props.onClick(); assert(not key("convert-a.mov-mp4") and key("shelf-copy-a.mov"))
end
assert(key("shelf-thumb-b.png").kind == "image" and key("shelf-thumb-a.mov").kind == "column")
-- it goes when the pointer has left, or never came; not while it is there or a file is over it
local function shut() return S.service_cmd ~= nil and S.service_cmd.action == "shelf_overlay_close" end
frames(1000); assert(not shut() and FRAMES); key("shelf-edge-box").props.onHover("true"); assert(not FRAMES, "no work while it is in use"); frames(5000); assert(not shut())
key("shelf-row-a.mov").props.onHover("true"); key("shelf-edge-box").props.onHover("false"); frames(2000); assert(not shut(), "from one part to the next")
key("shelf-row-a.mov").props.onHover("false"); frames(200); assert(not shut()); noctalia.state.set("shelf_drag", { active = true }); assert(key("shelf-drop")); frames(3000); assert(not shut())
noctalia.state.set("shelf_drag", { active = false }); assert(not key("shelf-drop")); frames(800); assert(shut())
noctalia.state.set("pill_shelf_close", 1); assert(closed == 1 and not S.pill_shelf_open)
S.service_cmd = nil; S.pill_shelf_request = { seq = 2, trigger = "click" }; onOpen(""); frames(9000); assert(not shut(), "a click keeps it until the pointer was there")
onClose(); noctalia.state.set("shelf_items", {}); onOpen(""); assert(text("empty") or text("Drop") or text("drag"), "says what to do")
"""),
    "shelf in the pill": ("island.luau", r"""
local function settle() for _ = 1, 60 do NOW += 50; update() end end
noctalia.state.set("shelf_items", { { id = "a", kind = "text", value = "x" }, { id = "b", kind = "text", value = "y" } })
noctalia.state.set("shelf_prefs", { edge = "right" }); settle(); assert(not key("pill-shelf"), "only at the top")
noctalia.state.set("shelf_prefs", { edge = "top", inPill = false }); settle(); assert(not key("pill-shelf"))
noctalia.state.set("shelf_prefs", { edge = "top" }); settle(); assert(key("pill-shelf") and key("value").props.text == "2")
key("pill-shelf").props.onClick(); assert(S.service_cmd.action == "shelf_overlay_toggle" and S.service_cmd.args.output == "DP-1")
-- opens after the dwell, and only for the pointer when nothing is open
S.service_cmd = nil; key("pill-shelf").props.onHover("true"); assert(S.shelf_pointer == true); update(); assert(S.service_cmd == nil); NOW += 130; update()
assert(S.service_cmd.action == "shelf_overlay_open" and S.service_cmd.args.trigger == "hover")
local panelOpen = true; noctalia.runAsync = function(a, cb) if a[3] == "status" then cb({ exitCode = 0, stdout = { panelOpen = panelOpen } }) end return true end
local function ask(seq, trigger, output) RUNS = {}; noctalia.state.set("pill_shelf_request", { seq = seq, trigger = trigger, output = output or "DP-1" }); return ran("toggle msereda07/vorsshell:shelf_") end
NOW += 5000; assert(not ask(1, "hover"), "leaves an open panel alone"); panelOpen = false; assert(ask(2, "hover") and S.pill_shelf_panel.id == "shelf_m")
NOW += 5000; assert(not ask(3, "drag", "HDMI-1"), "another monitor"); assert(ask(4, "drag") and not ask(5, "drag"), "twice would close it")
NOW += 5000; S.pill_shelf_open = true; assert(not ask(6, "drag")); S.pill_shelf_open = false
noctalia.state.set("shelf_prefs", { edge = "top", openOn = "drag" }); settle(); S.service_cmd = nil; key("pill-shelf").props.onHover("true"); NOW += 500; update(); assert(S.service_cmd == nil, "only for a file")
noctalia.state.set("shelf_prefs", { edge = "top" })
-- together with what is in use: a message takes its place, the pointer does not, and the drop sensor stays off a mark
noctalia.state.set("pill_capture", { { kind = "screen", app = "Meet", start = 1 } }); key("pill-shelf").props.onHover("false"); settle(); onHover(true); settle(); assert(S.capture_card and key("pill-shelf") and key("mark-screen-Meet")); onHover(false); settle(); assert(S.shelf_pointer == false)
key("mark-screen-Meet").props.onHover("true"); assert(S.shelf_pointer == true); key("mark-screen-Meet").props.onHover("false"); assert(S.shelf_pointer == false)
local meet = S.pill_capture; key("mark-screen-Meet").props.onHover("true"); noctalia.state.set("pill_capture", {}); S.service_cmd = nil; key("pill-shelf").props.onHover("true"); NOW += 500; update(); assert(S.service_cmd == nil, "slid under the pointer as the mark went")
key("pill-shelf").props.onHover("false"); NOW += 1000; key("pill-shelf").props.onHover("true"); NOW += 500; update(); assert(S.service_cmd.action == "shelf_overlay_open"); key("pill-shelf").props.onHover("false"); noctalia.state.set("pill_capture", meet); settle()
noctalia.state.set("pill_event", { kind = "capture", seq = 1, items = S.pill_capture, expiresAtMs = NOW + 1e6 }); settle(); assert(not key("pill-shelf") and key("mark-screen-Meet")); noctalia.state.set("pill_event", nil); noctalia.state.set("pill_capture", {})
noctalia.state.set("shelf_prefs", { edge = "top", openOn = "off" }); settle(); assert(not key("pill-shelf"))
"""),
    "shelf drag": ("service.luau", r"""
local cmd = function(a, x) noctalia.state.set("service_cmd", { seq = 1, action = a, args = x or {} }) end
local CFG, LAYERS, SHOWN, IMPORT = nil, {}, {}, nil
local write = noctalia.writeFile
noctalia.writeFile = function(p, t) if string.find(p, "shelfdrag-", 1, true) then CFG = t; return true end return write(p, t) end
noctalia.removeFile = function(p) if string.find(p, "shelfdrag-", 1, true) then CFG = nil end return true end
noctalia.layer = { show = function(id) SHOWN[id] = true end, hide = function(id) SHOWN[id] = false end, configure = function(id, c) LAYERS[id] = c end }
noctalia.runAsync = function(a, cb) if type(a) == "table" and a[4] == "import" then IMPORT = a; cb({ exitCode = 0, stdout = { { ok = true, path = "/v/a.txt" } } }) else table.insert(RUNS, if type(a) == "table" then table.concat(a, " ") else a) end return true end
local function pref(k, v) cmd("shelf_set_pref", { key = k, value = v }) end
-- at an edge: the sensor lies on the strip, whatever the place
assert(ran("/p/scripts/shelf-drag"), "it starts with the shelf")
for _, edge in ipairs({ "left", "right", "top", "bottom" }) do for _, pos in ipairs({ "start", "center", "end" }) do
  pref("edge", edge); pref("position", pos); local x, y, w, h = table.unpack(CFG.sensor)
  assert(x >= 0 and y >= 0 and x + w <= CFG.w and y + h <= CFG.h and CFG.anchor[1] == edge and (if edge == "left" or edge == "right" then w else h) == 12, edge .. pos)
  assert(if edge == "right" then x + w == CFG.w elseif edge == "bottom" then y + h == CFG.h elseif edge == "left" then x == 0 else y == 0, "at the rim: " .. edge)
end end
pref("edge", "right"); pref("position", "center"); pref("openOn", "drag"); assert(SHOWN.shelf_strip == false, "nothing to point at")
onIpc("shelf-drag", "enter DP-1"); assert(S.shelf_drag.active and S.shelf_overlay.open and S.shelf_overlay.output == "DP-1" and S.shelf_overlay.trigger == "drag")
assert(LAYERS.shelf_card.keyboard == "none", "taking the keyboard would end the drag")
noctalia.json.decode = function(v) return if type(v) == "table" then v else { "/home/u/a.txt", "https://x.y/z" } end
onIpc("shelf-drag", "drop []"); assert(IMPORT[6] == "/home/u/a.txt" and #IMPORT == 6 and #S.shelf_items == 2 and not S.shelf_drag.active and S.shelf_overlay.open)
cmd("shelf_overlay_close"); cmd("shelf_overlay_toggle"); assert(LAYERS.shelf_card.keyboard == "on_demand"); cmd("shelf_overlay_close"); assert(SHOWN.shelf_strip == true, "the number")
-- in the pill: the bar widget is asked, and the sensor is in the middle of the bar
noctalia.state.set("pill_width", 160); pref("edge", "top"); assert(SHOWN.shelf_strip == false and CFG.zone == -1 and CFG.sensor[1] + CFG.sensor[3] / 2 == CFG.w / 2)
local w = CFG.sensor[3]; noctalia.state.set("pill_width", 260); assert(CFG.sensor[3] == w + 100, "it grows with the pill")
onIpc("shelf-drag", "enter DP-1"); assert(S.pill_shelf_request.output == "DP-1" and S.pill_shelf_request.trigger == "drag" and not S.shelf_overlay.open); onIpc("shelf-drag", "leave"); assert(not S.shelf_drag.active)
pref("openOn", "off"); assert(CFG == nil, "the helper ends with its file"); pref("openOn", "hover"); assert(CFG)
onIpc("shelf-drag", "failed"); assert(S.shelf_drag.failed); onIpc("shelf-drag", ""); onIpc("shelf-drag")
RUNS = {}; onExit(); assert(CFG == nil)
"""),
    "hub clicks": ("panel_hub.luau", r"""
-- Anything clickable, in any order and at any moment: nothing may fail.
noctalia.umbriel = { action = function() end };
noctalia.state.set("wave_socket", "/d/w.sock"); noctalia.state.set("agents_usage", USAGE); noctalia.state.set("agents_input", { count = 1, displayItems = { Q } })
noctalia.state.watch("service_cmd", function(c) noctalia.state.set("pill_event", if c.action == "test_notification" then { kind = "notification" } else nil) end)
local R, last = math.random, {}
local function press()
  local all, items = {}, {}
  find(function(n)
    for _, h in ipairs({ "onClick", "onChange", "onHover", "onDragEnd", "onSubmit", "onDrop" }) do if n.props[h] and n.props.enabled ~= false then table.insert(all, { n, h }) end end
    if n.kind == "dragSource" then table.insert(items, n.props.payload) end
    return false
  end)
  local pick = all[R(#all)]; local n, h, p = pick[1], pick[2], pick[1].props
  if string.find(p.key or "", "rail-btn", 1, true) and R() < 0.8 then return end
  local v = if h == "onHover" or n.kind == "toggle" then tostring(R() < 0.5) elseif n.kind == "slider" then p.min + R() * (p.max - p.min) elseif p.options then R(#p.options) - 1 else "abc"
  table.insert(last, tostring(p.key) .. " " .. h .. " " .. tostring(v)); if #last > 12 then table.remove(last, 1) end
  if h == "onDrop" then if #items > 0 then p.onDrop(items[R(#items)], p.value) end else p[h](v) end
end
math.randomseed(1); onOpen("settings")
for _ = 1, 12000 do
  local r = R(); NOW += ({ 16, 16, 300, 4000 })[R(4)]
  local ok, e = pcall(if r < 0.5 then press elseif r < 0.85 then (if FRAMES then onFrameTick else update) elseif r < 0.95 then function() noctalia.state.set("agents_live", LIVE) end elseif r < 0.99 then update else function() onClose(); onOpen("settings") end)
  assert(ok, tostring(e) .. " after: " .. table.concat(last, " > "))
end
"""),
    "captures": ("layer_captures.luau", r"""
local start = NOW / 1000
noctalia.state.set("pill_capture", { { kind = "screen", app = "", name = "GPU Screen Recorder", start = start - 65 }, { kind = "camera", app = "", start = start - 5 }, { kind = "mic", app = "Firefox", start = start - 3700 }, { kind = "mic", app = "", start = start - 65 } })
local said = {}; find(function(n) if n.kind == "label" and n.props.text ~= "" then table.insert(said, n.props.text) end return false end)
said = table.concat(said, " | "); assert(said == "GPU Screen Recorder | Microphone | 1:05 | Camera | 0:05 | Screen | 1:05 | Firefox | Microphone | 1:01:40", said)
noctalia.state.set("capture_card", { pointed = "mark-screen-" }); assert(text("Click to stop")); S.pill_capture[1].stopping = true; NOW += 1000; update(); assert(text("Stopping…") and text("1:06"))
"""),
    "captures place": ("service.luau", r"""
local at, shown = nil, nil; noctalia.layer = { show = function(id) if id == "captures" then shown = true end end, hide = function(id) if id == "captures" then shown = false end end, configure = function(id, c) if id == "captures" then at = c end end }
noctalia.state.set("pill_capture", { { kind = "mic", app = "Meet", start = 1 } }); assert(not shown); noctalia.state.set("capture_card", { output = "DP-1" }); assert(shown and at.output == "DP-1" and at.anchors[1] == "top"); local h = at.height
noctalia.state.set("pill_capture", { { kind = "camera", app = "Meet", start = 1 }, { kind = "mic", app = "Meet", start = 1 }, { kind = "mic", app = "Firefox", start = 1 } }); assert(at.height == h + 2 * 20 + 22, "grows with what is in use")
noctalia.state.set("pill_capture", {}); assert(shown == false); noctalia.state.set("capture_card", nil)
"""),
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
    "player": ("service.luau", r"""
local NOWPLAYING, SHOWN, HTTP = nil, {}, {}
noctalia.mediaPlayer = function() return NOWPLAYING end
noctalia.http = function(req, cb) table.insert(HTTP, { url = req.url, cb = cb }) end
noctalia.string.urlEncode = function(t) return (string.gsub(t, " ", "+")) end; noctalia.string.urlDecode = function(t) return t end
noctalia.layer.show = function(id) SHOWN[id] = true end; noctalia.layer.hide = function(id) SHOWN[id] = nil end
local cmd = function(x) CALLS = {}; noctalia.state.set("service_cmd", { seq = 1, action = "player", args = x }) end
local function plays(title, artist, more) local p = { busName = "org.mpris.MediaPlayer2.x", identity = "Player", desktopEntry = "", title = title, artists = { artist }, album = "", url = "", trackId = "/t/1", artUrl = "file:///c.png", status = "Playing", positionMs = 1000, lengthMs = 200000, rate = 1 }
  for k, v in pairs(more or {}) do p[k] = v end; NOWPLAYING = p; NOW += 1000; update() end
local SAID; local decode = noctalia.json.decode; noctalia.json.decode = function(v) return if v == "said" then SAID else decode(v) end
local function phone(p) SAID = p; onIpc("phone-media", "said") end
S.pill_width = 100; update(); assert(S.player == nil and not SHOWN.player)
-- the version that is as long as this one, and only synced lyrics
plays("Song (Official Video) [4K]", "Band, Guest"); assert(S.player.title == "Song (Official Video) [4K]" and S.player.art == "/c.png" and SHOWN.player)
assert(#HTTP == 1 and HTTP[1].url == "https://lrclib.net/api/search?artist_name=Band&track_name=Song", HTTP[1].url)
HTTP[1].cb({ ok = true, status = 200, body = { { duration = 260, syncedLyrics = "[00:01]live" }, { duration = 199, plainLyrics = "x" }, { duration = 201, syncedLyrics = "[00:09.50][00:01.00] One\n[ar:Band]\n[00:05.25]<00:05.30>Two\r\n[00:07]" } } })
local l = S.player_lyrics.lines; assert(#l == 4 and l[1][1] == 1000 and l[1][2] == "One" and l[2][1] == 5250 and l[2][2] == "Two" and l[3][2] == "" and l[4][2] == "One")
-- it moves on by itself; only a jump is news
local was = S.player; NOWPLAYING.positionMs += 1000; NOW += 1000; update(); assert(S.player == was); NOWPLAYING.positionMs = 90000; NOW += 500; update(); assert(S.player ~= was and #HTTP == 1)
cmd({ act = "seek", value = 61500.4 }); assert(ran("SetPosition ox /t/1 61500400")); cmd({ act = "next" }); assert(CALLS[1].cmd == "noctalia msg media next")
-- a moved slider: one at a time, then the last value
cmd({ act = "volume", value = 0.5 }); local first = CALLS[1]; assert(first.cmd == "wpctl set-volume @DEFAULT_AUDIO_SINK@ 0.50"); cmd({ act = "volume", value = 0.6 }); cmd({ act = "volume", value = 7 }); assert(#CALLS == 0); first.cb({}); assert(#CALLS == 1 and string.find(CALLS[1].cmd, " 1.00", 1, true)); CALLS[1].cb({}); assert(#CALLS == 1)
-- what someone watches in a browser is not looked up, a song there is
local web = { desktopEntry = "firefox", url = "https://www.youtube.com/watch?v=1" }
plays("How to fix a tap", "Some Channel", web); assert(#HTTP == 1 and not S.player_lyrics); plays("Band - Other (Lyrics)", "Some Channel", web); assert(#HTTP == 2 and HTTP[2].url == "https://lrclib.net/api/search?artist_name=Band&track_name=Other", HTTP[2].url)
plays("Third", "Band - Topic", web); assert(#HTTP == 3); HTTP[3].cb({ ok = false, status = 0 }); assert(#HTTP == 3); put("player_lyrics", false); plays("Fourth", "Band"); assert(#HTTP == 3); put("player_lyrics", true)
-- the phone's: shown only when sound is redirected to this pc (`here = true`), buttons go to TwinDesk
local beforePhone = S.player
phone({ title = "PhoneOnly", artist = "Band", playing = true, position = 5000, duration = 200000, here = false })
assert(S.player == beforePhone, "phone without sound redirected must not show")
phone({ title = "Ferry", artist = "Band", playing = true, position = 12000, duration = 200000, here = true, volume = 0.4, speakers = { { id = "usb", name = "Desk" } }, speaker = "usb" })
assert(S.player.source == "phone" and S.player.positionMs == 12000 and S.player.lengthMs == 200000 and S.player.here); cmd({ act = "toggle" }); assert(string.find(CALLS[1].cmd, "pill-tool phone", 1, true) and CALLS[1].last.act == "toggle")
-- unchanged periodic phone update does not republish state
local phoneRef = S.player; NOW += 15000; phone({ title = "Ferry", artist = "Band", playing = true, position = 27000, duration = 200000, here = true, volume = 0.4, speakers = { { id = "usb", name = "Desk" } }, speaker = "usb" }); assert(S.player == phoneRef)
cmd({ act = "volume", value = 0.3 }); assert(CALLS[1].last.act == "volume" and CALLS[1].last.value == 0.3); CALLS[1].cb({})
phone({ title = "Ferry", artist = "Band", playing = true, position = 27000, duration = 200000, here = false }); assert(S.player.source == "pc", "turning off redirect clears phone track")
phone({}); assert(S.player.source == "pc")
-- paused, it stays for a while; ended, everything goes
NOWPLAYING.status = "Paused"; NOW += 1000; update(); assert(S.player and not S.player.playing); NOW += 4 * 60000; update(); assert(S.player); NOW += 59500; update(); assert(S.player); NOW += 1000; update(); assert(not S.player and SHOWN.player); NOW += 3000; update(); assert(not SHOWN.player)
plays("Song", "Band"); assert(SHOWN.player); NOWPLAYING = nil; NOW += 3000; update(); assert(not S.player and not S.player_lyrics); NOW += 3000; update(); assert(not SHOWN.player)
plays("Song", "Band"); put("player", false); NOW += 3000; update(); assert(not S.player)
"""),
    "player card": ("layer_player.luau", r"""
local PLACE, SHOWN, CLICKS, TICK, IV_SET, LAST_IV = {}, {}, nil, nil, 0, nil
noctalia.outputs = function() return { { name = "DP-1", width = 2560 } } end
noctalia.layer.show = function(id) SHOWN[id] = true end; noctalia.layer.hide = function(id) SHOWN[id] = nil end
noctalia.layer.configure = function(id, c) PLACE[id] = c; if id == "player" then CLICKS = not c.clickThrough end end
noctalia.setUpdateInterval = function(ms) assert(ms ~= LAST_IV, "duplicate setUpdateInterval(" .. tostring(ms) .. ")"); LAST_IV = ms; IV_SET += 1 end
layer.setNeedsFrameTick = function(v) TICK = v end
local OPEN = false
local async = noctalia.runAsync; noctalia.runAsync = function(a, cb) async(a, cb); if a[3] == "status" then cb({ exitCode = 0, stdout = { panelOpen = OPEN } }) elseif a[1] == "wpctl" then cb({ stdout = "Volume: 0.60" }) end end
local function checkAnimNodes(node)
  if node.kind == "label" and node.props.fontSize ~= nil then
    assert(node.props.fontSize == math.floor(node.props.fontSize), "fractional fontSize thrashes Pango cache: " .. tostring(node.props.fontSize))
  elseif node.kind == "image" then
    assert(node.props.width == 62 and node.props.height == 62 and node.props.scaleX == node.props.scaleY, "image must stay fixed 62x62 with GPU scale")
  end
  for _, c in pairs(node.children or {}) do checkAnimNodes(c) end
end
local function run(ms) for _ = 1, ms / 16 do NOW += 16; if TICK then onFrameTick(16) end; update(); if trees[1] then checkAnimNodes(trees[1]) end end end
local function point(name, on) noctalia.state.set(name, { output = "DP-1", on = on }) end
local function track(more) local t = { source = "pc", app = "x", title = "Song", artist = "Band", art = "/cover.png", playing = true, positionMs = 1000, atMs = NOW, lengthMs = 200000, rate = 1 }; for k, v in pairs(more or {}) do t[k] = v end; noctalia.state.set("player", t) end
S.pill_width_now = 112
-- without lyrics: one pill, at rest, and the pointer finds it
track(); run(1500); assert(key("left") and not key("right") and TICK == false, "it never comes to rest"); assert(SHOWN.player_left and not SHOWN.player_right)
local at = PLACE.player_left; assert(at.margins.left + at.width == math.floor(1280 - 56 - 8 + 0.5) or math.abs(at.margins.left + at.width - 1216) <= 1, "next to the main pill")
noctalia.state.set("player_lyrics", { key = "a", lines = { { 0, "One" }, { 60000, "Two" } } }); run(1500); assert(key("right") and SHOWN.player_right and text("One") and not text("Two") and TICK == false)
-- hovering any of the three opens it, not when only crossing and not over a panel; dwell never spins frame ticks
point("player_left", true); run(48); assert(TICK == false, "dwell must not enable frame ticks"); point("player_left", false); run(500); assert(not S.player_open)
OPEN = true; point("player_main", true); run(500); assert(not S.player_open and not CLICKS); point("player_main", false); run(500); OPEN = false
point("player_right", true); run(1000); assert(S.player_open == "DP-1" and CLICKS and key("card") and key("play") and text("Two") and not key("left"), "open card drops redundant side box"); point("player_right", false); key("card").props.onHover("true"); run(1000); assert(S.player_open)
-- the host tells of values that come from here too: only the pointer's count
local function said(f) S.service_cmd = nil; f(); return S.service_cmd and S.service_cmd.args end
local v, k = key("volume"), key("seek"); assert(v.props.value == 60); assert(not said(function() v.props.onChange("60") end)); local a = said(function() v.props.onChange("30") end); assert(a.act == "volume" and a.value == 0.3 and key("volume").props.value == 30)
run(3000); assert(not said(function() key("seek").props.onChange(tostring(key("seek").props.value)); key("seek").props.onDragEnd() end), "playing is not seeking")
key("seek").props.onChange("90"); run(500); assert(key("seek").props.value == 90); a = said(function() key("seek").props.onDragEnd() end); assert(a.act == "seek" and a.value == 90000); run(3000); assert(key("seek").props.value < 20, "the player did not go there")
a = said(function() key("play").props.onClick() end); assert(a.act == "toggle")
-- the main pill in the card gives its clicks back
noctalia.state.set("pill_mirror", { output = "DP-1", w = 112, tree = { kind = "box", props = { key = "pill" } } })
key("card").props.onHover("false"); key("outside").props.onHover("true"); run(160); assert(TICK == false and S.player_open, "leave grace must not spin frame ticks")
a = said(function() run(1000) end); assert(not S.player_open and not CLICKS and not key("card") and not a, "closing changes nothing")
-- a message has the place, and closing while hovering the card clears stale hover state
point("player_main", true); run(500); assert(S.player_open); key("card").props.onHover("true"); point("player_main", false)
noctalia.state.set("pill_message_open", true); run(500); assert(not S.player_open)
noctalia.state.set("pill_message_open", false); run(1000); assert(not S.player_open, "card must not reopen from stale hover")
-- pin keeps the miniplayer open, shrinks the layer to card bounds so outside clicks pass through, and steps aside for messages
point("player_left", true); run(1000); assert(S.player_open == "DP-1" and key("pin") and key("pin").children[1].props.name == "pin")
point("player_left", false); key("pin").props.onHover("true"); key("pin").props.onClick(); run(100)
assert(S.player_open == "DP-1" and key("pin").children[1].props.name == "pinned" and not key("outside") and PLACE.player.width == 452 and PLACE.player.height < 340 and not SHOWN.player_left and not SHOWN.player_right)
key("pin").props.onHover("false"); run(6000); assert(S.player_open == "DP-1" and key("card"), "pinned card must stay open after pointer leaves")
-- message temporarily steps pinned card aside, then pinned card reopens automatically
noctalia.state.set("pill_message_open", true); run(500); assert(not S.player_open and PLACE.player.width == 1240)
noctalia.state.set("pill_message_open", false); run(1000); assert(S.player_open == "DP-1" and PLACE.player.width == 452, "pinned card must reopen after message")
-- unpin restores full surface and lets pointer leave close the card
key("pin").props.onHover("true"); key("pin").props.onClick(); assert(key("pin").children[1].props.name == "pin" and PLACE.player.width == 1240 and key("outside"))
key("pin").props.onHover("false"); key("outside").props.onHover("true"); run(1000); assert(not S.player_open and not CLICKS and SHOWN.player_left)
-- pinned card unpins when playback ends
point("player_left", true); run(1000); point("player_left", false); key("pin").props.onClick(); run(100); assert(PLACE.player.width == 452)
noctalia.state.set("player", nil); run(1000); assert(not S.player_open and PLACE.player.width == 1240)
track(); run(1000); assert(not S.player_open, "new track after ending must not auto-open")
-- paused, only the card has the lyrics; the phone's sound has its speaker
track({ playing = false }); run(1000); assert(not key("right") and not SHOWN.player_right)
track({ source = "phone" }); point("player_left", true); run(1000); assert(not key("volume") and not key("back")); track({ source = "phone", here = true, volume = 0.4, speaker = "b", speakers = { { id = "a", name = "TV" }, { id = "b", name = "Desk" } } }); run(100)
assert(text("Desk") and key("volume").props.value == 40); a = said(function() key("back").props.onClick() end); assert(a.act == "back")
-- over: all of it goes
noctalia.state.set("player", nil); noctalia.state.set("player_lyrics", nil); run(3000); assert(not S.player_open and not SHOWN.player_left and not key("left") and TICK == false)
"""),
    "player hits": ("layer_player_left.luau", r"""assert(S.player_left.on == false); key("hit").props.onHover(true); assert(S.player_left.on and S.player_left.output == "DP-1")"""),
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
    head = "VERTICAL = false\nEXTRA_TABS = nil\nTOOLTIP = nil\nSTATS = nil\nFRAMES = false\nSERVICE = nil\nENTERED = nil\n"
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
