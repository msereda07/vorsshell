# VorsShell feature map

Every feature from the upstream "Everything it does" list and what it becomes on niri + DMS.

Status: **Ported** = implemented in this plugin. **Via DMS** = DMS already does it (the plugin links to it).
**Via niri** = niri config/actions, generated into `~/.config/niri/vorsshell.kdl`. **N/A** = macOS-only or no Wayland equivalent.

IPC: `dms ipc call vors-<group> <function> [args]`. List all with `dms ipc show | grep -A40 "target vors"`.
Tabs open with `dms ipc call vors openTab <sound|system|windows|input|utilities|tools|agents>` (the `vorsShell` widget must be in a bar).
Every feature has an on/off toggle in Settings > Plugins > VorsShell > Features; features whose binaries are missing start off and show "needs <bin>".

## Sound

| Feature | Status | How to use | Notes |
|---|---|---|---|
| Volume mixer | Ported | Sound tab; `vors-sound setVolume <app> <pct>`, `volumeUp/volumeDown/toggleMute <app>` | 0-150% (boost toggle in settings); pin and reorder favourites |
| Per app output | Ported | Sound tab dropdown; `vors-sound setAppOutput <app> <sink>` | Needs `pw-metadata`; remembered per app and re-applied when the stream appears |
| Output switcher | Ported | `vors-sound cycleOutput`, `setOutput <name>`; Sound tab | Lowers volume when the default output disconnects (setting) |
| Microphone tools | Ported | `vors-sound toggleMicMute`, `setInput <name>`, `setMicVolume <pct>`; Sound tab | Needs `wpctl`; muted indicator in the bar. Not a privacy lock |
| Music app blocker | N/A | - | macOS Music.app behaviour |

## System

| Feature | Status | How to use | Notes |
|---|---|---|---|
| System monitor | Ported | System tab; `vors-system status` | CPU (per core), GPU (nvidia-smi / amdgpu), memory + PSI, hwmon temps, battery, disks, history graphs, top processes. Samples only while the tab is open or readouts/alerts need it |
| Fan Control (beta) | Ported | System tab Fans; island Status; `vors-system setFanProfile/setFanMode/setFanPercent/fanStatus/fanRestoreAuto/fanCalibrate` | Profiles (auto/silent/balanced/performance/full/custom), per-fan manual/curve, calibration, failsafes; helper writes pwm as the user (group fanctl + udev, see README) or via pkexec, restores on every exit path. GPU fan: see GPU tuning |
| GPU tuning + lighting + monitor control (Gigabyte Control Center) | Added | System tab GPU / GPU lighting / Monitor cards; `vors-system gpuApply/gpuReset/gpuStatus/rgbSet/rgbApply/rgbRefresh/ddcRefresh/ddcSet/monitorInput` | NVIDIA via NVML (`scripts/sys-gcc`, pkexec): power limit, core/memory clock offsets, fixed/auto fan, optional re-apply at login. Monitor via DDC/CI (`ddcutil` + `hardware.i2c.enable`): brightness/contrast/sharpness/volume sliders and input/colour preset/picture mode choices read from the monitor's capabilities. GPU lighting (RGB Fusion) via the OpenRGB CLI + its root server (`services.hardware.openrgb.enable`): the card's modes, Off, colour, brightness, speed; re-applied at shell start. N/A: fan curve for the GPU, OSD Sidekick USB-only extras |
| Menu bar readouts | Ported | System tab chips; `vors-system toggleReadout cpu\|mem\|gpu\|temp\|net\|battery\|fan` | Shown in the bar pill; optional usage bars |
| Network | Ported | System tab; `vors-system publicIp`, `speedTest` | Live up/down, session totals, local IP. Speed test needs `speedtest-cli` |
| Alerts | Ported | Settings > System | Sustained CPU, temperature, memory pressure, low disk, low battery; cooldown |

## Windows and dock

| Feature | Status | How to use | Notes |
|---|---|---|---|
| App switcher | Via niri | Windows tab; `vors-windows switcher` | Searchable window list with output filter. No live previews (niri has no per-window screencopy) |
| Window layout | Via niri | Windows tab "Layout actions"; `vors-windows columnWidthNext`, `maximize`, `fullscreen`, `center`, `toggleFloating`, `snapLeft/Right/Top/Bottom/TopLeft/TopRight/BottomLeft/BottomRight/Full`, `toMonitorNext/Previous/Left/Right`, `restore` | Floating snaps use niri floating geometry; `restore` returns to the remembered position. No edge or modifier-drag gestures |
| Dock Preview | Via DMS | DMS dock | - |
| Dock clicks | Via DMS | DMS dock | - |
| Maximize windows | Via niri | `vors-windows maximize` | `maximize-column`; niri has no Spaces |
| Fixed Space order | N/A | - | niri workspaces never reorder |
| Quit on close | Ported | Settings > Windows (app ids) | Watches the niri event stream; terminates the app when its last window closes |
| Quit and close protection | Ported | Bind `vors-windows protectedClose` instead of `close-window`; Settings > Windows | Per app: press twice within 600 ms (or confirm). Other apps close immediately |

## Keyboard and mouse

All input options are written to `~/.config/niri/vorsshell.kdl` by `scripts/gen-niri-binds` (Settings > "Regenerate binds").
niri does not merge device sections across files, so your existing device lines are copied into the generated file.

| Feature | Status | How to use | Notes |
|---|---|---|---|
| Text snippets | Ported | Input tab; `vors-input snippetPicker`, `snippet <name>`; Command Bar | `{clipboard} {date} {time} {datetime}` variables; inserted via clipboard paste. Auto-expansion while typing is impossible on Wayland |
| Smooth scrolling | Via niri | Settings > Input | `scroll-factor`; no inertial glide |
| Pointer acceleration | Via niri | Settings > Input | `accel-profile "flat"` and speed |
| Linear scrolling | Via niri | Settings > Input | Wheel scroll factor |
| Focus follows mouse | Via niri | Settings > Windows | `focus-follows-mouse` |
| Scroll direction | Via niri | Settings > Input | `natural-scroll` independently for mouse and touchpad |
| Scroll sideways while holding a key | Via niri | Settings > Input | `scroll-method "on-button-down"` with a chosen button (drag), not a keyboard key |
| Side buttons | Via niri | native | Back/Forward work in Linux apps |
| Mouse button shortcuts | Via niri | Settings > Input | `MouseBack/MouseForward/Mod+MouseMiddle/Mod+WheelScroll*` binds to a niri action or a `vors-*` IPC call. No drag gestures |
| Middle click | Via niri | Settings > Input | `click-method "clickfinger"` |
| Apps to leave alone | N/A | - | No global input hook on Wayland |
| Extra click filter | N/A | - | libinput handles it |
| Key debounce | N/A | - | libinput handles it |
| Super key | Via niri | Settings > Input | `caps:hyper` xkb option; tap action and app exclusions not available |
| Keyboard shortcuts | Ported | Settings > Input table | One table of every argument-less VorsShell IPC action to a niri key; written as binds in `vorsshell.kdl` |

## Clipboard, files and links

| Feature | Status | How to use | Notes |
|---|---|---|---|
| Clipboard history | Via DMS | Utilities tab "History"; `vors-utilities clipboardHistory`; `dms ipc call clipboard toggle` | Plugin adds pinned favourites (`pinLatestClipboard`) |
| Auto clear clipboard | Ported | Settings > Utilities; `vors-utilities clearClipboard` | After N seconds and on lock/sleep; history is kept |
| Paste as plain text | Ported | `vors-utilities pastePlain`; Utilities tab | Needs a paste helper (DMS `cl send-paste`) |
| Shelf | Ported | Drop strip (top edge by default) opens the island Shelf tab and/or an overlay card while dragging; Utilities tab; island Shelf tab; `vors-shelf toggle/add/addClipboard/...` (README "Shelf"); Settings > Shelf | Files, images, links, text and piles; pins survive restarts; select/range/select all; drag out (single or selection) as a real Wayland drag; open/open with/copy/share (KDE Connect, email)/reveal/ZIP/move or copy to folder/media tools; clear on close; captures to the shelf; per-app exceptions by focused window. N/A: shake to open and Finder-selection shortcut (no global pointer or file-manager selection API on Wayland), file promises (X11-only XDS; transient tmp files are copied instead), bookmark-based "follow moved files" (only moves done by the shelf are followed), Quick Look-style system kind strings (extension-based kinds instead) |
| Finder shortcuts | N/A | - | Use your file manager (nemo/nautilus) |
| Clean URL | Ported | `vors-utilities cleanUrl`; Settings > Utilities (automatic mode); Command Bar | Strips tracking parameters from the clipboard URL |
| Disk image installer | N/A | - | macOS .dmg |

## Everyday tools

| Feature | Status | How to use | Notes |
|---|---|---|---|
| Dynamic Island | Via DMS + Ported | DMS island; `vors-island open [agents\|quick\|status\|shelf]`, `refresh`, `testDone`, `status`; Settings > Island | The island itself is DMS. VorsShell adds a chip (source `vorsshell`) that expands into an Agents / Quick / Status / Shelf section (shelf count on the chip), a "running" chip while agent sessions are live and a "finished" announcement for long agent tasks (source `vorsshell.agents`). See README "Island" |
| AI agents | Ported | Agents tab; `vors-agents refresh` | Claude Code, Codex (extra `CODEX_HOME`s), OpenCode, Copilot CLI: plan limits, tokens, API value at list prices (`resources/agent-prices.json`), live sessions, long-task notification (island announcement when an island is available, else `dms notify`). Reads local logs only. Codex banked resets not available |
| Command Bar | Ported | Launcher trigger `>` (see Settings > Launcher) | Apps, windows, files, clipboard, snippets, math, units, emoji, dates, scripts, actions, ports, quit apps, clean URL. No app menu commands (no Wayland equivalent) |
| Quick panel | Via DMS | `dms ipc call vors openTab utilities`; widget right click | Utilities tab "Quick actions" is the palette |
| Quick toggles | Ported | Utilities tab; `vors-utilities toggleTheme`, `toggleDnd`, `lockScreen`, `ejectDisks`, `emptyTrash` | No desktop-icon toggle |
| Quit apps | Ported | Utilities tab; `vors-utilities quitList`, `quitApp <appId>`, `quitAll`, `quitAllButFocused`, `killApp <appId>` | Via niri window list (`SIGTERM`) |
| Radial menu | Ported | `vors-utilities radial [profile]`, `radialClose`; Settings > Utilities (JSON profiles) | Ring at the cursor; items run IPC/command/app/submenu |
| Scratchpad | Via DMS | `vors-utilities scratchpad` | Opens DMS Notepad |
| Cleaning Mode | Ported | `vors-utilities cleaningStart <mode>`, `cleaningStop`, `cleaningToggle` | Black or indicator overlay with input lock. Keep a way to stop it |

## Capture and create

| Feature | Status | How to use | Notes |
|---|---|---|---|
| Screen capture selector | Via DMS | Tools tab "Capture" | Separate buttons, no combined selector |
| Screenshot | Via DMS | `vors-tools screenshot region\|window\|full\|scroll`, `annotate`, `pin` | Uses `dms screenshot`; annotate needs satty or swappy. Pin shows a floating image. No share links, redaction or backgrounds |
| Screen recording | Ported | `vors-tools recordToggle`, `recordStart <mode>`, `recordStop` | Needs `wf-recorder` or `gpu-screen-recorder`; mic/system audio toggles (wf-recorder records one source). No trim/zoom editor |
| Camera preview | Ported | `vors-tools camera` | Floating mirror window |
| Copy text from screen | Ported | `vors-tools ocr`, `qr` | Needs `tesseract` (OCR) / `zbarimg` (QR) |
| Color picker | Via DMS | `vors-tools colorPick` | `dms color pick`; HEX/RGB/HSL/QML formats |
| Media tools | Ported | Tools tab "Media tools"; `vors-tools compressVideo`, `convertImages`, `watermark`, `makeGif`, `extractText` | ffmpeg for video/GIF, ImageMagick for images, tesseract for text |

## App management

| Feature | Status | How to use | Notes |
|---|---|---|---|
| App updates | Via DMS | Tools tab "Updates"; `vors-tools updatesCheck`, `updatesOpen` | DMS SystemUpdateService |
| Cleaner | Ported | Tools tab; `vors-tools cleanerScan`, `cleanerTrash`, `cleanerAuto`, `journalVacuum <mb>`, `nixGc` | Caches go to the trash; journal vacuum and nix GC run after a confirmation (`confirm` / `cancel`). Scheduled mode only moves to trash |
| Messaging downloads | Ported | `vors-tools downloadsScan`, `downloadsClean` | Telegram/Discord/WhatsApp folders; retention in settings; trashes, with confirmation |
| Uninstaller | Ported | `vors-tools uninstallList`, `uninstallScan`, `uninstallRun` | nix profile / flatpak; leftovers reviewed first |
| Homebrew manager | Ported | Tools tab "Packages"; `vors-tools pkgSearch`, `pkgInstall`, `pkgRemove` | `nix profile` (and flatpak when present) instead of Homebrew |
| Port manager | Ported | Tools tab "Ports"; `vors-tools portsList`, `portKill <pid> <force>` | Needs `ss` |

## Energy and display

| Feature | Status | How to use | Notes |
|---|---|---|---|
| Keep awake | Ported | `vors-utilities keepAwake <minutes>`, `keepAwakeToggle`, `keepAwakeStop`; Utilities tab | `systemd-inhibit`; conditions (apps, power, external display) in settings. No lid-closed mode |
| Displays | Ported | `vors-utilities brightnessUp/Down [size]`, `dim <pct> <output>`, `monitorVolume <pct>`, `monitorVolumeStep <delta>` | Software dimming via overlay; brightness via DMS; DDC parts need `ddcutil` |
| Extra brightness | N/A | - | MacBook XDR HDR headroom |
| Bluetooth on sleep | Ported | Settings > Utilities | Powers off Bluetooth on suspend and restores only if the plugin turned it off. Needs `bluetoothctl` |
