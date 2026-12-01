
local major_version = 0
local minor_version = 3

local name = 'Item Properties Randomiser ' .. tostring(major_version) .. '.' .. tostring(minor_version)

if not reaper.APIExists('ImGui_GetBuiltinPath') then
    reaper.MB('ReaImGui 0.10 is required (ReaPack: ReaTeam Extensions).', name, 0)
    return
end

local imgui_ok, imgui_error = pcall(function()
    dofile(reaper.ImGui_GetBuiltinPath() .. '/imgui.lua')('0.10')
end)
if not imgui_ok then
    reaper.MB('Could not load ReaImGui 0.10:\n' .. tostring(imgui_error), name, 0)
    return
end
local ctx = reaper.ImGui_CreateContext(name)

-- The shared MTT look (Lib/mtt_ui.lua, as FMOD Sync): needs ReaImGui's module form.
package.path = reaper.ImGui_GetBuiltinPath() .. '/?.lua;' .. package.path
local ImGui = require 'imgui' '0.10'
local script_path = debug.getinfo(1, 'S').source:match[[^@?(.*[\/])[^\/]-$]]
local function load_ui()
    local dir = script_path
    for _ = 0, 3 do -- beside the script (ReaPack), else Lib/ above it (repository)
        for _, p in ipairs({ dir .. 'mtt_ui.lua', dir .. 'Lib/mtt_ui.lua' }) do
            if reaper.file_exists(p) then return dofile(p) end
        end
        dir = dir .. '../'
    end
end
local UI = load_ui()
if not UI then
    reaper.MB('mtt_ui.lua is missing: reinstall the script from ReaPack.', name, 0)
    return
end
local ui = UI.new(ImGui, ctx)

-- Funzione EEL per i Vincoli delle Dimensioni della Finestra
local sizeConstraintsCallback = [=[
1 + 1
]=]

local EEL_DUMMY_FUNCTION = reaper.ImGui_CreateFunctionFromEEL(sizeConstraintsCallback)


local MAIN_WINDOW_WIDTH = 462
local MAIN_WINDOW_HEIGHT = 145

--- paramters
local rate = 0
--local rate_offset = 0

local volume = 0
--local volume_offset = 1

local pan = 0
--local pan_offset = 0

function SetButtonState(set)
  local _, _, sec, cmd = reaper.get_action_context()
  reaper.SetToggleCommandState(sec, cmd, set or 0)
  reaper.RefreshToolbar2(sec, cmd)
end

-- An edit of a slider writes at once; one undo entry is made when the slider
-- is let go (not one per frame of the drag).
local edited = false

function randomiseRate()
    local retval, v = reaper.ImGui_SliderDouble(ctx, "Rate", rate, 0, 2)

    if retval then

        rate = v
        edited = true

        local selected_items = {}
        reaper.Main_OnCommand(40652, 0) -- reset playrate to 1.0

        local last = reaper.CountSelectedMediaItems(0) - 1
        for i = 0, last do
            selected_items[i] = reaper.GetSelectedMediaItem(0, i)
        end

        for i = 0, last do
            reaper.SetMediaItemSelected(selected_items[i], false)
        end

        -- Keep native steps and selection order: the actions also resize the item.
        local run_command = reaper.Main_OnCommand
        for i = 0, last do
            local how_many_cycles = (math.random() * 100) * rate
            local command = math.random(0, 1) == 0 and 40520 or 40519 -- decrease/increase rate by 10 cents
            local item = selected_items[i]

            reaper.SetMediaItemSelected(item, true)
            for j = 1, how_many_cycles do
                run_command(command, 0)
            end
            reaper.SetMediaItemSelected(item, false)
        end

        for i = 0, last do
            reaper.SetMediaItemSelected(selected_items[i], true)
        end

        reaper.UpdateArrange()
        --reaper.ShowConsoleMsg("\n")
    end
end

function randomiseVolume()

    local retval, v = reaper.ImGui_SliderDouble(ctx, "Volume", volume, 0, 1)

    if retval then

        volume = v
        edited = true

        for i = 0, reaper.CountSelectedMediaItems(0) - 1, 1 do

            local take = reaper.GetActiveTake(reaper.GetSelectedMediaItem(0, i))
            local new_volume = math.max((((math.random() * 3) - 2) * volume) + 1, 0.001)

            if take then reaper.SetMediaItemTakeInfo_Value(take, "D_VOL", new_volume) end

        end

        reaper.UpdateArrange()
    end
end

function randomisePan()
    local retval, v = reaper.ImGui_SliderDouble(ctx, "Pan", pan, 0, 1)

    if retval then

        pan = v
        edited = true

        for i = 0, reaper.CountSelectedMediaItems(0) - 1, 1 do

            local take = reaper.GetActiveTake(reaper.GetSelectedMediaItem(0, i))
            local new_pan = (math.random() * 2 - 1) * pan

            if take then reaper.SetMediaItemTakeInfo_Value(take, "D_PAN", new_pan) end

        end

        reaper.UpdateArrange()
    end
end

function mainWindow()

    local no_selection = reaper.CountSelectedMediaItems(0) == 0
    if no_selection then reaper.ImGui_BeginDisabled(ctx) end

    randomiseVolume()
    randomiseRate()
    randomisePan()

    if no_selection then reaper.ImGui_EndDisabled(ctx) end

    if edited and not reaper.ImGui_IsAnyItemActive(ctx) then
        reaper.Undo_OnStateChangeEx('Randomise item properties', -1, -1)
        edited = false
    end

end

function onExit()
    SetButtonState(0)
end

function loop()

    ui.push()

    reaper.ImGui_SetNextWindowSizeConstraints(ctx, MAIN_WINDOW_WIDTH, MAIN_WINDOW_HEIGHT, MAIN_WINDOW_WIDTH, MAIN_WINDOW_HEIGHT, EEL_DUMMY_FUNCTION)

    local flags =  
          reaper.ImGui_WindowFlags_NoCollapse()
        | reaper.ImGui_WindowFlags_NoScrollbar()
        | reaper.ImGui_WindowFlags_NoScrollWithMouse()
        | reaper.ImGui_WindowFlags_NoDocking()

    local mw_visible, mw_open = reaper.ImGui_Begin(ctx, name, true, flags)

    if mw_visible then
          
      mainWindow()

      reaper.ImGui_End(ctx)
  
    end

    ui.pop()

    if mw_open then
        reaper.defer(loop)
    end

end


SetButtonState(1)
reaper.atexit(onExit)
reaper.defer(loop)