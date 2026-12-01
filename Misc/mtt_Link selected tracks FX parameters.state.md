# mtt_Link selected tracks FX parameters — where we left off

updated: 2026-12-01
- Done: 1.4. A touched parameter is copied only when its track is one of the tracks locked at start (the user's rule, 2026-12-01: "syncare solo i parametri che tocco e solo tra le tracce linkate lockate all'avvio dell'azione"). Before, touching the same FX in the same slot on any other track was copied onto the locked tracks. Syntax and argcheck clean.
- Not done: Pro-Q and ReaSurroundPan still copy the whole band / input channel of the touched parameter, not that parameter alone: waiting for the user to say whether "solo i parametri che tocco" covers this.
- Waiting on:
  - A REAPER test of 1.4: lock two tracks, touch the same FX on a third, unlocked track: the locked tracks must not change.
  - The 1.3 checks: project tabs, track deletion, Pro-Q and ReaSurroundPan during a live drag.
