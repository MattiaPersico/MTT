---

# mtt_ShufflePlayer.lua

<!-- state: mtt_ShufflePlayer.state.md · wanted: mtt_ShufflePlayer.wanted.md · format: _NOTE_TEMPLATE.md
     if a note and the code disagree, the code is right and the note is fixed now. -->

## What it is

SFX Preview plays shuffled previews of selected media items at a configurable rate (30–4000 ms). During playback, polyphony can be unlimited (0, the default) or capped at 1–10 voices, including overlapping instances of the same file. At the cap, Oldest (the default) replaces the first-started voice; None drops the trigger without queuing it. Lowering the cap keeps the newest voices. Render & Start renders the current selection and starts playback. When one selected track is an ancestor of every other selected track, only its selected items define render ranges; the audio still follows the project's existing master-mix routing. Stop halts playback without discarding the last completed render; Play reuses it without rendering again, even if the selection has changed. A render timeout leaves the previous batch available until the script closes.

## Ruled out
