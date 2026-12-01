# mtt_snapspace — where we left off

updated: 2026-12-01
- Done: 0.63: fixes the crash of 0.62 at start (reported by the user: line 239, bad argument #6 to 'ImGui_DrawList_AddRect', number expected, got nil). A toolbar icon's colour is set only after its first frame; the old ImageButton accepted nil, the drawn icons need a colour: they get the text colour until then.
- Done: 0.62 (the user's notes on 0.61, 2026-12-01).
  - Help text: anchored to the canvas's bottom-left corner, 9 px from the bottom as from the left, from its measured height (it sat at a fixed 125 px from the bottom, measured on Comic Sans, with too much room under it).
  - Toolbar icons: camera, trash, link and gear are thin line drawings in the text colour (the gear is FMOD Sync's), with a square hover background, instead of the PNG icons (base64 in the script, written to disk at start: removed). Each button keeps the old footprint (icon plus frame padding); the first icon starts at the window padding and the gear ends at it (they were 5 px and 2 px from the edges).
  - Full screen: the icon left of the close button and a double click on the title bar, from the new Lib/mtt_fullscreen.lua (FMOD Sync's implementation, shared); the 900 x 900 size limit is not applied in full screen; Preferences opens inside the window at its right edge. index.xml ships mtt_fullscreen.lua with the package.
  - Syntax and argcheck: no new findings. Not seen on screen.
- Done earlier the same day (0.61):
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
  - A REAPER look at 0.62: help text in the bottom-left corner with even margins; the four icons drawn, evenly spaced, same margin at both ends; full screen icon and double click on the title bar, the canvas follows, back to the old size and place.
  - A REAPER look at 0.60: main window, Preferences and Color Picker in the FMOD Sync colours and font, square corners, nothing cut in the fixed-size Preferences; the Color Picker opens and closes with its X.
  - A REAPER test of 0.59: with a default track template that has an FX, link to controller in a project without a controller track: the new track has only mtt_snapspace_controller and moving the cursor writes its X/Y.
  - The user's test of 0.57 and 0.58 in REAPER.
  - Four snapshots on the corners (panner L R Ls Rs): along the top edge the front/back parameter still dips towards the centre, 0.19 in mode 0 and 0.13 in mode 1 (left/right is now exactly linear in mode 1). A straight path there needs bilinear interpolation, which no mode does: the user has not asked for it.
