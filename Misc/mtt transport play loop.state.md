# mtt transport play loop — where we left off

updated: 2026-11-27
- Done: Integrated selected-item playback into the action and removed the external named-command dependency. Gaps up to and including one second play through without a seek; longer gaps are skipped. The existing time-selection path is unchanged. Seven Lua mock cases and Lua syntax checking passed.
- Not done:
- Waiting on: In-REAPER confirmation that adjacent transients play once, a one-second gap plays through, a longer gap is skipped, and the loop returns to the first item. Playback when the transport is already running still needs confirmation.
