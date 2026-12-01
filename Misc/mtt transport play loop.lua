local clear_latches = 42025 -- Automation: Clear all track envelope latches
local copy_loop_points = 40622 -- Time selection: Move loop points to time selection
local play = 1007 -- Transport: Play
local stop = 1016 -- Transport: Stop
local max_natural_gap = 1.0

local function play_time_selection(start_time)
    reaper.SetEditCurPos(start_time, true, false)
    reaper.Main_OnCommand(clear_latches, 0)
    reaper.Main_OnCommand(copy_loop_points, 0)
    reaper.GetSetRepeat(1)
    reaper.Main_OnCommand(play, 0)
end

local start_time, end_time = reaper.GetSet_LoopTimeRange(false, false, 0, 0, false)
if start_time ~= end_time then
    play_time_selection(start_time)
    return
end

local spans = {}
for i = 0, reaper.CountSelectedMediaItems(0) - 1 do
    local item = reaper.GetSelectedMediaItem(0, i)
    local pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
    local len = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
    if len > 0 then spans[#spans + 1] = {start = pos, finish = pos + len} end
end
if #spans == 0 then return end

table.sort(spans, function(a, b) return a.start < b.start end)
local blocks = {}
for _, span in ipairs(spans) do
    local block = blocks[#blocks]
    if block and span.start - block.finish <= max_natural_gap then
        block.finish = math.max(block.finish, span.finish)
    else
        blocks[#blocks + 1] = span
    end
end

local native_loop = #blocks == 1
local repeat_before = reaper.GetSetRepeat(-1)
local loop_start, loop_end = reaper.GetSet_LoopTimeRange(false, true, 0, 0, false)

reaper.set_action_options(5) -- terminate on relaunch and set toggle on
reaper.atexit(function()
    if (reaper.GetPlayState() & 1) ~= 0 then reaper.Main_OnCommand(stop, 0) end
    if native_loop then
        reaper.GetSet_LoopTimeRange(true, false, start_time, end_time, false)
        reaper.GetSet_LoopTimeRange(true, true, loop_start, loop_end, false)
    end
    reaper.GetSetRepeat(repeat_before)
    reaper.set_action_options(8) -- set toggle off
end)

reaper.Main_OnCommand(stop, 0)
if native_loop then
    reaper.GetSet_LoopTimeRange(true, false, blocks[1].start, blocks[1].finish, false)
    play_time_selection(blocks[1].start)
else
    -- Native repeat must not wrap before the sequence can visit all blocks.
    reaper.SetEditCurPos(blocks[1].start, true, false)
    reaper.Main_OnCommand(clear_latches, 0)
    reaper.GetSetRepeat(0)
    reaper.Main_OnCommand(play, 0)
end

local block_idx = 1
local wrapping = false
local function run()
    if (reaper.GetPlayState() & 1) == 0 then return end
    if not native_loop then
        local pos = reaper.GetPlayPosition()
        if wrapping and pos < blocks[#blocks].finish then wrapping = false end
        -- After a backward seek, ignore the old position until the wrap takes effect.
        if not wrapping and pos >= blocks[block_idx].finish then
            local next_idx = block_idx % #blocks + 1
            wrapping = next_idx == 1
            block_idx = next_idx
            if wrapping or pos < blocks[block_idx].start then
                reaper.SetEditCurPos(blocks[block_idx].start, true, true)
            end
        end
    end
    reaper.defer(run)
end
reaper.defer(run)
