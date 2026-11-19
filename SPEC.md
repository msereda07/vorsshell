# VorsShell port spec

Port of [vorssaint-utils](https://github.com/vorssaint/vorssaint-utils) (macOS menu-bar suite) to a
**DMS (Dux Modular Shell) composite plugin** for niri on NixOS. Source checkout for reference:
`/tmp/claude-1000/-home-msd--t3-projects-vorsshell/5ea1320c-494f-4758-a683-3833a94541b6/scratchpad/src/vorssaint-utils`
(read `Sources/Vorssaint/Services/<Feature>` for behaviour details; don't port Swift line by line).

DMS plugin API docs: `$(dirname $(readlink -f $(which dms)))/../share/quickshell/dms/PLUGINS/README.md`
(+ `THEME_REFERENCE.md`, `POPOUT_SERVICE.md`, examples in that `PLUGINS/` dir; DMS's own QML in
`.../share/quickshell/dms/{Services,Widgets,Modules}` is the best reference for idioms).

## Layout (repo root == plugin dir)

```
plugin.json              composite: daemon, widget, launcher; id "vorsShell", trigger ">"
VorsDaemon.qml           instantiates every features/*Daemon.qml listed in Features.js (gated by enabled flag)
VorsWidget.qml           bar pill (readouts) + popout with tabs: Sound, System, Windows, Input, Utilities, Agents
VorsLauncher.qml         Command Bar (aggregates providers from launcher/*.js)
VorsSettings.qml         Features hub (enable/disable each feature) + per-group settings pages (settings/*.qml)
Features.js              single catalog: [{id, group, name, description, icon, requires:[bins], daemon?, tab?}]
tabs/<Group>Tab.qml      popout tab content per group
features/<X>Daemon.qml   background logic + IpcHandler per feature group (target "vors-<group>")
settings/<Group>Settings.qml
island/                  DMS Dynamic Island: IslandBridge.qml (created by VorsDaemon, feature "island", IPC "vors-island"),
                         IslandPanel.qml (expanded section), IslandSettings.qml
scripts/*                helper scripts (POSIX sh or python3 -I; no extra deps unless listed in `requires`)
FEATURES.md              every Vorssaint feature -> status (done / via DMS / via niri / N/A + reason)
```

Conventions
- Settings via `pluginService.savePluginData("vorsShell", key, v)` / `loadPluginData`; keys prefixed by group (`sound.boost`).
- Feature enable flag key: `feature.<id>` (bool, default true when its `requires` binaries exist).
- Shared runtime state between daemon / widget / launcher: `PluginService.setGlobalVar("vorsShell", name, v)`.
- Commands: `Proc.runCommand(id, argv, cb)` for output, `Quickshell.execDetached(argv)` fire-and-forget. Never build shell strings from user input.
- Notifications: `dms notify` or `ToastService`. Clipboard: `dms cl copy`, history via `dms cl history --json` (check flags).
- Shortcuts: every action is an IPC function (`dms ipc call vors-<group> <fn>`). `scripts/gen-niri-binds` writes
  `~/.config/niri/vorsshell.kdl` (binds + input options from settings); user adds `include "vorsshell.kdl"` (Settings has a button that appends it after confirming).
- Missing optional binary → feature shows "needs <bin>" and stays disabled. Never crash the shell.
- Use DMS services when they already do the job (AudioService/Pipewire, DgopService, BatteryService, BrightnessService,
  ClipboardService, NiriService, TrashService, SystemUpdateService, NotepadStorageService, MprisController, LyricsService, IslandActivityService, CavaService).

Host tools present: wpctl, pw-dump, pw-metadata, nvidia-smi, systemd-inhibit, ss, speedtest-cli, ffmpeg, magick, nix,
bluetoothctl, niri, jq, curl, python3, dms. Absent (optional, gate on them): brightnessctl, ddcutil, sensors, grim, slurp,
wf-recorder/gpu-screen-recorder, tesseract, zbarimg, wtype, playerctl, flatpak.

## Feature map (group → features)

### sound (tabs/SoundTab.qml, features/SoundDaemon.qml)
- Volume mixer: per-app streams (Quickshell.Services.Pipewire PwNode audio), slider 0–150% (boost past 100), mute, pin & reorder favourites (persist by app name).
- Per-app output: choose sink per stream (`pw-metadata <streamId> target.object <sinkName>`; persist per app, re-apply when stream appears).
- Output switcher: list sinks, set default; IPC `cycleOutput`; "lower volume to X% when headphones disconnect" (watch default sink change).
- Microphone tools: preferred input (re-apply on device appear), input level slider, IPC `toggleMicMute`, bar indicator when muted.
- Music app blocker: N/A (macOS Music.app). Equivalent: optional "block auto-launch of player <app_id> on media key" → skip, mark N/A.

### system (tabs/SystemTab.qml, features/SystemDaemon.qml, scripts/sysmon)
- System monitor: CPU (total + per core), GPU (nvidia-smi / amdgpu sysfs), memory + pressure (/proc/pressure/memory), temps (hwmon /sys/class/hwmon), battery health/power (/sys/class/power_supply), history graphs (ring buffer, Canvas), top energy/CPU processes.
- Fan control (beta): one long-running helper `scripts/sys-fanctl` (user when pwm is group-writable, else pkexec) owns all pwm writes, the curve loop, failsafes and restores; QML resolves profiles/per-fan config and sends it with a 5 s heartbeat. Tests: `scripts/test_fanctl.py`.
- Menu bar readouts: user picks readings (cpu, mem, gpu, temp, net up/down, battery time, fan rpm) shown in bar pill, optional usage bars.
- Network: live up/down (/proc/net/dev), session totals, local IP, public IP on demand, speed test (speedtest-cli --json).
- Alerts: sustained CPU > X% for N s, temp > X °C, memory pressure, disk free < X%, battery < X% → notify, with cooldown.

### windows (tabs/WindowsTab.qml, features/WindowsDaemon.qml) — niri via `niri msg --json` / NiriService
- App switcher: searchable list of windows (title, app, workspace, output), filter by display; IPC `switcher` opens popout tab focused on search; activate = `niri msg action focus-window --id`. Live previews: N/A on niri (no per-window screencopy) — simple mode.
- Window layout: IPC actions mapped to niri (`set-column-width`, `maximize-column`, `fullscreen-window`, `center-column`, `move-window-to-monitor-*`, `toggle-window-floating`, floating snap halves/quarters via `move-floating-window` + `set-window-width/height`). "Restore earlier position": remember floating geometry per window id, restore.
- Dock preview / dock clicks: DMS dock covers; mark "via DMS dock".
- Maximize: `maximize-column` (niri has no Spaces) — done via layout actions.
- Fixed Space order: native on niri (workspaces never reorder) → N/A/native.
- Quit on close: daemon watches `niri msg --json event-stream`; when last window of a selected app_id closes, `kill <pid>`.
- Quit/close protection: IPC `protectedClose` (bind instead of close-window): per-app mode double-press (within 600 ms) or hold-style confirm toast; otherwise close immediately.
- Focus follows mouse: niri `focus-follows-mouse` option written to vorsshell.kdl.

### input (tabs/InputTab.qml? — settings-only is fine, settings/InputSettings.qml, scripts/gen-niri-binds)
All via generated `~/.config/niri/vorsshell.kdl`:
- Pointer acceleration off (`accel-profile "flat"`), speed; smooth/linear scrolling (`scroll-factor`, `scroll-method`); scroll direction per mouse vs touchpad (`natural-scroll`); scroll sideways while holding key (`scroll-button` + `scroll-method "on-button-down"`); middle click via 3-finger (`click-method "clickfinger"`); side buttons (native on Linux); mouse button shortcuts (`MouseBack/MouseForward/MouseMiddle` + modifiers binds, `WheelScroll*` binds to workspace switch / overview).
- Keyboard shortcuts: one table of all VorsShell IPC actions with user-chosen niri key strings → binds.
- Text snippets: managed list (trigger, text with {clipboard} {date} {time} {datetime} vars); insert via launcher / IPC `snippetPicker`; paste by `dms cl copy` + `dms cl send-paste`. Auto-expansion while typing: N/A (no global keyboard hook on Wayland) — document.
- Apps to leave alone, extra click filter, key debounce: N/A (libinput handles debounce internally) — document.
- Super key (Caps Lock as hyper): document `xkb options "caps:hyper"` toggle written to vorsshell.kdl; tap action N/A.

### utilities (tabs/UtilitiesTab.qml, features/UtilitiesDaemon.qml)
- Clipboard history: via DMS clipboard (button opens `dms ipc call clipboard toggle`); pinned favourites list in plugin.
- Auto clear clipboard: after N s of last copy (`dms cl watch`), and on lock/sleep (logind via `gdbus monitor --system` or DMS SessionService) → `wl-copy --clear` if present else `dms cl copy ""`. History kept.
- Paste as plain text: IPC `pastePlain` → read current clipboard text, copy as text/plain, `dms cl send-paste`.
- Shelf: own subdir `shelf/` (see README "Shelf"): drop strip, overlay card, island tab, popout section; piles, pins, drag out, share, ZIP.
- Clean URL: strip utm_*, fbclid, gclid, mc_eid, igshid, si, etc.; manual (IPC `cleanUrl`) and automatic (on clipboard change if text is URL).
- Quick toggles: dark/light (DMS Theme), DND (NotificationService), lock (`dms ipc call lock lock`), eject disks (`udisksctl unmount/power-off`, gated), empty trash (`dms trash empty`), keep awake toggle, hide desktop widgets N/A.
- Quit apps: list running apps (niri windows grouped by app_id+pid), quit one / all / all but focused (`niri msg action close-window --id`, fallback kill).
- Radial menu: overlay PanelWindow at cursor (layer-shell, full screen transparent), ring of user-configured items (app / command / IPC action / submenu), profiles; IPC `radial`.
- Scratchpad: via DMS Notepad (`dms ipc call notepad toggle`); mark "via DMS".
- Cleaning mode: fullscreen black (or small indicator) layer window with exclusive keyboard focus; unlock by holding Esc 2 s / click button.
- Keep awake: `systemd-inhibit --what=idle:sleep[:handle-lid-switch] sleep infinity` managed Process; timer (15m/1h/4h/∞), while lid closed, while selected apps running, while on AC, while external display connected.
- Displays: per-display brightness via BrightnessService / `dms brightness` (ddcutil if present); half/quarter steps IPC; extra software dimming overlay (black layer with opacity, input-transparent) per output; monitor speaker volume via ddcutil VCP 0x62 (gated). XDR extra brightness: N/A.
- Bluetooth on sleep: on PrepareForSleep(true) if powered → `bluetoothctl power off`, remember; on wake power on only if we turned it off.
- Capture: screenshot modes (`dms screenshot region|window|full|scroll`), recording (wf-recorder or gpu-screen-recorder if present, mic/system audio toggles, stop IPC), OCR (`grim -g "$(slurp)"` | tesseract, gated), QR (zbarimg, gated), color picker (`dms color pick`, formats HEX/RGB/HSL/QML), camera preview (QtMultimedia Camera in a floating PanelWindow, gated on availability).
  Screenshot editor/annotate/pins/share links: annotate via `satty`/`swappy` if present; pin = floating image window; share links N/A (no service).
- Media tools: compress video (ffmpeg crf presets), batch image convert/resize (magick), watermark, make GIF (ffmpeg palettegen), extract text (tesseract) — file pickers via `DankFileBrowser`/zenity-free QML.
- App management (NixOS): updates → DMS SystemUpdateService; cleaner (~/.cache per-app sizes, journal vacuum via pkexec, `nix-collect-garbage -d`, trash) manual + scheduled; messaging downloads (~/Downloads/* matching Telegram/Discord/WhatsApp patterns older than N days → `dms trash put`); uninstaller (nix profile list/remove, flatpak if present, then leftovers in ~/.config ~/.local/share ~/.cache ~/.local/state reviewed → trash); package manager (Homebrew equivalent: `nix search nixpkgs`, `nix profile install/remove`, flatpak when present); port manager (`ss -ltnupH` → list, kill pid).
- Disk image installer: N/A (macOS .dmg). Finder shortcuts: N/A (file manager specific).

### agents (tabs/AgentsTab.qml, features/AgentsDaemon.qml, scripts/agent-usage.py)
Port `Services/AgentUsage`: parse Claude Code (`~/.claude/projects/**/*.jsonl`), Codex (`$CODEX_HOME` or `~/.codex/sessions/**/*.jsonl`, rate-limit snapshots), OpenCode (`~/.local/share/opencode`), Copilot CLI session logs: tokens per day/model/project, API-value using `Resources/agent-prices.json` (copy into repo), plan-limit windows & reset times where logs contain them, live sessions (recently modified), notify when a long task finishes (session idle after > N min active). Extra Codex homes list in settings.

### launcher (VorsLauncher.qml, launcher/*.js) — Command Bar, trigger ">"
Providers: apps (DMS AppSearchService), windows (niri), files (`fd`/`find` in $HOME, debounced, gated), clipboard history, snippets, math (safe expression parser, no eval), unit conversion (length, mass, temp, data, time, speed), emoji (bundled list), dates ("time in Tokyo", "+3d"), saved scripts (user list → run), quick toggles & all IPC actions, ports, quit apps, clean URL. App menu commands: N/A on Wayland.

### core
- Features hub: settings page listing Features.js grouped, with enable toggles, requirements status, "Install niri include" button, export/import settings JSON.
- Bar pill: icon + selected readouts; left click popout, right click quick panel (tab "Utilities").
- Popout: tab bar (hide tabs whose features are all disabled), user-reorderable section order (setting `ui.tabOrder`), compact layout toggle.
