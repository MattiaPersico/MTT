-- mtt_ui.lua
-- The shared look of the MTT ReaImGui scripts, taken from FMOD Sync (the
-- reference, with Metadata Assistant): dark palette with an orange accent, no
-- rounded corners, sans-serif font, the same paddings; docked in a REAPER
-- docker the colours follow the REAPER theme's background instead.
--
-- Not an action: loaded with dofile by the scripts. ReaPack ships a copy of
-- this file beside each script that uses it (one <source> per package in
-- index.xml, all pointing at Lib/mtt_ui.lua); in this repository the scripts
-- find it in Lib/ (see M.locate). A change here is a change of every package
-- that ships it: the pre-commit hook asks for their version bumps.
--
-- Use (module form of ReaImGui, 0.10):
--   local UI = dofile(<path of mtt_ui.lua>)
--   local ui = UI.new(ImGui, ctx)                -- or UI.new(ImGui, ctx, overrides)
--   each frame:  ui.push({ docked = false })  ...Begin/End...  ui.pop()
--
-- overrides (all optional), for a product that needs its own touch:
--   colors = { ACCENT = 0x..., ... }  replaces entries of M.COL for this window
--   palette = { [ImGui.Col_X] = 0x... }  replaces / adds style colours
--   font = 'sans-serif', font_size = 15, font_size_docked = 13
--   vars = { [ImGui.StyleVar_X] = { a, b } }  replaces / adds style variables

local M = {}

M.VERSION = 2

local BG_EXT = 'mtt_ui'
local BG_FALLBACK_R, BG_FALLBACK_G, BG_FALLBACK_B = 0x28, 0x28, 0x28

local function clamp_byte(v)
  return math.floor(math.max(0, math.min(255, v)) + 0.5)
end

-- Parses a 6-digit RGB hex string (with optional leading '#'). Returns r, g, b
-- in 0..255, or nil when invalid.
function M.parse_hex_rgb(s)
  if type(s) ~= 'string' then return nil end
  local hex = s:match('^%s*#?(%x%x%x%x%x%x)%s*$')
  if not hex then return nil end
  return tonumber(hex:sub(1, 2), 16), tonumber(hex:sub(3, 4), 16), tonumber(hex:sub(5, 6), 16)
end

-- Reads REAPER's active theme background (col_main_bg). Returns r, g, b in
-- 0..255, or nil when unavailable.
function M.reaper_theme_bg_rgb()
  local native = reaper.GetThemeColor('col_main_bg', 0)
  if not native or native == -1 then return nil end
  return reaper.ColorFromNative(native)
end

-- Returns the shared background override state: enabled (boolean), r, g, b
-- (0..255). When no custom color has been saved yet, seeds from REAPER's theme.
function M.bg_override_get()
  local enabled = reaper.GetExtState(BG_EXT, 'bg_custom') == '1'
  local r, g, b = M.parse_hex_rgb(reaper.GetExtState(BG_EXT, 'bg_color'))
  if not r then
    r, g, b = M.reaper_theme_bg_rgb()
    if not r then r, g, b = BG_FALLBACK_R, BG_FALLBACK_G, BG_FALLBACK_B end
  end
  return enabled, r, g, b
end

-- Saves the shared background override state to REAPER ExtState (persisted).
function M.bg_override_set(enabled, r, g, b)
  reaper.SetExtState(BG_EXT, 'bg_custom', enabled and '1' or '0', true)
  if r and g and b then
    reaper.SetExtState(BG_EXT, 'bg_color',
      string.format('%02X%02X%02X', clamp_byte(r), clamp_byte(g), clamp_byte(b)), true)
  end
end

-- Effective docked background color (custom override if enabled and valid,
-- otherwise REAPER's col_main_bg). Returns r, g, b in 0..255, or nil.
function M.theme_bg_rgb()
  if reaper.GetExtState(BG_EXT, 'bg_custom') == '1' then
    local r, g, b = M.parse_hex_rgb(reaper.GetExtState(BG_EXT, 'bg_color'))
    if r then return r, g, b end
  end
  return M.reaper_theme_bg_rgb()
end

-- Effective docked background color as uppercase 6-digit hex ('RRGGBB'), or
-- fallback when unavailable.
function M.theme_bg_hex(fallback)
  local r, g, b = M.theme_bg_rgb()
  if not r then return fallback end
  return string.format('%02X%02X%02X', clamp_byte(r), clamp_byte(g), clamp_byte(b))
end

-- Named colours (0xRRGGBBAA).
M.COL = {
  ERR = 0xFF6464FF, WARN = 0xE6B43CFF, OK = 0x78D278FF, DIM = 0x9A9A9AFF,
  -- Accent: Half-Life orange, toned down (the HEV HUD amber is 0xFFA000).
  ACCENT = 0xE89B3CFF,
  SELECTED = 0x9A6322FF, SELECTED_HOVER = 0xAE7229FF, SELECTED_ACTIVE = 0x84541AFF,
  BUTTON = 0x303435FF,
}

M.ITEM_SPACING_X = 8 -- also lines up the buttons at the right end of a row
M.FRAME_PAD_X = 9

-- Finds `name` for the script at `script_path` (ending in a separator): beside
-- the script, where ReaPack installs it, else in a Lib folder up to three
-- levels above it (this repository: Lib/ next to the scripts' folders).
-- Returns the path, or nil.
function M.locate(script_path, name)
  name = name or 'mtt_ui.lua'
  if reaper.file_exists(script_path .. name) then return script_path .. name end
  local dir = script_path
  for _ = 0, 3 do
    if reaper.file_exists(dir .. 'Lib/' .. name) then return dir .. 'Lib/' .. name end
    dir = dir .. '../'
  end
  return nil
end

function M.new(ImGui, ctx, overrides)
  overrides = overrides or {}
  local ui = {}

  local C = {}
  for k, v in pairs(M.COL) do C[k] = v end
  for k, v in pairs(overrides.colors or {}) do C[k] = v end
  ui.COL = C

  -- Floating window: a fixed dark palette.
  local base = {
    { ImGui.Col_WindowBg, 0x191A1BFF }, { ImGui.Col_TitleBg, 0x202223FF },
    { ImGui.Col_TitleBgActive, 0x292B2CFF }, { ImGui.Col_Text, 0xECEEEBFF },
    { ImGui.Col_TextDisabled, 0xA6AAA8FF }, { ImGui.Col_Separator, 0x464A49FF },
    { ImGui.Col_FrameBg, 0x2D3031FF }, { ImGui.Col_FrameBgHovered, 0x373B3CFF },
    { ImGui.Col_FrameBgActive, 0x3C4142FF }, { ImGui.Col_Button, C.BUTTON },
    { ImGui.Col_ButtonHovered, 0x414948FF }, { ImGui.Col_ButtonActive, 0x4D5956FF },
    { ImGui.Col_CheckMark, C.ACCENT }, { ImGui.Col_Header, 0x3A3328FF },
    { ImGui.Col_HeaderHovered, 0x4D4129FF }, { ImGui.Col_HeaderActive, C.SELECTED },
    { ImGui.Col_SliderGrab, C.ACCENT }, { ImGui.Col_SliderGrabActive, 0xF0B462FF },
    { ImGui.Col_TextSelectedBg, 0xE89B3C66 },
    { ImGui.Col_ScrollbarGrab, 0x58534AFF }, { ImGui.Col_ScrollbarGrabHovered, 0x756A4FFF },
    { ImGui.Col_ScrollbarGrabActive, C.ACCENT },
    { ImGui.Col_ResizeGrip, 0xE89B3C33 }, { ImGui.Col_ResizeGripHovered, 0xE89B3C99 },
    { ImGui.Col_ResizeGripActive, C.ACCENT },
  }
  local extra = {}
  for idx, col in pairs(overrides.palette or {}) do extra[idx] = col end
  local palette = {}
  for _, pair in ipairs(base) do
    local col = extra[pair[1]]
    extra[pair[1]] = nil
    palette[#palette + 1] = { pair[1], col or pair[2] }
  end
  for idx, col in pairs(extra) do palette[#palette + 1] = { idx, col } end
  ui.palette = palette

  -- No rounded corners anywhere; paddings of the floating window and, smaller,
  -- of the docked one.
  local function style_vars(docked)
    local vars = {
      { ImGui.StyleVar_WindowRounding, 0 }, { ImGui.StyleVar_ChildRounding, 0 },
      { ImGui.StyleVar_PopupRounding, 0 }, { ImGui.StyleVar_ScrollbarRounding, 0 },
      { ImGui.StyleVar_GrabRounding, 0 }, { ImGui.StyleVar_FrameRounding, 0 },
      { ImGui.StyleVar_WindowPadding, docked and 10 or 16, docked and 8 or 14 },
      { ImGui.StyleVar_ItemSpacing, M.ITEM_SPACING_X, docked and 5 or 7 },
      { ImGui.StyleVar_FramePadding, M.FRAME_PAD_X, docked and 3 or 5 },
    }
    local extra_vars = {}
    for idx, v in pairs(overrides.vars or {}) do extra_vars[idx] = v end
    for _, v in ipairs(vars) do
      local o = extra_vars[v[1]]
      if o then v[2], v[3] = o[1], o[2]; extra_vars[v[1]] = nil end
    end
    for idx, v in pairs(extra_vars) do vars[#vars + 1] = { idx, v[1], v[2] } end
    return vars
  end
  ui.style_vars = style_vars

  -- Fonts: one per size, attached once.
  local face = overrides.font or 'sans-serif'
  local sizes = { floating = overrides.font_size or 15, docked = overrides.font_size_docked or 13 }
  local fonts = {}
  for view, size in pairs(sizes) do
    local ok, f = pcall(function()
      local f = ImGui.CreateFont(face, size)
      ImGui.Attach(ctx, f)
      return f
    end)
    fonts[view] = ok and f or nil
  end
  ui.font_size = function(docked) return sizes[docked and 'docked' or 'floating'] end

  -- Docked: the colours of the custom background override (when enabled) or
  -- REAPER theme's background (col_main_bg), with frames and buttons a little
  -- lighter (darker on a light background). Read every frame: the theme or
  -- shared override may change.
  ui.theme_bg_rgb = M.theme_bg_rgb
  ui.theme_bg_hex = M.theme_bg_hex

  function ui.theme_palette()
    local r, g, b = M.theme_bg_rgb()
    if not r then return {} end
    local light = (0.299 * r + 0.587 * g + 0.114 * b) > 128
    local function shade(d, a)
      if light then d = -d end
      local function c(v) return math.max(0, math.min(255, v + d)) end
      return (c(r) << 24) | (c(g) << 16) | (c(b) << 8) | (a or 0xFF)
    end
    local out = {
      { ImGui.Col_WindowBg, shade(0) }, { ImGui.Col_ChildBg, 0 }, { ImGui.Col_PopupBg, shade(10) },
      { ImGui.Col_FrameBg, shade(20) }, { ImGui.Col_FrameBgHovered, shade(30) }, { ImGui.Col_FrameBgActive, shade(36) },
      { ImGui.Col_Button, shade(26) }, { ImGui.Col_ButtonHovered, shade(38) }, { ImGui.Col_ButtonActive, shade(48) },
      { ImGui.Col_TableHeaderBg, shade(16) }, { ImGui.Col_TableBorderStrong, shade(34) },
      { ImGui.Col_TableBorderLight, shade(24) }, { ImGui.Col_TableRowBg, 0 }, { ImGui.Col_TableRowBgAlt, shade(8, 0x80) },
      { ImGui.Col_Separator, shade(34) }, { ImGui.Col_Border, shade(30) },
    }
    if light then
      out[#out + 1] = { ImGui.Col_Text, 0x1E1F20FF }
      out[#out + 1] = { ImGui.Col_TextDisabled, 0x5E6260FF }
    end
    return out
  end

  -- What push() pushed, so that pop() pops exactly that.
  local pushed = { colors = 0, vars = 0, font = false }

  -- opts.docked: the docked look (theme colours, smaller font and paddings).
  function ui.push(opts)
    local docked = opts and opts.docked or false
    local font = fonts[docked and 'docked' or 'floating']
    pushed.font = font ~= nil
    if font then ImGui.PushFont(ctx, font, ui.font_size(docked)) end
    for _, pair in ipairs(palette) do ImGui.PushStyleColor(ctx, pair[1], pair[2]) end
    local n = #palette
    if docked then
      for _, pair in ipairs(ui.theme_palette()) do
        ImGui.PushStyleColor(ctx, pair[1], pair[2])
        n = n + 1
      end
    end
    pushed.colors = n
    local vars = style_vars(docked)
    for _, v in ipairs(vars) do
      if v[3] then ImGui.PushStyleVar(ctx, v[1], v[2], v[3]) else ImGui.PushStyleVar(ctx, v[1], v[2]) end
    end
    pushed.vars = #vars
  end

  function ui.pop()
    ImGui.PopStyleVar(ctx, pushed.vars)
    ImGui.PopStyleColor(ctx, pushed.colors)
    if pushed.font then ImGui.PopFont(ctx) end
  end

  -- A button in the accent colour (the main action of a window). width:
  -- optional; -1 fills the row.
  function ui.accent_button(label, width)
    ImGui.PushStyleColor(ctx, ImGui.Col_Button, C.SELECTED)
    ImGui.PushStyleColor(ctx, ImGui.Col_ButtonHovered, C.SELECTED_HOVER)
    ImGui.PushStyleColor(ctx, ImGui.Col_ButtonActive, C.SELECTED_ACTIVE)
    local clicked = ImGui.Button(ctx, label, width or 0)
    ImGui.PopStyleColor(ctx, 3)
    return clicked
  end

  -- On the line being drawn (after a SameLine), moves the cursor so that an
  -- item of this width ends at the right edge; never to the left of where the
  -- cursor is.
  function ui.align_right(width)
    local avail = ImGui.GetContentRegionAvail(ctx)
    if avail > width then ImGui.SetCursorPosX(ctx, ImGui.GetCursorPosX(ctx) + avail - width) end
  end

  -- Width of a button with this label.
  function ui.button_width(label)
    return ImGui.CalcTextSize(ctx, label) + 2 * M.FRAME_PAD_X
  end

  -- Tooltip for the item just drawn, also while it is disabled.
  function ui.tip(text)
    if text and text ~= '' and ImGui.IsItemHovered(ctx, ImGui.HoveredFlags_AllowWhenDisabled) then
      if ImGui.BeginTooltip(ctx) ~= false then
        ImGui.PushTextWrapPos(ctx, ImGui.GetFontSize(ctx) * 30)
        ImGui.Text(ctx, text)
        ImGui.PopTextWrapPos(ctx)
        ImGui.EndTooltip(ctx)
      end
    end
  end

  -- Shared settings control for overriding the docked theme background color.
  -- opts (optional): label, id, show_reset (default true).
  function ui.bg_setting(opts)
    local label = opts and opts.label or 'Custom background'
    local id = opts and opts.id or 'mtt_ui_bg'
    local show_reset = not (opts and opts.show_reset == false)
    local enabled, r, g, b = M.bg_override_get()
    local changed = false

    local ch_on, on = ImGui.Checkbox(ctx, label .. '##' .. id .. '_on', enabled)
    if ch_on then
      M.bg_override_set(on, r, g, b)
      changed = true
    end
    ui.tip("Override REAPER's theme background (col_main_bg) across all docked MTT scripts.")

    ImGui.SameLine(ctx)
    ImGui.BeginDisabled(ctx, not on)
    local col_rgb = (r << 16) | (g << 8) | b
    local flags = ImGui.ColorEditFlags_NoInputs | ImGui.ColorEditFlags_NoLabel | ImGui.ColorEditFlags_DisplayHex
    local ch_col, new_rgb = ImGui.ColorEdit3(ctx, 'Background color##' .. id .. '_col', col_rgb, flags)
    if ch_col and type(new_rgb) == 'number' then
      r = (new_rgb >> 16) & 0xFF
      g = (new_rgb >> 8) & 0xFF
      b = new_rgb & 0xFF
      M.bg_override_set(on, r, g, b)
      changed = true
    end
    ImGui.SameLine(ctx)
    ImGui.TextDisabled(ctx, string.format('#%02X%02X%02X', r, g, b))
    if show_reset then
      ImGui.SameLine(ctx)
      if ImGui.SmallButton(ctx, 'Theme##' .. id .. '_reset') then
        local tr, tg, tb = M.reaper_theme_bg_rgb()
        if tr then
          M.bg_override_set(on, tr, tg, tb)
          changed = true
        end
      end
      ui.tip("Copy REAPER's current theme background (col_main_bg) as a starting point.")
    end
    ImGui.EndDisabled(ctx)
    return changed
  end

  return ui
end

return M
