# mtt_Shelf — where we left off

updated: 2026-12-16
- Done: On macOS, FX hover and click now read Command through js_ReaScriptAPI when available, without requiring Shelf to take focus. The ReaImGui fallback is unchanged. Lua syntax and 12 simulated mode checks passed.
- Not done: Native focus behavior has not been tested in REAPER. Local argcheck and smoke checks were unavailable because the local API corpus was missing.
- Waiting on:
  - After the user reported “se clicco tipo su un item e poi entro con mouse nello shelf in hover su un tasto e tengo premuto cmd non entra in modalitá lampeggio”: select an item in the arrange view, hover an FX without clicking Shelf, hold Cmd for the flashing white border, release for the normal border, then Cmd-click for immediate application. Check that no item selection means no flash.
  - After the user reported “Quando provo ad aggiungere un folder apro il browse, quando confermo la cartella il menu si é chiuso e non viene mai aggiunta.”: check in REAPER that confirming Browse keeps the selected path available, Add creates one favorite, and canceling Browse or the form adds nothing. Use an empty folder with a space in its name, reopen the project and click its button in Finder or Explorer; also check Preset placement in a narrow dock and relinking after the folder moves.
  - After the user reported “manca la linea a sinistra e sopratutto la linea sotto il bordo sopra gli add non serve piu. E fate arrivare la linea separatrice degli add fino al bordo destro e sinistro.”: verify the continuous left stroke, unchanged top alignment and matching outer color next to Dock, no inner line above Add, and one separator reaching both edges below Add/Preset even when Preset wraps. Scroll undocked and verify that the separator never paints over the title and that buttons, scrollbar, popups and drag preview still behave as before.
  - The user to compare Cmd-click with manually appending the same FX and running action 40601 on copies of the same mono and stereo items with existing take FX. Check source type, channel count, audible result, original takes and chains, no leftover temporary FX, selection, and a single undo.
  - Earlier visual check: the user reported “si son uguale pare (look unchanged after the move to Lib/mtt_ui.lua)”. The popups next to mtt_dock / FMOD Sync Mini in dark and light themes, Link popup and Finder drops (docked and undocked), opening links, missing-link recovery and saving/loading presets with links still await detailed checks.
  - Action favorites after restarting REAPER and after loading a preset saved before the action-resolution change.
  - Ordinary click and drag/drop of an FX on a multi-take item: only the active take should receive it.
  - No bottom margin in docked mode.
