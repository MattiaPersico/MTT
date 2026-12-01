# mtt_envelope_stealer — where we left off

updated: 2026-12-01
- Done: version 0.23, the shared MTT look (Lib/mtt_ui.lua, as FMOD Sync; the user approved it on the Item Properties Randomiser, 2026-12-01). Comic Sans, the grey palette and the rounded corners are gone. Text stays at size 13 (11 for the dB labels and the drop target's time) because the window is a fixed 550 x 900 without scrollbar. index.xml ships Lib/mtt_ui.lua with the package. Syntax and argcheck: no new findings.
- Not done: nothing else asked.
- Waiting on:
  - A REAPER look at 0.23: FMOD Sync colours and font, square corners, the plot and every control still inside the window, nothing cut at the bottom.
  - A REAPER test of the 0.22 undo changes: drag a slider with auto update on and a take as the last drop target, let go, Ctrl+Z once: the envelope must return to its state before the drag, with one undo entry for the whole drag. Same with a track envelope target. Drop on an item with no Volume envelope, Ctrl+Z once: the envelope must disappear.
  - The 0.20 and 0.21 checks (drop creates and applies Volume on the target take only, single- and multiple-take items), still without a REAPER run.
