<img src="assets/icon.svg" width="64" height="64" alt="">

# VorsShell

A [DMS](https://github.com/AvengeMedia/DankMaterialShell) (Quickshell) composite plugin for niri: a bar widget with popout tabs
(Sound, System, Windows, Input, Utilities, Tools, Agents), background daemons with `dms ipc` actions, and a Command Bar.
It is a port of the macOS menu-bar suite [vorssaint-utils](https://github.com/vorssaint/vorssaint-utils); it is not affiliated with that project.

Every upstream feature and what it maps to is in [FEATURES.md](FEATURES.md). Design notes are in [SPEC.md](SPEC.md).

## Install

```sh
git clone <this repo> ~/src/vorsshell
ln -s ~/src/vorsshell ~/.config/dms/plugins/VorsShell
```

1. DMS Settings > Plugins: scan and enable **VorsShell**.
2. Add the `vorsShell` widget to a bar (Settings > Dank Bar). Left click opens the popout, right click opens the Utilities tab.
3. Optional, for input options and keyboard/mouse binds: Settings > Plugins > VorsShell > "Install niri include". It generates
   `~/.config/niri/vorsshell.kdl` and, after you confirm, appends `include "vorsshell.kdl"` to `~/.config/niri/config.kdl`.
   (Or add that line yourself and use "Regenerate binds".)

Reload after editing: `dms ipc call plugins reload vorsShell`. Open a tab: `dms ipc call vors openTab system`.

## Island

With the DMS Dynamic Island enabled (feature "Dynamic Island", on by default), VorsShell adds:

- a **VorsShell chip** with a tiny status summary (mic muted, recording, keep awake). Click it to expand the VorsShell section:
  **Agents** (plan-limit bars with reset time, today's cost/tokens, live sessions), **Quick** (keep awake, mic mute, next output,
  clean URL, screenshot, record, color pick, open VorsShell; only enabled features show) and **Status** (CPU, memory, GPU, disk,
  battery, network).
- a **running chip** (e.g. "Claude · 2", progress = highest plan-limit use) while agent sessions are live. Click opens the Agents tab.
- a **"<agent> finished" announcement** when a long agent task ends (threshold in Settings > Agents), with an Open button.
  Without an island it falls back to `dms notify`; "Also send a notification" sends both.

Settings > Plugins > VorsShell > Island settings: chip side, section order/visibility (`agents,quick,status`), notify both.
IPC: `dms ipc call vors-island open agents`, `refresh`, `testDone` (fake announcement), `status`.

## Optional dependencies

Nothing is required beyond DMS and niri. A feature whose binary is missing is disabled and shows "needs <bin>" in Settings.

| Binary | Used for |
|---|---|
| `wpctl`, `pw-metadata` | Sound: output/input switching, per-app output |
| `python3` | Agents usage, niri bind generator |
| `pkexec` | Fan control |
| `ss` | Port manager |
| `systemd-inhibit` | Keep awake |
| `bluetoothctl` | Bluetooth off on sleep |
| `nix` | Cleaner, uninstaller, package manager |
| `ffmpeg`, `magick` | Compress video, GIFs, image convert, watermark |
| `tesseract`, `zbarimg` | OCR, QR |
| `wf-recorder` or `gpu-screen-recorder` | Screen recording |
| `satty` or `swappy` | Screenshot annotation |
| `speedtest-cli`, `nvidia-smi`, `ddcutil` | Speed test, NVIDIA GPU stats, DDC monitor control |

## License

GPL-3.0-or-later, as required by the upstream project (see [LICENSE](LICENSE)). Vorssaint is a trademark of its owners;
this port only uses the name to say what it is a port of.
