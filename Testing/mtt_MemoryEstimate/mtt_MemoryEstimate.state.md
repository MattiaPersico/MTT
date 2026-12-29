# mtt_MemoryEstimate — where we left off

updated: 2026-12-29
- Done:
  - Exposed the shared `Lib/mtt_ui.lua` custom background color override (`ui.bg_setting()`) under `Appearance` in `draw_settings_widgets()` (available in both the full window and detached settings window).
  - Verified with `tools/check.sh` (syntax ok, no new argcheck findings) and `tools/smoke.py` (5 frames ok).
- Not done: No live REAPER run of the custom background color override yet.
- Waiting on:
  - A REAPER look floating and docked (stacked bar), with the Settings and Details windows open: FMOD Sync colours and font, nothing cut, and the Appearance custom background override updating the docked background live.
