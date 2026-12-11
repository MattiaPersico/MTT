# mtt_FmodSync — where we left off

updated: 2026-12-11
- Done: Reproduced the missed seam on a read-only copy of the user's HVAC_01 render. Added detection of a short series of unusually large sample changes that starts at the wrap, reverses direction, then decays without a sharp exit. The repair changed only frames 0–11 on this WAV; the maximum adjacent-sample change across the repair fell from 73649 to 5706 PCM24 units. The rest of the file, including metadata, was byte-identical. Two consecutive passes produced the same file. Before/after listening examples place the join at 2.098 s.
- Not done: No listening confirmation of the new repair in RX, REAPER or FMOD. Numerical improvement does not establish that the click is inaudible.
- Waiting on:
  - The user's RX check of the previous detector on HVAC_01 was “quello é un copia e incolla della fine del file sull inizio e c'é un bel cliccone”. Compare the A/B files at the join and check the new detector on a take that was clean before; the discarded crossfade previously introduced clicks on some takes.
  - Visual check in the user's dock with a long FMOD error: resize through the fit boundary, inspect the full tooltip and confirm that the report disappears after 10 seconds without moving the FMOD status or buttons.
  - Earlier in-host checks remain open: dock/undock and full-screen transitions, selection and layout in both views (including the footer and empty selection), Loop and the simplified panel. Earlier feedback on the shared style: “si son uguale pare”.
  - Earlier REAPER/FMOD checks also remain open for renumbering from 00, Rename/Move/Replace/Unlink and strays, adopt/similar and folder suggestions, occupied or source-controlled destinations, linking across projects and late replies, duplicate names, sync errors and timeouts, config recovery, and macOS drag-helper lifecycle.
  - Earlier render/UI checks still include selection and muted items, sorting and filtering, per-take/track/project overrides and edits across selection changes, isolated rendering, tail suggestions, seamless loops, embedded cues, sync after rendering, and generated folders requiring Import Contents.
  - The user's REAPER check of the outline during resize in both Normal and Mini.
