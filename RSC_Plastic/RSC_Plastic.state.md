# RSC_Plastic — where we left off

updated: 2026-12-11
- Done:
  - In 1.9, Save (Plastic) saves a private RPP locally without prompting for checkout or checking server history. Lock handling, saves outside a workspace, offline saves, and tracked-file checks are unchanged. Only an explicit Check-In adds and sends the project. Mock Lua checks covered repeated saves with and without the monitor, a file becoming tracked, and an external lock.
  - Check-In from the monitor and the separate action now use the shared MTT theme. Confirmation uses the edited comment (or the configured default if blank) and the project that opened the dialog; closing or cancelling does not submit. Seven mocked dialog cases passed, including switching tabs before confirming, closing the original tab, and changing its path.
  - Updated the README with the local-save workflow and the Check-In window’s ReaImGui dependency. Lua syntax and the dialog library’s API name and literal-argument checks passed. The monitor smoke runner could not start because its local API corpus was unavailable.
- Not done: No implementation work remains for these two requests.
- Waiting on:
  - In REAPER, save a new RPP twice inside a Plastic workspace: no Plastic prompt or server submission on Save. Compare the Check-In window with the monitor; cancel once, then explicitly submit an edited comment and check the first changeset in Plastic.
  - The earlier visual check of the monitor menu (FMOD Sync colours and font, square corners, dot unchanged).
  - A real check-in with `Mix $5` preserved in Plastic, and a Save after stopping the monitor that checks cm again instead of using stale state.
  - The direct checkout test on a fresh, up-to-date session and the full checkout flow for an out-of-date session.
  - The Release Lock test with `--keepchanges` on a directory using `partial undocheckout`.
