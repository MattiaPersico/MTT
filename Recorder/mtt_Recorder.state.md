# mtt_Recorder — where we left off

updated: 2026-12-29
- Done:
  - Exposed the shared `Lib/mtt_ui.lua` custom background color override (`ui.bg_setting()`) under `Display` in `draw_settings()`.
  - Verified with `tools/check.sh` (syntax ok, no new argcheck findings) and `tools/smoke.py` (5 frames ok).
- Not done: No live REAPER run of the custom background color override yet.
- Waiting on:
  - The user's REAPER check of the custom background override under Display in settings (toggle on/off, dark and light custom colors, live sync with other docked MTT scripts, waveform background and drag overlay following the chosen color).
  - The user's REAPER check of automatic JSFX update on a project with an older protocol instance (and switching between tabs with different protocols). The user's REAPER check of the new 30 Hz 24 dB/oct low-cut (on by default, toggle off/on in mono and stereo, verifying attenuation below 30 Hz and no pop on toggle). The user's REAPER check of the outline during resize. The user's first test in REAPER (the JSFX was not compiled outside REAPER): capture track creation and hiding, recording with and without the gate, the ring view and Shift+wheel, listening, drag-out with handles, Cmd+drop at the played position (whether ReaImGui still sees Cmd with the mouse over the arrange), switching project tabs.
