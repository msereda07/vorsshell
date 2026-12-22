--!nonstrict
-- Docker tab: containers grouped by Compose project (default) or as one list, sorting, start/stop,
-- new instances, port changes, and removal behind two confirmations.
-- All work with Docker is done by scripts/sys-docker; ids in commands always come from it.

local common = require("./common.luau")
local S = require("./settings.luau")
local ui_h = require("./ui_helpers.luau")

local M = {}

local POLL_MS = 5000
local GREEN, ORANGE = "#30D158", "#FF9F0A"
local STANDALONE = "" -- group of the containers without a Compose project

local function active(c: any): boolean
  return c.state == "running" or c.state == "restarting"
end

-- Both kinds of port rows name the host side "address:port".
local function firstPort(c: any): number
  local row = c.open[1] or c.ports[1]
  return if row then tonumber(string.match(row.host, "(%d+)$")) or 1e9 else 1e9
end

local RANK = { running = 0, restarting = 1, paused = 2 }
-- What to sort by; equal ones are sorted by name.
local SORT_KEY: { [string]: (any) -> any } = {
  status = function(c) return RANK[c.state] or 3 end,
  name = function() return 0 end,
  newest = function(c) return -c.created end,
  port = firstPort,
  image = function(c) return c.image end,
}

local function sorted(list: { any }, by: string): { any }
  local key = SORT_KEY[by]
  local out = table.clone(list)
  table.sort(out, function(a, b)
    local ka, kb = key(a), key(b)
    if ka ~= kb then
      return ka < kb
    end
    return string.lower(a.name) < string.lower(b.name)
  end)
  return out
end

-- Groups keep the order of the sorted list; containers without a project come last.
local function grouped(list: { any }): { any }
  local groups, byProject = {}, {}
  for _, c in ipairs(list) do
    local g = byProject[c.project]
    if g == nil then
      g = { project = c.project, items = {} }
      byProject[c.project] = g
      if c.project ~= STANDALONE then
        table.insert(groups, g)
      end
    end
    table.insert(g.items, c)
  end
  if byProject[STANDALONE] then
    table.insert(groups, byProject[STANDALONE])
  end
  return groups
end

local function statusColor(c: any): string
  if c.state == "running" and c.health ~= "unhealthy" and c.health ~= "starting" then
    return GREEN
  elseif active(c) or c.state == "paused" then
    return ORANGE
  end
  return if c.state == "dead" then "error" else "on_surface_variant"
end

function M.create(onRedraw: () -> ())
  local script = (noctalia.pluginDir() or ".") .. "/scripts/sys-docker"

  local state = {
    containers = nil :: { any }?,
    problem = nil :: any, -- why there is no list
    scanning = false,
    scanAgain = false,
    nextScan = 0,
    busy = {} :: { [string]: string },
    open = nil :: string?, -- the container whose details show
    collapsed = {} :: { [string]: boolean },
    confirm = nil :: any,
    form = nil :: any,
    rev = 0,
  }

  local function call(args: { string }, timeoutMs: number, cb: (any) -> ())
    local argv = { "python3", "-I", script, table.unpack(args) }
    local started = noctalia.runAsync(argv, function(res)
      local out = noctalia.json.decode(res.stdout or "")
      if type(out) ~= "table" then
        out = if res.timedOut
          then { ok = false, kind = "slow", error = "Docker is still working on it." }
          else { ok = false, kind = "error", error = noctalia.string.trim(tostring(res.stderr or "")) }
      end
      cb(out)
    end, timeoutMs)
    if not started then
      cb({ ok = false, kind = "error", error = "Could not start python3." })
    end
  end

  local function scan()
    if state.scanning then
      state.scanAgain = true -- this one may have looked before the change we want to see
      return
    end
    state.scanning = true
    call({ "list" }, 10000, function(out)
      state.scanning = false
      state.nextScan = noctalia.nowMs() + POLL_MS
      state.containers = if out.ok then out.containers else nil
      state.problem = if out.ok then nil else out
      if state.scanAgain then
        state.scanAgain = false
        scan()
      end
      onRedraw()
    end)
  end

  local function report(out: any)
    if out.kind == "slow" then
      noctalia.notify("Docker", out.error)
    else
      noctalia.notifyError("Docker", out.error)
    end
  end

  local function act(action: string, ids: { string }, label: string)
    for _, id in ipairs(ids) do
      state.busy[id] = label
    end
    onRedraw()
    call({ action, table.unpack(ids) }, 60000, function(out)
      for _, id in ipairs(ids) do
        state.busy[id] = nil
      end
      if not out.ok then
        report(out)
      end
      scan()
      onRedraw()
    end)
  end

  local function terminal(command: string)
    noctalia.runInTerminal(command .. "; read -p 'Press Enter to close...'")
  end

  -- ── Removal: two confirmations ──

  local function askRemove(where: string, action: string, items: { any })
    local ids, names, running = {}, {}, false
    for _, c in ipairs(items) do
      table.insert(ids, c.id)
      table.insert(names, c.name)
      running = running or active(c) or c.state == "paused"
    end
    state.form = nil
    state.confirm = {
      where = where, action = action, ids = ids, step = 1,
      title = if #names == 1 then "Remove " .. names[1] .. "?" else "Remove " .. #names .. " stopped containers?",
      note = (if #names > 1 then table.concat(names, ", ") .. ". " else "")
        .. (if running then "It is running and will be stopped first. " else "") .. "Volumes are kept.",
    }
    onRedraw()
  end

  local function confirmBox(): any
    local c = state.confirm
    local cancel = ui.button({
      key = "dk-confirm-cancel", text = "Cancel", variant = "secondary", controlSize = "sm", flexGrow = 1,
      onClick = function()
        state.confirm = nil
        onRedraw()
      end,
    })
    local go = ui.button({
      key = "dk-confirm-" .. c.step,
      text = if c.step == 1 then "Remove" else "Yes, delete for good",
      glyph = "trash", glyphSize = 13, variant = "destructive", controlSize = "sm", flexGrow = 1,
      onClick = function()
        if c.step == 1 then
          c.step = 2
          onRedraw()
        else
          state.confirm = nil
          act(c.action, c.ids, "Removing…")
        end
      end,
    })
    return ui.column({ key = "dk-confirm", gap = 8, padding = 10, radius = ui_h.metrics().chipRadius, fill = "error_container/0.35" }, {
      ui.row({ gap = 8, align = "center" }, {
        ui.glyph({ name = "alert-triangle", size = 15, color = "error" }),
        ui.label({ text = if c.step == 1 then c.title else "Really? This cannot be undone.", fontSize = 13, fontWeight = "semibold", color = "on_surface", flexGrow = 1 }),
        ui.label({ text = c.step .. " / 2", fontSize = 11, color = "on_surface_variant" }),
      }),
      ui.label({ text = if c.step == 1 then c.note else "Files that are not on a volume are lost. " .. c.title, fontSize = 12, color = "on_surface_variant", maxLines = 4 }),
      -- The buttons swap places, so a double click cannot confirm both steps.
      ui.row({ key = "dk-confirm-row", gap = 6 }, if c.step == 1 then { cancel, go } else { go, cancel }),
    })
  end

  -- ── Form: new container, new instance, ports ──

  local function portRow(host: string, target: string): any
    state.rev += 1
    return { host = host, target = target, key = tostring(state.rev) }
  end

  local function fill(form: any, name: string, ports: { any })
    state.rev += 1
    form.key, form.name, form.ports, form.ready = tostring(state.rev), name, {}, true
    for _, p in ipairs(ports) do
      table.insert(form.ports, portRow(p.host, p.target))
    end
  end

  local function openForm(op: string, c: any?)
    local form = { op = op, id = if c then c.id else nil, image = "", env = "", ready = false } :: any
    state.confirm, state.form = nil, form
    if op == "clone" and c then
      call({ "draft", c.id }, 15000, function(out)
        if state.form ~= form then
          return
        end
        if out.ok then
          fill(form, out.name, out.ports)
          form.shared = out.shared
        else
          state.form = nil
          report(out)
        end
        onRedraw()
      end)
    else
      fill(form, "", if c then c.ports else { { host = "", target = "" } })
    end
    onRedraw()
  end

  local function submit()
    local form = state.form
    if form.op == "ports" and not form.sure then
      form.sure = true
      onRedraw()
      return
    end
    local ports = {}
    for _, p in ipairs(form.ports) do
      table.insert(ports, { host = p.host, target = p.target })
    end
    -- A file and not arguments: other users can read those, and variables often hold passwords.
    local path = (noctalia.pluginDataDir() or "/tmp") .. "/docker-form.json"
    local body = noctalia.json.encode({ op = form.op, id = form.id, name = form.name, image = form.image, env = form.env, ports = ports })
    if body == nil or not noctalia.writeFile(path, body) then
      form.error = "Could not write " .. path
      onRedraw()
      return
    end
    local image = noctalia.string.trim(form.image)
    form.working, form.error, form.missing = true, nil, nil
    if form.id and form.op == "ports" then
      state.busy[form.id] = "Changing ports…"
    end
    onRedraw()
    call({ "apply", path }, 60000, function(out)
      form.working, form.sure = false, false
      if form.id then
        state.busy[form.id] = nil
      end
      if out.ok then
        state.form = if state.form == form then nil else state.form
        state.open = out.id
        noctalia.osd.show("brand-docker", if form.op == "ports" then "Ports changed" else "Container started")
      elseif out.kind == "slow" then
        state.form = nil
        report(out)
      else
        form.error = out.error
        form.missing = if out.kind == "noimage" then image else nil
      end
      scan()
      onRedraw()
    end)
  end

  local function input(key: string, value: string, placeholder: string, onChange: (string) -> (), lines: number?): any
    return ui.input({
      key = key, value = value, placeholder = placeholder, controlSize = if lines then nil else "sm", flexGrow = if lines then nil else 1,
      multiline = lines ~= nil, height = if lines then lines * 24 else nil,
      onChange = function(v) onChange(tostring(v or "")) end,
    })
  end

  local function hint(text: string, color: string?): any
    return ui.label({ text = text, fontSize = 11, color = color or "on_surface_variant", maxLines = 4 })
  end

  local function formBox(c: any?): any
    local form = state.form
    local title = if form.op == "ports" then "Ports" elseif form.op == "clone" then "Add instance" else "New container"
    local rows = {
      ui.label({ text = title, fontSize = 13, fontWeight = "semibold", color = "on_surface" }),
    }
    local function add(node: any)
      table.insert(rows, node)
    end
    if not form.ready then
      add(hint("Looking for a free name and free ports…"))
      return ui.column({ key = "dk-form", gap = 8, padding = 10, radius = ui_h.metrics().chipRadius, fill = "surface_container_highest/0.6" }, rows)
    end

    if form.op == "new" then
      add(input("dk-image-" .. form.key, form.image, "Image, for example nginx:alpine", function(v) form.image = v end))
    end
    if form.op ~= "ports" then
      add(input("dk-name-" .. form.key, form.name, if form.op == "new" then "Name (optional)" else "Name", function(v) form.name = v end))
    end
    if form.op == "clone" and c and #form.shared > 0 then
      add(hint("Uses the same data as " .. c.name .. ": " .. table.concat(form.shared, ", ") .. ". Two databases on one volume can damage it.", ORANGE))
    end

    if c == nil or c.canPorts then
      for i, p in ipairs(form.ports) do
        add(ui.row({ key = "dk-port-" .. p.key, gap = 6, align = "center" }, {
          input("dk-host-" .. p.key, p.host, "Port on this computer", function(v) p.host = v end),
          ui.glyph({ name = "arrow-right", size = 14, color = "on_surface_variant" }),
          input("dk-target-" .. p.key, p.target, "Port in the container", function(v) p.target = v end),
          ui.button({
            key = "dk-port-del-" .. p.key, glyph = "x", glyphSize = 13, variant = "ghost", controlSize = "sm", tooltip = "Remove this port",
            onClick = function()
              table.remove(form.ports, i)
              form.sure = false
              onRedraw()
            end,
          }),
        }))
      end
      add(ui.button({
        key = "dk-port-add", text = "Add port", glyph = "plus", glyphSize = 13, variant = "ghost", controlSize = "sm",
        onClick = function()
          table.insert(form.ports, portRow("", ""))
          form.sure = false
          onRedraw()
        end,
      }))
      add(hint("8080 is open on this computer only, *:8080 on your whole network. Leave it empty for any free port."))
    end

    if form.op == "new" then
      add(input("dk-env-" .. form.key, form.env, "Variables, one NAME=value per line", function(v) form.env = v end, 3))
    elseif form.op == "ports" and c then
      add(hint("Docker cannot change the ports of a container, so " .. c.name .. " is replaced by one with the new ports"
        .. (if active(c) then " and restarts" else "") .. ". Volumes are kept, other files in the container are lost."))
      if c.file ~= "" then
        add(ui.row({ gap = 6, align = "center" }, {
          ui.column({ flexGrow = 1 }, { hint("Compose goes back to its own ports when it recreates the container. To keep them, change the Compose file too.", ORANGE) }),
          ui.button({
            key = "dk-compose-file", text = "Open file", glyph = "file-code", glyphSize = 13, variant = "outline", controlSize = "sm", tooltip = c.file,
            onClick = function() noctalia.openPath(c.file) end,
          }),
        }))
      end
    end

    if form.error then
      add(ui.label({ key = "dk-form-error", text = form.error, fontSize = 12, color = "error", maxLines = 4 }))
    end
    if form.missing then
      add(ui.button({
        key = "dk-pull", text = "Download " .. form.missing, glyph = "download", glyphSize = 13, variant = "secondary", controlSize = "sm",
        onClick = function() terminal("docker pull " .. form.missing) end, -- sys-docker checked the characters
      }))
    end
    add(ui.row({ gap = 6 }, {
      ui.button({
        key = "dk-form-cancel", text = "Cancel", variant = "secondary", controlSize = "sm", flexGrow = 1, enabled = not form.working,
        onClick = function()
          state.form = nil
          onRedraw()
        end,
      }),
      ui.button({
        key = "dk-form-ok", controlSize = "sm", flexGrow = 1, enabled = not form.working,
        variant = if form.sure then "destructive" else "primary",
        text = if form.working then "Working…"
          elseif form.sure then "Replace the container"
          elseif form.op == "ports" then "Change ports"
          else "Start",
        onClick = submit,
      }),
    }))
    return ui.column({ key = "dk-form", gap = 8, padding = 10, radius = ui_h.metrics().chipRadius, fill = "surface_container_highest/0.6" }, rows)
  end

  -- ── One container ──

  local function openUrl(url: string)
    noctalia.runAsync({ "xdg-open", url })
  end

  local function portLine(p: any): any
    local children = {
      ui.label({ text = p.host .. " → " .. p.target, fontSize = 12, color = "on_surface", maxLines = 1 }),
      ui.label({ text = if p.lan then "open to your network" elseif p.port == nil then "not open now" else "", fontSize = 11, color = if p.lan then ORANGE else "on_surface_variant", flexGrow = 1, maxLines = 1 }),
    }
    if p.url then
      table.insert(children, ui.button({
        key = "dk-copy-" .. p.host, glyph = "copy", glyphSize = 13, variant = "ghost", controlSize = "sm", tooltip = "Copy " .. p.url,
        onClick = function()
          noctalia.copyToClipboard(p.url, "text/plain")
          noctalia.osd.show("copy", "Copied " .. p.url)
        end,
      }))
      table.insert(children, ui.button({
        key = "dk-open-" .. p.host, glyph = "external-link", glyphSize = 13, variant = "ghost", controlSize = "sm", tooltip = "Open " .. p.url,
        onClick = function() openUrl(p.url) end,
      }))
    end
    return ui.row({ key = "dk-line-" .. p.host .. p.target, gap = 8, align = "center" }, children)
  end

  local function details(c: any): { any }
    if state.confirm and state.confirm.where == c.id then
      return { confirmBox() }
    elseif state.form and state.form.id == c.id then
      return { formBox(c) }
    end
    local out = {}
    for _, p in ipairs(if #c.open > 0 then c.open else c.ports) do
      table.insert(out, portLine(p))
    end
    table.insert(out, ui_h.metricRow("Image", common.truncate(c.image, 48)))
    if #c.networks > 0 then
      table.insert(out, ui_h.metricRow("Networks", common.truncate(table.concat(c.networks, ", "), 48)))
    end
    for _, v in ipairs(c.volumes) do
      table.insert(out, ui_h.metricRow(common.truncate(v.to, 28), common.truncate(v.from, 40)))
    end
    table.insert(out, ui_h.metricRow("Restarts by itself", if c.restart == "no" then "Never" else c.restart))

    local idle = state.busy[c.id] == nil
    local function button(id: string, text: string, glyph: string, onClick: () -> (), variant: string?): any
      return ui.button({
        key = "dk-" .. id .. "-" .. c.id, text = text, glyph = glyph, glyphSize = 13, variant = variant or "secondary",
        controlSize = "sm", flexGrow = 1, enabled = idle, onClick = onClick,
      })
    end
    local tools = { button("logs", "Logs", "file-text", function() terminal("docker logs -f --tail 200 " .. c.id) end) }
    if active(c) then
      table.insert(tools, button("shell", "Shell", "terminal-2", function() terminal("docker exec -it " .. c.id .. " sh") end))
      table.insert(tools, button("pause", "Pause", "player-pause", function() act("pause", { c.id }, "Pausing…") end))
      table.insert(tools, button("restart", "Restart", "refresh", function() act("restart", { c.id }, "Restarting…") end))
    end
    table.insert(out, ui.row({ gap = 6 }, tools))
    local manage = { button("clone", "Add instance", "plus", function() openForm("clone", c) end) }
    if c.canPorts and not c.temporary then
      table.insert(manage, button("ports", "Ports", "plug", function() openForm("ports", c) end))
    end
    table.insert(manage, button("remove", "Remove", "trash", function() askRemove(c.id, "remove", { c }) end, "outline"))
    table.insert(out, ui.row({ gap = 6 }, manage))
    return out
  end

  local function containerRow(c: any): any
    local busy = state.busy[c.id]
    local expanded = state.open == c.id
    local title = { ui.label({ text = c.name, fontSize = 13, fontWeight = "medium", color = "on_surface", maxLines = 1 }) }
    local tag = if c.copy then "copy" elseif c.oneoff then "one-off" elseif c.temporary then "temporary" else nil
    if tag then
      table.insert(title, ui_h.badge(tag, "surface_container_highest", "on_surface_variant"))
    end

    local head = {
      ui.box({ width = 8, height = 8, radius = 4, fill = statusColor(c) }),
      ui.column({ gap = 1, flexGrow = 1 }, {
        ui.row({ gap = 6, align = "center" }, title),
        ui.label({ text = (busy or c.status) .. " · " .. c.image, fontSize = 11, color = "on_surface_variant", maxLines = 1 }),
      }),
    }
    for i = 1, math.min(2, #c.open) do
      local p = c.open[i]
      table.insert(head, ui.row({
        key = "dk-chip-" .. c.id .. "-" .. i, paddingH = 8, paddingV = 3, radius = 999, align = "center",
        fill = if p.lan then ORANGE .. "28" else "primary_container/0.65",
        tooltip = p.host .. " → " .. p.target .. (if p.lan then ", open to your network" else "") .. (if p.url then ". Click to open" else ""),
        onClick = if p.url then function() openUrl(p.url) end else nil,
      }, { ui.label({ text = ":" .. p.port, fontSize = 11, fontWeight = "semibold", color = if p.lan then ORANGE else "primary" }) }))
    end
    local stoppable = active(c)
    table.insert(head, ui.button({
      key = "dk-power-" .. c.id, glyph = if stoppable then "player-stop" else "player-play", glyphSize = 14, variant = "ghost", controlSize = "sm",
      enabled = busy == nil,
      tooltip = if stoppable then (if c.temporary then "Stop and remove (started with --rm)" else "Stop") elseif c.state == "paused" then "Resume" else "Start",
      onClick = function()
        if not stoppable then
          act("start", { c.id }, if c.state == "paused" then "Resuming…" else "Starting…")
        elseif c.temporary then
          state.open = c.id
          askRemove(c.id, "remove", { c }) -- Docker deletes it as soon as it stops
        else
          act("stop", { c.id }, "Stopping…")
        end
      end,
    }))
    table.insert(head, ui.glyph({ name = if expanded then "chevron-down" else "chevron-right", size = 14, color = "on_surface_variant" }))

    local rows = {
      ui.row({
        key = "dk-head-" .. c.id, gap = 8, align = "center",
        onClick = function()
          state.open = if expanded then nil else c.id
          state.confirm = nil
          onRedraw()
        end,
      }, head),
    }
    if expanded then
      for _, node in ipairs(details(c)) do
        table.insert(rows, node)
      end
    end
    return ui.column({
      key = "dk-" .. c.id, gap = 8, paddingH = 10, paddingV = 6, radius = ui_h.metrics().chipRadius, fill = "surface_container_high/0.55",
    }, rows)
  end

  -- ── One group ──

  local function groupCard(g: any): any
    local name = if g.project == STANDALONE then "Standalone" else g.project
    local where = "group:" .. g.project
    local shut = state.collapsed[g.project] == true
    local up, down, stopped, free, runningCount = {}, {}, {}, true, 0
    for _, c in ipairs(g.items) do
      free = free and state.busy[c.id] == nil
      if active(c) then
        runningCount += 1
        if not c.temporary then
          table.insert(up, c.id)
        end
      else
        table.insert(down, c.id)
        if c.state ~= "paused" then
          table.insert(stopped, c)
        end
      end
    end

    local head = {
      ui.glyph({ name = if shut then "chevron-right" else "chevron-down", size = 14, color = "on_surface_variant" }),
      ui.glyph({ name = if g.project == STANDALONE then "box" else "stack-2", size = 15, color = "primary" }),
      ui.label({ text = name, fontSize = 13, fontWeight = "semibold", color = "on_surface", flexGrow = 1, maxLines = 1 }),
      ui_h.badge(runningCount .. "/" .. #g.items .. " running", if runningCount > 0 then GREEN .. "28" else "surface_container_high", if runningCount > 0 then GREEN else "on_surface_variant"),
    }
    local function button(id: string, glyph: string, tooltip: string, onClick: () -> ())
      table.insert(head, ui.button({
        key = "dk-all-" .. id .. "-" .. g.project, glyph = glyph, glyphSize = 14, variant = "ghost", controlSize = "sm",
        tooltip = tooltip, enabled = free, onClick = onClick,
      }))
    end
    -- Containers without a project have nothing to do with each other, so they only get the cleanup.
    if g.project ~= STANDALONE then
      if #down > 0 then
        button("start", "player-play", "Start all of " .. name, function() act("start", down, "Starting…") end)
      end
      if #up > 0 then
        button("restart", "refresh", "Restart all of " .. name, function() act("restart", up, "Restarting…") end)
        button("stop", "player-stop", "Stop all of " .. name, function() act("stop", up, "Stopping…") end)
      end
    end
    if #stopped > 0 then
      button("prune", "trash", "Remove " .. #stopped .. " stopped", function() askRemove(where, "prune", stopped) end)
    end

    local rows = {
      ui.row({
        key = "dk-group-" .. g.project, gap = 8, align = "center",
        onClick = function()
          state.collapsed[g.project] = not shut
          onRedraw()
        end,
      }, head),
    }
    if state.confirm and state.confirm.where == where then
      table.insert(rows, confirmBox())
    end
    if not shut then
      for _, c in ipairs(g.items) do
        table.insert(rows, containerRow(c))
      end
    end
    return ui_h.card(nil, { key = "dk-card-" .. g.project, padding = 10, gap = 6 }, rows)
  end

  -- ── Nothing to list ──

  local function problemCard(): any
    local p = state.problem
    local installed = noctalia.commandExists("docker")
    if p == nil then
      return ui_h.card(nil, { key = "dk-wait" }, { ui_h.emptyState("brand-docker", "Looking for containers…") })
    end
    local rows = { ui_h.emptyState("brand-docker", if p.kind == "down" and not installed then "Docker is not installed" else "No connection to Docker", if p.kind == "down" and not installed then nil else p.error) }
    if p.kind == "down" and installed then
      table.insert(rows, ui.button({
        key = "dk-start-service", text = "Start Docker", glyph = "player-play", glyphSize = 13, variant = "primary", controlSize = "sm",
        onClick = function()
          noctalia.runAsync({ "systemctl", "start", "docker.service" }, function(res)
            if res.exitCode ~= 0 then
              noctalia.notifyError("Docker", noctalia.string.trim(tostring(res.stderr or "")))
            end
            scan()
          end, 60000)
        end,
      }))
    end
    return ui_h.card(nil, { key = "dk-problem" }, rows)
  end

  -- ── View ──

  local api = {}

  function api.onOpen()
    scan()
  end

  function api.onClose()
    state.confirm = nil
    if state.form then
      state.form.sure = false
    end
  end

  function api.onTick()
    if noctalia.nowMs() >= state.nextScan and not state.scanning then
      scan()
    end
  end

  function api.headerActions(): { any }
    return {
      ui.button({
        key = "dk-new", text = "New", glyph = "plus", glyphSize = 14, variant = "secondary", controlSize = "sm", tooltip = "New container from an image",
        enabled = state.containers ~= nil,
        onClick = function() openForm("new") end,
      }),
      ui.button({ key = "dk-refresh", glyph = "refresh", glyphSize = 15, variant = "ghost", controlSize = "sm", tooltip = "Refresh", onClick = scan }),
    }
  end

  function api.subtitle(): string
    if state.containers == nil then
      return "Containers and their ports"
    end
    local n = 0
    for _, c in ipairs(state.containers) do
      n += if active(c) then 1 else 0
    end
    return n .. " running · " .. (#state.containers - n) .. " not running"
  end

  function api.build(): any
    if state.containers == nil then
      return problemCard()
    end
    local out = {}
    if state.form and state.form.op == "new" then
      table.insert(out, formBox(nil))
    end
    if #state.containers == 0 then
      table.insert(out, ui_h.card(nil, { key = "dk-empty" }, { ui_h.emptyState("brand-docker", "No containers", "Start one with New.") }))
      return ui.column({ gap = 10 }, out)
    end

    local view, sort = S.get("docker_view"), S.get("docker_sort")
    local sorts, sortIndex = {}, 0
    for i, o in ipairs(S.DEFS.docker_sort.options) do
      table.insert(sorts, "Sort: " .. o.label)
      if o.id == sort then
        sortIndex = i - 1
      end
    end
    table.insert(out, ui.row({ key = "dk-toolbar", gap = 8, align = "center" }, {
      ui.segmented({
        key = "dk-view",
        options = { { label = "Grouped", value = "grouped", glyph = "stack-2" }, { label = "List", value = "list", glyph = "list" } },
        selectedIndex = if view == "grouped" then 0 else 1,
        onChange = function(idx) S.set("docker_view", if tonumber(idx) == 1 then "list" else "grouped") end,
      }),
      ui.spacer({ flexGrow = 1 }),
      ui.select({
        key = "dk-sort", width = 170, options = sorts, selectedIndex = sortIndex, controlSize = "sm",
        onChange = function(idx) S.set("docker_sort", S.DEFS.docker_sort.options[(tonumber(idx) or 0) + 1].id) end,
      }),
    }))

    local list = sorted(state.containers, sort)
    if view == "grouped" then
      for _, g in ipairs(grouped(list)) do
        table.insert(out, groupCard(g))
      end
    else
      for _, c in ipairs(list) do
        table.insert(out, containerRow(c))
      end
    end
    return ui.column({ gap = 10 }, out)
  end

  return api
end

return M
