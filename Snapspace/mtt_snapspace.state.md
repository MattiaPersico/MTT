# mtt_snapspace — where we left off

updated: 2026-12-01
- Done: 0.59, from the repo audit.
  - A new controller track is created with `InsertTrackAtIndex(n, false)`: the old `0` is true in Lua and gave the track the default FX and envelopes of the user's track template. `getControlTrack` returns the FX position `TrackFX_AddByName` reports instead of assuming 0, which pointed at the template's first FX when one was there.
  - Removed `printProjectSnapshotOnFile` and `printSnapIndexListOnFile`: no caller, and they wrote to a fixed Desktop path of one machine.
  - Syntax (`luac -p`) and argcheck on the saved file: no new findings.
- Not done:
  - The combo still labels mode 1 "Nearest Neighbors" and mode 2 "Inverse Distance Weighting (range)".
  - The nine near-identical gesture functions (3 inputs × 3 modes) were not merged.
  - Reported in the audit, not changed: `snapspace_save` is one file per folder (from `GetProjectPath`, the recording path), so two projects in the same folder share it; `ensureController` writes the controller JSFX only when it is missing, so an updated controller never reaches users who already have one.
- Waiting on:
  - A REAPER test of 0.59: with a default track template that has an FX, link to controller in a project without a controller track: the new track has only mtt_snapspace_controller and moving the cursor writes its X/Y.
  - The user's test of 0.57 and 0.58 in REAPER.
  - Four snapshots on the corners (panner L R Ls Rs): along the top edge the front/back parameter still dips towards the centre, 0.19 in mode 0 and 0.13 in mode 1 (left/right is now exactly linear in mode 1). A straight path there needs bilinear interpolation, which no mode does: the user has not asked for it.
