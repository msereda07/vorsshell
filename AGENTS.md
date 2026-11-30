# VorsShell agent notes

Design: see SPEC.md. Plugin is symlinked at ~/.config/dms/plugins/VorsShell (repo root == plugin dir).

## File ownership (edit ONLY your group's files; shared files are frozen)
Per group `<g>` in sound, system, windows, input, utilities, tools, agents (`<G>` = capitalised):
`features/<G>Daemon.qml`, `tabs/<G>Tab.qml`, `settings/<G>Settings.qml`, plus group scripts/resources.
- system also owns scripts/sysmon, scripts/fanctl; agents owns scripts/agent-usage.py + resources/agent-prices.json.
- input/windows share `scripts/gen-niri-binds` (fill `input_section` / `binds_section` hooks; keep sections separate).
- launcher agent owns `launcher/*.js` (register in launcher/Providers.js only).
- shelf lives in `shelf/` (ShelfService created by VorsDaemon; card/tiles/strip/settings; `shelf-tool` helper; `node shelf/test_model.js`).
- Frozen: plugin.json, Features.js, Vors{Daemon,Widget,Launcher,Settings}.qml. Ask before changing.
- `dss/` = host for DarkShadow's Shell (no DMS): stand-ins for qs.Common/Services/DCommon.Widgets/Modules.Plugins/Modals and
  `dss/bin/dms`. A new DMS API used by the plugin needs a stand-in there too. Run/restart: `dss/run restart`; IPC: `dss/bin/dms ipc call ...`.

## Conventions
- Settings keys `<group>.<name>`; read `pluginService.loadPluginData("vorsShell", key, def)`; write `savePluginData`.
  Stored in ~/.config/dms/plugin_settings.json under "vorsShell". Feature flag: `feature.<id>`.
- Daemons are `Scope` (not Item). IPC target `vors-<group>`. Binaries present: `PluginService.globalVars.vorsShell.bins` ({name: bool}).
- Tabs: root exposes `pluginService`, `pluginId`, `closePopout`, and a real `implicitHeight` (popout scrolls it; width is set by host).
- Settings pages: Column of ToggleSetting/SelectionSetting/... (imports qs.Modules.Plugins); hidden while implicitHeight is 0.

## Reload / logs / IPC
- Reload: `dms ipc call plugins reload vorsShell` (run twice if you changed sub-files; see gotcha).
- Logs (no timestamps): `qs list --all` to get the instance id, then `qs log -i <id> -t 200 | grep -i vors` (add `-f` to follow).
  Shortcut: `qs log -i $(qs list --all | awk '/^Instance/{gsub(":","",$2);print $2}') -t 300 | grep -v tailscale`.
- Gotcha: DMS cache-busts only top-level files on reload. Sub-files loaded by path need `?r=<PluginService._componentRevisions.vorsShell>`
  (Vors*.qml already do this for features/tabs/settings). JS modules and static `import` lines (Features.js, launcher/*.js) are
  cached until the shell restarts (`dms restart`).
- IPC: `dms ipc show | grep -A5 "target vors"`; `dms ipc call vors openTab system`; `dms ipc call vors-sound cycleOutput`.
  openTab needs the widget in a bar (the popout is opened by the widget's pill).
- Validate niri output: copy ~/.config/niri/{config,nix}.kdl to a temp dir, append `include "vorsshell.kdl"`, `niri validate -c <tmp>/config.kdl`.

## QML gotchas found in visual QA
- `DCard` does not size to content: set `height: col.implicitHeight + 2 * pad + (title !== "" ? 28 : 0)` on it.
- Never declare custom properties named `data`, `left`, `right` on an Item/Column (they shadow built-ins: "Cannot override FINAL property", children vanish).
- New files in an already-loaded directory fail to load ("File name case mismatch") until `dms restart`; use a new subdirectory for throwaway harnesses.
- Render check without clicking: instantiate a `FloatingWindow` from a temporary IpcHandler, `grabToImage` a child Item (not the window contentItem), `saveToFile` to /tmp.
