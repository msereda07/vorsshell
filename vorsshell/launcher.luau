--!nonstrict
-- VorsShell launcher provider (prefix `vs` -> `/vs` in Noctalia Launcher).
-- Fast access to all VorsShell sections, Agent controls, Fan profiles, Keep Awake,
-- URL Cleaner, Shelf, Snippets, and Plugin Settings.

local common = require("./lib/common.luau")

local ACTIONS = {
  { id = "hub:agents", title = "VorsShell: Agents", subtitle = "Running agents, waiting questions & plan limits", glyph = "sparkles" },
  { id = "hub:pill", title = "VorsShell: Pill", subtitle = "Agent, notification & connection effects, clock & size", glyph = "capsule-horizontal" },
  { id = "hub:system", title = "VorsShell: Hardware", subtitle = "Fan curves, GPU tuning, lighting & monitors", glyph = "cpu" },
  { id = "hub:shelf", title = "VorsShell: Quick Shelf", subtitle = "Parked files, links, ZIP & KDE Connect", glyph = "box" },
  { id = "hub:awake", title = "VorsShell: Keep Awake", subtitle = "Prevent idle sleep", glyph = "coffee" },
  { id = "hub:night", title = "VorsShell: Night Light", subtitle = "Display warmth", glyph = "moon" },
  { id = "hub:clipboard", title = "VorsShell: Clipboard", subtitle = "URL cleaner & quick actions", glyph = "clipboard" },
  { id = "hub:snippets", title = "VorsShell: Snippets", subtitle = "Reusable text", glyph = "scissors" },
  { id = "hub:gaming", title = "VorsShell: Gaming Mode", subtitle = "Toggle and options", glyph = "device-gamepad-2" },
  { id = "hub:capture", title = "VorsShell: Capture", subtitle = "Screenshots & screen recording", glyph = "camera" },
  { id = "hub:media", title = "VorsShell: Media Tools", subtitle = "Convert and compress with ffmpeg", glyph = "movie" },
  { id = "hub:ports", title = "VorsShell: Ports", subtitle = "Listening ports", glyph = "plug" },
  { id = "hub:cleaner", title = "VorsShell: Cleaner", subtitle = "Nix store, journal & old downloads", glyph = "trash" },
  { id = "hub:packages", title = "VorsShell: Packages", subtitle = "Nix profile & Flatpak apps", glyph = "package" },
  { id = "cmd:settings", title = "VorsShell Settings", subtitle = "Configure animations, agent colors, cuts & options", glyph = "settings" },
  { id = "cmd:refresh_agents", title = "Refresh AI Agents", subtitle = "Rescan active sessions and usage logs", glyph = "refresh" },
  { id = "cmd:test_done", title = "Test Agent Finish Animation", subtitle = "Trigger completion animation on the center pill", glyph = "circle-check" },
  { id = "cmd:clean_url", title = "Clean Clipboard URL", subtitle = "Strip tracking parameters from copied URL", glyph = "link" },
  { id = "cmd:gaming_toggle", title = "Toggle Gaming Mode", subtitle = "Cooling profile, stop Docker, disable animations/blur, DND & keep awake", glyph = "device-gamepad-2" },
  { id = "cmd:gaming_on", title = "Enable Gaming Mode", subtitle = "Apply Gaming Mode performance tweaks", glyph = "device-gamepad-2" },
  { id = "cmd:gaming_off", title = "Disable Gaming Mode", subtitle = "Restore previous cooling, Docker, animations & DND state", glyph = "device-gamepad-2" },
  { id = "cmd:keep_awake_toggle", title = "Toggle Keep Awake", subtitle = "Prevent idle sleep with systemd-inhibit", glyph = "coffee" },
  { id = "cmd:shelf_overlay_toggle", title = "Toggle Minimal Shelf Overlay", subtitle = "Open or close the hover Shelf card", glyph = "box" },
  { id = "cmd:shelf_add_clipboard", title = "Park Clipboard to Shelf", subtitle = "Save current clipboard files, images, or text to Shelf", glyph = "pin" },
  { id = "fan:auto", title = "Fan Profile: Auto (BIOS)", subtitle = "Return fan control to motherboard", glyph = "propeller" },
  { id = "fan:silent", title = "Fan Profile: Silent", subtitle = "Quiet curve via sys-fanctl", glyph = "propeller" },
  { id = "fan:balanced", title = "Fan Profile: Balanced", subtitle = "Balanced curve via sys-fanctl", glyph = "propeller" },
  { id = "fan:performance", title = "Fan Profile: Performance", subtitle = "Aggressive cooling curve", glyph = "propeller" },
  { id = "fan:full", title = "Fan Profile: Full Speed", subtitle = "100% PWM on all controlled fans", glyph = "propeller" },
}

function onQuery(text)
  local q = noctalia.string.trim(text or "")
  local items = {}

  local function consider(entry)
    if q == "" then
      table.insert(items, entry)
      return
    end
    local hay = entry.title .. " " .. (entry.subtitle or "")
    local score = noctalia.fuzzyScore(q, hay)
    if score ~= nil then
      entry.score = score
      table.insert(items, entry)
    end
  end

  for _, act in ipairs(ACTIONS) do
    consider({
      id = act.id,
      title = act.title,
      subtitle = act.subtitle,
      glyph = act.glyph,
    })
  end

  local snippets = noctalia.getConfig("snippets_list")
  if type(snippets) == "table" then
    for k, tpl in pairs(snippets) do
      consider({
        id = "snip:" .. tostring(k),
        title = "Snippet: " .. tostring(k),
        subtitle = common.truncate(tostring(tpl or ""), 48),
        glyph = "scissors",
      })
    end
  end

  launcher.setResults(text, items)
end

function onActivate(id)
  if type(id) ~= "string" then
    return
  end
  if id == "cmd:settings" then
    noctalia.openSettings()
  elseif string.sub(id, 1, 4) == "hub:" then
    common.openHub(string.sub(id, 5))
  elseif string.sub(id, 1, 4) == "cmd:" then
    common.sendServiceCmd(string.sub(id, 5))
  elseif string.sub(id, 1, 4) == "fan:" then
    common.sendServiceCmd("fan_profile", { profile = string.sub(id, 5) })
  elseif string.sub(id, 1, 5) == "snip:" then
    local key = string.sub(id, 6)
    local snippets = noctalia.getConfig("snippets_list")
    if type(snippets) == "table" and snippets[key] ~= nil then
      local expanded = common.expandSnippet(tostring(snippets[key]), noctalia.clipboardText())
      noctalia.copyToClipboard(expanded, "text/plain")
      noctalia.osd.show("copy", "Copied snippet: " .. key)
    end
  end
end
