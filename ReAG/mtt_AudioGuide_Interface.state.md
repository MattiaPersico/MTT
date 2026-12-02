# mtt_Audioguide_Interface — where we left off

updated: 2026-12-02
- Done: 0.30. Quick Match removed (the user, after trying 0.29: "il quick match fa cagare, rimuoviamo la feature"): its button, its handler (corpus from a track named "Corpus" or from the selection) and its tooltip. Build Corpus and Match Target (every selected item, one after the other) stay as in 0.29.
- Done: 0.29 (merged into claude/project-thread-hze0v8 as 88bdeb1, PR #1), the user's picks 1, 2, 3, 7, 10 and 11 of the usability proposal:
  - Parameters and search passes remembered in the ExtState (section MTT_AudioGuide_Interface, key params); "Reset Parameters" in Preferences.
  - Segmentation and concatenation as background jobs (magf.startJob, /tmp/reag_jobs): log, exit code, Cancel, a status line, the last 15 lines of AudioGuide's output on failure ("Show log").
  - Corpus cache: <file>.txt kept, <file>.reag records parameters and the file's mtime and size; each file segmented once.
  - Match Target on every selected item; each import is one undo point.
  - A target item that plays part of its source (or a non wav/aiff file, or a playrate other than 1) is written by an audio accessor to /tmp/reag_targets and AudioGuide matches only that part (AudioGuide segments the whole file even with tsf start/end).
  - At most one segmentation per CPU core at a time.
  - index.xml ships mtt_audioguide_tooltips.lua.
- Not done:
  - Proposals 4, 5, 6, 8, 9 (corpus kept in the project, presets, simple/advanced mode, new take per run, import AudioGuide's tracks): not asked.
  - From the audit, not asked: `magf.normalizeMediaItem` (no caller) skips every other selected item; `updatePythonPath` writes into `mtt_audioguide_paths.lua`, which a ReaPack update can overwrite.
- Waiting on:
  - The user's test in REAPER of the rest of 0.29/0.30: Match Target on several items, Cancel, an error showing AudioGuide's output, a trimmed target lining up with its item, parameters kept after a restart. Only Quick Match has had a verdict so far.
