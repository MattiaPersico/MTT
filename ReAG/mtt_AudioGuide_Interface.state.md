# mtt_Audioguide_Interface — where we left off

updated: 2026-12-02
- Done: 0.29, the user's picks 1, 2, 3, 7, 10 and 11 of the usability proposal (2026-12-01: "1,2,3,7,10,11 mi interessano molto").
  - 1. Parameters remembered: every parameter (table S) and the search passes are saved in the ExtState (section MTT_AudioGuide_Interface, key params) when a run starts and when the script closes, and read back at start. "Reset Parameters" in Preferences puts back the defaults.
  - 2. Errors and Cancel: segmentation and concatenation run as background jobs (magf.startJob) with their output in a log, their exit code and their pid in /tmp/reag_jobs. A failure stops the run and shows the last 15 lines of AudioGuide's output (also later with "Show log"); a status line says what is running, with Cancel (kills the processes). Before, `cmd && echo done > signal &` left the spinner turning for ever.
  - 3. Corpus cache: the <file>.txt segmentations are no longer deleted (Build Corpus and exit used to delete them); <file>.reag beside them records the parameters and the file's mtime and size, and a file with the same ones is not segmented again. A file played by several items is segmented once.
  - 7. Quick Match: with a track whose name contains "corpus", its items are the corpus and the selected items elsewhere the targets; otherwise the first selected item is the target and the other selected items the corpus. Match Target now matches every selected item, one after the other. Each import is one undo point.
  - 10. Target portion: AudioGuide segments the whole target file even with tsf(start, end) (its 1.8 source reads the whole file's power column), so a target item that plays part of its source, a playrate other than 1 or a format other than wav/aiff is written by an audio accessor to /tmp/reag_targets (24-bit PCM, at most 2 channels, name hashed from source, stamp, offset, length and rate so a second run reuses it), and the result is no longer offset by the take's start offset. Targets can now be any audio format; the corpus stays wav/aiff (AudioGuide reads those files).
  - 11. At most one segmentation per CPU core at a time (sysctl hw.ncpu); before, one process per item, all at once.
  - Removing a search pass also removes its descriptors (they stayed in the matrix and came back with the next added pass).
  - index.xml ships mtt_audioguide_tooltips.lua: the script requires it and the package did not list it.
  - Checked in the cloud: luac -p on the three files; the job runner (exit code, log, cancel), the wav writer and the parameter save/load run in plain Lua 5.4 with stubs. tools/check.sh and tools/smoke.py: see the pull request.
- Not done:
  - The other proposals (4 corpus kept in the project, 5 presets, 6 simple/advanced mode, 8 new take per run, 9 import AudioGuide's tracks instead of the REAPER CLI render): the user wants to understand them first; examples given in the thread on 2026-12-02.
  - From the audit, not asked: `magf.normalizeMediaItem` (no caller) skips every other selected item; `updatePythonPath` writes into `mtt_audioguide_paths.lua`, which a ReaPack update can overwrite.
- Waiting on:
  - The user's test of 0.29 in REAPER: Quick Match both ways, Match Target on several items, Cancel, an error (e.g. a corpus file that AudioGuide cannot read), a target item trimmed inside its file, parameters still there after a restart. Not yet checked: that the take audio accessor's time starts at the item's start (the code reads from GetAudioAccessorStartTime), and that the trimmed result lines up with its target.
  - REAPER looks at 0.24-0.28 (the shared look, the margins, the Target Sound File Parameters header, cancelling "Set Environment Path"): no word from the user yet.
