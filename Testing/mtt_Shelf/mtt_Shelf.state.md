# mtt_Shelf — where we left off

updated: 2026-12-02
- Done: repo audit, 2026-12-01: the menu look (Fx, Preset, Link, Missing link popups) comes from Lib/mtt_ui.lua docked, with the popup's own background, border and no frame borders as overrides; its own copy of the palette, theme colours and font is gone. The shelf's buttons keep their look. Nothing on screen is meant to change. Not in index.xml: if it is published, its package must also list Lib/mtt_ui.lua as a source. Syntax and argcheck: same findings as before.
- Not done:
  - The top-row redesign (wanted #1) was not touched: "Link" is a fourth text button in the existing row.
- Confirmed by the user on 2026-12-02: "si son uguale pare (look unchanged after the move to Lib/mtt_ui.lua)".
- Waiting on:
  - A REAPER look at the four popups after the move to Lib/mtt_ui.lua: identical to before.
  - User to test in REAPER: the look of the Fx, Preset, Link and Missing link popups next to mtt_dock / FMOD Sync Mini (dark and light theme); Link popup (paste a Google Docs URL, pick a file, pick a folder), dragging one or more files from Finder onto the shelf (docked and undocked), clicking each kind of link, renaming/moving a linked file and clicking it (Missing link: new path, delete, cancel), saving and loading a preset with links.
  - User to test (from 2026-11-24): action buttons running their own action after a REAPER restart and with a preset saved before that change.
  - User to test: dropping an FX on a multi-take item adds it only to the active take (click on a selected multi-take item too, and the drag-drop path).
  - User to test: the first separator sits at the top border (docked mode still has a ~1px Dummy + item-spacing below it); bottom margin is now gone too.
