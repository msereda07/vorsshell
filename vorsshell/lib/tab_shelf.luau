--!nonstrict
-- Quick Shelf tab view: Park files, images, links, and text snippets; pin favorites,
-- open/reveal files natively, convert and ZIP parked files via shelf-tool, share via KDE Connect,
-- securely pair & sync across devices (TwinDesk-style mTLS + 6-digit SAS), and
-- choose where the shelf opens and what it looks like, right inside the Shelf section.

local common = require("./common.luau")
local ui_h = require("./ui_helpers.luau")
local shelfView = require("./shelf_view.luau")

local M = {}

local EDGE_OPTIONS = {
  { label = "Left", value = "left" },
  { label = "Right", value = "right" },
  { label = "Top", value = "top" },
  { label = "Bottom", value = "bottom" },
}

local POS_OPTIONS = {
  { label = "Start", value = "start" },
  { label = "Center", value = "center" },
  { label = "End", value = "end" },
}

local MAX_FILE_OPTIONS = {
  { label = "5 MB", value = "5" },
  { label = "25 MB", value = "25" },
  { label = "100 MB", value = "100" },
}

local OPEN_OPTIONS = {
  { label = "Pointing there", value = "hover" },
  { label = "Dragging a file there", value = "drag" },
  { label = "Never", value = "off" },
}

local function optionIndex(list: { { label: string, value: string } }, val: string): number
  for i, opt in ipairs(list) do
    if opt.value == val then
      return i - 1
    end
  end
  return 0
end

local function setPref(key: string, value: any)
  common.sendServiceCmd("shelf_set_pref", { key = key, value = value })
end

-- One line that says how the shelf opens now.
local function howItOpens(prefs: { [string]: any }): string
  local inPill = common.shelfInPill(prefs)
  if prefs.openOn == "off" then
    return "Opens only from here, the launcher or a keybind"
  end
  local where = if inPill then "the pill" else ("the " .. tostring(prefs.edge or "right") .. " edge")
  if prefs.openOn == "drag" then
    return "Drag a file to " .. where .. " to open it"
  end
  return (if inPill then "Point at the number in the pill" else ("Point at " .. where)) .. ", or drag a file there"
end

-- Where and how the shelf opens, and what it looks like, with pictures of both.
local function placeSettings(prefs: { [string]: any }, w: number, toggle: (string, string, boolean, () -> (), string?) -> any): { any }
  local inPill = common.shelfInPill(prefs)
  local view = if prefs.view == "compact" or prefs.view == "tiles" then prefs.view else "list"

  local function caption(text: string)
    return ui.label({ text = text, fontSize = 11, color = "on_surface_variant" })
  end
  local function choice(key: string, text: string, options: { any }, value: any)
    return ui.column({ gap = 4 }, {
      caption(text),
      ui.segmented({
        key = "sh-" .. key .. "-seg",
        options = options,
        selectedIndex = optionIndex(options, tostring(value)),
        onChange = function(_idx, val)
          setPref(key, tostring(val))
        end,
      }),
    })
  end
  local function slider(key: string, text: string, unit: string, min: number, max: number, step: number, default: number)
    local value = common.clamp(tonumber(prefs[key]) or default, min, max)
    return ui.row({ align = "center", gap = 8 }, {
      ui.label({ text = string.format("%s (%d%s)", text, value, unit), fontSize = 11, color = "on_surface_variant", width = 128 }),
      ui.slider({
        key = "sh-" .. key .. "-sl",
        min = min,
        max = max,
        step = step,
        value = value,
        flexGrow = 1,
        controlSize = "sm",
        onDragEnd = function(v)
          setPref(key, math.floor((tonumber(v) or value) + 0.5))
        end,
      }),
    })
  end
  local function prefToggle(key: string, text: string, on: boolean, tip: string)
    return toggle("sh-p-" .. key, text, on, function()
      setPref(key, not on)
    end, tip)
  end

  local thumbs = {}
  local tw = math.floor((w - 16) / 3)
  for _, v in ipairs(shelfView.VIEWS) do
    local on = v.id == view
    table.insert(thumbs, ui.column({
      key = "sh-view-" .. v.id,
      width = tw,
      padding = 8,
      gap = 6,
      align = "center",
      radius = 10,
      fill = if on then "primary/0.12" else "surface_container",
      border = if on then "primary" else "outline_variant/0.65",
      borderWidth = 1,
      onClick = function()
        setPref("view", v.id)
      end,
    }, {
      shelfView.mini(v.id, math.min(tw - 16, 130), 58, "mini-" .. v.id),
      ui.label({ text = v.label, fontSize = 12, fontWeight = if on then "semibold" else "medium", color = if on then "primary" else "on_surface" }),
    }))
  end

  local failed = (noctalia.state.get("shelf_drag") or {}).failed == true
  local about = {
    ui.label({ text = howItOpens(prefs), fontSize = 12, fontWeight = "medium", color = "on_surface", maxLines = 3, maxWidth = w - 206 }),
    ui.label({
      text = if failed then "Dragged files are not noticed here: the compositor lacks a protocol." else "Drop the file on it to park it.",
      fontSize = 11,
      color = if failed then "error" else "on_surface_variant",
      maxLines = 3,
      maxWidth = w - 206,
    }),
  }
  local out = {
    ui.row({ key = "sh-place", gap = 12, align = "center" }, {
      shelfView.screen(prefs, inPill, 190, 108),
      ui.column({ gap = 4, flexGrow = 1 }, about),
    }),
    caption("View"),
    ui.row({ gap = 8 }, thumbs),
    choice("openOn", "Open when", OPEN_OPTIONS, prefs.openOn or "hover"),
    choice("edge", "Edge", EDGE_OPTIONS, prefs.edge or "right"),
  }
  if prefs.edge == "top" then
    table.insert(out, prefToggle("inPill", "Part of the Pill", prefs.inPill ~= false, "The pill shows how many items are parked, and the shelf grows out of it"))
  end
  if not inPill then
    table.insert(out, choice("position", "Position along the edge", POS_OPTIONS, prefs.position or "center"))
  end
  table.insert(out, ui.row({ gap = 6 }, {
    prefToggle("showBadge", "Show Number", prefs.showBadge ~= false, "Show how many items are parked"),
    prefToggle("autoHide", "Auto-Close", prefs.autoHide ~= false, "Close the shelf when the pointer leaves it"),
    prefToggle("clearOnClose", "Clear on Close", prefs.clearOnClose == true, "Clear unpinned items when you close the shelf with its button"),
  }))
  if prefs.openOn ~= "drag" and prefs.openOn ~= "off" then
    table.insert(out, slider("dwellMs", "Delay", "ms", 0, 600, 30, 120))
  end
  if not inPill and prefs.openOn ~= "off" then
    table.insert(out, slider("stripLength", "Length at the edge", "px", 60, 600, 20, 200))
    if prefs.openOn ~= "drag" then
      table.insert(out, slider("stripThickness", "Thickness", "px", 2, 12, 1, 4))
    end
  end
  return out
end

function M.create(onRedraw: () -> ())
  local pluginDir = noctalia.pluginDir() or "."
  local dataDir = noctalia.pluginDataDir() or "/tmp/vorsshell"
  local shelfTool = pluginDir .. "/scripts/shelf-tool"
  local shelfStore = dataDir .. "/shelf-store"

  local state = {
    items = noctalia.state.get("shelf_items") or {},
    prefs = noctalia.state.get("shelf_prefs") or {
      openOn = "hover",
      view = "list",
      edge = "right",
      position = "center",
      stripLength = 200,
      stripThickness = 4,
      dwellMs = 120,
      showBadge = true,
      autoHide = true,
      clearOnClose = false,
    },
    sync = noctalia.state.get("shelf_sync") or {
      enabled = false,
      listening = false,
      deviceId = "",
      deviceName = "",
      fingerprint = "",
      port = 47850,
      addresses = {},
      autoSync = true,
      syncFiles = true,
      maxFileMb = 25,
      connectedCount = 0,
      pairedCount = 0,
      paired = {},
      nearby = {},
      pendingPair = nil,
    },
    draft = "",
    inputRev = 1,
    pairAddrDraft = "",
    pairInputRev = 1,
    deviceNameDraft = "",
    nameInputRev = 1,
    settingsOpen = false,
    picking = nil :: string?, -- the item that shows its formats, in the small views
    kdeDevice = nil :: { id: string, name: string }?,
    busy = false,
  }

  noctalia.state.watch("shelf_items", function(v)
    if type(v) == "table" then
      state.items = v
      onRedraw()
    end
  end)

  noctalia.state.watch("shelf_jobs", onRedraw)

  noctalia.state.watch("shelf_prefs", function(v)
    if type(v) == "table" then
      state.prefs = v
      onRedraw()
    end
  end)

  noctalia.state.watch("shelf_sync", function(v)
    if type(v) == "table" then
      state.sync = v
      onRedraw()
    end
  end)

  local function probeKdeConnect()
    if not noctalia.commandExists("kdeconnect-cli") then
      return
    end
    noctalia.runAsync({ "kdeconnect-cli", "-a", "--id-name-only" }, function(res)
      if res.exitCode == 0 and res.stdout then
        local first = string.match(res.stdout, "([^\r\n]+)")
        if first ~= nil and first ~= "" then
          local id, name = string.match(first, "^(%S+)%s+(.+)$")
          if id and name then
            state.kdeDevice = { id = id, name = noctalia.string.trim(name) }
            onRedraw()
            return
          end
        end
      end
      state.kdeDevice = nil
    end, 3000)
  end

  local function submitDraft(text: string?)
    local t = noctalia.string.trim(tostring(text or state.draft or ""))
    if t == "" then
      return
    end
    common.sendServiceCmd("shelf_add", { value = t })
    state.draft = ""
    state.inputRev += 1
    noctalia.osd.show("pin", "Added to Shelf")
    onRedraw()
  end

  local function submitManualPair(addr: string?)
    local t = noctalia.string.trim(tostring(addr or state.pairAddrDraft or ""))
    if t == "" then
      return
    end
    common.sendServiceCmd("shelf_sync_pair", { address = t })
    state.pairAddrDraft = ""
    state.pairInputRev += 1
    noctalia.osd.show("link", "Pairing with " .. t .. "…")
    onRedraw()
  end

  local function zipAllFiles()
    local files = {}
    for _, item in ipairs(state.items) do
      if (item.kind == "file" or item.kind == "image") and type(item.value) == "string" and noctalia.fileExists(item.value) then
        table.insert(files, item.value)
      end
    end
    if #files == 0 then
      noctalia.osd.show("file-zip", "No parked files to ZIP", { inactive = true })
      return
    end
    state.busy = true
    onRedraw()
    local argv = { "python3", "-I", shelfTool, "zip", shelfStore, "" }
    for _, f in ipairs(files) do
      table.insert(argv, f)
    end
    noctalia.runAsync(argv, function(res)
      state.busy = false
      if res.exitCode == 0 and res.stdout then
        local d = noctalia.json.decode(res.stdout)
        if type(d) == "table" and type(d.outputs) == "table" and #d.outputs > 0 then
          local firstZip = tostring(d.outputs[1])
          noctalia.osd.show("file-zip", "Created " .. tostring(#d.outputs) .. " ZIP archive(s)")
          noctalia.revealPath(firstZip)
        elseif type(d) == "table" and d.error and d.error ~= "" then
          noctalia.notifyError("Shelf ZIP", tostring(d.error))
        end
      end
      onRedraw()
    end, 30000)
  end

  local function shareItemKde(item: { [string]: any })
    if state.kdeDevice == nil then
      return
    end
    local val = tostring(item.value or "")
    local argv = if item.kind == "text"
      then { "kdeconnect-cli", "-d", state.kdeDevice.id, "--share-text", val }
      else { "kdeconnect-cli", "-d", state.kdeDevice.id, "--share", val }
    noctalia.runAsync(argv, function(r)
      if r.exitCode == 0 then
        noctalia.osd.show("share", "Shared to " .. state.kdeDevice.name)
      else
        noctalia.notifyError("KDE Connect", r.stderr or "Share failed")
      end
    end, 10000)
  end

  local api = {}

  function api.onOpen()
    state.items = noctalia.state.get("shelf_items") or state.items
    state.prefs = noctalia.state.get("shelf_prefs") or state.prefs
    state.sync = noctalia.state.get("shelf_sync") or state.sync
    probeKdeConnect()
  end

  function api.onClose()
    state.settingsOpen = false
  end

  -- With the settings open the hub scrolls anew from the top, where they are.
  function api.page(): string
    return if state.settingsOpen then "settings" else "items"
  end

  function api.showPage(id: string)
    state.settingsOpen = id == "settings"
  end

  function api.headerActions()
    return {
      ui.button({
        key = "sh-hdr-overlay",
        glyph = if common.shelfInPill(state.prefs) then "layout-navbar" else "layout-sidebar-right",
        glyphSize = 15,
        variant = "ghost",
        controlSize = "sm",
        tooltip = "Show or hide the shelf",
        onClick = function()
          common.sendServiceCmd("shelf_overlay_toggle")
        end,
      }),
      ui.button({
        key = "sh-hdr-clip",
        glyph = "plus",
        glyphSize = 15,
        variant = "ghost",
        controlSize = "sm",
        tooltip = "Park clipboard",
        onClick = function()
          common.sendServiceCmd("shelf_add_clipboard")
        end,
      }),
      ui.button({
        key = "sh-hdr-settings",
        glyph = "adjustments",
        glyphSize = 15,
        variant = if state.settingsOpen then "secondary" else "ghost",
        controlSize = "sm",
        tooltip = "Place, view and sync settings",
        onClick = function()
          state.settingsOpen = not state.settingsOpen
          onRedraw()
        end,
      }),
    }
  end

  function api.subtitle(): string
    local n = #state.items
    local paired = tonumber(state.sync.pairedCount) or 0
    local online = tonumber(state.sync.connectedCount) or 0
    local parts = {}
    if n > 0 then
      table.insert(parts, tostring(n) .. " parked")
    end
    if paired > 0 then
      table.insert(parts, string.format("%d/%d paired online", online, paired))
    elseif state.prefs.openOn ~= "off" then
      table.insert(parts, if common.shelfInPill(state.prefs) then "in the pill" else (tostring(state.prefs.edge or "right") .. " edge"))
    end
    if #parts > 0 then
      return table.concat(parts, " · ")
    end
    return "Park files, links & notes · pair & sync across devices"
  end

  function api.build(_section, contentW)
    local m = ui_h.metrics()
    local listW = (tonumber(contentW) or 460) - 40 -- less the card's padding and the scroll bar
    local sections = {}
    local fileCount = 0
    for _, it in ipairs(state.items) do
      if it.kind == "file" or it.kind == "image" then
        fileCount += 1
      end
    end

    local sync = if type(state.sync) == "table" then state.sync else {}
    local prefs = if type(state.prefs) == "table" then state.prefs else {}
    local localDevId = tostring(sync.deviceId or "")

    -- ── Active 6-digit Pairing Verification Banner (always at top when pending) ──
    if type(sync.pendingPair) == "table" then
      local pend = sync.pendingPair
      local codeStr = tostring(pend.codeFormatted or pend.code or "------")
      local peerName = tostring(pend.peerName or "Device")
      local peerHost = tostring(pend.peerHost or "")
      local dirLbl = if pend.direction == "incoming" then "Incoming pairing request" else "Pairing with peer"

      table.insert(sections, ui_h.card("Verify Pairing Code", {
        key = "sh-pair-pending",
        glyph = "shield-check",
        glyphColor = "#FF9F0A",
        fill = "#FF9F0A20",
        border = "#FF9F0A77",
        borderWidth = 1,
        right = ui_h.badge(codeStr, "#FF9F0A33", "#FF9F0A"),
      }, {
        ui.label({
          text = dirLbl .. " · " .. peerName .. (if peerHost ~= "" then (" (" .. peerHost .. ")") else ""),
          fontSize = 12,
          fontWeight = "semibold",
          color = "on_surface",
        }),
        ui.label({
          text = "Confirm that the 6-digit code " .. codeStr .. " matches on both devices before trusting its certificate.",
          fontSize = 11,
          color = "on_surface_variant",
        }),
        ui.row({ gap = 6 }, {
          ui.button({
            key = "sh-pair-confirm",
            text = "Codes Match — Pair",
            glyph = "check",
            variant = "primary",
            controlSize = "sm",
            flexGrow = 1,
            onClick = function()
              common.sendServiceCmd("shelf_sync_confirm", { token = pend.token })
            end,
          }),
          ui.button({
            key = "sh-pair-reject",
            text = "Reject",
            glyph = "x",
            variant = "outline",
            controlSize = "sm",
            onClick = function()
              common.sendServiceCmd("shelf_sync_reject", { token = pend.token })
            end,
          }),
        }),
      }))
    end

    local settingsAt = #sections + 1

    -- ── Add / Actions Card ──
    table.insert(sections, ui_h.card("Park to Shelf", {
      key = "sh-composer",
      glyph = "box",
      right = if state.kdeDevice ~= nil then ui_h.badge(state.kdeDevice.name, "primary_container/0.5", "primary") else nil,
    }, {
      ui.row({ align = "center", gap = 6 }, {
        ui.input({
          key = "sh-input-" .. tostring(state.inputRev),
          value = "",
          placeholder = "Paste file path, URL, or note…",
          flexGrow = 1,
          controlSize = "sm",
          onChange = function(v)
            state.draft = tostring(v or "")
          end,
          onSubmit = function(v)
            submitDraft(v)
          end,
        }),
        ui.button({
          key = "sh-add-btn",
          text = "Add",
          glyph = "plus",
          variant = "primary",
          controlSize = "sm",
          onClick = function()
            submitDraft(state.draft)
          end,
        }),
      }),
      ui.row({ gap = 6 }, {
        ui.button({
          key = "sh-clip-btn",
          text = "Park Clipboard",
          glyph = "clipboard",
          variant = "secondary",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function()
            common.sendServiceCmd("shelf_add_clipboard")
          end,
        }),
        ui.button({
          key = "sh-zip-btn",
          text = if state.busy then "Zipping…" else ("ZIP Files" .. (if fileCount > 0 then (" (" .. tostring(fileCount) .. ")") else "")),
          glyph = "file-zip",
          variant = "secondary",
          controlSize = "sm",
          enabled = fileCount > 0 and not state.busy,
          onClick = zipAllFiles,
        }),
        ui.button({
          key = "sh-clear-btn",
          text = "Clear",
          glyph = "trash",
          variant = "outline",
          controlSize = "sm",
          tooltip = "Clear all unpinned items",
          enabled = #state.items > 0,
          onClick = function()
            common.sendServiceCmd("shelf_clear")
          end,
        }),
      }),
    }))

    -- ── Parked Items Card ──
    local listChildren = {}
    if #state.items == 0 then
      table.insert(listChildren, ui_h.emptyState(
        "box",
        "Shelf is empty",
        "Park clipboard files, images, links, or notes. " .. howItOpens(prefs) .. "."
      ))
    else
      listChildren = shelfView.items(state.items, {
        view = prefs.view,
        width = listW,
        prefix = "sh-",
        device = sync.deviceId,
        full = true,
        picking = state.picking,
        pick = function(id)
          state.picking = id
          onRedraw()
        end,
        extra = function(item)
          local out = {}
          if item.kind == "file" or item.kind == "image" then
            table.insert(out, { what = "reveal", glyph = "folder", tooltip = "Reveal in file manager", onClick = function()
              noctalia.revealPath(tostring(item.value or ""))
            end })
          end
          if state.kdeDevice ~= nil then
            table.insert(out, { what = "kde", glyph = "share", tooltip = "Share to " .. state.kdeDevice.name, onClick = function()
              shareItemKde(item)
            end })
          end
          return out
        end,
      })
    end

    table.insert(sections, ui_h.card("Parked Items", {
      key = "sh-list",
      glyph = "pin",
      right = if #state.items > 0 then ui_h.badge(tostring(#state.items)) else nil,
    }, listChildren))

    -- ── Device Sync & Secure Pairing Card (TwinDesk-style mTLS + 6-digit SAS) ──
    do
      local syncOn = sync.enabled == true
      local addrs = if type(sync.addresses) == "table" and #sync.addresses > 0 then tostring(sync.addresses[1]) else "127.0.0.1"
      local listenPort = tonumber(sync.port) or 47850
      local devName = tostring(sync.deviceName or "This device")
      local fpShort = tostring(sync.fingerprint or "")
      local pairedList = if type(sync.paired) == "table" then sync.paired else {}
      local nearbyList = if type(sync.nearby) == "table" then sync.nearby else {}

      local hasSyncErr = type(sync.error) == "string" and sync.error ~= ""
      local statusTxt = if hasSyncErr
        then sync.error
        elseif not syncOn then "Off · nothing listens on your network"
        else ("ID " .. fpShort .. " · " .. addrs .. ":" .. tostring(listenPort))

      local headRow = {
        ui.column({ gap = 1, flexGrow = 1 }, {
          ui.label({
            text = devName,
            fontSize = 12,
            fontWeight = "medium",
            color = "on_surface",
            maxLines = 1,
          }),
          ui.label({
            text = statusTxt,
            fontSize = 11,
            color = if hasSyncErr then "error" else "on_surface_variant",
            maxLines = 1,
          }),
        }),
      }
      if syncOn and #pairedList > 0 then
        table.insert(headRow, ui.button({
          key = "sh-sync-now-all",
          glyph = "refresh",
          glyphSize = 13,
          variant = "ghost",
          controlSize = "sm",
          tooltip = "Sync with all paired devices now",
          onClick = function()
            common.sendServiceCmd("shelf_sync_now")
          end,
        }))
      end
      table.insert(headRow, ui.button({
        key = "sh-sync-toggle",
        text = if syncOn then "Sync On" else "Turn On",
        glyph = if syncOn then "wifi" else "wifi-off",
        glyphSize = 13,
        variant = if syncOn then "primary" else "secondary",
        controlSize = "sm",
        onClick = function()
          common.sendServiceCmd("shelf_sync_config", { enabled = not syncOn })
        end,
      }))
      local syncChildren = { ui.row({ align = "center", gap = 6 }, headRow) }

      if syncOn then
        -- Paired devices
        if #pairedList > 0 then
          table.insert(syncChildren, ui.label({
            text = "Paired Devices",
            fontSize = 11,
            fontWeight = "semibold",
            color = "on_surface_variant",
          }))
          for _, p in ipairs(pairedList) do
            local pid = tostring(p.id or "")
            local isOnline = p.online == true
            local hasErr = type(p.error) == "string" and p.error ~= ""
            local sub = if hasErr
              then tostring(p.error)
              elseif (tonumber(p.lastSyncAt) or 0) > 0 then (tostring(p.host or "") .. " · synced " .. common.formatAgo((tonumber(p.lastSyncAt) or 0) / 1000))
              else (tostring(p.host or "") .. ":" .. tostring(p.port or 47850))
            table.insert(syncChildren, ui.row({
              key = "sh-peer-" .. pid,
              align = "center",
              gap = 8,
              paddingH = 9,
              paddingV = 6,
              radius = m.itemRadius,
              fill = if hasErr then "error_container/0.35" else "surface_container_high/0.60",
            }, {
              ui.box({
                width = 8,
                height = 8,
                radius = 4,
                fill = if hasErr then "error" elseif isOnline then "#30D158" else "on_surface_variant/0.5",
              }),
              ui.column({ gap = 1, flexGrow = 1 }, {
                ui.label({
                  text = tostring(p.name or pid),
                  fontSize = 12,
                  fontWeight = "medium",
                  color = "on_surface",
                  maxLines = 1,
                }),
                ui.label({
                  text = common.truncate(sub, 42),
                  fontSize = 11,
                  color = if hasErr then "error" else "on_surface_variant",
                  maxLines = 1,
                }),
              }),
              ui.button({
                key = "sh-peer-sync-" .. pid,
                glyph = "refresh",
                glyphSize = 13,
                variant = "ghost",
                controlSize = "sm",
                tooltip = "Sync now",
                onClick = function()
                  common.sendServiceCmd("shelf_sync_now", { peerId = pid })
                end,
              }),
              ui.button({
                key = "sh-peer-forget-" .. pid,
                glyph = "trash",
                glyphSize = 13,
                variant = "ghost",
                controlSize = "sm",
                tooltip = "Forget & revoke certificate",
                onClick = function()
                  common.sendServiceCmd("shelf_sync_forget", { peerId = pid })
                end,
              }),
            }))
          end
        end

        -- Nearby LAN devices (unpaired)
        local unpairedNearby = {}
        for _, nb in ipairs(nearbyList) do
          if nb.paired ~= true then
            table.insert(unpairedNearby, nb)
          end
        end
        if #unpairedNearby > 0 then
          table.insert(syncChildren, ui.label({
            text = "Nearby Devices",
            fontSize = 11,
            fontWeight = "semibold",
            color = "on_surface_variant",
          }))
          for _, nb in ipairs(unpairedNearby) do
            local nid = tostring(nb.id or "")
            table.insert(syncChildren, ui.row({
              key = "sh-nb-" .. nid,
              align = "center",
              gap = 8,
              paddingH = 9,
              paddingV = 6,
              radius = m.itemRadius,
              fill = "surface_container_high/0.55",
            }, {
              ui.glyph({ name = "device-desktop", size = 14, color = "primary" }),
              ui.column({ gap = 1, flexGrow = 1 }, {
                ui.label({
                  text = tostring(nb.name or nid),
                  fontSize = 12,
                  fontWeight = "medium",
                  color = "on_surface",
                  maxLines = 1,
                }),
                ui.label({
                  text = tostring(nb.host or "") .. ":" .. tostring(nb.port or 47850),
                  fontSize = 11,
                  color = "on_surface_variant",
                  maxLines = 1,
                }),
              }),
              ui.button({
                key = "sh-nb-pair-" .. nid,
                text = "Pair",
                glyph = "link",
                glyphSize = 12,
                variant = "primary",
                controlSize = "sm",
                onClick = function()
                  common.sendServiceCmd("shelf_sync_pair", { peerId = nid })
                end,
              }),
            }))
          end
        end

        -- Direct IP[:port] pairing (Tailscale / WireGuard / isolated Wi-Fi)
        table.insert(syncChildren, ui.row({ align = "center", gap = 6 }, {
          ui.input({
            key = "sh-pair-ip-" .. tostring(state.pairInputRev),
            value = "",
            placeholder = "Pair by IP[:port] (LAN / Tailscale)…",
            flexGrow = 1,
            controlSize = "sm",
            onChange = function(v)
              state.pairAddrDraft = tostring(v or "")
            end,
            onSubmit = function(v)
              submitManualPair(v)
            end,
          }),
          ui.button({
            key = "sh-pair-ip-btn",
            text = "Pair",
            glyph = "link",
            variant = "secondary",
            controlSize = "sm",
            onClick = function()
              submitManualPair(state.pairAddrDraft)
            end,
          }),
        }))
      end

      local syncBadgeTxt = if not syncOn
        then "Off"
        elseif hasSyncErr then "Error"
        elseif (tonumber(sync.connectedCount) or 0) > 0 then (tostring(sync.connectedCount) .. " online")
        elseif #pairedList > 0 then (tostring(#pairedList) .. " paired")
        else "LAN Ready"

      table.insert(sections, ui_h.card("Device Sync & Pairing", {
        key = "sh-sync-card",
        glyph = "devices",
        right = ui_h.badge(
          syncBadgeTxt,
          if syncOn and (tonumber(sync.connectedCount) or 0) > 0 then "#30D15828" else "surface_container_high",
          if syncOn and (tonumber(sync.connectedCount) or 0) > 0 then "#30D158" else "on_surface_variant"
        ),
      }, syncChildren))
    end

    -- ── Shelf Settings Card (the last one, or the first one while it is open) ──
    do
      local autoSync = sync.autoSync ~= false
      local syncFiles = sync.syncFiles ~= false
      local maxFileMb = tostring(tonumber(sync.maxFileMb) or 25)

      local function prefToggle(key: string, label: string, active: boolean, onClick: () -> (), tip: string?)
        return ui.button({
          key = key,
          text = label,
          variant = if active then "primary" else "secondary",
          controlSize = "sm",
          flexGrow = 1,
          tooltip = tip,
          onClick = onClick,
        })
      end

      local settingsChildren = {
        ui.row({ align = "center", gap = 6 }, {
          ui.label({
            text = if state.settingsOpen then "" else howItOpens(prefs), -- open, it is next to the picture
            fontSize = 11,
            color = "on_surface_variant",
            flexGrow = 1,
            maxLines = 1,
          }),
          ui.button({
            key = "sh-cfg-expand",
            text = if state.settingsOpen then "Hide" else "Configure",
            glyph = if state.settingsOpen then "chevron-up" else "adjustments",
            glyphSize = 13,
            variant = if state.settingsOpen then "secondary" else "ghost",
            controlSize = "sm",
            onClick = function()
              state.settingsOpen = not state.settingsOpen
              onRedraw()
            end,
          }),
        }),
      }

      if state.settingsOpen then
        local body = placeSettings(prefs, listW - 20, prefToggle)
        for _, node in ipairs({
          ui.label({ text = "Sync Options", fontSize = 11, fontWeight = "semibold", color = "on_surface_variant" }),
          ui.row({ gap = 6 }, {
            prefToggle("sh-p-autosync", "Auto-Sync Changes", autoSync, function()
              common.sendServiceCmd("shelf_sync_config", { autoSync = not autoSync })
            end, "Automatically push Shelf changes to paired devices"),
            prefToggle("sh-p-syncfiles", "Sync Files & Images", syncFiles, function()
              common.sendServiceCmd("shelf_sync_config", { syncFiles = not syncFiles })
            end, "Transfer parked file & image payloads over mTLS"),
          }),
          ui.column({ gap = 4 }, {
            ui.label({ text = "Max synced file size", fontSize = 11, color = "on_surface_variant" }),
            ui.segmented({
              key = "sh-maxfile-seg",
              options = MAX_FILE_OPTIONS,
              selectedIndex = optionIndex(MAX_FILE_OPTIONS, maxFileMb),
              onChange = function(_idx, val)
                common.sendServiceCmd("shelf_sync_config", { maxFileMb = tonumber(val) or 25 })
              end,
            }),
          }),
          ui.row({ align = "center", gap = 6 }, {
            ui.input({
              key = "sh-devname-" .. tostring(state.nameInputRev),
              value = tostring(sync.deviceName or ""),
              placeholder = "Device name for pairing…",
              flexGrow = 1,
              controlSize = "sm",
              onChange = function(v)
                state.deviceNameDraft = tostring(v or "")
              end,
              onSubmit = function(v)
                local nm = noctalia.string.trim(tostring(v or ""))
                if nm ~= "" then
                  common.sendServiceCmd("shelf_sync_config", { deviceName = nm })
                  noctalia.osd.show("check", "Device name saved")
                end
              end,
            }),
            ui.button({
              key = "sh-devname-save",
              text = "Rename",
              variant = "secondary",
              controlSize = "sm",
              onClick = function()
                local nm = noctalia.string.trim(state.deviceNameDraft)
                if nm ~= "" then
                  common.sendServiceCmd("shelf_sync_config", { deviceName = nm })
                  noctalia.osd.show("check", "Device name saved")
                end
              end,
            }),
          }),
        }) do
          table.insert(body, node)
        end
        table.insert(settingsChildren, ui.column({
          key = "sh-cfg-body",
          gap = 8,
          padding = 10,
          radius = m.itemRadius,
          fill = "surface_container_high/0.60",
        }, body))
      end

      table.insert(sections, if state.settingsOpen then settingsAt else #sections + 1, ui_h.card("Shelf Settings", {
        key = "sh-settings-card",
        glyph = "settings",
      }, settingsChildren))
    end

    return ui.column({ gap = 10 }, sections)
  end

  return api
end

return M
