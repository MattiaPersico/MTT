# mtt item properties randomiser — where we left off

updated: 2026-12-01
- Done: 0.3, from the repo audit.
  - Look: the shared MTT style (Lib/mtt_ui.lua, as FMOD Sync) replaces Comic Sans, the grey palette and the rounded corners (the user's decision of 2026-12-01: everything aligned to FMOD Sync). The script finds mtt_ui.lua beside itself (ReaPack) or in Lib/ above it (repository); without it, a message says to reinstall.
  - Undo: one entry, "Randomise item properties", when a slider is let go. Before, the edits had no undo entry of their own.
  - Syntax and argcheck clean; no global other than the script's own functions.
- Not done: No batched or direct-setter Rate path; native equivalence for grouped or locked items was not established. The native action count is unchanged. Not in index.xml: if it is published, its package must also list Lib/mtt_ui.lua as a source.
- Waiting on:
  - A REAPER look at 0.3: same window size, FMOD Sync colours and font, square corners; drag Volume, let go, Ctrl+Z once: all volumes go back.
  - REAPER smoke test with grouped, locked and multi-take items, and the ReaImGui loader on the target installation.
