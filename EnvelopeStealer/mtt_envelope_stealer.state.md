# mtt_envelope_stealer — where we left off

updated: 2026-12-01
- Done: 0.27 (the user's notes on 0.26, 2026-12-01).
  - The reference's name is on the line of Set Reference Item, right of the button ("No reference item" greyed when there is none).
  - Last Drop Target sits apart from the curve, 14 px under it, its lines ending where the parameters column ends.
  - The limit lines are drawn only where they cut the curve: a top limit at or over the top of the scale (24 dB) and a bottom limit at -150 dB no longer double the frame's edge.
  - The size-constraint callback is attached to the context (as in Snapspace 0.64, where its loss crashed).
  - Smoke run (tools/smoke.py, 30 frames): passes. Syntax and argcheck: same findings as before.
- Done earlier the same day (0.26): 0.26 (the user's notes on 0.25, 2026-12-01).
  - Plot: the low end of the scale never showed (user: the curve went under the frame at the bottom and the bottom limit appeared only above about -125 dB). The curve was drawn from the cursor position with hand offsets (-4.5, -2.5) inside an auto-resizing child, so its last pixels fell under the frame. Now the plot is a fixed-size child and the curve and limit lines are drawn in its own draw list from its own rectangle, 2 px inside the frame at top and bottom: a value clamped at either end runs along that edge.
  - Layout (user: parameters all piled above the curve were confusing; curve about 2/3 of the width, other parameters at the right or under it): a two-column table, curve 2 : parameters 1. Left: Set Reference Item and the reference's name, the curve, Last Drop Target and its time. Right: Analysis (Definition, Gain, Compress, Attack, Release), Shape (Scale, Limits, Post Analysis Offset), Options (Update analysis only on slider release, Impose, Lock, Automatically update). The curve's height follows the right column; the window's height follows its content.
  - Syntax and argcheck: same findings as before. Not seen on screen.
  - Earlier the same day: 0.25 and 0.24 layouts (replaced), 0.23 shared look, 0.22 undo fixes.
- Not done: nothing else asked.
- Waiting on:
  - A REAPER look at 0.27: name right of the button; Last Drop Target at the bottom with room above it; with the limits at -150 / 90 no line along the frame; drag the top limit down: its line appears.
  - A REAPER test of the 0.22 undo changes: drag a slider with auto update on and a take as the last drop target, let go, Ctrl+Z once: the envelope must return to its state before the drag, with one undo entry for the whole drag. Same with a track envelope target. Drop on an item with no Volume envelope, Ctrl+Z once: the envelope must disappear.
  - The 0.20 and 0.21 checks (drop creates and applies Volume on the target take only, single- and multiple-take items), still without a REAPER run.
