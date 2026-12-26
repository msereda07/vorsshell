# VorsShell for Noctalia v5

A native **Noctalia v5** plugin (`msereda07/vorsshell`) centered around live **AI Agent Status** inside the main center pill, paired with the full VorsShell tweak suite embedded directly inside Noctalia's Control Center with a matching second thin vertical sidebar rail.

## Highlights

- **Dynamic Center Pill (`msereda07/vorsshell:island`)** — styled frosted blur matching Noctalia's system theme (no liquid glass):
  - **Styles**: pick **Google** (colored waves and glow), **Google old** (Assistant lines, dots and bars), **Apple** (Siri glow and waveform), **Minimal** (just the pill) or **Custom** (every animation). Each style keeps its own changes and can be reset.
  - **Seven moments**, each with its own animation, color, text and time: idle, agents working, an agent asks, done, message, device connected, microphone/camera/screen in use.
  - **Text editor**: the pill has a left, center and right lane. Drag parts between them or add and remove them: clock, date, agent icons, agent names, thread names, project, count, status, time spent and more. Ready-made layouts are included, with or without the clock.
  - **Per moment**: animation, color, speed, light strength, and how long the text shows (0 = until it is over).
  - **Per-agent colors** and ways to share the outline between several agents (cuts, blends, one color).
  - Tracks **T3 Code** (live runs + pending user-input requests), **Claude Code**, **Codex**, **OpenCode**, and **Copilot CLI**.
  - **Stats on hover**: point at the pill and it shows more about what is going on. The clock: CPU temperature, date and today's cost, or the full date, your next event, the music that plays, CPU and GPU heat, network speed, free disk and uptime, agent usage, or the last agent that finished. Agents working: the dots spread over the pill and rise, with the time, agent or project under each one, or the project sliding out of its dot with the time below. A question: who asks and since when. A message: the app and two lines of text, or the whole message grown out of the pill. It stays while you read it. Every event has its own hover text. The pill stays its size, grows sideways, or (**Full**) also opens a message completely.
  - **Transitions**: the pill changes its text up and down, sideways, apart to the sides, or by vanishing, at the speed you set.
  - **Notifications and connections**: the pill expands with a light effect when a notification arrives (silent during Do Not Disturb; click opens it) or when Wi-Fi, Ethernet, VPN or a Bluetooth device connects or disconnects (device icon and name on the left, connected/disconnected icon on the right). Choose how a message looks when it arrives (just the app, app and sender, compact, or expanded) and, separately, whether it expands when you point at it. Expanded grows the pill sideways and down to show all of it; long ones scroll. The Minimal style starts expanded.
  - **One message at a time**: when several arrive, each one stays for a minimum time (3 seconds, adjustable) before the next takes its place. One that stays until you click it comes back after the others.
  - **Microphone, camera and recording**: when an app starts to use one, the pill lights up in its color (microphone orange, camera green, recording red) and says which app it is. After a few seconds a mark stays in the pill for as long as it is in use. For each of the three you choose the color, the look (dot, icon, icon with time, name or app, or nothing) and the side of the pill. **Click the mark of a recording or a screen share to stop it**; it turns into a stop button when you point at the pill. What one app uses is shown together: a recording with a microphone, or a call that shares the screen, is one message and one mark. Point at the pill for a list of what is in use: the app, and below it microphone, camera and screen, each with its time. It sees screen recorders (`gpu-screen-recorder`, `wf-recorder`, `wl-screenrec`) and apps that share the screen, such as OBS or a browser. Each of the three can be turned off, and apps can be ignored.
  - **Click to open**: choose under **Open as**: the VorsShell tab in Control Center, a panel that grows out of the pill, or a floating window. While agents are active the panel opens on **Agents**. A right click opens the settings.
  - **Panels grow out of the pill**: on a Noctalia build with the pill-morph host patch, the panel morphs out of the pill and the pill's outline grows into the panel border. Other builds open the panel normally.
  - **Answer agents**: while an agent waits, the Agents tab shows its question, its options and a field for your own answer. This works for single questions from T3 Code agents; if one agent waits on anything else (approvals, several questions, terminal agents), clicking the pill opens that agent's window instead (Umbriel). An optional small popup with agents and limits is off by default.
- **Control Center Embedded Suite (`msereda07/vorsshell:hub`)**:
  - Mounts as a single `[[control_center.extra_tabs]]` entry (`context = "embedded"`) and provides a **second thin vertical pill rail** matching Noctalia's compact sidebar:
    - **Agents** — running agents, agents waiting for you (answer here), and plan limits.
    - **Hardware** — hwmon PWM **Fan Control** (profiles + per-fan manual % override via `sys-fanctl`), **GPU fans** that follow the profile in Gaming Mode, always or never (NVIDIA; asks for your password when it starts), **NVIDIA GPU tuning** & **OpenRGB lighting** (`sys-gcc`), and **Monitor DDC/CI**.
    - **Shelf** — park files, links, and text; pin favorites; copy, open, reveal in file manager, **ZIP parked files** (`shelf-tool`), and share via **KDE Connect**. Files that can be converted show the formats right on their row (needs `ffmpeg`): videos to MP4, MP3 or GIF, or a smaller MP4; sound to MP3; images to JPG, PNG or WebP. One click makes a new file next to the original and parks it too. Drag a file to the shelf's place and it opens there; drop it to park it. That place is a **screen edge** or, at the top, the **pill**, which then shows how many items are parked. Choose whether it also opens when you point there, only for a dragged file, or never, and how it looks: **List**, **Compact** or **Tiles**, with a preview of each. **Paired-device sync** (`shelf-sync`: mTLS + 6-digit code, off by default, TCP 47850 / UDP 47851) keeps shelves in step across machines. Both are configured in this tab.
    - **Tools** — every tool is its own rail item (the rail scrolls): **Keep Awake**, **Gaming Mode**, **Docker** (below) and **Ports**.
    - **Docker** — containers grouped by Compose project or as one list, sorted by state, name, age, port or image. Start, stop, pause, restart, logs and shell per container, and start/stop/restart for a whole project. **Add instance** copies a container with a free name and free ports; **New** starts one from an image. **Ports** shows what is open and to whom, opens it in the browser, and changes it by replacing the container (volumes are kept, and the old container comes back if the new one does not start). Removing asks twice.
    - **Settings** (gear at the bottom) — every setting, on the pages Pill, Agents, Hardware and Gaming, one level deep. The Pill page goes from the style and the animations to three cards: **Default** (what the pill shows), **Hover** and **Behavior**. A live copy of the pill sits in the title line: every change shows there at once, and it opens like the real one. Click the name of an event to see it.
- **Gaming Mode tile (`msereda07/vorsshell:gaming`)** — one-click toggle in Control Center: cooling profile for the case, CPU and GPU fans, stop Docker, disable animations/blur, DND, keep awake and more, all restored on exit. Right click opens its options.
- **Launcher Provider**: `/vs` in Noctalia's launcher for jumping straight to any VorsShell section, toggling Gaming Mode, or fan profiles.

## Installation & Configuration

Add this repo as a Noctalia plugin source (or symlink `vorsshell/` into `~/.local/share/noctalia/plugins/vorsshell`) and enable `msereda07/vorsshell`:

```toml
[plugins]
enabled = ["msereda07/vorsshell"]

[bar.default]
center = ["vorsshell"]

[widget.vorsshell]
type = "msereda07/vorsshell:island"
capsule = true
capsule_padding = 0.0
capsule_fill = "surface_container"
capsule_opacity = 0.8
capsule_border_width = 0.0 # island.luau draws the idle border and replaces it with the animated outline when active

[[control_center.extra_tabs]]
id = "vorsshell"
title = "VorsShell"
glyph = "sparkles"
panel = "msereda07/vorsshell:hub"
context = "embedded"
# header = false # only with the own-header host patch: VorsShell draws the title line, with the pill in it

# Gaming Mode tile. This list replaces the default tiles, so keep the ones you use.
[[control_center.shortcuts]]
type = "msereda07/vorsshell:gaming"
```

All settings are in VorsShell's own Settings tab, not in Noctalia's plugin settings. They are saved in `~/.local/state/noctalia/plugins/data/msereda07/vorsshell/settings.json`. The first start of version 2.3 takes over your old values as the **Custom** style; after that you can delete `[plugin_settings."msereda07/vorsshell"]` and the old widget options from Noctalia's config.

## IPC & Testing

```sh
# Preview multi-agent colors (1..5 or comma-separated families; 0 restores live tracking)
noctalia msg plugin msereda07/vorsshell:service all demo-working 3
noctalia msg plugin msereda07/vorsshell:service all demo-working antigravity,claude,codex
noctalia msg plugin msereda07/vorsshell:service all demo-working 0

# Notification, connection and question previews
noctalia msg plugin msereda07/vorsshell:service all test-notification
noctalia msg plugin msereda07/vorsshell:service all test-connection
noctalia msg plugin msereda07/vorsshell:service all test-connection off
noctalia msg plugin msereda07/vorsshell:service all demo-input on

# Microphone, camera and recording (mic, camera or screen; stays until clear-previews)
noctalia msg plugin msereda07/vorsshell:service all test-capture mic

# Preview animation variant & outline cut mode live
noctalia msg plugin msereda07/vorsshell:service all preview-anim wave_around
noctalia msg plugin msereda07/vorsshell:service all preview-color-mode splits_gradient
noctalia msg plugin msereda07/vorsshell:service all clear-previews

# Preview needs-input & completion pulse
noctalia msg plugin msereda07/vorsshell:service all demo-input VorsShell
noctalia msg plugin msereda07/vorsshell:service all demo-input 0
noctalia msg plugin msereda07/vorsshell:service all test-done "VorsShell"

# Toggle Gaming Mode (or force on/off)
noctalia msg plugin msereda07/vorsshell:service all gaming-toggle
noctalia msg plugin msereda07/vorsshell:service all gaming-on
noctalia msg plugin msereda07/vorsshell:service all gaming-off

# Toggle the hover shelf card (or force open/close)
noctalia msg plugin msereda07/vorsshell:service all shelf-toggle
noctalia msg plugin msereda07/vorsshell:service all shelf-open
noctalia msg plugin msereda07/vorsshell:service all shelf-close

# Toggle the hub from the pill (morphs on a patched host); pick the tab it opens on
noctalia msg plugin msereda07/vorsshell:service all menu hub
noctalia msg plugin msereda07/vorsshell:service all hub-tab agents

# Open VorsShell inside Noctalia Control Center (no morph: not toggled from the pill)
noctalia msg panel-toggle control-center vorsshell
```

## License

GPL-3.0-or-later (see [LICENSE](LICENSE)).
