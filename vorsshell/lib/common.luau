--!nonstrict
-- Shared formatting, file conversions, animation/color catalogs,
-- and state command helpers for VorsShell (Noctalia v5).

local M = {}

M.PLUGIN_ID = "msereda07/vorsshell"

-- The command that runs another one as root, or nil. As in Noctalia: run0 first, because pkexec needs
-- to be setuid and NixOS installs it without that. Both ask for the password through a polkit agent.
function M.rootRunner(): string?
  return if noctalia.commandExists("run0") then "run0" elseif noctalia.commandExists("pkexec") then "pkexec" else nil
end

-- Listed in the order of `enum AnimKind` in scripts/pill_wave.c.
M.ANIM_OPTIONS = {
  { id = "wave_around", label = "Wave around" },
  { id = "pulse", label = "Pulse" },
  { id = "stretch", label = "Stretch" },
  { id = "ocean_wave", label = "Ocean wave" },
  { id = "static_outline", label = "Still outline" },
  { id = "orbit_comet", label = "Comet" },
  { id = "aurora_sweep", label = "Aurora" },
  { id = "wavy_line", label = "Wavy line" },
  { id = "wavy_line_voice", label = "Wavy line, voice" },
  { id = "wavy_line_pulse", label = "Wavy line, pulse" },
  { id = "wavy_line_stretch", label = "Wavy line, stretch" },
  { id = "wavy_line_outline", label = "Wavy line, around" },
  { id = "wavy_line_static", label = "Wavy line, still" },
  { id = "player_wave", label = "Player wave" },
  { id = "wiggly_outline", label = "Wiggly outline" },
  { id = "gemini_glow", label = "Gemini glow" },
  { id = "bouncing_dots", label = "Bouncing dots" },
  { id = "voice_bars", label = "Voice bars" },
  { id = "siri_glow", label = "Siri edge glow" },
  { id = "siri_wave", label = "Siri waveform" },
  { id = "none", label = "No light" },
}

M.COLOR_MODE_OPTIONS = {
  { id = "mono", label = "One color" },
  { id = "splits", label = "Cuts between colors" },
  { id = "mono_splits", label = "Cuts, one color" },
  { id = "splits_gradient", label = "Soft cuts" },
  { id = "gradient", label = "Color bands" },
  { id = "smooth_gradient", label = "Smooth blend" },
}

-- Made-up agents for previews, one per color setting.
M.DEMO_AGENTS = {
  { family = "claude", who = "Claude Code", project = "shop", title = "Fix the login page" },
  { family = "codex", who = "Codex", project = "api", title = "Add missing tests" },
  { family = "antigravity", who = "Antigravity", project = "website", title = "New landing page" },
  { family = "opencode", who = "OpenCode", project = "notes", title = "Update packages" },
  { family = "copilot", who = "Copilot", project = "scripts", title = "Clean up the build" },
  { family = "default", who = "Agent", project = "misc", title = "Other work" },
}

local function indexed(options: { any }): { [string]: number }
  local out = {}
  for i, o in ipairs(options) do
    out[o.id] = i - 1
  end
  return out
end
M.ANIM_INDEX = indexed(M.ANIM_OPTIONS)
M.COLOR_MODE_INDEX = indexed(M.COLOR_MODE_OPTIONS)

function M.clamp(v: number, lo: number, hi: number): number
  if v < lo then
    return lo
  end
  if v > hi then
    return hi
  end
  return v
end

function M.normalizeHex(raw: any, fallback: string): string
  if type(raw) == "string" then
    local s = string.match(raw, "#?([%x][%x][%x][%x][%x][%x])")
    if s ~= nil then
      return "#" .. string.upper(s)
    end
  end
  return fallback
end

function M.stripHash(hex: string): string
  return (string.gsub(hex, "^#", ""))
end

-- Characters, or bytes when the text is not valid UTF-8.
function M.len(s: string): number
  return utf8.len(s) or #s
end

function M.truncate(s: string?, maxLen: number): string
  if type(s) ~= "string" then
    return ""
  end
  if M.len(s) <= maxLen then
    return s
  end
  -- Cut on a character boundary; half a multi-byte character renders as garbage.
  local cut = if utf8.len(s) then utf8.offset(s, maxLen) else maxLen
  return string.sub(s, 1, (cut or maxLen) - 1) .. "…"
end

function M.formatTokens(n: number?): string
  local v = tonumber(n) or 0
  if v >= 1e9 then
    return string.format("%.1fB", v / 1e9)
  elseif v >= 1e6 then
    return string.format("%.1fM", v / 1e6)
  elseif v >= 1e3 then
    return string.format("%dk", math.floor(v / 1e3 + 0.5))
  end
  return tostring(math.floor(v + 0.5))
end

function M.formatMoney(v: number?): string
  local n = tonumber(v) or 0
  if n >= 100 then
    return string.format("$%d", math.floor(n + 0.5))
  elseif n >= 0.01 then
    return string.format("$%.2f", n)
  elseif n > 0 then
    return "<$0.01"
  end
  return "$0.00"
end

function M.agentsText(count: number, waiting: boolean?): string
  return tostring(count) .. (if count == 1 then " agent " else " agents ") .. (if waiting then "waiting" else "working")
end

function M.formatDuration(sec: number?): string
  local s = math.max(0, math.floor((tonumber(sec) or 0) + 0.5))
  if s < 60 then
    return tostring(s) .. "s"
  end
  local m = math.floor(s / 60)
  local remS = s % 60
  if m < 60 then
    if remS > 0 and m < 5 then
      return string.format("%dm %ds", m, remS)
    end
    return string.format("%dm", m)
  end
  local h = math.floor(m / 60)
  local remM = m % 60
  if remM > 0 then
    return string.format("%dh %dm", h, remM)
  end
  return string.format("%dh", h)
end

function M.formatAgo(epochSec: number?): string
  local t = tonumber(epochSec)
  if t == nil or t <= 0 then
    return ""
  end
  local diff = math.max(0, (noctalia.nowMs() / 1000) - t)
  if diff < 45 then
    return "just now"
  elseif diff < 3600 then
    return tostring(math.floor(diff / 60 + 0.5)) .. "m ago"
  elseif diff < 86400 then
    return tostring(math.floor(diff / 3600 + 0.5)) .. "h ago"
  end
  return tostring(math.floor(diff / 86400 + 0.5)) .. "d ago"
end

function M.formatResetUntil(epochSec: number?): string
  local t = tonumber(epochSec)
  if t == nil or t <= 0 then
    return ""
  end
  local diff = t - (noctalia.nowMs() / 1000)
  if diff <= 0 then
    return "renewed"
  end
  local d = math.floor(diff / 86400)
  local h = math.floor((diff % 86400) / 3600)
  local m = math.floor((diff % 3600) / 60)
  if d > 0 then
    return string.format("resets in %dd %dh", d, h)
  elseif h > 0 then
    return string.format("resets in %dh %dm", h, m)
  end
  return string.format("resets in %dm", math.max(1, m))
end

-- What `shelf-tool convert` can make of a file, by its extension. Two are missing on purpose: .ts
-- is mostly TypeScript, and ffmpeg takes only one tile of a phone's HEIC photo.
local CONVERT = {}
for exts, formats in pairs({
  ["mp4 mov mkv avi webm wmv flv m4v mpg mpeg 3gp ogv"] = { "mp4", "mp3", "gif" },
  ["wav flac ogg opus m4a aac wma aiff"] = { "mp3" },
  ["png bmp tif tiff"] = { "jpg", "webp" },
  ["webp avif"] = { "jpg", "png" },
  ["gif"] = { "mp4" },
}) do
  for ext in string.gmatch(exts, "%S+") do
    CONVERT[ext] = formats
  end
end

function M.fileExt(path: any): string
  return string.lower(string.match(tostring(path), "%.(%w+)$") or "")
end

-- Formats to offer for a parked item; none when it is not a file or ffmpeg is not installed.
function M.convertFormats(item: { [string]: any }): { string }
  if item.kind ~= "file" and item.kind ~= "image" then
    return {}
  end
  local formats = CONVERT[M.fileExt(item.value)]
  return if formats ~= nil and noctalia.commandExists("ffmpeg") then formats else {}
end

-- How high the pill is.
function M.capsuleHeight(): number
  local thickness = tonumber(noctalia.getSetting("bar.default.thickness")) or 38
  local ratio = tonumber(noctalia.getSetting("bar.default.capsule_thickness")) or 0.92
  return math.max(24, math.floor(thickness * ratio + 0.5))
end

function M.sendServiceCmd(action: string, args: { [string]: any }?)
  local prev = noctalia.state.get("service_cmd")
  local seq = (if type(prev) == "table" and type(prev.seq) == "number" then prev.seq else 0) + 1
  noctalia.state.set("service_cmd", {
    seq = seq,
    action = action,
    args = args or {},
  })
end

function M.mountedExtraTabId(): string?
  local tabs = noctalia.getSetting("control_center.extra_tabs")
  if type(tabs) ~= "table" then
    return nil
  end
  for _, tab in ipairs(tabs) do
    if type(tab) == "table" and type(tab.panel) == "string" then
      if string.sub(tab.panel, 1, #M.PLUGIN_ID + 1) == (M.PLUGIN_ID .. ":") then
        return tostring(tab.id or "vorsshell")
      end
    end
  end
  return nil
end

-- Size of the Control Center panel when it opens on our tab (ControlCenterPanel::preferredWidth).
function M.controlCenterSize(): (number, number)
  local width = tonumber(noctalia.getSetting("control_center.width")) or 700
  local sidebar = noctalia.getSetting("control_center.sidebar_section")
  local factor = if sidebar == "full" then 1 elseif sidebar == "none" then 0.75 else 0.85
  return math.floor(width * factor), 520
end

function M.requestHubTab(tab: string)
  local prev = noctalia.state.get("hub_requested_tab")
  local seq = (if type(prev) == "table" and type(prev.seq) == "number" then prev.seq else 0) + 1
  noctalia.state.set("hub_requested_tab", { seq = seq, tab = tab })
end

-- "tab" (Control Center), "pill" or "float": the `open_as` setting, and "pill" when Control Center
-- has no VorsShell tab. Read from the shared state because lib/settings.luau needs this module.
function M.openAs(): string
  local settings = noctalia.state.get("settings")
  local how = if type(settings) == "table" then settings.open_as else nil
  if how == "float" or how == "pill" then
    return how
  end
  return if M.mountedExtraTabId() ~= nil then "tab" else "pill"
end

function M.hubPanelId(how: string): string
  return M.PLUGIN_ID .. (if how == "float" then ":float" else ":hub")
end

-- Opens the hub on a tab, the way the user chose.
function M.openHub(tab: string)
  M.requestHubTab(tab)
  local how = M.openAs()
  if how == "tab" then
    noctalia.runAsync({ "noctalia", "msg", "panel-open", "control-center", M.mountedExtraTabId() })
  else
    noctalia.runAsync({ "noctalia", "msg", "panel-open", M.hubPanelId(how), tab })
  end
end

-- A full message opens in the smallest of these panels that fits it; more than that scrolls. Keep the sizes equal to
-- plugin.toml.
M.MESSAGE_W = 380
M.MESSAGE_PANELS = {
  { id = "message_s", h = 88, lines = 1 },
  { id = "message_m", h = 124, lines = 3 },
  { id = "message_l", h = 178, lines = 6 },
}

function M.messageLines(event: { [string]: any }): number
  return math.ceil(M.len(tostring(event.body or "")) / 42)
end

function M.messagePanel(event: { [string]: any }): { [string]: any }
  local lines = M.messageLines(event)
  for _, p in ipairs(M.MESSAGE_PANELS) do
    if lines <= p.lines then
      return p
    end
  end
  return M.MESSAGE_PANELS[#M.MESSAGE_PANELS]
end

-- The list of what is in use (layer_captures.luau).
M.CAPTURE_W, M.CAPTURE_PAD, M.CAPTURE_TITLE_H, M.CAPTURE_ROW_H = 230, 11, 22, 20

-- ── Shelf ────────────────────────────────────────────────────────────────────

M.SHELF_CARD_W = 344
-- The shelf's panels when it lives in the pill, as wide as a message. Keep the sizes equal to plugin.toml. `glow`: a
-- message panel of the same size has the light already.
M.SHELF_PANELS = {
  { id = "shelf_s", h = 124, glow = "message_m" },
  { id = "shelf_m", h = 178, glow = "message_l" },
  { id = "shelf_l", h = 290, glow = "shelf_l" },
}
M.SHELF_TILE_W, M.SHELF_TILE_H = 100, 101 -- a tile is at least this wide

function M.shelfColumns(width: number): number
  return math.max(1, math.floor((width + 6) / (M.SHELF_TILE_W + 6)))
end

-- How high `n` parked items are in a view: "list", "compact" or "tiles".
function M.shelfListHeight(view: any, n: number, width: number): number
  if n == 0 then
    return 48
  elseif view == "compact" then
    return n * 32 - 4
  elseif view == "tiles" then
    return math.ceil(n / M.shelfColumns(width)) * (M.SHELF_TILE_H + 6) - 6
  end
  return n * 53
end

M.SHELF_DROP_H = 40 -- the "Drop it here" row

-- How high the list is now. While a file is dragged over the shelf there is room for the drop row, and for the new item.
local function shelfNowHeight(width: number): number
  local prefs, items, drag = noctalia.state.get("shelf_prefs"), noctalia.state.get("shelf_items"), noctalia.state.get("shelf_drag")
  local view, n = if type(prefs) == "table" then prefs.view else "list", if type(items) == "table" then #items else 0
  local h = M.shelfListHeight(view, n, width)
  if type(drag) == "table" and drag.active == true then
    return math.max(if n > 0 then h + M.SHELF_DROP_H + 6 else h, M.shelfListHeight(view, n + 1, width))
  end
  return h
end

function M.shelfCardHeight(): number
  return 72 + M.clamp(shelfNowHeight(M.SHELF_CARD_W - 32), 48, 330) -- past that it scrolls
end

-- The smallest panel that shows all items, else the largest one, which scrolls.
function M.shelfPanelNow(): { [string]: any }
  local need = shelfNowHeight(M.MESSAGE_W - 28) + 68 -- the panel's padding and the title line
  for _, p in ipairs(M.SHELF_PANELS) do
    if need <= p.h then
      return p
    end
  end
  return M.SHELF_PANELS[#M.SHELF_PANELS]
end

-- Is the shelf a part of the pill? Its place must be the top edge, and there must be a pill.
function M.shelfInPill(prefs: { [string]: any }): boolean
  return prefs.edge == "top"
    and prefs.inPill ~= false
    and (noctalia.getSetting("bar.default.position") or "top") == "top"
    and (tonumber(noctalia.state.get("pill_width")) or 0) > 0
end

return M
