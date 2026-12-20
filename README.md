# VorsShell for Noctalia v5

A native **Noctalia v5** plugin (`msereda07/vorsshell`) centered around live **AI Agent Status** inside the main center pill, paired with the full VorsShell tweak suite embedded directly inside Noctalia's Control Center with a matching second thin vertical sidebar rail.

## Highlights

- **Dynamic Center Pill (`msereda07/vorsshell:island`)** — styled frosted blur matching Noctalia's system theme (no liquid glass):
  - **Google-style wave around the pill, classic Google wavy line variants, and more** selectable independently for **Working**, **Needs Input**, and **Finished**: `wave_around`, `pulse`, `stretch`, `ocean_wave`, `static_outline`, `orbit_comet`, `aurora_sweep`, `wavy_line`, `wavy_line_voice`, `wavy_line_pulse`, `wavy_line_stretch`, `wavy_line_outline`, `wavy_line_static`.
  - **Per-agent colors** configurable in Plugin Settings (`Antigravity / Gemini`, `Claude Code`, `Codex`, `OpenCode`, `Copilot`, `Default`), plus configurable **Needs Input** and **Finished** colors.
  - **Outline cuts / blend modes (`color_mode`)** to show each individual working agent in its own color: `mono`, `splits`, `mono_splits`, `splits_gradient`, `gradient`, `smooth_gradient`.
  - **Agent count display modes (`agent_display`)**: `full` (agent/project + count), `number` (compact count + dots), `none` (light animation only around the clock pill).
  - Tracks **T3 Code** (live runs + pending user-input requests), **Claude Code**, **Codex**, **OpenCode**, and **Copilot CLI**.
  - **Notifications and connections**: the pill expands with a light effect when a notification arrives (silent during Do Not Disturb; click opens it) or when Wi-Fi, Ethernet, VPN or a Bluetooth device connects or disconnects.
  - **Answer agents from the pill**: click it while an agent waits to see the question, its options and a field for your own answer. This works for single questions from T3 Code agents; anything else (approvals, several questions, terminal agents) opens the agent's window instead (Umbriel).
- **Control Center Embedded Suite (`msereda07/vorsshell:hub`)**:
  - Mounts as a single `[[control_center.extra_tabs]]` entry (`context = "embedded"`) and provides a **second thin vertical pill rail** matching Noctalia's compact sidebar with a bottom **Settings** gear button (`noctalia.openSettings()`):
    - **Agents** — running agents, agents waiting for you (answer here), and plan limits.
    - **Pill** — every pill setting, grouped: General, Agents, Notifications, Connections, each with preview buttons.
    - **Hardware** — hwmon PWM **Fan Control** (profiles + per-fan manual % override via `sys-fanctl`), **NVIDIA GPU tuning** & **OpenRGB lighting** (`sys-gcc`), and **Monitor DDC/CI**.
    - **Shelf** — park files, links, and text; pin favorites; copy, open, reveal in file manager, **ZIP parked files** (`shelf-tool`), and share via **KDE Connect**.
    - **Tools** — drops down into one smaller icon per tool: **Keep Awake**, **Night Light**, **Clipboard** (URL cleaner, auto-clear), **Snippets**, **Gaming Mode**, **Capture** (OCR, color pick, recording), **Media** (`ffmpeg`), **Ports**, **Cleaner** (Nix GC, journal), and **Packages**.
- **Gaming Mode tile (`msereda07/vorsshell:gaming`)** — one-click toggle in Control Center: cooling profile, stop Docker, disable animations/blur, DND, keep awake and more, all restored on exit. Right click opens its options.
- **Launcher Provider**: `/vs` in Noctalia's launcher for jumping straight to any VorsShell section, toggling Gaming Mode, fan profiles, or snippets.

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

# Gaming Mode tile. This list replaces the default tiles, so keep the ones you use.
[[control_center.shortcuts]]
type = "msereda07/vorsshell:gaming"
```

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

# Open VorsShell inside Noctalia Control Center
noctalia msg panel-toggle control-center vorsshell
```

## License

GPL-3.0-or-later (see [LICENSE](LICENSE)).
