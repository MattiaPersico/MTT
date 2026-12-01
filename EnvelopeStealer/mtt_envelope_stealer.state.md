# mtt_envelope_stealer — where we left off

updated: 2026-12-01
- Done: 0.24, horizontal layout (asked by the user on 2026-12-01: same order as before, spread in width).
  - Three columns, in the order of the work: reference and analysis (Set Reference Item with its name under it, Definition, Gain, Compress, Attack, Release, Update analysis only on slider release), the curve (plot, Scale, Limits, Post Analysis Offset), the drop target (Impose envelope on target item volume, Last Drop Target, Lock, Automatically update). The window is 1180 x 430, resizable in width up to 1900; the curve column takes the extra width.
  - The plot fills its column: its width came from the window width minus 15 px, and with the shared paddings it ran out of the window on the right (user's screenshot of 0.23). The guide text is centred on the plot.
  - ImGui's default spacing (window padding 8 x 8, item spacing 8 x 4, frame padding 4 x 3) over the shared look: the plot's drawing offsets assume it. Long checkbox labels wrap inside their column.
  - Syntax and argcheck: same findings as before (known false positives). Heights worked out by hand: the curve column needs about 371 px of the 395 available.
  - 0.23 (same day): shared MTT look from Lib/mtt_ui.lua.
- Not done: nothing else asked.
- Waiting on:
  - A REAPER look at 0.24: three columns, nothing cut at the right or bottom, margins even; widen the window: the curve grows; drag the curve onto an item still works.
  - A REAPER test of the 0.22 undo changes: drag a slider with auto update on and a take as the last drop target, let go, Ctrl+Z once: the envelope must return to its state before the drag, with one undo entry for the whole drag. Same with a track envelope target. Drop on an item with no Volume envelope, Ctrl+Z once: the envelope must disappear.
  - The 0.20 and 0.21 checks (drop creates and applies Volume on the target take only, single- and multiple-take items), still without a REAPER run.
