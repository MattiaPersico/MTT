# mtt_WritePositionRelativeAsTakeMarker — where we left off

updated: 2026-12-01
- Done (repo audit): no longer stops with an error on an empty item (no take) or on an item of a top-level track (no folder above it): those items are skipped. The markers are written inside one undo block ("Write position relative to folder item as take marker") and the arrange is redrawn. Syntax and argcheck clean.
- Not done: running it twice still writes a second "TimeOffset" marker (the TODO in the code): not asked.
- Waiting on: a REAPER test with an empty item and an item on a top-level track in the selection: no error, the other items get their marker, one Ctrl+Z removes them all.
