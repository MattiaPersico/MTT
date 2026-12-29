# mtt_FmodSync — where we left off

updated: 2026-12-29
- Done:
  - In 0.9, added the shared custom docked background color override in `Lib/mtt_ui.lua` (persisted in ExtState `mtt_ui`, keys `bg_custom` / `bg_color`), exposed under `Appearance` in `draw_settings()` via `ui.bg_setting()`.
  - Updated the macOS drag helper cell (`mtt_fmodsync_drag.js`) to read the background hex via `UI.theme_bg_hex('2B2B2B')` instead of calling `GetThemeColor('col_main_bg')` directly.
  - Verified with `tools/check.sh` (syntax ok, no new argcheck findings), `tools/smoke.py` (5 frames ok), and pure-Lua tests of `Lib/mtt_ui.lua`.
- Not done: No live REAPER run of the custom background color override yet.
- Waiting on:
  - In REAPER with FMOD Sync Mini docked (and floating Settings open): enable `Custom background` under Appearance, pick a dark and a light custom color (and test the `Theme` reset button), verify live update across docked MTT scripts and the macOS drag handle, then disable to confirm return to REAPER's theme background.
  - The user's check of 0.8 on all three selected Larry lines after the 0.7 report “Si é la 0.7” and “dock é stato riavviato si”. All should return to Linked, with each FMOD event still playing the same recording and no temporary asset left behind.
  - The user's RX check of the previous detector on HVAC_01 was “quello é un copia e incolla della fine del file sull inizio e c'é un bel cliccone”. Compare the A/B files at the join and check the new detector on a take that was clean before; the discarded crossfade previously introduced clicks on some takes.
  - Visual check in the user's dock with a long FMOD error: resize through the fit boundary, inspect the full tooltip and confirm that the report disappears after 10 seconds without moving the FMOD status or buttons.
  - Earlier in-host checks remain open: dock/undock and full-screen transitions, selection and layout in both views (including the footer and empty selection), Loop and the simplified panel. Earlier feedback on the shared style: “si son uguale pare”.
  - Earlier REAPER/FMOD checks also remain open for renumbering from 00, Rename/Move/Replace/Unlink and strays, adopt/similar and folder suggestions, occupied or source-controlled destinations, linking across projects and late replies, duplicate names, sync errors and timeouts, config recovery, and macOS drag-helper lifecycle.
  - Earlier render/UI checks still include selection and muted items, sorting and filtering, per-take/track/project overrides and edits across selection changes, isolated rendering, tail suggestions, seamless loops, embedded cues, sync after rendering, and generated folders requiring Import Contents.
  - The user's REAPER check of the outline during resize in both Normal and Mini.
