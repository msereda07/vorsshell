--!nonstrict
-- Sound & App Mixer tab view: Master output/input switcher & volume sliders
-- (0-150% when sound_boost enabled), plus per-app volume mixer & PipeWire
-- per-app output sink routing via wpctl / pw-dump / pw-metadata.

local common = require("./common.luau")
local ui_h = require("./ui_helpers.luau")

local M = {}

local PW_PROBE_PY = [[
import json, re, subprocess

def run(cmd):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=3)
        return r.stdout if r.returncode == 0 else ""
    except Exception:
        return ""

def parse_vol(out):
    m = re.search(r"Volume:\s*([0-9.]+)", out or "")
    v = float(m.group(1)) if m else 0.0
    muted = "[MUTED]" in (out or "")
    return round(v * 100), muted

def inspect_id(target):
    out = run(["wpctl", "inspect", target])
    m = re.match(r"id\s+(\d+)", out.strip())
    return int(m.group(1)) if m else -1

dump_raw = run(["pw-dump"])
objs = json.loads(dump_raw) if dump_raw.strip() else []

meta_routes = {}
for o in objs:
    if o.get("type") == "PipeWire:Interface:Metadata":
        if ((o.get("props") or {}).get("metadata.name") == "default"):
            for entry in (o.get("metadata") or []):
                if entry.get("key") in ("target.object", "target.node"):
                    meta_routes[int(entry.get("subject", -1))] = str(entry.get("value", ""))

def_sink_id = inspect_id("@DEFAULT_AUDIO_SINK@")
def_src_id = inspect_id("@DEFAULT_AUDIO_SOURCE@")
sink_vol, sink_muted = parse_vol(run(["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"]))
src_vol, src_muted = parse_vol(run(["wpctl", "get-volume", "@DEFAULT_AUDIO_SOURCE@"]))

sinks, sources, streams = [], [], []
for o in objs:
    if o.get("type") != "PipeWire:Interface:Node":
        continue
    info = o.get("info") or {}
    props = info.get("props") or {}
    mc = props.get("media.class", "")
    oid = int(o.get("id", -1))
    serial = str(props.get("object.serial", oid))
    name = props.get("node.name", "")
    desc = props.get("node.description") or props.get("node.nick") or name
    if mc == "Audio/Sink":
        sinks.append({"id": oid, "serial": serial, "name": name, "desc": desc, "isDefault": oid == def_sink_id})
    elif mc == "Audio/Source":
        sources.append({"id": oid, "serial": serial, "name": name, "desc": desc, "isDefault": oid == def_src_id})
    elif mc == "Stream/Output/Audio":
        sv, sm = parse_vol(run(["wpctl", "get-volume", str(oid)]))
        app = props.get("application.name") or props.get("node.name") or "App"
        media = props.get("media.name") or ""
        icon_id = props.get("application.icon-name") or props.get("application.process.binary") or app
        streams.append({
            "id": oid,
            "app": app,
            "media": media,
            "iconId": icon_id,
            "vol": sv,
            "muted": sm,
            "route": meta_routes.get(oid, ""),
        })

sinks.sort(key=lambda x: (not x["isDefault"], x["desc"].lower()))
sources.sort(key=lambda x: (not x["isDefault"], x["desc"].lower()))
streams.sort(key=lambda x: (x["app"].lower(), x["id"]))

print(json.dumps({
    "sinkVol": sink_vol,
    "sinkMuted": sink_muted,
    "defSinkId": def_sink_id,
    "srcVol": src_vol,
    "srcMuted": src_muted,
    "defSrcId": def_src_id,
    "sinks": sinks,
    "sources": sources,
    "streams": streams,
}))
]]

function M.create(onRedraw: () -> ())
  local iconCache: { [string]: string } = {}
  local state = {
    busy = false,
    available = noctalia.commandExists("wpctl") and noctalia.commandExists("pw-dump"),
    sinkVol = 0,
    sinkMuted = false,
    defSinkId = -1,
    srcVol = 0,
    srcMuted = false,
    defSrcId = -1,
    sinks = {} :: { any },
    sources = {} :: { any },
    streams = {} :: { any },
  }

  local function resolveIcon(appId: string): string?
    if appId == "" then
      return nil
    end
    local cached = iconCache[appId]
    if cached ~= nil then
      return if cached ~= "" then cached else nil
    end
    local path = noctalia.appIconPath(appId, 20)
    iconCache[appId] = path or ""
    return path
  end

  local function refresh()
    if not state.available or state.busy then
      return
    end
    state.busy = true
    noctalia.runAsync({ "python3", "-I", "-c", PW_PROBE_PY }, function(res)
      state.busy = false
      if res.exitCode == 0 and res.stdout then
        local d = noctalia.json.decode(res.stdout)
        if type(d) == "table" then
          state.sinkVol = tonumber(d.sinkVol) or 0
          state.sinkMuted = d.sinkMuted == true
          state.defSinkId = tonumber(d.defSinkId) or -1
          state.srcVol = tonumber(d.srcVol) or 0
          state.srcMuted = d.srcMuted == true
          state.defSrcId = tonumber(d.defSrcId) or -1
          state.sinks = if type(d.sinks) == "table" then d.sinks else {}
          state.sources = if type(d.sources) == "table" then d.sources else {}
          state.streams = if type(d.streams) == "table" then d.streams else {}
          onRedraw()
        end
      end
    end, 6000)
  end

  local api = {}

  function api.onOpen()
    refresh()
  end

  function api.onClose() end

  function api.headerActions()
    return {
      ui.button({
        key = "snd-refresh",
        glyph = "refresh",
        glyphSize = 15,
        variant = "ghost",
        controlSize = "sm",
        tooltip = "Refresh audio devices & streams",
        onClick = refresh,
      }),
    }
  end

  function api.subtitle(): string
    local n = #state.streams
    local sPart = if state.sinkMuted then "Muted" else (tostring(state.sinkVol) .. "%")
    if n > 0 then
      return "Output " .. sPart .. " · " .. tostring(n) .. " active " .. (if n == 1 then "app" else "apps")
    end
    return "Output " .. sPart .. " · devices & per-app mixer"
  end

  function api.build()
    if not state.available then
      return ui_h.card("Sound Mixer Unavailable", { glyph = "volume-off" }, {
        ui_h.emptyState("volume-off", "PipeWire tools not found", "Requires wpctl and pw-dump on PATH."),
      })
    end

    local sections = {}
    local boost = noctalia.getConfig("sound_boost") ~= false
    local maxVol = if boost then 150 else 100
    local maxLimitArg = if boost then "1.5" else "1.0"

    -- ── Master Output Card ──
    local sinkLabels = {}
    local sinkSel = 0
    for i, s in ipairs(state.sinks) do
      table.insert(sinkLabels, common.truncate(tostring(s.desc or s.name), 44))
      if s.isDefault then
        sinkSel = i - 1
      end
    end

    local outChildren = {}
    if #sinkLabels > 0 then
      table.insert(outChildren, ui.select({
        key = "snd-sink-sel",
        options = sinkLabels,
        selectedIndex = sinkSel,
        controlSize = "sm",
        onChange = function(idx)
          local picked = state.sinks[(tonumber(idx) or 0) + 1]
          if picked ~= nil then
            noctalia.runAsync({ "wpctl", "set-default", tostring(picked.id) }, function()
              noctalia.osd.show("volume", common.truncate(tostring(picked.desc), 28))
              refresh()
            end)
          end
        end,
      }))
    end

    table.insert(outChildren, ui.row({ align = "center", gap = 8 }, {
      ui.button({
        key = "snd-sink-mute",
        glyph = if state.sinkMuted then "volume-off" else "volume",
        glyphSize = 15,
        variant = if state.sinkMuted then "destructive" else "secondary",
        controlSize = "sm",
        tooltip = if state.sinkMuted then "Unmute output" else "Mute output",
        onClick = function()
          state.sinkMuted = not state.sinkMuted
          noctalia.runAsync({ "wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle" }, function()
            refresh()
          end)
          onRedraw()
        end,
      }),
      ui.slider({
        key = "snd-sink-vol",
        min = 0,
        max = maxVol,
        step = 2,
        value = common.clamp(state.sinkVol, 0, maxVol),
        flexGrow = 1,
        controlSize = "sm",
        onChange = function(v)
          local nv = math.floor((tonumber(v) or state.sinkVol) + 0.5)
          state.sinkVol = nv
          noctalia.runAsync({ "wpctl", "set-volume", "-l", maxLimitArg, "@DEFAULT_AUDIO_SINK@", tostring(nv) .. "%" })
          onRedraw()
        end,
      }),
      ui.label({
        text = tostring(state.sinkVol) .. "%",
        fontSize = 12,
        fontWeight = "semibold",
        color = if state.sinkVol > 100 then "#F59E0B" else "on_surface",
        width = 40,
        textAlign = "end",
      }),
    }))

    table.insert(sections, ui_h.card("Master Output", {
      key = "snd-out-card",
      glyph = "volume",
      right = if boost then ui_h.badge("Boost 150%", "surface_container_high", "on_surface_variant") else nil,
    }, outChildren))

    -- ── Microphone / Input Card ──
    local srcLabels = {}
    local srcSel = 0
    for i, s in ipairs(state.sources) do
      table.insert(srcLabels, common.truncate(tostring(s.desc or s.name), 44))
      if s.isDefault then
        srcSel = i - 1
      end
    end

    local inChildren = {}
    if #srcLabels > 0 then
      table.insert(inChildren, ui.select({
        key = "snd-src-sel",
        options = srcLabels,
        selectedIndex = srcSel,
        controlSize = "sm",
        onChange = function(idx)
          local picked = state.sources[(tonumber(idx) or 0) + 1]
          if picked ~= nil then
            noctalia.runAsync({ "wpctl", "set-default", tostring(picked.id) }, function()
              noctalia.osd.show("microphone", common.truncate(tostring(picked.desc), 28))
              refresh()
            end)
          end
        end,
      }))
    end

    table.insert(inChildren, ui.row({ align = "center", gap = 8 }, {
      ui.button({
        key = "snd-src-mute",
        glyph = if state.srcMuted then "microphone-off" else "microphone",
        glyphSize = 15,
        variant = if state.srcMuted then "destructive" else "secondary",
        controlSize = "sm",
        tooltip = if state.srcMuted then "Unmute microphone" else "Mute microphone",
        onClick = function()
          state.srcMuted = not state.srcMuted
          noctalia.runAsync({ "wpctl", "set-mute", "@DEFAULT_AUDIO_SOURCE@", "toggle" }, function()
            refresh()
          end)
          onRedraw()
        end,
      }),
      ui.slider({
        key = "snd-src-vol",
        min = 0,
        max = 100,
        step = 2,
        value = common.clamp(state.srcVol, 0, 100),
        flexGrow = 1,
        controlSize = "sm",
        onChange = function(v)
          local nv = math.floor((tonumber(v) or state.srcVol) + 0.5)
          state.srcVol = nv
          noctalia.runAsync({ "wpctl", "set-volume", "-l", "1.0", "@DEFAULT_AUDIO_SOURCE@", tostring(nv) .. "%" })
          onRedraw()
        end,
      }),
      ui.label({
        text = tostring(state.srcVol) .. "%",
        fontSize = 12,
        fontWeight = "semibold",
        color = "on_surface",
        width = 40,
        textAlign = "end",
      }),
    }))

    table.insert(sections, ui_h.card("Microphone Input", {
      key = "snd-in-card",
      glyph = "microphone",
    }, inChildren))

    -- ── Per-App Mixer & Routing Card ──
    local appChildren = {}
    if #state.streams == 0 then
      table.insert(appChildren, ui_h.emptyState(
        "headphones",
        "No active audio streams",
        "Apps playing audio appear here for per-app volume and output device routing."
      ))
    else
      local canRoute = noctalia.commandExists("pw-metadata") and #state.sinks > 1
      local routeOpts = { "Default output" }
      for _, s in ipairs(state.sinks) do
        table.insert(routeOpts, common.truncate(tostring(s.desc or s.name), 36))
      end

      for _, st in ipairs(state.streams) do
        local sid = tostring(st.id)
        local iconPath = resolveIcon(tostring(st.iconId or st.app or ""))
        local title = tostring(st.app or "App")
        local sub = if st.media and st.media ~= "" and st.media ~= title then common.truncate(tostring(st.media), 36) else nil

        local titleRowChildren = {}
        if iconPath ~= nil then
          table.insert(titleRowChildren, ui.image({ path = iconPath, width = 18, height = 18, radius = 4 }))
        else
          table.insert(titleRowChildren, ui.glyph({ name = "music", size = 15, color = "primary" }))
        end
        table.insert(titleRowChildren, ui.column({ gap = 0, flexGrow = 1 }, {
          ui.label({ text = title, fontSize = 13, fontWeight = "semibold", color = "on_surface", maxLines = 1 }),
          if sub ~= nil then ui.label({ text = sub, fontSize = 11, color = "on_surface_variant", maxLines = 1 }) else nil,
        }))
        table.insert(titleRowChildren, ui.label({
          text = if st.muted then "Muted" else (tostring(st.vol) .. "%"),
          fontSize = 12,
          fontWeight = "medium",
          color = if st.muted then "error" elseif st.vol > 100 then "#F59E0B" else "on_surface_variant",
        }))

        local rowItems = {
          ui.row({ align = "center", gap = 8 }, titleRowChildren),
          ui.row({ align = "center", gap = 8 }, {
            ui.button({
              key = "app-mute-" .. sid,
              glyph = if st.muted then "volume-off" else "volume-2",
              glyphSize = 14,
              variant = if st.muted then "destructive" else "ghost",
              controlSize = "sm",
              onClick = function()
                st.muted = not st.muted
                noctalia.runAsync({ "wpctl", "set-mute", sid, "toggle" })
                onRedraw()
              end,
            }),
            ui.slider({
              key = "app-vol-" .. sid,
              min = 0,
              max = maxVol,
              step = 2,
              value = common.clamp(tonumber(st.vol) or 100, 0, maxVol),
              flexGrow = 1,
              controlSize = "sm",
              onChange = function(v)
                local nv = math.floor((tonumber(v) or st.vol) + 0.5)
                st.vol = nv
                noctalia.runAsync({ "wpctl", "set-volume", "-l", maxLimitArg, sid, tostring(nv) .. "%" })
                onRedraw()
              end,
            }),
          }),
        }

        if canRoute then
          local routeIdx = 0
          local curRoute = tostring(st.route or "")
          if curRoute ~= "" then
            for si, sink in ipairs(state.sinks) do
              if curRoute == tostring(sink.serial) or curRoute == tostring(sink.name) or curRoute == tostring(sink.id) then
                routeIdx = si
                break
              end
            end
          end
          table.insert(rowItems, ui.select({
            key = "app-route-" .. sid,
            options = routeOpts,
            selectedIndex = routeIdx,
            controlSize = "sm",
            onChange = function(idx)
              local i = tonumber(idx) or 0
              if i == 0 then
                st.route = ""
                noctalia.runAsync({ "pw-metadata", "-d", "-n", "default", sid, "target.object" }, function()
                  noctalia.osd.show("headphones", title .. " → Default")
                end)
              else
                local sink = state.sinks[i]
                if sink ~= nil then
                  st.route = tostring(sink.serial)
                  noctalia.runAsync({ "pw-metadata", "-n", "default", sid, "target.object", tostring(sink.serial) }, function()
                    noctalia.osd.show("headphones", title .. " → " .. common.truncate(tostring(sink.desc), 22))
                  end)
                end
              end
              onRedraw()
            end,
          }))
        end

        table.insert(appChildren, ui.column({
          key = "stream-" .. sid,
          gap = 6,
          padding = 10,
          fill = "surface_container_high/0.6",
          radius = ui_h.metrics().itemRadius,
        }, rowItems))
      end
    end

    table.insert(sections, ui_h.card("App Mixer & Output Routing", {
      key = "snd-apps-card",
      glyph = "headphones",
      right = if #state.streams > 0 then ui_h.badge(tostring(#state.streams)) else nil,
    }, appChildren))

    return ui.column({ gap = 10 }, sections)
  end

  return api
end

return M
