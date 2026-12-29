# mtt_GDriveSync

## What it is

On-demand one-way sync action for REAPER that pulls tracks from a shared Google Drive folder into a local project subfolder via `rclone`. Shows a ReaImGui progress bar with overall and per-file progress, speed, and ETA. Preserves superseded local files by renaming them with an `_OLD_<timestamp>` suffix while the updated file takes the active filename, and highlights all updated tracks in the UI.

## Ruled out
