--!nonstrict
-- Tools tab view: Capture/OCR/Color Pick/Screen Record (gpu-screen-recorder),
-- Media Tools (ffmpeg), Listening Ports manager, System Cleaner (caches, Nix GC,
-- journal vacuum, messaging downloads), and Packages overview.
-- `section` limits the view to one card (the hub shows one at a time); nil shows all.

local common = require("./common.luau")
local S = require("./settings.luau")
local ui_h = require("./ui_helpers.luau")

local M = {}

function M.create(onRedraw: () -> ())
  local pluginDir = noctalia.pluginDir() or "."
  local toolSys = pluginDir .. "/scripts/tool-sys"

  local state = {
    ports = nil :: { any }?,
    portsBusy = false,
    caches = nil :: { any }?,
    cacheBusy = false,
    downloads = nil :: { any }?,
    confirmGc = false,
    recording = false,
    lastRecording = "",
    mediaPath = "",
    mediaBusy = false,
    pkgNix = nil :: number?,
    pkgFlatpak = nil :: number?,
  }

  local function checkRecording()
    noctalia.processMatches(function(matched)
      if state.recording ~= matched then
        state.recording = matched
        onRedraw()
      end
    end, "gpu-screen-recorder")
  end

  local function toggleRecording()
    if state.recording then
      noctalia.runAsync({ "pkill", "-INT", "-x", "gpu-screen-recorder" }, function()
        state.recording = false
        noctalia.osd.show("video", "Recording saved")
        if state.lastRecording ~= "" then
          noctalia.revealPath(state.lastRecording)
        end
        onRedraw()
      end)
    else
      local outDir = noctalia.expandPath("~/Videos")
      noctalia.mkdirAll(outDir)
      local outPath = outDir .. "/vorsshell-" .. noctalia.formatTime("{:%Y%m%d-%H%M%S}") .. ".mp4"
      state.lastRecording = outPath
      local ok = noctalia.runAsync({
        "gpu-screen-recorder", "-w", "screen", "-f", "60", "-a", "default_output", "-o", outPath,
      })
      if ok then
        state.recording = true
        noctalia.osd.show("video", "Recording started")
        onRedraw()
      end
    end
  end

  local function runFfmpegTool(kind: string)
    local p = noctalia.string.trim(state.mediaPath)
    if p == "" then
      local clip = noctalia.string.trim(noctalia.clipboardText() or "")
      if clip ~= "" and noctalia.fileExists(clip) then
        p = clip
      end
    end
    if p == "" or not noctalia.fileExists(p) then
      noctalia.osd.show("video", "Enter or copy a valid file path", { inactive = true })
      return
    end
    local abs = noctalia.expandPath(p)
    local stem = string.match(abs, "^(.+)%.[^./]+$") or abs
    local outPath = ""
    local argv = {}
    if kind == "mp3" then
      outPath = stem .. ".mp3"
      argv = { "ffmpeg", "-y", "-i", abs, "-vn", "-q:a", "2", outPath }
    elseif kind == "gif" then
      outPath = stem .. ".gif"
      argv = { "ffmpeg", "-y", "-i", abs, "-vf", "fps=15,scale=720:-1:flags=lanczos", outPath }
    else
      outPath = stem .. "-compressed.mp4"
      argv = { "ffmpeg", "-y", "-i", abs, "-c:v", "libx264", "-crf", "26", "-preset", "fast", "-c:a", "aac", outPath }
    end
    state.mediaBusy = true
    onRedraw()
    noctalia.runAsync(argv, function(r)
      state.mediaBusy = false
      if r.exitCode == 0 then
        noctalia.osd.show("video", "Saved " .. (string.match(outPath, "([^/]+)$") or "output"))
        noctalia.revealPath(outPath)
      else
        noctalia.notifyError("Media Tool", r.stderr or "ffmpeg failed")
      end
      onRedraw()
    end, 60000)
  end

  local function scanPorts()
    if state.portsBusy then
      return
    end
    state.portsBusy = true
    onRedraw()
    noctalia.runAsync({ "python3", "-I", toolSys, "ports" }, function(res)
      state.portsBusy = false
      if res.exitCode == 0 and res.stdout then
        local d = noctalia.json.decode(res.stdout)
        if type(d) == "table" then
          table.sort(d, function(a, b)
            local pa = (tonumber(a.pid) or 0) > 0
            local pb = (tonumber(b.pid) or 0) > 0
            if pa ~= pb then
              return pa
            end
            return (tonumber(a.port) or 0) < (tonumber(b.port) or 0)
          end)
          state.ports = d
        end
      end
      onRedraw()
    end, 8000)
  end

  local function scanCaches()
    if state.cacheBusy then
      return
    end
    state.cacheBusy = true
    onRedraw()
    noctalia.runAsync({ "python3", "-I", toolSys, "cache" }, function(res)
      state.cacheBusy = false
      if res.exitCode == 0 and res.stdout then
        local d = noctalia.json.decode(res.stdout)
        if type(d) == "table" then
          state.caches = d
        end
      end
      onRedraw()
    end, 15000)

    local days = S.get("downloads_retention_days")
    noctalia.runAsync({ "python3", "-I", toolSys, "downloads", tostring(days) }, function(res)
      if res.exitCode == 0 and res.stdout then
        local d = noctalia.json.decode(res.stdout)
        if type(d) == "table" then
          state.downloads = d
          onRedraw()
        end
      end
    end, 10000)
  end

  local function probePackages()
    if noctalia.commandExists("nix") then
      noctalia.runAsync({ "nix", "profile", "list", "--json" }, function(r)
        if r.exitCode == 0 and r.stdout then
          local d = noctalia.json.decode(r.stdout)
          if type(d) == "table" and type(d.elements) == "table" then
            local n = 0
            for _ in pairs(d.elements) do n += 1 end
            state.pkgNix = n
            onRedraw()
          end
        end
      end, 6000)
    end
    if noctalia.commandExists("flatpak") then
      noctalia.runAsync({ "flatpak", "list", "--app", "--columns=application" }, function(r)
        if r.exitCode == 0 and r.stdout then
          local n = 0
          for line in string.gmatch(r.stdout, "[^\r\n]+") do
            if noctalia.string.trim(line) ~= "" then n += 1 end
          end
          state.pkgFlatpak = n
          onRedraw()
        end
      end, 6000)
    end
  end

  local api = {}

  function api.onOpen(section: string?)
    if section == nil or section == "capture" then
      checkRecording()
    end
    if section == nil or section == "ports" then
      scanPorts()
    end
    if section == nil or section == "packages" then
      probePackages()
    end
  end

  function api.onClose()
    state.confirmGc = false
  end

  function api.headerActions(section: string?)
    if section ~= nil and section ~= "ports" and section ~= "packages" then
      return {}
    end
    return {
      ui.button({
        key = "tools-refresh",
        glyph = "refresh",
        glyphSize = 15,
        variant = "ghost",
        controlSize = "sm",
        tooltip = "Refresh ports & packages",
        onClick = function()
          checkRecording()
          scanPorts()
          probePackages()
        end,
      }),
    }
  end

  function api.subtitle(): string
    if state.recording then
      return "Recording screen · capture, ports & cleaner"
    end
    if type(state.ports) == "table" then
      return tostring(#state.ports) .. " listening ports · capture, media & cleaner"
    end
    return "Capture, recording, media, ports & cleaner"
  end

  function api.build(section: string?)
    local sections = {}
    local function add(id: string, card: any)
      if section == nil or section == id then
        table.insert(sections, card)
      end
    end
    local isUmbriel = noctalia.compositor.name() == "umbriel"

    -- ── Capture, OCR & Screen Record Card ──
    local capChildren = {
      ui.row({ gap = 6 }, {
        ui.button({
          key = "cap-ocr",
          text = "OCR",
          glyph = "scan",
          variant = "secondary",
          controlSize = "sm",
          flexGrow = 1,
          enabled = noctalia.commandExists("grim") and noctalia.commandExists("slurp") and noctalia.commandExists("tesseract"),
          onClick = function()
            noctalia.runAsync("grim -g \"$(slurp)\" - | tesseract stdin stdout 2>/dev/null | wl-copy", function(r)
              if r.exitCode == 0 then
                noctalia.osd.show("scan", "OCR text copied")
              end
            end, 30000)
          end,
        }),
        ui.button({
          key = "cap-color",
          text = "Color Pick",
          glyph = "palette",
          variant = "secondary",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function()
            noctalia.runAsync({ "noctalia", "msg", "color-pick" })
          end,
        }),
        ui.button({
          key = "cap-rec",
          text = if state.recording then "Stop Rec" else "Record",
          glyph = if state.recording then "player-stop" else "video",
          variant = if state.recording then "destructive" else "secondary",
          controlSize = "sm",
          flexGrow = 1,
          enabled = noctalia.commandExists("gpu-screen-recorder"),
          onClick = toggleRecording,
        }),
      }),
    }

    if isUmbriel then
      table.insert(capChildren, ui.row({ gap = 6 }, {
        ui.button({
          key = "shot-reg",
          text = "Shot Region",
          glyph = "camera",
          variant = "outline",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function() noctalia.umbriel.action({ action = "screenshot-region" }) end,
        }),
        ui.button({
          key = "shot-win",
          text = "Shot Window",
          variant = "outline",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function() noctalia.umbriel.action({ action = "screenshot-window" }) end,
        }),
        ui.button({
          key = "shot-out",
          text = "Shot Screen",
          variant = "outline",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function() noctalia.umbriel.action({ action = "screenshot-output" }) end,
        }),
      }))
    end

    add("capture", ui_h.card("Capture & Screen Recording", {
      key = "tools-capture",
      glyph = "camera",
      right = if state.recording then ui_h.badge("REC", "error_container", "error") else nil,
    }, capChildren))

    -- ── Media Tools Card (ffmpeg) ──
    if noctalia.commandExists("ffmpeg") then
      add("media", ui_h.card("Media Tools (ffmpeg)", {
        key = "tools-media",
        glyph = "video",
      }, {
        ui.input({
          key = "media-path-input",
          value = state.mediaPath,
          placeholder = "File path (or leave blank to use clipboard path)…",
          controlSize = "sm",
          onChange = function(v)
            state.mediaPath = tostring(v or "")
          end,
        }),
        ui.row({ gap = 6 }, {
          ui.button({
            key = "med-mp4",
            text = if state.mediaBusy then "Working…" else "Compress MP4",
            variant = "secondary",
            controlSize = "sm",
            flexGrow = 1,
            enabled = not state.mediaBusy,
            onClick = function() runFfmpegTool("mp4") end,
          }),
          ui.button({
            key = "med-mp3",
            text = "Extract MP3",
            glyph = "music",
            glyphSize = 13,
            variant = "secondary",
            controlSize = "sm",
            flexGrow = 1,
            enabled = not state.mediaBusy,
            onClick = function() runFfmpegTool("mp3") end,
          }),
          ui.button({
            key = "med-gif",
            text = "To GIF",
            variant = "outline",
            controlSize = "sm",
            enabled = not state.mediaBusy,
            onClick = function() runFfmpegTool("gif") end,
          }),
        }),
      }))
    end

    -- ── Listening Ports Card ──
    local portChildren = {}
    if state.portsBusy then
      table.insert(portChildren, ui.label({ text = "Scanning listening ports…", fontSize = 12, color = "on_surface_variant" }))
    elseif type(state.ports) ~= "table" or #state.ports == 0 then
      table.insert(portChildren, ui.label({ text = "No user listening TCP/UDP ports found.", fontSize = 12, color = "on_surface_variant" }))
    else
      for i = 1, math.min(10, #state.ports) do
        local p = state.ports[i]
        local pid = tonumber(p.pid)
        table.insert(portChildren, ui.row({
          key = "port-" .. tostring(p.port or i) .. "-" .. tostring(pid or i),
          align = "center",
          gap = 8,
          paddingH = 8,
          paddingV = 5,
          fill = "surface_container_high/0.55",
          radius = ui_h.metrics().chipRadius,
        }, {
          ui_h.badge(":" .. tostring(p.port or "?"), "primary_container/0.65", "primary"),
          ui.column({ gap = 0, flexGrow = 1 }, {
            ui.label({
              text = if p.proc and p.proc ~= "" then tostring(p.proc) else "system service",
              fontSize = 12,
              fontWeight = "medium",
              color = "on_surface",
              maxLines = 1,
            }),
            ui.label({
              text = tostring(p.proto or "tcp") .. " · " .. tostring(p.addr or "*") .. (if pid ~= nil and pid > 0 then (" · PID " .. tostring(pid)) else ""),
              fontSize = 11,
              color = "on_surface_variant",
              maxLines = 1,
            }),
          }),
          if pid ~= nil and pid > 0 then ui.button({
            glyph = "x",
            glyphSize = 13,
            variant = "ghost",
            controlSize = "sm",
            tooltip = "Terminate PID " .. tostring(pid),
            onClick = function()
              noctalia.runAsync({ "kill", "-TERM", tostring(pid) }, function()
                noctalia.osd.show("plug", "Terminated PID " .. tostring(pid))
                scanPorts()
              end)
            end,
          }) else nil,
        }))
      end
    end
    add("ports", ui_h.card("Listening Ports", {
      key = "tools-ports",
      glyph = "plug",
      right = ui.button({
        glyph = "refresh",
        glyphSize = 13,
        variant = "ghost",
        controlSize = "sm",
        onClick = scanPorts,
      }),
    }, portChildren))

    -- ── System Cleaner & Nix GC Card ──
    local cleanChildren = {
      ui.row({ gap = 6 }, {
        ui.button({
          key = "cl-scan",
          text = if state.cacheBusy then "Scanning…" else "Scan Caches",
          glyph = "search",
          variant = "secondary",
          controlSize = "sm",
          flexGrow = 1,
          enabled = not state.cacheBusy,
          onClick = scanCaches,
        }),
        ui.button({
          key = "cl-gc",
          text = if state.confirmGc then "Confirm GC" else "Nix GC",
          glyph = "archive",
          variant = if state.confirmGc then "destructive" else "outline",
          controlSize = "sm",
          enabled = noctalia.commandExists("nix-collect-garbage"),
          onClick = function()
            if not state.confirmGc then
              state.confirmGc = true
              onRedraw()
            else
              state.confirmGc = false
              noctalia.runInTerminal("nix-collect-garbage --delete-older-than 14d; read -p 'Press Enter to close...'")
              onRedraw()
            end
          end,
        }),
        ui.button({
          key = "cl-journal",
          text = "Journal 7d",
          variant = "outline",
          controlSize = "sm",
          tooltip = "Vacuum systemd journal older than 7 days",
          enabled = noctalia.commandExists("journalctl") and common.rootRunner() ~= nil,
          onClick = function()
            noctalia.runAsync({ common.rootRunner() or "pkexec", "journalctl", "--vacuum-time=7d" }, function(r)
              if r.exitCode == 0 then
                noctalia.osd.show("trash", "Journal vacuumed")
              end
            end, 20000)
          end,
        }),
      }),
    }

    if type(state.caches) == "table" and #state.caches > 0 then
      for i = 1, math.min(6, #state.caches) do
        local c = state.caches[i]
        table.insert(cleanChildren, ui.row({
          key = "cache-" .. tostring(c.name or i),
          align = "center",
          gap = 8,
        }, {
          ui.label({ text = tostring(c.name or ""), fontSize = 12, color = "on_surface", flexGrow = 1, maxLines = 1 }),
          ui.label({ text = common.formatBytes(c.bytes), fontSize = 12, color = "on_surface_variant" }),
          ui.button({
            glyph = "trash",
            glyphSize = 13,
            variant = "ghost",
            controlSize = "sm",
            tooltip = "Move to Trash",
            onClick = function()
              noctalia.runAsync({ "gio", "trash", tostring(c.path or "") }, function(r)
                if r.exitCode == 0 then
                  noctalia.osd.show("trash", "Trashed " .. tostring(c.name))
                  scanCaches()
                end
              end)
            end,
          }),
        }))
      end
    end

    if type(state.downloads) == "table" and #state.downloads > 0 then
      local totalBytes = 0
      for _, dl in ipairs(state.downloads) do
        totalBytes += tonumber(dl.bytes) or 0
      end
      table.insert(cleanChildren, ui_h.metricRow(
        "Old messaging downloads",
        tostring(#state.downloads) .. " files · " .. common.formatBytes(totalBytes),
        "on_surface_variant"
      ))
    end

    add("cleaner", ui_h.card("System Cleaner", {
      key = "tools-cleaner",
      glyph = "trash",
    }, cleanChildren))

    -- ── Packages Card ──
    if state.pkgNix ~= nil or state.pkgFlatpak ~= nil then
      local pkgChildren = {}
      if state.pkgNix ~= nil then
        table.insert(pkgChildren, ui_h.metricRow("Nix profile packages", tostring(state.pkgNix)))
      end
      if state.pkgFlatpak ~= nil then
        table.insert(pkgChildren, ui_h.metricRow("Flatpak apps", tostring(state.pkgFlatpak)))
      end
      local pkgBtns = {}
      if noctalia.commandExists("nix") then
        table.insert(pkgBtns, ui.button({
          key = "pkg-nix-term",
          text = "Nix Profile",
          variant = "secondary",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function()
            noctalia.runInTerminal("nix profile list; read -p 'Press Enter to close...'")
          end,
        }))
      end
      if noctalia.commandExists("flatpak") then
        table.insert(pkgBtns, ui.button({
          key = "pkg-fp-upd",
          text = "Update Flatpaks",
          variant = "outline",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function()
            noctalia.runInTerminal("flatpak update; read -p 'Press Enter to close...'")
          end,
        }))
      end
      if #pkgBtns > 0 then
        table.insert(pkgChildren, ui.row({ gap = 6 }, pkgBtns))
      end
      add("packages", ui_h.card("Packages", {
        key = "tools-pkgs",
        glyph = "package",
      }, pkgChildren))
    end

    if #sections == 0 then
      table.insert(sections, ui_h.card(nil, {}, {
        ui_h.emptyState("tool", "Nothing to show here", if section == "media" then "Install ffmpeg to use the media tools." else "No Nix profile or Flatpak apps were found."),
      }))
    end

    return ui.column({ gap = 10 }, sections)
  end

  return api
end

return M
