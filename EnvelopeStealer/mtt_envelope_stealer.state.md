# mtt_envelope_stealer — where we left off

updated: 2026-12-01
- Done: 0.25, layout A (the user's choice on 2026-12-01, after 0.24's three side-by-side columns were judged "terribile": the middle column ran off the bottom, the others half empty, nothing aligned).
  - One row of three equal groups in a table (Source: Set Reference Item, its name or "No reference item", Definition, Gain, Compress, Attack, Release; Shape: Scale, Limits, Post Analysis Offset, Update analysis only on slider release; Target: Impose, Last Drop Target and its time, Lock, Automatically update), each under a separator title, sliders of a group as wide as each other with the labels in a fixed column; the curve under the row at full width.
  - The window's height is measured from its content at the end of every frame and used the next one (min = max = that height), so nothing can be cut; width from 1000 to 1900, the curve takes it.
  - The time line under Last Drop Target is one line, or one empty line without a target (was "\n\n" padding).
  - Syntax and argcheck: same findings as before. Not seen on screen: ReaImGui does not run here.
  - Earlier the same day: 0.24 three columns (replaced), 0.23 shared look, 0.22 undo fixes.
- Not done: nothing else asked.
- Waiting on:
  - A REAPER look at 0.25: three groups of equal height in a row, curve below at full width, nothing cut; set a reference: the window grows by the name line only if needed; widen the window: the curve grows; dragging the curve onto an item still works.
  - A REAPER test of the 0.22 undo changes: drag a slider with auto update on and a take as the last drop target, let go, Ctrl+Z once: the envelope must return to its state before the drag, with one undo entry for the whole drag. Same with a track envelope target. Drop on an item with no Volume envelope, Ctrl+Z once: the envelope must disappear.
  - The 0.20 and 0.21 checks (drop creates and applies Volume on the target take only, single- and multiple-take items), still without a REAPER run.
