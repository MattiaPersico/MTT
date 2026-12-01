---

# mtt_ShufflePlayer.lua — where we left off

updated: 2026-12-01

- Done:
  - Repo audit, 2026-12-01: the window style comes from the shared Lib/mtt_ui.lua (the FMOD Sync look) instead of its own copy of part of it; same colours, plus the ones the copy left out (separator, scrollbar, check mark), square corners everywhere. Not in index.xml: if it is published, its package must also list Lib/mtt_ui.lua as a source. Syntax and argcheck clean.
- Not done:
- Waiting on:
  - Update the REAPER action to point to `ShufflePlayer/mtt_ShufflePlayer.lua`. Collapse and reopen the window to check that the FmodSync styling remains intact and no style-stack error occurs.
  - In REAPER, render two items, press Stop, change the selection, and press Play. Confirm that the original two items play without a new render. Then use Render & Start to replace them with the new selection.
  - Confirm in REAPER that a render timeout leaves the previous batch playable and that closing the script removes the player and its tracked temporary files.
