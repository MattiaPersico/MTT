# mtt_MirrorItemEdits — where we left off

updated: 2026-12-01
- Done (repo audit): each new piece starts in the source where the previous one ended taking the playrate into account (`length * D_PLAYRATE`): with a playrate other than 1 the pieces used to overlap or skip audio. The undo block is closed with `Undo_EndBlock2` to match `Undo_BeginBlock2`, and the arrange is redrawn. Syntax and argcheck clean.
- Not done:
- Waiting on: a REAPER test with the source item at playrate 2: the pieces must play the source in a row, with no repeat and no gap.
