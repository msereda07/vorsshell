# VorsShell agent notes (Noctalia v5)

VorsShell is a native **Noctalia v5** Luau plugin (`id = "msereda07/vorsshell"`, `plugin_api = 60`).

## Repo layout
- `catalog.toml` — Noctalia plugin source catalog at repo root.
- `vorsshell/plugin.toml` — manifest, plugin-level `[[setting]]`, widget/panel/service/launcher entries.
- `vorsshell/translations/en.json` — required translation keys for every setting label/description.
- `vorsshell/service.luau` — background service: live/needs-input/full agent polling, `pill-wave.py` stream companion, `sys-fanctl`, keep-awake, clipboard/URL automation, bluetooth-on-sleep, shelf persistence.
- `vorsshell/island.luau` — main center pill bar widget (`ui.pixelStream` + overlaid native Noctalia typography; `agent_display = full|number|none`).
- `vorsshell/panel_hub.luau` — unified Control Center embedded tab (`context = "embedded"`) & standalone hub with second thin vertical pill rail switching all 7 sections.
- `vorsshell/panel_{agents,system,utilities,tools}.luau` — optional standalone individual tab panels.
- `vorsshell/lib/{common,ui_helpers,tab_agents,tab_system,tab_sound,tab_windows,tab_utilities,tab_shelf,tab_tools}.luau` — shared modules.
- `vorsshell/scripts/` — `agent-usage.py`, `pill_wave.c`, `pill-wave.py`, `sys-fanctl`, `sys-gaming`, `sys-gcc`, `sys-mon`, `tool-sys`, `shelf-tool`.
- `vorsshell/resources/agent-prices.json` — model pricing table.
- `tests/` — `test_fanctl.py`, `test_gaming.py`, `test_gcc.py`.

## Validation & Dev workflow
- Offline lint: `noctalia plugins lint vorsshell`
- Config validate: `noctalia config validate`
- C wave companion compile check: `cc -O2 -std=c11 -Wall -Wextra -Werror vorsshell/scripts/pill_wave.c -o /tmp/pw -lm`
- Unit tests: `python3 -I tests/test_gaming.py && python3 -I tests/test_gcc.py && python3 -I tests/test_fanctl.py && python3 -I vorsshell/scripts/shelf-tool selftest`
- Local live install: symlink `vorsshell/` to `~/.local/share/noctalia/plugins/vorsshell` (overrides git sources; `.luau` edits hot-reload automatically; manifest/config edits apply on `noctalia msg config-reload`).
- Logs: `tail -f ~/.cache/noctalia/noctalia.log`
- IPC tests:
  - `noctalia msg plugin msereda07/vorsshell:service all demo-working 3`
  - `noctalia msg plugin msereda07/vorsshell:service all preview-color-mode splits`
  - `noctalia msg plugin msereda07/vorsshell:service all preview-anim wave_around`
  - `noctalia msg plugin msereda07/vorsshell:service all demo-input VorsShell`
  - `noctalia msg plugin msereda07/vorsshell:service all test-done "VorsShell"`
  - `noctalia msg plugin msereda07/vorsshell:service all clear-previews`
  - `noctalia msg panel-toggle control-center vorsshell`
