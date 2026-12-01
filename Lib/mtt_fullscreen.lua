-- mtt_fullscreen.lua
-- Full screen for a ReaImGui window, as in FMOD Sync and Metadata Assistant: an
-- icon left of the title bar's close button (and a double click on the title
-- bar) makes the window cover the work area of the screen it is on; again, and
-- it goes back where and as large as it was. Per run only.
--
-- Not an action: loaded with dofile, shipped by ReaPack beside each script
-- that uses it (index.xml), found in Lib/ in this repository.
--
--   local FS = dofile(<path of mtt_fullscreen.lua>)
--   local fs = FS.new(ImGui, ctx, tip)   -- tip(text): tooltip of the last item, optional
--   before Begin:  local extra_flags = fs.prepare('main')
--   right after Begin, when visible:  fs.title_button('main'); fs.title_double_click('main')
--   fs.on('main') tells whether the window is in full screen.

local M = {}

function M.new(ImGui, ctx, tip)
  local fs = {}
  local state = {} -- key -> { back = {x, y, w, h}, screen = {x, y, w, h} }
  local back = {}  -- key -> the geometry to put back on the next frame

  -- Work area of the screen holding most of the current window (between Begin
  -- and End), in ReaImGui coordinates; nil when REAPER gives nothing usable.
  -- my_getViewport takes and returns native coordinates (macOS: origin at the
  -- bottom left, y up; Windows: physical pixels): each corner is converted on
  -- its own and the results sorted, so the orientation does not matter.
  local function window_screen()
    local x, y = ImGui.GetWindowPos(ctx)
    local w, h = ImGui.GetWindowSize(ctx)
    local ax, ay = ImGui.PointConvertNative(ctx, x, y, true)
    local bx, by = ImGui.PointConvertNative(ctx, x + w, y + h, true)
    local l, t, r, b = reaper.my_getViewport(0, 0, 0, 0,
      math.floor(math.min(ax, bx)), math.floor(math.min(ay, by)),
      math.floor(math.max(ax, bx)), math.floor(math.max(ay, by)), true)
    if not (l and t and r and b) then return nil end
    local x1, y1 = ImGui.PointConvertNative(ctx, l, t)
    local x2, y2 = ImGui.PointConvertNative(ctx, r, b)
    local sw, sh = math.abs(x2 - x1), math.abs(y2 - y1)
    if sw < 100 or sh < 100 then return nil end
    return { math.min(x1, x2), math.min(y1, y2), sw, sh }
  end

  function fs.on(key) return state[key] ~= nil end

  -- Before Begin: places the window and returns the flags full screen adds.
  function fs.prepare(key)
    local s = state[key]
    if s then
      local sc = s.screen
      ImGui.SetNextWindowCollapsed(ctx, false, ImGui.Cond_Always)
      ImGui.SetNextWindowPos(ctx, sc[1], sc[2], ImGui.Cond_Always)
      ImGui.SetNextWindowSize(ctx, sc[3], sc[4], ImGui.Cond_Always)
      return ImGui.WindowFlags_NoMove | ImGui.WindowFlags_NoResize
    end
    local b = back[key]
    if b then
      ImGui.SetNextWindowPos(ctx, b[1], b[2], ImGui.Cond_Always)
      ImGui.SetNextWindowSize(ctx, b[3], b[4], ImGui.Cond_Always)
      back[key] = nil
    end
    return 0
  end

  -- Between Begin and End. The screen is read once, on entering.
  function fs.toggle(key)
    if state[key] then
      back[key], state[key] = state[key].back, nil
      return
    end
    local x, y = ImGui.GetWindowPos(ctx)
    local w, h = ImGui.GetWindowSize(ctx)
    local screen = window_screen()
    if not screen then -- REAPER's main window instead
      local viewport = ImGui.GetMainViewport(ctx)
      local vx, vy = ImGui.Viewport_GetWorkPos(viewport)
      local vw, vh = ImGui.Viewport_GetWorkSize(viewport)
      if vw <= 0 or vh <= 0 then return end
      screen = { vx, vy, vw, vh }
    end
    state[key] = { back = { x, y, w, h }, screen = screen }
  end

  -- Right after Begin (window visible): the icon in the title bar, left of the
  -- close button, placed and sized as Dear ImGui places its close button.
  function fs.title_button(key)
    local wx, wy = ImGui.GetWindowPos(ctx)
    local ww = ImGui.GetWindowSize(ctx)
    local pad_x, pad_y = ImGui.GetStyleVar(ctx, ImGui.StyleVar_FramePadding)
    local inner_x = ImGui.GetStyleVar(ctx, ImGui.StyleVar_ItemInnerSpacing)
    local sz = ImGui.GetFontSize(ctx)
    local line_h = ImGui.GetTextLineHeight(ctx)
    local bx = wx + ww - pad_x - sz - inner_x - sz
    local by = wy + pad_y + (line_h - sz) * 0.5
    local cur_x, cur_y = ImGui.GetCursorPos(ctx)
    -- The title bar lies outside the content's clip rectangle: open it for this button only.
    ImGui.PushClipRect(ctx, wx, wy, wx + ww, wy + line_h + 2 * pad_y, false)
    ImGui.SetCursorScreenPos(ctx, bx, by)
    local clicked = ImGui.InvisibleButton(ctx, '##fullscreen', sz, sz)
    local hovered, held = ImGui.IsItemHovered(ctx), ImGui.IsItemActive(ctx)
    local dl = ImGui.GetWindowDrawList(ctx)
    if hovered then
      ImGui.DrawList_AddRectFilled(dl, bx, by, bx + sz, by + sz,
        ImGui.GetColor(ctx, held and ImGui.Col_ButtonActive or ImGui.Col_ButtonHovered))
    end
    -- Four corner brackets: corners outside = enter, corners near the centre = leave.
    local col = ImGui.GetColor(ctx, ImGui.Col_Text)
    local cx, cy = bx + sz / 2 - 0.5, by + sz / 2 - 0.5
    local outer = sz * 0.5 * 0.7071 - 1 -- the close button's cross extent
    local near = outer * 0.3
    local on = state[key] ~= nil
    for _, sign in ipairs({ { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 } }) do
      local sx, sy = sign[1], sign[2]
      local corner, tip_end = on and near or outer, on and outer or near
      local px, py = cx + sx * corner, cy + sy * corner
      ImGui.DrawList_AddLine(dl, px, py, cx + sx * tip_end, py, col, 1)
      ImGui.DrawList_AddLine(dl, px, py, px, cy + sy * tip_end, col, 1)
    end
    ImGui.PopClipRect(ctx)
    if tip then
      tip(on and 'Leave full screen: the window goes back where and as large as it was.'
        or 'Full screen on the display this window is on.')
    end
    ImGui.SetCursorPos(ctx, cur_x, cur_y) -- the content starts where it would have
    if clicked then fs.toggle(key) end
  end

  -- Right after Begin: a double click on the title bar (not on its icons:
  -- `icons` of them at its right end, the close cross included, default 2)
  -- enters or leaves full screen, as on macOS.
  function fs.title_double_click(key, icons)
    if not ImGui.IsMouseDoubleClicked(ctx, 0) or not ImGui.IsWindowHovered(ctx) then return end
    local mx, my = ImGui.GetMousePos(ctx)
    local wx, wy = ImGui.GetWindowPos(ctx)
    local ww = ImGui.GetWindowSize(ctx)
    local pad_x, pad_y = ImGui.GetStyleVar(ctx, ImGui.StyleVar_FramePadding)
    local inner_x = ImGui.GetStyleVar(ctx, ImGui.StyleVar_ItemInnerSpacing)
    local sz = ImGui.GetFontSize(ctx)
    local n = icons or 2
    local icons_x = wx + ww - pad_x - n * sz - (n - 1) * inner_x
    local title_h = ImGui.GetTextLineHeight(ctx) + 2 * pad_y
    if my >= wy and my < wy + title_h and mx >= wx and mx < icons_x then fs.toggle(key) end
  end

  return fs
end

return M
