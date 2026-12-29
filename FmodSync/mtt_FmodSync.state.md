# mtt_FmodSync — where we left off

updated: 2026-12-29
- Done:
  - In 0.10, fixed crash (`attempt to index a nil value (field 'cfg')` at `default_template` / `draw_settings`) when opening Settings in Mini (or floating) on an unsaved REAPER project where `S.cfg` is `nil`: guarded project-specific sections (`FMOD project`, `File names`, `Render`, `Render defaults`) and `save_cfg()` behind `S.cfg`, kept `Appearance` and `Diagnostics` accessible without a saved project, and added a nil guard in `default_template()`.
  - Earlier in 0.9, added the shared custom docked background color override in `Lib/mtt_ui.lua` (ExtState `mtt_ui`), exposed under `Appearance` in `draw_settings()`, and updated the macOS drag helper to use `UI.theme_bg_hex('2B2B2B')`.
  - Audited all 7 theme-backed scripts and `Lib/mtt_ui.lua`; verified with `tools/check.sh` (syntax ok, no new argcheck findings) and `tools/smoke.py` (5 frames ok).
- Not done: No live REAPER check of 0.10 yet.
- Waiting on:
  - In REAPER on an unsaved project with FMOD Sync Mini docked, click the gear icon: the Settings popup must open without error, showing the save notice plus `Appearance` and `Diagnostics`; enable `Custom background`, pick dark and light colors, test `Theme`, verify live sync across docked MTT scripts, then test again on a saved project.
  - The user's check of 0.8 on all three selected Larry lines after the 0.7 report “Si é la 0.7” and “dock é stato riavviato si”. All should return to Linked, with each FMOD event still playing the same recording and no temporary asset left behind.
  - The user's RX check of the previous detector on HVAC_01 was “quello é un copia e incolla della fine del file sull inizio e c'é un bel cliccone”. Compare the A/B files at the join and check the new detector on a take that was clean before; the discarded crossfade previously introduced clicks on some takes.
  - Visual check in the user's dock with a long FMOD error: resize through the fit boundary, inspect the full tooltip and confirm that the report disappears after 10 seconds without moving the FMOD status or buttons.
  - Earlier in-host checks remain open: dock/undock and full-screen transitions, selection and layout in both views (including the footer and empty selection), Loop and the simplified panel. Earlier feedback on the shared style: “si son uguale pare”.
  - Earlier REAPER/FMOD checks also remain open for renumbering from 00, Rename/Move/Replace/Unlink and strays, adopt/similar and folder suggestions, occupied or source-controlled destinations, linking across projects and late replies, duplicate names, sync errors and timeouts, config recovery, and macOS drag-helper lifecycle.
  - Earlier render/UI checks still include selection and muted items, sorting and filtering, per-take/track/project overrides and edits across selection changes, isolated rendering, tail suggestions, seamless loops, embedded cues, sync after rendering, and generated folders requiring Import Contents.
  - The user's REAPER check of the outline during resize in both Normal and Mini.
