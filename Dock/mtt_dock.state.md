# mtt_dock — where we left off

updated: 2026-12-02
- Done: repo audit, 2026-12-01: the look comes from Lib/mtt_ui.lua (the shared MTT style, docked: REAPER theme colours, font 13), with this strip's window padding 6 x 5 as an override; its own copy of palette, theme colours and fonts is gone. Nothing on screen is meant to change (the shared docked colours add only table row colours, and the dock has no tables). Not in index.xml: if it is published, its package must also list Lib/mtt_ui.lua as a source. Syntax and argcheck clean.
- Not done: nothing asked for is missing.
- Confirmed by the user on 2026-12-02: "si son uguale pare (look unchanged after the move to Lib/mtt_ui.lua)".
- Waiting on: a REAPER look at the dock after the move to Lib/mtt_ui.lua (identical to before); the user's test of this round in REAPER (first: "Update recorder" replaces the older recorder; then two projects with a recorder each, switching tabs); the user's check that action 1157 is "Options: Toggle snapping".
