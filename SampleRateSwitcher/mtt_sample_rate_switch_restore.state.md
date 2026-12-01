# mtt_sample_rate_switch_restore — where we left off

updated: 2026-12-01
- Done: 0.3 (repo audit). Restores `PROJECT_SRATE_USE` as saved by mtt_sample_rate_switch_rec 0.3, then the rate; the audio device is reopened when its rate differs or when the project goes back to the global rate. A file written by 0.2 (rate only) leaves the flag as it is.
- Not done:
- Waiting on: the user's test in REAPER, after a recording started by mtt_sample_rate_switch_rec on a project that follows the global rate: the project must follow the global rate again and the device return to it.
