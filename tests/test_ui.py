#!/usr/bin/env python3
"""Renders every entry against a fake Noctalia host. Needs `luau` (nix shell nixpkgs#luau)."""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import tomllib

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
    if node.children[i] ~= nil then check(node.children[i], path .. "/" .. tostring(node.props.key or node.kind) .. "#" .. i) end
  end
end
ui = setmetatable({}, { __index = function(_, kind)
  return function(props, children) return { kind = kind, props = props or {}, children = children } end
end })
local function host(tree) check(tree, ""); trees[1] = tree end
panel = { render = host, close = function() end, setWantsSecondTicks = function() end }
layer = { render = host, outputName = function() return "DP-1" end, setNeedsFrameTick = function() end }
barWidget = { render = host, isVertical = function() return VERTICAL end, setTooltip = function() end }
shortcut = { setLabel = function(v) S.label = v end, setIcon = function() end, setActive = function(v) S.active = v end, setEnabled = function() end }
launcher = { setResults = function(_, r) trees.results = r end }
local CFG = {}
noctalia = {
  state = {
    get = function(k) return S[k] end,
    set = function(k, v) S[k] = v; for _, f in ipairs(W[k] or {}) do f(v) end end,
    watch = function(k, f) W[k] = W[k] or {}; table.insert(W[k], f) end,
  },
  json = { encode = function(v) return '"' .. tostring(v) .. '"' end, decode = function() return nil end },
  string = { trim = function(s) return (string.gsub(string.gsub(s, "^%s+", ""), "%s+$", "")) end },
  getConfig = function(k) local v = CFG[k]; if v == nil then v = DEFAULTS[k] end; assert(v ~= nil, "undeclared setting " .. k); return v end,
  getSetting = function(k)
    if k == "widget" then return { vs = { type = "msereda07/vorsshell:island" } } end
    if k == "control_center.extra_tabs" then return EXTRA_TABS end
    if k == "control_center.width" then return 800 end
    return nil
  end,
  tr = function(k) assert(TR[k], "no translation for " .. k); return TR[k] end,
  nowMs = function() return NOW end,
  runAsync = function(a) table.insert(RUNS, if type(a) == "table" then table.concat(a, " ") else a); return true end,
  runStream = function(c) table.insert(RUNS, c); return true end,
  togglePanel = function(id) table.insert(RUNS, "toggle " .. id) end,
  togglePanelWithContext = function(id, c) table.insert(RUNS, "toggle " .. id .. " " .. c) end,
  pluginDir = function() return "/p" end, pluginDataDir = function() return "/d" end,
  commandExists = function() return false end, isDarkMode = function() return true end,
  timeFormat = function() return "{:%H:%M}" end, formatTime = function() return "12:34" end,
  writeFile = function(_, s) S._wave = s; return true end, renameFile = function() return true end,
  readFile = function() return nil end, fileExists = function() return false end, listDir = function() return {} end,
  clipboardText = function() return "" end, setUpdateInterval = function() end,
  osd = { show = function() end }, notify = function() end, notifyError = function(_, b) table.insert(RUNS, "error " .. b) end,
  openSettings = function() end, openColorPicker = function(_, cb) cb("#112233"); return true end,
  fuzzyScore = function() return 1 end, compositor = { name = function() return "umbriel" end },
  nightlight = { state = function() return {} end, watch = function() return 1 end, unwatch = function() end, setEnabled = function() end, setTemperature = function() end },
  layer = { show = function() end, hide = function() end, configure = function() end },
}
setmetatable(noctalia, { __index = function(_, k) return function() return nil end end })
local function find(pred, node)
  node = node or trees[1]
  if pred(node) then return node end
  for _, c in pairs(node.children or {}) do local r = find(pred, c); if r then return r end end
  return nil
end
local function key(k) return (find(function(n) return n.props.key == k end)) end
local function text(t) return (find(function(n) return n.props.text and string.find(n.props.text, t, 1, true) ~= nil end)) end
local function ran(t) for _, r in ipairs(RUNS) do if string.find(r, t, 1, true) then return true end end return false end
local Q = { session = "t1", requestId = "r1", who = "Claude Code", title = "Fix login", project = "shop", src = "t3:claude",
  answerable = true, questions = { { question = "Which one?", options = { { label = "Yes", description = "", value = "1" } } } } }
local CLI = { session = "c1", who = "Codex", title = "", project = "api", src = "codex" }
local USAGE = { cards = { { id = "claude", name = "Claude", plan = "Max", windows = { { kind = "weekly", used = 71, resets = 2e9 } } } } }
local LIVE = { count = 1, effectiveCount = 1, items = {}, displayItems = { { session = "x", who = "Codex", project = "api", title = "T", start = 1 } } }
"""

CASES = {
    "service": ("service.luau", r"""
assert(ran("pill-tool\" events") or ran("pill-tool events"), "event stream not started")
local cmd = function(a, x) noctalia.state.set("service_cmd", { seq = 1, action = a, args = x or {} }) end
cmd("test_notification")
assert(S.pill_event.kind == "notification" and S.pill_event.message == "VorsShell: Test notification")
assert(string.find(S._wave, "0A84FF", 1, true), "notification colour not sent to the light")
cmd("test_connection", { up = false })
assert(S.pill_event.message == "Headphones" and S.pill_event.glyph == "headphones" and S.pill_event.up == false)
cmd("test_done")
assert(string.find(S._wave, "30D158", 1, true), "a finished agent must win over an event")
NOW += 60000; update()
assert(S.pill_event == nil and S.agent_finish == nil, "event did not expire")
CFG.notif_ignore_apps = "Other, vorsshell"; cmd("test_notification"); assert(S.pill_event == nil, "ignored app was shown")
cmd("demo_input", { active = true }); assert(S.agents_input.displayItems[1].answerable)
cmd("agent_answer", { session = "demo-input", requestId = "x", text = "1" }); assert(S.agents_input.effectiveCount == 0)
cmd("agent_answer", { session = "t1", requestId = "r1", text = "1" })
assert(ran("answer t1 r1 1") and S.agent_answer_state.status == "sending")
cmd("agent_focus", { src = "codex", project = "api" }); assert(ran("focus codex api"))
"""),
    "island": ("island.luau", r"""
local function width() for _ = 1, 60 do NOW += 50; update() end return key("pill").props.width end
local idle = width()
noctalia.state.set("pill_lyrics", { active = true, text = "La la la la la la" }); width(); assert(key("lyric"))
noctalia.state.set("agents_live", LIVE); width(); assert(key("live-label") and not key("lyric"))
noctalia.state.set("agents_live", { count = 0 }); noctalia.state.set("pill_lyrics", nil)
noctalia.state.set("pill_event", { kind = "connection", glyph = "wifi", up = false, message = "Home Wi-Fi 5G", color = "#06B6D4", expiresAtMs = NOW + 1e6 })
assert(width() > idle and key("event-msg") and not key("pill-clock") and key("event-state").props.name == "plug-connected-x")
noctalia.state.set("pill_event", { kind = "notification", glyph = "bell", message = "Hi", color = "#06B6D4", expiresAtMs = NOW + 1e6 })
width(); onClick(); assert(ran("notification-invoke-latest"))
VERTICAL = true; update(); VERTICAL = false
noctalia.state.set("pill_event", nil)
noctalia.state.set("agents_input", { count = 1, displayItems = { CLI } }); onClick()
assert(S.service_cmd.action == "agent_focus" and S.service_cmd.args.project == "api")
noctalia.state.set("agents_input", { count = 1, displayItems = { Q } }); 
CFG.agent_popup_enabled = true; onClick(); assert(ran("toggle msereda07/vorsshell:menu"))
CFG.agent_popup_enabled = nil; onClick(); assert(ran("toggle msereda07/vorsshell:hub") and S.hub_requested_tab.tab == "agents")
EXTRA_TABS = { { id = "vors", panel = "msereda07/vorsshell:hub" } }
onClick(); assert(ran("toggle control-center vors"), "click must open Control Center on our tab")
noctalia.togglePanelWithContext = false; noctalia.togglePanelWithContext = nil; setmetatable(noctalia, nil)
onClick(); assert(ran("toggle control-center") and ran("noctalia msg panel-open control-center vors"), "older shell: morph, then switch tab")
RUNS = {}; noctalia.state.set("hub_embedded_open", true); onClick()
assert(ran("toggle control-center") and not ran("panel-open"), "a click while our tab shows must only close it")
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
noctalia.state.set("agents_input", { count = 1, displayItems = { Q } }); onOpen("")
assert(text("Weekly limit · 71%") and text("Which one?") and not text("Last 30 days"))
assert(key("rail-btn-gaming") and key("rail-btn-packages") and not key("rail-btn-_tools"))
for _, id in ipairs({ "awake", "night", "clipboard", "snippets", "gaming", "capture", "media", "ports", "cleaner", "packages", "system", "shelf", "agents" }) do
  key("rail-btn-" .. id).props.onClick(); assert(key("hub-scroll-" .. id), id); update()
end
key("rail-btn-gaming").props.onClick(); assert(text("Gaming Mode") and not text("Text Snippets"))
for _, old in ipairs({ "sound", "windows", "nope" }) do noctalia.state.set("hub_requested_tab", { tab = old }) end
noctalia.state.set("hub_requested_tab", { tab = "tools" }); assert(key("hub-scroll-capture"))
key("rail-btn-pill").props.onClick()
for i = 0, 3 do key("pill-groups").props.onChange(i); assert(find(function(n) return n.kind == "toggle" end), "group " .. i) end
key("set-conn_pill_enabled").props.onChange("false"); assert(ran('plugin_settings."msereda07/vorsshell".conn_pill_enabled false') and not key("set-anim_connection"))
key("pill-groups").props.onChange(0); key("set-idle_width").props.onChange(120); key("set-idle_width").props.onDragEnd(); assert(ran('widget."vs".idle_width 120'))
onConfigChanged(); onClose(); onOpen("embedded:gaming"); assert(key("hub-scroll-gaming"))
noctalia.state.set("agent_visuals", { colors = { "#4285F4" }, agentPopupEnabled = false, panelGlow = true })
noctalia.state.set("cc_wave_socket", "/d/cc.sock"); update()
local glow = key("hub-cc-glow-stream"); assert(glow and glow.props.width == 680 and glow.props.height == 520 and glow.props.opacity == 0)
assert(key("hub-scroll-gaming") and not key("hub-root").props.border)
"""),
    "shortcut": ("shortcut_gaming.luau", r"""
noctalia.state.set("gaming_status", { active = true }); assert(S.active == true)
onClick(); assert(S.service_cmd.action == "gaming_toggle"); onRightClick(); assert(S.hub_requested_tab.tab == "gaming")
"""),
    "launcher": ("launcher.luau", r"""onQuery(""); assert(#trees.results > 10); onActivate("hub:pill"); assert(S.hub_requested_tab.tab == "pill")"""),
}
for _p in ("agents", "system", "utilities", "tools"):
    CASES["panel " + _p] = ("panel_%s.luau" % _p, 'onOpen(""); if update then update() end; onConfigChanged(); onClose(); assert(trees[1])')


def lua(v):
    if isinstance(v, bool):
        return str(v).lower()
    if isinstance(v, dict):
        return "{" + ",".join("[%s]=%s" % (lua(k), lua(x)) for k, x in v.items()) + "}"
    return json.dumps(v, ensure_ascii=False)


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
    manifest = tomllib.load(open(os.path.join(ROOT, "plugin.toml"), "rb"))
    tr = json.load(open(os.path.join(ROOT, "translations/en.json"), encoding="utf-8"))
    defaults = {s["key"]: s["default"] for s in manifest["setting"] + manifest["widget"][0]["setting"]}
    head = "DEFAULTS = %s\nTR = %s\nVERTICAL = false\nEXTRA_TABS = nil\n" % (lua(defaults), lua(tr))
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
