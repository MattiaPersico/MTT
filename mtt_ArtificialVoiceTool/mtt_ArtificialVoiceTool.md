# mtt_ArtificialVoiceTool

## What it is

Offline speech generation and acting conversion in REAPER, running locally. OpenVoice V2 converts the user's performance directly into a saved character voice (for example one designed with Qwen3-TTS) without RVC or training; Generate makes speech with Kokoro 82M or Qwen3-TTS. Since the 2026-12-06 refactor the UI exposes Generate, Voices and Convert: Voices is a library of OpenVoice characters (reference WAVs rendered from selected items, stored under the data folder with a manifest of the exact files written; deleting a voice deletes exactly those files), and Convert uses a saved voice as its character reference. Train (RVC training), the RVC voice library, the Jobs panel and the remote PCs are hidden (the code stays in the script, out of the UI). Placeholder output is marked `[PH]`.

## Ruled out

- 2026-12-06 — Legacy voice kit previews sounded like different people: NOT a missing selected take. The original anchor was rendered, but all 13 style references in the inspected kit were copies of VoiceDesign candidates rather than direct clones of the anchor.
