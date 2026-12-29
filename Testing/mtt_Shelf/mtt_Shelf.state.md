# mtt_Shelf — where we left off

updated: 2026-12-29
- Done:
  - Switched Shelf's window background from a one-time startup `GetThemeColor` bit-shift to live per-frame `menu_ui.theme_bg_rgb()` from `Lib/mtt_ui.lua` (fallback `#282828`), so both the shelf and its popups follow the shared custom background override or REAPER's active theme live.
  - Added a right-click context menu (`##ShelfBgPopup`, empty space only via `PopupFlags_NoOpenOverItems`) in both docked child and main window areas exposing `menu_ui.bg_setting()`.
  - Verified with `tools/check.sh` (syntax ok, no new argcheck findings) and `tools/smoke.py` (5 frames ok).
- Not done: No live REAPER run of the custom background override yet.
- Waiting on:
  - In REAPER, right-click empty space in Shelf (both docked and undocked, verifying right-click on favorite buttons is unaffected), toggle `Custom background`, pick dark and light colors, and confirm live update of Shelf and its popups alongside other docked MTT scripts.
  - After the user reported “se clicco tipo su un item e poi entro con mouse nello shelf in hover su un tasto e tengo premuto cmd non entra in modalitá lampeggio”: select an item in the arrange view, hover an FX without clicking Shelf, hold Cmd for the flashing white border, release for the normal border, then Cmd-click for immediate application. Check that no item selection means no flash.
  - After the user reported “Quando provo ad aggiungere un folder apro il browse, quando confermo la cartella il menu si é chiuso e non viene mai aggiunta.”: check in REAPER that confirming Browse keeps the selected path available, Add creates one favorite, and canceling Browse or the form adds nothing. Use an empty folder with a space in its name, reopen the project and click its button in Finder or Explorer; also check Preset placement in a narrow dock and relinking after the folder moves.
  - After the user reported “manca la linea a sinistra e sopratutto la linea sotto il bordo sopra gli add non serve piu. E fate arrivare la linea separatrice degli add fino al bordo destro e sinistro.”: verify the continuous left stroke, unchanged top alignment and matching outer color next to Dock, no inner line above Add, and one separator reaching both edges below Add/Preset even when Preset wraps. Scroll undocked and verify that the separator never paints over the title and that buttons, scrollbar, popups and drag preview still behave as before.
  - The user to compare Cmd-click with manually appending the same FX and running action 40601 on copies of the same mono and stereo items with existing take FX. Check source type, channel count, audible result, original takes and chains, no leftover temporary FX, selection, and a single undo.
  - Earlier visual check: the user reported “si son uguale pare (look unchanged after the move to Lib/mtt_ui.lua)”. The popups next to mtt_dock / FMOD Sync Mini in dark and light themes, Link popup and Finder drops (docked and undocked), opening links, missing-link recovery and saving/loading presets with links still await detailed checks.
  - Action favorites after restarting REAPER and after loading a preset saved before the action-resolution change.
  - Ordinary click and drag/drop of an FX on a multi-take item: only the active take should receive it.
  - No bottom margin in docked mode.
