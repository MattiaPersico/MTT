--[[ 
  APPUNTI
  - ratio limit per gli spass obj
  - finestra di gestione avanzata del corpus
  - preset tramite option-files
  - un giorno ripristinare la debug mode capendo perchè non funziona piu
  - aggiungere tooltip a transpose in global csf
]]

-- Script Name and Version
local major_version = 0
local minor_version = 29

local name = 'AudioGuide Interface ' .. tostring(major_version) .. '.' .. tostring(minor_version)
-- Reaper ImGui Stuff

local MAIN_WINDOW_WIDTH = 650
local MAIN_WINDOW_HEIGHT = 368--930
local MAIN_WINDOW_MAX_HEIGHT = 800

local MINI_MAIN_WINDOW_WIDTH = 520
local MINI_MAIN_WINDOW_HEIGHT = 96
local MINIMIZED = false

local CURRENT_WINDOW_WIDTH = MAIN_WINDOW_WIDTH
local CURRENT_WINDOW_HEIGHT = MAIN_WINDOW_HEIGHT

local PREF_WINDOW_WIDTH = 200
local PREF_WINDOW_HEIGHT = 250

local SPASS_WINDOW_HEIGHT = 140

if not reaper.APIExists('ImGui_GetBuiltinPath') then
  reaper.MB('ReaImGui is required (ReaPack: ReaTeam Extensions).', name, 0)
  return
end
-- The reaper.ImGui_* calls of this script follow the 0.9 API (PushFont without
-- a size): ReaImGui's own copy of the shim keeps them so.
dofile(reaper.ImGui_GetBuiltinPath() .. '/imgui.lua')('0.9')
local ctx = reaper.ImGui_CreateContext(name)

-- The shared MTT look (Lib/mtt_ui.lua, as FMOD Sync): colours, square corners,
-- paddings. Its module form is the 0.10 API, beside the shim above.
package.path = reaper.ImGui_GetBuiltinPath() .. '/?.lua;' .. package.path
local ImGui = require 'imgui' '0.10'
local ui_script_path = debug.getinfo(1, 'S').source:match[[^@?(.*[\/])[^\/]-$]]
local function load_ui()
  local dir = ui_script_path
  for _ = 0, 3 do -- beside the script (ReaPack), else Lib/ above it (repository)
    for _, p in ipairs({ dir .. 'mtt_ui.lua', dir .. 'Lib/mtt_ui.lua' }) do
      if reaper.file_exists(p) then return dofile(p) end
    end
    dir = dir .. '../'
  end
end
local UI = load_ui()
if not UI then
  reaper.MB('mtt_ui.lua is missing: reinstall AudioGuide Interface from ReaPack.', name, 0)
  return
end
-- ImGui's default spacing: this window's layout (sizes, offsets) was
-- computed with it; the shared paddings pushed it against the edges.
local ui = UI.new(ImGui, ctx, {
  vars = { [ImGui.StyleVar_WindowPadding] = { 8, 8 }, [ImGui.StyleVar_ItemSpacing] = { 8, 4 },
  [ImGui.StyleVar_FramePadding] = { 4, 3 } } })

-- Fonts of this window (0.9 API: the size belongs to the font): the body and
-- the section headers at the FMOD Sync size, and a size-2 font
-- for the thin spacer lines between sections.
local font_body = reaper.ImGui_CreateFont('sans-serif', 15)
local font_header = reaper.ImGui_CreateFont('sans-serif', 15)
local font_spacer = reaper.ImGui_CreateFont('sans-serif', 2)

reaper.ImGui_Attach(ctx, font_body)
reaper.ImGui_Attach(ctx, font_header)
reaper.ImGui_Attach(ctx, font_spacer)


mtt_audioguide_paths = ''
if reaper.file_exists(reaper.GetResourcePath()..'/Scripts/MTT/ReAG/mtt_audioguide_paths.lua') then
  retval, mtt_audioguide_paths = require(reaper.GetResourcePath()..'/Scripts/MTT/ReAG/mtt_audioguide_paths')
else
  retval, mtt_audioguide_paths = require(reaper.GetResourcePath()..'/Scripts/MTT_Scripts/ReAG/mtt_audioguide_paths')
end
mtt_audioguide_paths = string.sub(string.sub(mtt_audioguide_paths, 4), 1, -5)


local mgf = {}
if reaper.file_exists(reaper.GetResourcePath().."/Scripts/MTT/ReAG/mtt_global_functions.lua") then
  mgf = require(reaper.GetResourcePath().."/Scripts/MTT/ReAG/mtt_global_functions")
else
  mgf = require(reaper.GetResourcePath().."/Scripts/MTT_Scripts/ReAG/mtt_global_functions")
end


local magf = {}
if reaper.file_exists(reaper.GetResourcePath().."/Scripts/MTT/ReAG/mtt_audioguide_functions.lua") then
  magf = require(reaper.GetResourcePath().."/Scripts/MTT/ReAG/mtt_audioguide_functions")
else
  magf = require(reaper.GetResourcePath().."/Scripts/MTT_Scripts/ReAG/mtt_audioguide_functions")
end


local magtooltips = {}
if reaper.file_exists(reaper.GetResourcePath().."/Scripts/MTT/ReAG/mtt_audioguide_tooltips.lua") then
  magtooltips = require(reaper.GetResourcePath().."/Scripts/MTT/ReAG/mtt_audioguide_tooltips")
else
  magtooltips = require(reaper.GetResourcePath().."/Scripts/MTT_Scripts/ReAG/mtt_audioguide_tooltips")
end

-- The parameters (S) are saved between sessions: see save_params().
local S = {}

REAPER_CLI_PATH = reaper.GetExePath() .. '/REAPER.app/Contents/MacOS/REAPER'
CONCATENATION_IN_PROGRESS = false
SEGMENTATION_IN_PROGRESS = false

-- Segmentation Arguments
S.seg_threshold = -45
S.seg_offset_rise = 1.1
S.seg_multirise = true


-- tsf Patameters
S.tsf_threshold = -27
S.tsf_offset_rise = 1.1
S.tsf_min_seg_len = 0.050
S.tsf_max_seg_len = 3.0


-- Corpus Global Attributes
S.cga_limit_dur = 0
S.cga_onset_len = 2
S.cga_offset_len = 2
S.cga_allow_repetition = true
S.cga_restrict_repetition = 0.5
S.cga_restrict_overlaps = 3
S.cga_clip_duration_to_target = false

S.cga_trans_method = 0
S.cga_trans_random_min = -3
S.cga_trans_random_max = 3

-- Opzioni Generali Concatenazione
S.outputevent_align_peaks = false

-- Spass Options
local number_of_spass_objects = 2

-- Super Imposition Options
S.si_min_segment = 1
S.si_min_segment_enabled = false
S.si_max_segment = 3
S.si_max_segment_enabled = false
S.si_min_frame = 1
S.si_min_frame_enabled = false
S.si_max_frame = 1
S.si_max_frame_enabled = false
S.si_min_overlap = 1
S.si_min_overlap_enabled = false
S.si_max_overlap = 3
S.si_max_overlap_enabled = false

-- Items che compongono il CORPUS

local CORPUS_ITEMS = {}
local CORPUS_AFs = {}
local is_corpus_ready = false
local number_of_segments = 0


-- Init Spass Array and Descriptor Matrix
search_mode_list = search_mode_list or {}
search_mode_list_percentage = search_mode_list_percentage or {}
--
descriptors_matrix = descriptors_matrix or {}


for i = 0, number_of_spass_objects do
  descriptors_matrix[i] = descriptors_matrix[i] or {}     
end

-- 'effDur-seg\0power\0power-delta\0centroid\0centroid-delta\0mfccs\0mfccs-delta\0kurtosis\0kurtosis-delta\0'

search_mode_list[1] = 1
search_mode_list_percentage[1] = 30
descriptors_matrix[1][1] = 0
descriptors_matrix[1][2] = 1

search_mode_list[2] = 0
descriptors_matrix[2][1] = 5


-- Preferences Checks
local is_AudioGuide_folder_set = false
local is_python3_set = false

local preferencesWindowState = false

local debug_mode = false

---------------------------------------------------------------------------------------------------------------------------------------
function Spinner(radius, thickness, color)
  local center = {reaper.ImGui_GetCursorScreenPos(ctx)}
  center[1] = center[1] + radius
  center[2] = center[2] + radius
  local draw_list = reaper.ImGui_GetWindowDrawList(ctx)
  local num_segments = 3
  local start = os.clock() * 8 % num_segments
  for i = 0, num_segments do
      local a = (i + start) / num_segments * math.pi * 2
      local b = (i + 1 + start) / num_segments * math.pi * 2
      local xa = center[1] + math.cos(a) * radius
      local ya = center[2] + math.sin(a) * radius
      local xb = center[1] + math.cos(b) * radius
      local yb = center[2] + math.sin(b) * radius
      local col = reaper.ImGui_ColorConvertDouble4ToU32(color[1], color[2], color[3], color[4])
      reaper.ImGui_DrawList_AddLine(draw_list, xa, ya, xb, yb, col, thickness)
  end
end


function drawSpinner(x,y)
  reaper.ImGui_SetCursorPosX(ctx, x) -- Posizione X della rotella
  reaper.ImGui_SetCursorPosY(ctx, y) -- Posizione Y della rotella
  Spinner(8, 2, {1.0, 1.0, 1.0, 1.0}) -- Chiamata a Spinner
end


---------------------------------------------------------------------------------------------------------------------------------------
-- PARAMETERS THAT SURVIVE A RESTART
-- Every value of S and the search passes are saved in REAPER's ExtState when a
-- run starts and when the script closes, and read back at start.

local EXT_SECTION = 'MTT_AudioGuide_Interface'
local DEFAULTS = {}
local DEFAULT_SPASS

local function copy_spass()
  local sp = { modes = {}, perc = {}, desc = {} }
  for i = 1, #search_mode_list do
    sp.modes[i] = search_mode_list[i]
    sp.perc[i] = search_mode_list_percentage[i] or 50
    sp.desc[i] = {}
    for j, d in ipairs(descriptors_matrix[i] or {}) do sp.desc[i][j] = d end
    if #sp.desc[i] == 0 then sp.desc[i][1] = 0 end
  end
  return sp
end

-- In place: the three tables are globals that the search pass window edits.
local function apply_spass(sp)
  for k in pairs(search_mode_list) do search_mode_list[k] = nil end
  for k in pairs(search_mode_list_percentage) do search_mode_list_percentage[k] = nil end
  for k in pairs(descriptors_matrix) do descriptors_matrix[k] = nil end
  descriptors_matrix[0] = {}
  for i = 1, #sp.modes do
    search_mode_list[i] = sp.modes[i]
    search_mode_list_percentage[i] = sp.perc[i]
    descriptors_matrix[i] = {}
    for j, d in ipairs(sp.desc[i]) do descriptors_matrix[i][j] = d end
  end
end

local function save_params()
  local parts = {}
  for k, v in pairs(S) do parts[#parts + 1] = k .. '=' .. tostring(v) end
  table.sort(parts)
  local sp = copy_spass()
  local rows = {}
  for i, row in ipairs(sp.desc) do rows[i] = table.concat(row, '/') end
  parts[#parts + 1] = 'spass_modes=' .. table.concat(sp.modes, ',')
  parts[#parts + 1] = 'spass_perc=' .. table.concat(sp.perc, ',')
  parts[#parts + 1] = 'spass_desc=' .. table.concat(rows, ',')
  reaper.SetExtState(EXT_SECTION, 'params', table.concat(parts, ';'), true)
end

local function split(s, sep)
  local t = {}
  for x in (s or ''):gmatch('[^' .. sep .. ']+') do t[#t + 1] = x end
  return t
end

local function load_params()
  local str = reaper.GetExtState(EXT_SECTION, 'params')
  if str == '' then return end
  local kv = {}
  for k, v in str:gmatch('([%w_]+)=([^;]*)') do kv[k] = v end
  for k, def in pairs(DEFAULTS) do
    local v = kv[k]
    if v ~= nil then
      if type(def) == 'boolean' then
        S[k] = (v == 'true')
      else
        S[k] = tonumber(v) or def -- "-45" reads back as an integer, "0.5" as a float
      end
    end
  end
  local modes, perc, desc = split(kv.spass_modes, ','), split(kv.spass_perc, ','), split(kv.spass_desc, ',')
  if #modes > 0 and #modes == #desc then
    local sp = { modes = {}, perc = {}, desc = {} }
    for i = 1, #modes do
      sp.modes[i] = math.floor(tonumber(modes[i]) or 0)
      sp.perc[i] = math.floor(tonumber(perc[i]) or 50)
      sp.desc[i] = {}
      for _, d in ipairs(split(desc[i], '/')) do sp.desc[i][#sp.desc[i] + 1] = math.floor(tonumber(d) or 0) end
      if #sp.desc[i] == 0 then sp.desc[i][1] = 0 end
    end
    apply_spass(sp)
  end
end

function resetParams()
  for k, v in pairs(DEFAULTS) do S[k] = v end
  apply_spass(DEFAULT_SPASS)
  save_params()
end

for k, v in pairs(S) do DEFAULTS[k] = v end
DEFAULT_SPASS = copy_spass()
load_params()


---------------------------------------------------------------------------------------------------------------------------------------
-- RUNS
-- Corpus segmentation and matching run as background jobs (magf.startJob),
-- advanced once per frame by tickRun(): at most one segmentation per CPU core
-- at a time, the targets one after the other (they share AudioGuide's option
-- file). A failed step stops the run and shows AudioGuide's own output.

local MAX_PARALLEL = math.max(1, magf.cpuCount())
local RUN = nil              -- the run in progress, see startRun()
local status_text = 'Ready.'
local last_error = nil       -- { title, log } of the last failed step, for "Show log"

local function is_audio_item(item)
  if not reaper.ValidatePtr2(0, item, 'MediaItem*') then return false end
  local take = reaper.GetActiveTake(item)
  return take ~= nil and not reaper.TakeIsMIDI(take)
end

-- AudioGuide reads the corpus files themselves: wav or aiff only.
local function is_wav_or_aiff(item)
  local take = reaper.GetActiveTake(item)
  local ext = mgf.getFileExtension(reaper.GetMediaSourceFileName(reaper.GetMediaItemTake_Source(take))):lower()
  return ext == '.wav' or ext == '.aif' or ext == '.aiff'
end

local function selected_items()
  local items = {}
  for i = 0, reaper.CountSelectedMediaItems(0) - 1 do items[#items + 1] = reaper.GetSelectedMediaItem(0, i) end
  return items
end

local function check_corpus_items(items)
  for _, item in ipairs(items) do
    if not is_audio_item(item) or not is_wav_or_aiff(item) then
      reaper.ShowMessageBox('Corpus items must play wav or aiff files.', 'AudioGuide', 0)
      return false
    end
  end
  return true
end

local function check_targets(items)
  for _, item in ipairs(items) do
    if not is_audio_item(item) then
      reaper.ShowMessageBox('Targets must be audio items.', 'AudioGuide', 0)
      return false
    end
  end
  return true
end

local function set_busy(segmenting, matching)
  SEGMENTATION_IN_PROGRESS = segmenting
  CONCATENATION_IN_PROGRESS = matching
end

function cancelRun(silent)
  if not RUN then return end
  for _, r in ipairs(RUN.running) do magf.cancelJob(r.job) end
  if RUN.job then magf.cancelJob(RUN.job) end
  if RUN.stage == 'segment' then
    is_corpus_ready = false
    number_of_segments = 0
  end
  RUN = nil
  set_busy(false, false)
  if not silent then status_text = 'Cancelled.' end
end

local function fail_run(title, log)
  cancelRun(true)
  last_error = { title = title, log = log or '' }
  status_text = title
  local text = title
  if log and log ~= '' then text = text .. '\n\nAudioGuide output (last lines):\n' .. log end
  reaper.ShowMessageBox(text, 'AudioGuide', 0)
end

-- corpus_items: segment these first (nil = keep the current corpus).
-- targets: items to match, one after the other.
local function start_run(corpus_items, targets)
  save_params()
  last_error = nil
  RUN = { targets = targets, target_idx = 0, queue = {}, running = {}, job = nil, stage = 'match' }

  if corpus_items then
    CORPUS_ITEMS = corpus_items
    is_corpus_ready = false
    number_of_segments = 0
    -- each file once, even when several items play it
    local seen = {}
    CORPUS_AFs = {}
    for _, item in ipairs(corpus_items) do
      local f = reaper.GetMediaSourceFileName(reaper.GetMediaItemTake_Source(reaper.GetActiveTake(item)))
      if not seen[f] then
        seen[f] = true
        CORPUS_AFs[#CORPUS_AFs + 1] = f
      end
    end
    RUN.seg = { S.seg_threshold, S.seg_offset_rise, S.seg_multirise }
    local stamps = magf.fileStamps(CORPUS_AFs)
    for i, f in ipairs(CORPUS_AFs) do
      local key = magf.segmentationKey(RUN.seg[1], RUN.seg[2], RUN.seg[3], stamps[i])
      if not magf.isSegmentationCached(f, key) then
        RUN.queue[#RUN.queue + 1] = { file = f, key = key }
      end
    end
    RUN.seg_total = #RUN.queue
    RUN.seg_done = 0
    RUN.stage = 'segment'
    set_busy(true, false)
  end
end

local function finish_segmentation()
  set_busy(false, false)
  number_of_segments = 0
  for _, f in ipairs(CORPUS_AFs) do
    number_of_segments = number_of_segments + mgf.countTextFileLines(f .. '.txt')
  end
  is_corpus_ready = number_of_segments > 0
  if not is_corpus_ready then
    fail_run('No segments found in the corpus: try a lower seg_threshold (Segmentation Arguments).')
    return
  end
  status_text = ('Corpus ready: %d segments.'):format(number_of_segments)
  RUN.stage = 'match'
end

local function start_next_match()
  RUN.target_idx = RUN.target_idx + 1
  local n = #RUN.targets
  local item = RUN.targets[RUN.target_idx]
  if not item then
    if n > 0 then status_text = ('Done: %d target%s matched.'):format(n, n > 1 and 's' or '') end
    RUN = nil
    set_busy(false, false)
    return
  end
  if not is_audio_item(item) then
    fail_run(('Target %d/%d is no longer an audio item.'):format(RUN.target_idx, n))
    return
  end
  for _, c in ipairs(CORPUS_ITEMS) do
    if not reaper.ValidatePtr2(0, c, 'MediaItem*') then
      is_corpus_ready = false
      number_of_segments = 0
      fail_run('A corpus item was deleted: build the corpus again.')
      return
    end
  end

  local take = reaper.GetActiveTake(item)
  local target_filename = reaper.GetMediaSourceFileName(reaper.GetMediaItemTake_Source(take))
  local audio, trimmed = magf.prepareTargetFile(item)
  local rpp_path, command = magf.concatenation(item, CORPUS_ITEMS, target_filename,
    S.tsf_threshold, S.tsf_offset_rise, S.tsf_min_seg_len, S.tsf_max_seg_len,
    S.outputevent_align_peaks,
    S.cga_limit_dur, S.cga_onset_len, S.cga_offset_len, S.cga_allow_repetition,
    S.cga_restrict_repetition, S.cga_restrict_overlaps, S.cga_clip_duration_to_target,
    S.cga_trans_method, S.cga_trans_random_min, S.cga_trans_random_max,
    search_mode_list, search_mode_list_percentage, descriptors_matrix,
    S.si_min_segment, S.si_min_segment_enabled, S.si_max_segment, S.si_max_segment_enabled,
    S.si_min_frame, S.si_min_frame_enabled, S.si_max_frame, S.si_max_frame_enabled,
    S.si_min_overlap, S.si_min_overlap_enabled, S.si_max_overlap, S.si_max_overlap_enabled,
    debug_mode, audio)
  if not command then -- debug mode: the command was shown, not run
    RUN = nil
    set_busy(false, false)
    return
  end
  RUN.match = { item = item, rpp = rpp_path, trimmed = trimmed,
                position = reaper.GetMediaItemInfo_Value(item, 'D_POSITION') }
  RUN.job = magf.startJob('match', command)
  if not RUN.job then
    fail_run('Could not start AudioGuide: ' .. magf.JOB_DIR .. ' is not writable.')
    return
  end
  set_busy(false, true)
  status_text = ('Matching target %d/%d…'):format(RUN.target_idx, n)
end

local function tick_segmentation()
  for i = #RUN.running, 1, -1 do
    local r = RUN.running[i]
    if magf.pollJob(r.job) then
      table.remove(RUN.running, i)
      if r.job.code ~= 0 then
        fail_run('Segmentation failed on ' .. (mgf.removePath(r.file) or r.file) .. '.', magf.logTail(r.job, 15))
        return
      end
      magf.markSegmentationCached(r.file, r.key)
      RUN.seg_done = RUN.seg_done + 1
    end
  end
  while #RUN.running < MAX_PARALLEL and #RUN.queue > 0 do
    local q = table.remove(RUN.queue, 1)
    q.job = magf.startJob('segment', magf.segmentationCommand(q.file, RUN.seg[1], RUN.seg[2], RUN.seg[3]))
    if not q.job then
      fail_run('Could not start the segmentation: ' .. magf.JOB_DIR .. ' is not writable.')
      return
    end
    RUN.running[#RUN.running + 1] = q
  end
  if #RUN.running == 0 then
    finish_segmentation()
  else
    status_text = ('Segmenting the corpus: %d/%d files…'):format(RUN.seg_done, RUN.seg_total)
  end
end

local function tick_match()
  if not RUN.job then
    start_next_match()
    return
  end
  if not magf.pollJob(RUN.job) then return end
  local job, m = RUN.job, RUN.match
  RUN.job = nil
  if job.code ~= 0 or not reaper.file_exists(m.rpp) then
    fail_run(('AudioGuide failed on target %d/%d.'):format(RUN.target_idx, #RUN.targets), magf.logTail(job, 15))
    return
  end
  reaper.Undo_BeginBlock()
  magf.import_rpp(m.item, m.rpp, m.position, REAPER_CLI_PATH, m.trimmed)
  reaper.Undo_EndBlock('AudioGuide: match target', -1)
  -- the next target starts on the next frame
end

local function tick_run()
  if not RUN then return end
  if RUN.stage == 'segment' then tick_segmentation() else tick_match() end
end

function areAGandPythonSet()
  if not is_AudioGuide_folder_set then
    reaper.ShowMessageBox( 'Please choose a valid AudioGuide folder (Preferences)','Error', 0)
    return false
  end

  if not is_python3_set then
    reaper.ShowMessageBox('Please choose a valid Python3 distribution (Preferences)','Error',  0)
    return false
  end
 return true
end

-- Build Corpus: the selected items are the corpus.
function onLoadCorpusPressed()
  if not areAGandPythonSet() then return end
  local items = selected_items()
  if #items == 0 then
    reaper.ShowMessageBox('Select the items of the corpus.', 'AudioGuide', 0)
    return
  end
  if not check_corpus_items(items) then return end
  start_run(items, {})
end

-- Match Target: every selected item is a target, one after the other.
function onMatchTargetPressed()
  if not is_corpus_ready then
    reaper.ShowMessageBox('No CORPUS found.', 'Warning', 0)
    return
  end
  if not areAGandPythonSet() then return end
  local items = selected_items()
  if #items == 0 then
    reaper.ShowMessageBox('Select one or more target items.', 'AudioGuide', 0)
    return
  end
  if not check_targets(items) then return end
  start_run(nil, items)
end

-- Tracks whose name contains "corpus" (any case).
local function corpus_tracks()
  local tracks = {}
  for i = 0, reaper.CountTracks(0) - 1 do
    local track = reaper.GetTrack(0, i)
    local _, track_name = reaper.GetTrackName(track)
    if track_name:lower():find('corpus', 1, true) then tracks[track] = true end
  end
  return tracks
end

-- Quick Match: corpus and targets from the selection, in one click. With a
-- track named "Corpus", all its items are the corpus and the selected items
-- on other tracks are the targets; without one, the first selected item is
-- the target and the other selected items are the corpus. The segmentation
-- cache makes a second click with the same corpus start matching at once.
function onQuickMatchPressed()
  if not areAGandPythonSet() then return end
  local sel = selected_items()
  local ctracks = corpus_tracks()
  local corpus, targets = {}, {}
  if next(ctracks) then
    for track in pairs(ctracks) do
      for i = 0, reaper.CountTrackMediaItems(track) - 1 do corpus[#corpus + 1] = reaper.GetTrackMediaItem(track, i) end
    end
    for _, item in ipairs(sel) do
      if not ctracks[reaper.GetMediaItem_Track(item)] then targets[#targets + 1] = item end
    end
  else
    targets[1] = sel[1]
    for i = 2, #sel do corpus[#corpus + 1] = sel[i] end
  end
  if #targets == 0 or #corpus == 0 then
    reaper.ShowMessageBox('Quick Match needs a target and a corpus. Either:\n\n'
      .. '- select the target and the corpus items: the first selected item (top track, earliest) is the target, the others the corpus;\n'
      .. '- or put the corpus on a track whose name contains "Corpus" and select the targets.', 'AudioGuide', 0)
    return
  end
  if not check_corpus_items(corpus) or not check_targets(targets) then return end
  start_run(corpus, targets)
end


function initReAG()

  magf.initJobs()

  preferencesWindowState = false

  if magf.validateAudioGuidePath(AG_path) then
     magf.setAudioguideVerbosity(agSegmentationFile, agDefaultsFile , false)
     magf.makeAgOptionFileIfNeeded(AG_path)
    --reaper.ShowMessageBox( 'ag','Success', 0)
     is_AudioGuide_folder_set = true
  end

  if magf.validatePython3Path(python) then
    --if magf.ensureNumpy(python) then
     is_python3_set = true
    --end
  end

end


function loop()

  tick_run()

  ui.push()

  reaper.ImGui_PushFont(ctx, font_body)
  reaper.ImGui_SetNextWindowSize(ctx, CURRENT_WINDOW_WIDTH, CURRENT_WINDOW_HEIGHT)
  local mw_visible, mw_open = reaper.ImGui_Begin(ctx, name, true, reaper.ImGui_WindowFlags_NoResize()  
                                                                  | reaper.ImGui_WindowFlags_NoCollapse()
                                                                  | reaper.ImGui_WindowFlags_NoScrollbar()
                                                                  | reaper.ImGui_WindowFlags_NoScrollWithMouse()  
                                                                  )

  

  main_window_x, main_window_y = reaper.ImGui_GetWindowPos(ctx)
  main_window_w, main_window_h = reaper.ImGui_GetWindowSize(ctx)
  
  


  if mw_visible then
    mainWindow()

    reaper.ImGui_End(ctx)

    pref_window_x = main_window_x + main_window_w
    pref_window_y = main_window_y

    if preferencesWindowState then

      reaper.ImGui_SetNextWindowPos(ctx, pref_window_x, pref_window_y)
      reaper.ImGui_SetNextWindowSize(ctx, PREF_WINDOW_WIDTH, PREF_WINDOW_HEIGHT)--, reaper.ImGui_Cond_FirstUseEver())

      local pw_visible, pw_open = reaper.ImGui_Begin(ctx, 'Preferences',false, reaper.ImGui_WindowFlags_NoResize() | reaper.ImGui_WindowFlags_NoCollapse())

      if pw_visible then
        preferencesWindow()
        reaper.ImGui_End(ctx)
        
      end
    end

  end

  -- after the if: a window that is not visible must pop what was pushed too
  reaper.ImGui_PopFont(ctx)
  ui.pop()

  if mw_open then
    reaper.defer(loop)
  end
end


-- The path pickers need js_ReaScriptAPI: without it they say so instead of
-- stopping the script with "attempt to call a nil value".
local function has_js_dialogs()
  if reaper.APIExists('JS_Dialog_BrowseForFolder') then return true end
  reaper.ShowMessageBox('Choosing a path needs the js_ReaScriptAPI extension (ReaPack: ReaTeam Extensions).', 'Missing dependency', 0)
  return false
end

function preferencesWindow()


  if reaper.ImGui_Button(ctx, 'Set Environment Path') and has_js_dialogs() then
    local retval, folder = reaper.JS_Dialog_BrowseForFolder('', "/Applications")
    if retval == 1 then -- 0 = cancelled, -1 = error: both are true in Lua
      if magf.setEnvironmentPath(folder, mtt_audioguide_paths) then

        if magf.setAudioGuidePath(folder .. '/' .. magf.findFolderName(folder, 'audioguide'), mtt_audioguide_paths) == true then
          reaper.ShowMessageBox('AudioGuide localized.','Success',  0)
          is_AudioGuide_folder_set = true
        else
          reaper.ShowMessageBox('Please choose a valid AudioGuide folder', 'Error', 0)
          is_AudioGuide_folder_set = false
          return
        end
        if magf.setPython3Path(folder .. '/' .. magf.findFolderName(folder, 'AG_P3Env_') .. '/bin/python3.12' , mtt_audioguide_paths) then
          reaper.ShowMessageBox('Python localized.','Success', 0)
          is_python3_set = true
        else
         reaper.ShowMessageBox('Please choose a valid Python3 environment', 'Error', 0)
         is_python3_set = false
         return
        end

        magf.refreshGlobalPaths(mtt_audioguide_paths)

      else
        reaper.ShowMessageBox('Please choose a valid Environment or Set AudioGuide and Python3 separately', 'Error', 0)
        return
      end
    end
  end

  if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
    reaper.ImGui_SetTooltip(ctx, magtooltips.PREF_SET_ENV_PATH)
    if reaper.ImGui_BeginTooltip(ctx) then
      reaper.ImGui_EndTooltip(ctx)
    end
  end

  reaper.ImGui_NewLine(ctx)

  if reaper.ImGui_Button(ctx, 'Download Environment') then
    os.execute("open " .. 'https://github.com/MattiaPersico/MTT/raw/main/Environment%20Installer/ReAG_Environment_Installer.pkg?download=')
  end

  if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
    reaper.ImGui_SetTooltip(ctx, magtooltips.PREF_DOWNLOAD_ENV)
    if reaper.ImGui_BeginTooltip(ctx) then
      reaper.ImGui_EndTooltip(ctx)
    end
  end

  reaper.ImGui_NewLine(ctx)
  
  if reaper.ImGui_Button(ctx, 'Override AudioGuide Path') and has_js_dialogs() then
    local retval, folder = reaper.JS_Dialog_BrowseForFolder('', os.getenv("HOME") .. "/Documents")
    
    if retval == 1 then -- 0 = cancelled, -1 = error: both are true in Lua
      if magf.setAudioGuidePath(folder, mtt_audioguide_paths) == true then
        reaper.ShowMessageBox('AudioGuide has been successfully localized.','Success',  0)
        is_AudioGuide_folder_set = true
      else
        reaper.ShowMessageBox('Please choose a valid AudioGuide folder', 'Error', 0)
        is_AudioGuide_folder_set = false 
      end
    end
  end
  
  if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
    reaper.ImGui_SetTooltip(ctx, magtooltips.PREF_OVERRIDE_AG_PATH)
    if reaper.ImGui_BeginTooltip(ctx) then
      reaper.ImGui_EndTooltip(ctx)
    end
  end

  if reaper.ImGui_Button(ctx, 'Override Python Path') and has_js_dialogs() then
    local retval, file = reaper.JS_Dialog_BrowseForOpenFiles('Select Python File', '/usr/local/bin', 'python3', '', false)
    if retval == 1 then -- 0 = cancelled, -1 = error: both are true in Lua
      if magf.setPython3Path(file, mtt_audioguide_paths) then
         reaper.ShowMessageBox( mgf.removePath(file),'Success', 0)
         is_python3_set = true
      else
        reaper.ShowMessageBox('Please choose a valid Python3 distribution', 'Error', 0)
        is_python3_set = false
      end
    end
  end

  if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
    reaper.ImGui_SetTooltip(ctx, magtooltips.PREF_OVERRIDE_PYTHON_PATH)
    if reaper.ImGui_BeginTooltip(ctx) then
      reaper.ImGui_EndTooltip(ctx)
    end
  end

  reaper.ImGui_NewLine(ctx)

  if reaper.ImGui_Button(ctx, 'Reset Parameters') then
    resetParams()
  end
  tooltip(magtooltips.PREF_RESET_PARAMS)
end


function spassWindow()

  for i = 1, #search_mode_list do

    search_mode_list[i] = search_mode_list[i] or 0
    search_mode_list_percentage[i] = search_mode_list_percentage[i] or 50

    reaper.ImGui_SetNextItemWidth(ctx, 150)
    local retvalSearchMode, selectedSearchMode = reaper.ImGui_Combo(ctx, '##combo' .. tostring(i), search_mode_list[i], SPASS_STRING_LIST, 10)
    
    if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
      reaper.ImGui_SetTooltip(ctx, magtooltips.SPASS_MODE)
      if reaper.ImGui_BeginTooltip(ctx) then
        reaper.ImGui_EndTooltip(ctx)
      end
    end

    if selectedSearchMode == 1 or selectedSearchMode == 3 then 
      reaper.ImGui_SameLine(ctx);
      reaper.ImGui_SetNextItemWidth(ctx, 40)
      local retvalDrag, search_mode_list_percentage_value = reaper.ImGui_DragInt(ctx, '##DragInt' .. tostring(i), search_mode_list_percentage[i], 0.3, 1, 100, "%d%%")
      
      if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
        reaper.ImGui_SetTooltip(ctx, magtooltips.SPASS_PERCENTAGE)
        if reaper.ImGui_BeginTooltip(ctx) then
          reaper.ImGui_EndTooltip(ctx)
        end
      end

      if retvalDrag then
        search_mode_list_percentage[i] = search_mode_list_percentage_value
      end
    end
  
    if retvalSearchMode then
        search_mode_list[i] = selectedSearchMode
    end
      
    if #descriptors_matrix > 0 and descriptors_matrix[i] then
      for c = 1, #descriptors_matrix[i] do
        reaper.ImGui_SameLine(ctx);
        reaper.ImGui_SetNextItemWidth(ctx, 123)
        local retvalDesMatrix, selectedDescriptor = reaper.ImGui_Combo(ctx, '##comboD' .. tostring(i) .. tostring(c), descriptors_matrix[i][c], DESCRIPTORS_STRING_LIST, 10)
        
        if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
          reaper.ImGui_SetTooltip(ctx, magtooltips.DESCRIPTOR)
          if reaper.ImGui_BeginTooltip(ctx) then
            reaper.ImGui_EndTooltip(ctx)
          end
        end

        if retvalDesMatrix then
           descriptors_matrix[i][c] = selectedDescriptor
        end
      end
    end

    reaper.ImGui_SameLine(ctx);
    if reaper.ImGui_Button(ctx, '+##AddDescriptor'..tostring(i)..tostring(c)) then
      if not descriptors_matrix[i] then
        descriptors_matrix[i] = {0}
      else
        table.insert(descriptors_matrix[i], 0)
      end
    end

    if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
      reaper.ImGui_SetTooltip(ctx, magtooltips.ADD_DESCRIPTOR)
      if reaper.ImGui_BeginTooltip(ctx) then
        reaper.ImGui_EndTooltip(ctx)
      end
    end
    
    reaper.ImGui_SameLine(ctx);
    if reaper.ImGui_Button(ctx, '-##RemoveDescriptor'..tostring(i)..tostring(c)) then
      if descriptors_matrix[i] and #descriptors_matrix[i] > 1 then
        table.remove(descriptors_matrix[i], #descriptors_matrix[i])
      end
    end

    if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
      reaper.ImGui_SetTooltip(ctx, magtooltips.REMOVE_DESCRIPTOR)
      if reaper.ImGui_BeginTooltip(ctx) then
        reaper.ImGui_EndTooltip(ctx)
      end
    end

  end

  if reaper.ImGui_Button(ctx, '+##AddSpassObj' ..tostring(i)) then
    number_of_spass_objects = number_of_spass_objects + 1
    table.insert(search_mode_list, 0)
    descriptors_matrix[#descriptors_matrix + 1] = descriptors_matrix[#descriptors_matrix + 1] or {}
    descriptors_matrix[#descriptors_matrix][1] = descriptors_matrix[#descriptors_matrix][1] or 0
  end

  if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
    reaper.ImGui_SetTooltip(ctx, magtooltips.ADD_SPASS)
    if reaper.ImGui_BeginTooltip(ctx) then
      reaper.ImGui_EndTooltip(ctx)
    end
  end

  reaper.ImGui_SameLine(ctx);
  if reaper.ImGui_Button(ctx, '-##RemoveSpassObj' ..tostring(i)) and #search_mode_list > 1 then
    descriptors_matrix[#search_mode_list] = nil -- its descriptors go with it
    table.remove(search_mode_list, #search_mode_list)
  end

  if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
    reaper.ImGui_SetTooltip(ctx, magtooltips.REMOVE_SPASS)
    if reaper.ImGui_BeginTooltip(ctx) then
      reaper.ImGui_EndTooltip(ctx)
    end
  end

end


local function tooltip(text)
  if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
    reaper.ImGui_SetTooltip(ctx, text)
  end
end


function GUI_QuickMatchButton()
  reaper.ImGui_BeginDisabled(ctx, CONCATENATION_IN_PROGRESS or SEGMENTATION_IN_PROGRESS)

  if reaper.ImGui_Button(ctx, 'Quick Match') then
    onQuickMatchPressed()
  end

  reaper.ImGui_EndDisabled(ctx)
  tooltip(magtooltips.QUICK_MATCH_BUTTON)
end


-- What the script is doing, Cancel while it runs, the log of the last error.
function GUI_StatusRow()
  reaper.ImGui_SetCursorPosX(ctx, 8)
  reaper.ImGui_AlignTextToFramePadding(ctx)
  reaper.ImGui_Text(ctx, status_text)

  if CONCATENATION_IN_PROGRESS or SEGMENTATION_IN_PROGRESS then
    reaper.ImGui_SameLine(ctx)
    if reaper.ImGui_SmallButton(ctx, 'Cancel') then
      cancelRun(false)
    end
    tooltip(magtooltips.CANCEL_BUTTON)
  elseif last_error and last_error.log ~= '' then
    reaper.ImGui_SameLine(ctx)
    if reaper.ImGui_SmallButton(ctx, 'Show log') then
      reaper.ShowMessageBox(last_error.title .. '\n\n' .. last_error.log, 'AudioGuide', 0)
    end
    tooltip(magtooltips.SHOW_LOG_BUTTON)
  end
end


function GUI_MatchTargetButton()
  if not is_corpus_ready or CONCATENATION_IN_PROGRESS or SEGMENTATION_IN_PROGRESS then
    reaper.ImGui_BeginDisabled(ctx, true)
  else
    reaper.ImGui_BeginDisabled(ctx, false)
  end

  if reaper.ImGui_Button(ctx, 'Match Target') then
    onMatchTargetPressed()
  end

  reaper.ImGui_EndDisabled(ctx)

  if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
    reaper.ImGui_SetTooltip(ctx, magtooltips.MATCH_TARGET_BUTTON)
    if reaper.ImGui_BeginTooltip(ctx) then
      reaper.ImGui_EndTooltip(ctx)
    end
  end

end


function GUI_BuildCorpusButton()

  if CONCATENATION_IN_PROGRESS or SEGMENTATION_IN_PROGRESS then
    reaper.ImGui_BeginDisabled(ctx, true)
  else
    reaper.ImGui_BeginDisabled(ctx, false)
  end

  if reaper.ImGui_Button(ctx, 'Build Corpus') then
    onLoadCorpusPressed()
  end

  reaper.ImGui_EndDisabled(ctx)

  if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
    reaper.ImGui_SetTooltip(ctx, magtooltips.BUILD_CORPUS_BUTTON)
    if reaper.ImGui_BeginTooltip(ctx) then
      reaper.ImGui_EndTooltip(ctx)
    end
  end

end


-- Width of a button with this label, at the current font and frame padding.
local function button_w(label)
  local pad_x = reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_FramePadding())
  return reaper.ImGui_CalcTextSize(ctx, label) + 2 * pad_x
end

-- X of the Preferences button: its right edge on the window's right padding,
-- as far from the edge as the first button is from the left one.
local function preferences_x()
  local pad_x = reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_WindowPadding())
  return reaper.ImGui_GetWindowWidth(ctx) - pad_x - button_w('Preferences')
end

function GUI_MinimizeButton()
  local minimized_button_name = 'Minimize'

  if MINIMIZED then minimized_button_name = 'Maximize' else minimized_button_name = 'Minimize' end

  local spacing_x = reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_ItemSpacing())
  reaper.ImGui_SetCursorPosX(ctx, preferences_x() - spacing_x - button_w(minimized_button_name))

  if reaper.ImGui_Button(ctx, minimized_button_name) then
    if MINIMIZED then
      CURRENT_WINDOW_HEIGHT = MAIN_WINDOW_HEIGHT
      MINIMIZED = false
    else
      CURRENT_WINDOW_HEIGHT = MINI_MAIN_WINDOW_HEIGHT
      MINIMIZED = true
    end
  end

  if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
    reaper.ImGui_SetTooltip(ctx, magtooltips.MINMAXIMIZE)
    if reaper.ImGui_BeginTooltip(ctx) then
      reaper.ImGui_EndTooltip(ctx)
    end
  end

end


function GUI_PreferencesButton()
  reaper.ImGui_SetCursorPosX(ctx, preferences_x())

  if reaper.ImGui_Button(ctx, 'Preferences') then
    preferencesWindowState = not preferencesWindowState
  end

  if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
    reaper.ImGui_SetTooltip(ctx, magtooltips.PREFERENCES)
    if reaper.ImGui_BeginTooltip(ctx) then
      reaper.ImGui_EndTooltip(ctx)
    end
  end
end


function GUI_TargetSoundFilesParameters()
  reaper.ImGui_PopFont(ctx)
  reaper.ImGui_PushFont(ctx, font_spacer)
  reaper.ImGui_NewLine(ctx)
  reaper.ImGui_PopFont(ctx)
  reaper.ImGui_PushFont(ctx, font_body)


retval, S.tsf_threshold = reaper.ImGui_SliderInt(ctx,'tsf_threshold',S.tsf_threshold,-80,-3)

if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
  reaper.ImGui_SetTooltip(ctx, magtooltips.TSF_THRESHOLD)
  if reaper.ImGui_BeginTooltip(ctx) then
    reaper.ImGui_EndTooltip(ctx)
  end
end

retval, S.tsf_offset_rise = reaper.ImGui_SliderDouble(ctx,'tsf_offset_rise',S.tsf_offset_rise,1.0,2.0)

if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
  reaper.ImGui_SetTooltip(ctx, magtooltips.TSF_OFFSET_RISE)
  if reaper.ImGui_BeginTooltip(ctx) then
    reaper.ImGui_EndTooltip(ctx)
  end
end

retval, S.tsf_min_seg_len = reaper.ImGui_SliderDouble(ctx,'tsf_min_seg_len',S.tsf_min_seg_len,0.05,5)
if S.tsf_max_seg_len <= S.tsf_min_seg_len then S.tsf_max_seg_len = S.tsf_min_seg_len + 0.05 end

if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
  reaper.ImGui_SetTooltip(ctx, magtooltips.TSF_MIN_SEG_LEN)
  if reaper.ImGui_BeginTooltip(ctx) then
    reaper.ImGui_EndTooltip(ctx)
  end
end

retval, S.tsf_max_seg_len = reaper.ImGui_SliderDouble(ctx,'tsf_max_seg_len',S.tsf_max_seg_len,0.1,5.05)
if S.tsf_min_seg_len >= S.tsf_max_seg_len then S.tsf_min_seg_len = S.tsf_max_seg_len - 0.05 end

if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
  reaper.ImGui_SetTooltip(ctx, magtooltips.TSF_MAX_SEG_LEN)
  if reaper.ImGui_BeginTooltip(ctx) then
    reaper.ImGui_EndTooltip(ctx)
  end
end

return 120
end


function GUI_SegmentationArguments()
  reaper.ImGui_PopFont(ctx)
  reaper.ImGui_PushFont(ctx, font_spacer)
  reaper.ImGui_NewLine(ctx)
  reaper.ImGui_PopFont(ctx)
  reaper.ImGui_PushFont(ctx, font_body)

  retval, S.seg_threshold = reaper.ImGui_SliderInt(ctx,'seg_threshold',S.seg_threshold,-80,-3)

  if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
    reaper.ImGui_SetTooltip(ctx, magtooltips.SEG_THRESHOLD)
    if reaper.ImGui_BeginTooltip(ctx) then
      reaper.ImGui_EndTooltip(ctx)
    end
  end

  retval, S.seg_offset_rise = reaper.ImGui_SliderDouble(ctx,'seg_offset_rise',S.seg_offset_rise,1.0,2.0)

  if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
    reaper.ImGui_SetTooltip(ctx, magtooltips.SEG_OFFSET_RISE)
    if reaper.ImGui_BeginTooltip(ctx) then
      reaper.ImGui_EndTooltip(ctx)
    end
  end

  retval, S.seg_multirise = reaper.ImGui_Checkbox(ctx,'seg_multirise', S.seg_multirise)

  if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
    reaper.ImGui_SetTooltip(ctx, magtooltips.SEG_MULTI_RISE)
    if reaper.ImGui_BeginTooltip(ctx) then
      reaper.ImGui_EndTooltip(ctx)
    end
  end

  return 90
end


function GUI_CorpusParameters()
  reaper.ImGui_PopFont(ctx)
  reaper.ImGui_PushFont(ctx, font_spacer)
  reaper.ImGui_NewLine(ctx)
  reaper.ImGui_PopFont(ctx)
  reaper.ImGui_PushFont(ctx, font_body)


retval, S.cga_restrict_overlaps = reaper.ImGui_SliderInt(ctx,'cga_restrict_overlaps',S.cga_restrict_overlaps, 1, 100)

if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
  reaper.ImGui_SetTooltip(ctx, magtooltips.CGA_RESTRICT_OVERLAPS)
  if reaper.ImGui_BeginTooltip(ctx) then
    reaper.ImGui_EndTooltip(ctx)
  end
end

retval, S.cga_onset_len = reaper.ImGui_SliderInt(ctx,'cga_onset_len',S.cga_onset_len, 1, 100)

if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
  reaper.ImGui_SetTooltip(ctx, magtooltips.CGA_ONSET_LEN)
  if reaper.ImGui_BeginTooltip(ctx) then
    reaper.ImGui_EndTooltip(ctx)
  end
end

retval, S.cga_offset_len = reaper.ImGui_SliderInt(ctx,'cga_offset_len',S.cga_offset_len, 1, 100)

if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
  reaper.ImGui_SetTooltip(ctx, magtooltips.CGA_OFFSET_LEN)
  if reaper.ImGui_BeginTooltip(ctx) then
    reaper.ImGui_EndTooltip(ctx)
  end
end

retval, S.cga_limit_dur = reaper.ImGui_SliderDouble(ctx,'cga_limit_dur',S.cga_limit_dur,0.0,5.0)

if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
  reaper.ImGui_SetTooltip(ctx, magtooltips.CGA_LIMIT_DUR)
  if reaper.ImGui_BeginTooltip(ctx) then
    reaper.ImGui_EndTooltip(ctx)
  end
end


reaper.ImGui_PopFont(ctx)
reaper.ImGui_PushFont(ctx, font_spacer)
reaper.ImGui_NewLine(ctx)
reaper.ImGui_NewLine(ctx)
reaper.ImGui_PopFont(ctx)
reaper.ImGui_PushFont(ctx, font_body)

retval, S.cga_allow_repetition = reaper.ImGui_Checkbox(ctx,'cga_allow_repetition', S.cga_allow_repetition)

if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
  reaper.ImGui_SetTooltip(ctx, magtooltips.CGA_ALLOW_REPETITION)
  if reaper.ImGui_BeginTooltip(ctx) then
    reaper.ImGui_EndTooltip(ctx)
  end
end

if S.cga_allow_repetition == false then
  reaper.ImGui_BeginDisabled(ctx, true)
  retval, S.cga_restrict_repetition = reaper.ImGui_SliderDouble(ctx,'cga_restrict_repetition',S.cga_restrict_repetition, 0.0, 5.0)
  reaper.ImGui_EndDisabled(ctx)

else
  retval, S.cga_restrict_repetition = reaper.ImGui_SliderDouble(ctx,'cga_restrict_repetition',S.cga_restrict_repetition, 0.0, 5.0)
end

if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
  reaper.ImGui_SetTooltip(ctx, magtooltips.CGA_RESTRICT_REPETITION)
  if reaper.ImGui_BeginTooltip(ctx) then
    reaper.ImGui_EndTooltip(ctx)
  end
end

reaper.ImGui_PopFont(ctx)
reaper.ImGui_PushFont(ctx, font_spacer)
reaper.ImGui_NewLine(ctx)
reaper.ImGui_NewLine(ctx)
reaper.ImGui_PopFont(ctx)
reaper.ImGui_PushFont(ctx, font_body)

reaper.ImGui_SetNextItemWidth(ctx, 100)
local retvalTransMethod, selected_cga_trans_method = reaper.ImGui_Combo(ctx, 'cga_trans_method', S.cga_trans_method, TRANS_METHOD_LIST, 4)

if retvalTransMethod then
  S.cga_trans_method = selected_cga_trans_method
end

if S.cga_trans_method == 1 then
  reaper.ImGui_BeginDisabled(ctx,false)
else
  reaper.ImGui_BeginDisabled(ctx,true)
end

reaper.ImGui_SetNextItemWidth(ctx, 100)

local retvalDrag, ret_cga_trans_random_min, ret_cga_trans_random_max = reaper.ImGui_DragIntRange2(ctx, 'min/max_pitch', S.cga_trans_random_min, S.cga_trans_random_max, 0.3, -24, 24, "%d st", "%d st")
S.cga_trans_random_max = ret_cga_trans_random_max
S.cga_trans_random_min = ret_cga_trans_random_min

reaper.ImGui_EndDisabled(ctx)

reaper.ImGui_PopFont(ctx)
reaper.ImGui_PushFont(ctx, font_spacer)
reaper.ImGui_NewLine(ctx)
reaper.ImGui_NewLine(ctx)
reaper.ImGui_PopFont(ctx)
reaper.ImGui_PushFont(ctx, font_body)

retval, S.cga_clip_duration_to_target = reaper.ImGui_Checkbox(ctx,'cga_clip_duration_to_target', S.cga_clip_duration_to_target)

if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
  reaper.ImGui_SetTooltip(ctx, magtooltips.CGA_CLIP_DUR_TO_TARGET)
  if reaper.ImGui_BeginTooltip(ctx) then
    reaper.ImGui_EndTooltip(ctx)
  end
end

retval, S.outputevent_align_peaks = reaper.ImGui_Checkbox(ctx,'align_peaks', S.outputevent_align_peaks)

if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
  reaper.ImGui_SetTooltip(ctx, magtooltips.ALIGN_PEAKS)
  if reaper.ImGui_BeginTooltip(ctx) then
    reaper.ImGui_EndTooltip(ctx)
  end
end

return 322

end


function GUI_SuperimposeParameters()
  reaper.ImGui_PopFont(ctx)
      reaper.ImGui_PushFont(ctx, font_spacer)
      reaper.ImGui_NewLine(ctx)
      reaper.ImGui_PopFont(ctx)
      reaper.ImGui_PushFont(ctx, font_body)
  
      si_min_segment_enabled_retval, S.si_min_segment_enabled = reaper.ImGui_Checkbox(ctx,'##si_min_segment_enabled', S.si_min_segment_enabled)

      if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
        reaper.ImGui_SetTooltip(ctx, magtooltips.SI_ENABLE_MIN_SEG)
        if reaper.ImGui_BeginTooltip(ctx) then
          reaper.ImGui_EndTooltip(ctx)
        end
      end

      reaper.ImGui_SameLine(ctx);
      reaper.ImGui_BeginDisabled(ctx, not S.si_min_segment_enabled)
      retval, S.si_min_segment = reaper.ImGui_SliderInt(ctx,'si_min_segment',S.si_min_segment, 0, 100)
      reaper.ImGui_EndDisabled(ctx)

      if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
        reaper.ImGui_SetTooltip(ctx, magtooltips.SI_MIN_SEG)
        if reaper.ImGui_BeginTooltip(ctx) then
          reaper.ImGui_EndTooltip(ctx)
        end
      end


      if si_min_segment_enabled_retval and S.si_min_segment_enabled then 
        if S.si_max_segment < S.si_min_segment then S.si_min_segment = S.si_max_segment end
      end

      if retval and S.si_min_segment_enabled and S.si_max_segment_enabled then
        if S.si_min_segment > S.si_max_segment then S.si_max_segment = S.si_min_segment end
      end

      si_max_segment_enabled_retval, S.si_max_segment_enabled = reaper.ImGui_Checkbox(ctx,'##si_max_segment_enabled', S.si_max_segment_enabled)

      if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
        reaper.ImGui_SetTooltip(ctx, magtooltips.SI_ENABLE_MAX_SEG)
        if reaper.ImGui_BeginTooltip(ctx) then
          reaper.ImGui_EndTooltip(ctx)
        end
      end

      reaper.ImGui_SameLine(ctx);
      reaper.ImGui_BeginDisabled(ctx, not S.si_max_segment_enabled)
      retval, S.si_max_segment = reaper.ImGui_SliderInt(ctx,'si_max_segment',S.si_max_segment, 1, 100)
      reaper.ImGui_EndDisabled(ctx)

      if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
        reaper.ImGui_SetTooltip(ctx, magtooltips.SI_MAX_SEG)
        if reaper.ImGui_BeginTooltip(ctx) then
          reaper.ImGui_EndTooltip(ctx)
        end
      end

      if si_max_segment_enabled_retval and S.si_max_segment_enabled then 
        if S.si_min_segment > S.si_max_segment then S.si_max_segment = S.si_min_segment end
      end

      if retval and S.si_min_segment_enabled and S.si_max_segment_enabled then
        if S.si_max_segment < S.si_min_segment then S.si_min_segment = S.si_max_segment end
      end

      if S.si_min_segment_enabled and S.si_max_segment_enabled then
          if S.si_max_segment > 100 then S.si_max_segment = 100 end
          if S.si_min_segment < 0 then S.si_min_segment = 0 end
      end
      

      si_min_frame_enabled_retval, S.si_min_frame_enabled = reaper.ImGui_Checkbox(ctx,'##si_min_frame_enabled', S.si_min_frame_enabled)

      if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
        reaper.ImGui_SetTooltip(ctx, magtooltips.SI_ENABLE_MIN_FRAME)
        if reaper.ImGui_BeginTooltip(ctx) then
          reaper.ImGui_EndTooltip(ctx)
        end
      end

      reaper.ImGui_SameLine(ctx);
      reaper.ImGui_BeginDisabled(ctx, not S.si_min_frame_enabled)
      retval, S.si_min_frame = reaper.ImGui_SliderInt(ctx,'si_min_frame',S.si_min_frame, 0, 100)
      reaper.ImGui_EndDisabled(ctx)

      if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
        reaper.ImGui_SetTooltip(ctx, magtooltips.SI_MIN_FRAME)
        if reaper.ImGui_BeginTooltip(ctx) then
          reaper.ImGui_EndTooltip(ctx)
        end
      end

      if si_min_frame_enabled_retval and S.si_min_frame_enabled then 
        if S.si_max_frame < S.si_min_frame then S.si_min_frame = S.si_max_frame end
      end

      if retval and S.si_min_frame_enabled and S.si_max_frame_enabled then
        if S.si_min_frame > S.si_max_frame then S.si_max_frame = S.si_min_frame end
      end

      si_max_frame_enabled_retval, S.si_max_frame_enabled = reaper.ImGui_Checkbox(ctx,'##si_max_frame_enabled', S.si_max_frame_enabled)

      if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
        reaper.ImGui_SetTooltip(ctx, magtooltips.SI_ENABLE_MAX_FRAME)
        if reaper.ImGui_BeginTooltip(ctx) then
          reaper.ImGui_EndTooltip(ctx)
        end
      end

      reaper.ImGui_SameLine(ctx);
      reaper.ImGui_BeginDisabled(ctx, not S.si_max_frame_enabled)
      retval, S.si_max_frame = reaper.ImGui_SliderInt(ctx,'si_max_frame',S.si_max_frame, 1, 100)
      reaper.ImGui_EndDisabled(ctx)

      if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
        reaper.ImGui_SetTooltip(ctx, magtooltips.SI_MAX_FRAME)
        if reaper.ImGui_BeginTooltip(ctx) then
          reaper.ImGui_EndTooltip(ctx)
        end
      end

      if si_max_frame_enabled_retval and S.si_max_frame_enabled then 
        if S.si_min_frame > S.si_max_frame then S.si_max_frame = S.si_min_frame end
      end

      if retval and S.si_min_frame_enabled and S.si_max_frame_enabled then
        if S.si_max_frame < S.si_min_frame then S.si_min_frame = S.si_max_frame end
      end

      if S.si_min_frame_enabled and S.si_max_frame_enabled then
          if S.si_max_frame > 100 then S.si_max_frame = 100 end
          if S.si_min_frame < 0 then S.si_min_frame = 0 end
      end

      si_min_overlap_enabled_retval, S.si_min_overlap_enabled = reaper.ImGui_Checkbox(ctx,'##si_min_overlap_enabled', S.si_min_overlap_enabled)

      if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
        reaper.ImGui_SetTooltip(ctx, magtooltips.SI_ENABLE_MIN_OVERLAP)
        if reaper.ImGui_BeginTooltip(ctx) then
          reaper.ImGui_EndTooltip(ctx)
        end
      end

      reaper.ImGui_SameLine(ctx);
      reaper.ImGui_BeginDisabled(ctx, not S.si_min_overlap_enabled)
      retval, S.si_min_overlap = reaper.ImGui_SliderInt(ctx,'si_min_overlap',S.si_min_overlap, 0, 100)
      reaper.ImGui_EndDisabled(ctx)

      if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
        reaper.ImGui_SetTooltip(ctx, magtooltips.SI_MIN_OVERLAP)
        if reaper.ImGui_BeginTooltip(ctx) then
          reaper.ImGui_EndTooltip(ctx)
        end
      end

      if si_min_overlap_enabled_retval and S.si_min_overlap_enabled then 
        if S.si_max_overlap < S.si_min_overlap then S.si_min_overlap = S.si_max_overlap end
      end

      if retval and S.si_min_overlap_enabled and S.si_max_overlap_enabled then
        if S.si_min_overlap > S.si_max_overlap then S.si_max_overlap = S.si_min_overlap end
      end

      si_max_overlap_enabled_retval, S.si_max_overlap_enabled = reaper.ImGui_Checkbox(ctx,'##si_max_overlap_enabled', S.si_max_overlap_enabled)

      if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
        reaper.ImGui_SetTooltip(ctx, magtooltips.SI_ENABLE_MAX_OVERLAP)
        if reaper.ImGui_BeginTooltip(ctx) then
          reaper.ImGui_EndTooltip(ctx)
        end
      end

      reaper.ImGui_SameLine(ctx);
      reaper.ImGui_BeginDisabled(ctx, not S.si_max_overlap_enabled)
      retval, S.si_max_overlap = reaper.ImGui_SliderInt(ctx,'si_max_overlap',S.si_max_overlap, 0, 100)
      reaper.ImGui_EndDisabled(ctx)

      if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
        reaper.ImGui_SetTooltip(ctx, magtooltips.SI_MAX_OVERLAP)
        if reaper.ImGui_BeginTooltip(ctx) then
          reaper.ImGui_EndTooltip(ctx)
        end
      end

      if si_max_overlap_enabled_retval and S.si_max_overlap_enabled then 
        if S.si_min_overlap > S.si_max_overlap then S.si_max_overlap = S.si_min_overlap end
      end

      if retval and S.si_min_overlap_enabled and S.si_max_overlap_enabled then
        if S.si_max_overlap < S.si_min_overlap then S.si_min_overlap = S.si_max_overlap end
      end

      if S.si_min_overlap_enabled and S.si_max_overlap_enabled then
          if S.si_max_overlap > 100 then S.si_max_overlap = 100 end
          if S.si_min_overlap < 0 then S.si_min_overlap = 0 end
      end

      return 178
end


function GUI_SearchPasses()
  reaper.ImGui_PopFont(ctx)
  reaper.ImGui_PushFont(ctx, font_spacer)
  reaper.ImGui_NewLine(ctx)
  reaper.ImGui_PopFont(ctx)
  reaper.ImGui_PushFont(ctx, font_body)
  reaper.ImGui_SetCursorPosX(ctx, 3);
  if reaper.ImGui_BeginChild(ctx, 'Spass Window', MAIN_WINDOW_WIDTH - 30, SPASS_WINDOW_HEIGHT, reaper.ImGui_ChildFlags_Border(),reaper.ImGui_WindowFlags_HorizontalScrollbar()) then

    spassWindow()
    reaper.ImGui_EndChild(ctx)
  end

  return 149

end


function GUI_ParameterSeparatorMacro()
  reaper.ImGui_PopFont(ctx)
  reaper.ImGui_PushFont(ctx, font_spacer)
  reaper.ImGui_NewLine(ctx)
  reaper.ImGui_Separator(ctx)
  reaper.ImGui_NewLine(ctx)
  reaper.ImGui_NewLine(ctx)
  reaper.ImGui_PopFont(ctx)
  reaper.ImGui_PushFont(ctx, font_header)
end


function mainWindow()

  local window_height_increment = 0

  reaper.ImGui_PushFont(ctx, font_body)

  reaper.ImGui_SetCursorPosX(ctx, 8)

  GUI_QuickMatchButton()

  reaper.ImGui_SameLine(ctx)

  GUI_MatchTargetButton()

  reaper.ImGui_SameLine(ctx)

  GUI_BuildCorpusButton()

  reaper.ImGui_SameLine(ctx);
  reaper.ImGui_Text(ctx, 'Segments: ' .. tostring(number_of_segments))

  reaper.ImGui_SameLine(ctx);
  if CONCATENATION_IN_PROGRESS or SEGMENTATION_IN_PROGRESS then
    drawSpinner(reaper.ImGui_GetCursorPosX(ctx) + 10 , reaper.ImGui_GetCursorPosY(ctx) + 4)
  end

  reaper.ImGui_SameLine(ctx);
  
  GUI_MinimizeButton()

  reaper.ImGui_SameLine(ctx);

  GUI_PreferencesButton()

  GUI_StatusRow()

  if MINIMIZED == false then

    reaper.ImGui_PushFont(ctx, font_spacer)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Separator(), reaper.ImGui_ColorConvertDouble4ToU32(0.7, 0.7, 0.7, 2))
    reaper.ImGui_Separator(ctx)
    reaper.ImGui_PopStyleColor(ctx)
    reaper.ImGui_PopFont(ctx)

    if reaper.ImGui_BeginChild(ctx, '##ParametersInvisibleWindow', (reaper.ImGui_GetContentRegionAvail(ctx)), CURRENT_WINDOW_HEIGHT - 116, nil, nil) then

      reaper.ImGui_PushFont(ctx, font_spacer)
      reaper.ImGui_NewLine(ctx)
      reaper.ImGui_NewLine(ctx)
      reaper.ImGui_NewLine(ctx)
      reaper.ImGui_PopFont(ctx)
      reaper.ImGui_PushFont(ctx, font_header)
      reaper.ImGui_SameLine(ctx);
      reaper.ImGui_SetCursorPosX(ctx, 0); -- the child has no padding: its left edge, as the other headers
      
      -- no third argument: p_visible = false means "do not display the header"
      if reaper.ImGui_CollapsingHeader(ctx, 'Target Sound File Parameters') then

        if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
          reaper.ImGui_SetTooltip(ctx, magtooltips.TARGET_SF_PARAMS_HEADER)
          if reaper.ImGui_BeginTooltip(ctx) then
            reaper.ImGui_EndTooltip(ctx)
          end
        end

          window_height_increment = window_height_increment + GUI_TargetSoundFilesParameters()
      else
        if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
          reaper.ImGui_SetTooltip(ctx, magtooltips.TARGET_SF_PARAMS_HEADER)
          if reaper.ImGui_BeginTooltip(ctx) then
            reaper.ImGui_EndTooltip(ctx)
          end
        end
      end

      GUI_ParameterSeparatorMacro()
    
      if reaper.ImGui_CollapsingHeader(ctx, 'Segmentation Arguments') then

        if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
          reaper.ImGui_SetTooltip(ctx, magtooltips.SEG_ARG_HEADER)
          if reaper.ImGui_BeginTooltip(ctx) then
            reaper.ImGui_EndTooltip(ctx)
          end
        end

         window_height_increment = window_height_increment + GUI_SegmentationArguments()
      else
        if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
          reaper.ImGui_SetTooltip(ctx, magtooltips.SEG_ARG_HEADER)
          if reaper.ImGui_BeginTooltip(ctx) then
            reaper.ImGui_EndTooltip(ctx)
          end
        end
      end

      GUI_ParameterSeparatorMacro()

      if reaper.ImGui_CollapsingHeader(ctx, 'Corpus Parameters') then

        if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
          reaper.ImGui_SetTooltip(ctx, magtooltips.CORPUS_PARAMS_HEADER)
          if reaper.ImGui_BeginTooltip(ctx) then
            reaper.ImGui_EndTooltip(ctx)
          end
        end

        window_height_increment = window_height_increment + GUI_CorpusParameters()
      else
        if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
          reaper.ImGui_SetTooltip(ctx, magtooltips.CORPUS_PARAMS_HEADER)
          if reaper.ImGui_BeginTooltip(ctx) then
            reaper.ImGui_EndTooltip(ctx)
          end
        end
      end

      GUI_ParameterSeparatorMacro()

      if reaper.ImGui_CollapsingHeader(ctx, 'Superimpose Parameters') then

        if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
          reaper.ImGui_SetTooltip(ctx, magtooltips.SUPERIMPOSE_PARAMS_HEADER)
          if reaper.ImGui_BeginTooltip(ctx) then
            reaper.ImGui_EndTooltip(ctx)
          end
        end

        window_height_increment = window_height_increment + GUI_SuperimposeParameters()
      else
        if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
          reaper.ImGui_SetTooltip(ctx, magtooltips.SUPERIMPOSE_PARAMS_HEADER)
          if reaper.ImGui_BeginTooltip(ctx) then
            reaper.ImGui_EndTooltip(ctx)
          end
        end
      end

      GUI_ParameterSeparatorMacro()

    if reaper.ImGui_CollapsingHeader(ctx, 'Search Passes') then

      if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
        reaper.ImGui_SetTooltip(ctx, magtooltips.SEARCH_PASS_HEADER)
        if reaper.ImGui_BeginTooltip(ctx) then
          reaper.ImGui_EndTooltip(ctx)
        end
      end

      window_height_increment = window_height_increment + GUI_SearchPasses()
    else
      if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled() |  reaper.ImGui_HoveredFlags_DelayNormal() | reaper.ImGui_HoveredFlags_NoSharedDelay())then
        reaper.ImGui_SetTooltip(ctx, magtooltips.SEARCH_PASS_HEADER)
        if reaper.ImGui_BeginTooltip(ctx) then
          reaper.ImGui_EndTooltip(ctx)
        end
      end
    end
      
      if MAIN_WINDOW_HEIGHT + window_height_increment > MAIN_WINDOW_MAX_HEIGHT then
        CURRENT_WINDOW_HEIGHT = MAIN_WINDOW_MAX_HEIGHT
      else
        CURRENT_WINDOW_HEIGHT = MAIN_WINDOW_HEIGHT + window_height_increment
      end
      reaper.ImGui_PopFont(ctx)
      reaper.ImGui_EndChild(ctx)
    end
  end
    reaper.ImGui_PopFont(ctx)
end


-- The corpus .txt files stay: they are the segmentation cache.
function onExit()
  cancelRun(true)
  save_params()
end


initReAG()
reaper.defer(loop)
reaper.atexit(onExit)