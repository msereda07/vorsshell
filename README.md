# VorsShell for Noctalia v5

A native **Noctalia v5** plugin (`msereda07/vorsshell`) centered around live **AI Agent Status** inside the main center pill, paired with the full VorsShell tweak suite embedded directly inside Noctalia's Control Center with a matching second thin vertical sidebar rail.

## Highlights

- **Dynamic Center Pill (`msereda07/vorsshell:island`)** — styled frosted blur matching Noctalia's system theme (no liquid glass):
  - **Google-style wave around the pill, classic Google wavy line variants, and more** selectable independently for **Working**, **Needs Input**, and **Finished**: `wave_around`, `pulse`, `stretch`, `ocean_wave`, `static_outline`, `orbit_comet`, `aurora_sweep`, `wavy_line`, `wavy_line_voice`, `wavy_line_pulse`, `wavy_line_stretch`, `wavy_line_outline`, `wavy_line_static`.
  - **Per-agent colors** configurable in Plugin Settings (`Antigravity / Gemini`, `Claude Code`, `Codex`, `OpenCode`, `Copilot`, `Default`), plus configurable **Needs Input** and **Finished** colors.
  - **Outline cuts / blend modes (`color_mode`)** to show each individual working agent in its own color: `mono`, `splits`, `mono_splits`, `splits_gradient`, `gradient`, `smooth_gradient`.
  - **Agent count display modes (`agent_display`)**: `full` (agent/project + count), `number` (compact count + dots), `none` (light animation only around the clock pill).
  - Tracks **T3 Code** (live runs + pending user-input requests), **Claude Code**, **Codex**, **OpenCode**, and **Copilot CLI**.
- **Control Center Embedded Suite (`msereda07/vorsshell:hub`)**:
  - Mounts as a single `[[control_center.extra_tabs]]` entry (`context = "embedded"`) and provides a **second thin vertical pill rail** matching Noctalia's compact sidebar with a bottom **Settings** gear button (`noctalia.openSettings()`):
    - **Agents** — live working sessions, needs-input alerts, Center Pill Light live preview studio, API usage/cost & plan limits.
    - **Hardware** — **Gaming Mode** one-click performance toggle (cooling profile, stop Docker containers/service, disable Umbriel & Noctalia animations + blur/shadows, DND, keep awake, hide desktop widgets, CPU governor, power profile, GPU RGB off, stop systemd services, close apps & custom hooks; restores previous state on exit), live CPU/RAM/GPU/network/disk rings & sparklines, hwmon PWM **Fan Control** (profiles + per-fan manual % override via `sys-fanctl`), **NVIDIA GPU tuning** & **OpenRGB lighting** (`sys-gcc`), **Monitor DDC/CI**, and **Public IP / Speedtest**.
    - **Sound** — master output/mic switchers & sliders (0–150% boost), plus **per-app volume mixer & PipeWire output routing** (`wpctl`, `pw-dump`, `pw-metadata`).
    - **Windows** — live **Umbriel** window switcher with real app icons, search filter, snap/region/floating/maximize/tabbed/monitor actions, and close/kill.
    - **Utilities** — **Keep Awake** timers (`systemd-inhibit`), **Night Light + Kelvin temperature slider**, **URL Cleaner** (manual & auto), **Clipboard auto-clear**, **Text Snippets**, Lock Screen, and Bluetooth-on-sleep.
    - **Shelf** — park files, links, and text; pin favorites; copy, open, reveal in file manager, **ZIP parked files** (`shelf-tool`), and share via **KDE Connect**.
    - **Tools** — **Capture / OCR / Color Pick / Screen Recording** (`gpu-screen-recorder`), **Media Tools** (`ffmpeg`), **Listening Ports** manager, **System Cleaner / Nix GC / Journal vacuum**, and **Packages**.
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
```

## IPC & Testing

```sh
# Preview multi-agent colors (1..5 or comma-separated families; 0 restores live tracking)
noctalia msg plugin msereda07/vorsshell:service all demo-working 3
noctalia msg plugin msereda07/vorsshell:service all demo-working antigravity,claude,codex
noctalia msg plugin msereda07/vorsshell:service all demo-working 0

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
