# mtt_GDriveSync — where we left off

updated: 2026-12-28
- Done: Created `Testing/mtt_GDriveSync/mtt_GDriveSync.lua` using `Lib/mtt_ui.lua` and `rclone` (non-blocking `ExecProcess -2` runner + JSON log tailing + atomic `--backup-dir` / `_OLD_<timestamp>` versioning + dry-run preview + per-project ExtState). Installed `rclone` via Homebrew. Verified with `tools/check.sh`, `tools/smoke.py`, pure-Lua tests, and local `rclone` e2e test. User confirmed in REAPER: "lo script di GDrive funziona correttamente".
- Not done:
- Waiting on:
