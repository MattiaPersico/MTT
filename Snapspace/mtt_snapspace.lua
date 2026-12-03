
--[[
This script was created by Mattia Persico in 2024.
It uses a dependency originally developed by David Ng (2010) and Steve J. Fortune (1987)
and modified by Mattia Persico (2024), which is under the MIT license.
This dependency is used to calculate the Voronoi diagram.
For information about the MIT-licensed dependency, refer to the file voronoi.lua.
]]


local major_version = 0
local minor_version = 65

local name = 'Snapspace ' .. tostring(major_version) .. '.' .. tostring(minor_version)

if not reaper.APIExists('ImGui_GetBuiltinPath') then
    reaper.MB('ReaImGui is required (ReaPack: ReaTeam Extensions).', name, 0)
    return
end

local ON_SPACEBAR_PRESSED = '40044' --'_4d1cade28fdc481a931786c4bb44c78d'
local ON_SHIFT_SPACEBAR_PRESSED = '' --'_b254db4208aa487c98dc725e435e531c'
local ON_CMD_S_PRESSED = '40026'

local PREF_WINDOW_WIDTH = 350
local PREF_WINDOW_HEIGHT = 745

local MAX_MAIN_WINDOW_WIDTH = 600
local MAX_MAIN_WINDOW_HEIGHT = 600

local MAIN_WINDOW_WIDTH = 500
local MAIN_WINDOW_HEIGHT = 500

local WIDTH_OFFSET = 12
local HEIGHT_OFFSET = 67

local ACTION_WINDOW_WIDTH = MAIN_WINDOW_WIDTH - WIDTH_OFFSET
local ACTION_WINDOW_HEIGHT = MAIN_WINDOW_HEIGHT - HEIGHT_OFFSET

local IGNORE_PARAMS_PRE_SAVE_STRING = 'midi'
local IGNORE_PARAMS_POST_SAVE_STRING = ''
local IGNORE_FXs_PRE_SAVE_STRING = ''
local IGNORE_FXs_POST_SAVE_STRING = ''
local IGNORE_TRACKS_PRE_SAVE_STRING = ''
local IGNORE_TRACKS_POST_SAVE_STRING = ''

local LINK_TO_CONTROLLER = false
local CONTROL_TRACK = nil
local CONTROL_FX_INDEX = nil
local isDragStartedInActionWindow = false

local ENABLE_WINDOW_RESIZE = true

local INTERPOLATION_MODE = 0

local main_window_width = MAIN_WINDOW_WIDTH -- current values during loop
local main_window_height = MAIN_WINDOW_HEIGHT -- current values during loop

local colorPickerWindowState = false

local OS = reaper.GetOS()

---------------------------------------------------------------------------------- OSC INTEGRATION ----------------------------------------------------------------------------------

-- @noindex
-- Load the socket module

local extension 
if OS:match('Win') then
  extension = 'dll'
else -- Linux and Macos
  extension = 'so'
end

local info = debug.getinfo(1, 'S');
local script_path = info.source:match[[^@?(.*[\/])[^\/]-$]];
package.cpath = package.cpath .. ";" .. script_path .. "/socket module/?."..extension  -- Add current folder/socket module for looking at .dll (need for loading basic luasocket)
package.path = package.path .. ";" .. script_path .. "/socket module/?.lua" -- Add current folder/socket module for looking at .lua ( Only need for loading the other functions packages lua osc.lua, url.lua etc... You can change those files path and update this line)ssssssssssssssssssssssssssssssssssss
socket = require('socket.core')
osc = require('osc')
udp = socket.udp()

local DEVICE_IP = ""
local DEVICE_PORT = 0
local OSC_INITIALISED = false

local OSC_MESSAGE_X = 'Snapspace_x'
local OSC_MESSAGE_Y = 'Snapspace_y'
local OSC_MESSAGE_TOUCH = 'Snapspace_Touch'

local osc_x, osc_y = 0,0
local osc_touch = false


function init_osc(ip, port)

        if udp then udp:close() end -- a project switch calls this again: the old socket would keep the port bound
        udp = socket.udp()
        udp:setsockname(ip,port) -- Set IP and PORT
        udp:settimeout(0.0001) -- Dont forget to set a low timeout! udp:receive block until have a message or timeout. values like (1) will make REAPER laggy.
        return true
end

function read_osc()
    for address, values in osc.enumReceive(udp) do
      if address == OSC_MESSAGE_X then
        osc_x = values[1]
        end
      if address == OSC_MESSAGE_Y then
        osc_y = 1 - values[1]
        end
      if address == OSC_MESSAGE_TOUCH then
        if values[1] == 0 then osc_touch = false else osc_touch = true end
        end
    end
end

---------------------------------------------------------------------------------- OSC INTEGRATION ----------------------------------------------------------------------------------

function ensureGlobalSettings()
    nomeFile = reaper.GetResourcePath() .. '/Scripts/MTT_Scripts/Snapspace/snapspace_global_settings'
    local path = string.match(nomeFile, "(.+)/[^/]*$")
    if path then
        -- Usa virgolette per gestire i percorsi con spazi su macOS
        if OS == "OSX32" or OS == "OSX64" or OS == "macOS-arm64" then
            os.execute("mkdir -p \"" .. path .. "\"")
        else
            os.execute("mkdir \"" .. path .. "\"")
        end
    end

    local file = io.open(nomeFile, "r")

    if file then
        file:close()
    else
        file = io.open(nomeFile, "w")
        if file then

            file:write("IGNORE_PARAMS_PRE_SAVE_STRING = " .. string.format("%q", IGNORE_PARAMS_PRE_SAVE_STRING) .. "\n")
            file:write("IGNORE_FXs_PRE_SAVE_STRING = " .. string.format("%q", IGNORE_FXs_PRE_SAVE_STRING) .. "\n")
            file:write("IGNORE_TRACKS_PRE_SAVE_STRING = " .. string.format("%q", IGNORE_TRACKS_PRE_SAVE_STRING) .. "\n")
            file:write("INTERPOLATION_MODE = " .. string.format("%q", INTERPOLATION_MODE) .. "\n")
            file:write("ON_SPACEBAR_PRESSED = " .. string.format("%q", ON_SPACEBAR_PRESSED) .. "\n")
            file:write("ON_SHIFT_SPACEBAR_PRESSED = " .. string.format("%q", ON_SHIFT_SPACEBAR_PRESSED) .. "\n")
            file:write("ON_CMD_S_PRESSED = " .. string.format("%q", ON_CMD_S_PRESSED) .. "\n")
            file:write("DEVICE_IP = " .. string.format("%q", DEVICE_IP) .. "\n")
            file:write("DEVICE_PORT = " .. string.format("%q", DEVICE_PORT) .. "\n")
            file:write("OSC_MESSAGE_X = " .. string.format("%q", OSC_MESSAGE_X) .. "\n")
            file:write("OSC_MESSAGE_Y = " .. string.format("%q", OSC_MESSAGE_Y) .. "\n")
            file:write("OSC_MESSAGE_TOUCH = " .. string.format("%q", OSC_MESSAGE_TOUCH) .. "\n")

            file:close()
        else
            print("Errore nella creazione del file")
        end
    end

    return nomeFile
end

if reaper.file_exists(reaper.GetResourcePath() .. "/Scripts/MTT/Snapspace/voronoi.lua") then
    dofile(reaper.GetResourcePath() .. "/Scripts/MTT/Snapspace/voronoi.lua")
else
    dofile(reaper.GetResourcePath() .. "/Scripts/MTT_Scripts/Snapspace/voronoi.lua")
end



local GLOBAL_SETTINGS = ensureGlobalSettings()

-- Funzione EEL per i Vincoli delle Dimensioni della Finestra
local sizeConstraintsCallback = [=[
1 + 1
]=]

local EEL_DUMMY_FUNCTION = reaper.ImGui_CreateFunctionFromEEL(sizeConstraintsCallback)

local CONTROLLER = [=[
desc:mtt_snapspace_controller

slider1: 0.5 <0,1,0.0001>mtt_mc_x_pos
slider2: 0.5 <0,1,0.0001>mtt_mc_y_pos
    
@init
    cursor_x = slider1 * gfx_w;
    cursor_y = slider2 * gfx_h;
]=]


-- ReaImGui's own copy of the 0.10 shim (the ReaTeam path exists only with a
-- ReaPack install of ReaImGui)
dofile(reaper.ImGui_GetBuiltinPath() .. '/imgui.lua')('0.10')
local ctx = reaper.ImGui_CreateContext(name)
-- Attached: an object not used for a frame is destroyed, and full screen skips the
-- size constraints (Snapspace crashed leaving it: "expected a valid ImGui_Function*").
reaper.ImGui_Attach(ctx, EEL_DUMMY_FUNCTION)

--[[ if OS:match('Win') then
  --
else -- Linux and Macos
  reaper.ImGui_SetConfigVar(ctx, reaper.ImGui_ConfigVar_MacOSXBehaviors(), true)
end ]]

-- The shared MTT look (Lib/mtt_ui.lua, as FMOD Sync). Text stays at the sizes
-- the windows were laid out for (13, 11 for the small labels); a size-1 font
-- still makes the thin spacer lines between the preferences' sections.
package.path = reaper.ImGui_GetBuiltinPath() .. '/?.lua;' .. package.path
local ImGui = require 'imgui' '0.10'
local ui_script_path = debug.getinfo(1, 'S').source:match[[^@?(.*[\/])[^\/]-$]]
local function load_lib(file)
    local dir = ui_script_path
    for _ = 0, 3 do -- beside the script (ReaPack), else Lib/ above it (repository)
        for _, p in ipairs({ dir .. file, dir .. 'Lib/' .. file }) do
            if reaper.file_exists(p) then return dofile(p) end
        end
        dir = dir .. '../'
    end
end
local UI = load_lib('mtt_ui.lua')
local FS = load_lib('mtt_fullscreen.lua')
if not UI or not FS then
    reaper.MB('mtt_ui.lua or mtt_fullscreen.lua is missing: reinstall Snapspace from ReaPack.', name, 0)
    return
end
local FONT_SIZE = 13
local SMALL_FONT_SIZE = 11
local SPACER_FONT_SIZE = 1
local HELP_MARGIN = 9 -- px between the help text and the canvas's left and bottom edges
-- ImGui's default spacing: this window's layout (sizes, offsets) was
-- computed with it; the shared paddings pushed it against the edges.
local ui = UI.new(ImGui, ctx, { font_size = FONT_SIZE,
  vars = { [ImGui.StyleVar_WindowPadding] = { 8, 8 }, [ImGui.StyleVar_ItemSpacing] = { 8, 4 },
  [ImGui.StyleVar_FramePadding] = { 4, 3 } } })
local fullscreen = FS.new(ImGui, ctx, ui.tip)

-- ICONS BEGIN
local ICON_SCALE = 0.8 -- drawn size of the camera, trash and link icons in their box
-- Toolbar icons: line drawings on a 24 x 24 grid (the proportions of the
-- Lucide set: camera, trash-2, link-2), one stroke width for all (1 px, as the gear),
-- scaled to the s x s box at (x, y), in the colour given.
local function icon_grid(x, y, s)
    local k = s / 24
    local function P(gx, gy) return x + gx * k, y + gy * k end
    return P, k, 1 -- 1 px, as FMOD Sync's gear
end

local function stroke_poly(dl, P, pts, col, w, closed)
    reaper.ImGui_DrawList_PathClear(dl)
    for _, p in ipairs(pts) do reaper.ImGui_DrawList_PathLineTo(dl, P(p[1], p[2])) end
    reaper.ImGui_DrawList_PathStroke(dl, col, closed and reaper.ImGui_DrawFlags_Closed() or 0, w)
end

local function paint_camera(dl, x, y, s, col)
    local P, k, w = icon_grid(x, y, s)
    stroke_poly(dl, P, { {2, 8}, {7, 8}, {9, 5}, {15, 5}, {17, 8}, {22, 8}, {22, 19}, {2, 19} }, col, w, true)
    local cx, cy = P(12, 13)
    reaper.ImGui_DrawList_AddCircle(dl, cx, cy, 3.5 * k, col, 0, w)
end

local function paint_trash(dl, x, y, s, col)
    local P, k, w = icon_grid(x, y, s)
    stroke_poly(dl, P, { {3, 6}, {21, 6} }, col, w)
    stroke_poly(dl, P, { {8, 6}, {8, 3}, {16, 3}, {16, 6} }, col, w)
    stroke_poly(dl, P, { {5, 6}, {6, 21}, {18, 21}, {19, 6} }, col, w)
    stroke_poly(dl, P, { {10, 11}, {10, 17} }, col, w)
    stroke_poly(dl, P, { {14, 11}, {14, 17} }, col, w)
end

-- Two open half-rings joined by a bar (link-2).
local function paint_link(dl, x, y, s, col)
    local P, k, w = icon_grid(x, y, s)
    local lx, ly = P(7, 12)
    reaper.ImGui_DrawList_PathClear(dl)
    reaper.ImGui_DrawList_PathLineTo(dl, P(9, 17))
    reaper.ImGui_DrawList_PathArcTo(dl, lx, ly, 5 * k, math.pi / 2, math.pi * 3 / 2, 12)
    reaper.ImGui_DrawList_PathLineTo(dl, P(9, 7))
    reaper.ImGui_DrawList_PathStroke(dl, col, 0, w)
    local rx, ry = P(17, 12)
    reaper.ImGui_DrawList_PathClear(dl)
    reaper.ImGui_DrawList_PathLineTo(dl, P(15, 7))
    reaper.ImGui_DrawList_PathArcTo(dl, rx, ry, 5 * k, -math.pi / 2, math.pi / 2, 12)
    reaper.ImGui_DrawList_PathLineTo(dl, P(15, 17))
    reaper.ImGui_DrawList_PathStroke(dl, col, 0, w)
    stroke_poly(dl, P, { {8, 12}, {16, 12} }, col, w)
end

-- Six-tooth gear in a 1 px outline: mtt_FmodSync's paint_gear, same proportions
-- (the user's choice, 2026-12-02: "il cog stessa forma di FMODSync").
local function paint_gear(dl, x, y, h, col)
    local TEETH = 6
    local cx, cy = math.floor(x + h / 2) + 0.5, math.floor(y + h / 2) + 0.5
    local r_out, r_in, r_hole = h * 0.27, h * 0.20, h * 0.093
    local pitch = 2 * math.pi / TEETH
    reaper.ImGui_DrawList_PathClear(dl)
    for i = 0, TEETH - 1 do
        local a = i * pitch - math.pi / 2
        for _, p in ipairs({ { a - pitch * 0.21, r_in }, { a - pitch * 0.11, r_out },
                             { a + pitch * 0.11, r_out }, { a + pitch * 0.21, r_in } }) do
            reaper.ImGui_DrawList_PathLineTo(dl, cx + math.cos(p[1]) * p[2], cy + math.sin(p[1]) * p[2])
        end
    end
    reaper.ImGui_DrawList_PathStroke(dl, col, reaper.ImGui_DrawFlags_Closed(), 1)
    reaper.ImGui_DrawList_AddCircle(dl, cx, cy, r_hole, col, 0, 1)
end
-- ICONS END

local grouped_parameters = {}
local points_list = {}
local snapshot_list = {}
local balls = {}

local ball_default_color = reaper.ImGui_ColorConvertDouble4ToU32(1,1,1, 1)

--local is_new_value,filename,sectionID,cmdID,mode,resolution,val,contextstr = reaper.get_action_context()

local fx_snapshot = {
    guid = 0,
    param_list = {},
    param_index_list = {}
}

function fx_snapshot:new(guid)
    local instance = setmetatable({}, {__index = self})
    instance.param_list = {}
    instance.guid = guid or 0
    instance.param_index_list = {}
    return instance
end

local track_snapshot = {
    guid = 0,
    fx_list = {}
}

function track_snapshot:new(guid)
    local instance = setmetatable({}, {__index = self})
    instance.fx_list = {}
    instance.guid = guid or 0
    return instance
end

local proj_snapshot = {
    x = 0,
    y = 0,
    name,
    track_list = {},
    color = reaper.ImGui_ColorConvertDouble4ToU32(0.5, 0.5, 0.5, 0.2),
    assigned = false,
    range = 0.5
}

function proj_snapshot:new(x, y, name, color, range)
    local instance = setmetatable({}, {__index = self})
    instance.x = x or 0
    instance.y = y or 0
    instance.name = name
    instance.track_list = {}
    instance.color = color or reaper.ImGui_ColorConvertDouble4ToU32(math.random(), math.random(), math.random(), math.random())
    instance.assigned = false
    instance.range = range or 0.5
    return instance
end

local parameter = {
    track = nil,
    fx_index = nil,
    param_list_index = nil,
    param_value = nil,
    snap_index = nil
}

function parameter:new(track, fx_index, param_list_index, param_value, snap_index)
    local instance = setmetatable({}, {__index = self})
    instance.track = track or nil
    instance.fx_index = fx_index or nil
    instance.param_list_index = param_list_index or nil
    instance.param_value = param_value or nil
    instance.snap_index = snap_index or nil
    return instance
end


LAST_TOUCHED_BUTTON_INDEX = nil

DRAG_X = 0
DRAG_Y = 0

-- Variabili per lo smoothing
local smoothing = 5
local smoothing_max_value = 20
local smoothing_fader_value = 0.3
local range_fader_value = 0.5
local targetX, targetY = 0, 0 -- Coordinate target
local lastUpdateTime = reaper.time_precise()
local needToInitSmoothing = true
local CURRENT_DRAG_X = 0
local CURRENT_DRAG_Y = 0

local is_name_edited = false
local preferencesWindowState = false

local PROJECT_NAME = reaper.GetProjectName(0)
local PROJECT_PATH = reaper.GetProjectPath(0)

local need_to_save = false
local isInterpolating = false
local DRAGGING_BALL = nil
local quit = false
local PLAY_STATE = false

local needToUpdateVoronoi = true

function serializeSnapshots(obj)
    local luaType = type(obj)
    if luaType == "number" or luaType == "boolean" then
        return tostring(obj)
    elseif luaType == "string" then
        return string.format("%q", obj)
    elseif luaType == "table" then
        local isList = true
        local elements = {}
        for k, v in pairs(obj) do
            if type(k) ~= "number" then isList = false end -- Semplice verifica per distinguere le liste dalle mappe
            local serializedValue = serializeSnapshots(v)
            if isList then
                table.insert(elements, serializedValue)
            else
                local key = type(k) == "string" and string.format("%q", k) or tostring(k)
                table.insert(elements, "[" .. key .. "] = " .. serializedValue)
            end
        end
        if isList then
            return "{" .. table.concat(elements, ", ") .. "}"
        else
            return "{ " .. table.concat(elements, ", ") .. " }"
        end
    else
        return "\"[unsupported type]\""
    end
end

function saveToFile(filePath, data)
    local file, err = io.open(filePath, "w") -- Apre il file in modalità scrittura
    if file then

        file:write("IGNORE_PARAMS_POST_SAVE_STRING = " .. string.format("%q", IGNORE_PARAMS_POST_SAVE_STRING) .. "\n")
        file:write("IGNORE_FXs_POST_SAVE_STRING = " .. string.format("%q", IGNORE_FXs_POST_SAVE_STRING) .. "\n")
        file:write("IGNORE_TRACKS_POST_SAVE_STRING = " .. string.format("%q", IGNORE_TRACKS_POST_SAVE_STRING) .. "\n")
        file:write("LINK_TO_CONTROLLER = " .. string.format("%q", LINK_TO_CONTROLLER) .. "\n")
        file:write(data) -- Scrive i dati serializzati nel file
        file:close() -- Chiude il file
    end

    local file, err = io.open(GLOBAL_SETTINGS, "w") -- Apre il file in modalità scrittura
    if file then
        
        file:write("IGNORE_PARAMS_PRE_SAVE_STRING = " .. string.format("%q", IGNORE_PARAMS_PRE_SAVE_STRING) .. "\n")
        file:write("IGNORE_FXs_PRE_SAVE_STRING = " .. string.format("%q", IGNORE_FXs_PRE_SAVE_STRING) .. "\n")
        file:write("IGNORE_TRACKS_PRE_SAVE_STRING = " .. string.format("%q", IGNORE_TRACKS_PRE_SAVE_STRING) .. "\n")
        file:write("INTERPOLATION_MODE = " .. string.format("%q", INTERPOLATION_MODE) .. "\n")
        file:write("ON_SPACEBAR_PRESSED = " .. string.format("%q", ON_SPACEBAR_PRESSED) .. "\n")
        file:write("ON_SHIFT_SPACEBAR_PRESSED = " .. string.format("%q", ON_SHIFT_SPACEBAR_PRESSED) .. "\n")
        file:write("ON_CMD_S_PRESSED = " .. string.format("%q", ON_CMD_S_PRESSED) .. "\n")
        file:write("DEVICE_IP = " .. string.format("%q", DEVICE_IP) .. "\n")
        file:write("DEVICE_PORT = " .. string.format("%q", DEVICE_PORT) .. "\n")
        file:write("OSC_MESSAGE_X = " .. string.format("%q", OSC_MESSAGE_X) .. "\n")
        file:write("OSC_MESSAGE_Y = " .. string.format("%q", OSC_MESSAGE_Y) .. "\n")
        file:write("OSC_MESSAGE_TOUCH = " .. string.format("%q", OSC_MESSAGE_TOUCH) .. "\n")

        
        file:close() -- Chiude il file
    end
end

function writeSnapshotsToFile(filename)
    local data = serializeSnapshots(snapshot_list)
    saveToFile(filename, data)
end

function loadFromFile(filename)

    local ignoreParamsPostSaveString = ''
    local ignorePostSaveFxsString = ''
    local ignorePostSaveTracksString = ''
    local linkToControllerBool = false
    local data = nil

    local ignoreParamsPreSaveString = 'midi'
    local ignorePreSaveFxsString = ''
    local ignorePreSaveTracksString = ''
    local interpolationModeInt = 0

    local device_ip_string = ""
    local device_port_int = 0
    local osc_message_x_string = ""
    local osc_message_y_string = ""
    local osc_message_touch_string = ""

    local onSpacebarPressedString, onShiftSpacebarPressedString, onCmdSPressedString

    local local_settings, err = io.open(filename, "r")
    
    if local_settings then
        local ignoreParamsPostSave = local_settings:read("*l") -- Legge la prima linea che contiene IGNORE_PARAMS_PRE_SAVE_STRING
        local ignorePostSaveFxs = local_settings:read("*l") -- Legge la prima linea che contiene IGNORE_PARAMS_PRE_SAVE_STRING
        local ignorePostSaveTracks = local_settings:read("*l") -- Legge la prima linea che contiene IGNORE_PARAMS_PRE_SAVE_STRING
        local linkToController = local_settings:read("*l")
        
        if ignoreParamsPostSave then
            ignoreParamsPostSaveString = ignoreParamsPostSave:match("^IGNORE_PARAMS_POST_SAVE_STRING = (.+)$")
            if ignoreParamsPostSaveString then
                ignoreParamsPostSaveString = load("return " .. ignoreParamsPostSaveString)()
            end
        end

        if ignorePostSaveFxs then
            ignorePostSaveFxsString = ignorePostSaveFxs:match("^IGNORE_FXs_POST_SAVE_STRING = (.+)$")
            if ignorePostSaveFxsString then
                ignorePostSaveFxsString = load("return " .. ignorePostSaveFxsString)()
            end
        end

        if ignorePostSaveTracks then
            ignorePostSaveTracksString = ignorePostSaveTracks:match("^IGNORE_TRACKS_POST_SAVE_STRING = (.+)$")
            if ignorePostSaveTracksString then
                ignorePostSaveTracksString = load("return " .. ignorePostSaveTracksString)()
            end
        end

        if linkToController then
            linkToControllerBool = linkToController:match("^LINK_TO_CONTROLLER = (.+)$")
            if linkToControllerBool then
                linkToControllerBool = load("return " .. linkToControllerBool)()
            end
        end

        local dataString = local_settings:read("*a") -- Legge il resto del file per i dati serializzati

        local dataFunction = load("return " .. dataString)

        -- an unreadable save loads as an empty snapshot list
        if dataFunction then
            local ok, result = pcall(dataFunction)
            if ok and type(result) == 'table' then data = result end
        end

        local_settings:close()
    end

    local global_settings, err = io.open(GLOBAL_SETTINGS, "r")
    if global_settings then
        local ignoreParamsPreSave = global_settings:read("*l") -- Legge la prima linea che contiene IGNORE_PARAMS_PRE_SAVE_STRING
        local ignorePreSaveFxs = global_settings:read("*l") -- Legge la prima linea che contiene IGNORE_PARAMS_PRE_SAVE_STRING
        local ignorePreSaveTracks = global_settings:read("*l") -- Legge la prima linea che contiene IGNORE_PARAMS_PRE_SAVE_STRING
        local interpMode = global_settings:read("*l")
        local onSpacebarPressed = global_settings:read("*l")
        local onShiftSpacebarPressed = global_settings:read("*l")
        local onCmdSPressed = global_settings:read("*l")
        local device_ip = global_settings:read("*l")
        local device_port = global_settings:read("*l")
        local osc_message_x = global_settings:read("*l")
        local osc_message_y = global_settings:read("*l")
        local osc_message_touch = global_settings:read("*l")
        
        global_settings:close()
    
        if ignoreParamsPreSave then
            ignoreParamsPreSaveString = ignoreParamsPreSave:match("^IGNORE_PARAMS_PRE_SAVE_STRING = (.+)$")
            if ignoreParamsPreSaveString then
                ignoreParamsPreSaveString = load("return " .. ignoreParamsPreSaveString)()
            end
        end
        
        if ignorePreSaveFxs then
            ignorePreSaveFxsString = ignorePreSaveFxs:match("^IGNORE_FXs_PRE_SAVE_STRING = (.+)$")
            if ignorePreSaveFxsString then
                ignorePreSaveFxsString = load("return " .. ignorePreSaveFxsString)()
            end
        end
        
        if ignorePreSaveTracks then
            ignorePreSaveTracksString = ignorePreSaveTracks:match("^IGNORE_TRACKS_PRE_SAVE_STRING = (.+)$")
            if ignorePreSaveTracksString then
                ignorePreSaveTracksString = load("return " .. ignorePreSaveTracksString)()
            end
        end

        if interpMode then
            interpolationModeInt = interpMode:match("^INTERPOLATION_MODE = (.+)$")
            if interpolationModeInt then
                interpolationModeInt = load("return " .. interpolationModeInt)()
            end
        end

        if onSpacebarPressed then
            onSpacebarPressedString = onSpacebarPressed:match("^ON_SPACEBAR_PRESSED = (.+)$")
            if onSpacebarPressedString then
                onSpacebarPressedString = load("return " .. onSpacebarPressedString)()
                if onSpacebarPressedString == '' then onSpacebarPressedString = '40044' end
            end
        end

        if onShiftSpacebarPressed then
            onShiftSpacebarPressedString = onShiftSpacebarPressed:match("^ON_SHIFT_SPACEBAR_PRESSED = (.+)$")
            if onShiftSpacebarPressedString then
                onShiftSpacebarPressedString = load("return " .. onShiftSpacebarPressedString)()
            end
        end

        if onCmdSPressed then
            onCmdSPressedString = onCmdSPressed:match("^ON_CMD_S_PRESSED = (.+)$") 
            if onCmdSPressedString then
                onCmdSPressedString = load("return " .. onCmdSPressedString)()
                if onCmdSPressedString == '' then onCmdSPressedString = '40026' end
            end
        end

        if device_ip then
            device_ip_string = device_ip:match("^DEVICE_IP = (.+)$")
            if device_ip_string then
                device_ip_string = load("return " .. device_ip_string)()
            end
        end

        if device_port then
            device_port_int = device_port:match("^DEVICE_PORT = (.+)$") 
            if device_port_int then
                device_port_int = load("return " .. device_port_int)()
            end
        end

        if osc_message_x then
            osc_message_x_string = osc_message_x:match("^OSC_MESSAGE_X = (.+)$")
            if osc_message_x_string then
                osc_message_x_string = load("return " .. osc_message_x_string)()
            end
        end

        if osc_message_y then
            osc_message_y_string = osc_message_y:match("^OSC_MESSAGE_Y = (.+)$")
            if osc_message_y_string then
                osc_message_y_string = load("return " .. osc_message_y_string)()
            end
        end

        if osc_message_touch then
            osc_message_touch_string = osc_message_touch:match("^OSC_MESSAGE_TOUCH = (.+)$")
            if osc_message_touch_string then
                osc_message_touch_string = load("return " .. osc_message_touch_string)()
            end
        end
    end

    if not ignoreParamsPreSaveString then ignoreParamsPreSaveString = 'midi' end
    if not ignoreParamsPostSaveString then ignoreParamsPostSaveString = '' end
    if not ignorePreSaveFxsString then ignorePreSaveFxsString = '' end
    if not ignorePostSaveFxsString then ignorePostSaveFxsString = '' end
    if not ignorePreSaveTracksString then ignorePreSaveTracksString = '' end
    if not ignorePostSaveTracksString then ignorePostSaveTracksString = '' end
    if not linkToControllerBool then linkToControllerBool = false end
    if not interpolationModeInt then interpolationModeInt = 0 end
    if not onSpacebarPressedString then onSpacebarPressedString = '40044' end
    if not onShiftSpacebarPressedString then onShiftSpacebarPressedString = '' end
    if not onCmdSPressedString then onCmdSPressedString = '40026' end
    if not device_ip_string then device_ip_string = '' end
    if not device_port_int then device_port_int = 0 end
    if not osc_message_x_string then osc_message_x_string = 'Snapspace_x' end
    if not osc_message_y_string then osc_message_y_string = 'Snapspace_y' end
    if not osc_message_touch_string then osc_message_touch_string = 'Snapspace_Touch' end

    return data, ignoreParamsPreSaveString, ignoreParamsPostSaveString, ignorePreSaveFxsString, ignorePostSaveFxsString, ignorePreSaveTracksString, ignorePostSaveTracksString, linkToControllerBool, interpolationModeInt, onSpacebarPressedString, onShiftSpacebarPressedString, onCmdSPressedString, device_ip_string, device_port_int, osc_message_x_string, osc_message_y_string, osc_message_touch_string
end

function GetNormalizedMousePosition()
    local mouseX, mouseY = GetMouseCursorPositionInWindow() -- Usa la tua funzione esistente
    local normalizedX = mouseX / ACTION_WINDOW_WIDTH
    local normalizedY = mouseY / ACTION_WINDOW_HEIGHT
    return normalizedX, normalizedY
end

function gui_loop()

    ui.push()

    -- full screen sets its own size: the 900 x 900 limit would clamp it
    if not fullscreen.on('main') then
        reaper.ImGui_SetNextWindowSizeConstraints(ctx, MAX_MAIN_WINDOW_WIDTH, MAX_MAIN_WINDOW_HEIGHT, 900, 900, EEL_DUMMY_FUNCTION)
    end
    local fs_flags = fullscreen.prepare('main')

    local flags

    if ENABLE_WINDOW_RESIZE then
        flags =  
          reaper.ImGui_WindowFlags_NoCollapse()
        | reaper.ImGui_WindowFlags_NoScrollbar()
        | reaper.ImGui_WindowFlags_NoScrollWithMouse()
        | reaper.ImGui_WindowFlags_NoDocking()  
    else
        flags = 
          reaper.ImGui_WindowFlags_NoResize() 
        | reaper.ImGui_WindowFlags_NoCollapse()
        | reaper.ImGui_WindowFlags_NoScrollbar()
        | reaper.ImGui_WindowFlags_NoScrollWithMouse()
        | reaper.ImGui_WindowFlags_NoMove()
        | reaper.ImGui_WindowFlags_NoDocking() 
    end
    
    local mw_visible, mw_open = reaper.ImGui_Begin(ctx, name .. '  -  ' .. string.gsub(PROJECT_NAME, '.RPP', ""), true, flags | fs_flags)
    if mw_visible then
        fullscreen.title_button('main')
        fullscreen.title_double_click('main')
    end

    MAIN_WINDOW_WIDTH, MAIN_WINDOW_HEIGHT = reaper.ImGui_GetWindowSize(ctx)
    ACTION_WINDOW_WIDTH = MAIN_WINDOW_WIDTH - WIDTH_OFFSET
    ACTION_WINDOW_HEIGHT = MAIN_WINDOW_HEIGHT - HEIGHT_OFFSET
    
    main_window_x, main_window_y = reaper.ImGui_GetWindowPos(ctx)
    local tmp_main_window_w, tmp_main_window_h = reaper.ImGui_GetWindowSize(ctx)

    if tmp_main_window_w ~= main_window_width or tmp_main_window_h ~= main_window_height then
        main_window_width, main_window_height = tmp_main_window_w, tmp_main_window_h
        needToUpdateVoronoi = true
        refreshPointsPositions() -- points_list holds pixel positions
    end

    main_window_w = tmp_main_window_w
    main_window_h = tmp_main_window_h
  
    if mw_visible then

        if colorPickerWindowState then
            local flags = reaper.ImGui_WindowFlags_NoCollapse()
            --reaper.ImGui_SetNextWindowFocus(ctx)
            reaper.ImGui_SetNextWindowSizeConstraints(ctx, 300, 268, 300 * 1.5, 268 * 1.55, EEL_DUMMY_FUNCTION)
            local cpw_visible, cpw_open = reaper.ImGui_Begin(ctx, 'Color Picker', true, flags)
      
            if cpw_visible then
                colorPickerWindow()
                reaper.ImGui_End(ctx)
                
                if cpw_open == false then
                    colorPickerWindowState = false
                end
    
            end
          end
          
      mainWindow()

      reaper.ImGui_End(ctx)


      pref_window_x = main_window_x + main_window_w
      pref_window_y = main_window_y
      if fullscreen.on('main') then
          -- no room right of a full screen window: inside it, at its right edge
          pref_window_x = main_window_x + main_window_w - PREF_WINDOW_WIDTH
      end
        
      

      if preferencesWindowState then
  
        reaper.ImGui_SetNextWindowPos(ctx, pref_window_x, pref_window_y)
        reaper.ImGui_SetNextWindowSize(ctx, PREF_WINDOW_WIDTH, PREF_WINDOW_HEIGHT)--, reaper.ImGui_Cond_FirstUseEver())
  
        local pw_visible, pw_open = reaper.ImGui_Begin(ctx, 'Preferences',false, reaper.ImGui_WindowFlags_NoResize() | reaper.ImGui_WindowFlags_NoCollapse() | reaper.ImGui_WindowFlags_NoScrollbar() )
  
        if pw_visible then
          preferencesWindow()
          reaper.ImGui_End(ctx)
          
        end
      end

    end
  
    ui.pop()

    if mw_open and PROJECT_NAME ~= '' and quit == false then
        reaper.defer(loop)
    end

end

function colorPickerWindow()
    local color = reaper.ImGui_ColorConvertDouble4ToU32(0,0,0,1)
    local canEdit = false

    if snapshot_list[LAST_TOUCHED_BUTTON_INDEX] then
        color = snapshot_list[LAST_TOUCHED_BUTTON_INDEX].color
        canEdit = true
    end
    --reaper.ImGui_WindowFlags_TopMost()
    --reaper.ImGui_ColorEditFlags_AlphaPreview()
    local flags =   reaper.ImGui_ColorEditFlags_NoBorder() |
                    reaper.ImGui_ColorEditFlags_NoDragDrop() |
                    reaper.ImGui_ColorEditFlags_NoSidePreview() |
                    reaper.ImGui_ColorEditFlags_NoLabel() | 
                    reaper.ImGui_ColorEditFlags_NoInputs() | 
                    reaper.ImGui_ColorEditFlags_AlphaBar() | 
                    reaper.ImGui_ColorEditFlags_AlphaPreviewHalf() | 
                    reaper.ImGui_ColorEditFlags_NoOptions() | 
                    reaper.ImGui_ColorEditFlags_NoSmallPreview() | 
                    reaper.ImGui_ColorEditFlags_NoPicker()

    reaper.ImGui_SetNextItemWidth(ctx, reaper.ImGui_GetWindowWidth(ctx) - 20)
    local retval, col_rgba = reaper.ImGui_ColorPicker4(ctx, '##snap_cp', color, flags)

    if retval and canEdit then
        snapshot_list[LAST_TOUCHED_BUTTON_INDEX].color = col_rgba
    end

end

function loop()

    --reaper.ShowConsoleMsg("DEVICE_IP: " .. tostring(DEVICE_IP) .. '\n' .. "DEVICE_PORT: " .. tostring(DEVICE_PORT) .. "\n\n")

   if OSC_INITIALISED then read_osc() end

    gui_loop()
    
    if not isInterpolating then
        if reaper.GetProjectName(0) ~= PROJECT_NAME then
            onExit()
            initMS()
        end

        local project_dirty = reaper.IsProjectDirty(0)

        if project_dirty == 1 then need_to_save = true end

        if project_dirty == 0 and need_to_save == true then
            writeSnapshotsToFile(PROJECT_PATH .. '/snapspace_save')
            need_to_save = false
        end
    end

end

function GetMouseClickPositionInWindow(ctx, button)
    -- Ottieni la posizione del click del mouse
    local mouseClickedX, mouseClickedY = reaper.ImGui_GetMouseClickedPos(ctx, button)

    -- Ottieni la posizione dell'angolo in alto a sinistra della finestra ImGui
    local windowPosX, windowPosY = reaper.ImGui_GetWindowPos(ctx)

    -- Calcola la posizione del click del mouse relativa alla finestra ImGui
    local relativeClickPosX = mouseClickedX - windowPosX
    local relativeClickPosY = mouseClickedY - windowPosY

    -- (Opzionale) Controlla se il click è all'interno della finestra
    local windowWidth, windowHeight = reaper.ImGui_GetWindowSize(ctx)
    if relativeClickPosX >= 0 and relativeClickPosX <= windowWidth and
       relativeClickPosY >= 0 and relativeClickPosY <= windowHeight then
        -- Il click è all'interno della finestra
        return relativeClickPosX, relativeClickPosY
    else
        -- Il click è fuori dalla finestra, puoi gestire questo caso come preferisci
        return nil, nil
    end
end

function GetMouseCursorPositionInWindow()
    local mouseClickedX, mouseClickedY = reaper.ImGui_GetMousePos(ctx)

    -- Ottieni la posizione dell'angolo in alto a sinistra della finestra ImGui
    local windowPosX, windowPosY = reaper.ImGui_GetWindowPos(ctx)

    -- Calcola la posizione del click del mouse relativa alla finestra ImGui
    local relativeClickPosX = mouseClickedX - windowPosX
    local relativeClickPosY = mouseClickedY - windowPosY

    -- (Opzionale) Controlla se il click è all'interno della finestra
    local windowWidth, windowHeight = reaper.ImGui_GetWindowSize(ctx)
    if relativeClickPosX >= 0 and relativeClickPosX <= windowWidth and
       relativeClickPosY >= 0 and relativeClickPosY <= windowHeight then
        -- Il click è all'interno della finestra
        return relativeClickPosX, relativeClickPosY
    else
        -- Il click è fuori dalla finestra, puoi gestire questo caso come preferisci
        return relativeClickPosX, relativeClickPosY
    end
end

function validateWindowCoordinates(x, y)
    local mouseClickedX, mouseClickedY = x, y

    -- Ottieni la posizione dell'angolo in alto a sinistra della finestra ImGui
    local windowPosX, windowPosY = reaper.ImGui_GetWindowPos(ctx)

    -- Calcola la posizione del click del mouse relativa alla finestra ImGui
    local relativeClickPosX = mouseClickedX - windowPosX
    local relativeClickPosY = mouseClickedY - windowPosY

    -- (Opzionale) Controlla se il click è all'interno della finestra
    local windowWidth, windowHeight = reaper.ImGui_GetWindowSize(ctx)
    if relativeClickPosX >= 0 and relativeClickPosX <= windowWidth and
       relativeClickPosY >= 0 and relativeClickPosY <= windowHeight then
        -- Il click è all'interno della finestra
        return true
    else
        -- Il click è fuori dalla finestra, puoi gestire questo caso come preferisci
        return false
    end
end

function onRightClick()
    if reaper.ImGui_IsMouseClicked(ctx, 1, false) and reaper.CountTracks(0) > 0 then
        -- Ottieni la posizione del click del mouse come coordinate assolute
        local absX, absY = GetMouseClickPositionInWindow(ctx, 1)

        if not absX or not absY then return end

        -- Converti le coordinate assolute in coordinate normalizzate
        local normalizedX = absX / ACTION_WINDOW_WIDTH
        local normalizedY = absY / ACTION_WINDOW_HEIGHT

        -- Crea un nuovo snapshot utilizzando le coordinate normalizzate
        snapshot_list[#snapshot_list + 1] = proj_snapshot:new(normalizedX, normalizedY)
        LAST_TOUCHED_BUTTON_INDEX = #snapshot_list

        --local ball_x, ball_y = windowToScreenCoordinates((normalizedX * ACTION_WINDOW_WIDTH - 1), (normalizedY * ACTION_WINDOW_HEIGHT - 3))

        local color = ball_default_color

        if INTERPOLATION_MODE == 0 then
            color = normalizeAlphaInRange(snapshot_list[LAST_TOUCHED_BUTTON_INDEX].color,1,1)
        elseif INTERPOLATION_MODE == 1 then
            color = ball_default_color
        elseif INTERPOLATION_MODE == 2 then
            color = normalizeAlphaInRange(snapshot_list[LAST_TOUCHED_BUTTON_INDEX].color,1,1)
        end

        for i, ball in ipairs(balls) do
            if INTERPOLATION_MODE == 0 then
                ball.color = normalizeAlphaInRange(snapshot_list[i].color,1,1)
            elseif INTERPOLATION_MODE == 1 then
                ball.color = ball_default_color
            elseif INTERPOLATION_MODE == 2 then
                ball.color = normalizeAlphaInRange(snapshot_list[i].color,1,1)
            end
        end
        
        table.insert(balls, { pos_x = normalizedX, pos_y = normalizedY, radius = 5, color = color, dragging = false })

        saveSelected()

        needToUpdateVoronoi = true
    end
end

function isMouseOverBall(ball_x, ball_y, radius)
    local mouse_x, mouse_y = reaper.ImGui_GetMousePos(ctx)
    return ((mouse_x - ball_x) ^ 2 + (mouse_y - ball_y) ^ 2) <= radius ^ 2
end

function clamp(val, min, max)
    return math.max(min, math.min(max, val))
end

function checkIfBallsAreOverlapped(ball_1, ball_2, win_x, win_y, mouse_x_rel, mouse_y_rel, tolerance)

    local ball_1_pos_x = clamp(mouse_x_rel - ball_1.offset_x, 0.00001, 0.99999)
    local ball_1_pos_y = clamp(mouse_y_rel - ball_1.offset_y, 0.00001, 0.99999)

    local ball_1_screen_pos_x = win_x + ball_1_pos_x * ACTION_WINDOW_WIDTH
    local ball_1_screen_pos_y = win_y + ball_1_pos_y * ACTION_WINDOW_HEIGHT

    local ball_2_screen_pos_x = win_x + ball_2.pos_x * ACTION_WINDOW_WIDTH
    local ball_2_screen_pos_y = win_y + ball_2.pos_y * ACTION_WINDOW_HEIGHT

    local tolerance = tolerance or 5 -- Soglia di tolleranza in pixel

    -- Calcolo della distanza tra i centri delle due palle
    local dx = ball_1_screen_pos_x - ball_2_screen_pos_x
    local dy = ball_1_screen_pos_y - ball_2_screen_pos_y
    local distance = math.sqrt(dx * dx + dy * dy)
    
    -- Calcolo del raggio totale più la soglia di tolleranza
    local total_radius_with_tolerance = ball_1.radius + ball_2.radius + tolerance
    
    -- Controllo dell'overlap
    if distance < total_radius_with_tolerance then
        return true
    else
        return false
    end
    
end

function round(numero)
    return numero >= 0 and math.floor(numero + 0.5) or math.ceil(numero - 0.5)
end

function decrementRGB(coloreU32, decremento)
    -- Estrai i componenti R, G, B, e A dal colore U32
    local a = (coloreU32 >> 24) & 0xFF
    local r = (coloreU32 >> 16) & 0xFF
    local g = (coloreU32 >> 8) & 0xFF
    local b = coloreU32 & 0xFF

    -- Decrementa i valori R, G, B di 30%
    r = round(math.max(0, r - r * decremento))
    g = round(math.max(0, g - g * decremento))
    b = round(math.max(0, b - b * decremento))

    -- Ricombina i componenti in un unico valore U32
    local nuovoColoreU32 = (a << 24) | (r << 16) | (g << 8) | b

    return nuovoColoreU32
end

function drawSnapshots()

    local window_x, window_y = reaper.ImGui_GetWindowPos(ctx)
    local mouse_x, mouse_y = reaper.ImGui_GetMousePos(ctx)
    local anyBallHovered = false

    for s, ball in ipairs(balls) do
        
        local ball_screen_pos_x = window_x + ball.pos_x * ACTION_WINDOW_WIDTH
        local ball_screen_pos_y = window_y + ball.pos_y * ACTION_WINDOW_HEIGHT
        local mouseOverBall = ((mouse_x - ball_screen_pos_x) ^ 2 + (mouse_y - ball_screen_pos_y) ^ 2) <= ball.radius ^ 2

        --reaper.ImGui_DrawList_AddCircle(draw_list, ball_screen_pos_x, ball_screen_pos_y, 6, ball.color, 4)
        drawCircle(ball_screen_pos_x, ball_screen_pos_y, 6, ball.color, 4)
        if s == LAST_TOUCHED_BUTTON_INDEX then
            --reaper.ImGui_DrawList_AddCircleFilled(draw_list, ball_screen_pos_x, ball_screen_pos_y, 3, ball.color, 4)
            drawDot(ball_screen_pos_x, ball_screen_pos_y, 3, ball.color, 4)
        end

        if snapshot_list[s] then
            reaper.ImGui_SetNextItemWidth(ctx, 60)
            if ball.pos_x * ACTION_WINDOW_WIDTH > ((MAIN_WINDOW_WIDTH / 3) * 2) then
                local str_len = string.len(snapshot_list[s].name)
                local  w,  h = reaper.ImGui_CalcTextSize(ctx, snapshot_list[s].name, 60, 20)
                reaper.ImGui_SetCursorPos(ctx, ball.pos_x * ACTION_WINDOW_WIDTH - 12 - w, ball.pos_y * ACTION_WINDOW_HEIGHT - 10)
            else
                reaper.ImGui_SetCursorPos(ctx, ball.pos_x * ACTION_WINDOW_WIDTH + 12, ball.pos_y * ACTION_WINDOW_HEIGHT - 10)
            end

            reaper.ImGui_Text(ctx, snapshot_list[s].name)
        end

        
        if (mouseOverBall or DRAGGING_BALL) and isInterpolating == false then
            reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_Hand())
            anyBallHovered = true
        end
        
        -- DRAGGING
        if DRAGGING_BALL == ball or (mouseOverBall and not isInterpolating) then
            
            local mouse_x_rel = (mouse_x - window_x) / ACTION_WINDOW_WIDTH
            local mouse_y_rel = (mouse_y - window_y) / ACTION_WINDOW_HEIGHT

            if reaper.ImGui_IsMouseDown(ctx, 0) and not DRAGGING_BALL and isDragStartedInActionWindow then

                for i, sball in ipairs(balls) do

                    if INTERPOLATION_MODE == 0 then
                        sball.color = normalizeAlphaInRange(snapshot_list[i].color,1,1)
                    elseif INTERPOLATION_MODE == 1 then
                        sball.color = ball_default_color
                    elseif INTERPOLATION_MODE == 2 then
                        sball.color = normalizeAlphaInRange(snapshot_list[i].color,1,1)
                    end
                    
                end

                    ball.color = decrementRGB(ball.color, 0.3)
                
                    
                DRAGGING_BALL = ball
                ball.clicked = true
                
                if mouse_x_rel >= 1 then mouse_x_rel = 0.99999 end
                if mouse_y_rel >= 1 then mouse_y_rel = 0.99999 end
            
                if mouse_x_rel <= 0 then mouse_x_rel = 0.00001 end
                if mouse_y_rel <= 0 then mouse_y_rel = 0.00001 end

                ball.offset_x, ball.offset_y = mouse_x_rel - ball.pos_x, mouse_y_rel - ball.pos_y
            end

            if reaper.ImGui_IsMouseDragging(ctx, 0, 0.2) and DRAGGING_BALL == ball and isDragStartedInActionWindow then
                
                local ballsOverlapped = false

                for b, otherBall in ipairs(balls) do
                    if otherBall ~= ball then
                        if checkIfBallsAreOverlapped(ball, otherBall, window_x, window_y, mouse_x_rel, mouse_y_rel, 0) then
                            ballsOverlapped = true
                        end
                    end
                end

                if  ballsOverlapped == false then
                    ball.dragging = true
                    ball.pos_x = clamp(mouse_x_rel - ball.offset_x, 0.00001, 0.99999)
                    ball.pos_y = clamp(mouse_y_rel - ball.offset_y, 0.00001, 0.99999)
                    snapshot_list[s].x = ball.pos_x
                    snapshot_list[s].y = ball.pos_y
                    needToUpdateVoronoi = true
                else

                end

            end
        end

        -- MOUSE RELEASE
        if reaper.ImGui_IsMouseReleased(ctx, 0) and not isInterpolating and not reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_LeftShift())then
        
                if ball.dragging == false and ball.clicked == true then
                    if mouseOverBall then
                        LAST_TOUCHED_BUTTON_INDEX = s
        
                        for t = 1, #snapshot_list[s].track_list do
                            local track = getTrackByGUID(0, snapshot_list[s].track_list[t].guid)
        
                            for f = 1, #snapshot_list[s].track_list[t].fx_list do
                                --reaper.MB(snapshot_list[s].track_list[t].fx_list[f].guid, '', 0)
                                local retval, fx_index = getFxIndexByGUID(track, snapshot_list[s].track_list[t].fx_list[f].guid)
        
                                if retval then
                                    for p = 1, #snapshot_list[s].track_list[t].fx_list[f].param_list do
        
                                        local param_value = snapshot_list[s].track_list[t].fx_list[f].param_list[p]
                                        local param_index = snapshot_list[s].track_list[t].fx_list[f].param_index_list[p]
                                        
                                        if track then
        
                                            reaper.TrackFX_SetParam(track, fx_index, param_index, param_value)
        
                                        end
                                    end
                                end
                            end
                        end
                    end
                end

                ball.clicked = false
            --end

                ball.dragging = false
                DRAGGING_BALL = nil

                    for i, sball in ipairs(balls) do
                        if INTERPOLATION_MODE == 0 then
                            sball.color = normalizeAlphaInRange(snapshot_list[i].color,1,1)
                        elseif INTERPOLATION_MODE == 1 then
                            sball.color = ball_default_color
                        elseif INTERPOLATION_MODE == 2 then
                            sball.color = normalizeAlphaInRange(snapshot_list[i].color,1,1)
                        end
                    end

        end

        -- SHIFT-CLICK
        if mouseOverBall and not isInterpolating and reaper.ImGui_IsMouseClicked(ctx, 0) and reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_LeftShift()) then
--[[             if LAST_TOUCHED_BUTTON_INDEX == s then 
                LAST_TOUCHED_BUTTON_INDEX = #snapshot_list - 1 
                reaper.ShowConsoleMsg('qui\n')
            end

            if LAST_TOUCHED_BUTTON_INDEX <= 0 then LAST_TOUCHED_BUTTON_INDEX = nil end ]]
            
            -- nil when nothing is selected yet (e.g. right after loading)
            if LAST_TOUCHED_BUTTON_INDEX and LAST_TOUCHED_BUTTON_INDEX >= s then
                LAST_TOUCHED_BUTTON_INDEX = LAST_TOUCHED_BUTTON_INDEX - 1

                if LAST_TOUCHED_BUTTON_INDEX <= 0 then
                    LAST_TOUCHED_BUTTON_INDEX = nil
                end
            end 

            table.remove(snapshot_list, s)
            table.remove(balls, s)
            updateSnapshotIndexList()
            needToUpdateVoronoi = true
            anyBallHovered = false
            break
        end
    end

    -- any hovered or dragged ball locks window move/resize (used to be decided by the last ball only)
    ENABLE_WINDOW_RESIZE = not anyBallHovered
    
end

function linearDistanceWeighting(points, x, y)
    local numerator = 0
    local denominator = 0

    for _, point in ipairs(points) do
        local dx = x - point.x
        local dy = y - point.y
        local distance = math.sqrt(dx^2 + dy^2)
        local maxDistance = snapshot_list[point.snapIndex].range * math.sqrt(ACTION_WINDOW_WIDTH^2 + ACTION_WINDOW_HEIGHT^2)
        if maxDistance > 0 and distance <= maxDistance then -- Considera solo i punti entro maxDistance
            local weight = (maxDistance - distance) / maxDistance
            numerator = numerator + (point.value * weight)
            denominator = denominator + weight
        elseif distance == 0 then
            return point.value -- Ritorna immediatamente il valore se il punto è esattamente uguale
        end
        -- Ignora i punti con distanza maggiore di maxDistance
    end

    if denominator == 0 then return nil end -- Evita la divisione per zero
    return numerator / denominator
end

function inverseDistanceWeighting(points, x, y, power)
    local numerator = 0
    local denominator = 0
    power = power or 2 -- Imposta il valore di default del power se non specificato

    for _, point in ipairs(points) do
        local dx = x - point.x
        local dy = y - point.y
        local distance = math.sqrt(dx^2 + dy^2)
        if distance > 0 then -- Evita la divisione per zero
            local weight = 1 / (distance ^ power)
            numerator = numerator + (point.value * weight)
            denominator = denominator + weight
        else
            return point.value -- Ritorna immediatamente il valore se il punto è esattamente uguale
        end
    end

    if denominator == 0 then return 0 end -- Evita la divisione per zero
    return numerator / denominator
end

-- Natural neighbour (Sibson) interpolation, the method of AudioMulch's Metasurface.
-- The cursor is treated as one more Voronoi site: the weight of a snapshot is the share of the
-- cursor's cell that is taken from that snapshot's cell. A snapshot's weight falls to zero by itself
-- as it stops being a neighbour (no jump at cell borders), and it is 1 with the cursor on the snapshot.
-- Everything is in action-area pixels, like points_list and CURRENT_DRAG_X / CURRENT_DRAG_Y.
local nnSites = {}   -- per snapshot: x, y in pixels, and the normalised nx, ny they were computed from
local nnCells = {}   -- per snapshot: its Voronoi cell clipped to the action area, flat {x1, y1, x2, y2, ...}
local nnWeights = {} -- per snapshot: weight for the last cursor position (reused table)
local nnWidth, nnHeight

-- Part of a convex polygon where a*x + b*y <= c, as a new flat vertex list.
local function clipPolygon(poly, a, b, c)
    local out = {}
    local n = #poly
    if n < 6 then return out end

    local x1, y1 = poly[n - 1], poly[n]
    local d1 = a * x1 + b * y1 - c

    for i = 1, n, 2 do
        local x2, y2 = poly[i], poly[i + 1]
        local d2 = a * x2 + b * y2 - c

        if (d1 < 0 and d2 > 0) or (d1 > 0 and d2 < 0) then
            local t = d1 / (d1 - d2)
            out[#out + 1] = x1 + t * (x2 - x1)
            out[#out + 1] = y1 + t * (y2 - y1)
        end

        if d2 <= 0 then
            out[#out + 1] = x2
            out[#out + 1] = y2
        end

        x1, y1, d1 = x2, y2, d2
    end

    return out
end

-- Area of the part of a convex polygon where a*x + b*y <= c (same walk as clipPolygon, no table).
local function clippedArea(poly, a, b, c)
    local n = #poly
    if n < 6 then return 0 end

    local first_x, first_y, prev_x, prev_y
    local sum = 0
    local x1, y1 = poly[n - 1], poly[n]
    local d1 = a * x1 + b * y1 - c

    for i = 1, n, 2 do
        local x2, y2 = poly[i], poly[i + 1]
        local d2 = a * x2 + b * y2 - c

        if (d1 < 0 and d2 > 0) or (d1 > 0 and d2 < 0) then
            local t = d1 / (d1 - d2)
            local x, y = x1 + t * (x2 - x1), y1 + t * (y2 - y1)
            if first_x then sum = sum + prev_x * y - x * prev_y else first_x, first_y = x, y end
            prev_x, prev_y = x, y
        end

        if d2 <= 0 then
            if first_x then sum = sum + prev_x * y2 - x2 * prev_y else first_x, first_y = x2, y2 end
            prev_x, prev_y = x2, y2
        end

        x1, y1, d1 = x2, y2, d2
    end

    if not first_x then return 0 end
    sum = sum + prev_x * first_y - first_x * prev_y

    return math.abs(sum) / 2
end

-- "Closer to p than to s" is the half-plane a*x + b*y <= c with these coefficients.
-- c is written as a product so that it is exactly 0 when p and s coincide.
local function closerHalfPlane(px, py, sx, sy)
    local dx, dy = sx - px, sy - py
    return 2 * dx, 2 * dy, dx * (sx + px) + dy * (sy + py)
end

local function naturalNeighborCellsAreCurrent()
    if #nnSites ~= #snapshot_list or nnWidth ~= ACTION_WINDOW_WIDTH or nnHeight ~= ACTION_WINDOW_HEIGHT then
        return false
    end

    for i, snap in ipairs(snapshot_list) do
        if nnSites[i].nx ~= snap.x or nnSites[i].ny ~= snap.y then return false end
    end

    return true
end

-- Voronoi cell of every snapshot: the action area cut by the bisector with each other snapshot.
local function updateNaturalNeighborCells()
    nnSites, nnCells = {}, {}
    nnWidth, nnHeight = ACTION_WINDOW_WIDTH, ACTION_WINDOW_HEIGHT

    for i, snap in ipairs(snapshot_list) do
        nnSites[i] = { x = snap.x * nnWidth, y = snap.y * nnHeight, nx = snap.x, ny = snap.y }
    end

    for i, site in ipairs(nnSites) do
        local cell = { 0, 0, nnWidth, 0, nnWidth, nnHeight, 0, nnHeight }

        for j, other in ipairs(nnSites) do
            if j ~= i then
                cell = clipPolygon(cell, closerHalfPlane(site.x, site.y, other.x, other.y))
            end
        end

        nnCells[i] = cell
    end
end

-- Weight of every snapshot (index = snapshot index, sum = 1) for a cursor at x, y.
-- Returns nil when there is nothing to weigh. The table is reused: read it before the next call.
function naturalNeighborWeights(x, y)
    if not naturalNeighborCellsAreCurrent() then updateNaturalNeighborCells() end

    local total = 0

    for i, site in ipairs(nnSites) do
        local stolen = clippedArea(nnCells[i], closerHalfPlane(x, y, site.x, site.y))
        nnWeights[i] = stolen
        total = total + stolen
    end

    for i = #nnSites + 1, #nnWeights do nnWeights[i] = nil end

    if total <= 0 then return nil end

    for i = 1, #nnSites do nnWeights[i] = nnWeights[i] / total end

    return nnWeights
end

-- Value of one parameter from the snapshot weights. A snapshot that does not hold the parameter
-- is left out and the others are renormalised; nil when none of the weighted snapshots holds it.
function naturalNeighborInterpolation(points, weights)
    local numerator = 0
    local denominator = 0

    for _, point in ipairs(points) do
        local weight = weights[point.snapIndex]
        if weight and weight > 0 then
            numerator = numerator + (point.value * weight)
            denominator = denominator + weight
        end
    end

    if denominator == 0 then return nil end
    return numerator / denominator
end

function initSmoothing(x, y)
    CURRENT_DRAG_X, CURRENT_DRAG_Y = x, y -- Imposta le coordinate iniziali
    targetX, targetY = x, y -- Sincronizza il target con la posizione iniziale
    lastUpdateTime = reaper.time_precise()
    needToInitSmoothing = false
end

function updateSmoothingTarget(x, y)
    targetX, targetY = x, y -- Aggiorna il target con le nuove coordinate
end

function updateSmoothingPosition()
    local currentTime = reaper.time_precise()
    local deltaTime = currentTime - lastUpdateTime
    local smooth_multiplier

    if smoothing > 0 then smooth_multiplier = smoothing else smooth_multiplier = 0.3 end

    
    local smoothingFactor = math.min(1, deltaTime * smooth_multiplier) -- above 1 the position overshoots the target

    CURRENT_DRAG_X = CURRENT_DRAG_X + (targetX - CURRENT_DRAG_X) * smoothingFactor
    CURRENT_DRAG_Y = CURRENT_DRAG_Y + (targetY - CURRENT_DRAG_Y) * smoothingFactor

    lastUpdateTime = currentTime
end

function windowToScreenCoordinates(xRelativo, yRelativo)
    -- Ottieni la posizione della finestra ImGui
    local posXFinestra, posYFinestra = reaper.ImGui_GetWindowPos(ctx)

    -- Calcola le coordinate assolute aggiungendo le coordinate relative della finestra
    local xSchermo = posXFinestra + xRelativo
    local ySchermo = posYFinestra + yRelativo

    return xSchermo, ySchermo
end

function screenToWindowCoordinates(xSchermo, ySchermo)
    -- Ottieni la posizione della finestra ImGui
    local posXFinestra, posYFinestra = reaper.ImGui_GetWindowPos(ctx)

    -- Calcola le coordinate relative sottraendo la posizione della finestra dalle coordinate dello schermo
    local xRelativo = xSchermo - posXFinestra
    local yRelativo = ySchermo - posYFinestra

    return xRelativo, yRelativo
end

function onOSCUpdate()
    
    if isInterpolating then
        if INTERPOLATION_MODE == 0 then
            onOSCUpdateIDW()
        elseif INTERPOLATION_MODE == 1 then
            onOSCUpdateNNI()
        elseif INTERPOLATION_MODE == 2 then
            onOSCUpdateLDW()
        end
    else
        if  osc_touch and
            #snapshot_list > 1 then
            --colorPickerWindowState == false then
            if INTERPOLATION_MODE == 0 then
                onOSCUpdateIDW()
            elseif INTERPOLATION_MODE == 1 then
                onOSCUpdateNNI()
            elseif INTERPOLATION_MODE == 2 then
                onOSCUpdateLDW()
            end
        end
    end
end

function onOSCUpdateNNI()
    
    if osc_touch and not DRAGGING_BALL and (LINK_TO_CONTROLLER == false or (LINK_TO_CONTROLLER == true and reaper.GetPlayState() == 0)) then
        isInterpolating = true
        --reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_None())
        -- Ottieni la posizione normalizzata del mouse
        local normalizedX, normalizedY = osc_x, osc_y

        -- Converti le coordinate normalizzate in posizione reale se necessario
        -- Esempio: applicazione diretta senza conversione, poiché la logica IDW utilizza valori normalizzati
        DRAG_X = normalizedX * ACTION_WINDOW_WIDTH
        DRAG_Y = normalizedY * ACTION_WINDOW_HEIGHT

        if needToInitSmoothing == true then
            initSmoothing(DRAG_X, DRAG_Y)
            updateSnapshotIndexList()
        end

        if smoothing_fader_value ~= 0 then
            updateSmoothingTarget(DRAG_X, DRAG_Y)
            updateSmoothingPosition()
        else
            CURRENT_DRAG_X = DRAG_X
            CURRENT_DRAG_Y = DRAG_Y
        end

        CURRENT_DRAG_X = clamp(CURRENT_DRAG_X, 0, ACTION_WINDOW_WIDTH)
        CURRENT_DRAG_Y = clamp(CURRENT_DRAG_Y, 0, ACTION_WINDOW_HEIGHT)

        DRAG_X = clamp(DRAG_X, 0, ACTION_WINDOW_WIDTH)
        DRAG_Y = clamp(DRAG_Y, 0, ACTION_WINDOW_HEIGHT)

        local circle_x, circle_y = windowToScreenCoordinates(CURRENT_DRAG_X, CURRENT_DRAG_Y)
        local dot_x, dot_y = windowToScreenCoordinates(DRAG_X, DRAG_Y)

        drawCircle(circle_x,circle_y, 10, reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1, 1), 4)
        drawDot(dot_x,dot_y, 3, reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1, 1), 4)

        -- one set of weights per frame, shared by every parameter
        local weights = naturalNeighborWeights(CURRENT_DRAG_X, CURRENT_DRAG_Y)

        if weights then
            for groupIndex, group in ipairs(grouped_parameters) do
                local interpolatedValue = naturalNeighborInterpolation(points_list[groupIndex], weights)

                if interpolatedValue then
                    -- every entry of a group targets the same track/FX/parameter
                    local parameter = group[1]
                    reaper.TrackFX_SetParam(parameter.track, parameter.fx_index, parameter.param_list_index, interpolatedValue)
                end
            end

            -- lines to the snapshots that take part: the cursor's natural neighbours
            for i = 1, #snapshot_list do
                if weights[i] and weights[i] > 0 then
                    local snap_x, snap_y = windowToScreenCoordinates(snapshot_list[i].x * ACTION_WINDOW_WIDTH, snapshot_list[i].y * ACTION_WINDOW_HEIGHT)
                    drawDistanceLines(snap_x, snap_y, circle_x, circle_y, math.sqrt(ACTION_WINDOW_WIDTH^2 + ACTION_WINDOW_HEIGHT^2))
                end
            end
        end

    else
        isInterpolating = false
        needToInitSmoothing = true
    end
end

function onOSCUpdateIDW()
    
    if osc_touch == true and not DRAGGING_BALL and (LINK_TO_CONTROLLER == false or (LINK_TO_CONTROLLER == true and reaper.GetPlayState() == 0)) then
        isInterpolating = true
        --reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_None())
        -- Ottieni la posizione normalizzata del mouse
        local normalizedX, normalizedY = osc_x, osc_y

        -- Converti le coordinate normalizzate in posizione reale se necessario
        -- Esempio: applicazione diretta senza conversione, poiché la logica IDW utilizza valori normalizzati
        DRAG_X = normalizedX * ACTION_WINDOW_WIDTH
        DRAG_Y = normalizedY * ACTION_WINDOW_HEIGHT

        if needToInitSmoothing == true then
            initSmoothing(DRAG_X, DRAG_Y)
            updateSnapshotIndexList()
        end

        if smoothing_fader_value ~= 0 then
            updateSmoothingTarget(DRAG_X, DRAG_Y)
            updateSmoothingPosition()
        else
            CURRENT_DRAG_X = DRAG_X
            CURRENT_DRAG_Y = DRAG_Y
        end

        CURRENT_DRAG_X = clamp(CURRENT_DRAG_X, 0, ACTION_WINDOW_WIDTH)
        CURRENT_DRAG_Y = clamp(CURRENT_DRAG_Y, 0, ACTION_WINDOW_HEIGHT)

        DRAG_X = clamp(DRAG_X, 0, ACTION_WINDOW_WIDTH)
        DRAG_Y = clamp(DRAG_Y, 0, ACTION_WINDOW_HEIGHT)

        local circle_x, circle_y = windowToScreenCoordinates(CURRENT_DRAG_X, CURRENT_DRAG_Y)
        local dot_x, dot_y = windowToScreenCoordinates(DRAG_X, DRAG_Y)

        drawCircle(circle_x,circle_y, 10, reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1, 1), 4)
        drawDot(dot_x,dot_y, 3, reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1, 1), 4)

         for groupIndex, group in ipairs(grouped_parameters) do
            --reaper.ShowConsoleMsg(tostring(points_list[groupIndex]) .. '\n')
            local pointsForGroup = points_list[groupIndex] -- Ottieni i punti corrispondenti per questo gruppo
        
            -- Calcola il valore interpolato per questo gruppo di punti
            local interpolatedValue = inverseDistanceWeighting(pointsForGroup, CURRENT_DRAG_X, CURRENT_DRAG_Y) -- power = 2 come esempio

            -- Applica questo valore interpolato a tutti i parametri nel gruppo
            if interpolatedValue then
                -- every entry of a group targets the same track/FX/parameter
                local parameter = group[1]
                reaper.TrackFX_SetParam(parameter.track, parameter.fx_index, parameter.param_list_index, interpolatedValue)
            end
         end

         for i = 1, #snapshot_list do
            local snap_x, snap_y = windowToScreenCoordinates(snapshot_list[i].x * ACTION_WINDOW_WIDTH, snapshot_list[i].y * ACTION_WINDOW_HEIGHT)
            drawDistanceLines(snap_x, snap_y, circle_x, circle_y, math.sqrt(ACTION_WINDOW_WIDTH^2 + ACTION_WINDOW_HEIGHT^2), snapshot_list[i].color)
         end

    else
        isInterpolating = false
        needToInitSmoothing = true
    end
end

function onOSCUpdateLDW()
    
    if osc_touch == true and not DRAGGING_BALL and (LINK_TO_CONTROLLER == false or (LINK_TO_CONTROLLER == true and reaper.GetPlayState() == 0)) then
        isInterpolating = true
        --reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_None())
        -- Ottieni la posizione normalizzata del mouse
        local normalizedX, normalizedY = osc_x, osc_y

        -- Converti le coordinate normalizzate in posizione reale se necessario
        -- Esempio: applicazione diretta senza conversione, poiché la logica IDW utilizza valori normalizzati
        DRAG_X = normalizedX * ACTION_WINDOW_WIDTH
        DRAG_Y = normalizedY * ACTION_WINDOW_HEIGHT

        if needToInitSmoothing == true then
            initSmoothing(DRAG_X, DRAG_Y)
            updateSnapshotIndexList()
        end

        if smoothing_fader_value ~= 0 then
            updateSmoothingTarget(DRAG_X, DRAG_Y)
            updateSmoothingPosition()
        else
            CURRENT_DRAG_X = DRAG_X
            CURRENT_DRAG_Y = DRAG_Y
        end

        CURRENT_DRAG_X = clamp(CURRENT_DRAG_X, 0, ACTION_WINDOW_WIDTH)
        CURRENT_DRAG_Y = clamp(CURRENT_DRAG_Y, 0, ACTION_WINDOW_HEIGHT)

        DRAG_X = clamp(DRAG_X, 0, ACTION_WINDOW_WIDTH)
        DRAG_Y = clamp(DRAG_Y, 0, ACTION_WINDOW_HEIGHT)

        local circle_x, circle_y = windowToScreenCoordinates(CURRENT_DRAG_X, CURRENT_DRAG_Y)
        local dot_x, dot_y = windowToScreenCoordinates(DRAG_X, DRAG_Y)

        drawCircle(circle_x,circle_y, 10, reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1, 1), 4)
        drawDot(dot_x,dot_y, 3, reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1, 1), 4)

         for groupIndex, group in ipairs(grouped_parameters) do
            --reaper.ShowConsoleMsg(tostring(points_list[groupIndex]) .. '\n')
            local pointsForGroup = points_list[groupIndex] -- Ottieni i punti corrispondenti per questo gruppo
        
            -- Calcola il valore interpolato per questo gruppo di punti
            local interpolatedValue = linearDistanceWeighting(pointsForGroup, CURRENT_DRAG_X, CURRENT_DRAG_Y) -- power = 2 come esempio

            -- Applica questo valore interpolato a tutti i parametri nel gruppo
            if interpolatedValue then
                -- every entry of a group targets the same track/FX/parameter
                local parameter = group[1]
                reaper.TrackFX_SetParam(parameter.track, parameter.fx_index, parameter.param_list_index, interpolatedValue)
            end
         end

         for i = 1, #snapshot_list do
            local snap_x, snap_y = windowToScreenCoordinates(snapshot_list[i].x * ACTION_WINDOW_WIDTH, snapshot_list[i].y * ACTION_WINDOW_HEIGHT)

            local range_in_pixel = snapshot_list[i].range * math.sqrt(ACTION_WINDOW_WIDTH^2 + ACTION_WINDOW_HEIGHT^2)

            drawDistanceLines(snap_x, snap_y, circle_x, circle_y, range_in_pixel)

         end

    else
        isInterpolating = false
        needToInitSmoothing = true
    end
end

function onDragLeftMouse()
    
    if isInterpolating then
        if INTERPOLATION_MODE == 0 then
            onDragLeftMouseIDW()
        elseif INTERPOLATION_MODE == 1 then
            onDragLeftMouseNNI()
        elseif INTERPOLATION_MODE == 2 then
            onDragLeftMouseLDW()
        end
    else
        if  reaper.ImGui_GetMouseCursor(ctx) < 3 and
            reaper.ImGui_IsMouseDragging(ctx, 0) and
            --validateWindowCoordinates(reaper.ImGui_GetMouseClickedPos(ctx, 0)) and
            isDragStartedInActionWindow and
            #snapshot_list > 1 then
            --colorPickerWindowState == false then
            if INTERPOLATION_MODE == 0 then
                onDragLeftMouseIDW()
            elseif INTERPOLATION_MODE == 1 then
                onDragLeftMouseNNI()
            elseif INTERPOLATION_MODE == 2 then
                onDragLeftMouseLDW()
            end
        end
    end
end

function onDragLeftMouseNNI()
    
    if reaper.ImGui_IsMouseDragging(ctx, 0) and not DRAGGING_BALL and (LINK_TO_CONTROLLER == false or (LINK_TO_CONTROLLER == true and reaper.GetPlayState() == 0)) then
        isInterpolating = true
        reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_None())
        -- Ottieni la posizione normalizzata del mouse
        local normalizedX, normalizedY = GetNormalizedMousePosition()

        -- Converti le coordinate normalizzate in posizione reale se necessario
        -- Esempio: applicazione diretta senza conversione, poiché la logica IDW utilizza valori normalizzati
        DRAG_X = normalizedX * ACTION_WINDOW_WIDTH
        DRAG_Y = normalizedY * ACTION_WINDOW_HEIGHT

        if needToInitSmoothing == true then
            initSmoothing(DRAG_X, DRAG_Y)
            updateSnapshotIndexList()
        end

        if smoothing_fader_value ~= 0 then
            updateSmoothingTarget(DRAG_X, DRAG_Y)
            updateSmoothingPosition()
        else
            CURRENT_DRAG_X = DRAG_X
            CURRENT_DRAG_Y = DRAG_Y
        end

        CURRENT_DRAG_X = clamp(CURRENT_DRAG_X, 0, ACTION_WINDOW_WIDTH)
        CURRENT_DRAG_Y = clamp(CURRENT_DRAG_Y, 0, ACTION_WINDOW_HEIGHT)

        DRAG_X = clamp(DRAG_X, 0, ACTION_WINDOW_WIDTH)
        DRAG_Y = clamp(DRAG_Y, 0, ACTION_WINDOW_HEIGHT)

        local circle_x, circle_y = windowToScreenCoordinates(CURRENT_DRAG_X, CURRENT_DRAG_Y)
        local dot_x, dot_y = windowToScreenCoordinates(DRAG_X, DRAG_Y)

        drawCircle(circle_x,circle_y, 10, reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1, 1), 4)
        drawDot(dot_x,dot_y, 3, reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1, 1), 4)

        -- one set of weights per frame, shared by every parameter
        local weights = naturalNeighborWeights(CURRENT_DRAG_X, CURRENT_DRAG_Y)

        if weights then
            for groupIndex, group in ipairs(grouped_parameters) do
                local interpolatedValue = naturalNeighborInterpolation(points_list[groupIndex], weights)

                if interpolatedValue then
                    -- every entry of a group targets the same track/FX/parameter
                    local parameter = group[1]
                    reaper.TrackFX_SetParam(parameter.track, parameter.fx_index, parameter.param_list_index, interpolatedValue)
                end
            end

            -- lines to the snapshots that take part: the cursor's natural neighbours
            for i = 1, #snapshot_list do
                if weights[i] and weights[i] > 0 then
                    local snap_x, snap_y = windowToScreenCoordinates(snapshot_list[i].x * ACTION_WINDOW_WIDTH, snapshot_list[i].y * ACTION_WINDOW_HEIGHT)
                    drawDistanceLines(snap_x, snap_y, circle_x, circle_y, math.sqrt(ACTION_WINDOW_WIDTH^2 + ACTION_WINDOW_HEIGHT^2))
                end
            end
        end

    else
        isInterpolating = false
        needToInitSmoothing = true
    end
end

function onDragLeftMouseIDW()
    
    if reaper.ImGui_IsMouseDragging(ctx, 0) and not DRAGGING_BALL and (LINK_TO_CONTROLLER == false or (LINK_TO_CONTROLLER == true and reaper.GetPlayState() == 0)) then
        isInterpolating = true
        reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_None())
        -- Ottieni la posizione normalizzata del mouse
        local normalizedX, normalizedY = GetNormalizedMousePosition()

        -- Converti le coordinate normalizzate in posizione reale se necessario
        -- Esempio: applicazione diretta senza conversione, poiché la logica IDW utilizza valori normalizzati
        DRAG_X = normalizedX * ACTION_WINDOW_WIDTH
        DRAG_Y = normalizedY * ACTION_WINDOW_HEIGHT

        if needToInitSmoothing == true then
            initSmoothing(DRAG_X, DRAG_Y)
            updateSnapshotIndexList()
        end

        if smoothing_fader_value ~= 0 then
            updateSmoothingTarget(DRAG_X, DRAG_Y)
            updateSmoothingPosition()
        else
            CURRENT_DRAG_X = DRAG_X
            CURRENT_DRAG_Y = DRAG_Y
        end

        CURRENT_DRAG_X = clamp(CURRENT_DRAG_X, 0, ACTION_WINDOW_WIDTH)
        CURRENT_DRAG_Y = clamp(CURRENT_DRAG_Y, 0, ACTION_WINDOW_HEIGHT)

        DRAG_X = clamp(DRAG_X, 0, ACTION_WINDOW_WIDTH)
        DRAG_Y = clamp(DRAG_Y, 0, ACTION_WINDOW_HEIGHT)

        local circle_x, circle_y = windowToScreenCoordinates(CURRENT_DRAG_X, CURRENT_DRAG_Y)
        local dot_x, dot_y = windowToScreenCoordinates(DRAG_X, DRAG_Y)

        drawCircle(circle_x,circle_y, 10, reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1, 1), 4)
        drawDot(dot_x,dot_y, 3, reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1, 1), 4)

         for groupIndex, group in ipairs(grouped_parameters) do
            --reaper.ShowConsoleMsg(tostring(points_list[groupIndex]) .. '\n')
            local pointsForGroup = points_list[groupIndex] -- Ottieni i punti corrispondenti per questo gruppo
        
            -- Calcola il valore interpolato per questo gruppo di punti
            local interpolatedValue = inverseDistanceWeighting(pointsForGroup, CURRENT_DRAG_X, CURRENT_DRAG_Y) -- power = 2 come esempio

            -- Applica questo valore interpolato a tutti i parametri nel gruppo
            if interpolatedValue then
                -- every entry of a group targets the same track/FX/parameter
                local parameter = group[1]
                reaper.TrackFX_SetParam(parameter.track, parameter.fx_index, parameter.param_list_index, interpolatedValue)
            end
         end

         for i = 1, #snapshot_list do
            local snap_x, snap_y = windowToScreenCoordinates(snapshot_list[i].x * ACTION_WINDOW_WIDTH, snapshot_list[i].y * ACTION_WINDOW_HEIGHT)
            drawDistanceLines(snap_x, snap_y, circle_x, circle_y, math.sqrt(ACTION_WINDOW_WIDTH^2 + ACTION_WINDOW_HEIGHT^2), snapshot_list[i].color)
         end

    else
        isInterpolating = false
        needToInitSmoothing = true
    end
end

function onDragLeftMouseLDW()
    
    if reaper.ImGui_IsMouseDragging(ctx, 0) and not DRAGGING_BALL and (LINK_TO_CONTROLLER == false or (LINK_TO_CONTROLLER == true and reaper.GetPlayState() == 0)) then
        isInterpolating = true
        reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_None())
        -- Ottieni la posizione normalizzata del mouse
        local normalizedX, normalizedY = GetNormalizedMousePosition()

        -- Converti le coordinate normalizzate in posizione reale se necessario
        -- Esempio: applicazione diretta senza conversione, poiché la logica IDW utilizza valori normalizzati
        DRAG_X = normalizedX * ACTION_WINDOW_WIDTH
        DRAG_Y = normalizedY * ACTION_WINDOW_HEIGHT

        if needToInitSmoothing == true then
            initSmoothing(DRAG_X, DRAG_Y)
            updateSnapshotIndexList()
        end

        if smoothing_fader_value ~= 0 then
            updateSmoothingTarget(DRAG_X, DRAG_Y)
            updateSmoothingPosition()
        else
            CURRENT_DRAG_X = DRAG_X
            CURRENT_DRAG_Y = DRAG_Y
        end

        CURRENT_DRAG_X = clamp(CURRENT_DRAG_X, 0, ACTION_WINDOW_WIDTH)
        CURRENT_DRAG_Y = clamp(CURRENT_DRAG_Y, 0, ACTION_WINDOW_HEIGHT)

        DRAG_X = clamp(DRAG_X, 0, ACTION_WINDOW_WIDTH)
        DRAG_Y = clamp(DRAG_Y, 0, ACTION_WINDOW_HEIGHT)

        local circle_x, circle_y = windowToScreenCoordinates(CURRENT_DRAG_X, CURRENT_DRAG_Y)
        local dot_x, dot_y = windowToScreenCoordinates(DRAG_X, DRAG_Y)

        drawCircle(circle_x,circle_y, 10, reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1, 1), 4)
        drawDot(dot_x,dot_y, 3, reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1, 1), 4)

         for groupIndex, group in ipairs(grouped_parameters) do
            --reaper.ShowConsoleMsg(tostring(points_list[groupIndex]) .. '\n')
            local pointsForGroup = points_list[groupIndex] -- Ottieni i punti corrispondenti per questo gruppo
        
            -- Calcola il valore interpolato per questo gruppo di punti
            local interpolatedValue = linearDistanceWeighting(pointsForGroup, CURRENT_DRAG_X, CURRENT_DRAG_Y) -- power = 2 come esempio

            -- Applica questo valore interpolato a tutti i parametri nel gruppo
            if interpolatedValue then
                -- every entry of a group targets the same track/FX/parameter
                local parameter = group[1]
                reaper.TrackFX_SetParam(parameter.track, parameter.fx_index, parameter.param_list_index, interpolatedValue)
            end
         end

         for i = 1, #snapshot_list do
            local snap_x, snap_y = windowToScreenCoordinates(snapshot_list[i].x * ACTION_WINDOW_WIDTH, snapshot_list[i].y * ACTION_WINDOW_HEIGHT)

            local range_in_pixel = snapshot_list[i].range * math.sqrt(ACTION_WINDOW_WIDTH^2 + ACTION_WINDOW_HEIGHT^2)

            drawDistanceLines(snap_x, snap_y, circle_x, circle_y, range_in_pixel)

         end

    else
        isInterpolating = false
        needToInitSmoothing = true
    end
end

function drawDistanceLines(x1, y1, x2, y2, maxDistance, color)
    local color = color or reaper.ImGui_ColorConvertDouble4ToU32(1,1,1,1)
    local alpha =  inverselyProportionalValue(x1, y1, x2, y2, maxDistance) --+ 0.0000001
    color = normalizeAlphaInRange(color, alpha, alpha)
    drawLine(x1, y1, x2, y2, color, 3 * alpha)
end

function getControllerUpdateIDW() 

    if not DRAGGING_BALL then
        isInterpolating = true 
        --reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_None())
        -- Ottieni la posizione normalizzata del mouse
        local normalizedX, normalizedY = 0, 0

        if reaper.ValidatePtr2(0, CONTROL_TRACK, 'MediaTrack*') == false then
            CONTROL_TRACK, CONTROL_FX_INDEX = getControlTrack()
            setControlTrackEnvelopeChunks(CONTROL_TRACK, CONTROL_FX_INDEX)
            reaper.GetFXEnvelope(CONTROL_TRACK, CONTROL_FX_INDEX, 0, 1)
            reaper.GetFXEnvelope(CONTROL_TRACK, CONTROL_FX_INDEX, 1, 1)
        end

        if  reaper.ImGui_GetMouseCursor(ctx) < 3 and
            reaper.ImGui_IsMouseDragging(ctx, 0) and
            isDragStartedInActionWindow then

                if reaper.GetTrackAutomationMode(CONTROL_TRACK) == 1 then
                    reaper.SetTrackAutomationMode(CONTROL_TRACK, 4)
                end

                reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_None())

            
        -- Ottieni la posizione normalizzata del mouse
                normalizedX, normalizedY = GetNormalizedMousePosition()
                reaper.TrackFX_SetParam(CONTROL_TRACK, CONTROL_FX_INDEX, 0, normalizedX)
                reaper.TrackFX_SetParam(CONTROL_TRACK, CONTROL_FX_INDEX, 1, normalizedY)
        else
            --local bilbo =  reaper.GetMediaTrackInfo_Value(CONTROL_TRACK, 'P_PROJECT')
            normalizedX = reaper.TrackFX_GetParam(CONTROL_TRACK, CONTROL_FX_INDEX, 0)
            normalizedY = reaper.TrackFX_GetParam(CONTROL_TRACK, CONTROL_FX_INDEX, 1)
            if reaper.GetTrackAutomationMode(CONTROL_TRACK) ~= 1 then
                reaper.SetTrackAutomationMode(CONTROL_TRACK, 1)
            end
        end

        -- Converti le coordinate normalizzate in posizione reale se necessario
        -- Esempio: applicazione diretta senza conversione, poiché la logica IDW utilizza valori normalizzati
        DRAG_X = normalizedX * ACTION_WINDOW_WIDTH
        DRAG_Y = normalizedY * ACTION_WINDOW_HEIGHT

        if needToInitSmoothing == true then
            initSmoothing(DRAG_X, DRAG_Y)
            updateSnapshotIndexList()
        end

        if smoothing_fader_value ~= 0 then
            updateSmoothingTarget(DRAG_X, DRAG_Y)
            updateSmoothingPosition()
        else
            CURRENT_DRAG_X = DRAG_X
            CURRENT_DRAG_Y = DRAG_Y
        end

        CURRENT_DRAG_X = clamp(CURRENT_DRAG_X, 0, ACTION_WINDOW_WIDTH)
        CURRENT_DRAG_Y = clamp(CURRENT_DRAG_Y, 0, ACTION_WINDOW_HEIGHT)

        DRAG_X = clamp(DRAG_X, 0, ACTION_WINDOW_WIDTH)
        DRAG_Y = clamp(DRAG_Y, 0, ACTION_WINDOW_HEIGHT)

        local circle_x, circle_y = windowToScreenCoordinates(CURRENT_DRAG_X, CURRENT_DRAG_Y)
        local dot_x, dot_y = windowToScreenCoordinates(DRAG_X, DRAG_Y)

        drawCircle(circle_x,circle_y, 10, reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1, 1), 4)
        drawDot(dot_x,dot_y, 3, reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1, 1), 4)

         for groupIndex, group in ipairs(grouped_parameters) do
            local pointsForGroup = points_list[groupIndex] -- Ottieni i punti corrispondenti per questo gruppo
            
            -- Calcola il valore interpolato per questo gruppo di punti
            local interpolatedValue = inverseDistanceWeighting(pointsForGroup, CURRENT_DRAG_X, CURRENT_DRAG_Y) -- power = 2 come esempio

            -- Applica questo valore interpolato a tutti i parametri nel gruppo
            if interpolatedValue then
                -- every entry of a group targets the same track/FX/parameter
                local parameter = group[1]
                reaper.TrackFX_SetParam(parameter.track, parameter.fx_index, parameter.param_list_index, interpolatedValue)
            end
        end

        for i = 1, #snapshot_list do
            local snap_x, snap_y = windowToScreenCoordinates(snapshot_list[i].x * ACTION_WINDOW_WIDTH, snapshot_list[i].y * ACTION_WINDOW_HEIGHT)
            drawDistanceLines(snap_x, snap_y, circle_x, circle_y, math.sqrt(ACTION_WINDOW_WIDTH^2 + ACTION_WINDOW_HEIGHT^2), snapshot_list[i].color)
         end

    else
        isInterpolating = false
        needToInitSmoothing = true
    end
end

function getControllerUpdateLDW() 

    if not DRAGGING_BALL then
        isInterpolating = true 
        --reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_None())
        -- Ottieni la posizione normalizzata del mouse
        local normalizedX, normalizedY = 0, 0

        if reaper.ValidatePtr2(0, CONTROL_TRACK, 'MediaTrack*') == false then
            CONTROL_TRACK, CONTROL_FX_INDEX = getControlTrack()
            setControlTrackEnvelopeChunks(CONTROL_TRACK, CONTROL_FX_INDEX)
            reaper.GetFXEnvelope(CONTROL_TRACK, CONTROL_FX_INDEX, 0, 1)
            reaper.GetFXEnvelope(CONTROL_TRACK, CONTROL_FX_INDEX, 1, 1)
        end

        if  reaper.ImGui_GetMouseCursor(ctx) < 3 and
            reaper.ImGui_IsMouseDragging(ctx, 0) and
            isDragStartedInActionWindow then

                reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_None())

                if reaper.GetTrackAutomationMode(CONTROL_TRACK) == 1 then
                    reaper.SetTrackAutomationMode(CONTROL_TRACK, 4)
                end
            
        -- Ottieni la posizione normalizzata del mouse
                normalizedX, normalizedY = GetNormalizedMousePosition()
                reaper.TrackFX_SetParam(CONTROL_TRACK, CONTROL_FX_INDEX, 0, normalizedX)
                reaper.TrackFX_SetParam(CONTROL_TRACK, CONTROL_FX_INDEX, 1, normalizedY)
        else
            --local bilbo =  reaper.GetMediaTrackInfo_Value(CONTROL_TRACK, 'P_PROJECT')
            normalizedX = reaper.TrackFX_GetParam(CONTROL_TRACK, CONTROL_FX_INDEX, 0)
            normalizedY = reaper.TrackFX_GetParam(CONTROL_TRACK, CONTROL_FX_INDEX, 1)
            if reaper.GetTrackAutomationMode(CONTROL_TRACK) ~= 1 then
                reaper.SetTrackAutomationMode(CONTROL_TRACK, 1)
            end
        end

        -- Converti le coordinate normalizzate in posizione reale se necessario
        -- Esempio: applicazione diretta senza conversione, poiché la logica IDW utilizza valori normalizzati
        DRAG_X = normalizedX * ACTION_WINDOW_WIDTH
        DRAG_Y = normalizedY * ACTION_WINDOW_HEIGHT

        if needToInitSmoothing == true then
            initSmoothing(DRAG_X, DRAG_Y)
            updateSnapshotIndexList()
        end

        if smoothing_fader_value ~= 0 then
            updateSmoothingTarget(DRAG_X, DRAG_Y)
            updateSmoothingPosition()
        else
            CURRENT_DRAG_X = DRAG_X
            CURRENT_DRAG_Y = DRAG_Y
        end

        CURRENT_DRAG_X = clamp(CURRENT_DRAG_X, 0, ACTION_WINDOW_WIDTH)
        CURRENT_DRAG_Y = clamp(CURRENT_DRAG_Y, 0, ACTION_WINDOW_HEIGHT)

        DRAG_X = clamp(DRAG_X, 0, ACTION_WINDOW_WIDTH)
        DRAG_Y = clamp(DRAG_Y, 0, ACTION_WINDOW_HEIGHT)

        local circle_x, circle_y = windowToScreenCoordinates(CURRENT_DRAG_X, CURRENT_DRAG_Y)
        local dot_x, dot_y = windowToScreenCoordinates(DRAG_X, DRAG_Y)

        drawCircle(circle_x,circle_y, 10, reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1, 1), 4)
        drawDot(dot_x,dot_y, 3, reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1, 1), 4)

         for groupIndex, group in ipairs(grouped_parameters) do
            local pointsForGroup = points_list[groupIndex] -- Ottieni i punti corrispondenti per questo gruppo
            
            -- Calcola il valore interpolato per questo gruppo di punti
            local interpolatedValue = linearDistanceWeighting(pointsForGroup, CURRENT_DRAG_X, CURRENT_DRAG_Y) -- power = 2 come esempio

            -- Applica questo valore interpolato a tutti i parametri nel gruppo
            if interpolatedValue then
                -- every entry of a group targets the same track/FX/parameter
                local parameter = group[1]
                reaper.TrackFX_SetParam(parameter.track, parameter.fx_index, parameter.param_list_index, interpolatedValue)
            end
        end

        for i = 1, #snapshot_list do
            local snap_x, snap_y = windowToScreenCoordinates(snapshot_list[i].x * ACTION_WINDOW_WIDTH, snapshot_list[i].y * ACTION_WINDOW_HEIGHT)

            local range_in_pixel = snapshot_list[i].range * math.sqrt(ACTION_WINDOW_WIDTH^2 + ACTION_WINDOW_HEIGHT^2)

            drawDistanceLines(snap_x, snap_y, circle_x, circle_y, range_in_pixel)
         end

    else
        isInterpolating = false
        needToInitSmoothing = true
    end
end

function getControllerUpdateNNI() 

    if not DRAGGING_BALL then
        isInterpolating = true 
        --reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_None())
        -- Ottieni la posizione normalizzata del mouse
        local normalizedX, normalizedY = 0, 0

        if reaper.ValidatePtr2(0, CONTROL_TRACK, 'MediaTrack*') == false then
            CONTROL_TRACK, CONTROL_FX_INDEX = getControlTrack()
            setControlTrackEnvelopeChunks(CONTROL_TRACK, CONTROL_FX_INDEX)
            reaper.GetFXEnvelope(CONTROL_TRACK, CONTROL_FX_INDEX, 0, 1)
            reaper.GetFXEnvelope(CONTROL_TRACK, CONTROL_FX_INDEX, 1, 1)
        end

        if  reaper.ImGui_GetMouseCursor(ctx) < 3 and
            reaper.ImGui_IsMouseDragging(ctx, 0) and
            isDragStartedInActionWindow then
                reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_None())
        -- Ottieni la posizione normalizzata del mouse
            
            if reaper.GetTrackAutomationMode(CONTROL_TRACK) == 1 then
                reaper.SetTrackAutomationMode(CONTROL_TRACK, 4)
            end

                normalizedX, normalizedY = GetNormalizedMousePosition()
                reaper.TrackFX_SetParam(CONTROL_TRACK, CONTROL_FX_INDEX, 0, normalizedX)
                reaper.TrackFX_SetParam(CONTROL_TRACK, CONTROL_FX_INDEX, 1, normalizedY)
        else
            --local bilbo =  reaper.GetMediaTrackInfo_Value(CONTROL_TRACK, 'P_PROJECT')
            
            normalizedX = reaper.TrackFX_GetParam(CONTROL_TRACK, CONTROL_FX_INDEX, 0)
            normalizedY = reaper.TrackFX_GetParam(CONTROL_TRACK, CONTROL_FX_INDEX, 1)
        end

        -- Converti le coordinate normalizzate in posizione reale se necessario
        -- Esempio: applicazione diretta senza conversione, poiché la logica IDW utilizza valori normalizzati
        DRAG_X = normalizedX * ACTION_WINDOW_WIDTH
        DRAG_Y = normalizedY * ACTION_WINDOW_HEIGHT

        if needToInitSmoothing == true then
            initSmoothing(DRAG_X, DRAG_Y)
            updateSnapshotIndexList()
        end

        if smoothing_fader_value ~= 0 then
            updateSmoothingTarget(DRAG_X, DRAG_Y)
            updateSmoothingPosition()
        else
            CURRENT_DRAG_X = DRAG_X
            CURRENT_DRAG_Y = DRAG_Y
        end

        CURRENT_DRAG_X = clamp(CURRENT_DRAG_X, 0, ACTION_WINDOW_WIDTH)
        CURRENT_DRAG_Y = clamp(CURRENT_DRAG_Y, 0, ACTION_WINDOW_HEIGHT)

        DRAG_X = clamp(DRAG_X, 0, ACTION_WINDOW_WIDTH)
        DRAG_Y = clamp(DRAG_Y, 0, ACTION_WINDOW_HEIGHT)

        local circle_x, circle_y = windowToScreenCoordinates(CURRENT_DRAG_X, CURRENT_DRAG_Y)
        local dot_x, dot_y = windowToScreenCoordinates(DRAG_X, DRAG_Y)

        drawCircle(circle_x,circle_y, 10, reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1, 1), 4)
        drawDot(dot_x,dot_y, 3, reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1, 1), 4)

        -- one set of weights per frame, shared by every parameter
        local weights = naturalNeighborWeights(CURRENT_DRAG_X, CURRENT_DRAG_Y)

        if weights then
            for groupIndex, group in ipairs(grouped_parameters) do
                local interpolatedValue = naturalNeighborInterpolation(points_list[groupIndex], weights)

                if interpolatedValue then
                    -- every entry of a group targets the same track/FX/parameter
                    local parameter = group[1]
                    reaper.TrackFX_SetParam(parameter.track, parameter.fx_index, parameter.param_list_index, interpolatedValue)
                end
            end

            -- lines to the snapshots that take part: the cursor's natural neighbours
            for i = 1, #snapshot_list do
                if weights[i] and weights[i] > 0 then
                    local snap_x, snap_y = windowToScreenCoordinates(snapshot_list[i].x * ACTION_WINDOW_WIDTH, snapshot_list[i].y * ACTION_WINDOW_HEIGHT)
                    drawDistanceLines(snap_x, snap_y, circle_x, circle_y, math.sqrt(ACTION_WINDOW_WIDTH^2 + ACTION_WINDOW_HEIGHT^2))
                end
            end
        end

    else
        isInterpolating = false
        needToInitSmoothing = true
    end
end

function inverselyProportionalValue(x1, y1, x2, y2, maxDistance)
    -- Calcola la distanza euclidea tra i due punti
    local distance = math.sqrt((x2 - x1)^2 + (y2 - y1)^2)

    -- Verifica per evitare divisione per zero o risultati non validi
    if distance == 0 then
        return 1 -- I punti sono coincidenti, valore massimo
    elseif distance >= maxDistance then
        return 0 -- La distanza è uguale o superiore a maxDistance, valore minimo
    else
        -- Calcola il valore inversamente proporzionale
        return 1 - (distance / maxDistance)
    end
end

function exponentiallyProportionalValue(x1, y1, x2, y2, maxDistance, exponent)
    -- Calcola la distanza euclidea tra i due punti
    local exponent = exponent or 2
    local distance = math.sqrt((x2 - x1)^2 + (y2 - y1)^2)

    -- Verifica per evitare divisione per zero o risultati non validi
    if distance == 0 then
        return 1 -- I punti sono coincidenti, valore massimo
    elseif distance >= maxDistance then
        return 0 -- La distanza è uguale o superiore a maxDistance, valore minimo
    else
        -- Calcola il valore esponenzialmente proporzionale
        return math.exp(-distance / maxDistance * exponent)
    end
end

function logarithmicallyProportionalValue(x1, y1, x2, y2, maxDistance, base, offset)
    -- Calcola la distanza euclidea tra i due punti
    local base = base or 2
    local offset = offset or 200
    local distance = math.sqrt((x2 - x1)^2 + (y2 - y1)^2) + offset

    -- Verifica per evitare divisione per zero o risultati non validi
    if distance - offset == 0 then
        return 1 -- I punti sono coincidenti, valore massimo
    elseif distance - offset >= maxDistance then
        return 0 -- La distanza è uguale o superiore a maxDistance, valore minimo
    else
        -- Calcola il valore logaritmicamente proporzionale
        -- Assicurati che la base del logaritmo sia maggiore di 1 per un decremento positivo
        local adjustedMaxDistance = math.log(maxDistance + offset, base)
        local value = math.log(distance, base) / adjustedMaxDistance
        return 1 - value
    end
end

function isUserMovingWindow(ctx)
    -- Ottiene la posizione corrente della finestra
    local currentWindowPosX, currentWindowPosY = reaper.ImGui_GetWindowPos(ctx)

    -- Inizializza lastWindowPosX e lastWindowPosY al primo ciclo
    if lastWindowPosX == nil or lastWindowPosY == nil then
        lastWindowPosX, lastWindowPosY = currentWindowPosX, currentWindowPosY
        return false
    end

    -- Verifica se la posizione della finestra è cambiata dall'ultimo frame
    local isMoving = currentWindowPosX ~= lastWindowPosX or currentWindowPosY ~= lastWindowPosY

    -- Aggiorna lastWindowPosX e lastWindowPosY per il prossimo ciclo
    lastWindowPosX, lastWindowPosY = currentWindowPosX, currentWindowPosY

    return isMoving
end

function getControllerUpdate()

    -- the control track can be deleted while playing: look it up again before using the pointer
    if reaper.ValidatePtr2(0, CONTROL_TRACK, 'MediaTrack*') == false then
        CONTROL_TRACK, CONTROL_FX_INDEX = getControlTrack()
        setControlTrackEnvelopeChunks(CONTROL_TRACK, CONTROL_FX_INDEX)
        reaper.GetFXEnvelope(CONTROL_TRACK, CONTROL_FX_INDEX, 0, 1)
        reaper.GetFXEnvelope(CONTROL_TRACK, CONTROL_FX_INDEX, 1, 1)
    end

    local automation_mode = reaper.GetTrackAutomationMode(CONTROL_TRACK)

    if reaper.ImGui_IsMouseDragging(ctx, 0) then
        if automation_mode == 1 then
            reaper.SetTrackAutomationMode(CONTROL_TRACK, 4)
        end
    elseif automation_mode ~= 1 then
        reaper.SetTrackAutomationMode(CONTROL_TRACK, 1)
    end

    if INTERPOLATION_MODE == 0 then
        getControllerUpdateIDW()
    elseif INTERPOLATION_MODE == 1 then
        getControllerUpdateNNI()
    elseif INTERPOLATION_MODE == 2 then
        getControllerUpdateLDW()
    end
end

-- Recomputes the pixel position of every interpolation point from its snapshot (window resize).
function refreshPointsPositions()
    for _, pointsForGroup in ipairs(points_list) do
        for _, point in ipairs(pointsForGroup) do
            local snap = snapshot_list[point.snapIndex]
            if snap then
                point.x = snap.x * ACTION_WINDOW_WIDTH
                point.y = snap.y * ACTION_WINDOW_HEIGHT
            end
        end
    end
end

function updateSnapshotIndexList()

    if #snapshot_list <= 1 then
        grouped_parameters = {}
        points_list = {}
        return
    end

    -- project lookups, resolved once per call (they used to run for every parameter of every snapshot pair)
    local track_by_guid = {}
    for i = 0, reaper.CountTracks(0) - 1 do
        local tr = reaper.GetTrack(0, i)
        local guid = reaper.GetTrackGUID(tr)
        if track_by_guid[guid] == nil then track_by_guid[guid] = tr end
    end

    local fx_index_by_track = {} -- track guid -> { fx guid -> index in the chain }
    local function fxIndexInProject(track_guid, track, fx_guid)
        local map = fx_index_by_track[track_guid]
        if not map then
            map = {}
            for i = 0, reaper.TrackFX_GetCount(track) - 1 do
                local guid = reaper.TrackFX_GetFXGUID(track, i)
                if guid and map[guid] == nil then map[guid] = i end
            end
            fx_index_by_track[track_guid] = map
        end
        return map[fx_guid]
    end

    -- post-snap filters, tested once per track / FX / parameter
    local track_allowed = {} -- track guid -> boolean
    local function isTrackAllowed(track_guid, track)
        local allowed = track_allowed[track_guid]
        if allowed == nil then
            local retval, track_name = reaper.GetTrackName(track)
            allowed = not containsAnyFormOf(track_name, IGNORE_TRACKS_POST_SAVE_STRING)
            track_allowed[track_guid] = allowed
        end
        return allowed
    end

    local fx_allowed = {} -- fx guid -> boolean
    local function isFxAllowed(fx_guid, track, fx)
        local allowed = fx_allowed[fx_guid]
        if allowed == nil then
            local retval, fx_name = reaper.TrackFX_GetFXName(track, fx)
            allowed = not containsAnyFormOf(fx_name, IGNORE_FXs_POST_SAVE_STRING)
            fx_allowed[fx_guid] = allowed
        end
        return allowed
    end

    local param_allowed = {} -- fx guid -> { parameter index -> boolean }
    local function isParamAllowed(fx_guid, track, fx, param_index)
        local map = param_allowed[fx_guid]
        if not map then
            map = {}
            param_allowed[fx_guid] = map
        end
        local allowed = map[param_index]
        if allowed == nil then
            local retval, param_name = reaper.TrackFX_GetParamName(track, fx, param_index)
            allowed = not containsAnyFormOf(param_name, IGNORE_PARAMS_POST_SAVE_STRING)
            map[param_index] = allowed
        end
        return allowed
    end

    -- where each track / FX sits inside each snapshot (first match, like the linear searches did)
    local snap_tracks = {} -- snapshot index -> { track guid -> index in track_list }
    local snap_fxs = {}    -- snapshot index -> { index in track_list -> { fx guid -> index in fx_list } }
    for s = 1, #snapshot_list do
        local tracks, fxs = {}, {}
        for t, track_snap in ipairs(snapshot_list[s].track_list) do
            if tracks[track_snap.guid] == nil then tracks[track_snap.guid] = t end
            local map = {}
            for f, fx_snap in ipairs(track_snap.fx_list) do
                if map[fx_snap.guid] == nil then map[fx_snap.guid] = f end
            end
            fxs[t] = map
        end
        snap_tracks[s], snap_fxs[s] = tracks, fxs
    end

    grouped_parameters = {} -- Questo conterrà le liste finali raggruppate
    local group_lookup = {} -- fx guid -> { parameter index -> group }

    for s1 = 1, #snapshot_list do
        local track_list_1 = snapshot_list[s1].track_list

        for s2 = 1, #snapshot_list do
            if s2 ~= s1 then
                local track_list_2 = snapshot_list[s2].track_list
            
                for t = 1, #track_list_1 do
                    local track_snap = track_list_1[t]
                    local track_list_index = snap_tracks[s2][track_snap.guid]
                    local track = track_list_index and track_by_guid[track_snap.guid]
                
                    if track and isTrackAllowed(track_snap.guid, track) then
                        local fx_list_2 = track_list_2[track_list_index].fx_list

                        for f = 1, #track_snap.fx_list do
                            local fx_snap = track_snap.fx_list[f]
                            local fx_list_index = snap_fxs[s2][track_list_index][fx_snap.guid]
                            local fx = fx_list_index and fxIndexInProject(track_snap.guid, track, fx_snap.guid)
                            
                            if fx and isFxAllowed(fx_snap.guid, track, fx) then
                                local param_list_1 = fx_snap.param_list
                                local param_list_2 = fx_list_2[fx_list_index].param_list
                            
                                for p = 1, #param_list_1 do
                                    if param_list_1[p] ~= param_list_2[p] then
                                        local param_index = fx_snap.param_index_list[p]

                                        -- the filter is tested on the parameter's own name (it used to read the
                                        -- name at the list position, which is another parameter once some are ignored)
                                        if param_index and isParamAllowed(fx_snap.guid, track, fx, param_index) then
                                            local groups = group_lookup[fx_snap.guid]
                                            if not groups then
                                                groups = {}
                                                group_lookup[fx_snap.guid] = groups
                                            end

                                            local group = groups[param_index]
                                            if not group then
                                                group = {}
                                                groups[param_index] = group
                                                grouped_parameters[#grouped_parameters + 1] = group
                                            end

                                            -- One entry per snapshot. A snapshot used to be added once per other
                                            -- snapshot holding a different value, which multiplied its weight.
                                            -- s1 is the outer loop, so its entry, if any, is the last one.
                                            local last = group[#group]
                                            if not last or last.snap_index ~= s1 then
                                                group[#group + 1] = parameter:new(track, fx, param_index, param_list_1[p], s1)
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    points_list = {}

    for _, group in ipairs(grouped_parameters) do
        local pointsForGroup = {} -- Lista di punti per l'attuale gruppo di parametri
    
        for _, param in ipairs(group) do
            local snap = snapshot_list[param.snap_index] -- Ottieni lo snapshot basato sull'indice
    
            if snap then -- Controlla se lo snapshot esiste per evitare errori
                local point = {
                    x = snap.x * ACTION_WINDOW_WIDTH,
                    y = snap.y * ACTION_WINDOW_HEIGHT,
                    value = param.param_value,
                    snapIndex = param.snap_index
                }
                table.insert(pointsForGroup, point)
            end
        end
    
        -- Aggiungi i punti generati per questo gruppo alla lista principale dei punti
        table.insert(points_list, pointsForGroup)
    end

end

function saveSelected()
    
    if LAST_TOUCHED_BUTTON_INDEX and reaper.CountTracks(0) > 0 then

        local s = LAST_TOUCHED_BUTTON_INDEX

        local temp_x = snapshot_list[s].x
        local temp_y = snapshot_list[s].y

        local snap_name = snapshot_list[s].name or ('Snap ' .. tostring(s))

        if snapshot_list[s] then
            snapshot_list[s] = proj_snapshot:new(temp_x, temp_y, snap_name, snapshot_list[s].color, snapshot_list[s].range)
        else
            snapshot_list[s] = proj_snapshot:new(temp_x, temp_y, snap_name)
        end

        if INTERPOLATION_MODE == 0 then
            balls[s].color = normalizeAlphaInRange(snapshot_list[s].color,1,1)
        elseif INTERPOLATION_MODE == 1 then
            balls[s].color = reaper.ImGui_ColorConvertDouble4ToU32(1,1,1,1)
        elseif INTERPOLATION_MODE == 2 then  
            balls[s].color = normalizeAlphaInRange(snapshot_list[s].color,1,1)
        end

        local ignore_params = IGNORE_PARAMS_PRE_SAVE_STRING .. ', mtt_mc_'

        for i = 0, reaper.CountTracks(0) - 1 do
            local current_track = reaper.GetTrack(0,i)
            local new_track_snapshot = track_snapshot:new(reaper.GetTrackGUID(current_track))
            table.insert(snapshot_list[s].track_list, new_track_snapshot)

            -- track and FX names are fetched and filtered once, not once per parameter
            local retval, t_name = reaper.GetTrackName(current_track)
            local track_ignored = containsAnyFormOf(t_name, IGNORE_TRACKS_PRE_SAVE_STRING)

            for j = 0, reaper.TrackFX_GetCount(current_track) - 1 do
                local new_fx_snapshot = fx_snapshot:new(reaper.TrackFX_GetFXGUID(current_track, j))
                table.insert(new_track_snapshot.fx_list, new_fx_snapshot)

                local retval, fx_name = reaper.TrackFX_GetFXName(current_track, j)

                if not track_ignored and not containsAnyFormOf(fx_name, IGNORE_FXs_PRE_SAVE_STRING) then
                    for z = 0, reaper.TrackFX_GetNumParams(current_track, j) - 1 do
                        local retval, p_name = reaper.TrackFX_GetParamName(current_track, j, z)
                    
                        if not containsAnyFormOf(p_name, ignore_params) then
                            local param_value = reaper.TrackFX_GetParam(current_track, j, z)
                            table.insert(new_fx_snapshot.param_list, param_value)
                            table.insert(new_fx_snapshot.param_index_list, z)
                        end
                    end
                end
            end
        end

        snapshot_list[s].assigned = true

        updateSnapshotIndexList()
    end

    reaper.MarkProjectDirty(0)

    PROJECT_PATH = reaper.GetProjectPath(0)
end

function checkIfParametersHaveDifferentValues(param_list_1, param_list_2)

    local param_list_indexes = {}
    local retval = false

    for i = 1, #param_list_1 do
        if param_list_1[i] ~= param_list_2[i] then
            table.insert(param_list_indexes, i)
            retval = true
        end
    end

    if retval then
        return true, param_list_indexes
    else
        return false, nil
    end

end

function checkIfSameTrackExists(track, track_list)

    for i = 1, #track_list do
        if track.guid == track_list[i].guid then
            return true, i
        end
    end

    return false, nil
end

function checkIfSameFxExists(fx, fx_list)

    for i = 1, #fx_list do
        if fx.guid == fx_list[i].guid then
            return true, i
        end
    end

    return false, nil
end

function containsAnyFormOf(s, ref_string)

    if not ref_string then return false end

    -- Prepara s rimuovendo gli spazi superflui e convertendola in minuscolo
    local compactS = s:gsub("%s+", ""):lower()

    -- Divide ref_string in base alle virgole, gestendo spazi
    for segment in ref_string:gmatch("[^,]+") do
        -- Rimuove gli spazi all'inizio e alla fine di ogni segmento e controlla per corrispondenze esatte o generiche
        local word = segment:match("^%s*(.-)%s*$")
        local exactMatch = word:match('^"(.*)"$')
        
        if exactMatch then
            -- Se la parola chiave è tra virgolette, cerca corrispondenza esatta in s senza rimuovere gli spazi e convertendo in minuscolo
            if s:lower() == exactMatch:lower() then
                return true
            end
        else
            -- Altrimenti, cerca la parola chiave in qualsiasi punto della stringa compactS
            -- (plain text, spaces removed like in compactS; an empty word matches nothing)
            local compactWord = word:gsub("%s+", ""):lower()
            if compactWord ~= "" and string.find(compactS, compactWord, 1, true) then
                return true
            end
        end
    end

    return false
end

-- An icon button as large as the ImageButton it replaces (the icon plus the
-- frame padding around it), so the toolbar keeps its spacing; a square hover
-- background, the icon drawn by paint(dl, x, y, size, color).
function drawIconButton(name, paint, width, height, color)
    local pad_x, pad_y = reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_FramePadding())
    local x, y = reaper.ImGui_GetCursorScreenPos(ctx)
    local w, h = width + 2 * pad_x, height + 2 * pad_y
    local pressed = reaper.ImGui_InvisibleButton(ctx, name, w, h)
    local dl = reaper.ImGui_GetWindowDrawList(ctx)
    if reaper.ImGui_IsItemHovered(ctx) then
        reaper.ImGui_DrawList_AddRectFilled(dl, x, y, x + w, y + h, reaper.ImGui_GetColor(ctx,
            reaper.ImGui_IsItemActive(ctx) and reaper.ImGui_Col_ButtonActive() or reaper.ImGui_Col_ButtonHovered()))
    end
    -- the drawn icon a little smaller than the button's box (2026-12-02); the gear
    -- keeps the whole box: FMOD Sync's proportions are already small
    local size = math.min(width, height)
    if paint ~= paint_gear then size = math.floor(size * ICON_SCALE + 0.5) end
    -- the *_icon_color of a button is set only after its first frame (hover
    -- state): until then, the text colour
    color = color or reaper.ImGui_GetColor(ctx, reaper.ImGui_Col_Text())
    paint(dl, math.floor(x + (w - size) / 2), math.floor(y + (h - size) / 2), size, color)
    return pressed
end

local saveShortcutWasDown = false

function mainWindow()

    -- the first icon at the window padding, as the gear at the right end
    reaper.ImGui_SetCursorPosY(ctx, reaper.ImGui_GetCursorPosY(ctx) - 5)

    if drawIconButton('Save Selected', paint_camera, 25, 25, save_icon_color) then
        saveSelected()
    end

    if reaper.ImGui_IsItemHovered(ctx) then
        if reaper.ImGui_IsMouseDown(ctx, 0) then
            if LAST_TOUCHED_BUTTON_INDEX then
                save_icon_color = snapshot_list[LAST_TOUCHED_BUTTON_INDEX].color--reaper.ImGui_ColorConvertDouble4ToU32(1,1,1,0.8)
            else
                save_icon_color = reaper.ImGui_ColorConvertDouble4ToU32(1,1,1,0.8)
            end
        else
            save_icon_color = reaper.ImGui_ColorConvertDouble4ToU32(1,1,1,1)
        end
    else
        save_icon_color = reaper.ImGui_ColorConvertDouble4ToU32(1,1,1,0.8)
    end

    reaper.ImGui_SameLine(ctx)

    
    reaper.ImGui_SetCursorPosX(ctx, reaper.ImGui_GetCursorPosX(ctx) - 6)
    --if reaper.ImGui_ImageButton(ctx, 'Clear', bin_icon, 20, 20 ) then
    if drawIconButton('Clear', paint_trash, 23, 23, bin_icon_color) then
        for k in pairs (snapshot_list) do
            snapshot_list = {}
            grouped_parameters = {}
            points_list = {}
            balls = {}
        end
        LAST_TOUCHED_BUTTON_INDEX = nil
    end

    if reaper.ImGui_IsItemHovered(ctx) then
        if reaper.ImGui_IsMouseDown(ctx, 0) then
            bin_icon_color = reaper.ImGui_ColorConvertDouble4ToU32(1,1,1,0.8)
        else
            bin_icon_color = reaper.ImGui_ColorConvertDouble4ToU32(1,1,1,1)
        end
    else
        bin_icon_color = reaper.ImGui_ColorConvertDouble4ToU32(1,1,1,0.8)
    end

    reaper.ImGui_SameLine(ctx)
    --reaper.ImGui_SetCursorPosX(ctx, reaper.ImGui_GetCursorPosX(ctx) + 2)
    reaper.ImGui_SetCursorPosY(ctx, reaper.ImGui_GetCursorPosY(ctx) +5)--+ 3)
    reaper.ImGui_Text(ctx, 'Smooth:')
    reaper.ImGui_SameLine(ctx)
    reaper.ImGui_SetCursorPosY(ctx, reaper.ImGui_GetCursorPosY(ctx) +3)--+ 3)
    reaper.ImGui_SetNextItemWidth(ctx, 40)
    local retval = false
    retval, smoothing_fader_value = reaper.ImGui_DragDouble(ctx, '##SmoothingValue', smoothing_fader_value, 0.01, 0, 1, '%.2f', reaper.ImGui_SliderFlags_AlwaysClamp())
    smoothing = (1 - smoothing_fader_value) * smoothing_max_value
    
    if snapshot_list[LAST_TOUCHED_BUTTON_INDEX] then

        reaper.ImGui_SameLine(ctx)
        reaper.ImGui_SetCursorPosX(ctx, reaper.ImGui_GetCursorPosX(ctx) + 2)
        --reaper.ImGui_SetCursorPosY(ctx, reaper.ImGui_GetCursorPosY(ctx) + 3)
        reaper.ImGui_SetCursorPosY(ctx, reaper.ImGui_GetCursorPosY(ctx) +2)
        reaper.ImGui_Text(ctx, 'Range:')
        reaper.ImGui_SameLine(ctx)
        reaper.ImGui_SetCursorPosY(ctx, reaper.ImGui_GetCursorPosY(ctx) +3)
        reaper.ImGui_SetNextItemWidth(ctx, 40)
        local retval = false

        retval, range_fader_value = reaper.ImGui_DragDouble(ctx, '##Range', snapshot_list[LAST_TOUCHED_BUTTON_INDEX].range, 0.01, 0, 1, '%.2f', reaper.ImGui_SliderFlags_AlwaysClamp())
        if retval then
            snapshot_list[LAST_TOUCHED_BUTTON_INDEX].range = range_fader_value
        end
    else
        --retval, range_fader_value = reaper.ImGui_DragDouble(ctx, '##RangeFake', range_fader_value, 0.01, 0, 1, '%.2f', reaper.ImGui_SliderFlags_AlwaysClamp())
    end

    reaper.ImGui_SameLine(ctx)
    reaper.ImGui_SetNextItemWidth(ctx, 60)
    reaper.ImGui_SetCursorPosX(ctx, reaper.ImGui_GetCursorPosX(ctx) + 5)
    reaper.ImGui_SetCursorPosY(ctx, reaper.ImGui_GetCursorPosY(ctx) +2)

    if snapshot_list[LAST_TOUCHED_BUTTON_INDEX] then

        --reaper.ImGui_SameLine(ctx)

        --reaper.ImGui_SetCursorPosX(ctx, reaper.ImGui_GetWindowWidth(ctx) - 35 - 35 - 33)            
                        
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), snapshot_list[LAST_TOUCHED_BUTTON_INDEX].color)
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), snapshot_list[LAST_TOUCHED_BUTTON_INDEX].color)
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(), snapshot_list[LAST_TOUCHED_BUTTON_INDEX].color)

        local retval = reaper.ImGui_Button(ctx, '##selected_snap_color', 25, 25 )

        reaper.ImGui_PopStyleColor(ctx)
        reaper.ImGui_PopStyleColor(ctx)
        reaper.ImGui_PopStyleColor(ctx)

        if retval then
            colorPickerWindowState = not colorPickerWindowState
        end

    else
        colorPickerWindowState = false
    end

    local textEditWidth = MAIN_WINDOW_WIDTH - 35 - 60 - 110 - 110 - 85 -- 100

    if LAST_TOUCHED_BUTTON_INDEX and snapshot_list[LAST_TOUCHED_BUTTON_INDEX] then
        reaper.ImGui_SameLine(ctx)
        reaper.ImGui_SetNextItemWidth(ctx, textEditWidth)
        reaper.ImGui_SetCursorPosY(ctx, reaper.ImGui_GetCursorPosY(ctx) +3)
        local rv
        rv, snapshot_list[LAST_TOUCHED_BUTTON_INDEX].name = reaper.ImGui_InputText(ctx, '##ti'.. tostring(LAST_TOUCHED_BUTTON_INDEX), snapshot_list[LAST_TOUCHED_BUTTON_INDEX].name, reaper.ImGui_InputTextFlags_EnterReturnsTrue())

        if reaper.ImGui_IsItemDeactivatedAfterEdit(ctx) then 
            is_name_edited = false
        end

        if reaper.ImGui_IsItemActivated(ctx) then
            is_name_edited = true
        end
        reaper.ImGui_SameLine(ctx)
        reaper.ImGui_SetCursorPosX(ctx, reaper.ImGui_GetCursorPosX(ctx) + 10)
    else
        reaper.ImGui_SameLine(ctx)
        reaper.ImGui_SetCursorPosX(ctx, reaper.ImGui_GetCursorPosX(ctx) + textEditWidth + 18)
    end
    
    reaper.ImGui_SameLine(ctx)

    -- Gear and link at the right end, as far from the edge as the first icon is
    -- from the left one (window padding), the link right before the gear.
    local frame_pad_x = reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_FramePadding())
    local window_pad_x = reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_WindowPadding())
    local icon_w = 25 + 2 * frame_pad_x
    local gear_x = reaper.ImGui_GetWindowWidth(ctx) - window_pad_x - icon_w
    reaper.ImGui_SetCursorPosX(ctx, gear_x)
    
    if drawIconButton('Preferences', paint_gear, 25, 25, pref_icon_color) then
        preferencesWindowState = not preferencesWindowState
    end

    if reaper.ImGui_IsItemHovered(ctx) then
        if reaper.ImGui_IsMouseDown(ctx, 0) then
            pref_icon_color = reaper.ImGui_ColorConvertDouble4ToU32(1,1,1,0.8)
        else
            pref_icon_color = reaper.ImGui_ColorConvertDouble4ToU32(1,1,1,1)
        end
    else
        pref_icon_color = reaper.ImGui_ColorConvertDouble4ToU32(1,1,1,0.8)
    end

--[[     if reaper.ImGui_ImageButton(ctx, 'Preferences', cog_icon, 20, 20 ) then
        preferencesWindowState = not preferencesWindowState
    end ]]

    reaper.ImGui_SameLine(ctx)

    reaper.ImGui_SetCursorPosX(ctx, gear_x - icon_w)

    local link_button_retval = false

--[[     if LINK_TO_CONTROLLER == true then
        link_button_retval = reaper.ImGui_ImageButton(ctx, 'Link to Controller', link_icon, 20, 20, nil, nil, nil, nil, nil, nil)
    else
        link_button_retval = reaper.ImGui_ImageButton(ctx, 'Link to Controller', link_icon, 20, 20, nil, nil, nil, nil, nil, reaper.ImGui_ColorConvertDouble4ToU32(0.5,0.5,0.5,0.5))
    end ]]

    if LINK_TO_CONTROLLER == true then
        link_button_retval = drawIconButton('Link to Controller', paint_link, 25, 25, link_icon_color)

        if reaper.ImGui_IsItemHovered(ctx) then
            if reaper.ImGui_IsMouseDown(ctx, 0) then
                link_icon_color = reaper.ImGui_ColorConvertDouble4ToU32(0,1,0,0.8)
            else
                link_icon_color = reaper.ImGui_ColorConvertDouble4ToU32(0,1,0,1)
            end
        else
            link_icon_color = reaper.ImGui_ColorConvertDouble4ToU32(0,1,0,0.8)
        end

    else
        link_button_retval = drawIconButton('Link to Controller', paint_link, 25, 25, link_icon_color)

        if reaper.ImGui_IsItemHovered(ctx) then
            if reaper.ImGui_IsMouseDown(ctx, 0) then
                link_icon_color = reaper.ImGui_ColorConvertDouble4ToU32(1,1,1,0.8)
            else
                link_icon_color = reaper.ImGui_ColorConvertDouble4ToU32(1,1,1,1)
            end
        else
            link_icon_color = reaper.ImGui_ColorConvertDouble4ToU32(1,1,1,0.8)
        end
    end


    if link_button_retval then
        
        reaper.ImGui_SetKeyboardFocusHere(ctx, -1)
        local ctrlDown = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_LeftCtrl())
        local shiftDown = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_LeftShift())

        local controlTrack, fx_index = getControlTrack()

        if shiftDown then
            --boolean reaper.SetEnvelopeStateChunk(TrackEnvelope env, string str, boolean isundo)
            local envelope = reaper.GetFXEnvelope(controlTrack, fx_index, 0, 0)
            reaper.DeleteEnvelopePointRange(envelope, -math.huge, math.huge)
            
            reaper.SetEnvelopePoint(envelope, 0, 0, 0.5)

            local envelope = reaper.GetFXEnvelope(controlTrack, fx_index, 1, 0)
            reaper.DeleteEnvelopePointRange(envelope, -math.huge, math.huge)

            reaper.SetEnvelopePoint(envelope, 0, 0, 0.5)

            reaper.TrackFX_SetParam(controlTrack, fx_index, 0, 0.5)
            reaper.TrackFX_SetParam(controlTrack, fx_index, 1, 0.5)

            reaper.UpdateArrange()

            

        end

        if ctrlDown then
            if reaper.GetMediaTrackInfo_Value(controlTrack, "B_SHOWINTCP") == 0 then
                setControlTrackVisibility(controlTrack, true)
            else
                setControlTrackVisibility(controlTrack, false)
            end

            reaper.TrackList_AdjustWindows(false)

        end

        if (not shiftDown) and (not ctrlDown) then 
            LINK_TO_CONTROLLER = not LINK_TO_CONTROLLER
        end
        
    end

    

    reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_FrameRounding(), 0)
    reaper.ImGui_SetCursorPosX(ctx, WIDTH_OFFSET * 0.5 - 1)
    reaper.ImGui_SetCursorPosY(ctx, reaper.ImGui_GetCursorPosY(ctx) - 2)

    --reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBg(), reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1, 1))
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBg(), reaper.ImGui_ColorConvertDouble4ToU32(0.1, 0.1, 0.1, 2))

    reaper.ImGui_BeginChild(ctx, 'MovementWindow', ACTION_WINDOW_WIDTH, ACTION_WINDOW_HEIGHT,   reaper.ImGui_ChildFlags_FrameStyle()
                                                                                                    | reaper.ImGui_ChildFlags_AutoResizeX()
                                                                                                    | reaper.ImGui_ChildFlags_AutoResizeY()
                                                                                                    | reaper.ImGui_ChildFlags_AlwaysUseWindowPadding()
                                                                                                    | reaper.ImGui_ChildFlags_Borders()
                                                                                                    | reaper.ImGui_ChildFlags_AlwaysAutoResize(),
                                                                                                    reaper.ImGui_WindowFlags_NoScrollbar()
)
    reaper.ImGui_PopStyleVar(ctx)

    if reaper.ImGui_IsMouseClicked(ctx, 0) then
        local MOUSE_CLICKED_POSITION_X, MOUSE_CLICKED_POSITION_Y = reaper.ImGui_GetMouseClickedPos(ctx, 0)
        if validateWindowCoordinates(MOUSE_CLICKED_POSITION_X, MOUSE_CLICKED_POSITION_Y) then
            isDragStartedInActionWindow = true
        end
    end

    if reaper.ImGui_IsMouseReleased(ctx, 0) then
        isDragStartedInActionWindow = false
    end
        

    if INTERPOLATION_MODE == 0 then
        local x,y = reaper.ImGui_GetWindowPos(ctx)
        reaper.ImGui_DrawList_AddRectFilled(reaper.ImGui_GetWindowDrawList(ctx), x, y, x + ACTION_WINDOW_WIDTH, y + ACTION_WINDOW_HEIGHT, reaper.ImGui_ColorConvertDouble4ToU32(0.085,0.085,0.085,1))
        reaper.ImGui_DrawList_AddRect(reaper.ImGui_GetForegroundDrawList(ctx), x, y, x + ACTION_WINDOW_WIDTH, y + ACTION_WINDOW_HEIGHT, reaper.ImGui_ColorConvertDouble4ToU32(0.2,0.2,0.2,1))
    elseif INTERPOLATION_MODE == 1 then
        local x,y = reaper.ImGui_GetWindowPos(ctx)
        reaper.ImGui_DrawList_AddRectFilled(reaper.ImGui_GetWindowDrawList(ctx), x, y, x + ACTION_WINDOW_WIDTH, y + ACTION_WINDOW_HEIGHT, reaper.ImGui_ColorConvertDouble4ToU32(0.085,0.085,0.085,1))
        drawVoronoi()
        reaper.ImGui_DrawList_AddRect(reaper.ImGui_GetForegroundDrawList(ctx), x, y, x + ACTION_WINDOW_WIDTH, y + ACTION_WINDOW_HEIGHT, reaper.ImGui_ColorConvertDouble4ToU32(0.2,0.2,0.2,1))
    elseif INTERPOLATION_MODE == 2 then
        local x,y = reaper.ImGui_GetWindowPos(ctx)
        if #snapshot_list >= 1 then
            
            reaper.ImGui_DrawList_AddRectFilled(reaper.ImGui_GetWindowDrawList(ctx), x, y, x + ACTION_WINDOW_WIDTH, y + ACTION_WINDOW_HEIGHT, reaper.ImGui_ColorConvertDouble4ToU32(0,0,0,1))
            drawSpheres()
        else
            reaper.ImGui_DrawList_AddRectFilled(reaper.ImGui_GetWindowDrawList(ctx), x, y, x + ACTION_WINDOW_WIDTH, y + ACTION_WINDOW_HEIGHT, reaper.ImGui_ColorConvertDouble4ToU32(0.085,0.085,0.085,1))
        end
            reaper.ImGui_DrawList_AddRect(reaper.ImGui_GetForegroundDrawList(ctx), x, y, x + ACTION_WINDOW_WIDTH, y + ACTION_WINDOW_HEIGHT, reaper.ImGui_ColorConvertDouble4ToU32(0.2,0.2,0.2,1))
        
    end

    if not isInterpolating and not isInfoStringHovered then
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), reaper.ImGui_ColorConvertDouble4ToU32(2, 2, 2, 0.9))
    else
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1, 0.1))
    end

    reaper.ImGui_PushFont(ctx, nil, SMALL_FONT_SIZE)
    -- bottom-left corner, as far from the bottom as from the left (HELP_MARGIN)
    local help_text = "Right-Click: make a snapshot of current FXs\nLeft-Drag on Snapshot: move\nShift + Left-Click on Snapshot: remove\nLeft-Click on Snapshot: select and load FXs values\nMouse-Wheel on Snapshot: adjust range\nCtrl + Mouse-Wheel: adjust Smooth\nLeft-Drag: interpolate"
    local _, help_h = reaper.ImGui_CalcTextSize(ctx, help_text)
    reaper.ImGui_SetCursorPosY(ctx, ACTION_WINDOW_HEIGHT - HELP_MARGIN - help_h)
    reaper.ImGui_SetCursorPosX(ctx, HELP_MARGIN)
    reaper.ImGui_Text(ctx, help_text)
    reaper.ImGui_PopFont(ctx)
    reaper.ImGui_PopStyleColor(ctx)
    
    local x1, y1 = reaper.ImGui_GetItemRectMin(ctx)
    local x2, y2 = reaper.ImGui_GetItemRectMax(ctx)

    if IsAnyPointInsideRect(snapshot_list, {x1, y1, x2, y2})then
        isInfoStringHovered = true
    else
        isInfoStringHovered = false
    end 

    onRightClick()
    drawSnapshots()

    if LINK_TO_CONTROLLER == false and osc_touch == false then
        onDragLeftMouse()
    end

    if osc_touch == true then
        onOSCUpdate()
    end

    if LINK_TO_CONTROLLER == true then
        if reaper.GetPlayState() == 1 then
            if PLAY_STATE == false then
                CONTROL_TRACK, CONTROL_FX_INDEX = getControlTrack()
                setControlTrackEnvelopeChunks(CONTROL_TRACK, CONTROL_FX_INDEX)
                needToInitSmoothing = true
                updateSnapshotIndexList()
                PLAY_STATE = true
            end

            getControllerUpdate()

        end

        if reaper.GetPlayState() == 0 then
            if PLAY_STATE == true then
                PLAY_STATE = false
                isInterpolating = false
                needToInitSmoothing = true
            end
        end
        
    end

    if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Space()) and is_name_edited == false then

        if reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_LeftShift()) then
            reaper.Main_OnCommand(reaper.NamedCommandLookup(ON_SHIFT_SPACEBAR_PRESSED), 0)
        else
            reaper.Main_OnCommand(reaper.NamedCommandLookup(ON_SPACEBAR_PRESSED), 0)
        end
    end
    

    -- once per key press: the action used to run on every frame while the keys were held
    local saveShortcutDown = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_LeftCtrl()) and reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_S())
    if saveShortcutDown and not saveShortcutWasDown then
        reaper.Main_OnCommand(reaper.NamedCommandLookup(ON_CMD_S_PRESSED), 0)
    end
    saveShortcutWasDown = saveShortcutDown


    if reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_LeftCtrl()) and reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_W()) then
        quit = true
    end

        if reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_LeftCtrl()) and reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_Q()) then
        quit = true
    end
    
    local mouse_x, mouse_y = reaper.ImGui_GetMousePos(ctx)

    local hoveringSnapshot = false

    -- read once per frame instead of once per snapshot
    local area_x, area_y = reaper.ImGui_GetWindowPos(ctx)
    local area_w, area_h = reaper.ImGui_GetWindowWidth(ctx), reaper.ImGui_GetWindowHeight(ctx)
    local mouse_wheel = reaper.ImGui_GetMouseWheel(ctx)
    local ctrl_down = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_LeftCtrl())

    for i = 1, #snapshot_list do
        local snap_x, snap_y = area_x + snapshot_list[i].x * area_w, area_y + snapshot_list[i].y * area_h
        
        if checkIfPointsAreaOverlapped(mouse_x, mouse_y, snap_x, snap_y, 6) and not ctrl_down then
            if mouse_wheel > 0 and snapshot_list[i].range < 1 then
                snapshot_list[i].range = snapshot_list[i].range + 0.02 
            elseif mouse_wheel < 0 and snapshot_list[i].range >= 0 then
                snapshot_list[i].range = snapshot_list[i].range - 0.02
                if snapshot_list[i].range < 0.01 then snapshot_list[i].range = 0 end
            end

            hoveringSnapshot = true
        end    
    end

    --reaper.ShowConsoleMsg(tostring(reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_LeftShift())))

    if reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_LeftSuper()) and not hoveringSnapshot then
        if mouse_wheel > 0 and smoothing_fader_value < 1 then
            smoothing_fader_value = smoothing_fader_value + 0.02
        elseif mouse_wheel < 0 and smoothing_fader_value >= 0 then
            smoothing_fader_value = smoothing_fader_value - 0.02
            if smoothing_fader_value < 0.01 then smoothing_fader_value = 0 end
        end
    end

    reaper.ImGui_PopStyleColor(ctx)

    reaper.ImGui_EndChild(ctx)
    
end

function checkIfPointsAreaOverlapped(x1, y1, x2, y2, pixelTolerance)

        -- Calcola la distanza tra il mouse e il punto di riferimento
        local deltaX = x2 - x1
        local deltaY = y2 - y1
        local distanzaDalPunto = math.sqrt(deltaX^2 + deltaY^2)
    
        -- Verifica se il mouse è all'interno del range specificato
        return distanzaDalPunto <= pixelTolerance
end

function IsAnyPointInsideRect(points, rect)
    -- points: lista di punti dove ogni punto è un table {x, y}
    -- rect: un table che rappresenta il rettangolo con {x1, y1, x2, y2},
    -- dove (x1, y1) sono le coordinate dell'angolo superiore sinistro,
    -- e (x2, y2) quelle dell'angolo inferiore destro del rettangolo.
    --reaper.ShowConsoleMsg(#rect)
    for _, point in ipairs(points) do
        local x, y = windowToScreenCoordinates(point.x * ACTION_WINDOW_WIDTH, point.y * ACTION_WINDOW_HEIGHT)
        if x >= rect[1] and x <= rect[3] and y >= rect[2] and y <= rect[4] then
            return true -- Almeno un punto è dentro al rettangolo
        end
    end
    
    return false -- Nessun punto è dentro al rettangolo
end

function IsMouseStillForXSeconds(ctx, threshold)
    -- Ottiene la posizione corrente del mouse
    local mouseX, mouseY = reaper.ImGui_GetMousePos(ctx)

    -- Controlla se la posizione del mouse è cambiata
    if mouseX ~= lastMousePosX or mouseY ~= lastMousePosY then
        -- Aggiorna l'ultima posizione del mouse e il tempo
        lastMousePosX, lastMousePosY = mouseX, mouseY
        lastTimeMouseMoved = reaper.time_precise()
    end

    -- Calcola la differenza di tempo da quando il mouse si è mosso l'ultima volta
    local timeSinceLastMove = reaper.time_precise() - lastTimeMouseMoved

    -- Controlla se il tempo da quando il mouse si è mosso l'ultima volta è maggiore del threshold
    return timeSinceLastMove >= threshold
end

function whichPointIsInThisPolygon(puntiPoligono, listaPunti) -- :)
    local function puntoInterno(x, y, xp, yp)
        local npol = #xp
        local j = npol
        local c = false
        for i = 1, npol do
            if (((yp[i] <= y) and (y < yp[j])) or ((yp[j] <= y) and (y < yp[i]))) and
               (x < (xp[j] - xp[i]) * (y - yp[i]) / (yp[j] - yp[i]) + xp[i]) then
                c = not c
            end
            j = i
        end
        return c
    end

    local xp = {}
    local yp = {}
    for i = 1, #puntiPoligono, 2 do
        table.insert(xp, puntiPoligono[i])
        table.insert(yp, puntiPoligono[i+1])
    end

    for i, punto in ipairs(listaPunti) do
        if puntoInterno(punto.x, punto.y, xp, yp) then
            return i -- Restituisce l'indice del primo punto interno
        end
    end

    return nil -- Nessun punto trovato all'interno del poligono
end

local VORONOI_LINE_COLOR = 0x000000FF -- opaque black (RGBA)
local voronoiScreenPolys = nil        -- one vertex array per polygon, in screen coordinates
local voronoiScreenX, voronoiScreenY  -- window position those arrays were built for
local voronoiBuiltW, voronoiBuiltH    -- size of the action area the diagram was computed for

function drawVoronoi()
    
    if #snapshot_list > 1 then

        local window_x, window_y = reaper.ImGui_GetWindowPos(ctx)
        local window_w, window_h = reaper.ImGui_GetWindowWidth(ctx), reaper.ImGui_GetWindowHeight(ctx)

        if needToUpdateVoronoi or window_w ~= voronoiBuiltW or window_h ~= voronoiBuiltH then

            snapPointsForVoronoi = {}

            snapIndexRelatedToPoly = {}

            for i = 1, #snapshot_list do
                table.insert(snapPointsForVoronoi, {x = snapshot_list[i].x * window_w, y = snapshot_list[i].y * window_h})
            end

            ivoronoi = voronoilib:new(#snapshot_list,snapPointsForVoronoi,1,0,0,window_w,window_h)
            
            -- which snapshot owns each polygon: once per diagram
            for v = 1, #ivoronoi.polygons do
                snapIndexRelatedToPoly[v] = whichPointIsInThisPolygon(ivoronoi.polygons[v].points, snapPointsForVoronoi) or v
            end

            voronoiScreenPolys = nil
            voronoiBuiltW, voronoiBuiltH = window_w, window_h
            needToUpdateVoronoi = false
        end

        -- screen-space vertex arrays: rebuilt when the diagram or the window position changes
        if not voronoiScreenPolys or voronoiScreenX ~= window_x or voronoiScreenY ~= window_y then
            voronoiScreenPolys = {}

            for v = 1, #ivoronoi.polygons do
                local points = ivoronoi.polygons[v].points
                local polygon_verts = {}

                for i = 1, #points, 2 do
                    polygon_verts[i] = window_x + points[i]
                    polygon_verts[i + 1] = window_y + points[i + 1]
                end

                voronoiScreenPolys[v] = reaper.new_array(polygon_verts, #polygon_verts)
            end

            voronoiScreenX, voronoiScreenY = window_x, window_y
        end

        local draw_list = reaper.ImGui_GetWindowDrawList(ctx)

        for v = 1, #ivoronoi.polygons do
            local snap = snapshot_list[snapIndexRelatedToPoly[v]]
            if snap then
                reaper.ImGui_DrawList_AddConvexPolyFilled(draw_list, voronoiScreenPolys[v], snap.color)
            end
        end

        -- borders once, above every polygon (they were redrawn after each polygon)
        for index,segment in pairs(ivoronoi.segments) do
            reaper.ImGui_DrawList_AddLine(draw_list, window_x + segment.startPoint.x, window_y + segment.startPoint.y, window_x + segment.endPoint.x, window_y + segment.endPoint.y, VORONOI_LINE_COLOR, 1)
        end
    else
        if #snapshot_list == 1 then

            local polygon_verts = {}

            local x, y = windowToScreenCoordinates(0, 0)
            table.insert(polygon_verts, x)
            table.insert(polygon_verts, y)

            x, y = windowToScreenCoordinates(reaper.ImGui_GetWindowWidth(ctx), 0)
            table.insert(polygon_verts, x)
            table.insert(polygon_verts, y)

            x, y = windowToScreenCoordinates(reaper.ImGui_GetWindowWidth(ctx), reaper.ImGui_GetWindowHeight(ctx))
            table.insert(polygon_verts, x)
            table.insert(polygon_verts, y)

            x, y = windowToScreenCoordinates(0, reaper.ImGui_GetWindowHeight(ctx))
            table.insert(polygon_verts, x)
            table.insert(polygon_verts, y)

            reaper.ImGui_DrawList_AddConvexPolyFilled(reaper.ImGui_GetWindowDrawList(ctx), reaper.new_array(polygon_verts, #polygon_verts), snapshot_list[1].color)
        end
    end
end

function drawSpheres()
    for i = 1, #snapshot_list do
        local x, y = windowToScreenCoordinates(snapshot_list[i].x * ACTION_WINDOW_WIDTH, snapshot_list[i].y * ACTION_WINDOW_HEIGHT)
        local new_color = normalizeAlphaInRange(snapshot_list[i].color, 0.1, 0.2)
        drawDot(x, y, snapshot_list[i].range * math.sqrt(ACTION_WINDOW_WIDTH^2 + ACTION_WINDOW_HEIGHT^2), new_color)
        --reaper.ImGui_DrawList_AddCircleFilled(ImGui_DrawList draw_list, number center_x, number center_y, number radius, integer col_rgba, optional integer num_segmentsIn)
    end
end

function normalizeAlphaInRange(coloreOriginale, alphaMin, alphaMax)

    local R = (coloreOriginale >> 24) & 0xFF
    local G = (coloreOriginale >> 16) & 0xFF
    local B = (coloreOriginale >> 8) & 0xFF
    local alphaOriginale = coloreOriginale & 0xFF
    
    -- Converti l'alpha originale in un valore compreso tra 0 e 1
    local alphaNormalizzato = alphaOriginale / 255
    
    -- Calcola il nuovo alpha basato sul range specificato
    -- Qui mappiamo l'alpha originale (già normalizzato) direttamente nel nuovo range
    local nuovoAlpha = alphaMin + (alphaNormalizzato * (alphaMax - alphaMin))
    
    -- Converti il nuovo alpha normalizzato in un valore intero compreso tra 0 e 255
    local alphaInt = math.floor(nuovoAlpha * 255)
    
    -- Combina R, G, B e il nuovo alpha per creare il nuovo colore
    return (R << 24) | (G << 16) | (B << 8) | alphaInt
end

function setAlphaMax(color)
    -- Estrai i componenti R, G, B dal colore originale
    local R = (color >> 16) & 0xFF
    local G = (color >> 8) & 0xFF
    local B = color & 0xFF
    
    -- Imposta l'alpha al massimo (255)
    local alphaMax = 255
    
    -- Combina R, G, B e il nuovo alpha per creare il nuovo colore
    local nuovoColore = (R << 16) | (G << 8) | B | (alphaMax << 24)
    --local nuovoColoreU32 = (a << 24) | (r << 16) | (g << 8) | b
    return nuovoColore
end

function preferencesWindow()

    -- IGNORE PARAMETERS (PRE-SAVE)
    reaper.ImGui_Text(ctx, 'Ignore Parameters')
    --reaper.ImGui_Text(ctx, 'Pre Save')
    reaper.ImGui_PushFont(ctx, nil, SPACER_FONT_SIZE)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_PopFont(ctx)
    reaper.ImGui_SetNextItemWidth(ctx, PREF_WINDOW_WIDTH - 85)

    local rv, rs = reaper.ImGui_InputText(ctx, 'pre-snap##IgnoreParamsPreSave', IGNORE_PARAMS_PRE_SAVE_STRING, reaper.ImGui_InputTextFlags_EnterReturnsTrue())

    if rv then IGNORE_PARAMS_PRE_SAVE_STRING = rs end

    if reaper.ImGui_IsItemDeactivatedAfterEdit(ctx) then 
        is_name_edited = false
    end

    if reaper.ImGui_IsItemActivated(ctx) then
        is_name_edited = true
    end

    reaper.ImGui_PushFont(ctx, nil, SPACER_FONT_SIZE)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_PopFont(ctx)
    reaper.ImGui_SetNextItemWidth(ctx, PREF_WINDOW_WIDTH - 85)

    local rv, rs = reaper.ImGui_InputText(ctx, 'post-snap##IgnoreParamsPostSave', IGNORE_PARAMS_POST_SAVE_STRING, reaper.ImGui_InputTextFlags_EnterReturnsTrue())

    if rv then IGNORE_PARAMS_POST_SAVE_STRING = rs end

    if reaper.ImGui_IsItemDeactivatedAfterEdit(ctx) then 
        is_name_edited = false
    end

    if reaper.ImGui_IsItemActivated(ctx) then
        is_name_edited = true
    end

    reaper.ImGui_PushFont(ctx, nil, SPACER_FONT_SIZE)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_PopFont(ctx)


    -- IGNORE FX PRE-SAVE
    reaper.ImGui_Text(ctx, 'Ignore Fx')
    reaper.ImGui_PushFont(ctx, nil, SPACER_FONT_SIZE)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_PopFont(ctx)
    reaper.ImGui_SetNextItemWidth(ctx, PREF_WINDOW_WIDTH - 85)
    
    local rv, rs = reaper.ImGui_InputText(ctx, 'pre-snap##IgnoreFXsPreSave', IGNORE_FXs_PRE_SAVE_STRING, reaper.ImGui_InputTextFlags_EnterReturnsTrue())
    
    if rv then IGNORE_FXs_PRE_SAVE_STRING = rs end
    
    if reaper.ImGui_IsItemDeactivatedAfterEdit(ctx) then 
        is_name_edited = false
    end
    
    if reaper.ImGui_IsItemActivated(ctx) then
        is_name_edited = true
    end
    
    
    -- IGNORE FX POST-SAVE
    reaper.ImGui_PushFont(ctx, nil, SPACER_FONT_SIZE)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_PopFont(ctx)
    reaper.ImGui_SetNextItemWidth(ctx, PREF_WINDOW_WIDTH - 85)
        
    local rv, rs = reaper.ImGui_InputText(ctx, 'post-snap##IgnoreFXsPostSave', IGNORE_FXs_POST_SAVE_STRING, reaper.ImGui_InputTextFlags_EnterReturnsTrue())
        
    if rv then IGNORE_FXs_POST_SAVE_STRING = rs end
        
    if reaper.ImGui_IsItemDeactivatedAfterEdit(ctx) then 
        is_name_edited = false
    end
        
    if reaper.ImGui_IsItemActivated(ctx) then
        is_name_edited = true
    end

    reaper.ImGui_PushFont(ctx, nil, SPACER_FONT_SIZE)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_PopFont(ctx)


    -- IGNORE TRACKS PRE-SAVE
    reaper.ImGui_Text(ctx, 'Ignore Tracks')
    reaper.ImGui_PushFont(ctx, nil, SPACER_FONT_SIZE)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_PopFont(ctx)
    reaper.ImGui_SetNextItemWidth(ctx, PREF_WINDOW_WIDTH - 85)
    
    
    local rv, rs = reaper.ImGui_InputText(ctx, 'pre-snap##IgnoreTracksPreSave', IGNORE_TRACKS_PRE_SAVE_STRING, reaper.ImGui_InputTextFlags_EnterReturnsTrue())
    
    if rv then IGNORE_TRACKS_PRE_SAVE_STRING = rs end
    
    if reaper.ImGui_IsItemDeactivatedAfterEdit(ctx) then 
        is_name_edited = false
    end
    
    if reaper.ImGui_IsItemActivated(ctx) then
        is_name_edited = true
    end
    


    -- IGNORE TRACKS POST-SAVE
    reaper.ImGui_PushFont(ctx, nil, SPACER_FONT_SIZE)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_PopFont(ctx)
    reaper.ImGui_SetNextItemWidth(ctx, PREF_WINDOW_WIDTH - 85)
    
    local rv, rs = reaper.ImGui_InputText(ctx, 'post-snap##IgnoreTracksPostSave', IGNORE_TRACKS_POST_SAVE_STRING, reaper.ImGui_InputTextFlags_EnterReturnsTrue())
    
    if rv then IGNORE_TRACKS_POST_SAVE_STRING = rs end
    
    if reaper.ImGui_IsItemDeactivatedAfterEdit(ctx) then 
        is_name_edited = false
    end
    
    if reaper.ImGui_IsItemActivated(ctx) then
        is_name_edited = true
    end
    
    reaper.ImGui_PushFont(ctx, nil, SPACER_FONT_SIZE)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_PopFont(ctx)    

    local retval, current_item = reaper.ImGui_Combo(ctx, "Interpolation", INTERPOLATION_MODE, "Inverse Distance Weighting\0Nearest Neighbors\0Inverse Distance Weighting (range)\0")

    if retval then
        INTERPOLATION_MODE = current_item

        for i = 1, #balls do
            if INTERPOLATION_MODE == 0 then
                balls[i].color = normalizeAlphaInRange(snapshot_list[i].color, 1, 1)
            elseif INTERPOLATION_MODE == 1 then
                balls[i].color = reaper.ImGui_ColorConvertDouble4ToU32(1,1,1,1)
            elseif INTERPOLATION_MODE == 2 then
                balls[i].color = normalizeAlphaInRange(snapshot_list[i].color, 1, 1)
            end
        end

    end

    reaper.ImGui_PushFont(ctx, nil, SPACER_FONT_SIZE)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_PopFont(ctx)   
    
    reaper.ImGui_Text(ctx, 'Keyboard Hooked Actions')
    --reaper.ImGui_Text(ctx, 'Pre Save')
    reaper.ImGui_PushFont(ctx, nil, SPACER_FONT_SIZE)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_PopFont(ctx)
    reaper.ImGui_SetNextItemWidth(ctx, PREF_WINDOW_WIDTH - 140)

    local rv, rs = reaper.ImGui_InputText(ctx, 'Spacebar##KeyboardHookSpacebar', ON_SPACEBAR_PRESSED, reaper.ImGui_InputTextFlags_EnterReturnsTrue())

    if rv then ON_SPACEBAR_PRESSED = rs end

    if reaper.ImGui_IsItemDeactivatedAfterEdit(ctx) then 
        is_name_edited = false
    end

    if reaper.ImGui_IsItemActivated(ctx) then
        is_name_edited = true
    end

    reaper.ImGui_PushFont(ctx, nil, SPACER_FONT_SIZE)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_PopFont(ctx)
    reaper.ImGui_SetNextItemWidth(ctx, PREF_WINDOW_WIDTH - 140)

    local rv, rs = reaper.ImGui_InputText(ctx, 'Shift + Spacebar##KeyboardHookShiftSpacebar', ON_SHIFT_SPACEBAR_PRESSED, reaper.ImGui_InputTextFlags_EnterReturnsTrue())

    if rv then ON_SHIFT_SPACEBAR_PRESSED = rs end

    if reaper.ImGui_IsItemDeactivatedAfterEdit(ctx) then 
        is_name_edited = false
    end

    if reaper.ImGui_IsItemActivated(ctx) then
        is_name_edited = true
    end

    reaper.ImGui_PushFont(ctx, nil, SPACER_FONT_SIZE)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_PopFont(ctx)
    reaper.ImGui_SetNextItemWidth(ctx, PREF_WINDOW_WIDTH - 140)

    if OS == "OSX32" or OS == "OSX64" or OS == "macOS-arm64" then
        local rv, rs = reaper.ImGui_InputText(ctx, 'Cmd + S##KeyboardCmdS', ON_CMD_S_PRESSED, reaper.ImGui_InputTextFlags_EnterReturnsTrue())

        if rv then ON_CMD_S_PRESSED = rs end
    
        if reaper.ImGui_IsItemDeactivatedAfterEdit(ctx) then 
            is_name_edited = false
        end
    
        if reaper.ImGui_IsItemActivated(ctx) then
            is_name_edited = true
        end

    else
        local rv, rs = reaper.ImGui_InputText(ctx, 'Ctrl + S##KeyboardCmdS', ON_CMD_S_PRESSED, reaper.ImGui_InputTextFlags_EnterReturnsTrue())

        if rv then ON_CMD_S_PRESSED = rs end
    
        if reaper.ImGui_IsItemDeactivatedAfterEdit(ctx) then 
            is_name_edited = false
        end
    
        if reaper.ImGui_IsItemActivated(ctx) then
            is_name_edited = true
        end

    end

    reaper.ImGui_PushFont(ctx, nil, SPACER_FONT_SIZE)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_PopFont(ctx)   
    
    reaper.ImGui_Text(ctx, 'OSC Configuration')
    --reaper.ImGui_Text(ctx, 'Pre Save')
    reaper.ImGui_PushFont(ctx, nil, SPACER_FONT_SIZE)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_PopFont(ctx)
    reaper.ImGui_SetNextItemWidth(ctx, PREF_WINDOW_WIDTH - 200)

    local rv, new_ip = reaper.ImGui_InputText(ctx, "Device IP", DEVICE_IP, reaper.ImGui_InputTextFlags_EnterReturnsTrue())
    if rv then
        --init_osc(DEVICE_IP, DEVICE_PORT)
        DEVICE_IP = new_ip
        onExit()
        reaper.ShowMessageBox("Restart Snapspace for changes to take effect", "Attention", 1)
    end

        reaper.ImGui_SetNextItemWidth(ctx, PREF_WINDOW_WIDTH - 200)

    local rv, new_port = reaper.ImGui_InputText(ctx, "Device Port", DEVICE_PORT, reaper.ImGui_InputTextFlags_EnterReturnsTrue())
    if rv then
        --init_osc(DEVICE_IP, DEVICE_PORT)
        DEVICE_PORT = new_port
        onExit()
        reaper.ShowMessageBox("Restart Snapspace for changes to take effect", "Attention", 1)
    end

    reaper.ImGui_PushFont(ctx, nil, SPACER_FONT_SIZE)
    reaper.ImGui_NewLine(ctx)
    reaper.ImGui_PopFont(ctx)   

    reaper.ImGui_SetNextItemWidth(ctx, PREF_WINDOW_WIDTH - 200)

    local rv, new_message = reaper.ImGui_InputText(ctx, "X Axis message", OSC_MESSAGE_X, reaper.ImGui_InputTextFlags_EnterReturnsTrue())
    if rv then
        --init_osc(DEVICE_IP, DEVICE_PORT)
        OSC_MESSAGE_X = new_message
    end

    reaper.ImGui_SetNextItemWidth(ctx, PREF_WINDOW_WIDTH - 200)

        local rv, new_message = reaper.ImGui_InputText(ctx, "Y Axis message", OSC_MESSAGE_Y, reaper.ImGui_InputTextFlags_EnterReturnsTrue())
    if rv then
        --init_osc(DEVICE_IP, DEVICE_PORT)
        OSC_MESSAGE_Y = new_message
    end

    reaper.ImGui_SetNextItemWidth(ctx, PREF_WINDOW_WIDTH - 200)

        local rv, new_message = reaper.ImGui_InputText(ctx, "Touch message", OSC_MESSAGE_TOUCH, reaper.ImGui_InputTextFlags_EnterReturnsTrue())
    if rv then
        --init_osc(DEVICE_IP, DEVICE_PORT)
        OSC_MESSAGE_TOUCH = new_message
    end

end

function setControlTrackEnvelopeChunks(track, fx_index)

    local envelope = reaper.GetFXEnvelope(track, fx_index, 0, 1)
    local retval, chunk = reaper.GetEnvelopeStateChunk(envelope, "", false)
    local modifiedChunk = string.gsub(chunk, "\nARM %d", "\nARM 1")
    modifiedChunk = string.gsub(modifiedChunk, "\nVIS %d %d %d", "\nVIS 1 0 0")
    reaper.SetEnvelopeStateChunk(envelope, modifiedChunk, true)

    envelope = reaper.GetFXEnvelope(track, fx_index, 1, 1)
    retval, chunk = reaper.GetEnvelopeStateChunk(envelope, "", false)
    modifiedChunk = string.gsub(chunk, "\nARM %d", "\nARM 1")
    modifiedChunk = string.gsub(modifiedChunk, "\nVIS %d %d %d", "\nVIS 1 0 0")
    reaper.SetEnvelopeStateChunk(envelope, modifiedChunk, true)
end

function setControlTrackVisibility(track, visible)
    if visible then
        reaper.SetMediaTrackInfo_Value(track, "B_SHOWINMIXER", 1)
        reaper.SetMediaTrackInfo_Value(track, "B_SHOWINTCP", 1)
        --reaper.ShowConsoleMsg('VISIBLE\n')
    else
        reaper.SetMediaTrackInfo_Value(track, "B_SHOWINMIXER", 0)
        reaper.SetMediaTrackInfo_Value(track, "B_SHOWINTCP", 0)
        --reaper.ShowConsoleMsg('NOT VISIBLE\n')
    end
end

function getControlTrack()

    for t = 0, reaper.CountTracks(0) - 1 do
        local current_track = reaper.GetTrack(0, t)
        local retval, track_name = reaper.GetTrackName(current_track)
        if retval then
            if track_name == 'mtt_snapspace_controller' then
                local n_fx = reaper.TrackFX_GetCount(current_track)
                for f = 0, n_fx - 1 do
                    
                    local retval, fx_name = reaper.TrackFX_GetFXName(current_track, f)
                    
                    if  fx_name == 'JS: mtt_snapspace_controller [MTT/mtt_snapspace_controller]' or
                        fx_name == 'JS: mtt_snapspace_controller [MTT\\mtt_snapspace_controller]' or
                        fx_name == 'JS: mtt_snapspace_controller' or 
                        fx_name == 'mtt_snapspace_controller' then

                            return current_track, f
                    end
                end
            end
        end
    end

    -- false: no default FX or envelopes. With `0` (true in Lua) a default track
    -- template's FX came first in the chain, and index 0 below pointed at it.
    reaper.InsertTrackAtIndex(reaper.CountTracks(0), false)
    local new_track = reaper.GetTrack(0, reaper.CountTracks(0) - 1)

    local trackName = "mtt_snapspace_controller"
    reaper.GetSetMediaTrackInfo_String(new_track, "P_NAME", trackName, true)

    -- the position AddByName reports, not an assumed 0
    local fx_index = reaper.TrackFX_AddByName(new_track, 'mtt_snapspace_controller', false, 1)

    return new_track, fx_index

end

function drawCircle(x, y, raggio, color, n_segs)
    -- Assicurati che la finestra ImGui sia già stata creata con ImGui.Begin
    local draw_list = reaper.ImGui_GetWindowDrawList(ctx)
    
    --n_segs = 30
    -- Disegna un cerchio pieno alle coordinate (x, y) con un certo raggio
    -- draw_list,  center_x,  center_y,  radius,  col_rgba,  integer num_segmentsIn,  number thicknessIn)
    reaper.ImGui_DrawList_AddCircle(draw_list, x, y, raggio, color, n_segs , 1)
end

function drawDot(x, y, raggio, color, n_segs)
    -- Assicurati che la finestra ImGui sia già stata creata con ImGui.Begin
    local draw_list = reaper.ImGui_GetWindowDrawList(ctx)
    --n_segs = 30
    -- draw_list,  center_x,  center_y,  radius,  col_rgba,   num_segmentsIn)
    -- Disegna un cerchio pieno alle coordinate (x, y) con un certo raggio
    reaper.ImGui_DrawList_AddCircleFilled(draw_list, x, y, raggio, color, n_segs)
end

function drawLine(x1, y1, x2, y2, color, thickness)
    local draw_list = reaper.ImGui_GetWindowDrawList(ctx)
    reaper.ImGui_DrawList_AddLine(draw_list, x1, y1, x2, y2, color, thickness)
end

function onExit()
    
    --if reaper.GetProjectName(0, "") ~= '' then
        if PROJECT_NAME ~= '' then
            writeSnapshotsToFile(PROJECT_PATH .. '/snapspace_save')
        end
    --end
end

function initBalls()

    balls = {}

    for i = 1, #snapshot_list do

        local color = ball_default_color

        if INTERPOLATION_MODE == 0 then
            color = normalizeAlphaInRange(snapshot_list[i].color, 1, 1)
        elseif INTERPOLATION_MODE == 1 then
            color = ball_default_color
        elseif INTERPOLATION_MODE == 2 then
            color = normalizeAlphaInRange(snapshot_list[i].color,1,1)
        end

        table.insert(balls, { pos_x = snapshot_list[i].x, pos_y = snapshot_list[i].y, radius = 7, color = color, dragging = false })
    end

    return true

end

function ensureController(nomeFile, contenuto)
    local path = string.match(nomeFile, "(.+)/[^/]*$")
    if path then
        -- Usa virgolette per gestire i percorsi con spazi su macOS
        if OS == "OSX32" or OS == "OSX64" or OS == "macOS-arm64" then
            os.execute("mkdir -p \"" .. path .. "\"")
        else
            os.execute("mkdir \"" .. path .. "\"")
        end
    end

    local file = io.open(nomeFile, "r")

    if file then
        file:close()
    else
        file = io.open(nomeFile, "w")
        if file then
            file:write(contenuto)
            file:close()
        else
            print("Errore nella creazione del file")
        end
    end
end

function initMS()

    PROJECT_NAME = reaper.GetProjectName(0, "")
    PROJECT_PATH = reaper.GetProjectPath(0)

    if PROJECT_NAME == '' then reaper.ShowMessageBox('You must save the project to use Snapspace.', 'Snapspace Error', 0) return false end
    
    ensureController(reaper.GetResourcePath() .. '/Effects/MTT/mtt_snapspace_controller', CONTROLLER)

    snapshot_list = {}

    if PROJECT_NAME ~= '' then
        --data, ignoreParamsPreSaveString, ignoreParamsPostSaveString, ignorePreSaveFxsString, ignorePostSaveFxsString, ignorePreSaveTracksString, ignorePostSaveTracksString, linkToControllerBool
        snapshot_list, IGNORE_PARAMS_PRE_SAVE_STRING, IGNORE_PARAMS_POST_SAVE_STRING, IGNORE_FXs_PRE_SAVE_STRING, IGNORE_FXs_POST_SAVE_STRING, IGNORE_TRACKS_PRE_SAVE_STRING, IGNORE_TRACKS_POST_SAVE_STRING, LINK_TO_CONTROLLER, INTERPOLATION_MODE, ON_SPACEBAR_PRESSED, ON_SHIFT_SPACEBAR_PRESSED, ON_CMD_S_PRESSED, DEVICE_IP, DEVICE_PORT, OSC_MESSAGE_X, OSC_MESSAGE_Y, OSC_MESSAGE_TOUCH = loadFromFile(reaper.GetProjectPath(0) .. '/snapspace_save')
    end
    
    if snapshot_list == nil then snapshot_list = {} end

    if DEVICE_IP ~= "" and DEVICE_PORT ~= 0 then 
        OSC_INITIALISED = init_osc(DEVICE_IP, DEVICE_PORT)
    end

    initBalls()
    updateSnapshotIndexList()

    if LINK_TO_CONTROLLER == true then
        CONTROL_TRACK, CONTROL_FX_INDEX = getControlTrack()
--[[ 
        selected_ball_default_color = reaper.ImGui_ColorConvertDouble4ToU32(0.5,0.0,0.0, 1)
        selected_ball_clicked_color = reaper.ImGui_ColorConvertDouble4ToU32(0.3,0.0,0.0, 1)

    else
        selected_ball_default_color = reaper.ImGui_ColorConvertDouble4ToU32(0.0,0.5,0.0, 1)
        selected_ball_clicked_color = reaper.ImGui_ColorConvertDouble4ToU32(0.0,0.3,0.0, 1) ]]
    end

    LAST_TOUCHED_BUTTON_INDEX = nil

    needToUpdateVoronoi = true

    return true
end

function getFxIndexByGUID(track, guid)
    
    local num_track_fx

    if track then
        num_track_fx = reaper.TrackFX_GetCount(track)
        for i = 0, num_track_fx - 1 do
            if guid == reaper.TrackFX_GetFXGUID(track, i) then
                return true, i
            end
        end
    else
        --return 0
        --reaper.MB('bob', 'bob', 0)
        return false, 0
    end
end

function getTrackByGUID(proj, guid)
    for i = 0, reaper.GetNumTracks() - 1 do
        if guid == reaper.GetTrackGUID(reaper.GetTrack(proj,i)) then
            return reaper.GetTrack(proj,i)
        end
    end
end

if initMS() then
    reaper.defer(loop)
end

reaper.atexit(onExit)

