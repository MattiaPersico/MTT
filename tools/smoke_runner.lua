-- smoke_runner.lua SIGS SCRIPT FRAMES  (started by tools/smoke.py)
-- A fake REAPER for a smoke run: see smoke.py.

local sigs = dofile(arg[1])
local script = arg[2]
local frames = tonumber(arg[3]) or 30

local NUMERIC = { number = true, integer = true }
local shim_version -- version given to ReaImGui's imgui.lua shim, if the script loads it

-- Opaque handles (tracks, items, contexts, fonts...): tables that say what they are.
local function handle(kind)
  return setmetatable({}, { __tostring = function() return "<" .. kind .. ">" end, __name = kind })
end

local function fail(name, msg)
  error(("smoke: reaper.%s: %s"):format(name, msg), 3)
end

-- A value of a return type. Booleans are true so that the script's branches
-- run (a window is visible, a button was pressed...).
local function value_of(t, name)
  if NUMERIC[t] then
    if name:match("Count") or name:match("^GetNum") then return 1 end
    return 1
  end
  if t == "string" then return "" end
  if t == "boolean" then return true end
  if t == "any" then return nil end
  return handle(t)
end

-- Functions whose result must be specific for the script to start at all.
local special = {
  GetOS = function() return "macOS-arm64" end,
  GetResourcePath = function() return os.getenv("SMOKE_RESOURCE") or os.getenv("TMPDIR") or "/tmp" end,
  ImGui_GetBuiltinPath = function() return "/smoke/imgui" end,
  GetAppVersion = function() return "7.50/macOS-arm64" end,
  APIExists = function() return true end,
  file_exists = function(p) local f = io.open(p, "rb"); if f then f:close(); return true end; return false end,
  EnumProjects = function() return handle("ReaProject"), "/smoke/project.rpp" end,
  GetProjectName = function() return "smoke.rpp" end,
  GetProjectPath = function() return os.getenv("TMPDIR") or "/tmp" end,
  time_precise = (function() local t = 0; return function() t = t + 1 / 30; return t end end)(),
  ColorFromNative = function() return 40, 40, 40 end,
  GetThemeColor = function() return 0x282828 end,
  GetExtState = function() return "" end,
  GetSelectedMediaItem = function() return handle("MediaItem") end,
  get_action_context = function() return false, script, 0, 1, 0, 0, 0 end,
  -- one track with one item, no parent: walks up or over the project end
  GetParentTrack = function() return nil end,
  GetMediaSourceParent = function() return nil end, -- a source has no parent section
  GetTrack = function(_, i) if i == 0 then return handle("MediaTrack") end end,
  GetSelectedTrack = function(_, i) if i == 0 then return handle("MediaTrack") end end,
  GetMediaItem = function(_, i) if i == 0 then return handle("MediaItem") end end,
  GetTrackMediaItem = function(_, i) if i == 0 then return handle("MediaItem") end end,
  ImGui_CalcTextSize = function() return 50, 13 end,
  ImGui_GetStyleVar = function() return 8, 4 end,
  ImGui_GetWindowSize = function() return 800, 400 end,
  ImGui_GetContentRegionAvail = function() return 780, 380 end,
  ImGui_GetWindowPos = function() return 100, 100 end,
  ImGui_GetCursorScreenPos = function() return 110, 130 end,
  ImGui_GetCursorPos = function() return 10, 30 end,
  ImGui_GetCursorPosX = function() return 10 end,
  ImGui_GetCursorPosY = function() return 30 end,
  ImGui_GetMousePos = function() return 300, 200 end,
  ImGui_IsMouseDown = function() return false end,
  ImGui_IsMouseClicked = function() return false end,
  ImGui_IsMouseDoubleClicked = function() return false end,
  ImGui_IsItemActive = function() return false end,
  ImGui_IsAnyItemActive = function() return false end,
  ImGui_IsKeyDown = function() return false end,
  ImGui_IsKeyPressed = function() return false end,
  ImGui_GetFontSize = function() return 13 end,
  ImGui_GetTextLineHeight = function() return 15 end,
  ImGui_GetFrameHeight = function() return 19 end,
  ImGui_GetColor = function() return 0xFFFFFFFF end,
  ImGui_ColorConvertDouble4ToU32 = function() return 0xFFFFFFFF end,
  ImGui_PointConvertNative = function(_, x, y) return x, y end,
  my_getViewport = function() return 0, 0, 1920, 1080 end,
  ExecProcess = function() return "0\n" end,
  ShowMessageBox = function() return 1 end,
  MB = function() return 1 end,
  ShowConsoleMsg = function(s) io.stderr:write(tostring(s)) end,
  GetUserInputs = function() return false, "" end,
}

local deferred, exits = {}, {}
special.defer = function(f) deferred[#deferred + 1] = f end
special.atexit = function(f) exits[#exits + 1] = f end
special.runloop = special.defer

local function checked(name, sig)
  return function(...)
    local n = select("#", ...)
    local params = sig.p
    if name:match("^ImGui_") and n > #params then
      fail(name, ("expected %d arguments maximum, got %d"):format(#params, n))
    end
    for i, p in ipairs(params) do
      local v = select(i, ...)
      local ptype, optional = p[1], p[2]
      -- the 0.9 API had no size argument in PushFont
      if v == nil and name == "ImGui_PushFont" then
        -- font nil = keep the font, change the size (0.10); no size in the 0.9 API
        local minor = shim_version and tonumber(shim_version:match("^0%.(%d+)"))
        if i == 2 or (i == 3 and minor and minor < 10) then optional = true end
      end
      if v == nil then
        if not optional then fail(name, ("argument #%d (%s) is nil"):format(i, ptype)) end
      elseif NUMERIC[ptype] and type(v) ~= "number" then
        fail(name, ("argument #%d: number expected, got %s"):format(i, type(v)))
      elseif ptype == "string" and type(v) ~= "string" and type(v) ~= "number" then
        fail(name, ("argument #%d: string expected, got %s"):format(i, type(v)))
      end
    end
    if special[name] then return special[name](...) end
    -- enumerations end after their first entry (index 0)
    if name:match("^Enum") or name:match("Enumerate") then
      for i = n, 1, -1 do
        local v = select(i, ...)
        if type(v) == "number" then
          if v >= 1 then return nil end
          break
        end
      end
    end
    local out = {}
    for i, t in ipairs(sig.r) do out[i] = value_of(t, name) end
    return table.unpack(out, 1, #sig.r)
  end
end

reaper = setmetatable({}, { __index = function(t, k)
  local sig = sigs[k]
  local f
  if sig then f = checked(k, sig)
  elseif special[k] then f = special[k]
  elseif shim_version and k:match("^ImGui_%u%a+Flags_") then
    -- an old name the 0.9 shim still provides (ChildFlags_Border...): a flag value
    f = function() return 1 end
  else error(("smoke: reaper.%s does not exist in the corpus"):format(k), 2) end
  rawset(t, k, f)
  return f
end })

-- The 0.9/0.10 shim (dofile of ReaImGui's imgui.lua) and the module form
-- (require 'imgui' '0.10'): constants are numbers in the module, functions
-- are the reaper.ImGui_* ones.
local CONST = { "^Col_", "^StyleVar_", "^WindowFlags_", "^ChildFlags_", "^TableFlags_",
  "^TableColumnFlags_", "^Cond_", "^HoveredFlags_", "^DrawFlags_", "^SliderFlags_", "^Key_",
  "^Mod_", "^MouseButton_", "^MouseCursor_", "^ConfigFlags_", "^InputTextFlags_", "^TreeNodeFlags_",
  "^SelectableFlags_", "^ComboFlags_", "^PopupFlags_", "^FocusedFlags_", "^ButtonFlags_",
  "^ColorEditFlags_", "^DragDropFlags_", "^TabBarFlags_", "^TabItemFlags_", "^Dir_" }
local ImGui = setmetatable({}, { __index = function(t, k)
  for _, pat in ipairs(CONST) do
    if k:match(pat) then rawset(t, k, 1); return 1 end
  end
  local f = reaper["ImGui_" .. k]
  rawset(t, k, f)
  return f
end })
-- REAPER's package.path takes a bare "?.lua": require of an absolute path works there.
package.path = "?.lua;" .. package.path
package.preload["imgui"] = function() return function() return ImGui end end
local real_dofile = dofile
dofile = function(p)
  if tostring(p):match("imgui%.lua$") then return function(v) shim_version = v end end
  return real_dofile(p)
end
gfx = setmetatable({}, { __index = function() return function() return 0 end end })

-- LuaSocket's C module is built for REAPER's Lua (5.4): loading it into this
-- interpreter would crash it. A socket that never connects stands in.
local function fake_socket()
  return setmetatable({}, { __index = function() return function() return nil, "smoke: no network" end end })
end
package.preload["socket.core"] = function()
  return { tcp = fake_socket, tcp6 = fake_socket, udp = fake_socket, gettime = os.time,
           sleep = function() end }
end

-- A loop that never ends under these fake values (a while over a count that
-- never drops) would hang the run: past this many VM instructions in one call
-- the run stops and says where it was. Not a script bug by itself.
local BUDGET = 2e8

local function run(f, what)
  local steps = 0
  debug.sethook(function()
    steps = steps + 1e5
    if steps > BUDGET then
      debug.sethook()
      error("smoke: still running after " .. BUDGET .. " instructions (a loop on fake values?)", 2)
    end
  end, "", 1e5)
  local ok, err = xpcall(f, debug.traceback)
  debug.sethook()
  if not ok then
    io.stderr:write(("FAIL (%s)\n%s\n"):format(what, err))
    os.exit(1)
  end
end

run(function() real_dofile(script) end, "load")
local frame = 0
while frame < frames and #deferred > 0 do
  frame = frame + 1
  local now = deferred
  deferred = {}
  for _, f in ipairs(now) do run(f, "frame " .. frame) end
end
for _, f in ipairs(exits) do run(f, "atexit") end
print(("smoke: ok, %d frame(s), %s"):format(frame, script:match("[^/]+$")))
