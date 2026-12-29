# mtt_GDriveSync — where we left off

updated: 2026-12-29
- Done:
  - Exposed the shared `Lib/mtt_ui.lua` custom background color override (`ui.bg_setting({ label = 'Custom docked background' })`) in `draw_config_section()`.
  - Verified with `tools/check.sh` (syntax ok, no new argcheck findings) and `tools/smoke.py` (5 frames ok).
- Not done: No live REAPER run of the custom background color override yet.
- Waiting on:
  - In REAPER with GDriveSync docked, verify `Custom docked background` toggles and updates the background live alongside other docked MTT scripts.
