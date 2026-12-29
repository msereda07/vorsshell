# VorsShell agent notes (Noctalia v5)

VorsShell is a native **Noctalia v5** Luau plugin (`id = "msereda07/vorsshell"`, `plugin_api = 60`).

## Repo layout
- `catalog.toml` — Noctalia plugin source catalog at repo root.
- `vorsshell/plugin.toml` — manifest: widget/panel/service/launcher entries. It has no `[[setting]]` on purpose, see "Settings".
- `vorsshell/service.luau` — background service: live/needs-input/full agent polling, `pill-wave.py` stream companion, `sys-fanctl`, keep-awake, bluetooth-on-sleep, shelf persistence, merge & file conversion, `shelf-sync` daemon, pill events (`pill-tool events` → state `pill_event`), agent answers.
- `vorsshell/island.luau` — main center pill bar widget: `ui.pixelStream` light + the text lanes from `lib/pill_view.luau`.
- `vorsshell/panel_hub.luau` — unified Control Center embedded tab (`context = "embedded"`) & standalone hub with a second thin vertical pill rail (Agents, Hardware, Shelf, every tool as its own item in a list that scrolls, then the Settings gear). Entries `hub` (out of the pill) and `float` (middle of the screen).
- `vorsshell/panel_message.luau` — full text of a notification, grown out of the pill ("Expanded": `full_message` when it arrives, `hover_size = "full"` on hover). Entries `message_s/m/l`, one per height, because the host needs a fixed panel size.
- `vorsshell/panel_menu.luau` — optional quick popup on pill click while an agent is working/waiting/done (`agent_popup_enabled`, off by default; `menu_glow`); when it is off the glow goes around the hub or the whole Control Center (`panel_glow`).
- `vorsshell/layer_shelf_{strip,card}.luau` — `[[layer]]` edge strip and the shelf card it opens. `vorsshell/panel_shelf.luau` — the shelf out of the pill (entries `shelf_s/m/l`, one per height). Both only wrap `lib/shelf_view.luau`; see "Shelf".
- `vorsshell/layer_captures.luau` — `[[layer]]` below the pill that lists what is in use while the pointer is on it; see "Microphone, camera, screen".
- `vorsshell/lib/player.luau`, `vorsshell/layer_player.luau`, `vorsshell/layer_player_{left,right}.luau` — what plays, in a pill on each side of the main one, and the card they gather into; see "Player".
- `vorsshell/panel_{agents,system,utilities,tools}.luau` — optional standalone individual tab panels.
- `vorsshell/lib/{common,settings,pill_view,player,ui_helpers,shelf_view,question_card,tab_agents,tab_settings,tab_system,tab_gaming,tab_utilities,tab_shelf,tab_tools,tab_docker}.luau` — shared modules. `tab_utilities` takes a `section` (one tool) or nil (all); `tab_tools` is only Ports.
- `vorsshell/shortcut_gaming.luau` — Gaming Mode Control Center tile.
- `vorsshell/scripts/` — `agent-usage.py`, `pill_wave.c`, `pill-wave.py`, `sys-fanctl`, `sys-gaming`, `sys-gcc`, `tool-sys`, `sys-docker` (see "Docker"), `pill-tool` (notification/connection events, microphone/camera/recording use, stopping a recording or a screen share, answering T3 questions, focusing agent windows, the buttons of the phone's player), `shelf-tool`, `shelf-drag` (notices files dragged to the shelf, see "Shelf"), `shelf-sync` (paired-device sync: mTLS + 6-digit code, off by default, TCP 47850 / UDP 47851; no external binaries, the shell's PATH has no `openssl`).
- `vorsshell/resources/agent-prices.json` — model pricing table.
- `assets/` — logo and pictures for `README.md`. They were recorded in a headless Umbriel with made-up data; never use shots of the real desktop, they show private projects.
- `tests/` — `test_fanctl.py`, `test_gaming.py`, `test_gcc.py`, `test_shelf_sync.py`, `test_pill.py`, `test_docker.py`, `test_shelf_drag.py` (a real drag in a headless Umbriel), `test_ui.py` (renders every entry on a fake host).

## Settings
- All settings are in the plugin's own `settings.json` (in `noctalia.pluginDataDir()`), shared between entries as state `settings`. `lib/settings.luau` holds the list (`DEFS`), the styles and the store. Use `S.get(key)`, `S.set(key, value)` and `S.onChange(fn)`.
- Never write Noctalia's config (`noctalia msg config-set`, manifest `[[setting]]`): Noctalia then reloads the plugin's panels and the open panel closes.
- "Look" settings (animations, colors, text, seconds) are saved per style under `styles.<id>`; the rest is top level. Only values that differ from the style's defaults are saved.
- Styles are in `S.STYLES` (Google, Google old, Apple, Minimal, Custom). `anims` is what the style's pickers offer, `set` its defaults. Every default text layout must also be in `S.LAYOUTS`; the UI test checks that.
- Per event (`S.EVENTS`: idle, working, waiting, input, finish, notification, connection, capture) the keys are `anim_`, `text_`, `color_`, `seconds_`, `speed_` and `strength_<event>`. `working` and `waiting` have no color of their own, they use the agents' (`color_source`). `capture` has no `color_capture` either: its colors are per thing in use (`S.CAPTURES`: `color_screen`, `color_camera`, `color_mic`), and a pill event names its color in `colorKey`. `seconds_` 0 means "until it is over".
- `like` in a `def` names another setting whose value counts until this one is set. The tuning of `waiting` follows `working` that way.
- A new setting: add a `def` to the right list in `lib/settings.luau` (`S.BEHAVIOR` for the pill, `S.PAGES` for the rest); the Settings tab draws it. A setting per event goes in a column of `eventRow` in `lib/tab_settings.luau`.
- The Settings tab has one level: pages (Pill, Agents, ...), then cards. No sub-pages, tabs or "more" sections. The Pill page is: open as, style, animations, then the cards Default, Hover, In use (the marks) and Behavior, with one row per event. The parts of a text and the tuning of a light open under their row, one row at a time.
- The first start imports values from the old Noctalia config (`MOVED` and `S.load`).
- Hover text: `hover_<event>` holds its lanes (same editor and parts as `text_<event>`), `S.HOVER_LAYOUTS` its ready-made ones, the first being the default. `hover_dots` other than `off` replaces it for working agents, `hover_dots_waiting` for waiting ones (`S.DOTS`). An empty layout means the pill does not change on hover.
- `hover_size` is how the pill grows: `fit` (not at all), `expand` (sideways) or `full` (sideways, and a message opens completely). Only messages open in full.
- A new animation: add it to `pill_wave.c`, to `ANIM_OPTIONS` in `lib/common.luau` (same number) and to the styles that should offer it.

## Background helpers and fans
- Noctalia allows a service **4 `noctalia.runStream` processes** and refuses a 5th without an error (it returns `false`). The pill light, `pill-tool events`, `shelf-sync` and `sys-fanctl` use all four. Start anything else with `noctalia.runAsync` and `&` (see `newInhibitor` and `updateGpuFans` in `service.luau`).
- A fan helper reads its config from a file through `feedCommand`: rewrite the file for a new profile, remove it to stop the helper. Never restart a helper to change a profile.
- `sys-fanctl` drives the motherboard fans. `sys-gcc gpu-fans` drives the NVIDIA fans, needs root and reports a failure through the IPC event `gpu-fans-failed`. Both give the fans back when their input ends or goes silent.
- For root use `common.rootRunner()` (`root_runner()` in `sys-gaming`): `run0`, else `pkexec`. NixOS has no setuid `pkexec`. The password prompt needs a polkit agent, and Noctalia's is off by default.

- `runAsync` ends every command after at most 60 s, whatever timeout you pass. Longer work runs in the background with `&` and reports back with `noctalia msg plugin ... <event>` (see `shelfConvert` and `gpu-fans-failed` in `service.luau`).

## Shelf
- `lib/shelf_view.luau` draws the shelf everywhere: `items` the parked items in a view (`list`, `compact`, `tiles`), `create` the whole shelf with its closing by itself, `mini` and `screen` the pictures in the settings. The heights of the views are in `common.shelfListHeight`.
- Settings are in `shelf-prefs.json` (state `shelf_prefs`), drawn by `placeSettings` in `lib/tab_shelf.luau`. `openOn`: `hover`, `drag` (only a dragged file) or `off`. `common.openHub("shelf:settings")` opens them.
- `common.shelfInPill(prefs)` says whether the shelf is a part of the pill: edge top, `inPill` on, bar at the top. The service then sets `pill_shelf_request`, and `island.luau` toggles the smallest panel of `common.SHELF_PANELS` that fits, because only the bar widget can let it grow out of the pill.
- Noctalia never hears of a drag from another app. `shelf-drag` therefore lays an invisible Wayland surface over the shelf's place. A plain pointer makes it step aside, a dragged file makes it cover the whole open shelf, so the drop lands on it. It reports through the IPC event `shelf-drag`. It reads its config file again when it changes and ends when the file is gone.
- That surface must stay above the shelf. `shelf_layer_up` tells the service that a new layer came up, and the helper then raises itself.
- A layer that takes the keyboard ends a drag. So the card has `keyboard = "none"` unless a click opened it.
- Only the innermost part under the pointer gets `onHover`, so every part of the shelf uses `reports(<key>)`. A new part without it closes the shelf under the pointer.
- Panels get no `update()` ticks, so the panel counts down with frame ticks, and only while nobody uses it.
- `MAX_SURFACES` in `pill_wave.c` is used up. The small shelf panels share the light of the message panels of their size.

## Shelf conversion
- `common.convertFormats(item)` decides by file extension what a parked item can become, `ui_h.convertLine(item)` draws the chips in the Shelf tab and the hover card, and `shelf-tool convert` does the work. A new format: add it to `CONVERT` in `lib/common.luau` and to `RECIPES` in `shelf-tool`.
- State `shelf_jobs` maps an item id to the format it is being converted to. The result comes back through the IPC event `shelf-converted`.
- A conversion never replaces a file. The result goes next to the original, or into `shelf-store` when the original is a private copy there.

## Docker
- `lib/tab_docker.luau` only draws; `scripts/sys-docker` does the work through the Engine API on the local unix socket (the CLI cannot copy a container). It never prints environment variables: they hold passwords. Forms reach it as a file that it deletes, not as arguments.
- Group by `project_of()`, never by the project label alone: `compose build` bakes that label into the image, so any `docker run` of it carries it.
- Copies ("Add instance") drop the Compose labels, or Compose would remove them as surplus. `vorsshell.copy-of-project` keeps them in their group.
- Changing ports replaces the container: the old one is renamed and only deleted once the new one runs. Never pass `v=1` when deleting there, it would delete volumes that the other container uses.
- Every removal has two confirmations whose buttons swap sides. A `--rm` container is deleted when it stops, so its Stop button asks too.
- Test on the real Docker only with throwaway containers, and compare `docker ps -a` and `docker volume ls` before and after.

## Agents
- The fast and the full scan of `agent-usage.py` must return the same agents in the same order, or the pill flips between them. `test_t3_agents` in `tests/test_pill.py` checks both.
- Both read a log with `scan_file`, which goes on where it stopped (the fast one keeps its place in `agent-live.json.gz`). Never judge a turn by the end of a log: SolidCraft's agent gets screenshots, and one such line is megabytes (`test_big_log_lines`).
- T3 Code's database is the only source for its agents. Claude marks T3's log lines with `"entrypoint":"t3-code"` (also in the copies it makes to compact a chat); for other providers the native session id is in `provider_threads`. Never match by project name: T3 works in worktrees with other folder names.
- Follow T3's own sidebar. `waiting` on a live item means "Waiting" there: the run ended but a subagent or awaited command goes on, or it only waits for another thread. A command with `needsUserAction` counts as needs input. Runs with `idleCompaction` are hidden.
- Waiting agents are last in `agents_live.items` and count only when no agent works; the pill event is then `waiting` instead of `working` (its light is a still outline by default). `waitingSince` is when the run ended or called the other thread; the part `elapsed` shows it as "Wait time".

## Opening panels from the pill
- "Open VorsShell as" (`open_as`): `tab` opens Control Center on the VorsShell tab, so Noctalia's sidebar comes first and the VorsShell rail second (without a mounted tab it opens the standalone hub); `pill` opens the standalone hub; `float` opens the same panel in the middle of the screen, where the pill stays visible. A right click on the pill opens the Settings tab.
- The pill hides while a panel grows out of it, so the Settings tab has an island in the header line: its own copy with the real light (`api.island` in `lib/tab_settings.luau`). It is the last child of the hub's body, so it lies over the page. The title fades as it gets wide (`islandW`) and the page dims while a message is open in it (`islandOpen`).
- What the island shows: the last row touched (`show`, for as long as the event lasts), else the row that is open, else the clock.
- Control Center draws its own title line and clips everything above the tab. With `header = false` on the extra tab and `control-center-tab-own-header.patch`, it leaves that line out and opens the tab with the context `embedded:bare`; the hub then draws "VorsShell · <tab>" and the close button itself (`ownHeader`).
- Every setting must show its effect right away (`showEffect`): animation, color and text settings play their event; sizes, clock formats and transitions (`PEEKS`) set state `pill_peek`, which the island and the bar's pill show for a moment.
- The pill morph and the border that grows with it live in the host, in `dynamic-island-pill-morph.patch` (the user's NixOS config, `modules/desktop/umbriel/patches/`). Only panels toggled from the bar widget (`noctalia.togglePanel*`, not `noctalia msg`) morph.
- The patched host treats a `ui.pixelStream` sized exactly like the whole panel as its border and paints it above the content. So each panel size needs its own companion surface (menu 360x360, hub 680x580, messages `common.MESSAGE_PANELS`, Control Center `common.controlCenterSize()`).
- `noctalia.togglePanelWithContext(id, context)` exists only on the patched host; check for nil. Without it, toggle Control Center from the widget (still morphs) and switch its tab with `noctalia msg panel-open control-center <tab>`, which changes the tab of an open panel in place.
- Panel outline surfaces (`outline_only` in `pill_wave.c`) draw a quiet 1px rim while idle, so the idle pill border grows into the panel border too.

## Pill text and transitions
- `V.view(ctx, hovered)` in `lib/pill_view.luau` says what to show, `V.swapper()` moves from one view to the next. The bar and the Settings preview use the same two, so change motion only there.
- A new `view.key` means another text: it swaps with the chosen transition (`transition`, `transition_ms`). With the same key the text updates in place and only the width moves.
- A swap that is interrupted runs backwards from where it is; a third text waits for its end. Keep incoming and outgoing motion mirrored in `lanes` (in `V.swapper`), or turning around jumps (the UI test checks this).
- A lane node keeps props the host was not told again, so always pass `opacity` and `translateX` explicitly.
- The hover text is never narrower than the usual one, or the pill slips away from under the pointer. While it is on, the bar tooltip is off.
- `hold_message` keeps a message, and its light, while the pointer is on it (at most a minute).
- "Expanded" is an entry with `full` in a message's `S.LAYOUTS`; on hover `hover_size` decides. The parts stay for when another panel is open.
- Sensors start when they are first asked for, so `V.wakeSensors()` runs before the pointer comes. It turns the GPU sensor on only while a text shows it, because that keeps a sleeping card awake.
- The message panel covers the pill, which then hears that the pointer left. So the panel reports the pointer (`pill_message_pointer`), and the island alone decides: it holds the message and closes a panel that hover opened (`pill_message_close`).
- Only the topmost input area under the pointer gets `onHover`. `ui.pixelStream`, `ui.scroll` and its scroll bar are input areas without one, so in the message panel something with `onHover` lies over each of them. A spot that reports nothing closes the message.

## Pill content
- Priority in `island.luau`: message > needs input > working or waiting > lyrics > idle clock.
- A click opens the tab of the part it hits: `tab` (VorsShell) or `cc` (Control Center) in `S.ITEMS`. The part only reports the pointer (`onHover` → `partPointer`) and has no `onClick`, so left and right clicks still reach the pill's own `onClick`/`onRightClick`.
- The host gives the pointer to the topmost node there, even one without a callback. So a lane must not lie over another lane's text: the center lane is first and as wide as the pill, the sides get only the room next to it (`view.build` in `laneView`).
- Messages (finished, notification, connection, capture) take turns; "Messages" in `service.luau` alone decides which one shows. Start one with `addMessage`, end one with `dismissMessage` or `dropMessages`, never by writing `agent_finish` or `pill_event`.
- Each message has at least `min_seconds`, then the next one takes its place. One that stays until it is clicked (`seconds_` 0, `sticky`) steps aside and comes back after the others. Previews (`test`, `now`) do not wait.
- The service ends a message, not the island (`LATE_MS` is only for a service that is gone), or the clock shows for a moment between two.
- Lyrics slot (feature not built yet): set state `pill_lyrics = { active = true, text = "current line" }` and the pill shows it whenever nothing above it is active. Its settings go in `lib/settings.luau`.
- The wave companion has one shared pulse: `writeWaveState` picks the finish or event color/animation. An animation is sent as `number:strength:speed`.
- The island sets state `pill_width`, because the companion draws dots and bars for a known width.
- Only one panel can be open, so a full message stays a line in the pill while the user has a panel open.

## Player
- `P.feed()` in `lib/player.luau` runs in the service. It reads Noctalia's player and the phone's, chooses one, and publishes state `player` (only on news: scripts count the position on with `P.position`) and `player_lyrics`. The service shows the layer `player` only while there is a track.
- `layer_player.luau` draws both side pills and the card in one layer that lets clicks through until the card is open. The layers `player_left` and `player_right` are invisible, have no module requires, and only report the pointer. They are placed once nothing moves, so a movement that never ends also breaks the hover. The card has a pin button (`key = "pin"`) that keeps it open and shrinks the `player` layer to the exact card bounds (hiding `player_left`/`player_right`) so clicks outside pass through to underlying windows; messages/shelf temporarily step it aside and playback ending unpins it.
- Keep `fontSize`, glyph `size`, `maxWidth`, and `ui.image` dimensions fixed across animations in `layer_player.luau` (scale the cover with `scaleX`/`scaleY` and crossfade fixed pill/card labels) so Noctalia's Pango/Cairo/texture caches hit every frame; drive frame ticks only while springs move, not during hover dwell/leave timers.
- The card covers the main pill and shows a copy of it: while state `player_open` names its monitor, the island publishes `pill_mirror` (the nodes, with numbers for the callbacks; omitting `ui.pixelStream` while idle so hovering never connects a duplicate wave socket) and gets the clicks and the pointer back through `pill_mirror_act`. A right click does not reach the copy, only `ui.button` and `ui.pixelStream` can take one.
- The main pill opens the card only while it is calm (`showPlayer` in `island.luau`): a message, a question and the marks of what is in use keep their own hover. The card stays closed over an open panel.
- The host calls a slider's `onChange` also for a value that the script itself has set. Use `slider()` in `layer_player.luau`, which ignores those, or closing the card sets the old volume again.
- The host cannot measure text for a script, so `P.width` has the widths of the bar's font. Another font only makes the pills a bit too wide or cuts the text.
- Lyrics come from lrclib.net, matched by length. What a browser plays is looked up only when it looks like a song (`P.song`), so that the titles of other videos stay here.
- The phone's player comes from the TwinDesk plugin "Audio sync" through the IPC event `phone-media`: `{app, title, artist, album, playing, position, duration, art, here, speakers, speaker, volume}`, times in milliseconds, `{}` when it is over. `here` means that its sound comes out of this computer, and only tracks with `here = true` are displayed. The buttons go back with `pill-tool phone <json>` over its socket.

## Microphone, camera, screen
- `pill-tool events` sends everything in use as one list (`{"t":"capture","items":[...]}`) each time it changes. The service filters it into state `pill_capture` and starts a `capture` event for what is new.
- State `pill_capture` is drawn by `marksAt` as marks at the edges of the pill, next to every text, so it does not depend on the user's layouts. `mark_<kind>` is the look, `side_<kind>` the side. They are not part of a view: a swap of texts leaves them in place.
- The mark of a recording or a share is a button (`stop_capture` → `pill-tool stop <app>`). While the pointer is on it the pill does not hear of it, so it reports to the island (`markPointer`). It keeps the hover text but never starts it, or the pill grows and the button moves away. When a button is removed under the pointer the host reports nothing, so the island forgets it itself.
- With the pointer on the pill, the list `captures` below it says the app and what it uses since when (`V.captureGroups`). The pill keeps its usual hover text, so the stop button stays where it is. The island asks for the list (state `capture_card`), the service places it (`placeCaptureCard`). The marks have no tooltip, it would lie over the list.
- A recorder is stopped with SIGINT, so it saves its file. A share can only be ended by its app; `stop_sharing` removes the app's own PipeWire node, so it gets no picture. Removing the other end lets PipeWire connect the app to the camera.
- Never test the stop button while the user records: it ends every recorder it can see.
- What belongs to one app is shown as one. A recording or share has the camera and microphone of the same app in its mark, and what an app starts within one message goes into that message (`showCaptures`, one per app).
- The recorder's own streams have the app "", like the recording (`Capture.found`). Through the portal, the default of Noctalia's recorder, it would else be there twice, as "Recording" and as "Screen shared". Its audio streams are called `gsr-<source>`; only the binary tells whose they are. Its video stream has no `application.*` at all: that is in the props of its PipeWire client, so `Graph.owner` reads both.
- Microphone: the source of the PipeWire link decides. Recording what the speakers play is a capture stream too. Level meters (`stream.monitor`) and filters (`node.link-group`) do not count.
- Camera: PipeWire links, and programs that hold `/dev/video*` open. That scan takes about 40 ms, so inotify starts it, never a timer.
- Recording: a recorder process (`RECORDERS`, looked for every 2 s, names cut to 15 characters as in `/proc/<pid>/comm`; through the portal it counts once its stream is there, not while the user still picks a screen), or a PipeWire link from a screen cast ("Screen shared"). `gpu-screen-recorder -r` is a replay buffer that always runs, so it does not count.
- To test for real: `pw-record /tmp/x.wav`, `sleep 9 < /dev/video0`, and any recording.

## Validation & Dev workflow
- Offline lint: `noctalia plugins lint vorsshell`
- Config validate: `noctalia config validate`
- C wave companion compile check: `cc -O2 -std=c11 -Wall -Wextra -Werror vorsshell/scripts/pill_wave.c -o /tmp/pw -lm`
- Unit tests: `python3 -I tests/test_gaming.py && python3 -I tests/test_gcc.py && python3 -I tests/test_fanctl.py && python3 -I tests/test_shelf_sync.py && python3 -I tests/test_pill.py && python3 -I tests/test_docker.py && python3 -I tests/test_shelf_drag.py && python3 -I vorsshell/scripts/shelf-tool selftest`
- UI render test: `nix shell nixpkgs#luau -c python3 -I tests/test_ui.py`
- Live install: see "Always update the running Noctalia" below.
- Logs: `tail -f ~/.cache/noctalia/noctalia.log`
- IPC tests:
  - `noctalia msg plugin msereda07/vorsshell:service all demo-working 3`
  - `noctalia msg plugin msereda07/vorsshell:service all preview-color-mode splits`
  - `noctalia msg plugin msereda07/vorsshell:service all preview-anim wave_around`
  - `noctalia msg plugin msereda07/vorsshell:service all demo-waiting 1`
  - `noctalia msg plugin msereda07/vorsshell:service all demo-input VorsShell`
  - `noctalia msg plugin msereda07/vorsshell:service all test-done "VorsShell"`
  - `noctalia msg plugin msereda07/vorsshell:service all test-capture mic` (or `camera`, `screen`; until `clear-previews`)
  - `noctalia msg plugin msereda07/vorsshell:service all phone-media '{"title":"Song","artist":"Band","playing":true,"duration":200000,"position":0,"here":true}'` (until `phone-media '{}'`)
  - `noctalia msg plugin msereda07/vorsshell:service all clear-previews`
  - `noctalia msg plugin msereda07/vorsshell:service all shelf-toggle`
  - `noctalia msg panel-toggle control-center vorsshell`

## Always update the running Noctalia
After every change to the plugin, load it into the user's running Noctalia so they can test it, before you report the work as done. Do not wait to be asked.

`~/.local/share/noctalia/plugins/vorsshell` is a symlink to the `vorsshell/` folder Noctalia loads (it overrides git sources). It normally points at the main checkout, so edits in a worktree do not show until you switch it:

```sh
git fetch -q origin; git merge-base --is-ancestor origin/main HEAD || { echo "STOP: behind origin/main, merge it first"; false; } &&
ln -sfn "$(git rev-parse --show-toplevel)/vorsshell" ~/.local/share/noctalia/plugins/vorsshell &&
noctalia msg plugins disable msereda07/vorsshell && sleep 1 && noctalia msg plugins enable msereda07/vorsshell
```

- Never skip the first line. A folder that is behind `origin/main` puts fixed bugs back on the user's screen: phantom agents named after T3 worktrees (`t3-2827ef40-...`) came back this way. It also holds for the main checkout, which is often behind: `git pull --ff-only` there first.
- The disable/enable is needed after a switch (file watchers stay on the old folder) and after edits in `scripts/`. It stops fan control, Gaming Mode's lock and Keep Awake, so check that none is in use first.
- Once the link points at your folder, `.luau` edits hot-reload. For `plugin.toml` run `noctalia msg config-reload`.
- Lint and run the tests first. Then check `~/.cache/noctalia/noctalia.log` for new errors, and tell the user what to look at and how to trigger it (see the IPC tests above).
- Host patches (`~/nix`) are the exception: they need the user's own `nixos-rebuild`, so say so.
- When the work is merged into the main checkout or the worktree is about to be removed, point the link back at the main checkout the same way. A dangling link removes the pill from the bar.
