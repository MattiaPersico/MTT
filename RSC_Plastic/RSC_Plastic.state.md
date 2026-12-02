# RSC_Plastic — where we left off

updated: 2026-12-02
- Done (monitor 1.8, 2026-12-02): check-in failing with "The changed .../Audio Files/NEON 02.M copy 001-glued.wav is not on disk" (reported by the user with the `cm status` output). cm showed that file as "Moved locally ... NEON 02.M copy 001-glued.wav -> ../PM_VO_Loudspeakers/Audio Files/06-261130_1458-02 render 001.wav": it paired the deleted file with a new one in another project's folder, outside the check-in. The missing-file pass took the whole "<from> -> <to>" as one path, so its `cm remove` did nothing. Now it takes the path left of " -> ". The parsing was run in Lua on the user's lines (Moved locally, Removed, Checked-out, Added): each gives the right path.
- Done earlier (monitor 1.7): the menu and tooltip of the monitor use the shared MTT look (Lib/mtt_ui.lua, as FMOD Sync, approved by the user on the Randomiser); ReaImGui is loaded from its builtin path. index.xml ships Lib/mtt_ui.lua with the package.
- Done earlier the same day (1.6):
  - Check-in comment on macOS/Linux: `$`, backtick and `\` are escaped before the comment goes between double quotes in the temporary `.sh`. Before, the shell expanded them ("Mix $5" was committed as "Mix "). Checked by writing the escaped comment into a real `.sh` and running it with `sh`: the text came out unchanged.
  - Check-in with a `%` in the project name no longer stops with "invalid use of '%' in replacement string": the name is escaped before `gsub`. Checked in Lua with "Mix 100%".
  - The monitor clears its published state in `reaper.atexit`, whatever stops it. Before, only the Quit menu cleared it, and `mtt_plastic_save`'s fast path could keep saving on a stale "checked out".
  - `parseMaxChangeset` no longer reassigns its `for` variable (refused by Lua 5.5; REAPER runs 5.4).
- Not done:
  - No one-shot wrapper script for Release Lock (would need a new `index.xml` source entry); only the monitor menu has it.
  - Not changed, reported in the audit: after "Close current project tab" (40860) the checkout and revert flows do not check that the tab really closed; messages are in Italian in `mtt_plastic_save.lua` and in English elsewhere.
- Waiting on:
  - The user's check-in of PM_ENV_EarthHouse with 1.8: it must go through. Not known from the cm docs (not available here): whether `cm remove` on the source of a locally moved file clears the move; if the check-in still fails, the next step is to read the new error.
  - A REAPER look at the 1.7 menu: FMOD Sync colours and font, square corners; the dot as before.
  - The user's test of the 1.6 changes in REAPER: a check-in with the comment `Mix $5` must show `Mix $5` in Plastic; stop the monitor by running its action again, then Save (Plastic) must ask cm again (no fast path).
  - The user's test in REAPER of the direct checkout (fresh session, up-to-date project) and of the out-of-date case (must still go through the full flow).
  - The user's test of Release Lock: `--keepchanges` on a directory path with `partial undocheckout` is taken from the cm docs, not run yet.
