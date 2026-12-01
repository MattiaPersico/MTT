# mtt_Link selected tracks FX parameters — where we left off

updated: 2026-12-01
- Done: 1.5 (repo audit, optimisation). The Pro-Q band and ReaSurroundPan channel groups are read from the parameter names once per FX instance (cached by GUID) instead of on every change of a drag. Checked in Lua against 1.4 on mock Pro-Q 3/4, ReaSurroundPan and an unrelated FX: 43 touched parameters, same updates; parameter-name reads for 100 changes of a Pro-Q band: 11 instead of 1100. 1.4 (same day): copies only from the tracks locked at start.
- Not done:
- Kept on purpose (the user, 2026-12-01): Pro-Q and ReaSurroundPan copy the whole band / input channel of the touched parameter (X mirrored for ReaSurroundPan), because their pad moves several parameters at once.
- Waiting on:
  - A REAPER check of 1.5: drag a Pro-Q band point on one locked track: the same band follows on the others, as in 1.4.
  - A REAPER test of 1.4: lock two tracks, touch the same FX on a third, unlocked track: the locked tracks must not change.
  - The 1.3 checks: project tabs, track deletion, Pro-Q and ReaSurroundPan during a live drag.
