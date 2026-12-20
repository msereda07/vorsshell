# VorsShell agent notes (Noctalia v5)

VorsShell is a native **Noctalia v5** Luau plugin (`id = "msereda07/vorsshell"`, `plugin_api = 60`).

## Repo layout
- `catalog.toml` — Noctalia plugin source catalog at repo root.
- `vorsshell/plugin.toml` — manifest, plugin-level `[[setting]]`, widget/panel/service/launcher entries.
- `vorsshell/translations/en.json` — required translation keys for every setting label/description.
- `vorsshell/service.luau` — background service: live/needs-input/full agent polling, `pill-wave.py` stream companion, `sys-fanctl`, keep-awake, clipboard/URL automation, bluetooth-on-sleep, shelf persistence & merge, `shelf-sync` daemon, pill events (`pill-tool events` → state `pill_event`), agent answers.
- `vorsshell/island.luau` — main center pill bar widget (`ui.pixelStream` + overlaid native Noctalia typography; `agent_display = full|number|none`).
- `vorsshell/panel_hub.luau` — unified Control Center embedded tab (`context = "embedded"`) & standalone hub with second thin vertical pill rail (Agents, Pill, Hardware, Shelf, Tools; Tools expands into one icon per tool section).
- `vorsshell/panel_menu.luau` — optional quick popup on pill click while an agent is working/waiting/done (`agent_popup_enabled`, `menu_glow`); when it is off the glow goes around the hub (`panel_glow`).
- `vorsshell/layer_shelf_{strip,card}.luau` — `[[layer]]` edge strip that opens the minimal shelf card on hover. Their settings live in the hub's Shelf tab.
- `vorsshell/panel_{agents,system,utilities,tools}.luau` — optional standalone individual tab panels.
- `vorsshell/lib/{common,ui_helpers,question_card,tab_agents,tab_pill,tab_system,tab_gaming,tab_utilities,tab_shelf,tab_tools}.luau` — shared modules. `tab_utilities`/`tab_tools` take a `section` (one tool) or nil (all).
- `vorsshell/shortcut_gaming.luau` — Gaming Mode Control Center tile.
- `vorsshell/scripts/` — `agent-usage.py`, `pill_wave.c`, `pill-wave.py`, `sys-fanctl`, `sys-gaming`, `sys-gcc`, `tool-sys`, `pill-tool` (notification/connection events, answering T3 questions, focusing agent windows), `shelf-tool`, `shelf-sync` (paired-device sync: mTLS + 6-digit code, off by default, TCP 47850 / UDP 47851; no external binaries, the shell's PATH has no `openssl`).
- `vorsshell/resources/agent-prices.json` — model pricing table.
- `tests/` — `test_fanctl.py`, `test_gaming.py`, `test_gcc.py`, `test_shelf_sync.py`, `test_pill.py`, `test_ui.py` (renders every entry on a fake host).

## Pill content
- Priority in `island.luau`: finished > notification/connection event > needs input > working > lyrics > idle clock.
- Lyrics slot (feature not built yet): set state `pill_lyrics = { active = true, text = "current line" }` and the pill shows it whenever nothing above it is active. Settings go in a new group in `lib/tab_pill.luau` (`GROUPS`) plus `plugin.toml` and `translations/en.json`.
- The wave companion has one shared pulse: `writeWaveState` picks the finish or event color/animation.

## Validation & Dev workflow
- Offline lint: `noctalia plugins lint vorsshell`
- Config validate: `noctalia config validate`
- C wave companion compile check: `cc -O2 -std=c11 -Wall -Wextra -Werror vorsshell/scripts/pill_wave.c -o /tmp/pw -lm`
- Unit tests: `python3 -I tests/test_gaming.py && python3 -I tests/test_gcc.py && python3 -I tests/test_fanctl.py && python3 -I tests/test_shelf_sync.py && python3 -I tests/test_pill.py && python3 -I vorsshell/scripts/shelf-tool selftest`
- UI render test: `nix shell nixpkgs#luau -c python3 -I tests/test_ui.py`
- Local live install: symlink `vorsshell/` to `~/.local/share/noctalia/plugins/vorsshell` (overrides git sources; `.luau` edits hot-reload automatically; manifest/config edits apply on `noctalia msg config-reload`).
- Logs: `tail -f ~/.cache/noctalia/noctalia.log`
- IPC tests:
  - `noctalia msg plugin msereda07/vorsshell:service all demo-working 3`
  - `noctalia msg plugin msereda07/vorsshell:service all preview-color-mode splits`
  - `noctalia msg plugin msereda07/vorsshell:service all preview-anim wave_around`
  - `noctalia msg plugin msereda07/vorsshell:service all demo-input VorsShell`
  - `noctalia msg plugin msereda07/vorsshell:service all test-done "VorsShell"`
  - `noctalia msg plugin msereda07/vorsshell:service all clear-previews`
  - `noctalia msg plugin msereda07/vorsshell:service all shelf-toggle`
  - `noctalia msg panel-toggle control-center vorsshell`
