# mtt_envelope_stealer — where we left off

updated: 2026-12-01
- Done: version 0.22, undo fixes from the repo audit.
  - A parameter change that rewrites the last drop target (auto update on) no longer opens an undo block per frame. The rewrites are made outside a block and one entry, "Envelope Stealer: update last drop target" (`Undo_OnStateChangeEx`, all state), is recorded when the edit is over: on release of a dragged slider, at once for a click, a typed value or the Impose checkbox. Before, a take target got no entry at all and a track target got one entry per frame of the drag.
  - A drop on an item or track without a Volume envelope opens the undo block before the chunk write that creates the envelope, so one undo removes the envelope too, not only its points. Every exit inside the block closes it.
  - Every `Undo_EndBlock` uses flags -1 (all state) instead of 0, as in the rest of the repository.
  - Syntax (`luac -p`) and argcheck: no new findings; only the known false positives.
- Not done: nothing else asked.
- Waiting on:
  - A REAPER test of 0.22: drag a slider with auto update on and a take as the last drop target, let go, Ctrl+Z once: the envelope must return to its state before the drag, with one undo entry for the whole drag. Same with a track envelope target. Drop on an item with no Volume envelope, Ctrl+Z once: the envelope must disappear.
  - The 0.20 and 0.21 checks (drop creates and applies Volume on the target take only, single- and multiple-take items), still without a REAPER run.
