<div align="center">

<img src="assets/logo.svg" alt="VorsShell" width="620">

**Your AI agents, live in the pill at the top of your screen.**

A plugin for [Noctalia](https://github.com/noctalia-dev/noctalia) v5 that shows who is working, who is waiting for you and who is done.<br>
Click the pill for your agents, fans, files, containers and more.

[Install](#install) · [The pill](#the-pill) · [The panel](#the-panel) · [Settings](#settings) · [Commands](#commands)

<img src="assets/hero.webp" alt="Three agents work, one asks a question, and the panel with the question grows out of the pill" width="860">

</div>

## The pill

At rest it is a clock. When something happens it lights up, says what it is, and goes back to being a clock.

| When agents work | When something happens |
|---|---|
| <img src="assets/pill/working.webp" alt="Three agent icons, the clock and the number 3 in a pill with a moving light" width="400"><br>**Agents work.** The light has the colors of the agents that are running. | <img src="assets/pill/conn.webp" alt="Headphones, connected" width="400"><br>**A device connects:** Bluetooth, Wi-Fi, Ethernet or VPN. |
| <img src="assets/pill/hover.webp" alt="Three colored dots with 5m, 2m and 1m below them" width="400"><br>**Point at it** to see how long each one has been at it. | <img src="assets/pill/capture.webp" alt="Recording, with a red dot and the time" width="400"><br>**Something uses your microphone, camera or screen.** |
| <img src="assets/pill/ask.webp" alt="Needs input, in a yellow light" width="400"><br>**An agent asks.** Click to read the question and answer it. | <img src="assets/pill/mark.webp" alt="The clock next to a red dot and the time of the recording" width="400"><br>**A mark stays until it is over.** Click it to stop a recording or a screen share. |
| <img src="assets/pill/finish.webp" alt="shop finished, 2m 14s, in a green light" width="400"><br>**An agent is done**, with its project and how long it took. | <img src="assets/pill/idle-hover.webp" alt="CPU temperature, date and today's cost" width="400"><br>**Point at the clock** for the CPU temperature, the date and today's agent costs. |

It knows **Claude Code**, **Codex**, **OpenCode**, **Copilot CLI** and everything that runs in **T3 Code**, including Antigravity and Gemini.

### Notifications

They arrive in the pill, and several at once take turns.

<img src="assets/pill/note.webp" alt="A message from Alex in the pill, with a blue line around it that shows the time left" width="675">

A long one can also grow out of the pill, and it stays open while you read it.

<img src="assets/pill/message.webp" alt="A message grows out of the pill until all of its text is visible" width="675">

### Music

The track stands left of the pill, and the line that is sung on the right. Point at any of them and they gather into a card with the controls, the lyrics and the volume.

It shows what plays on the computer. With TwinDesk and its Audio sync plugin it also shows what plays on your phone.

### Pick a style

Each style has its own animations and texts, and keeps the changes you make to it.

| Google | Google old |
|:---:|:---:|
| <img src="assets/styles/google.webp" alt="Google style: colors flow around the pill" width="420"> | <img src="assets/styles/google_old.webp" alt="Google old style: a wavy line in four colors" width="420"> |
| **Apple** | **Minimal** |
| <img src="assets/styles/apple.webp" alt="Apple style: a soft glow at the edge" width="420"> | <img src="assets/styles/minimal.webp" alt="Minimal style: an outline cut into the agents' colors" width="420"> |

**Custom** gives you all 20 animations. For every event you choose the animation, color, speed, strength and time, and you arrange the text by dragging its parts: clock, agent names, projects, next calendar event, music, network speed, GPU temperature and more.

### Click what you want to see

| Click on | Opens |
|---|---|
| Clock, date, next event | Noctalia's calendar |
| Music | Noctalia's media tab |
| Download, upload | Noctalia's network tab |
| CPU, GPU, memory, disk, uptime | Hardware |
| Cost, tokens, plan limit, last agent | Agents |
| Anywhere else | VorsShell, on the tab you used last |
| Right click | Settings |

## The panel

It is a tab in Noctalia's Control Center, with its own row of icons. You can also let it grow out of the pill, or open it as a floating window.

<table>
<tr>
<td width="50%" valign="top">
<img src="assets/panel/agents.webp" alt="The Agents tab with a question and two answers">

**Agents.** Questions that wait for you, running agents, and how much of your plan is used. Answer questions from T3 Code agents right here; for others a click opens their window.

</td>
<td width="50%" valign="top">
<img src="assets/panel/hardware.webp" alt="The Hardware tab with fan profiles and GPU tuning">

**Hardware.** Fan profiles or a fixed speed per fan, NVIDIA power limit and clocks, GPU lighting, and the brightness of your monitors.

</td>
</tr>
<tr>
<td valign="top">
<img src="assets/panel/shelf.webp" alt="The Shelf tab with parked files">

**Shelf.** Park files, links and text, and take them out later. Convert videos, sound and images, make ZIP files, send things with KDE Connect, or keep the shelf in step with your other computers.

</td>
<td valign="top">
<img src="assets/panel/docker.webp" alt="The Docker tab with containers grouped by project">

**Docker.** Containers by Compose project: start, stop, logs and shell. Add a second instance on free ports, or change the ports of one that exists.

</td>
</tr>
<tr>
<td valign="top">
<img src="assets/panel/gaming.webp" alt="The Gaming Mode tab with its options">

**Gaming Mode.** One click for more cooling, no containers, no animations and no interruptions. Turning it off brings everything back.

</td>
<td valign="top">
<img src="assets/panel/settings.webp" alt="The Settings tab with the pill in its title line">

**Settings.** Every change shows at once in the live pill in the title line.

</td>
</tr>
</table>

There are two small tools as well: **Keep Awake** stops the computer from going to sleep, and **Ports** lists what is listening on it.

### Drop files on the pill

Drag a file to the pill or to an edge of the screen. The shelf opens there and keeps it.

<img src="assets/panel/shelf-pill.webp" alt="The shelf, open below the pill, with five parked items" width="480">

## Install

You need **Noctalia 5.8** or newer and **Python 3**. A C compiler (`cc`, `gcc` or `clang`) builds the small program that draws the light.

```sh
noctalia msg plugins source add vorsshell git https://github.com/msereda07/vorsshell
noctalia msg plugins enable msereda07/vorsshell
```

Then add the pill to your bar and the panel to Control Center, in `~/.config/noctalia/config.toml`:

```toml
[bar.default]
center = ["vorsshell"]

[widget.vorsshell]
type = "msereda07/vorsshell:island"
capsule = true
capsule_padding = 0.0
capsule_fill = "surface_container"
capsule_opacity = 0.8
capsule_border_width = 0.0 # the pill draws its own border

[[control_center.extra_tabs]]
id = "vorsshell"
title = "VorsShell"
glyph = "sparkles"
panel = "msereda07/vorsshell:hub"
context = "embedded"
```

For a Gaming Mode button in Control Center, add this too. The list replaces the default buttons, so keep the ones you use.

```toml
[[control_center.shortcuts]]
type = "msereda07/vorsshell:gaming"
```

<details>
<summary><b>What some features need</b></summary>

<br>

Everything here is optional. Without it, only that feature is missing.

| Feature | Needs |
|---|---|
| Connections in the pill | NetworkManager, BlueZ |
| Microphone, camera and screen use | PipeWire |
| Converting files | `ffmpeg` |
| Sending files to a phone | KDE Connect |
| Docker tab | Docker, and access to its socket |
| Fan control | A mainboard whose fans Linux can control. It may ask for your password |
| GPU tuning and GPU fans | An NVIDIA card, and your password |
| Lighting | OpenRGB |
| Monitor brightness | `ddcutil` |
| Jumping to an agent's window | The Umbriel compositor |

</details>

<details>
<summary><b>The panel does not grow out of the pill</b></summary>

<br>

In these pictures Noctalia is patched so that panels grow out of the pill and the pill's light runs on around them. The standard Noctalia opens the same panel without that motion. Everything else works the same.

</details>

## Settings

Right click the pill. All settings are in VorsShell's own Settings tab, not in Noctalia's, and are saved in `~/.local/state/noctalia/plugins/data/msereda07/vorsshell/settings.json`.

## Commands

Type `/vs` in Noctalia's launcher to jump to any tab, toggle Gaming Mode or change the fan profile.

For key bindings and scripts, every command starts with `noctalia msg plugin msereda07/vorsshell:service all`:

| Command | What it does |
|---|---|
| `menu hub` | Opens or closes the panel from the pill |
| `hub-tab agents` | Chooses its tab: `agents`, `system`, `shelf`, `awake`, `gaming`, `docker`, `ports`, `settings` |
| `gaming-toggle` | Gaming Mode. Also `gaming-on` and `gaming-off` |
| `fan-profile silent` | Fans: `auto`, `silent`, `balanced`, `performance`, `full` |
| `keep-awake toggle` | Keep Awake. Give a number for minutes, or `stop` |
| `shelf-toggle` | The shelf. Also `shelf-open` and `shelf-close` |

<details>
<summary><b>Try the pill without waiting for something to happen</b></summary>

<br>

| Command | What it shows |
|---|---|
| `demo-working 3` | Three agents at work. `0` ends it |
| `demo-working claude,codex` | The agents you name |
| `demo-waiting 1` | An agent that waits for its subagents or background work. `0` ends it |
| `demo-input on` | An agent that asks. `off` ends it |
| `test-done "My project"` | An agent that is done |
| `test-notification` | A message |
| `test-connection` | A device that connects, or `test-connection off` |
| `test-capture mic` | Something in use: `mic`, `camera` or `screen` |
| `preview-anim wave_around` | One animation |
| `clear-previews` | Ends all of them |

</details>

## Privacy

VorsShell reads your agents' logs on your computer to see what they are doing and what they cost. It does not send them anywhere. Syncing the shelf between computers is off until you turn it on; it then talks directly to the computers you paired with a 6-digit code, over an encrypted connection.

For synced lyrics, the artist and the title of a song go to [lrclib.net](https://lrclib.net). From a browser, only titles that look like a song do. *Synced lyrics* in the settings turns this off.

## Development

How everything fits together, and how to test it, is in [AGENTS.md](AGENTS.md). Before a pull request:

```sh
noctalia plugins lint vorsshell
nix shell nixpkgs#luau -c python3 -I tests/test_ui.py
for t in tests/test_*.py; do [ "$t" = tests/test_ui.py ] || python3 -I "$t"; done
```

## License

[GPL-3.0-or-later](LICENSE). VorsShell started as a port of [vorssaint-utils](https://github.com/vorssaint/vorssaint-utils).
