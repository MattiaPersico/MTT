# mtt_Recorder

## What it is
A circular recorder of a microphone, shown as a waveform strip for a long horizontal docker, so that whatever came in lately can always be taken. In every project the script creates and looks after a capture track (hidden unless the user shows it, armed with input monitoring, record mode "none", master send off) carrying mtt_Recorder.jsfx, which keeps the last minutes of the chosen input in memory, with a soft gate (threshold, pre-roll, hold) or without one; each project tab keeps its own recording and only the active one records. The strip is the ring itself: a head runs from left to right overwriting the oldest sound and starts again at the left, and Shift+wheel turns the ring so any moment can be brought to the middle. A selection (snapping to the sounds found in the recording) is dragged out onto the arrange as a new item whose file has handles on both sides; released with Cmd it lands where it was played in the project. Holding the right button listens. A gear in the bottom right corner opens the settings. Requires ReaImGui and SWS.

## Ruled out
