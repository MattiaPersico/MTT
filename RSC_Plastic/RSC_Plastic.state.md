# RSC_Plastic — where we left off

updated: 2026-12-28
- Done:
  - In 1.10, `LIB.run` detects timeouts when `timeout_ms > 0` and the `.done` marker is absent after `ExecProcess`, returning `-1, '...timeout', true`. `LIB.fileInfo`, `LIB.serverHead`, and `LIB.checkout` accept an optional `timeout_ms` (default remains unlimited for existing callers), and `LIB.serverHead` returns `nil, out, timed_out` on non-zero exit.
  - `mtt_plastic_save.lua` caps synchronous `fileInfo`, `serverHead`, and `checkout` calls at `SAVE_CM_TIMEOUT_MS = 5000`, skips `cm` on Save when the monitor already published `unknown` with `fileinfo failed` for the same project path, and prompts to save locally without checkout when `serverHead` fails instead of treating the project as up to date.
  - Bumped `mtt_plastic_monitor.lua` to `1.10`.
- Not done: `doCheckoutInteractive`, `doCheckinFlow`, `doReleaseLockFlow`, and `doRevertFlow` still call `LIB.run` without a timeout (only the Save path was changed).
- Waiting on:
  - In REAPER with the Plastic server offline, press Cmd+S (Save (Plastic)) both with the monitor running (must save immediately without freezing) and with the monitor stopped (must cap the wait at 5s per `cm` call and warn if `fileinfo` succeeds but `history` fails).
  - In REAPER, save a new RPP twice inside a Plastic workspace: no Plastic prompt or server submission on Save. Compare the Check-In window with the monitor; cancel once, then explicitly submit an edited comment and check the first changeset in Plastic.
  - The earlier visual check of the monitor menu (FMOD Sync colours and font, square corners, dot unchanged).
  - A real check-in with `Mix $5` preserved in Plastic, and a Save after stopping the monitor that checks cm again instead of using stale state.
  - The direct checkout test on a fresh, up-to-date session and the full checkout flow for an out-of-date session.
  - The Release Lock test with `--keepchanges` on a directory using `partial undocheckout`.
