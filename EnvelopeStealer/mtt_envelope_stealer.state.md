# mtt_envelope_stealer — where we left off

updated: 2026-12-29
- Done:
  - Bumped to 0.28 to ship the updated `Lib/mtt_ui.lua` (version 2, shared custom docked background override). No functional changes to this floating-only script.
  - Verified with `tools/check.sh` (syntax ok) and `tools/smoke.py` (5 frames ok).
- Not done: nothing else asked.
- Waiting on:
  - A REAPER test of the 0.22 undo changes: drag a slider with auto update on and a take as the last drop target, let go, Ctrl+Z once: the envelope must return to its state before the drag, with one undo entry for the whole drag. Same with a track envelope target. Drop on an item with no Volume envelope, Ctrl+Z once: the envelope must disappear.
  - The 0.20 and 0.21 checks (drop creates and applies Volume on the target take only, single- and multiple-take items), still without a REAPER run.
