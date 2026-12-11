# mtt_ShufflePlayer — where we left off

updated: 2026-12-10
- Done:
  - Added live polyphony (0 = unlimited, 1–10 = voice cap) and Oldest/None voice stealing. Playback instances share source samples and reuse released voice slots. The generated JSFX compiled in ysfx and passed playback checks for mixed-rate stealing, dropped triggers, 45 overlapping instances of one file, live limit changes, and stereo passthrough.
- Not done:
- Waiting on:
  - In REAPER, verify live polyphony and voice stealing on overlapping mixed-rate renders and repeated triggers of one file.
  - In REAPER, verify four renders from four selected items on V2_Fire and sixteen on descendants. Confirm routed child audio is present within parent ranges, all twenty items stay selected, and render settings and time selection are restored. Confirm the normal target list on one track and on branches with no selected common ancestor.
  - Update the REAPER action to point to `ShufflePlayer/mtt_ShufflePlayer.lua`. Collapse and reopen the window to check that the FmodSync styling remains intact and no style-stack error occurs.
  - In REAPER, render two items, press Stop, change the selection, and press Play. Confirm that the original two items play without a new render. Then use Render & Start to replace them with the new selection.
  - Confirm in REAPER that a render timeout leaves the previous batch playable and that closing the script removes the player and its tracked temporary files.
