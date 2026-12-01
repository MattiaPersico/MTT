# mtt_Audioguide_Interface — where we left off

updated: 2026-12-01
- Done: 0.28 (the user's notes on 0.27, 2026-12-01).
  - Section headers at 15, the body's size (they were 18: "font colossali").
  - The first header, Target Sound File Parameters, starts at the parameters child's left edge like the others (0.26 had moved it to the window padding, 8 px in). The child is as wide as the content region, so the headers have the same margin left and right.
  - Smoke run (tools/smoke.py, 30 frames): passes; it reproduces the 0.26 crash on the 0.26 file.
- Done: 0.27.
  - Crash at start of 0.26 (reported by the user: line 1349, 'reaper.ImGui_SetCursorPosX': expected 2 arguments maximum): the header's x was `GetStyleVar(...)` passed straight as an argument, and GetStyleVar returns x and y. Now wrapped in parentheses (x only). argcheck did not flag it.
  - 0.26:  - Right margin (reported by the user on 0.25 with a screenshot: Preferences and the headers touching the right edge): Minimize and Preferences are right-aligned from their measured width and the window padding (before: fixed offsets 89 and 72 px, measured on Comic Sans); the section headers start at the content's left edge instead of x = 0, so their frame overhangs both sides by the same amount.
  - 0.25:  - Fix of the shared look: the window gets ImGui's default spacing back (window padding 8 x 8, item spacing 8 x 4, frame padding 4 x 3) as overrides of Lib/mtt_ui.lua: its layout was computed with it, and the shared paddings pushed the content against the right and bottom edges (reported by the user on Snapspace 0.60 with a screenshot: canvas touching the edges, toolbar icons oddly spaced).
  - Earlier the same day: 0.24, the shared MTT look (Lib/mtt_ui.lua, as FMOD Sync; approved by the user on the Randomiser, 2026-12-01). Comic Sans (an absolute macOS path) is replaced by sans-serif 15 for the body and 18 for the section headers, the grey palette and rounded corners by the shared ones; the reaper.ImGui_* calls stay on the 0.9 shim, now loaded from ReaImGui's builtin path, with a ReaImGui check at start. The style is now popped also when the main window is not visible (before, the pops sat inside `if mw_visible` and a hidden window left 24 colours, 6 variables and the font pushed). index.xml ships Lib/mtt_ui.lua with the package. Syntax and argcheck: no new findings.
  - 0.23 (same day): Target Sound File Parameters header shown, cancelled path dialogs, JS and SWS guards, Lua 5.5 loop variable.
- Not done (reported in the audit, not asked):
  - `magf.normalizeMediaItem` (no caller) unselects items while iterating the selection by index, so it skips every other one.
  - `updatePythonPath` writes the user's Python path into `mtt_audioguide_paths.lua`, a file ReaPack ships: an update can overwrite it.
  - The full manual review of ReAG is still to do.
- Waiting on:
  - A REAPER look at 0.26: same margin left and right for the buttons row and the headers; Minimize / Maximize keeps its place next to Preferences.
  - A REAPER look at 0.24: main window, minimized window and Preferences in the FMOD Sync colours and font, square corners, nothing cut in the fixed-size windows.
  - The user's check in REAPER (0.23) that the "Target Sound File Parameters" section now shows and opens, and that cancelling "Set Environment Path" shows no error.
