# mtt_snapspace — where we left off

updated: 2026-12-29
- Done:
  - Bumped to 0.66 to ship the updated `Lib/mtt_ui.lua` (version 2, shared custom docked background override). No functional changes to this floating-only script.
  - Verified with `tools/check.sh` (syntax ok) and `tools/smoke.py` (5 frames ok).
- Not done:
  - The combo still labels mode 1 "Nearest Neighbors" and mode 2 "Inverse Distance Weighting (range)".
  - The nine near-identical gesture functions (3 inputs × 3 modes) were not merged.
  - Reported in the audit, not changed: `snapspace_save` is one file per folder (from `GetProjectPath`, the recording path), so two projects in the same folder share it; `ensureController` writes the controller JSFX only when it is missing, so an updated controller never reaches users who already have one.
- Waiting on:
  - Enter and leave full screen twice: no error (0.64 fix).
  - A REAPER look at 0.62: help text in the bottom-left corner with even margins; the four icons drawn, evenly spaced, same margin at both ends; full screen icon and double click on the title bar, the canvas follows, back to the old size and place.
  - A REAPER look at 0.60: main window, Preferences and Color Picker in the FMOD Sync colours and font, square corners, nothing cut in the fixed-size Preferences; the Color Picker opens and closes with its X.
  - A REAPER test of 0.59: with a default track template that has an FX, link to controller in a project without a controller track: the new track has only mtt_snapspace_controller and moving the cursor writes its X/Y.
  - The user's test of 0.57 and 0.58 in REAPER.
  - Four snapshots on the corners (panner L R Ls Rs): along the top edge the front/back parameter still dips towards the centre, 0.19 in mode 0 and 0.13 in mode 1 (left/right is now exactly linear in mode 1). A straight path there needs bilinear interpolation, which no mode does: the user has not asked for it.
