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

## Without DMS: DarkShadow's Shell

[DarkShadow's Shell](https://github.com/shadowww-dev/DarkShadowShell) (DSS) has no plugin API, so `dss/` runs VorsShell as its own
Quickshell instance next to it. It supplies small stand-ins for the DMS modules the plugin imports (theme from DSS's
`~/.config/rice/palette.json`, settings still in `~/.config/dms/plugin_settings.json`) and `dss/bin/dms`, a `dms` CLI stand-in
(IPC to this instance, `notify-send`, `wl-clipboard`, `grim`/`slurp`, `niri msg pick-color`, `gio trash`, and DSS's `rice-*` tools).

```kdl
// ~/.config/niri/user.kdl (DSS includes it last)
spawn-at-startup "/path/to/vorsshell/dss/run"
include optional=true "/home/you/.config/niri/vorsshell.kdl"
binds {
    Mod+Shift+A { spawn "/path/to/vorsshell/dss/bin/dms" "ipc" "call" "vors-dss" "toggle"; }
    Mod+X { spawn "/path/to/vorsshell/dss/bin/dms" "ipc" "call" "vors-dss" "commandBar"; }
}
```

- The bar pill becomes a panel (`vors-dss toggle`, or `vors openTab <tab>`); the header has the command bar and Settings.
- The DMS launcher provider becomes the command bar (`vors-dss commandBar`); Settings is a window (`vors-dss settings`).
- Not available here: bar readouts (DSS's bar has its own sysmon), the DMS island, DMS clipboard history (DSS's needs
  `cliphist`), backlight control, auto-clear on lock/sleep. Use the niri include line above rather than the Settings button,
  which edits `config.kdl` (DSS regenerates that file).
- `dss/run restart` after changing plugin files (only `dss/` itself hot-reloads).

## Island

With the DMS Dynamic Island enabled (feature "Dynamic Island", on by default), VorsShell adds:

- a **VorsShell chip** with a tiny status summary (mic muted, recording, keep awake, shelf item count). Click it to expand the
  VorsShell section: **Agents** (plan-limit bars with reset time, today's cost/tokens, live sessions), **Quick** (keep awake, mic
  mute, next output, clean URL, screenshot, record, color pick, open VorsShell; only enabled features show), **Status** (CPU,
  memory, GPU, disk, battery, network) and **Shelf** (see below).
- a **running chip** (e.g. "Claude · 2", progress = highest plan-limit use) while agent sessions are live. Click opens the Agents tab.
- a **"<agent> finished" announcement** when a long agent task ends (threshold in Settings > Agents), with an Open button.
  Without an island it falls back to `dms notify`; "Also send a notification" sends both.

Settings > Plugins > VorsShell > Island settings: chip side, section order/visibility (`agents,quick,status,shelf`), notify both.
IPC: `dms ipc call vors-island open agents`, `refresh`, `testDone` (fake announcement), `status`.

## Shelf

A place to park files, images, links and text and drag them out again later (feature "Shelf", Settings > Shelf).

- **Getting things in**: drag onto the **drop strip**, a 2 px layer-shell strip along a screen edge (top center by default).
  Wayland has no global "a drag started" signal, so the strip is always there but its surface is only the strip itself:
  clicks anywhere else never reach it (clicking the strip toggles the shelf). A drag that rests on it for 150 ms opens the
  shelf in the Dynamic Island's Shelf tab, a separate card, or both (`shelf.dropTarget`); a drag that wanders off without
  dropping closes it again. Also: the Utilities tab, the island tab, `vors-shelf add <path|url|text>`, `addClipboard`, and
  screenshots taken through VorsShell (`shelf.addCaptures`).
- **What is stored**: dropped files are referenced in place; files in temporary places (`/tmp`, `$XDG_RUNTIME_DIR`, `~/.cache`,
  e.g. attachments dragged from apps), dropped image data (an image dragged from a browser stays an image) and clipboard
  images are copied into `$XDG_DATA_HOME/vorsshell/shelf` (mode 0700) and deleted when their item leaves the shelf. The item
  list is plugin data `shelf.items`; entries a build cannot read are kept and written back, an unreadable list is backed up to
  `shelf.itemsCorrupt` and nothing is swept while that backup exists.
- **Using it**: click selects (shift: range), select all in the header, double-click opens, right-click for pin, open, open
  with, copy, share (copy, open with, email via `xdg-email`, KDE Connect devices), show in file manager, ZIP, move/copy to a
  folder, media tools, group into a pile / ungroup, remove. Drag a tile (or the selection) out into any app; with "remove after
  dropping" on (default) accepted items leave the shelf and the drag offers move, otherwise copy only. Pinned items stay on
  drag-out and "Clear". Dragging a tile out of the island shrinks the island out of the way unless the shelf is pinned
  (pin button = keep open). Dropping only images or one video offers "Keep on the shelf" or the media tools.
- **IPC** (`dms ipc call vors-shelf ...`): `toggle`, `show`, `hide`, `closeShelf`, `add <pathOrText>`, `addClipboard`,
  `clear` (pinned too), `clearUnpinned`, `pin <id>`, `remove <ids>`, `open <id>`, `openWith <id>`, `reveal <ids>`,
  `copy <ids>`, `zip <ids> <destDir>`, `moveTo <ids> <dir>`, `copyTo <ids> <dir>`, `group <ids>`, `ungroup <id>`,
  `share <ids> <copy|openwith|email|kdeconnect:DEVICE>`, `shareTargets <ids>`, `shareDry <ids> <target>`, `selectAll`,
  `clearSelection`, `keepOpen`, `list`, `status`. `<ids>` is comma separated; empty means the selection, else everything.
  The old `vors-utilities shelfAdd/shelfList/shelfCopy/shelfOpen/shelfRemove/shelfClear` still work. Bind `toggle` to a key in
  Settings > Input.

## Fan control

System tab > Fans (feature "Fan control"). Every hwmon `pwmN` channel is listed with its fan RPM, PWM %, source
temperature and state (Auto / Manual / Curve / Failsafe / Calibrating / error), plus the reason when nothing is controllable
("Driver not loaded", "No write permission ..."). The GPU fan is set in the System tab's
graphics card section (fixed % or auto, via NVML + pkexec); GPU temperature can also drive case fan curves.

- **Profiles**: Auto (the board's own control), Silent, Balanced, Performance (CPU-temperature curves), Full speed, Custom
  (each fan's own mode). Switch from the System tab, the island Status page, the Command Bar (`> fan silent` etc.) or IPC.
  A fan with "Follow profiles" off (e.g. a pump) keeps its own setting under every profile except Auto.
- **Per fan**: rename (defaults are guessed PRIME B450-PLUS header names, shown with "?"), hide, mode Auto / Manual % /
  Curve, curve source (CPU Tctl/Tccd, chip temperatures, GPU, or several = hottest wins), curve points (2-8, sliders + graph).
- **Calibrate** (one fan at a time, about a minute): spins the channel to 100% and 30% to see which `fanN` it drives, then
  steps down until the fan stops and up until it restarts. The result sets the minimum PWM (never below it; 0% only if
  calibration saw a clean stop/restart and you allow it). Uncalibrated fans never go below 30%. "Forget calibration" resets.
- **Safety** (all in the helper, not in QML): every controlled fan goes to 100% if CPU (or any curve source) reaches 85 °C
  or the GPU 90 °C (Settings > System), if a temperature it needs is unreadable for 5 s, or if a fan that was spinning reads
  0 rpm above its start PWM for 5 s (stall; stays until you change a setting). You get one notification per trip. Changes
  ramp (up 10 %/s, down 3 %/s) and curves have 2 °C hysteresis.
- **Restore**: `scripts/sys-fanctl` is one long-running helper that owns every write. It saves each channel's
  `pwmN_enable`/`pwmN` before taking it (also in `$XDG_RUNTIME_DIR/vorsshell-fanctl.json`) and puts them back on Auto
  profile, disable, plugin reload, SIGTERM/INT/HUP, stdin EOF, shell death, 15 s without a heartbeat from the shell, and
  exit. If the helper itself is SIGKILLed, the next helper restores from the state file first. If the original mode is
  rejected, it falls back to chip auto, then full speed - never a stuck low duty.
- **Resume / restart**: the chosen profile is re-applied when the shell starts. After suspend (or if the BIOS/another tool
  flips `pwmN_enable` back) the helper re-takes the channel within a second.

### Setup on NixOS (ASUS PRIME B450-PLUS, ITE IT8655E)

Mainline `it87` does not know the IT8655E; use the out-of-tree driver (`boot.kernelPackages.it87`, frankcrawford fork) and
let group `fanctl` write the pwm files, so VorsShell never needs a password:

```nix
boot.extraModulePackages = [ config.boot.kernelPackages.it87 ];   # if `modinfo it87` still shows the in-tree module,
boot.kernelModules = [ "it87" ];                                  # move the out-of-tree it87.ko under updates/ (overrideAttrs)
boot.extraModprobeConfig = "options it87 ignore_resource_conflict=1";
users.groups.fanctl = { };
users.users.<you>.extraGroups = [ "fanctl" ];
services.udev.extraRules = ''
  ACTION=="add", SUBSYSTEM=="hwmon", ATTR{name}=="it8*", RUN+="${pkgs.bash}/bin/sh -c '${pkgs.coreutils}/bin/chgrp fanctl /sys%p/pwm[0-9]* && ${pkgs.coreutils}/bin/chmod g+w /sys%p/pwm[0-9]*'"
'';
```

Then `sudo nixos-rebuild switch` and reboot (group membership needs a new login; the module and udev rule apply at boot).
Without the group/udev setup the helper falls back to running as root through `pkexec` (one password prompt per start;
Settings > System > "pkexec fallback" turns that off).

IPC (`dms ipc call vors-system ...`): `setFanProfile <auto|silent|balanced|performance|full|custom>`,
`setFanMode <channel|all> <auto|manual|curve>`, `setFanPercent <channel|all> <pct>`, `fanStatus`, `fanRestoreAuto`,
`fanCalibrate <channel>`, `fanCancelCalibration`, `fanSilent`, `fanBalanced`, `fanPerformance`, `fanFullSpeed`.
`<channel>` is an id (`it8655:2`), the fan's name, or its pwm number. Bar readout `fan` shows the visible fans' rpm, the
profile letter, and `FAILSAFE` (shown even when the readout is off). Tests: `python3 -I scripts/test_fanctl.py`.
Developers: `fanDevHwmon <dir>` points the (non-root) helper at a fake hwmon tree, `fanDevHwmon ""` goes back to `/sys`.

## Optional dependencies

Nothing is required beyond DMS and niri. A feature whose binary is missing is disabled and shows "needs <bin>" in Settings.

| Binary | Used for |
|---|---|
| `wpctl`, `pw-metadata` | Sound: output/input switching, per-app output |
| `python3` | Agents usage, niri bind generator, shelf helper |
| `kdeconnect-cli`, `xdg-email` | Shelf sharing |
| `pkexec` | Fan control fallback when the pwm files are not writable (see Fan control) |
| `ss` | Port manager |
| `systemd-inhibit` | Keep awake |
| `bluetoothctl` | Bluetooth off on sleep |
| `nix` | Cleaner, uninstaller, package manager |
| `ffmpeg`, `magick` | Compress video, GIFs, image convert, watermark |
| `tesseract`, `zbarimg` | OCR, QR |
| `wf-recorder` or `gpu-screen-recorder` | Screen recording |
| `satty` or `swappy` | Screenshot annotation |
| `speedtest-cli`, `nvidia-smi`, `ddcutil` | Speed test, NVIDIA GPU stats, DDC monitor control |
| `openrgb` | GPU lighting (NixOS: `services.hardware.openrgb.enable = true;` runs the server that owns the i2c bus) |

## License

GPL-3.0-or-later, as required by the upstream project (see [LICENSE](LICENSE)). Vorssaint is a trademark of its owners;
this port only uses the name to say what it is a port of.
