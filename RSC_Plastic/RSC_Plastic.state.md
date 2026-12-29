# RSC_Plastic — where we left off

updated: 2026-12-29
- Done:
  - Bumped `mtt_plastic_monitor.lua` to 1.11 to ship the updated `Lib/mtt_ui.lua` (version 2, shared custom docked background override). No functional changes to this floating-only script.
  - Verified with `tools/check.sh` (syntax ok) and `tools/smoke.py` (1 frame ok).
- Not done: `doCheckoutInteractive`, `doCheckinFlow`, `doReleaseLockFlow`, and `doRevertFlow` still call `LIB.run` without a timeout (only the Save path was changed in 1.10).
- Waiting on:
  - In REAPER with the Plastic server offline, press Cmd+S (Save (Plastic)) both with the monitor running (must save immediately without freezing) and with the monitor stopped (must cap the wait at 5s per `cm` call and warn if `fileinfo` succeeds but `history` fails).
  - In REAPER, save a new RPP twice inside a Plastic workspace: no Plastic prompt or server submission on Save. Compare the Check-In window with the monitor; cancel once, then explicitly submit an edited comment and check the first changeset in Plastic.
  - The earlier visual check of the monitor menu (FMOD Sync colours and font, square corners, dot unchanged).
  - A real check-in with `Mix $5` preserved in Plastic, and a Save after stopping the monitor that checks cm again instead of using stale state.
  - The direct checkout test on a fresh, up-to-date session and the full checkout flow for an out-of-date session.
  - The Release Lock test with `--keepchanges` on a directory using `partial undocheckout`.
