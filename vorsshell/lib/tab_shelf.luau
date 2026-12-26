--!nonstrict
-- Quick Shelf tab view: Park files, images, links, and text snippets; pin favorites,
-- open/reveal files natively, convert and ZIP parked files via shelf-tool, share via KDE Connect,
-- securely pair & sync across devices (TwinDesk-style mTLS + 6-digit SAS), and
-- configure hover-edge Shelf settings right inside the Shelf section.

local common = require("./common.luau")
local ui_h = require("./ui_helpers.luau")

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

local function optionIndex(list: { { label: string, value: string } }, val: string): number
  for i, opt in ipairs(list) do
    if opt.value == val then
      return i - 1
    end
  end
  return 0
end

local function itemGlyph(kind: string?): string
  if kind == "link" then
    return "link"
  elseif kind == "image" then
    return "photo"
  elseif kind == "file" then
    return "folder"
  end
  return "clipboard"
end

function M.create(onRedraw: () -> ())
  local pluginDir = noctalia.pluginDir() or "."
  local dataDir = noctalia.pluginDataDir() or "/tmp/vorsshell"
  local shelfTool = pluginDir .. "/scripts/shelf-tool"
  local shelfStore = dataDir .. "/shelf-store"

  local state = {
    items = noctalia.state.get("shelf_items") or {},
    prefs = noctalia.state.get("shelf_prefs") or {
      hoverEnabled = true,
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

  function api.onClose() end

  function api.headerActions()
    return {
      ui.button({
        key = "sh-hdr-overlay",
        glyph = "layout-sidebar-right",
        glyphSize = 15,
        variant = "ghost",
        controlSize = "sm",
        tooltip = "Toggle minimal hover Shelf card",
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
        tooltip = "Shelf hover & sync settings",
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
    elseif state.prefs.hoverEnabled ~= false then
      table.insert(parts, "hover " .. tostring(state.prefs.edge or "right"))
    end
    if #parts > 0 then
      return table.concat(parts, " · ")
    end
    return "Park files, links & notes · pair & sync across devices"
  end

  function api.build()
    local m = ui_h.metrics()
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
        "Park clipboard files, images, links, or notes — or hover the screen edge strip for the minimal overlay."
      ))
    else
      local ordered = {}
      for _, it in ipairs(state.items) do
        if it.pinned then
          table.insert(ordered, it)
        end
      end
      for _, it in ipairs(state.items) do
        if not it.pinned then
          table.insert(ordered, it)
        end
      end

      for i, item in ipairs(ordered) do
        local icon = itemGlyph(item.kind)
        local val = tostring(item.value or "")
        local isRemote = type(item.originDevice) == "string"
          and item.originDevice ~= ""
          and localDevId ~= ""
          and item.originDevice ~= localDevId
        local subParts = {}
        if isRemote and type(item.originName) == "string" and item.originName ~= "" then
          table.insert(subParts, "from " .. item.originName)
        end
        if item.label ~= val and val ~= "" then
          table.insert(subParts, common.truncate(val, 40))
        end
        local subLine = if #subParts > 0 then table.concat(subParts, " · ") else nil

        local acts = {
          ui.button({
            key = "sh-cp-" .. tostring(item.id or i),
            glyph = "copy",
            glyphSize = 13,
            variant = "ghost",
            controlSize = "sm",
            tooltip = if item.kind == "file" or item.kind == "image" then "Copy file to clipboard" else "Copy",
            onClick = function()
              common.sendServiceCmd("shelf_copy_item", { id = item.id })
            end,
          }),
        }
        if item.kind == "file" or item.kind == "image" then
          table.insert(acts, ui.button({
            key = "sh-open-" .. tostring(item.id or i),
            glyph = "external-link",
            glyphSize = 13,
            variant = "ghost",
            controlSize = "sm",
            tooltip = "Open file",
            onClick = function()
              noctalia.openPath(val)
            end,
          }))
          table.insert(acts, ui.button({
            key = "sh-rev-" .. tostring(item.id or i),
            glyph = "folder",
            glyphSize = 13,
            variant = "ghost",
            controlSize = "sm",
            tooltip = "Reveal in file manager",
            onClick = function()
              noctalia.revealPath(val)
            end,
          }))
        elseif item.kind == "link" then
          table.insert(acts, ui.button({
            key = "sh-open-" .. tostring(item.id or i),
            glyph = "external-link",
            glyphSize = 13,
            variant = "ghost",
            controlSize = "sm",
            tooltip = "Open URL",
            onClick = function()
              noctalia.runAsync({ "xdg-open", val })
            end,
          }))
        end
        if state.kdeDevice ~= nil then
          table.insert(acts, ui.button({
            key = "sh-kde-" .. tostring(item.id or i),
            glyph = "share",
            glyphSize = 13,
            variant = "ghost",
            controlSize = "sm",
            tooltip = "Share to " .. state.kdeDevice.name,
            onClick = function()
              shareItemKde(item)
            end,
          }))
        end
        table.insert(acts, ui.button({
          key = "sh-pin-" .. tostring(item.id or i),
          glyph = if item.pinned then "pinned" else "pin",
          glyphSize = 13,
          variant = if item.pinned then "primary" else "ghost",
          controlSize = "sm",
          tooltip = if item.pinned then "Unpin" else "Pin",
          onClick = function()
            common.sendServiceCmd("shelf_toggle_pin", { id = item.id })
          end,
        }))
        table.insert(acts, ui.button({
          key = "sh-rm-" .. tostring(item.id or i),
          glyph = "x",
          glyphSize = 13,
          variant = "ghost",
          controlSize = "sm",
          tooltip = "Remove",
          onClick = function()
            common.sendServiceCmd("shelf_remove", { id = item.id })
          end,
        }))

        local info = {
          ui.label({
            text = tostring(item.label or val),
            fontSize = 12,
            fontWeight = "medium",
            color = "on_surface",
            maxLines = 1,
          }),
        }
        if subLine ~= nil then
          table.insert(info, ui.label({
            text = subLine,
            fontSize = 11,
            color = "on_surface_variant",
            maxLines = 1,
          }))
        end
        table.insert(info, ui_h.convertLine(item))

        table.insert(listChildren, ui.row({
          key = "sh-row-" .. tostring(item.id or i),
          align = "center",
          gap = 8,
          paddingH = 9,
          paddingV = 7,
          fill = if item.pinned then "primary_container/0.35" else "surface_container_high/0.55",
          radius = m.itemRadius,
        }, {
          ui.glyph({ name = icon, size = 15, color = "primary" }),
          ui.column({ gap = 1, flexGrow = 1 }, info),
          ui.row({ align = "center", gap = 2 }, acts),
        }))
      end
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

    -- ── Shelf Settings Card (collapsible, lives right under Shelf in panel) ──
    do
      local hoverOn = prefs.hoverEnabled ~= false
      local edgeSel = tostring(prefs.edge or "right")
      local posSel = tostring(prefs.position or "center")
      local stripLen = common.clamp(tonumber(prefs.stripLength) or 200, 60, 600)
      local stripThick = common.clamp(tonumber(prefs.stripThickness) or 4, 2, 12)
      local dwellMs = common.clamp(tonumber(prefs.dwellMs) or 120, 0, 600)
      local showBadge = prefs.showBadge ~= false
      local autoHide = prefs.autoHide ~= false
      local clearOnClose = prefs.clearOnClose == true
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
            text = if hoverOn
              then string.format("Hover %s edge (%s) · %dms dwell%s", edgeSel, posSel, dwellMs, if autoHide then " · auto-hide" else "")
              else "Edge hover strip disabled",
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
        table.insert(settingsChildren, ui.column({
          key = "sh-cfg-body",
          gap = 8,
          padding = 10,
          radius = m.itemRadius,
          fill = "surface_container_high/0.60",
        }, {
          ui.row({ gap = 6 }, {
            prefToggle("sh-p-hover", "Open on Hover", hoverOn, function()
              common.sendServiceCmd("shelf_set_pref", { key = "hoverEnabled", value = not hoverOn })
            end, "Show a thin screen-edge strip that opens the minimal Shelf on hover"),
            prefToggle("sh-p-badge", "Edge Count Badge", showBadge, function()
              common.sendServiceCmd("shelf_set_pref", { key = "showBadge", value = not showBadge })
            end, "Show a compact count pill on the edge while items are parked"),
          }),
          ui.row({ gap = 6 }, {
            prefToggle("sh-p-autohide", "Auto-Hide on Leave", autoHide, function()
              common.sendServiceCmd("shelf_set_pref", { key = "autoHide", value = not autoHide })
            end, "Collapse the hover Shelf card automatically when the cursor leaves"),
            prefToggle("sh-p-clear", "Clear on Close", clearOnClose, function()
              common.sendServiceCmd("shelf_set_pref", { key = "clearOnClose", value = not clearOnClose })
            end, "Clear unpinned items when closing the Shelf manually"),
          }),
          ui.column({ gap = 4 }, {
            ui.label({ text = "Hover strip edge", fontSize = 11, color = "on_surface_variant" }),
            ui.segmented({
              key = "sh-edge-seg",
              options = EDGE_OPTIONS,
              selectedIndex = optionIndex(EDGE_OPTIONS, edgeSel),
              onChange = function(_idx, val)
                common.sendServiceCmd("shelf_set_pref", { key = "edge", value = tostring(val) })
              end,
            }),
          }),
          ui.column({ gap = 4 }, {
            ui.label({ text = "Position along edge", fontSize = 11, color = "on_surface_variant" }),
            ui.segmented({
              key = "sh-pos-seg",
              options = POS_OPTIONS,
              selectedIndex = optionIndex(POS_OPTIONS, posSel),
              onChange = function(_idx, val)
                common.sendServiceCmd("shelf_set_pref", { key = "position", value = tostring(val) })
              end,
            }),
          }),
          ui.row({ align = "center", gap = 8 }, {
            ui.label({ text = "Hover delay (" .. tostring(math.floor(dwellMs)) .. "ms)", fontSize = 11, color = "on_surface_variant", width = 128 }),
            ui.slider({
              key = "sh-dwell-sl",
              min = 0,
              max = 600,
              step = 30,
              value = dwellMs,
              flexGrow = 1,
              controlSize = "sm",
              onDragEnd = function(v)
                common.sendServiceCmd("shelf_set_pref", { key = "dwellMs", value = math.floor((tonumber(v) or dwellMs) + 0.5) })
              end,
            }),
          }),
          ui.row({ align = "center", gap = 8 }, {
            ui.label({ text = "Strip length (" .. tostring(math.floor(stripLen)) .. "px)", fontSize = 11, color = "on_surface_variant", width = 128 }),
            ui.slider({
              key = "sh-len-sl",
              min = 60,
              max = 600,
              step = 20,
              value = stripLen,
              flexGrow = 1,
              controlSize = "sm",
              onDragEnd = function(v)
                common.sendServiceCmd("shelf_set_pref", { key = "stripLength", value = math.floor((tonumber(v) or stripLen) + 0.5) })
              end,
            }),
          }),
          ui.row({ align = "center", gap = 8 }, {
            ui.label({ text = "Strip thickness (" .. tostring(math.floor(stripThick)) .. "px)", fontSize = 11, color = "on_surface_variant", width = 128 }),
            ui.slider({
              key = "sh-thick-sl",
              min = 2,
              max = 12,
              step = 1,
              value = stripThick,
              flexGrow = 1,
              controlSize = "sm",
              onDragEnd = function(v)
                common.sendServiceCmd("shelf_set_pref", { key = "stripThickness", value = math.floor((tonumber(v) or stripThick) + 0.5) })
              end,
            }),
          }),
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
        }))
      end

      table.insert(sections, ui_h.card("Shelf Settings", {
        key = "sh-settings-card",
        glyph = "settings",
      }, settingsChildren))
    end

    return ui.column({ gap = 10 }, sections)
  end

  return api
end

return M
