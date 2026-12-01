# mtt_snapspace — where we left off

updated: 2026-12-01
- Done: 0.61.
  - Fix of the shared look: the window gets ImGui's default spacing back (window padding 8 x 8, item spacing 8 x 4, frame padding 4 x 3) as overrides of Lib/mtt_ui.lua: its layout was computed with it, and the shared paddings pushed the content against the right and bottom edges (reported by the user on Snapspace 0.60 with a screenshot: canvas touching the edges, toolbar icons oddly spaced).
  - Earlier the same day: 0.60, from the repo audit.
  - The shared MTT look (Lib/mtt_ui.lua, as FMOD Sync; approved by the user on the Randomiser, 2026-12-01): no Comic Sans, grey palette or rounded corners. Text stays at 13 (11 for the small labels) as laid out; the thin spacer lines of the preferences use a size-1 font of the same face. index.xml ships Lib/mtt_ui.lua with the package.
  - The Color Picker window got its flags as `p_open` (`Begin(ctx, 'Color Picker', flags)`): the flags were never applied. Now `Begin(ctx, 'Color Picker', true, flags)`.
  - ReaImGui is checked at start (a message instead of an error) and loaded from its own builtin path, not from the ReaTeam folder.
  - 0.59 (same day): controller track without template defaults, FX position from `TrackFX_AddByName`, debug helpers removed.
  - Syntax and argcheck: no new findings.
- Not done:
  - The combo still labels mode 1 "Nearest Neighbors" and mode 2 "Inverse Distance Weighting (range)".
  - The nine near-identical gesture functions (3 inputs × 3 modes) were not merged.
  - Reported in the audit, not changed: `snapspace_save` is one file per folder (from `GetProjectPath`, the recording path), so two projects in the same folder share it; `ensureController` writes the controller JSFX only when it is missing, so an updated controller never reaches users who already have one.
- Waiting on:
  - A REAPER look at 0.60: main window, Preferences and Color Picker in the FMOD Sync colours and font, square corners, nothing cut in the fixed-size Preferences; the Color Picker opens and closes with its X.
  - A REAPER test of 0.59: with a default track template that has an FX, link to controller in a project without a controller track: the new track has only mtt_snapspace_controller and moving the cursor writes its X/Y.
  - The user's test of 0.57 and 0.58 in REAPER.
  - Four snapshots on the corners (panner L R Ls Rs): along the top edge the front/back parameter still dips towards the centre, 0.19 in mode 0 and 0.13 in mode 1 (left/right is now exactly linear in mode 1). A straight path there needs bilinear interpolation, which no mode does: the user has not asked for it.
