# mtt_sample_rate_switch_rec — where we left off

updated: 2026-12-01
- Done: 0.3 (repo audit). The switch also sets `PROJECT_SRATE_USE` to 1: the GetSetProjectInfo card says `PROJECT_SRATE` is ignored unless it is set, so a project following the global rate never switched, the 3 s polling ran out and recording did not start. The temporary file now holds "<rate> <use>" again, so restore can put the flag back. The parsing was run in Lua on new, old (rate only), empty and invalid files.
- Not done: when the device does not reach the target rate within 3 s the script still stops silently (no message): not asked.
- Waiting on: the user's test in REAPER on a project set to follow the global rate (Project Settings, "Project sample rate" unticked): recording must start at the target rate.
