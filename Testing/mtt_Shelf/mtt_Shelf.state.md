# mtt_Shelf — where we left off

updated: 2026-12-11
- Done: Inset the left 1 px outline by one pixel and kept the other edges at the window bounds. Hid the upper Add separator without removing its layout spacing and drew a single full-width separator below Add/Preset, with a content-clip check before widening its draw clip. The saved Lua passed syntax and a simulated geometry check.
- Not done: Live REAPER rendering was not tested. The local argument checker and UI smoke runner could not run because their documentation corpus was unavailable; the editor API verifier checked the saved script.
- Waiting on:
  - After the user reported “manca la linea a sinistra e sopratutto la linea sotto il bordo sopra gli add non serve piu. E fate arrivare la linea separatrice degli add fino al bordo destro e sinistro.”: verify the continuous left stroke, unchanged top alignment and matching outer color next to Dock, no inner line above Add, and one separator reaching both edges below Add/Preset even when Preset wraps. Scroll undocked and verify that the separator never paints over the title and that buttons, scrollbar, popups and drag preview still behave as before.
  - The user to add an empty folder with a space in its name, reopen the project and click its button in Finder or Explorer; also check Preset placement in a narrow dock and relinking after the folder moves.
  - The user to compare Cmd-click with manually appending the same FX and running action 40601 on copies of the same mono and stereo items with existing take FX. Check source type, channel count, audible result, original takes and chains, no leftover temporary FX, selection, and a single undo.
  - Earlier visual check: the user reported “si son uguale pare (look unchanged after the move to Lib/mtt_ui.lua)”. The popups next to mtt_dock / FMOD Sync Mini in dark and light themes, Link popup and Finder drops (docked and undocked), opening links, missing-link recovery and saving/loading presets with links still await detailed checks.
  - Action favorites after restarting REAPER and after loading a preset saved before the action-resolution change.
  - Ordinary click and drag/drop of an FX on a multi-take item: only the active take should receive it.
  - No bottom margin in docked mode.
