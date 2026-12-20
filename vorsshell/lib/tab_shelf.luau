--!nonstrict
-- Quick Shelf tab view: Park files, links, and text snippets; pin favorites,
-- open/reveal files natively, ZIP parked files via shelf-tool, and share via KDE Connect.

local common = require("./common.luau")
local ui_h = require("./ui_helpers.luau")

local M = {}

function M.create(onRedraw: () -> ())
  local pluginDir = noctalia.pluginDir() or "."
  local dataDir = noctalia.pluginDataDir() or "/tmp/vorsshell"
  local shelfTool = pluginDir .. "/scripts/shelf-tool"
  local shelfStore = dataDir .. "/shelf-store"

  local state = {
    items = noctalia.state.get("shelf_items") or {},
    draft = "",
    inputRev = 1,
    kdeDevice = nil :: { id: string, name: string }?,
    busy = false,
  }

  noctalia.state.watch("shelf_items", function(v)
    if type(v) == "table" then
      state.items = v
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

  local function zipAllFiles()
    local files = {}
    for _, item in ipairs(state.items) do
      if item.kind == "file" and type(item.value) == "string" and noctalia.fileExists(item.value) then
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
    probeKdeConnect()
  end

  function api.onClose() end

  function api.headerActions()
    return {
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
    }
  end

  function api.subtitle(): string
    local n = #state.items
    local pinned = 0
    for _, it in ipairs(state.items) do
      if it.pinned then
        pinned += 1
      end
    end
    if n > 0 then
      return tostring(n) .. " parked" .. (if pinned > 0 then (" · " .. tostring(pinned) .. " pinned") else "")
    end
    return "Park files, links & notes for quick reuse"
  end

  function api.build()
    local sections = {}
    local fileCount = 0
    for _, it in ipairs(state.items) do
      if it.kind == "file" then
        fileCount += 1
      end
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
        "Park clipboard text, links, or absolute file paths for instant copying, revealing, zipping, or sharing."
      ))
    else
      -- Show pinned items first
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
        local icon = if item.kind == "link" then "link" elseif item.kind == "file" then "folder" else "clipboard"
        local val = tostring(item.value or "")
        local acts = {
          ui.button({
            key = "sh-cp-" .. tostring(item.id or i),
            glyph = "copy",
            glyphSize = 13,
            variant = "ghost",
            controlSize = "sm",
            tooltip = "Copy",
            onClick = function()
              noctalia.copyToClipboard(val, "text/plain")
              noctalia.osd.show("copy", "Copied from Shelf")
            end,
          }),
        }
        if item.kind == "file" then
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

        table.insert(listChildren, ui.row({
          key = "sh-row-" .. tostring(item.id or i),
          align = "center",
          gap = 8,
          paddingH = 9,
          paddingV = 7,
          fill = if item.pinned then "primary_container/0.35" else "surface_container_high/0.55",
          radius = ui_h.metrics().itemRadius,
        }, {
          ui.glyph({ name = icon, size = 15, color = "primary" }),
          ui.column({ gap = 1, flexGrow = 1 }, {
            ui.label({
              text = tostring(item.label or val),
              fontSize = 12,
              fontWeight = "medium",
              color = "on_surface",
              maxLines = 1,
            }),
            if item.label ~= val then ui.label({
              text = common.truncate(val, 46),
              fontSize = 11,
              color = "on_surface_variant",
              maxLines = 1,
            }) else nil,
          }),
          ui.row({ align = "center", gap = 2 }, acts),
        }))
      end
    end

    table.insert(sections, ui_h.card("Parked Items", {
      key = "sh-list",
      glyph = "pin",
      right = if #state.items > 0 then ui_h.badge(tostring(#state.items)) else nil,
    }, listChildren))

    return ui.column({ gap = 10 }, sections)
  end

  return api
end

return M
