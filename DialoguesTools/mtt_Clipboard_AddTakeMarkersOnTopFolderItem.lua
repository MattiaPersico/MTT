local major_version = 1
local minor_version = 0

-- mtt_Clipboard_AddTakeMarkersOnTopFolderItem.lua
--
-- Writes the clipboard text as take markers on every overlapping item of the
-- topmost folder track: the text at the start of the range, END_MARKER at its end.
-- Select an item inside a folder (any depth), or an item on the folder track.
-- Range: the time selection when there is one, otherwise the selected item's bounds.

local END_MARKER = "B"
local TITLE = "mtt_Clipboard"
local SAME_POS_S = 0.001 -- markers closer than this count as the same position

local function msg(text)
  reaper.ShowMessageBox(text, TITLE, 0)
end

-- Marker positions in take source time, with the range clamped to the item.
local function marker_positions(pos, len, startoffs, playrate, r0, r1)
  local a, b = math.max(r0, pos), math.min(r1, pos + len)
  if b <= a then return nil end
  return startoffs + (a - pos) * playrate, startoffs + (b - pos) * playrate
end

-- ============================================================================
-- Tracks and items
-- ============================================================================
local function is_folder(track)
  return reaper.GetMediaTrackInfo_Value(track, "I_FOLDERDEPTH") == 1
end

local function top_ancestor(track)
  local top = track
  while true do
    local parent = reaper.GetParentTrack(top)
    if not parent then return top end
    top = parent
  end
end

local function item_bounds(item)
  local pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
  return pos, pos + reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
end

local function items_in_range(track, r0, r1)
  local out = {}
  for i = 0, reaper.CountTrackMediaItems(track) - 1 do
    local item = reaper.GetTrackMediaItem(track, i)
    local a, b = item_bounds(item)
    if a < r1 and b > r0 then out[#out + 1] = item end
  end
  return out
end

-- ============================================================================
-- Take markers
-- ============================================================================
local function remove_markers_at(take, srcpos, matches)
  for i = reaper.GetNumTakeMarkers(take) - 1, 0, -1 do
    local p, name = reaper.GetTakeMarker(take, i)
    if p >= 0 and math.abs(p - srcpos) < SAME_POS_S and matches(name) then
      reaper.DeleteTakeMarker(take, i)
    end
  end
end

local function write_markers(items, r0, r1, text)
  local written = 0
  for _, item in ipairs(items) do
    local take = reaper.GetActiveTake(item)
    if take then
      local pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
      local len = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
      local offs = reaper.GetMediaItemTakeInfo_Value(take, "D_STARTOFFS")
      local rate = reaper.GetMediaItemTakeInfo_Value(take, "D_PLAYRATE")
      local s0, s1 = marker_positions(pos, len, offs, rate, r0, r1)
      if s0 then
        if written == 0 then reaper.Undo_BeginBlock() end
        -- At a shared boundary, each position only replaces markers of its own kind.
        remove_markers_at(take, s0, function(name) return name ~= END_MARKER end)
        remove_markers_at(take, s1, function(name) return name == END_MARKER end)
        reaper.SetTakeMarker(take, -1, text, s0)
        reaper.SetTakeMarker(take, -1, END_MARKER, s1)
        written = written + 1
      end
    end
  end
  if written > 0 then
    reaper.UpdateArrange()
    reaper.Undo_EndBlock(TITLE .. ": clipboard take markers", -1)
  end
  return written
end

local function main()
  if not reaper.APIExists("CF_GetClipboard") then
    msg("The SWS extension is required to read the clipboard (CF_GetClipboard).")
    return
  end
  local text = reaper.CF_GetClipboard()
  if not text or not text:find("%S") then
    msg("The clipboard contains no text or only whitespace.")
    return
  end

  local item = reaper.GetSelectedMediaItem(0, 0)
  if not item then
    msg("Select an item inside a folder, or the parent item on the folder track.")
    return
  end
  local track = reaper.GetMediaItem_Track(item)
  local top = top_ancestor(track)
  if top == track and not is_folder(track) then
    msg("The item must be on a folder track or on a track inside a folder.")
    return
  end

  local r0, r1 = reaper.GetSet_LoopTimeRange(false, false, 0, 0, false)
  if r1 <= r0 then r0, r1 = item_bounds(item) end
  local i0, i1 = item_bounds(item)
  if not is_folder(track) and (i1 <= r0 or i0 >= r1) then
    msg("The selected item is outside the time selection.")
    return
  end
  local items = items_in_range(top, r0, r1)
  if #items == 0 then
    msg("No item on the top folder track overlaps the range: there is nowhere to write the markers.")
    return
  end
  if write_markers(items, r0, r1, text) == 0 then
    msg("No overlapping item on the top folder track has an active take to mark.")
  end
end

main()
