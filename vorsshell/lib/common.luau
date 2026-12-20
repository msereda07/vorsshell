--!nonstrict
-- Shared formatting, URL cleaning, snippet expansion, animation/color catalogs,
-- and state command helpers for VorsShell (Noctalia v5).

local M = {}

M.PLUGIN_ID = "msereda07/vorsshell"

M.ANIM_INDEX = {
  wave_around = 0,
  pulse = 1,
  stretch = 2,
  ocean_wave = 3,
  static_outline = 4,
  orbit_comet = 5,
  aurora_sweep = 6,
  wavy_line = 7,
  wavy_line_voice = 8,
  wavy_line_pulse = 9,
  wavy_line_stretch = 10,
  wavy_line_outline = 11,
  wavy_line_static = 12,
  player_wave = 13,
  wiggly_outline = 14,
}

M.ANIM_OPTIONS = {
  { id = "wave_around", label = "Wave Around" },
  { id = "pulse", label = "Pulse" },
  { id = "stretch", label = "Stretch" },
  { id = "ocean_wave", label = "Ocean Wave" },
  { id = "static_outline", label = "Static Outline" },
  { id = "orbit_comet", label = "Orbit Comet" },
  { id = "aurora_sweep", label = "Aurora Sweep" },
  { id = "wavy_line", label = "Wavy Line · Flow" },
  { id = "wavy_line_voice", label = "Wavy Line · Voice" },
  { id = "wavy_line_pulse", label = "Wavy Line · Pulse" },
  { id = "wavy_line_stretch", label = "Wavy Line · Stretch" },
  { id = "wavy_line_outline", label = "Wavy Line · Around" },
  { id = "wavy_line_static", label = "Wavy Line · Static" },
  { id = "player_wave", label = "Player Wave · Around" },
  { id = "wiggly_outline", label = "Wiggly Outline · Full" },
}

M.COLOR_MODE_INDEX = {
  mono = 0,
  splits = 1,
  mono_splits = 2,
  splits_gradient = 3,
  gradient = 4,
  smooth_gradient = 5,
}

M.COLOR_MODE_OPTIONS = {
  { id = "mono", label = "Mono" },
  { id = "splits", label = "Splits" },
  { id = "mono_splits", label = "Mono Splits" },
  { id = "splits_gradient", label = "Splits Grad" },
  { id = "gradient", label = "Gradient" },
  { id = "smooth_gradient", label = "Smooth Grad" },
}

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

function M.formatBytes(bytes: number?): string
  local n = tonumber(bytes) or 0
  if n >= 1024 ^ 3 then
    return string.format("%.1f GiB", n / (1024 ^ 3))
  elseif n >= 1024 ^ 2 then
    return string.format("%.1f MiB", n / (1024 ^ 2))
  elseif n >= 1024 then
    return string.format("%.0f KiB", n / 1024)
  end
  return tostring(math.floor(n)) .. " B"
end

-- Tracking parameters stripped by URL Cleaner
local TRACKING_EXACT = {
  fbclid = true, gclid = true, dclid = true, gbraid = true, wbraid = true,
  msclkid = true, twclid = true, yclid = true, mc_cid = true, mc_eid = true,
  igshid = true, si = true, spm = true, ref_src = true, ref_url = true,
  _hsenc = true, _hsmi = true, hsctatracking = true, vero_id = true,
  mkt_tok = true, oly_anon_id = true, oly_enc_id = true, s_cid = true,
  rb_clickid = true, wickedid = true,
}

local function isTrackingParam(key: string): boolean
  local k = string.lower(key)
  if TRACKING_EXACT[k] then
    return true
  end
  if string.sub(k, 1, 4) == "utm_" or string.sub(k, 1, 3) == "ga_" or string.sub(k, 1, 4) == "hsa_" then
    return true
  end
  return false
end

-- Returns cleanedUrl, changedBool
function M.cleanUrl(raw: string?): (string, boolean)
  if type(raw) ~= "string" then
    return "", false
  end
  local trimmed = noctalia.string.trim(raw)
  if not (string.sub(trimmed, 1, 7) == "http://" or string.sub(trimmed, 1, 8) == "https://") then
    return trimmed, false
  end
  local hashIdx = string.find(trimmed, "#", 1, true)
  local beforeHash = if hashIdx then string.sub(trimmed, 1, hashIdx - 1) else trimmed
  local fragment = if hashIdx then string.sub(trimmed, hashIdx) else ""
  local qIdx = string.find(beforeHash, "?", 1, true)
  if not qIdx then
    return trimmed, false
  end
  local base = string.sub(beforeHash, 1, qIdx - 1)
  local query = string.sub(beforeHash, qIdx + 1)
  local kept = {}
  local changed = false
  for part in string.gmatch(query, "[^&]+") do
    local eq = string.find(part, "=", 1, true)
    local key = if eq then string.sub(part, 1, eq - 1) else part
    if isTrackingParam(key) then
      changed = true
    else
      table.insert(kept, part)
    end
  end
  if not changed then
    return trimmed, false
  end
  local out = base
  if #kept > 0 then
    out = out .. "?" .. table.concat(kept, "&")
  end
  return out .. fragment, true
end

function M.expandSnippet(template: string, clipText: string?): string
  local out = template
  out = string.gsub(out, "{date}", noctalia.formatTime("{:%Y-%m-%d}"))
  out = string.gsub(out, "{time}", noctalia.formatTime("{:%H:%M}"))
  out = string.gsub(out, "{datetime}", noctalia.formatTime("{:%Y-%m-%d %H:%M}"))
  local clip = if type(clipText) == "string" then clipText else ""
  out = string.gsub(out, "{clipboard}", function()
    return clip
  end)
  return out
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

-- Opens the hub on a tab: in Control Center when it is mounted there, else standalone.
function M.openHub(tab: string)
  M.requestHubTab(tab)
  local extraId = M.mountedExtraTabId()
  if extraId ~= nil then
    noctalia.runAsync({ "noctalia", "msg", "panel-open", "control-center", extraId })
  else
    noctalia.runAsync({ "noctalia", "msg", "panel-open", M.PLUGIN_ID .. ":hub", tab })
  end
end

function M.hasMountedExtraTabs(): boolean
  return M.mountedExtraTabId() ~= nil
end

return M
