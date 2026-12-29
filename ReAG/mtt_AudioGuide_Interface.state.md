# mtt_Audioguide_Interface — where we left off

updated: 2026-12-29
- Done:
  - Bumped to 0.31 to ship the updated `Lib/mtt_ui.lua` (version 2, shared custom docked background override). No functional changes to this floating-only script.
  - Verified with `tools/check.sh` (syntax ok) and `tools/smoke.py` (5 frames ok).
- Not done:
  - Proposals 4, 5, 6, 8, 9 (corpus kept in the project, presets, simple/advanced mode, new take per run, import AudioGuide's tracks): not asked.
  - From the audit, not asked: `magf.normalizeMediaItem` (no caller) skips every other selected item; `updatePythonPath` writes into `mtt_audioguide_paths.lua`, which a ReaPack update can overwrite.
- Waiting on:
  - The user's test in REAPER of the rest of 0.29/0.30: Match Target on several items, Cancel, an error showing AudioGuide's output, a trimmed target lining up with its item, parameters kept after a restart. Only Quick Match has had a verdict so far.
