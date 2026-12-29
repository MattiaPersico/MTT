# mtt_dock — where we left off

updated: 2026-12-29
- Done:
  - Exposed the shared `Lib/mtt_ui.lua` custom background color override (`ui.bg_setting()`) under `Display` in `draw_settings()`.
  - Verified with `tools/check.sh` (syntax ok, no new argcheck findings) and `tools/smoke.py` (5 frames ok).
- Not done: No live REAPER run of the custom background color override yet.
- Waiting on:
  - The user's REAPER check of the custom background override under Display in settings (toggle on/off, dark and light custom colors, live sync with other docked MTT scripts, waveform background and drag overlay following the chosen color).
  - The user's REAPER check of the outline during resize; the ring view (head, Shift+wheel with the trackpad, selection, drag-out, Cmd bands); the earlier checks of auto-add across two project tabs, after removal, and after restarting the dock; of “Update recorder”, independent recordings across project tabs, and whether action 1157 is “Options: Toggle snapping”.
