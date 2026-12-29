# mtt_ArtificialVoiceTool — where we left off

updated: 2026-12-29
- Done:
  - Exposed the shared `Lib/mtt_ui.lua` custom background color override (`ui.bg_setting()`) under `Appearance` in `P.settings()`.
  - Verified with `tools/check.sh` (syntax ok, no new argcheck findings) and `tools/smoke.py` (5 frames ok).
- Not done: No live REAPER run of the custom background color override yet.
- Waiting on:
  - REAPER test of the Appearance custom background override in Settings when the window is docked.
  - REAPER test of Convert with a saved voice after the actor removal: Voices → select/create a voice with references → Convert selected items → output should convert properly now (the user reported the Classic tab working, which shares no code with the actor path).
  - Older outstanding checks (Fase F and before): create a voice, add selected items, Remove a single reference, delete a voice and verify the files on disk; Windows/RTX 5080 install and speed unverified; the user reported legacy Qwen previews were "palesemente tutte voci diverse"; VoxCPM2/Seed-VC kit listening and full training tests unconfirmed; studio PC setup/profile and WireGuard away from home; remote training/resume/export/restart and GPU-busy routing (now hidden); local selection after loading the training text, Qwen clone from the selected item, Whisper extraction, base-model download progress and install buttons.
