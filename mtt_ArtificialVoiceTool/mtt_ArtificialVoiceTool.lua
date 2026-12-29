-- mtt_ArtificialVoiceTool.lua
--
-- Offline voice generation and voice conversion inside REAPER.
--
--  * Generate: text to speech with local engines whose licence allows
--    commercial use (games included): Kokoro 82M and Qwen3-TTS (Apache-2.0).
--    The engine list keeps a "placeholder only" group for engines that do not
--    (none at the moment: XTTS-v2 was dropped, Kokoro does the same job cleanly).
--    The text is typed (or transcribed from the selected items with Whisper,
--    multilingual), or read from each selected item's notes or take name.
--    The result becomes a new take on each selected item, or new items at the
--    edit cursor when no item is selected.
--  * Voices: a library of OpenVoice characters. Each voice is a folder under
--    the data folder holding reference WAVs (rendered from selected items) and a
--    manifest of the exact files the script wrote; deleting a voice deletes
--    exactly those files.
--  * Convert: OpenVoice V2 converts the selected performances to a saved voice's
--    references directly; the result becomes a new take on each item.
--  * Settings (the gear): installs each engine in its own Python environment
--    (uv) under REAPER's resource folder (nothing touches the system Python);
--    folders.
--
-- Hidden since the 2026-12-06 refactor (the code stays in this file): Train
-- (RVC training), the RVC voice library, the Jobs panel and the remote PCs.
-- Everything runs locally.
--
-- Takes made with anything not cleared for commercial use are named "[PH] ..."
-- (placeholder) and, by default, coloured. Nothing runs in real time: every job
-- runs in the background (REAPER stays responsive) and lands when done.
--
-- Needs ReaImGui. macOS / Linux (the jobs run through /bin/sh).

if not reaper.APIExists('ImGui_GetBuiltinPath') then
  reaper.MB('ReaImGui is required (ReaPack: ReaTeam Extensions).', 'Missing dependency', 0)
  return
end
if reaper.GetOS():find('Win') then
  reaper.MB('mtt_ArtificialVoiceTool runs on macOS and Linux for now (its jobs run through /bin/sh).',
    'mtt_ArtificialVoiceTool', 0)
  return
end
package.path = reaper.ImGui_GetBuiltinPath() .. '/?.lua;' .. package.path
local ImGui = require 'imgui' '0.10'

local TITLE = 'mtt_ArtificialVoiceTool'
local EXT = 'mtt_ArtificialVoiceTool'
local SCRIPT_DIR = debug.getinfo(1, 'S').source:match [[^@?(.*[\/])[^\/]-$]]
local IS_MAC = reaper.GetOS():find('OSX') ~= nil or reaper.GetOS():find('mac') ~= nil
local ctx = ImGui.CreateContext(TITLE)
-- Fixed option lists (one table: the main chunk is near Lua's 200-local limit).
local LIST = {}

------------------------------------------------------------------------------
-- Pure helpers (no reaper.*, no ImGui): run on their own in .scratch tests.
-- BEGIN PURE

-- A value inside a sh double-quoted string: \ " $ ` are escaped.
local function sh_quote(s)
  return '"' .. (tostring(s):gsub('[\\"$`]', '\\%0')) .. '"'
end

local function trim(s)
  return (s:gsub('^%s+', ''):gsub('%s+$', ''))
end

-- A file or folder name made of letters, digits, '-' and '_' only (spaces -> '_').
local function safe_name(s, fallback)
  local out = trim(tostring(s or '')):gsub('%s+', '_'):gsub('[^%w%-_]', ''):sub(1, 48)
  if out == '' then return fallback or 'untitled' end
  return out
end

-- The part after the last separator, and without its extension.
local function basename(path) return (path:match('[^/\\]+$') or path) end
local function stem(path) return (basename(path):gsub('%.[^.]*$', '')) end
local function extension(path) return (basename(path):match('%.([^.]+)$') or ''):lower() end

local JSON_ESC = { ['"'] = '\\"', ['\\'] = '\\\\', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t' }

local function json_encode(v)
  local t = type(v)
  if t == 'string' then
    return '"' .. (v:gsub('[%c"\\]', function(c)
      return JSON_ESC[c] or string.format('\\u%04x', c:byte())
    end)) .. '"'
  elseif t == 'number' then
    if v == math.floor(v) and math.abs(v) < 2 ^ 53 then return string.format('%d', v) end
    return string.format('%.17g', v)
  elseif t == 'boolean' then
    return v and 'true' or 'false'
  elseif t == 'nil' then
    return 'null'
  elseif t == 'table' then
    if v[1] ~= nil then
      local parts = {}
      for i = 1, #v do parts[i] = json_encode(v[i]) end
      return '[' .. table.concat(parts, ',') .. ']'
    end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    local parts = {}
    for _, k in ipairs(keys) do parts[#parts + 1] = json_encode(k) .. ':' .. json_encode(v[k]) end
    return '{' .. table.concat(parts, ',') .. '}'
  end
  error('json_encode: cannot encode ' .. t)
end

-- One line per value in key=value files and ExtState: newlines and backslashes escaped.
local function escape_line(s)
  return (tostring(s):gsub('\\', '\\\\'):gsub('\r?\n', '\\n'))
end
local function unescape_line(s)
  return (s:gsub('\\(.)', function(c) return c == 'n' and '\n' or c end))
end

-- "key=value" lines -> table. Lines without '=' are skipped.
local function parse_kv(text)
  local out = {}
  for line in (text or ''):gmatch('[^\r\n]+') do
    local k, v = line:match('^([%w_]+)=(.*)$')
    if k then out[k] = unescape_line(v) end
  end
  return out
end

local function format_kv(t, order)
  local lines = {}
  for _, k in ipairs(order) do
    if t[k] ~= nil then lines[#lines + 1] = k .. '=' .. escape_line(t[k]) end
  end
  return table.concat(lines, '\n') .. '\n'
end

-- Non-empty lines of a text, trimmed.
local function text_lines(text)
  local out = {}
  for raw in (text or ''):gmatch('[^\r\n]+') do
    local line = trim(raw)
    if line ~= '' then out[#out + 1] = line end
  end
  return out
end

-- The last `count` lines of a text.
local function last_lines(s, count)
  local lines = {}
  for line in (s or ''):gmatch('[^\r\n]+') do lines[#lines + 1] = line end
  return table.concat(lines, '\n', math.max(1, #lines - count + 1), #lines)
end

-- Header of a mono 32-bit float WAV holding `frames` samples.
local function wav_float_header(frames, rate)
  local bytes = frames * 4
  return 'RIFF' .. string.pack('<I4', 36 + bytes) .. 'WAVE'
      .. 'fmt ' .. string.pack('<I4I2I2I4I4I2I2', 16, 3, 1, rate, rate * 4, 4, 32)
      .. 'data' .. string.pack('<I4', bytes)
end

-- Mono 32-bit float WAV file contents from samples[1..n].
local function wav_float_bytes(samples, n, rate)
  local parts, chunk = {}, 1024
  local full_fmt = '<' .. string.rep('f', chunk)
  for i = 1, n, chunk do
    local m = math.min(chunk, n - i + 1)
    local fmt = m == chunk and full_fmt or ('<' .. string.rep('f', m))
    parts[#parts + 1] = string.pack(fmt, table.unpack(samples, i, i + m - 1))
  end
  return wav_float_header(n, rate) .. table.concat(parts)
end

-- "name_<epoch>e_<step>s.pth" (an Applio weights file) -> name, epoch; nil otherwise.
local function parse_weights_name(file)
  local name, epoch = file:match('^(.+)_(%d+)e_%d+s%.pth$')
  if name then return name, tonumber(epoch) end
  name, epoch = file:match('^(.+)_(%d+)e_%d+s_best_epoch%.pth$')
  if name then return name, tonumber(epoch), true end
  return nil
end

-- "<done> <total> <message>" (the worker's status file) -> done, total, message.
local function parse_status(s)
  local d, t, m = (s or ''):match('^(%d+) (%d+) ?([^\r\n]*)')
  if not d then return nil end
  return tonumber(d), tonumber(t), m
end

-- The worker's results file -> { { ok = true, path = ... } | { ok = false, err = ... } }.
local function parse_results(s)
  local out = {}
  for line in (s or ''):gmatch('[^\r\n]+') do
    local kind, rest = line:match('^(%a+)\t(.*)$')
    if kind == 'ok' then out[#out + 1] = { ok = true, path = rest }
    elseif kind == 'err' then out[#out + 1] = { ok = false, err = rest }
    elseif kind == 'paused' then out[#out + 1] = { ok = false, paused = true, err = rest }
    elseif kind == 'todo' then out[#out + 1] = { ok = false, todo = true } end
  end
  return out
end

-- A Whisper transcript as one line of text (empty when nothing was heard).
local function clean_transcript(s)
  local text = (s or ''):gsub('%[BLANK_AUDIO%]', ' '):gsub('%s+', ' ')
  return trim(text)
end

-- END PURE
------------------------------------------------------------------------------
-- Files

local function read_all(path)
  local f = io.open(path, 'rb')
  if not f then return nil end
  local s = f:read('a')
  f:close()
  return s
end

-- The last `bytes` of a file (logs can grow large).
local function read_tail(path, bytes)
  local f = io.open(path, 'rb')
  if not f then return nil end
  local size = f:seek('end')
  f:seek('set', math.max(0, size - bytes))
  local s = f:read('a')
  f:close()
  return s
end

local function write_all(path, data)
  local f = io.open(path, 'wb')
  if not f then return false end
  local ok = f:write(data)
  local closed = f:close()
  return ok ~= nil and closed == true
end

local function copy_file(src, dst)
  local fi = io.open(src, 'rb')
  if not fi then return false, 'cannot read ' .. src end
  local fo = io.open(dst, 'wb')
  if not fo then fi:close(); return false, 'cannot write ' .. dst end
  while true do
    local block = fi:read(4 * 1024 * 1024)
    if not block then break end
    if not fo:write(block) then fi:close(); fo:close(); return false, 'write failed: ' .. dst end
  end
  fi:close()
  return fo:close() == true, nil
end

local function mkdir(path) reaper.RecursiveCreateDirectory(path, 0) end

local function list_files(dir)
  local out, i = {}, 0
  while true do
    local name = reaper.EnumerateFiles(dir, i)
    if not name then break end
    out[#out + 1] = name
    i = i + 1
  end
  return out
end

local function list_dirs(dir)
  local out, i = {}, 0
  while true do
    local name = reaper.EnumerateSubdirectories(dir, i)
    if not name then break end
    out[#out + 1] = name
    i = i + 1
  end
  return out
end

-- Every file under dir (any depth): full paths, and the folders deepest first.
local function walk(dir, files, dirs)
  files, dirs = files or {}, dirs or {}
  for _, f in ipairs(list_files(dir)) do files[#files + 1] = dir .. '/' .. f end
  for _, d in ipairs(list_dirs(dir)) do walk(dir .. '/' .. d, files, dirs) end
  dirs[#dirs + 1] = dir
  return files, dirs
end

-- An argument for ExecProcess, which splits its command line on spaces outside
-- double quotes (no escapes: a path holding a double quote cannot be passed).
local function dq(s) return '"' .. tostring(s) .. '"' end

local function reveal(path)
  reaper.ExecProcess((IS_MAC and '/usr/bin/open ' or '/usr/bin/xdg-open ') .. dq(path), -2)
end

local function rand_tag() return string.format('%08x', math.random(0, 0x7fffffff)) end

------------------------------------------------------------------------------
-- Settings: ExtState, one line per value.

local DEFAULTS = {
  data_dir = '',            -- '' = <REAPER resource path>/Data/mtt_ArtificialVoiceTool
  out_sub = 'ArtificialVoice', -- folder for the generated files, in the project's media folder
  device = 'auto',          -- auto | cpu
  color_ph = true,          -- colour the placeholder takes
  keep_jobs = false,        -- keep each job's folder (logs, intermediate files)
  panel = 'generate',
  engine = 'kokoro',
  text = '',
  text_source = 'typed',    -- typed | notes | takename
  split_lines = false,      -- typed text, no item selected: one item per line
  fit_item = true,          -- a new take longer than its item lengthens the item
  kokoro_voice = 'if_sara',
  kokoro_speed = 1.0,
  qwen_mode = 'preset',     -- preset | design | clone
  qwen_size = '1.7B',
  qwen_lang = 'Italian',
  qwen_speaker = 'Vivian',
  qwen_instruct = '',
  ref = '',                 -- reference clip (name in refs/) for cloning
  convert_engine = 'rvc',   -- keep existing RVC sessions unchanged
  ov_target = '', ov_actor = '', -- saved reference names, independent of Qwen's picker
  ov_voice = '',          -- the OpenVoice voice used by Convert (folder under voices/ov)
  ov_tau = 0.3,          -- OpenVoice converter noise scale: low = faithful, high = more variation
  rvc_after = false,        -- Generate: run the result through an RVC voice
  rvc_voice = '',
  rvc_pitch = 0,
  rvc_f0 = 'rmvpe',
  rvc_index_rate = 0.5,
  rvc_protect = 0.33,
  rvc_rms = 1.0,
  train_name = '',
  train_hidden = '',        -- paused trainings ended here (End here): "<where>:<name>:<epoch>" lines
  kit_guides = false,       -- replace the scripted nonverbals with the user's own performance WAVs
  train_dataset = '',       -- Train from a dataset made earlier: its folder name
  train_source = 'items',   -- Train from: 'items' (the selected items) | 'kit' (a Qwen3-TTS voice) | 'dataset'
  train_sr = 40000,         -- 32000 | 40000 | 48000
  train_epochs = 300,
  train_save = 50,          -- a model file every N epochs
  train_batch = 8,
  train_f0 = 'rmvpe',
  train_license = 'unknown', -- licence of the trained voice in the library
  whisper_model = 'turbo',  -- faster-whisper model name (all multilingual)
  whisper_lang = '',        -- '' = detect the language
  -- Remote engine (backend/avt_server.py on a PC with an NVIDIA GPU, set up by
  -- remote/AVT_Remote_Setup.bat): tried in this order, home address first.
  remote_lan = '',          -- the PC's address on the home network
  remote_vpn = '10.77.0.1', -- its WireGuard address
  remote_port = 8642,
  remote_token = '',
  remote_enabled = false,   -- use the remote PC for Qwen3-TTS, Convert and Train when it is on
  -- Saved remote PCs, one per line: name, address, WireGuard address, port, token
  -- (tabs); the active one's values are also in remote_lan/vpn/port/token.
  remote_profiles = '',
  remote_profile = '',
}

local cfg = {}
for k, v in pairs(DEFAULTS) do
  local s = reaper.GetExtState(EXT, k)
  if s == '' then cfg[k] = v
  elseif type(v) == 'boolean' then cfg[k] = s == '1'
  elseif type(v) == 'number' then cfg[k] = tonumber(s) or v
  else cfg[k] = unescape_line(s) end
end
-- Refactor 2026-12-06: everything runs locally. The remote PC and the RVC
-- "after generation" path are hidden from the UI; their saved values are
-- ignored (not overwritten: they come back if the features return).
cfg.remote_enabled = false
cfg.rvc_after = false
cfg.convert_engine = 'openvoice'

local function save_cfg(k)
  local v = cfg[k]
  if type(v) == 'boolean' then v = v and '1' or '0' end
  reaper.SetExtState(EXT, k, escape_line(tostring(v)), true)
end

local function set_cfg(k, v)
  if cfg[k] ~= v then cfg[k] = v; save_cfg(k) end
end

------------------------------------------------------------------------------
-- Paths

local function data_dir()
  local d = trim(cfg.data_dir)
  if d == '' then d = reaper.GetResourcePath() .. '/Data/mtt_ArtificialVoiceTool' end
  return (d:gsub('/+$', ''))
end
local function env_dir(env) return data_dir() .. '/envs/' .. env end
local function env_python(env) return env_dir(env) .. '/bin/python' end
local function voices_dir() return data_dir() .. '/voices/rvc' end
local function refs_dir() return data_dir() .. '/refs' end
local function jobs_dir() return data_dir() .. '/jobs' end
local APPLIO_TAG = '3.6.3' -- must match APPLIO_TAG in backend/avt_install.sh
local function applio_dir() return data_dir() .. '/applio/Applio-' .. APPLIO_TAG end

-- The backend files: in backend/ beside the script (repository), or beside it
-- (a flat install).
local function backend_file(name)
  for _, p in ipairs({ SCRIPT_DIR .. 'backend/' .. name, SCRIPT_DIR .. name }) do
    if reaper.file_exists(p) then return p end
  end
  return nil
end

-- Texts shipped with the script (texts/ beside it, or beside it in a flat install).
local function text_file(name)
  for _, p in ipairs({ SCRIPT_DIR .. 'texts/' .. name, SCRIPT_DIR .. name }) do
    if reaper.file_exists(p) then return p end
  end
  return nil
end

-- Where the generated audio goes: <project media folder>/<out_sub>.
local function output_dir()
  local base = reaper.GetProjectPathEx(0)
  if not base or base == '' then base = reaper.GetResourcePath() end
  local d = base:gsub('[/\\]+$', '') .. '/' .. safe_name(cfg.out_sub, 'ArtificialVoice')
  mkdir(d)
  return d
end

------------------------------------------------------------------------------
-- Look: the shared MTT style (Lib/mtt_ui.lua, beside the script or above it).

local UI
do
  local dir = SCRIPT_DIR
  for _ = 0, 3 do
    for _, p in ipairs({ dir .. 'mtt_ui.lua', dir .. 'Lib/mtt_ui.lua' }) do
      if not UI and reaper.file_exists(p) then UI = dofile(p) end
    end
    dir = dir .. '../'
  end
end
if not UI then
  reaper.MB('mtt_ui.lua is missing: reinstall ' .. TITLE .. '.', TITLE, 0)
  return
end
local ui = UI.new(ImGui, ctx)
local COL = ui.COL
local function tip(text) ui.tip(text) end

-- Six-tooth gear in a 1 px outline (mtt_FmodSync's icon).
local function paint_gear(dl, x, y, h, col)
  local TEETH = 6
  local cx, cy = math.floor(x + h / 2) + 0.5, math.floor(y + h / 2) + 0.5
  local r_out, r_in, r_hole = h * 0.27, h * 0.20, h * 0.093
  local pitch = 2 * math.pi / TEETH
  ImGui.DrawList_PathClear(dl)
  for i = 0, TEETH - 1 do
    local a = i * pitch - math.pi / 2
    for _, p in ipairs({ { a - pitch * 0.21, r_in }, { a - pitch * 0.11, r_out },
                         { a + pitch * 0.11, r_out }, { a + pitch * 0.21, r_in } }) do
      ImGui.DrawList_PathLineTo(dl, cx + math.cos(p[1]) * p[2], cy + math.sin(p[1]) * p[2])
    end
  end
  ImGui.DrawList_PathStroke(dl, col, ImGui.DrawFlags_Closed, 1)
  ImGui.DrawList_AddCircle(dl, cx, cy, r_hole, col, 0, 1)
end

------------------------------------------------------------------------------
-- Engines. `commercial`: code and weights licensed for commercial use (checked
-- against each project's licence files, December 2026: re-check before a release).

local ENGINES = {
  { id = 'kokoro', name = 'Kokoro 82M', commercial = true, license = 'Apache-2.0 (code and weights)',
    about = 'Fast and light, preset voices in 7 languages (Italian: if_sara, im_nicola). No cloning.',
    size = 'about 1.5 GB' },
  { id = 'qwen3', name = 'Qwen3-TTS', commercial = true, license = 'Apache-2.0 (code and weights)',
    about = 'Preset speakers with style instructions, voice design from a description, '
      .. 'cloning from a short reference. 10 languages incl. Italian. Slow on Apple Silicon (MPS).',
    size = 'about 3 GB, plus 1.5-4.5 GB per model on first use' },
}
local RVC = { id = 'rvc', name = 'RVC (Applio ' .. APPLIO_TAG .. ')', commercial = false,
  license = 'MIT code; RVC checkpoint terms unresolved',
  about = 'Voice conversion of recorded or generated lines. Voice models are imported in Convert.',
  size = 'about 4 GB' }

local WHISPER = { id = 'whisper', name = 'Whisper (faster-whisper)', commercial = true,
  license = 'MIT (code and OpenAI Whisper weights)',
  about = 'Transcription, 99 languages: fills the text to generate from the selected items. '
    .. 'Runs on the CPU on a Mac.',
  size = 'about 0.3 GB, plus 0.1-3 GB per model on first use' }

local ENGINE_BY_ID = { rvc = RVC, whisper = WHISPER,
  openvoice = { id = 'openvoice', name = 'OpenVoice V2', commercial = true, license = 'MIT (converter + WavMark)',
    about = 'Direct speech-to-speech: the selected performances in a saved target voice; no training or RVC. CPU on Mac, CUDA on the remote PC.', size = 'separate PyTorch environment and two model checkpoints' },
  voxcpm2 = { id = 'voxcpm2', name = 'VoxCPM2', commercial = true, license = 'Apache-2.0 (code and weights)',
    about = 'Voice kit: clones the selected audio with a separate acting direction.', size = 'about 5 GB of model weights, plus the environment' },
  seedvc = { id = 'seedvc', name = 'Seed-VC', commercial = false, license = 'GPL-3.0; component weights not cleared',
    about = 'Optional voice kit conversion of original or authorized performances into the selected voice.', size = 'separate environment and models' } }
for _, e in ipairs(ENGINES) do ENGINE_BY_ID[e.id] = e end

LIST.KOKORO_LANGS = {
  { code = 'i', name = 'Italiano', voices = { 'if_sara', 'im_nicola' } },
  { code = 'a', name = 'English (US)', voices = { 'af_heart', 'af_alloy', 'af_aoede', 'af_bella',
    'af_jessica', 'af_kore', 'af_nicole', 'af_nova', 'af_river', 'af_sarah', 'af_sky', 'am_adam',
    'am_echo', 'am_eric', 'am_fenrir', 'am_liam', 'am_michael', 'am_onyx', 'am_puck', 'am_santa' } },
  { code = 'b', name = 'English (UK)', voices = { 'bf_alice', 'bf_emma', 'bf_isabella', 'bf_lily',
    'bm_daniel', 'bm_fable', 'bm_george', 'bm_lewis' } },
  { code = 'e', name = 'Espanol', voices = { 'ef_dora', 'em_alex', 'em_santa' } },
  { code = 'f', name = 'Francais', voices = { 'ff_siwis' } },
  { code = 'p', name = 'Portugues (BR)', voices = { 'pf_dora', 'pm_alex', 'pm_santa' } },
  { code = 'h', name = 'Hindi', voices = { 'hf_alpha', 'hf_beta', 'hm_omega', 'hm_psi' } },
}

LIST.QWEN_LANGS = { 'Auto', 'Italian', 'English', 'Spanish', 'French', 'German', 'Portuguese',
  'Russian', 'Japanese', 'Korean', 'Chinese' }
LIST.QWEN_SPEAKERS = { 'Vivian', 'Serena', 'Uncle_Fu', 'Dylan', 'Eric', 'Ryan', 'Aiden', 'Ono_Anna', 'Sohee' }
LIST.QWEN_MODES = { { 'preset', 'Preset speaker' }, { 'design', 'Voice design' }, { 'clone', 'Clone a reference' } }

LIST.RVC_F0 = { 'rmvpe', 'fcpe', 'crepe' }

LIST.WHISPER_MODELS = { { 'turbo', 'large-v3-turbo (best speed/quality)' }, { 'large-v3', 'large-v3 (best, slow)' },
  { 'medium', 'medium' }, { 'small', 'small (fast)' }, { 'base', 'base (fastest)' } }
LIST.WHISPER_LANGS = { { '', 'Detect' }, { 'it', 'Italiano' }, { 'en', 'English' }, { 'es', 'Espanol' },
  { 'fr', 'Francais' }, { 'de', 'Deutsch' }, { 'pt', 'Portugues' }, { 'ja', 'Japanese' }, { 'zh', 'Chinese' },
  { 'ko', 'Korean' }, { 'ru', 'Russian' }, { 'nl', 'Nederlands' }, { 'pl', 'Polski' }, { 'tr', 'Turkce' } }
LIST.TRAIN_SR = { { 40000, '40 kHz (usual)' }, { 48000, '48 kHz' }, { 32000, '32 kHz' } }

LIST.LICENSES = { { 'commercial', 'Cleared for commercial use' }, { 'placeholder', 'Placeholder only' },
  { 'unknown', 'Unknown (treated as placeholder)' } }

-- Installed = the installer's .avt_ok is there. Read every second at most.
local installed_cache, installed_t = {}, -1
local function installed(id)
  local now = reaper.time_precise()
  if now - installed_t > 1 then
    installed_cache, installed_t = {}, now
    for id in pairs(ENGINE_BY_ID) do installed_cache[id] = reaper.file_exists(env_dir(id) .. '/.avt_ok') end
  end
  return installed_cache[id]
end
local function refresh_installed() installed_t = -1 end

------------------------------------------------------------------------------
-- RVC voice library: one folder per voice under voices/rvc, with voice.txt.

LIST.VOICE_KEYS = { 'name', 'license', 'source', 'notes', 'pth', 'index', 'added' }
local voices, voices_loaded = {}, false

local function load_voices()
  voices = {}
  local root = voices_dir()
  for _, id in ipairs(list_dirs(root)) do
    local dir = root .. '/' .. id
    local meta = parse_kv(read_all(dir .. '/voice.txt'))
    if meta.pth and reaper.file_exists(dir .. '/' .. meta.pth) then
      meta.id, meta.dir = id, dir
      meta.name = meta.name ~= '' and meta.name or id
      meta.license = meta.license or 'unknown'
      voices[#voices + 1] = meta
    end
  end
  table.sort(voices, function(a, b) return a.name:lower() < b.name:lower() end)
  voices_loaded = true
end

local function voice_by_id(id)
  for _, v in ipairs(voices) do if v.id == id then return v end end
  return nil
end

local function save_voice(v)
  return write_all(v.dir .. '/voice.txt', format_kv(v, LIST.VOICE_KEYS))
end

local function unique_voice_id(base)
  local id, n = safe_name(base, 'voice'), 1
  while reaper.file_exists(voices_dir() .. '/' .. id .. '/voice.txt') do
    n = n + 1
    id = safe_name(base, 'voice') .. '_' .. n
  end
  return id
end

-- Copies a .pth (and its .index, when given) into a new voice. Returns the voice or nil, err.
local function import_voice(pth, index, source)
  local id = unique_voice_id(stem(pth))
  local dir = voices_dir() .. '/' .. id
  mkdir(dir)
  local v = { id = id, dir = dir, name = stem(pth), license = 'unknown', source = source or pth,
    notes = '', pth = basename(pth), index = '', added = os.date('%Y-%m-%d') }
  local ok, err = copy_file(pth, dir .. '/' .. v.pth)
  if not ok then return nil, err end
  if index then
    v.index = basename(index)
    ok, err = copy_file(index, dir .. '/' .. v.index)
    if not ok then return nil, err end
  end
  if not save_voice(v) then return nil, 'cannot write ' .. dir .. '/voice.txt' end
  return v
end

-- Sets (or replaces) a voice's .index file.
local function set_voice_index(v, index)
  local name = basename(index)
  local ok, err = copy_file(index, v.dir .. '/' .. name)
  if not ok then return false, err end
  if v.index ~= '' and v.index ~= name then os.remove(v.dir .. '/' .. v.index) end
  v.index = name
  return save_voice(v)
end

-- Deletes exactly the files the import wrote, then the voice's folder (empty by then).
local function delete_voice(v)
  if v.pth ~= '' then os.remove(v.dir .. '/' .. v.pth) end
  if v.index ~= '' then os.remove(v.dir .. '/' .. v.index) end
  os.remove(v.dir .. '/voice.txt')
  os.remove(v.dir)
end

-- The .index that goes with a .pth among `candidates`: the only one, or the one
-- whose name holds the model's name.
local function match_index(pth, candidates)
  if #candidates == 1 then return candidates[1] end
  local s = stem(pth):lower()
  for _, c in ipairs(candidates) do
    if basename(c):lower():find(s, 1, true) then return c end
  end
  return nil
end

local function same_folder_indexes(pth)
  local dir = pth:match('^(.*)/[^/]*$') or '.'
  local out = {}
  for _, f in ipairs(list_files(dir)) do
    if extension(f) == 'index' then out[#out + 1] = dir .. '/' .. f end
  end
  return out
end

-- Imports every .pth of a zip (unzipped into a scratch folder that is removed after).
local function import_zip(zip)
  local tmp = jobs_dir() .. '/unzip_' .. rand_tag()
  mkdir(tmp)
  reaper.ExecProcess('/usr/bin/unzip -o -q ' .. dq(zip) .. ' -d ' .. dq(tmp), 120000)
  local files, dirs = walk(tmp)
  local pths, idxs = {}, {}
  for _, f in ipairs(files) do
    local ext = extension(f)
    if ext == 'pth' then pths[#pths + 1] = f elseif ext == 'index' then idxs[#idxs + 1] = f end
  end
  local made, errs = {}, {}
  for _, p in ipairs(pths) do
    local v, err = import_voice(p, match_index(p, idxs), basename(zip))
    if v then made[#made + 1] = v else errs[#errs + 1] = err end
  end
  -- Removes what the unzip wrote: the files walked above, then their folders.
  for _, f in ipairs(files) do os.remove(f) end
  for _, d in ipairs(dirs) do os.remove(d) end
  if #pths == 0 then errs[#errs + 1] = 'no .pth model in ' .. basename(zip) end
  return made, errs
end

------------------------------------------------------------------------------
-- Reference clips for cloning: refs/<name>.wav + refs/<name>.txt (transcript).

local refs = {}
local function load_refs()
  refs = {}
  for _, f in ipairs(list_files(refs_dir())) do
    if extension(f) == 'wav' then
      local name = stem(f)
      refs[#refs + 1] = { name = name, wav = refs_dir() .. '/' .. f,
        text = read_all(refs_dir() .. '/' .. name .. '.txt') or '', placeholder = reaper.file_exists(refs_dir() .. '/' .. name .. '.ph') }
    end
  end
  table.sort(refs, function(a, b) return a.name:lower() < b.name:lower() end)
end

local function ref_by_name(name)
  for _, r in ipairs(refs) do if r.name == name then return r end end
  return nil
end

------------------------------------------------------------------------------
-- Items

local function selected_items()
  local out = {}
  for i = 0, reaper.CountSelectedMediaItems(0) - 1 do out[#out + 1] = reaper.GetSelectedMediaItem(0, i) end
  return out
end

local function audio_take(item)
  local take = reaper.GetActiveTake(item)
  if not take or reaper.TakeIsMIDI(take) then return nil end
  local source = reaper.GetMediaItemTake_Source(take)
  if not source then return nil end
  local channels = reaper.GetMediaSourceNumChannels(source)
  if channels < 1 then return nil end
  return take, channels
end

local function take_name(take)
  local _, name = reaper.GetSetMediaItemTakeInfo_String(take, 'P_NAME', '', false)
  return name
end

local function item_text(item, source)
  if source == 'notes' then
    local _, notes = reaper.GetSetMediaItemInfo_String(item, 'P_NOTES', '', false)
    return trim(notes)
  end
  local take = reaper.GetActiveTake(item)
  if not take then return '' end
  -- Takes made here carry a prefix ("[PH] Kokoro if_sara: ..."): only the text after it.
  local name = take_name(take):gsub('^%[PH%] ', '')
  return trim(name:match('^AVT [^:]*: (.*)$') or name)
end

-- Writes the item as it plays (its active take, from the item's start, for its
-- length) to a mono 32-bit float WAV at `rate`, block by block (long items do
-- not sit in memory), in steps: render_begin opens it, render_step writes for
-- up to `budget` seconds and is called again until it is done, so the UI keeps
-- running between steps. Every call runs on the script's main thread: inside a
-- coroutine GetAudioAccessorSamples answered nothing (nil) and filled no
-- samples in REAPER (user's test, 72 blocks), the plain loop of
-- mtt_Whisper_AddTakeMarkersOnTopFolderItem works. The item's mute is lifted
-- only during a step.

local RENDER_BLOCK = 4096

local function render_begin(item, path, rate, max_s, min_s)
  local take, ch = audio_take(item)
  if not take then return nil, 'no audio take (empty or MIDI)' end
  local len = reaper.GetMediaItemInfo_Value(item, 'D_LENGTH')
  if max_s and len > max_s then len = max_s end
  local frames = math.floor(len * rate + 0.5)
  min_s = min_s or 0.1
  if frames < rate * min_s then return nil, 'shorter than ' .. min_s .. ' s' end
  local out = io.open(path, 'wb')
  if not out then return nil, 'cannot write ' .. path end
  out:write(wav_float_header(frames, rate))
  local r = { item = item, path = path, rate = rate, ch = ch, frames = frames, out = out, f = 0, got = false,
    counts = { [1] = 0, [0] = 0, [-1] = 0, none = 0 },
    was_muted = reaper.GetMediaItemInfo_Value(item, 'B_MUTE') == 1,
    buffer = reaper.new_array(RENDER_BLOCK * ch), mono = {},
    full_fmt = '<' .. string.rep('f', RENDER_BLOCK) }
  -- A muted item reads as silence: it is read unmuted, its mute restored after each step.
  if r.was_muted then reaper.SetMediaItemInfo_Value(item, 'B_MUTE', 0) end
  r.acc = reaper.CreateTakeAudioAccessor(take)
  if r.was_muted then reaper.SetMediaItemInfo_Value(item, 'B_MUTE', 1) end
  if not r.acc then
    out:close()
    os.remove(path)
    return nil, 'no audio accessor'
  end
  -- Take accessor time runs on the item timeline, from its start time.
  r.acc_start = reaper.GetAudioAccessorStartTime(r.acc)
  return r
end

-- Ends a render: closes the file and the accessor; removes the file on failure.
-- Returns true, or false and why.
local function render_end(r, failed)
  -- The accessor of a deleted item's take is left alone (destroying it is not documented).
  if r.acc and reaper.ValidatePtr2(0, r.item, 'MediaItem*') then reaper.DestroyAudioAccessor(r.acc) end
  r.acc = nil
  local closed = r.out:close()
  if failed or not r.got or not closed then
    os.remove(r.path)
    return false, failed or (not r.got and string.format(
      'the take returned only silence (%d ch at %d Hz from %.3f s; blocks: audio %d, no audio %d, '
        .. 'error %d, no answer %d)',
      r.ch, r.rate, r.acc_start or 0, r.counts[1], r.counts[0], r.counts[-1], r.counts.none))
      or ('cannot write ' .. r.path)
  end
  return true
end

-- Writes blocks for up to `budget` seconds. Returns nil while there is more to
-- write; true when done; false and why on failure (the render is then ended).
local function render_step(r, budget)
  if not reaper.ValidatePtr2(0, r.item, 'MediaItem*') then return render_end(r, 'the item was deleted') end
  local t0 = reaper.time_precise()
  if r.was_muted then reaper.SetMediaItemInfo_Value(r.item, 'B_MUTE', 0) end
  local ch, rate, buffer, mono = r.ch, r.rate, r.buffer, r.mono
  local failed
  while r.f < r.frames do
    local n = math.min(RENDER_BLOCK, r.frames - r.f)
    buffer.clear()
    local status = reaper.GetAudioAccessorSamples(r.acc, rate, ch, r.acc_start + r.f / rate, n, buffer)
    local key = status or 'none'
    r.counts[key] = (r.counts[key] or 0) + 1
    local s = buffer.table(1, n * ch)
    -- Audio is told by the samples, not by the status (0 has come with samples).
    for i = 1, n do
      local sum, base = 0, (i - 1) * ch
      for c = 1, ch do sum = sum + s[base + c] end
      local v = sum / ch
      mono[i] = v
      if not r.got and (v > 1e-7 or v < -1e-7) then r.got = true end
    end
    if not r.out:write(string.pack(n == RENDER_BLOCK and r.full_fmt or ('<' .. string.rep('f', n)),
        table.unpack(mono, 1, n))) then
      failed = 'cannot write ' .. r.path
      break
    end
    r.f = r.f + n
    if reaper.time_precise() - t0 > budget then break end
  end
  if r.was_muted then reaper.SetMediaItemInfo_Value(r.item, 'B_MUTE', 1) end
  if failed then return render_end(r, failed) end
  if r.f < r.frames then return nil end
  return render_end(r)
end

-- The whole item in one go (short items: references, Convert).
local function render_item(item, path, rate, max_s, min_s)
  local r, err = render_begin(item, path, rate, max_s, min_s)
  if not r then return false, err end
  return render_step(r, math.huge)
end

-- Take extension data written on generated takes (saved with the project):
-- the full line (the take name holds only its first 80 characters) and, for a
-- Qwen3-TTS designed voice, its description. "Use selected item as voice" reads them.
local EXT_TEXT, EXT_DESIGN = 'P_EXT:mtt_avt_text', 'P_EXT:mtt_avt_design'

local function take_ext(take, key)
  local ok, v = reaper.GetSetMediaItemTakeInfo_String(take, key, '', false)
  return ok and v or ''
end

-- Adds `path` as the new active take of `item`, named `name`. Returns true,
-- the source length and the take.
local function add_take(item, path, name, placeholder, fit)
  local src = reaper.PCM_Source_CreateFromFile(path)
  if not src then return false end
  local take = reaper.AddTakeToMediaItem(item)
  if not take then return false end
  reaper.SetMediaItemTake_Source(take, src)
  reaper.GetSetMediaItemTakeInfo_String(take, 'P_NAME', (placeholder and '[PH] ' or '') .. name, true)
  if placeholder and cfg.color_ph then
    reaper.SetMediaItemTakeInfo_Value(take, 'I_CUSTOMCOLOR', reaper.ColorToNative(190, 70, 70) | 0x1000000)
  end
  reaper.SetActiveTake(take)
  local src_len = reaper.GetMediaSourceLength(src)
  if fit and src_len > reaper.GetMediaItemInfo_Value(item, 'D_LENGTH') then
    reaper.SetMediaItemInfo_Value(item, 'D_LENGTH', src_len)
  end
  reaper.UpdateItemInProject(item)
  return true, src_len, take
end

-- New item at `pos` on `track` holding `path`. Returns the item's end and its take.
local function add_item(track, pos, path, name, placeholder)
  local item = reaper.AddMediaItemToTrack(track)
  reaper.SetMediaItemInfo_Value(item, 'D_POSITION', pos)
  reaper.SetMediaItemInfo_Value(item, 'D_LENGTH', 1)
  local ok, len, take = add_take(item, path, name, placeholder, false)
  if not ok then
    reaper.DeleteTrackMediaItem(track, item)
    return pos
  end
  reaper.SetMediaItemInfo_Value(item, 'D_LENGTH', len)
  return pos + len, take
end

-- The track for new items in project `proj`: its first selected one, else a new
-- "AVT" track at the end (InsertTrackAtIndex adds to the project in front: the
-- caller makes sure that is proj). Second value: whether the track is new.
local function target_track(proj)
  local tr = reaper.GetSelectedTrack(proj, 0)
  if tr then return tr, false end
  local n = reaper.CountTracks(proj)
  reaper.InsertTrackAtIndex(n, true)
  tr = reaper.GetTrack(proj, n)
  reaper.GetSetMediaTrackInfo_String(tr, 'P_NAME', 'AVT', true)
  return tr, true
end

------------------------------------------------------------------------------
-- Status line

local S = {
  msg = nil, msg_col = nil,  -- last message of the status line
  log = '',                   -- tail of the running (or last) job's log
  log_t = 0,
  prev_panel = nil,           -- the panel the gear's Settings goes back to
  confirm_delete = nil,
  ov_new = '',                -- Voices panel: the name being typed for a new voice
  ov_sel = nil,               -- Voices panel: the voice shown in "Manage"
  docked = false,
}

local function say(text, col) S.msg, S.msg_col = text, col end

-- The remote PC's state (filled in by the Remote PC section below; a table
-- rather than locals: the main chunk is near Lua's 200-local limit).
-- t: when the state was last read; sent: when the probe in flight was sent; asked: when
-- the probe the state comes from was sent; ended: when the last job ended (the PC's
-- state from before then may be stale: it was busy with that job); seq: the probe's number
-- (each probe writes its own files, so a late answer is never taken for a newer one).
local remote = { t = -1000, sent = -1000, asked = -1000, ended = -1000, seq = 0, online = false, host = nil,
  can = {}, PROBE_S = 20, FRESH_S = 60 }
-- Resumable jobs (filled in before the Generate section).
local RJ = { list = {}, scanned = false }

------------------------------------------------------------------------------
-- Background jobs: a /bin/sh script runs the steps one after the other and
-- writes `done` with the exit code; the script polls it from the UI loop.

local MAX_WAIT_S = { install = 3 * 3600, generate = 3600, convert = 3600, transcribe = 3600, train = 48 * 3600,
  fetch = 2 * 3600 }

local job -- { kind, label, dir, files, steps, t0, finished, on_done, temp, temp_dirs }

local function job_running() return job ~= nil and not job.finished end

local function stop_process()
  local pid = tonumber((read_all(job.files.pid) or ''):match('%d+') or '')
  if pid and pid > 1 then reaper.ExecProcess('/bin/kill ' .. pid, -2) end
end

-- Deletes exactly the files job `j` created (unless kept for debugging).
local function remove_job_files(j)
  if cfg.keep_jobs then return end
  local list = { j.files.sh, j.files.log, j.files.done, j.files.pid, j.files.cancel }
  for _, st in ipairs(j.steps) do
    for _, k in ipairs({ 'json', 'status', 'results' }) do
      if st[k] then list[#list + 1] = st[k]; list[#list + 1] = st[k] .. '.tmp' end
    end
    for _, p in ipairs(st.extra or {}) do list[#list + 1] = p end
  end
  for _, p in ipairs(j.temp or {}) do list[#list + 1] = p end
  for _, p in ipairs(list) do os.remove(p) end
  for _, d in ipairs(j.temp_dirs or {}) do os.remove(d) end
  os.remove(j.dir)
end

-- Cancelled jobs: their folder is cleaned a few seconds later, once the killed
-- step has ended and the job script has exited.
local cancelled = {}
local CANCEL_CLEANUP_S = 5

local function cleanup_cancelled(now)
  for i = #cancelled, 1, -1 do
    if now - cancelled[i].t > CANCEL_CLEANUP_S then
      remove_job_files(cancelled[i].job)
      table.remove(cancelled, i)
    end
  end
end

local function new_job_dir(kind)
  local dir = jobs_dir() .. '/' .. kind .. '_' .. os.date('%Y%m%d-%H%M%S') .. '_' .. rand_tag()
  mkdir(dir)
  return dir
end

-- steps: { { argv = {...}, json = path?, status = path?, results = path? }, ... }
-- temp: files the job made besides its own (inputs, intermediate audio);
-- temp_dirs: folders inside `dir` holding them, removed after them.
local function start_job(kind, label, dir, steps, on_done, temp, temp_dirs)
  local files = { sh = dir .. '/run.sh', log = dir .. '/log.txt', done = dir .. '/done',
    pid = dir .. '/pid', cancel = dir .. '/cancel' }
  local q = {}
  for k, v in pairs(files) do q[k] = sh_quote(v) end
  os.remove(files.done); os.remove(files.cancel)
  local lines = {
    '#!/bin/sh',
    'paused=',
    'PATH=' .. sh_quote(data_dir() .. '/uv') .. ':/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin',
    'export PATH',
    'export HF_HOME=' .. sh_quote(data_dir() .. '/hf'),
    'export PYTORCH_ENABLE_MPS_FALLBACK=1',
    'export TOKENIZERS_PARALLELISM=false',
    'export PYTHONUNBUFFERED=1',
  }
  for i, st in ipairs(steps) do
    local argv = {}
    for j, a in ipairs(st.argv) do argv[j] = sh_quote(a) end
    lines[#lines + 1] = 'echo "== step ' .. i .. '/' .. #steps .. '" >> ' .. q.log
    lines[#lines + 1] = table.concat(argv, ' ') .. ' >> ' .. q.log .. ' 2>&1 &'
    lines[#lines + 1] = 'echo $! > ' .. q.pid
    lines[#lines + 1] = 'wait $!'
    lines[#lines + 1] = 'rc=$?'
    -- Cancelled: the Lua side has already given up on this job and cleans its folder.
    lines[#lines + 1] = 'if [ -f ' .. q.cancel .. ' ]; then exit 130; fi'
    -- 75: paused; the next steps finish what was started, then the job ends paused.
    lines[#lines + 1] = 'if [ $rc -eq 75 ]; then paused=1; elif [ $rc -ne 0 ]; then echo $rc > ' .. q.done
      .. '; exit $rc; fi'
  end
  lines[#lines + 1] = 'if [ -n "$paused" ]; then echo 75 > ' .. q.done .. '; exit 75; fi'
  lines[#lines + 1] = 'echo 0 > ' .. q.done
  if not write_all(files.sh, table.concat(lines, '\n') .. '\n') then
    say('Cannot write the job script in ' .. dir, COL.ERR)
    return false
  end
  job = { kind = kind, label = label, dir = dir, files = files, steps = steps, t0 = reaper.time_precise(),
    finished = false, on_done = on_done, temp = temp or {}, temp_dirs = temp_dirs or {} }
  S.log = ''
  reaper.ExecProcess('/bin/sh ' .. sh_quote(files.sh), -2)
  say(label .. '...', COL.DIM)
  return true
end

-- why: a reason (a time limit), then a resumable job stays resumable;
-- interrupted: the window is closing (a resumable job is resumed next time);
-- 'pause': "Pause now", a resumable job stops at once and waits in Jobs (the
-- line in progress is made again when it resumes).
local function cancel_job(why, interrupted)
  if not job_running() then return end
  job.finished = true
  remote.job_ended()
  -- The cancel flag goes first: the job script checks it right after a step ends.
  write_all(job.files.cancel, '')
  stop_process()
  S.log = last_lines(read_tail(job.files.log, 16384), 200)
  cancelled[#cancelled + 1] = { job = job, t = reaper.time_precise() }
  say(why or (job.label .. ': cancelled.'), why and COL.ERR or COL.WARN)
  local rec = job.rec
  if rec then
    job.temp = {}
    if interrupted == 'pause' then
      RJ.finish(rec, 75, {})
    elseif interrupted then
      rec.state = 'interrupted'
      RJ.save(rec)
    else
      RJ.finish(rec, why and 143 or 130, {})
    end
  end
end

-- Progress of the running step: fraction (or nil) and a message.
local function job_progress()
  for i = #job.steps, 1, -1 do
    local st = job.steps[i]
    if st.status then
      local d, t, m = parse_status(read_all(st.status))
      if d then
        local frac = t > 0 and (d / t) or nil
        if #job.steps > 1 and frac then frac = ((i - 1) + frac) / #job.steps end
        -- A resumed job: counted over all its lines, with those made before.
        local r = job.resumed
        if r and frac then
          frac = (r.before + frac * r.todo) / r.total
          m = m and m:gsub('^(%S+) (%d+)/(%d+)', function(e, a, b)
            if tonumber(b) ~= r.todo then return nil end
            return e .. ' ' .. (tonumber(a) + r.before) .. '/' .. r.total
          end)
        end
        return frac, m
      end
    end
  end
  return nil, nil
end

-- Time left, from how fast the progress moved since it first moved (a model
-- loading or downloading first does not count). Text like "about 40 min left", or nil.
function S.eta(frac)
  if not frac then return nil end
  local now = reaper.time_precise()
  -- Measured from the first move on (a preparation at 0% does not count); a new
  -- step (progress going back) restarts it.
  if not job.eta_t or frac < job.eta_frac or (job.eta_frac == 0 and frac > 0) then
    job.eta_t, job.eta_frac = now, frac
  end
  local moved, spent = frac - job.eta_frac, now - job.eta_t
  if moved < 0.005 or spent < 20 then return nil end
  local left = spent / moved * (1 - frac)
  if left < 90 then return 'about ' .. math.max(1, math.floor(left + 0.5)) .. ' s left' end
  if left < 5400 then return 'about ' .. math.floor(left / 60 + 0.5) .. ' min left' end
  return string.format('about %.1f h left', left / 3600)
end

local POLL_S = 0.25
local poll_t = 0

local function poll_job()
  local now = reaper.time_precise()
  if now - poll_t < POLL_S then return end
  poll_t = now
  cleanup_cancelled(now)
  remote.step(now)
  if not job_running() then return end
  if now - S.log_t > 0.5 then
    S.log_t = now
    S.log = last_lines(read_tail(job.files.log, 16384), 200)
  end
  local code = tonumber((read_all(job.files.done) or ''):match('%-?%d+') or '')
  if not code then
    local limit = job.max_wait or MAX_WAIT_S[job.kind]
    if now - job.t0 > limit then
      cancel_job(string.format('%s did not finish within %d min and was stopped.', job.label,
        limit // 60))
    end
    return
  end
  job.finished = true
  remote.job_ended()
  S.log = last_lines(read_tail(job.files.log, 16384), 200)
  local last = job.steps[#job.steps]
  local results = last.results and parse_results(read_all(last.results)) or {}
  local ok, err = pcall(job.on_done, code, results)
  if not ok then say(job.label .. ': ' .. tostring(err), COL.ERR) end
  remove_job_files(job)
  refresh_installed()
end

------------------------------------------------------------------------------
-- Preparing a job's audio: the selected items are written to WAV files a slice
-- per frame (render_step, ~30 ms each), so half an hour of training material
-- does not freeze REAPER. When all are written, on_ready starts the job.

local prep -- { label, done, total, items, i, cur, rate, max_s, files = { { path, item, index } }, skipped, dir, on_ready }
local PREP_BUDGET_S = 0.03

local function busy() return prep ~= nil or job_running() end

local function start_prep(label, dir, items, rate, max_s, on_ready)
  mkdir(dir)
  prep = { label = label, done = 0, total = #items, items = items, i = 1, rate = rate, max_s = max_s,
    files = {}, skipped = {}, dir = dir, on_ready = on_ready }
end

-- Removes what a preparation wrote: its files, then its folder (and the job
-- folder around it when given).
local function remove_prep_files(p, job_dir)
  for _, f in ipairs(p.files) do os.remove(f.path) end
  os.remove(p.dir)
  if job_dir then os.remove(job_dir) end
end

local function abort_prep(msg)
  if not prep then return end
  local p = prep
  prep = nil
  if p.cur then render_end(p.cur, 'cancelled') end -- removes the half-written file
  remove_prep_files(p, p.job_dir)
  say(msg or (p.label .. ': cancelled.'), COL.WARN)
end

local function step_prep()
  if not prep then return end
  local p = prep
  local t0 = reaper.time_precise()
  while p.i <= #p.items and reaper.time_precise() - t0 < PREP_BUDGET_S do
    local item = p.items[p.i]
    local path = string.format('%s/%03d.wav', p.dir, p.i)
    if not p.cur then
      if reaper.ValidatePtr2(0, item, 'MediaItem*') then
        local r, err = render_begin(item, path, p.rate, p.max_s)
        if r then p.cur = r else p.skipped[#p.skipped + 1] = err end
      else
        p.skipped[#p.skipped + 1] = 'item deleted'
      end
    end
    local done, err = true, nil
    if p.cur then
      done, err = render_step(p.cur, PREP_BUDGET_S - (reaper.time_precise() - t0))
      if done == nil then break end -- more of this item next frame
      if done then p.files[#p.files + 1] = { path = path, item = item, index = p.i }
      else p.skipped[#p.skipped + 1] = err end
      p.cur = nil
    end
    p.i = p.i + 1
    p.done = p.i - 1
  end
  if p.i <= #p.items then return end
  prep = nil
  if #p.files == 0 then
    remove_prep_files(p, p.job_dir)
    say(p.label .. ': no usable audio' .. (p.skipped[1] and (' (' .. p.skipped[1] .. ')') or '') .. '.', COL.ERR)
    return
  end
  p.on_ready(p)
end

------------------------------------------------------------------------------
-- Remote PC

local function remote_hosts()
  local hosts = {}
  for _, h in ipairs({ trim(cfg.remote_lan), trim(cfg.remote_vpn) }) do
    -- Addresses and host names only: they go into a shell command.
    if h ~= '' and h:match('^[%w%.%-:]+$') then hosts[#hosts + 1] = h end
  end
  return hosts
end

local function remote_ready()
  if #remote_hosts() == 0 then return false, 'Set the remote PC\'s address (Settings > Remote PC).' end
  if #trim(cfg.remote_token) < 16 then return false, 'Set the remote PC\'s token (Settings > Remote PC).' end
  if not backend_file('avt_remote_train.sh') or not backend_file('avt_remote_run.sh') then
    return false, 'backend/avt_remote_*.sh is missing next to the script.'
  end
  return true
end

-- The remote PC's state, asked in the background every PROBE_S while the
-- option is on: curl writes each address's /status answer to a file
-- (ExecProcess without waiting), read at the next round. Kokoro and Whisper
-- always run here: they are fast on the Mac, sending the audio would cost more.

function remote.file(i, what, seq)
  return jobs_dir() .. '/remote_' .. (what or 'status') .. '_' .. i .. '_' .. (seq or remote.seq) .. '.txt'
end

-- The PC's trainings (GET /trainings): { name, where = 'pc', epoch, epochs, finished, sr, index,
-- weights = { { file, epoch } } } (newest model first).
function remote.parse_trainings(text)
  local out = {}
  for line in (text or ''):gmatch('[^\n]+') do
    local f = {}
    for v in (line .. '\t'):gmatch('([^\t]*)\t') do f[#f + 1] = v end
    if #f >= 7 and f[1] ~= '' then
      local t = { name = f[1], where = 'pc', epoch = tonumber(f[2]) or 0, epochs = tonumber(f[3]) or 0,
        finished = f[4] == '1', sr = tonumber(f[5]) or 0, index = f[6] == '1', weights = {} }
      for ep, file in f[7]:gmatch('(%d+):([^,]+)') do
        t.weights[#t.weights + 1] = { file = file, epoch = tonumber(ep), best = file:find('_best_epoch', 1, true) ~= nil }
      end
      out[#out + 1] = t
    end
  end
  return out
end

-- Reads the answers once they are in (curl takes well under a second at home),
-- or after `wait` seconds with whatever came.
function remote.read(wait)
  for i, h in ipairs(remote_hosts()) do
    local body = read_all(remote.file(i)) or ''
    if body:find('"ok": true', 1, true) then
      remote.online, remote.host, remote.t, remote.pending = true, h, reaper.time_precise(), false
      remote.asked = remote.sent
      remote.gpu = body:match('"gpu": "([^"]*)"') or ''
      remote.free = tonumber(body:match('"vram_free_mb": (%d+)') or '') or 0
      remote.busy = body:match('"busy": "([^"]+)"')
      remote.can = {}
      for _, k in ipairs({ 'train', 'rvc', 'qwen3', 'voxcpm2', 'seedvc', 'openvoice' }) do
        remote.can[k] = body:find('"can_' .. k .. '": true', 1, true) ~= nil
      end
      local tr = read_all(remote.file(i, 'trainings'))
      if tr then remote.trainings = remote.parse_trainings(tr) end
      return
    end
  end
  if not wait then return end
  remote.online, remote.host, remote.can, remote.busy, remote.pending = false, nil, {}, nil, false
  remote.t, remote.asked = reaper.time_precise(), remote.sent
end

function remote.step(now)
  if not cfg.remote_enabled or not remote_ready() then return end
  if remote.pending then remote.read(now - remote.sent > 6) end
  if now - remote.sent < remote.PROBE_S then return end
  for i = 1, #remote_hosts() do
    os.remove(remote.file(i)); os.remove(remote.file(i, 'trainings'))
  end
  remote.seq = remote.seq % 1000 + 1
  remote.sent, remote.pending = now, true
  mkdir(jobs_dir())
  -- One small script (ExecProcess does not run a shell): the trainings list
  -- first, so a /status answer on disk means both are in.
  local hdr = sh_quote('X-AVT-Token: ' .. trim(cfg.remote_token))
  local lines = {}
  for i, h in ipairs(remote_hosts()) do
    local base = string.format('http://%s:%d', h, math.floor(cfg.remote_port))
    os.remove(remote.file(i)); os.remove(remote.file(i, 'trainings'))
    lines[#lines + 1] = string.format('(curl -sf -m 4 -o %s -H %s %s/trainings; curl -sf -m 4 -o %s -H %s %s/status) &',
      sh_quote(remote.file(i, 'trainings')), hdr, base, sh_quote(remote.file(i)), hdr, base)
  end
  local script = jobs_dir() .. '/remote_probe.sh'
  write_all(script, 'PATH=/usr/bin:/bin\n' .. table.concat(lines, '\n') .. '\nwait\n')
  reaper.ExecProcess('/bin/sh ' .. dq(script), -2)
end

-- Stops whatever job the PC is running (e.g. one left by a closed REAPER).
function remote.stop_job()
  if not (remote.host and remote.busy) then return end
  reaper.ExecProcess(string.format('/usr/bin/curl -sf -m 4 -X POST -H %s http://%s:%d/job/%s/cancel',
    dq('X-AVT-Token: ' .. trim(cfg.remote_token)), remote.host, math.floor(cfg.remote_port), remote.busy), -2)
  remote.sent = -1000
end

-- Whether the remote state is still unknown (the option just turned on, the script just opened).
-- Also right after a job ended, until the PC answers again: before, it was busy with
-- that job, and a job started then (e.g. a voice kit's training) would wrongly run here.
function remote.checking()
  return cfg.remote_enabled and remote_ready() and (remote.t < 0 or remote.asked < remote.ended)
end

-- A job ended: the PC is asked again at once.
function remote.job_ended()
  if not cfg.remote_enabled then return end
  remote.ended, remote.sent, remote.pending = reaper.time_precise(), -1000, false
end

-- Remote PC profiles (e.g. "Home" and "Studio"): { name, lan, vpn, port, token },
-- parsed once and edited in place (remote.plist), saved as lines in
-- cfg.remote_profiles. The active one's values are copied into
-- cfg.remote_lan / vpn / port / token, which the rest of the script reads.
-- The first use turns the single PC set before into "Home".
function remote.profiles()
  if remote.plist then return remote.plist end
  local list = {}
  for line in cfg.remote_profiles:gmatch('[^\n]+') do
    local f = {}
    for v in (line .. '\t'):gmatch('([^\t]*)\t') do f[#f + 1] = v end
    if f[1] and f[1] ~= '' then
      list[#list + 1] = { name = f[1], lan = f[2] or '', vpn = f[3] or '', port = tonumber(f[4] or '') or 8642,
        token = f[5] or '' }
    end
  end
  remote.plist = list
  if #list == 0 then
    list[1] = { name = 'Home', lan = cfg.remote_lan, vpn = cfg.remote_vpn, port = cfg.remote_port,
      token = cfg.remote_token }
    remote.save_profiles()
    set_cfg('remote_profile', 'Home')
  end
  return list
end

function remote.save_profiles()
  local lines = {}
  for _, p in ipairs(remote.plist) do
    lines[#lines + 1] = table.concat({ p.name, trim(p.lan), trim(p.vpn), tostring(math.floor(p.port)), trim(p.token) },
      '\t')
  end
  set_cfg('remote_profiles', table.concat(lines, '\n'))
end

-- The active profile, its index, the list.
function remote.active()
  local list = remote.profiles()
  for i, p in ipairs(list) do if p.name == cfg.remote_profile then return p, i, list end end
  set_cfg('remote_profile', list[1].name)
  return list[1], 1, list
end

-- The active profile's values into cfg.remote_*; the PC's state is asked again.
function remote.apply()
  local p = remote.active()
  set_cfg('remote_lan', trim(p.lan)); set_cfg('remote_vpn', trim(p.vpn))
  set_cfg('remote_port', p.port); set_cfg('remote_token', trim(p.token))
  remote.online, remote.host, remote.busy, remote.can, remote.trainings = false, nil, nil, {}, {}
  remote.t, remote.sent, remote.pending = -1000, -1000, false
  S.remote_test = nil
end

function remote.use(name)
  set_cfg('remote_profile', name)
  remote.apply()
end

-- Profiles can change only while no job runs on the remote PC.
function remote.locked()
  return job_running() and job.label:find('remote PC', 1, true) ~= nil
end

-- A combo to switch profile (Settings, and the status bar when there are several).
function remote.combo(label, width)
  local cur, _, list = remote.active()
  ImGui.SetNextItemWidth(ctx, width)
  -- (Disabled around the whole combo: ImGui wants the same disabled state at
  -- BeginCombo and EndCombo, and a job may start while the list is open.)
  local locked = remote.locked()
  ImGui.BeginDisabled(ctx, locked)
  if ImGui.BeginCombo(ctx, label, cur.name) then
    for i, p in ipairs(list) do
      ImGui.PushID(ctx, i)
      if ImGui.Selectable(ctx, p.name .. (trim(p.lan) ~= '' and ('  (' .. trim(p.lan) .. ')') or ''), p == cur)
        and p ~= cur and not locked then
        remote.use(p.name)
      end
      ImGui.PopID(ctx)
    end
    ImGui.EndCombo(ctx)
  end
  ImGui.EndDisabled(ctx)
end

-- Whether a job of this kind ('train', 'rvc', 'qwen3') goes to the remote PC now.
local function remote_for(kind)
  return cfg.remote_enabled and remote.online and reaper.time_precise() - remote.t < remote.FRESH_S
    and remote.can[kind] == true
end

-- One line for the panels: where the heavy jobs run now.
function remote.line()
  if not cfg.remote_enabled then return nil end
  local line, col, action = remote.line_text()
  local p, _, list = remote.active()
  if #list > 1 then line = line:gsub('^Remote PC', 'Remote PC "' .. p.name .. '"', 1) end
  return line, col, action
end

function remote.line_text()
  local ok = remote_ready()
  if not ok then return 'Remote PC: not set up (Settings > Remote PC): working locally.', COL.WARN end
  if remote.t < 0 or reaper.time_precise() - remote.t > remote.FRESH_S then
    return 'Remote PC: checking...', COL.DIM
  end
  if not remote.online then return 'Remote PC: off or unreachable: working locally.', COL.DIM end
  local gb = remote.gpu ~= '' and string.format('%s, %.1f GB free', remote.gpu, remote.free / 1024) or 'no NVIDIA GPU'
  if remote.busy then
    if job_running() and job.label:find('on the remote PC', 1, true) then
      return 'Remote PC: running this job (' .. gb .. ').', COL.OK
    end
    return 'Remote PC: busy with a job started earlier: working locally.', COL.WARN, 'stop'
  end
  local ready = {}
  for _, e in ipairs({ { 'qwen3', 'Qwen3-TTS' }, { 'voxcpm2', 'VoxCPM2' }, { 'seedvc', 'Seed-VC' }, { 'openvoice', 'OpenVoice' }, { 'rvc', 'RVC' }, { 'train', 'Train' } }) do
    if remote.can[e[1]] then ready[#ready + 1] = e[2] end
  end
  if #ready == 0 then return 'Remote PC: no engine ready (' .. gb .. '): working locally.', COL.WARN end
  return 'Remote PC: on (' .. gb .. '): ' .. table.concat(ready, ', ') .. '.', COL.OK
end

-- Starts a remote /run job: steps with bare file names, the files to send, and
-- where the results land. Returns the job step (status/results files, argv).
function remote.run_step(dir, steps, uploads, dest)
  local st = { status = dir .. '/status1.txt', results = dir .. '/results1.txt' }
  local job_json, list, token_file = dir .. '/remote_job.json', dir .. '/remote_files.txt', dir .. '/token'
  write_all(job_json, json_encode({ steps = steps }))
  write_all(list, table.concat(uploads, '\n') .. '\n')
  write_all(token_file, trim(cfg.remote_token))
  local hosts = remote.host and { remote.host } or remote_hosts()
  st.argv = { '/bin/sh', backend_file('avt_remote_run.sh'), st.status, st.results, dest, job_json, list,
    table.concat(hosts, ','), tostring(math.floor(cfg.remote_port)), token_file }
  st.extra = { job_json, list, token_file, dir .. '/answer.txt', dir .. '/results1.txt.tmp' }
  return st
end

------------------------------------------------------------------------------
-- Install

local function install_engine(e)
  local installer, worker = backend_file('avt_install.sh'), backend_file('avt_worker.py')
  if not installer or not worker then
    say('backend/avt_install.sh or backend/avt_worker.py is missing next to the script.', COL.ERR)
    return
  end
  mkdir(jobs_dir())
  local backend = worker:match('^(.*)/[^/]*$')
  local dir = new_job_dir('install_' .. e.id)
  start_job('install', 'Installing ' .. e.name, dir,
    { { argv = { '/bin/sh', installer, e.id, data_dir(), backend } } },
    function(code)
      if code == 0 then say(e.name .. ' installed.', COL.OK)
      else say(e.name .. ': installation failed (exit ' .. code .. '). See the log in Jobs.', COL.ERR) end
    end)
end

------------------------------------------------------------------------------
-- Generate

local function engine_cfg_label(e)
  if e.id == 'kokoro' then return cfg.kokoro_voice end
  if e.id == 'qwen3' then
    if cfg.qwen_mode == 'preset' then return cfg.qwen_speaker end
    if cfg.qwen_mode == 'design' then return 'design' end
    return 'clone ' .. cfg.ref
  end
  return ''
end

-- What one generated line needs from the engine settings (the task minus text/out).
local function engine_task(e)
  if e.id == 'kokoro' then
    return { voice = cfg.kokoro_voice, lang = cfg.kokoro_voice:sub(1, 1), speed = cfg.kokoro_speed }
  elseif e.id == 'qwen3' then
    local t = { mode = cfg.qwen_mode, size = cfg.qwen_mode == 'design' and '1.7B' or cfg.qwen_size,
      language = cfg.qwen_lang, speaker = cfg.qwen_speaker, instruct = cfg.qwen_instruct }
    if cfg.qwen_mode == 'clone' then
      local r = ref_by_name(cfg.ref)
      t.ref_audio, t.ref_text = r and r.wav or '', r and trim(r.text) or ''
    end
    return t
  end
end

local function rvc_task_fields(v)
  return { pth = v.dir .. '/' .. v.pth, index = v.index ~= '' and (v.dir .. '/' .. v.index) or '',
    pitch = cfg.rvc_pitch, f0_method = cfg.rvc_f0, index_rate = cfg.rvc_index_rate,
    protect = cfg.rvc_protect, volume_envelope = cfg.rvc_rms }
end

-- Lines to generate: { { text, item? } }; and why there are none.
local function generation_plan()
  local items = selected_items()
  local plan = {}
  if cfg.text_source == 'typed' then
    local text = trim(cfg.text)
    if text == '' then return plan, 'Type the text to speak.' end
    if #items > 0 then
      for _, it in ipairs(items) do plan[#plan + 1] = { text = text, item = it } end
    elseif cfg.split_lines then
      for _, line in ipairs(text_lines(text)) do plan[#plan + 1] = { text = line } end
    else
      plan[1] = { text = text }
    end
  else
    if #items == 0 then return plan, 'Select the items whose ' ..
      (cfg.text_source == 'notes' and 'notes' or 'take names') .. ' hold the lines.' end
    for _, it in ipairs(items) do
      local text = item_text(it, cfg.text_source)
      if text ~= '' then plan[#plan + 1] = { text = text, item = it } end
    end
    if #plan == 0 then return plan, 'The selected items have no text there.' end
  end
  return plan
end

-- Whether the current settings produce commercial-safe audio, and why not.
local function generation_clearance(e)
  if not e.commercial then return false, e.name .. ' is non-commercial' end
  if cfg.rvc_after then
    local v = voice_by_id(cfg.rvc_voice)
    if v and v.license ~= 'commercial' then return false, 'the RVC voice is not cleared for commercial use' end
  end
  return true
end

-- Generation goes to the remote PC for Qwen3-TTS when it is on, with its RVC pass too.
local function generation_remote(e)
  return e.id == 'qwen3' and remote_for('qwen3') and (not cfg.rvc_after or remote_for('rvc'))
end

local function generation_blocker(e)
  if busy() then return 'A job is running.' end
  if e.id == 'qwen3' and remote.checking() then return 'Checking the remote PC...' end
  local far = generation_remote(e)
  if not far and not installed(e.id) then return e.name .. ' is not installed.' end
  if not backend_file('avt_worker.py') then return 'backend/avt_worker.py is missing next to the script.' end
  if e.id == 'qwen3' and cfg.qwen_mode == 'clone' then
    if not ref_by_name(cfg.ref) then return 'Choose a reference clip.' end
  end
  if e.id == 'qwen3' and cfg.qwen_mode == 'design' and trim(cfg.qwen_instruct) == '' then
    return 'Describe the voice to design.'
  end
  if cfg.rvc_after then
    if not far and not installed('rvc') then return 'RVC is not installed.' end
    if not voice_by_id(cfg.rvc_voice) then return 'Choose the RVC voice.' end
  end
  local _, why = generation_plan()
  return why
end

------------------------------------------------------------------------------
-- Resumable jobs (Generate, Convert). A job's description is kept in its folder
-- (resume.lua) from the start, so it can be paused (it stops after the line or
-- item in progress), cancelled, interrupted by closing the window, and resumed
-- later, also after a restart. A line or item is done once its final file
-- exists (the worker writes each file whole, through a .part file); what is done
-- goes into the project the job was started from as soon as the job stops.
-- (One table: the main chunk is near Lua's 200-local limit.)

-- A table as Lua source (fields starting with "_" are runtime-only: pointers).
function RJ.ser(v)
  local t = type(v)
  if t == 'string' then return string.format('%q', v)
  elseif t == 'number' or t == 'boolean' then return tostring(v) end
  if t ~= 'table' then return 'nil' end
  local parts = {}
  for k, x in pairs(v) do
    local tx = type(x)
    if (tx == 'string' or tx == 'number' or tx == 'boolean' or tx == 'table')
      and not (type(k) == 'string' and k:sub(1, 1) == '_') then
      parts[#parts + 1] = '[' .. (type(k) == 'number' and tostring(k) or string.format('%q', k)) .. ']=' .. RJ.ser(x)
    end
  end
  return '{' .. table.concat(parts, ',') .. '}'
end

function RJ.copy(t)
  local c = {}
  for k, v in pairs(t) do c[k] = v end
  return c
end

function RJ.save(rec) write_all(rec.dir .. '/resume.lua', 'return ' .. RJ.ser(rec) .. '\n') end

function RJ.load(dir)
  local src = read_all(dir .. '/resume.lua')
  if not src then return nil end
  local fn = load(src, 'resume', 't', {})
  local ok, rec = pcall(fn or function() end)
  if not ok or type(rec) ~= 'table' or not rec.units then return nil end
  rec.dir = dir
  return rec
end

-- The paused / interrupted jobs in the jobs folder (once per session; later the
-- list is kept up to date as jobs stop and resume).
function RJ.scan()
  if RJ.scanned then return end
  RJ.scanned = true
  for _, d in ipairs(list_dirs(jobs_dir())) do
    local rec = RJ.load(jobs_dir() .. '/' .. d)
    if rec then
      if rec.state == 'running' then rec.state = 'interrupted' end
      RJ.list[#RJ.list + 1] = rec
    end
  end
  table.sort(RJ.list, function(a, b) return (a.created or '') < (b.created or '') end)
end

function RJ.unlist(rec)
  for i = #RJ.list, 1, -1 do if RJ.list[i] == rec or RJ.list[i].dir == rec.dir then table.remove(RJ.list, i) end end
end

function RJ.project(rec)
  if rec._proj and reaper.ValidatePtr(rec._proj, 'ReaProject*') then return rec._proj end
  if (rec.proj_path or '') ~= '' then
    local i = 0
    while true do
      local p, path = reaper.EnumProjects(i)
      if not p then break end
      if path == rec.proj_path then rec._proj = p return p end
      i = i + 1
    end
  end
  return nil
end

function RJ.item_guid(item)
  local _, g = reaper.GetSetMediaItemInfo_String(item, 'GUID', '', false)
  return g
end

function RJ.find_item(proj, ptr, guid)
  if ptr and reaper.ValidatePtr2(proj, ptr, 'MediaItem*') then return ptr end
  for i = 0, reaper.CountMediaItems(proj) - 1 do
    local it = reaper.GetMediaItem(proj, i)
    if RJ.item_guid(it) == guid then return it end
  end
  return nil
end

function RJ.find_track(proj, ptr, guid)
  if ptr and reaper.ValidatePtr2(proj, ptr, 'MediaTrack*') then return ptr end
  if not guid then return nil end
  for i = 0, reaper.CountTracks(proj) - 1 do
    local tr = reaper.GetTrack(proj, i)
    if reaper.GetTrackGUID(tr) == guid then return tr end
  end
  return nil
end

-- Indices of the units still to make (no final file yet).
function RJ.todo(rec)
  local out = {}
  for i, u in ipairs(rec.units) do
    -- A voice kit: only its preview part until it is approved; lines dropped
    -- by the timbre check are not made again.
    local later = rec.kind == 'kit' and rec.stage == 'preview' and u.stage == 'full'
    local pending = not u.done and not u.dropped
    if rec.engine == 'voxcpm2' then pending = not rec.dataset_ready end
    if pending and not later and not reaper.file_exists(u.out) then out[#out + 1] = i end
  end
  return out
end

function RJ.count_done(rec)
  local n = 0
  for _, u in ipairs(rec.units) do if u.done or reaper.file_exists(u.out) then n = n + 1 end end
  return n
end

function RJ.noun(rec, n)
  local w = rec.kind == 'generate' and 'line' or 'item'
  return n .. ' ' .. w .. (n == 1 and '' or 's')
end

-- Puts the finished units not yet in the project into it. Returns how many,
-- or nil when the project is not open.
function RJ.collect(rec)
  if rec.kind == 'kit' then -- a dataset in a folder: nothing goes into a project
    local n = 0
    for _, u in ipairs(rec.units) do
      if not u.done and reaper.file_exists(u.out) then u.done, n = true, n + 1 end
    end
    return n
  end
  local proj = RJ.project(rec)
  if not proj then return nil end
  local began, added, new_items = false, 0, {}
  for _, u in ipairs(rec.units) do
    if not u.done and reaper.file_exists(u.out) then
      if not began then
        began = true
        reaper.PreventUIRefresh(1)
        reaper.Undo_BeginBlock2(proj)
      end
      if RJ['insert_' .. rec.kind](rec, proj, u, new_items) then added = added + 1 end
      u.done = true
    end
  end
  if began then
    if #new_items > 0 then
      reaper.SelectAllMediaItems(proj, false)
      for _, it in ipairs(new_items) do reaper.SetMediaItemSelected(it, true) end
    end
    local action = rec.kind == 'generate' and 'generate' or (rec.engine == 'openvoice' and 'OpenVoice V2' or 'RVC')
    reaper.Undo_EndBlock2(proj, TITLE .. ': ' .. action .. ' ' .. RJ.noun(rec, added), -1)
    reaper.PreventUIRefresh(-1)
    reaper.UpdateArrange()
  end
  return added
end

function RJ.insert_generate(rec, proj, u, new_items)
  local name = 'AVT ' .. rec.label_base .. ': ' .. u.text:gsub('%s+', ' '):sub(1, 80)
  local take
  if u.item_guid then
    local it = RJ.find_item(proj, u._item, u.item_guid)
    if not it then return false end -- deleted meanwhile: its file stays in the folder
    local _, _, t = add_take(it, u.out, name, not rec.commercial, rec.fit)
    take = t
  else
    local tr = RJ.find_track(proj, rec._track, rec.track_guid)
    if not tr then
      -- Its track is gone: a new one, with the project in front for that.
      if reaper.EnumProjects(-1) ~= proj then reaper.SelectProjectInstance(proj) end
      tr = target_track(proj)
      rec.track_guid = reaper.GetTrackGUID(tr)
    end
    rec._track = tr
    local stop
    stop, take = add_item(tr, rec.pos, u.out, name, not rec.commercial)
    rec.pos = stop + 0.5
    if take then new_items[#new_items + 1] = reaper.GetMediaItemTake_Item(take) end
  end
  if not take then return false end
  reaper.GetSetMediaItemTakeInfo_String(take, EXT_TEXT, u.text, true)
  if rec.design ~= '' then reaper.GetSetMediaItemTakeInfo_String(take, EXT_DESIGN, rec.design, true) end
  return true
end

function RJ.insert_convert(rec, proj, u)
  local it = RJ.find_item(proj, u._item, u.item_guid)
  if not it then return false end
  local label = rec.engine == 'openvoice' and 'OpenVoice V2' or 'RVC'
  return add_take(it, u.out, 'AVT ' .. label .. ' ' .. rec.voice_name .. rec.pitch .. ': ' .. u.src_name,
    rec.placeholder or u.placeholder or false, false)
end

-- Whether the job can run now (and where): blocker text or nil, and far.
function RJ.where(rec)
  if rec.kind == 'kit' then
    if remote.checking() then return 'Checking the remote PC...' end
    if rec.dataset_ready or rec.state == 'training' then return nil, false end -- no synthesis left
    local engine = rec.engine or 'qwen3' -- a saved legacy kit still uses its original recipe
    local far = remote_for(engine) and (not rec.guided or remote_for('seedvc'))
    if not far and not installed(engine) then return ENGINE_BY_ID[engine].name .. ' is not installed here, or not available on the PC with the required engines.' end
    if not far and rec.guided and not installed('seedvc') then return 'Seed-VC is not installed alongside VoxCPM2.' end
    return nil, far
  end
  if rec.kind == 'generate' then
    local e = ENGINE_BY_ID[rec.engine]
    if e.id == 'qwen3' and remote.checking() then return 'Checking the remote PC...' end
    local far = e.id == 'qwen3' and remote_for('qwen3') and (not rec.rvc or remote_for('rvc'))
    if not far and not installed(e.id) then return e.name .. ' is not installed.' end
    if not far and rec.rvc and not installed('rvc') then return 'RVC is not installed.' end
    return nil, far
  end
  if remote.checking() then return 'Checking the remote PC...' end
  local engine = rec.engine or 'rvc'
  local far = remote_for(engine)
  if not far and not installed(engine) then return ENGINE_BY_ID[engine].name .. ' is not installed.' end
  return nil, far
end

function RJ.blocker(rec)
  if busy() then return 'A job is running.' end
  if rec.kind ~= 'kit' and not RJ.project(rec) then
    return 'Open "' .. (rec.proj_name ~= '' and rec.proj_name or 'its project') .. '" first: the results go there.'
  end
  return (RJ.where(rec))
end

-- One worker step here (pause_path: the job's pause file).
function RJ.local_step(rec, engine, tasks, n)
  local s = { json = rec.dir .. '/job' .. n .. '.json', status = rec.dir .. '/status' .. n .. '.txt',
    results = rec.dir .. '/results' .. n .. '.txt' }
  local job_t = { engine = engine, device = cfg.device, status_path = s.status, results_path = s.results,
    tasks = tasks, pause_path = rec.dir .. '/pause' }
  if engine == 'rvc' then job_t.applio_dir = applio_dir() end
  write_all(s.json, json_encode(job_t))
  s.argv = { env_python(engine), '-u', backend_file('avt_worker.py'), s.json }
  return s
end

-- The steps for the units in `todo`, here or on the remote PC (far).
function RJ.steps(rec, todo, far)
  local first, second = {}, {}
  for _, i in ipairs(todo) do
    if rec.kind == 'generate' then
      local t = RJ.copy(rec.tts[i])
      -- Its TTS already made (an earlier run stopped between the two steps): only RVC left.
      if not (rec.rvc and not far and reaper.file_exists(t.out)) then first[#first + 1] = t end
      if rec.rvc then second[#second + 1] = RJ.copy(rec.rvc[i]) end
    else
      first[#first + 1] = RJ.copy(rec.tasks[i])
    end
  end
  local e1 = rec.engine or (rec.kind == 'kit' and 'qwen3' or 'rvc')
  if not far then
    local steps = {}
    if #first > 0 then steps[#steps + 1] = RJ.local_step(rec, e1, first, 1) end
    if #second > 0 then steps[#steps + 1] = RJ.local_step(rec, 'rvc', second, 2) end
    return steps
  end
  -- Remote: bare file names (the PC resolves them in its work folder); the
  -- reference clip, the voice files and the inputs go along; the made files
  -- land in the output folder.
  local uploads, seen = {}, {}
  local function send(path)
    if path and path ~= '' and not seen[path] then seen[path] = true; uploads[#uploads + 1] = path end
    return (path and path ~= '') and basename(path) or path
  end
  -- Files made earlier in the same job (a voice kit's references) go along when
  -- they are here already; otherwise the PC makes them in this run first.
  local function send_made(path)
    if path and reaper.file_exists(path) then return send(path) end
    return path and basename(path)
  end
  for _, t in ipairs(first) do
    if t['in'] then t['in'] = send(t['in']) end
    if t.src_ref then t.src_ref = send(t.src_ref) end
    t.out = basename(t.out)
    if t.anchor then t.anchor = send(t.anchor) end
    if t.mode == 'kit_line' then t.ref_audio = send_made(t.ref_audio) end
    if t.cands then
      local c = {}
      for i, path in ipairs(t.cands) do c[i] = send_made(path) end
      t.cands = c
    end
    if t.ref_audio and t.mode ~= 'kit_line' then
      if type(t.ref_audio) == 'table' then -- an OpenVoice voice: a list of reference WAVs
        local l = {}
        for i, p in ipairs(t.ref_audio) do l[i] = send(p) end
        t.ref_audio = l
      else
        t.ref_audio = send(t.ref_audio)
      end
    end
    if t.pth then t.pth, t.index = send(t.pth), send(t.index) end
  end
  for _, r in ipairs(second) do
    r['in'], r.out = basename(r['in']), basename(r.out)
    r.pth, r.index = send(r.pth), send(r.index)
  end
  local spec = { { engine = e1, tasks = first } }
  if #second > 0 then spec[2] = { engine = 'rvc', tasks = second } end
  return { remote.run_step(rec.dir, spec, uploads, rec.out_dir) }
end

-- The files a job keeps between runs, removed when it ends for good.
function RJ.files(rec)
  local list = { rec.dir .. '/resume.lua', rec.dir .. '/pause', rec.dir .. '/paused' }
  if rec.kind == 'kit' then return list end -- its files are the dataset: they stay
  if rec.engine == 'openvoice' then
    if rec.ref_list then
      for _, p in ipairs(rec.ref_list) do list[#list + 1] = p end
    else
      list[#list + 1] = rec.dir .. '/ov_target.wav' -- jobs saved before the voice library
    end
    if rec.actor_ref then list[#list + 1] = rec.dir .. '/ov_actor.wav' end
  end
  for i, u in ipairs(rec.units) do
    local root = u.out:gsub('%.wav$', '')
    list[#list + 1] = root .. '.part.wav'
    if rec.rvc then
      local tin = rec.tts[i].out
      list[#list + 1] = tin
      list[#list + 1] = (tin:gsub('%.wav$', '')) .. '.part.wav'
    end
    if rec.tasks then list[#list + 1] = rec.tasks[i]['in'] end
  end
  return list
end

-- Runs the units still to make. Returns false when it could not start.
function RJ.run(rec)
  if busy() then say('A job is running.', COL.WARN) return false end
  local why, far = RJ.where(rec)
  if why then say(why, COL.ERR) return false end
  RJ.collect(rec) -- made before an interruption, not in the project yet
  local todo = RJ.todo(rec)
  if #todo == 0 then RJ.finish(rec, 0, {}) return true end
  for _, f in ipairs({ 'done', 'cancel', 'pid', 'pause', 'paused' }) do os.remove(rec.dir .. '/' .. f) end
  local steps = RJ.steps(rec, todo, far)
  rec._todo = todo -- a single step: its results follow this order
  rec.state = 'running'
  RJ.save(rec)
  RJ.unlist(rec)
  local total = #rec.units
  local label = (rec.kind == 'generate' and 'Generating ' or 'Converting ') .. RJ.noun(rec, total)
    .. (#todo < total and (' (resumed, ' .. (total - #todo) .. ' done)') or '')
    .. (rec.kind == 'convert' and (' to ' .. rec.voice_name) or '')
  if rec.kind == 'kit' then
    label = (rec.stage == 'preview' and 'Voice kit preview "' or 'Voice kit "') .. rec.name .. '": '
      .. #todo .. ' clips'
  end
  label = label .. (far and ' on the remote PC' or (cfg.remote_enabled and ' on this Mac' or ''))
  start_job(rec.kind, label, rec.dir, steps, function(code, results) RJ.finish(rec, code, results) end, {}, {})
  if job and not job.finished then
    job.rec, job.pause_file = rec, rec.dir .. '/pause'
    job.far = far
    if #todo < total and rec.kind ~= 'kit' then job.resumed = { before = total - #todo, todo = #todo, total = total } end
    -- Long batches (e.g. half an hour of lines for a training, slow on MPS with
    -- Qwen3-TTS): one hour plus two minutes per line, at most a day.
    job.max_wait = math.min(24 * 3600, 3600 + 120 * #todo)
  end
  return true
end

-- After a run: code 0 done, 75 paused, 130 cancelled, 143 interrupted, else failed.
function RJ.finish(rec, code, results)
  if rec.kind == 'kit' then return RJ.kit_finish(rec, code, results) end
  local first_err
  for _, r in ipairs(results or {}) do
    if r and not r.ok and not r.todo and not r.paused and r.err and r.err ~= '' then first_err = r.err break end
  end
  if code ~= 0 and code ~= 75 and code ~= 130 and code ~= 143 and not first_err then
    first_err = 'exit code ' .. code .. ': ' .. last_lines(S.log, 1)
  end
  local added = RJ.collect(rec)
  local left = #RJ.todo(rec)
  local total = #rec.units
  local made = total - left
  local where = ''
  local proj = RJ.project(rec)
  if proj and proj ~= reaper.EnumProjects(-1) then
    where = ' into "' .. (rec.proj_name ~= '' and rec.proj_name or 'its project') .. '" (another tab)'
  end
  local ends = code == 130 or left == 0
  if added == nil then
    -- Its project is not open: everything stays for a resume with it open.
    ends = false
    say(string.format('%s: %s made, its project "%s" is not open: they go in when you resume it (Jobs).',
      rec.title, made, rec.proj_name), COL.WARN)
  elseif code == 130 then
    say(string.format('%s cancelled: %s of %d kept%s.', rec.title, RJ.noun(rec, made), total, where), COL.WARN)
  elseif left == 0 then
    say(string.format('%s%s done%s.', RJ.noun(rec, total), rec.placeholder_note or '', where), COL.OK)
  elseif code == 75 and rec._move then
    say(string.format('%s: %d of %d done here, the rest goes to the remote PC.', rec.title, made, total), COL.OK)
  elseif code == 75 then
    say(string.format('%s paused: %d of %d done%s. Resume it from Jobs.', rec.title, made, total, where), COL.WARN)
  else
    say(string.format('%s: %d of %d done, %d not%s: %s. Resume from Jobs to retry them.', rec.title, made, total,
      left, where, first_err or 'stopped'), COL.ERR)
  end
  if job and job.rec == rec then job.temp = {} end
  if ends then
    if rec.track_new and made == 0 and proj then
      local tr = RJ.find_track(proj, rec._track, rec.track_guid)
      if tr and reaper.CountTrackMediaItems(tr) == 0 then reaper.DeleteTrack(tr) end
    end
    for _, f in ipairs(RJ.files(rec)) do os.remove(f) end
    RJ.unlist(rec)
  else
    rec.state = code == 75 and 'paused' or 'stopped'
    rec.note = first_err
    RJ.save(rec)
    RJ.unlist(rec)
    RJ.list[#RJ.list + 1] = rec
    -- "Move to the remote PC": paused for that, it goes on there at once
    -- (deferred: this runs inside the ending job's callback).
    if code == 75 and rec._move then
      rec._move = nil
      S.after_job = function() if not busy() then RJ.run(rec) end end
    end
  end
end

-- A generation or conversion running here that the remote PC could take now.
function RJ.can_move()
  if not (job_running() and job.rec and not job.far and not job.pausing) then return false end
  local _, far = RJ.where(job.rec)
  return far == true
end

function RJ.move()
  job.rec._move, job.pausing = true, true
  write_all(job.pause_file, '')
end

-- Forgets a paused job: what is done stays where it is, the rest is not made.
function RJ.discard(rec)
  RJ.collect(rec)
  for _, f in ipairs(RJ.files(rec)) do os.remove(f) end
  for _, f in ipairs({ 'run.sh', 'log.txt', 'done', 'pid', 'cancel', 'job1.json', 'job2.json', 'status1.txt',
    'status2.txt', 'results1.txt', 'results2.txt', 'remote_job.json', 'remote_files.txt', 'token', 'answer.txt' }) do
    os.remove(rec.dir .. '/' .. f)
  end
  os.remove(rec.dir)
  RJ.unlist(rec)
end

local function start_generation()
  local e = ENGINE_BY_ID[cfg.engine]
  local plan = generation_plan()
  if #plan == 0 then return end
  mkdir(jobs_dir())
  local dir = new_job_dir('gen')
  local out_dir = output_dir()
  local stamp = os.date('%Y%m%d-%H%M%S')
  local rvc_v = cfg.rvc_after and voice_by_id(cfg.rvc_voice) or nil
  local commercial = generation_clearance(e)
  local prefix = safe_name(e.id .. '_' .. engine_cfg_label(e) .. (rvc_v and ('_' .. rvc_v.name) or ''))
  -- Everything read now (settings, selection, cursor, project in front, track
  -- for new items) and kept with the job: they may change while it runs or
  -- before it is resumed.
  local proj, proj_path = reaper.EnumProjects(-1)
  local label_base = e.name .. ' ' .. engine_cfg_label(e) .. (rvc_v and (' > RVC ' .. rvc_v.name) or '')
  local rec = { kind = 'generate', dir = dir, engine = e.id, out_dir = out_dir, units = {}, tts = {},
    rvc = rvc_v and {} or nil, proj_path = proj_path or '', proj_name = reaper.GetProjectName(proj), _proj = proj,
    pos = reaper.GetCursorPosition(), commercial = commercial, fit = cfg.fit_item,
    design = (e.id == 'qwen3' and cfg.qwen_mode == 'design') and trim(cfg.qwen_instruct) or '',
    label_base = label_base, title = label_base, placeholder_note = commercial and '' or ' (placeholder)',
    created = os.date('%Y-%m-%d %H:%M') }
  for i, line in ipairs(plan) do
    local final = string.format('%s/%s_%s_%02d.wav', out_dir, prefix, stamp, i)
    local u = { out = final, text = line.text }
    if line.item then u.item_guid, u._item = RJ.item_guid(line.item), line.item end
    local t = engine_task(e)
    t.text = line.text
    if rvc_v then
      t.out = string.format('%s/tts_%02d.wav', dir, i)
      local r = rvc_task_fields(rvc_v)
      r['in'], r.out = t.out, final
      rec.rvc[i] = r
    else
      t.out = final
    end
    rec.tts[i], rec.units[i] = t, u
  end
  for _, u in ipairs(rec.units) do
    if not u.item_guid then
      local tr, new = target_track(proj)
      rec._track, rec.track_guid, rec.track_new = tr, reaper.GetTrackGUID(tr), new
      break
    end
  end
  if not RJ.run(rec) then RJ.discard(rec) end
end

------------------------------------------------------------------------------
-- Convert: the selected items are the performances, never implicit target references.

local RVC_INPUT_RATE = 48000
local MAX_CONVERT_S = 600

local REF_MAX_S = 30

------------------------------------------------------------------------------
-- OpenVoice voices: data_dir/voices/ov/<name>/ holds the reference WAVs and a
-- manifest.txt listing the exact paths this script wrote (the WAVs and their
-- .ph provenance markers). Deleting a voice removes exactly those paths: the
-- folder itself only goes when nothing else is in it.

local ov_voices = {}
local function ov_voices_root() return data_dir() .. '/voices/ov' end

local function load_ov_voices()
  ov_voices = {}
  for _, d in ipairs(list_dirs(ov_voices_root())) do
    local dir = ov_voices_root() .. '/' .. d
    -- The manifest is the record of a voice: a folder without one (a leftover
    -- after a delete, or something the user put here) is not a voice.
    if reaper.file_exists(dir .. '/manifest.txt') then
      local files, wavs, placeholder = {}, {}, false
      for _, line in ipairs(text_lines(read_all(dir .. '/manifest.txt') or '')) do
        files[#files + 1] = line
        if extension(line) == 'wav' then
          wavs[#wavs + 1] = line
          if reaper.file_exists(line:sub(1, -5) .. '.ph') then placeholder = true end
        end
      end
      ov_voices[#ov_voices + 1] = { name = d, dir = dir, wavs = wavs, files = files, placeholder = placeholder }
    end
  end
  table.sort(ov_voices, function(a, b) return a.name:lower() < b.name:lower() end)
end

local function ov_voice_by_name(name)
  for _, v in ipairs(ov_voices) do if v.name == name then return v end end
  return nil
end

-- A folder name for `base` that no loaded voice already takes.
local function ov_voice_folder(base)
  local taken = {}
  for _, v in ipairs(ov_voices) do taken[v.name] = true end
  local name, n = base, 1
  while taken[name] do n = n + 1 name = base .. '_' .. n end
  return name
end

-- Creates the voice folder with an empty manifest. Returns the voice, or nil and why.
local function create_ov_voice(name)
  local folder = ov_voice_folder(safe_name(name))
  local dir = ov_voices_root() .. '/' .. folder
  mkdir(dir)
  if not write_all(dir .. '/manifest.txt', '') then return nil, 'cannot create the voice folder' end
  load_ov_voices()
  return ov_voice_by_name(folder)
end

-- Renders the selected items into `v` as new reference WAVs (up to REF_MAX_S
-- each) and appends their exact paths to the voice's manifest. Returns whether
-- at least one item was added.
local function add_selected_to_ov_voice(v)
  if busy() then say('A job is running.', COL.WARN) return false end
  local items = selected_items()
  if #items == 0 then say('Select the items to add to the voice.', COL.WARN) return false end
  mkdir(v.dir)
  -- The next free ref_XX number: the manifest is the record of what exists.
  local n = 0
  for _, w in ipairs(v.wavs) do
    local k = tonumber(w:match('ref_(%d+)%.wav$'))
    if k and k > n then n = k end
  end
  local new_files, added, err = {}, 0, nil
  for _, item in ipairs(items) do
    n = n + 1
    local path = string.format('%s/ref_%02d.wav', v.dir, n)
    while reaper.file_exists(path) do n = n + 1 path = string.format('%s/ref_%02d.wav', v.dir, n) end
    local ok, why = render_item(item, path, 24000, REF_MAX_S, 0.25)
    if not ok then
      err = why
    else
      added = added + 1
      new_files[#new_files + 1] = path
      local take = reaper.GetActiveTake(item)
      if take and take_name(take):sub(1, 4) == '[PH]' then
        local ph_path = path:sub(1, -5) .. '.ph'
        if write_all(ph_path, 'Placeholder source\n') then
          new_files[#new_files + 1] = ph_path
        else
          os.remove(path)
          new_files[#new_files] = nil
          added = added - 1
          err = 'cannot save reference provenance'
        end
      end
    end
  end
  if added == 0 then
    if err then say('Add to voice: ' .. tostring(err), COL.ERR) end
    return false
  end
  local lines = {}
  for _, f in ipairs(v.files) do lines[#lines + 1] = f end
  for _, f in ipairs(new_files) do lines[#lines + 1] = f end
  if not write_all(v.dir .. '/manifest.txt', table.concat(lines, '\n') .. '\n') then
    for _, f in ipairs(new_files) do os.remove(f) end
    say('Add to voice: cannot write the manifest.', COL.ERR)
    return false
  end
  load_ov_voices()
  say('Added ' .. added .. ' item(s) to "' .. v.name .. '".' .. (err and (' (' .. tostring(err) .. ' skipped)') or ''),
    err and COL.WARN or COL.OK)
  return true
end

-- Deletes the voice: exactly the files its manifest lists, then the manifest,
-- then the folder (which stays when the user put anything else in it).
local function delete_ov_voice(v)
  for _, f in ipairs(v.files) do os.remove(f) end
  os.remove(v.dir .. '/manifest.txt')
  os.remove(v.dir)
  if cfg.ov_voice == v.name then set_cfg('ov_voice', '') end
  load_ov_voices()
end

-- Deletes one reference of a voice: its WAV and its .ph marker, exactly the
-- paths the manifest lists. The manifest is rewritten first, so a failed write
-- deletes nothing.
local function remove_ov_ref(v, wav)
  if busy() then say('A job is running.', COL.WARN) return false end
  local ph = wav:sub(1, -5) .. '.ph'
  local gone = { [wav] = true }
  for _, f in ipairs(v.files) do if f == ph then gone[ph] = true end end
  local lines = {}
  for _, f in ipairs(v.files) do if not gone[f] then lines[#lines + 1] = f end end
  local text = #lines > 0 and (table.concat(lines, '\n') .. '\n') or ''
  if not write_all(v.dir .. '/manifest.txt', text) then
    say('Remove reference: cannot write the manifest.', COL.ERR)
    return false
  end
  for f in pairs(gone) do os.remove(f) end
  load_ov_voices()
  say('Reference removed from "' .. v.name .. '".', COL.OK)
  return true
end

-- The selected item becomes a new OpenVoice voice (one reference). Returns the
-- voice, or nil. (Generate's "Use as OpenVoice character".)
local function use_as_ov_voice()
  if busy() then return nil end
  if reaper.CountSelectedMediaItems(0) ~= 1 then say('Select exactly one spoken reference take.', COL.WARN) return nil end
  local item = reaper.GetSelectedMediaItem(0, 0)
  local take = audio_take(item)
  if not take then say('Select one spoken audio take for the reference.', COL.WARN) return nil end
  local v, why = create_ov_voice(safe_name(take_name(take), 'voice'))
  if not v then say('OpenVoice voice: ' .. tostring(why), COL.ERR) return nil end
  if not add_selected_to_ov_voice(v) then return nil end
  set_cfg('ov_voice', v.name)
  return v
end

local function convert_blocker()
  if busy() then return 'A job is running.' end
  if remote.checking() then return 'Checking the remote PC...' end
  local engine = cfg.convert_engine == 'openvoice' and 'openvoice' or 'rvc'
  if not remote_for(engine) and not installed(engine) then return ENGINE_BY_ID[engine].name .. ' is not installed.' end
  if not backend_file('avt_worker.py') then return 'backend/avt_worker.py is missing next to the script.' end
  if engine == 'openvoice' then
    local v = ov_voice_by_name(cfg.ov_voice)
    if not v or #v.wavs == 0 then return 'Create a voice with a reference in the Voices panel.' end
  elseif not voice_by_id(cfg.rvc_voice) then return 'Choose a voice (1. Voice).' end
  if reaper.CountSelectedMediaItems(0) == 0 then return 'Select the items to convert.' end
  return nil
end

local function start_conversion()
  local ov = cfg.convert_engine == 'openvoice'
  local v = voice_by_id(cfg.rvc_voice)
  if ov then v = ov_voice_by_name(cfg.ov_voice) end
  if not v then say('Choose a voice first.', COL.ERR) return end
  local items = selected_items()
  mkdir(jobs_dir())
  local dir = new_job_dir(ov and 'openvoice' or 'rvc')
  local out_dir = output_dir()
  local stamp = os.date('%Y%m%d-%H%M%S')
  local proj, proj_path = reaper.EnumProjects(-1)
  local pitch = not ov and cfg.rvc_pitch ~= 0 and string.format(' %+d', cfg.rvc_pitch) or ''
  local placeholder
  -- [PH] only when a reference itself comes from a [PH] take (the rights
  -- checkbox is gone, refactor 2026-12-06).
  if ov then placeholder = v.placeholder or false
  else placeholder = v.license ~= 'commercial' end
  local rec = { kind = 'convert', engine = ov and 'openvoice' or 'rvc', dir = dir, out_dir = out_dir, units = {}, tasks = {},
    proj_path = proj_path or '', proj_name = reaper.GetProjectName(proj), _proj = proj,
    voice_name = v.name, pitch = pitch, placeholder = placeholder,
    title = (ov and 'OpenVoice V2 ' or 'RVC ') .. v.name .. pitch, placeholder_note = placeholder and ' (placeholder)' or '',
    created = os.date('%Y-%m-%d %H:%M') }
  if ov then
    -- These job-owned snapshots survive pause/resume and have distinct remote basenames.
    rec.ref_list = {}
    for i, w in ipairs(v.wavs) do
      local dst = string.format('%s/ov_ref_%02d.wav', dir, i)
      local ok, err = copy_file(w, dst)
      if not ok then RJ.discard(rec); say('Cannot save the voice references for this job: ' .. tostring(err), COL.ERR) return end
      rec.ref_list[#rec.ref_list + 1] = dst
    end
  end
  local skipped = {}
  for i, item in ipairs(items) do
    local input = string.format('%s/in_%02d.wav', dir, i)
    -- Short standalone grunts are valid with OpenVoice (the converter needs ~18 ms).
    local ok, err = render_item(item, input, RVC_INPUT_RATE, MAX_CONVERT_S, ov and 0.02 or nil)
    if ok then
      local t = ov and { ref_audio = rec.ref_list, tau = cfg.ov_tau } or rvc_task_fields(v)
      t['in'] = input
      t.out = ov and string.format('%s/%s_%02d.wav', out_dir, basename(dir) .. '_' .. safe_name(v.name), i)
        or string.format('%s/rvc_%s_%s_%02d.wav', out_dir, safe_name(v.name), stamp, i)
      local take = reaper.GetActiveTake(item)
      rec.tasks[#rec.tasks + 1] = t
      rec.units[#rec.units + 1] = { out = t.out, item_guid = RJ.item_guid(item), _item = item,
        src_name = take and take_name(take) or '', placeholder = ov and take and take_name(take):sub(1, 4) == '[PH]' or nil }
    else
      skipped[#skipped + 1] = err
    end
  end
  if #rec.units == 0 then
    if ov then RJ.discard(rec) else os.remove(dir) end
    say('Nothing to convert: ' .. (skipped[1] or ''), COL.ERR)
    return
  end
  if not RJ.run(rec) then RJ.discard(rec) return end
  if #skipped > 0 then say(S.msg .. ' (' .. #skipped .. ' skipped: ' .. skipped[1] .. ')', COL.WARN) end
end

-- Classic Convert (A/B test, 2026-12-06): the pre-voice-library flow, kept as
-- it was — one pinned reference passed as a single path (the worker's string
-- branch, extract_se on one file), no actor, no voice list.
local function classic_blocker()
  if busy() then return 'A job is running.' end
  if remote.checking() then return 'Checking the remote PC...' end
  if not remote_for('openvoice') and not installed('openvoice') then return ENGINE_BY_ID.openvoice.name .. ' is not installed.' end
  if not backend_file('avt_worker.py') then return 'backend/avt_worker.py is missing next to the script.' end
  local r = ref_by_name(cfg.ov_target)
  if not r or not reaper.file_exists(r.wav) then return 'Pin a reference first.' end
  if reaper.CountSelectedMediaItems(0) == 0 then return 'Select the items to convert.' end
  return nil
end

local function start_classic_conversion()
  local r = ref_by_name(cfg.ov_target)
  if not r then say('Pin a reference first.', COL.ERR) return end
  local items = selected_items()
  mkdir(jobs_dir())
  local dir = new_job_dir('openvoice')
  local out_dir = output_dir()
  local proj, proj_path = reaper.EnumProjects(-1)
  local rec = { kind = 'convert', engine = 'openvoice', dir = dir, out_dir = out_dir, units = {}, tasks = {},
    proj_path = proj_path or '', proj_name = reaper.GetProjectName(proj), _proj = proj,
    voice_name = r.name, pitch = '', placeholder = r.placeholder or false,
    title = 'OpenVoice V2 (classic) ' .. r.name, placeholder_note = r.placeholder and ' (placeholder)' or '',
    created = os.date('%Y-%m-%d %H%M') }
  local target = dir .. '/ov_target.wav'
  if not copy_file(r.wav, target) then
    RJ.discard(rec)
    say('Cannot save the reference for this job.', COL.ERR)
    return
  end
  local skipped = {}
  for i, item in ipairs(items) do
    local input = string.format('%s/in_%02d.wav', dir, i)
    local ok, err = render_item(item, input, RVC_INPUT_RATE, MAX_CONVERT_S, 0.02)
    if ok then
      local t = { ref_audio = target, tau = cfg.ov_tau }
      t['in'] = input
      t.out = string.format('%s/%s_%02d.wav', out_dir, basename(dir) .. '_' .. safe_name(r.name), i)
      local take = reaper.GetActiveTake(item)
      rec.tasks[#rec.tasks + 1] = t
      rec.units[#rec.units + 1] = { out = t.out, item_guid = RJ.item_guid(item), _item = item,
        src_name = take and take_name(take) or '', placeholder = take and take_name(take):sub(1, 4) == '[PH]' or nil }
    else
      skipped[#skipped + 1] = err
    end
  end
  if #rec.units == 0 then
    RJ.discard(rec)
    say('Nothing to convert: ' .. (skipped[1] or ''), COL.ERR)
    return
  end
  if not RJ.run(rec) then RJ.discard(rec) return end
  if #skipped > 0 then say(S.msg .. ' (' .. #skipped .. ' skipped: ' .. skipped[1] .. ')', COL.WARN) end
end

-- Writes `item` as a new reference clip (up to 30 s, mono 24 kHz) named after
-- `base`, with `transcript`. Returns the reference name, or nil and why.
local function save_reference(item, base, transcript, selection_key)
  local name, n = base, 1
  while reaper.file_exists(refs_dir() .. '/' .. name .. '.wav') do
    n = n + 1
    name = base .. '_' .. n
  end
  mkdir(refs_dir())
  local ok, err = render_item(item, refs_dir() .. '/' .. name .. '.wav', 24000, REF_MAX_S, selection_key and 0.25 or nil)
  if not ok then return nil, err end
  local take = reaper.GetActiveTake(item)
  if take and take_name(take):sub(1, 4) == '[PH]' and not write_all(refs_dir() .. '/' .. name .. '.ph', 'Placeholder source\n') then
    os.remove(refs_dir() .. '/' .. name .. '.wav')
    return nil, 'cannot save reference provenance'
  end
  if transcript and transcript ~= '' then write_all(refs_dir() .. '/' .. name .. '.txt', transcript) end
  load_refs()
  set_cfg(selection_key or 'ref', name)
  return name
end

-- Capturing never changes the Qwen reference, or depends on which item is selected later.
local function capture_conversion_ref(key)
  if busy() then return false end
  if reaper.CountSelectedMediaItems(0) ~= 1 then say('Select exactly one spoken reference take.', COL.WARN) return false end
  local item = reaper.GetSelectedMediaItem(0, 0)
  local take = audio_take(item)
  if not take then say('Select one spoken audio take for the reference.', COL.WARN) return false end
  local name, err = save_reference(item, safe_name(take_name(take), 'voice'), nil, key)
  if not name then say('OpenVoice reference: ' .. tostring(err), COL.ERR) return false end
  say('Saved "' .. name .. '". Now select the performance items to convert.', COL.OK)
  return true
end

-- A reference clip from the selected item (cloning).
local function capture_reference()
  local item = reaper.GetSelectedMediaItem(0, 0)
  if not item then say('Select the item to use as reference.', COL.WARN) return end
  local take = reaper.GetActiveTake(item)
  local name, err = save_reference(item, safe_name(take and take_name(take) or '', 'reference'))
  if not name then say('Reference: ' .. err, COL.ERR) return end
  say('Reference "' .. name .. '" captured. Type what it says (better cloning).', COL.OK)
end

-- "Design, then clone" (the workflow Qwen3-TTS documents for keeping one designed
-- voice across many lines): the selected generated item becomes the reference,
-- with its line as transcript, and the mode switches to Clone.
local function use_as_voice()
  local item = reaper.GetSelectedMediaItem(0, 0)
  if not item then say('Select the generated item whose voice to keep.', COL.WARN) return end
  local take = reaper.GetActiveTake(item)
  if not take then say('The selected item has no take.', COL.WARN) return end
  local text, design = take_ext(take, EXT_TEXT), take_ext(take, EXT_DESIGN)
  if text == '' then text = item_text(item, 'takename') end
  if design == '' then design = trim(cfg.qwen_instruct) end
  local name, err = save_reference(item, safe_name(design:sub(1, 32), 'designed_voice'), text)
  if not name then say('Use as voice: ' .. err, COL.ERR) return end
  set_cfg('qwen_mode', 'clone')
  local long = reaper.GetMediaItemInfo_Value(item, 'D_LENGTH') > REF_MAX_S
  say('Voice "' .. name .. '" kept: Clone mode now uses it for every line.'
    .. (long and (' The item is longer than ' .. REF_MAX_S .. ' s: only its start was kept; '
      .. 'check the transcript.') or ''), long and COL.WARN or COL.OK)
end

------------------------------------------------------------------------------
-- Transcription (Whisper): the selected items' speech becomes the text to generate.

local MAX_TRANSCRIBE_S = 600

local function transcribe_blocker()
  if busy() then return 'A job is running.' end
  if not installed('whisper') then return 'Whisper is not installed.' end
  if not backend_file('avt_worker.py') then return 'backend/avt_worker.py is missing next to the script.' end
  if reaper.CountSelectedMediaItems(0) == 0 then return 'Select the items to transcribe.' end
  return nil
end

local function start_transcription()
  local items = selected_items()
  mkdir(jobs_dir())
  local dir = new_job_dir('whisper')
  local audio_dir = dir .. '/audio'
  start_prep('Preparing ' .. #items .. ' item(s) for Whisper', audio_dir, items, 16000, MAX_TRANSCRIBE_S,
    function(p)
      local tasks, temp = {}, {}
      for _, f in ipairs(p.files) do
        local txt = f.path:gsub('%.wav$', '.txt')
        tasks[#tasks + 1] = { ['in'] = f.path, out = txt, language = cfg.whisper_lang, model = cfg.whisper_model }
        temp[#temp + 1] = f.path
        temp[#temp + 1] = txt
      end
      local st = { json = dir .. '/job1.json', status = dir .. '/status1.txt', results = dir .. '/results1.txt' }
      write_all(st.json, json_encode({ engine = 'whisper', device = cfg.device, status_path = st.status,
        results_path = st.results, tasks = tasks }))
      st.argv = { env_python('whisper'), '-u', backend_file('avt_worker.py'), st.json }
      start_job('transcribe', 'Transcribing ' .. #tasks .. ' item(s)', dir, { st },
        function(code, results)
          if code == 130 then say('Transcription cancelled.', COL.WARN) return end
          local lines, failed, first_err = {}, 0, nil
          for i, task in ipairs(tasks) do
            local r = results[i]
            local text = r and r.ok and clean_transcript(read_all(task.out)) or ''
            if text ~= '' then lines[#lines + 1] = text
            elseif not (r and r.ok) then
              failed = failed + 1
              first_err = first_err or (r and r.err) or ('exit code ' .. code .. ': ' .. last_lines(S.log, 1))
            end
          end
          if #lines == 0 then
            say('No speech found' .. (first_err and (': ' .. first_err) or '.'), COL.ERR)
            return
          end
          -- One line per item: with "One item per line" each becomes its own item again.
          set_cfg('text', table.concat(lines, '\n'))
          set_cfg('text_source', 'typed')
          say(string.format('Transcribed %d item(s)%s: edit the text, then Generate.', #lines,
            failed > 0 and (', ' .. failed .. ' failed: ' .. first_err) or ''), failed > 0 and COL.WARN or COL.OK)
        end, temp, { audio_dir })
    end)
  prep.job_dir = dir
end

------------------------------------------------------------------------------
-- Training (RVC, Applio): the selected items are the dataset.

-- Training state and helpers (one table: the main chunk is near Lua's 200-local limit).
-- A training is Applio's folder logs/<name>; this tool records its progress in
-- avt_training.json there. Each training lives on one machine (this Mac or the PC)
-- and is continued or started over there.
-- mode: what to do with an existing training of the name (nil until chosen).
local T = { mode = nil, list = {}, list_t = -1 }

-- This Mac's trainings: { name, where = 'mac', dir, epoch, epochs, finished, sr, index,
-- weights = { { file, path, epoch, best } } } (newest model first).
function T.scan_local()
  local out = {}
  local logs = applio_dir() .. '/logs'
  for _, d in ipairs(list_dirs(logs)) do
    local dir = logs .. '/' .. d
    -- A training set aside by "Start over" keeps its files' original name.
    local base = d:match('^(.-)_old_') or d
    local t = { name = d, where = 'mac', dir = dir, weights = {}, epoch = 0, epochs = 0, sr = 0 }
    local ckpt = false
    for _, f in ipairs(list_files(dir)) do
      local name, epoch, best = parse_weights_name(f)
      if name == base then
        t.weights[#t.weights + 1] = { file = f, path = dir .. '/' .. f, epoch = epoch, best = best }
      elseif f == base .. '.index' then
        t.index = dir .. '/' .. f
      elseif f:match('^G_%d+%.pth$') then
        ckpt, t.ckpt = true, true
      end
    end
    local info = read_all(dir .. '/avt_training.json')
    if #t.weights > 0 or ckpt or info then
      table.sort(t.weights, function(a, b) return a.epoch > b.epoch end)
      if info then
        t.epoch = tonumber(info:match('"epoch": (%d+)') or '') or 0
        t.epochs = tonumber(info:match('"epochs": (%d+)') or '') or 0
        t.sr = tonumber(info:match('"sample_rate": (%d+)') or '') or 0
        t.finished = info:find('"finished": true', 1, true) ~= nil
      elseif t.weights[1] then
        t.epoch = t.weights[1].epoch -- older trainings: the newest saved model tells
      end
      out[#out + 1] = t
    end
  end
  return out
end

-- Both machines' trainings, sorted by name (refreshed every 3 s).
function T.all()
  local now = reaper.time_precise()
  if now - T.list_t > 3 then
    T.list, T.list_t = installed('rvc') and T.scan_local() or {}, now
  end
  local out = {}
  for _, t in ipairs(T.list) do out[#out + 1] = t end
  if cfg.remote_enabled and remote.online then
    for _, t in ipairs(remote.trainings or {}) do out[#out + 1] = t end
  end
  table.sort(out, function(a, b)
    if a.name:lower() ~= b.name:lower() then return a.name:lower() < b.name:lower() end
    return a.where < b.where
  end)
  return out
end

-- Where each name's training is: mac entry, pc entry.
function T.find(name)
  local mac, pc
  for _, t in ipairs(T.all()) do
    if t.name == name then
      if t.where == 'mac' then mac = t else pc = t end
    end
  end
  return mac, pc
end

-- What pressing Train would do now: { model, existing, mode = new | continue | restart, far }.
function T.plan()
  local p = { model = safe_name(cfg.train_name, '') }
  local mac, pc = T.find(p.model)
  if T.target and T.target.name == p.model then p.existing = T.target
  elseif pc and (remote_for('train') or not mac) then p.existing = pc
  elseif mac then p.existing = mac end
  if p.existing then
    p.mode, p.far = T.mode, p.existing.where == 'pc'
  else
    p.mode, p.far = 'new', remote_for('train')
  end
  p.other = p.existing and ((p.existing == pc) and mac or pc) or nil
  return p
end

-- Audio Applio needs at the least: three batches of ~3 s slices.
function T.min_seconds() return 3 * cfg.train_batch * 3.5 end

function T.progress(t)
  if job_running() and job.kind == 'train' and job.model == t.name and (t.where == 'pc') == (job.far == true) then
    return 'running'
  end
  if t.finished then return string.format('finished, %d epochs', t.epoch) end
  if t.epochs > 0 then
    if t.epoch == 0 then return string.format('stopped before its first saved epoch (of %d)', t.epochs) end
    if T.resumable(t) and not T.paused(t) then return string.format('ended at epoch %d (of %d)', t.epoch, t.epochs) end
    return string.format('paused at epoch %d of %d', t.epoch, t.epochs)
  end
  if t.epoch > 0 then return string.format('saved up to epoch %d', t.epoch) end
  return 'an earlier training (progress unknown)'
end

function T.where_text(far)
  return far and ('the remote PC' .. ((remote.gpu or '') ~= '' and (' (' .. remote.gpu .. ')') or '')) or 'this Mac'
end

-- Pressing Continue with too few epochs would train nothing: offer 100 more.
function T.fit_epochs(p)
  if p.mode == 'continue' and p.existing and cfg.train_epochs <= p.existing.epoch then
    set_cfg('train_epochs', p.existing.epoch + 100)
  end
end

-- Adds a trained model to the library under `display`, with licence `license`.
local function import_trained(pth, index, display, license, source)
  local v, err = import_voice(pth, index, source)
  if not v then return nil, err end
  v.name, v.license = display, license
  save_voice(v)
  load_voices()
  return v
end

local function selection_seconds()
  local total = 0
  for _, it in ipairs(selected_items()) do total = total + reaper.GetMediaItemInfo_Value(it, 'D_LENGTH') end
  return total
end

-- A take made here as a placeholder ("[PH] ...") among the selected items.
local function selection_has_placeholder()
  for _, it in ipairs(selected_items()) do
    local take = reaper.GetActiveTake(it)
    if take and take_name(take):find('^%[PH%]') then return true end
  end
  return false
end

local function train_blocker(p)
  if busy() then return 'A job is running.' end
  if remote.checking() then return 'Checking the remote PC...' end
  if not backend_file('avt_worker.py') then return 'backend/avt_worker.py is missing next to the script.' end
  if p.model == '' then return 'Name the voice.' end
  if p.existing and not p.mode then return 'This name is taken: choose "Continue it" or "Start over", or a new name.' end
  if p.far and not remote_for('train') then
    return 'This training is on the remote PC, which is not available now.'
  end
  if not p.far and not installed('rvc') then
    return 'RVC is not installed' .. (cfg.remote_enabled and ', and the remote PC is not available.' or '.')
  end
  if p.mode == 'export' then return nil end
  if p.mode == 'continue' then
    if p.existing.epoch > 0 and cfg.train_epochs <= p.existing.epoch then
      return string.format('Set Epochs above %d to continue.', p.existing.epoch)
    end
    return nil
  end
  if reaper.CountSelectedMediaItems(0) == 0 then return 'Select the items to train on.' end
  local need = T.min_seconds()
  if selection_seconds() < need then
    return string.format('Too little audio: at least %d:%02d with batch size %d.', need // 60,
      math.floor(need % 60), cfg.train_batch)
  end
  return nil
end

-- The job step of a training: the worker here, or the client script that runs it on the PC.
-- ds: the dataset folder (nil when continuing).
function T.step(p, dir, ds, temp)
  local epochs = cfg.train_epochs
  local st = { json = dir .. '/job1.json', status = dir .. '/status1.txt', results = dir .. '/results1.txt' }
  if p.far then
    -- The client script sends the dataset to the PC and fetches the voice into
    -- the job folder; the token goes through a file, not the command line.
    local token_file = dir .. '/token'
    write_all(token_file, trim(cfg.remote_token))
    temp[#temp + 1] = token_file
    temp[#temp + 1] = dir .. '/' .. p.model .. '.pth'
    temp[#temp + 1] = dir .. '/' .. p.model .. '.index'
    local query = string.format('name=%s&sample_rate=%d&epochs=%d&save_every=%d&batch_size=%d&f0_method=%s&mode=%s',
      p.model, cfg.train_sr, epochs, math.min(cfg.train_save, epochs), cfg.train_batch, cfg.train_f0, p.mode)
    st.json = nil
    st.argv = { '/bin/sh', backend_file('avt_remote_train.sh'), ds or '-', st.status, st.results, dir, p.model,
      query, table.concat(remote.host and { remote.host } or remote_hosts(), ','),
      tostring(math.floor(cfg.remote_port)), token_file }
  else
    write_all(st.json, json_encode({ engine = 'train', device = cfg.device, status_path = st.status,
      results_path = st.results, applio_dir = applio_dir(), model_name = p.model, dataset_dir = ds or '',
      sample_rate = cfg.train_sr, epochs = epochs, save_every = math.min(cfg.train_save, epochs),
      batch_size = cfg.train_batch, f0_method = cfg.train_f0, pretrained = true, mode = p.mode,
      pause_path = dir .. '/pause' }))
    st.argv = { env_python('rvc'), '-u', backend_file('avt_worker.py'), st.json }
  end
  return st
end

-- from: a dataset folder ready to train on ({ ds, n }), e.g. a voice kit's
-- lines; else the selected items are prepared into one.
local function start_training(from)
  local p = T.plan()
  -- A saved checkpoint does not carry the licence selected for a different training.
  local saved = p.mode == 'continue' or p.mode == 'export'
  local display, license = trim(cfg.train_name), (from and from.license) or (saved and 'unknown') or cfg.train_license
  -- The library keeps an earlier version: the continued one is then told by its epoch.
  if p.mode == 'continue' then
    for _, v in ipairs(voices) do
      if v.name == display then display = display .. ' (epoch ' .. cfg.train_epochs .. ')' break end
    end
  end
  mkdir(jobs_dir())
  local dir = new_job_dir('train_' .. p.model)
  local verb = ({ new = 'Training', continue = 'Continuing', restart = 'Training anew',
    export = 'Making the model of' })[p.mode]
  local label = verb .. ' "' .. trim(cfg.train_name) .. '"' .. (p.mode == 'continue' and (' to epoch ' .. cfg.train_epochs) or '')
    .. (p.far and ' on the remote PC' or (cfg.remote_enabled and ' on this Mac' or ''))
  local function run(files_n, skipped, temp, temp_dirs, ds)
    temp[#temp + 1] = dir .. '/pause'
    start_job('train', label, dir, { T.step(p, dir, ds, temp) }, function(code, results)
      T.list_t, remote.sent = -1, -1000
      if code == 130 then
        say('Training stopped. Resume it from Jobs (from its last saved epoch).', COL.WARN)
        return
      end
      if code == 75 then
        local at = results[1] and results[1].err or (results[1] and results[1].path) or '?'
        say(string.format('Training "%s" paused at epoch %s of %d. Resume it from Jobs.',
          p.model, tostring(at), cfg.train_epochs), COL.WARN)
        return
      end
      local r_pth, r_idx = results[1], results[2]
      if not (r_pth and r_pth.ok) then
        say('Training failed: ' .. ((r_pth and r_pth.err) or ('exit code ' .. code .. ': ' .. last_lines(S.log, 1))),
          COL.ERR)
        return
      end
      local source = (p.far and 'Trained on the remote PC' or 'Trained here')
        .. (files_n and (' from ' .. files_n .. (from and ' voice kit lines' or ' items'))
          or (p.mode == 'export' and (', model of its last checkpoint (epoch ' .. (p.existing.epoch or '?') .. ')')
          or (', continued to epoch ' .. cfg.train_epochs)))
        .. ', ' .. os.date('%Y-%m-%d')
      local v, err = import_trained(r_pth.path, r_idx and r_idx.ok and r_idx.path or nil, display, license, source)
      if not v then say('Trained, but the import failed: ' .. tostring(err), COL.ERR) return end
      set_cfg('rvc_voice', v.id)
      say('"' .. display .. '" trained and added to the library' .. (skipped or '') .. '.', COL.OK)
    end, temp, temp_dirs)
  end
  if p.mode == 'continue' or p.mode == 'export' then
    run(nil, nil, {}, {}, nil)
    if job then job.pause_file, job.model, job.far = dir .. '/pause', p.model, p.far end
    return
  end
  if from then
    run(from.n, '', {}, {}, from.ds)
    if job then job.pause_file, job.model, job.far = dir .. '/pause', p.model, p.far end
    return
  end
  local items = selected_items()
  local ds = dir .. '/dataset'
  start_prep('Preparing the dataset (' .. #items .. ' items)', ds, items, cfg.train_sr, nil, function(pr)
    local temp = {}
    for _, f in ipairs(pr.files) do temp[#temp + 1] = f.path end
    local skipped = #pr.skipped > 0 and (' (' .. #pr.skipped .. ' item(s) skipped: ' .. pr.skipped[1] .. ')') or ''
    run(#pr.files, skipped, temp, { ds }, ds)
    if job then job.pause_file, job.model, job.far = dir .. '/pause', p.model, p.far end
  end)
  prep.job_dir = dir
end

-- A training stopped before its epochs, that Resume continues.
function T.resumable(tr)
  return not tr.finished and tr.epochs > tr.epoch and tr.epoch > 0
end

-- End here (Jobs) closes a paused training where it is: it leaves Jobs, its files
-- stay (Train > Trainings: Import, or ... > Continue training). Paused again at
-- another epoch, it is back.
function T.hide_key(tr) return tr.where .. ':' .. tr.name .. ':' .. tr.epoch end

function T.paused(tr)
  return T.resumable(tr) and not ('\n' .. cfg.train_hidden .. '\n'):find('\n' .. T.hide_key(tr) .. '\n', 1, true)
end

function T.hide(tr)
  local keep = {}
  for line in cfg.train_hidden:gmatch('[^\n]+') do
    if #keep < 50 and line ~= T.hide_key(tr) then keep[#keep + 1] = line end
  end
  keep[#keep + 1] = T.hide_key(tr)
  set_cfg('train_hidden', table.concat(keep, '\n'))
end

function T.resume_button(tr)
  local p_r = { model = tr.name, existing = tr, mode = 'continue', far = tr.where == 'pc' }
  local saved_epochs = cfg.train_epochs
  cfg.train_epochs = tr.epochs
  local why = train_blocker(p_r)
  cfg.train_epochs = saved_epochs
  ImGui.BeginDisabled(ctx, why ~= nil)
  if ui.accent_button('Resume', 70) then
    set_cfg('train_epochs', tr.epochs)
    T.run_on(tr, 'continue')
  end
  ImGui.EndDisabled(ctx)
  tip(why or string.format('Continues to epoch %d from epoch %d, on %s.', tr.epochs, tr.epoch,
    tr.where == 'pc' and 'the remote PC' or 'this Mac'))
end

------------------------------------------------------------------------------
-- Every new kit task conditions on the one rendered take. Preview and full
-- dataset are disjoint stages of the same saved recipe, not two generations.
T.KIT_SCRIPT = 'voice_kit_EN.txt'

-- The script: styles { id, instruct, sample } in order, lines { style, text, vocal }.
function T.kit_script()
  local path = text_file(T.KIT_SCRIPT)
  local src = path and read_all(path)
  if not src then return nil, 'texts/' .. T.KIT_SCRIPT .. ' is missing next to the script.' end
  local styles, by_id, lines = {}, {}, {}
  for line in src:gmatch('[^\r\n]+') do
    local id, instruct, sample = line:match('^style%s+([%w_]+)%s*|%s*(.-)%s*|%s*(.-)%s*$')
    if id then
      by_id[id] = { id = id, instruct = instruct, sample = sample }
      styles[#styles + 1] = by_id[id]
    else
      local sid, star, text = line:match('^%[([%w_]+)%](%*?)%s*(.-)%s*$')
      if sid and by_id[sid] and text ~= '' then
        lines[#lines + 1] = { style = sid, text = text, vocal = star == '*' }
      end
    end
  end
  if #styles == 0 or #lines == 0 then return nil, 'texts/' .. T.KIT_SCRIPT .. ' has no styles or lines.' end
  return { styles = styles, lines = lines }
end

-- The anchor from the selected item: { item, text, design } or nil, why.
function T.kit_source()
  local item = reaper.GetSelectedMediaItem(0, 0)
  if not item then return nil, 'Select a line generated with Qwen3-TTS: its voice becomes the RVC voice.' end
  local take = reaper.GetActiveTake(item)
  if not take then return nil, 'The selected item has no take.' end
  local text, design = take_ext(take, EXT_TEXT), take_ext(take, EXT_DESIGN)
  if text == '' then
    return nil, 'The selected item was not generated here (its line is not known): select a generated take.'
  end
  return { item = item, text = text, design = design, name = take_name(take) }
end

-- A free voice name: not a training here or on the PC, not a kit in Jobs.
function T.kit_free_name(base)
  base = safe_name(base, 'voice')
  local function taken(n)
    local mac, pc = T.find(n)
    if mac or pc then return true end
    for _, rec in ipairs(RJ.list) do if rec.kind == 'kit' and rec.name == n then return true end end
    return job_running() and job.rec and job.rec.kind == 'kit' and job.rec.name == n
  end
  if not taken(base) then return base end
  local root, n = base:gsub('_%d+$', ''), 2
  while taken(string.format('%s_%02d', root, n)) do n = n + 1 end
  return string.format('%s_%02d', root, n)
end

function T.kit_blocker()
  if busy() then return 'A job is running.' end
  if remote.checking() then return 'Checking the remote PC...' end
  if trim(cfg.train_name) == '' then return 'Name the voice.' end
  local where = RJ.where({ kind = 'kit', engine = 'voxcpm2', guided = cfg.kit_guides })
  if where then return where end
  local _, why = T.kit_source()
  return why
end

function T.guide_dir() return data_dir() .. '/performance_guides' end

-- Up to five real dataset takes per style, including two distinct reactions
-- where available. Imported performances replace (never duplicate) scripted reactions.
function T.kit_plan(rec, sc, guides)
  local groups, styles = {}, {}
  local function line(id, label, stage, task)
    local i = #rec.units + 1
    task.out, task.anchor = string.format('%s/line_%03d_%s.wav', rec.out_dir, i, id), rec.anchor
    rec.units[i], rec.tasks[i] = { out = task.out, stage = stage }, task
    if stage == 'preview' then
      if not styles[id] then
        styles[id] = { id = id, preview = {} }
        rec.styles[#rec.styles + 1] = styles[id]
      end
      local p = styles[id].preview
      p[#p + 1] = { unit = i, label = label }
    end
  end
  -- A mixed job runs conversions before loading VoxCPM2, also after a resume.
  for n, g in ipairs(guides) do
    line('guides', g.name, n <= 5 and 'preview' or 'full', { mode = 'kit_guide', ['in'] = g.path })
  end
  for _, st in ipairs(sc.styles) do groups[st.id] = { spoken = {}, vocals = {} } end
  for _, ln in ipairs(sc.lines) do
    local g = groups[ln.style]
    local pool = ln.vocal and g.vocals or g.spoken
    pool[#pool + 1] = ln
  end
  for _, st in ipairs(sc.styles) do
    local g = groups[st.id]
    local nv = rec.guided and 0 or math.min(#g.vocals, math.max(2, 5 - #g.spoken))
    for k, pool in ipairs({ g.spoken, g.vocals }) do
      if k == 1 or not rec.guided then
        for n, ln in ipairs(pool) do
          line(st.id, ln.text, n <= (k == 1 and 5 - nv or nv) and 'preview' or 'full',
            { mode = 'kit_vox', text = ln.text, instruct = st.instruct, vocal = ln.vocal, max_s = 30 })
        end
      end
    end
  end
end

-- Snapshot the anchor and guide audio once, so editing the project or the guide folder cannot change a resumed kit.
function T.kit_start()
  local src = T.kit_source()
  if not src then say('Select a generated take first.', COL.ERR) return end
  local sc, err = T.kit_script()
  if not sc then say(err, COL.ERR) return end
  local guides = {}
  if cfg.kit_guides then
    local files = list_files(T.guide_dir())
    table.sort(files)
    for _, f in ipairs(files) do
      if f:sub(1, 1) ~= '.' and f:lower():match('%.wav$') then guides[#guides + 1] = { name = f } end
    end
    if #guides == 0 then say('Add at least one authorized WAV in the guide folder, or turn off Seed-VC.', COL.ERR) return end
  end
  local name = T.kit_free_name(trim(cfg.train_name))
  mkdir(data_dir() .. '/datasets')
  local out_dir = data_dir() .. '/datasets/' .. name .. '_' .. os.date('%Y%m%d-%H%M%S')
  local base, suffix = out_dir, 0
  while reaper.file_exists(out_dir .. '/anchor.wav') do suffix = suffix + 1; out_dir = base .. '_' .. suffix end
  mkdir(out_dir)
  local anchor = out_dir .. '/anchor.wav'
  local ok, rerr = render_item(src.item, anchor, 24000, REF_MAX_S)
  if not ok then say('Voice kit: ' .. tostring(rerr), COL.ERR) return end
  mkdir(jobs_dir())
  for i, g in ipairs(guides) do
    g.path = string.format('%s/guide_%03d.wav', out_dir, i)
    local copied, why = copy_file(T.guide_dir() .. '/' .. g.name, g.path)
    if not copied then say('Voice kit: ' .. (why or 'copying guide WAV failed'), COL.ERR) return end
  end
  local rec = { kind = 'kit', dir = new_job_dir('kit_' .. name), engine = 'voxcpm2', guided = cfg.kit_guides, out_dir = out_dir,
    units = {}, tasks = {}, proj_path = '', proj_name = '', name = name, stage = 'preview',
    title = 'Voice kit "' .. name .. '"', anchor = anchor, anchor_text = src.text, design = src.design,
    styles = {}, created = os.date('%Y-%m-%d %H:%M') }
  T.kit_plan(rec, sc, guides)
  if not write_all(out_dir .. '/kit-engine.txt', 'VoxCPM2' .. (rec.guided and ' + Seed-VC' or '') .. '\nRVC checkpoint rights not cleared for commercial use.\n') then
    say('Voice kit: could not save the dataset provenance.', COL.ERR) return
  end
  set_cfg('train_name', name)
  if not RJ.run(rec) then RJ.discard(rec) end
end

-- Redo one style of a preview (its candidates, reference and first line).
function T.kit_redo(rec, style)
  if busy() then return end
  for i, u in ipairs(rec.units) do
    local t = rec.tasks[i]
    if t.style == style.id and (u.stage == 'preview') then
      os.remove(u.out)
      u.done, u.dropped = nil, nil
    end
  end
  RJ.save(rec)
  RJ.run(rec)
end

-- Approved: the whole dataset, then the training.
function T.kit_go(rec)
  if rec.engine == 'voxcpm2' and #RJ.todo(rec) > 0 then say('Some preview files are missing. Resume to retry.', COL.ERR) return end
  rec.stage = 'full'
  RJ.save(rec)
  RJ.run(rec)
end

-- The dataset's lines into a train folder, and the training from it.
-- auto: started by itself when the dataset is done. Then, with the remote PC on in
-- the settings, it trains only there: if the PC cannot take it now (busy, off), the
-- kit waits in Jobs, and Resume trains it wherever it can then (the user's call).
function T.kit_train(rec, auto)
  local ds = rec.out_dir .. '/train'
  mkdir(ds)
  local n = 0
  if rec.engine == 'voxcpm2' then
    for _, u in ipairs(rec.units) do
      local dst = ds .. '/' .. basename(u.out)
      if not reaper.file_exists(dst) then
        local ok, err = os.rename(u.out, dst)
        if not ok then say('Dataset incomplete; training not started: ' .. tostring(err), COL.ERR) return false end
      end
    end
  else
    for _, f in ipairs(list_files(rec.out_dir)) do
      if f:match('^line_.*%.wav$') and not f:match('%.part%.wav$') then
        os.rename(rec.out_dir .. '/' .. f, ds .. '/' .. f)
      end
    end
  end
  for _, f in ipairs(list_files(ds)) do if f:match('%.wav$') then n = n + 1 end end
  if n < 20 then
    say('Voice kit "' .. rec.name .. '": only ' .. n .. ' usable lines, too few to train.', COL.ERR)
    return false
  end
  if not remote_for('train') and not installed('rvc') then
    say('Voice kit "' .. rec.name .. '": dataset ready (' .. n .. ' lines); the training needs RVC installed '
      .. 'or the remote PC: resume it from Jobs then.', COL.WARN)
    return false
  end
  if auto and cfg.remote_enabled and not remote_for('train') then
    say('Voice kit "' .. rec.name .. '": dataset ready (' .. n .. ' lines), training not started: the remote PC '
      .. (remote.online and 'is busy' or 'does not answer') .. '. Resume it from Jobs to train it (on this Mac if '
      .. 'the PC still cannot).', COL.WARN)
    return false
  end
  set_cfg('train_name', T.kit_free_name(rec.name))
  T.mode = nil
  start_training({ ds = ds, n = n, license = rec.engine == 'voxcpm2' and 'unknown' or nil })
  return true
end

function RJ.kit_finish(rec, code, results)
  -- Legacy kits allow rejected lines. A new kit retries missing files rather than training on a partial batch.
  if rec.engine == 'voxcpm2' then rec.note = nil end
  for k, r in ipairs(results or {}) do
    local i = rec._todo and rec._todo[k]
    if i and r and not r.ok and not r.todo and not r.paused and r.err then
      if rec.engine == 'voxcpm2' then rec.note = rec.note or r.err else rec.units[i].dropped = r.err end
    end
  end
  RJ.collect(rec)
  local left = #RJ.todo(rec)
  local dropped = 0
  for _, u in ipairs(rec.units) do if u.dropped then dropped = dropped + 1 end end
  RJ.unlist(rec)
  if job and job.rec == rec then job.temp = {} end
  if code == 130 then
    os.remove(rec.dir .. '/resume.lua')
    say(rec.title .. ' cancelled. What it made is in ' .. rec.out_dir .. '.', COL.WARN)
    return
  end
  if left > 0 or (code ~= 0 and code ~= 75) then
    rec.state = code == 75 and 'paused' or 'stopped'
    rec.note = rec.note or ((code ~= 0 and code ~= 75) and ('exit code ' .. code .. ': ' .. last_lines(S.log, 1)) or nil)
    RJ.save(rec)
    RJ.list[#RJ.list + 1] = rec
    say(rec.title .. (code == 75 and ' paused' or ' stopped') .. ': resume it from Jobs.', COL.WARN)
    if code == 75 and rec._move then
      rec._move = nil
      S.after_job = function()
        local why, far = RJ.where(rec)
        if not why and far and not busy() then RJ.run(rec) end
      end
    end
    return
  end
  if rec.stage == 'preview' then
    rec.state = 'review'
    RJ.save(rec)
    RJ.list[#RJ.list + 1] = rec
    say(rec.title .. ': preview ready. Listen to the styles in Train, then Go.', COL.OK)
    return
  end
  -- The whole dataset is there: the training next (once this job has ended).
  rec.state = 'training'
  if rec.engine == 'voxcpm2' then rec.dataset_ready = true end
  RJ.save(rec)
  S.after_job = function()
    if T.kit_train(rec, not rec.train_waited) then
      os.remove(rec.dir .. '/resume.lua')
      say(rec.title .. ': dataset made (' .. dropped .. ' clips dropped by the checks); training started on '
        .. T.where_text(job and job.far) .. '.', COL.OK)
    else
      rec.state, rec.train_waited = 'stopped', true
      RJ.save(rec)
      RJ.list[#RJ.list + 1] = rec
    end
  end
end

-- Imports a training's saved model (w) into the library; from the PC it is
-- downloaded first (a background job).
function T.import(t, w)
  local display = t.name .. (w ~= t.weights[1] and ('_e' .. w.epoch) or '')
  local function add(pth, index)
    local v, err = import_trained(pth, index, display, 'unknown',
      'Training ' .. t.name .. ', epoch ' .. w.epoch .. (t.where == 'pc' and ' (remote PC)' or ''))
    if v then set_cfg('rvc_voice', v.id); say('"' .. display .. '" added to the voice library (Convert).', COL.OK)
    else say('Import failed: ' .. tostring(err), COL.ERR) end
  end
  if t.where == 'mac' then add(w.path, t.index) return end
  mkdir(jobs_dir())
  local dir = new_job_dir('fetch_' .. t.name)
  local token_file = dir .. '/token'
  write_all(token_file, trim(cfg.remote_token))
  local st = { status = dir .. '/status1.txt', results = dir .. '/results1.txt' }
  local base = t.name:match('^(.-)_old_') or t.name
  st.argv = { '/bin/sh', backend_file('avt_remote_fetch.sh'), st.status, st.results, dir, t.name, w.file,
    t.index and (base .. '.index') or '-', remote.host or remote_hosts()[1], tostring(math.floor(cfg.remote_port)),
    token_file }
  start_job('fetch', 'Downloading "' .. display .. '" from the remote PC', dir, { st }, function(code, results)
    local r_pth, r_idx = results[1], results[2]
    if not (r_pth and r_pth.ok) then
      say('Download failed: ' .. ((r_pth and r_pth.err) or ('exit code ' .. code)), COL.ERR)
      return
    end
    add(r_pth.path, r_idx and r_idx.ok and r_idx.path or nil)
  end, { token_file, dir .. '/' .. w.file, dir .. '/' .. base .. '.index' }, {})
end

-- Asks each remote address for /status (blocking, a few seconds at most: on a click).
local function test_remote()
  local ok, why = remote_ready()
  if not ok then S.remote_test = { ok = false, text = why } return end
  local tried = {}
  for _, h in ipairs(remote_hosts()) do
    local url = string.format('http://%s:%d/status', h, math.floor(cfg.remote_port))
    local out = reaper.ExecProcess('/usr/bin/curl -sS -m 4 -H ' .. dq('X-AVT-Token: ' .. trim(cfg.remote_token))
      .. ' ' .. dq(url), 6000) or ''
    local body = out:gsub('^[^\n]*\n', '', 1)
    if body:find('"ok": true', 1, true) then
      local gpu = body:match('"gpu": "([^"]*)"') or ''
      local busy_id = body:match('"busy": "([^"]+)"')
      S.remote_test = { ok = true, text = h .. ' answers' .. (gpu ~= '' and (', ' .. gpu) or '')
        .. (busy_id and ' (training)' or '') }
      return
    end
    tried[#tried + 1] = h .. (body:find('bad token', 1, true) and ': wrong token' or ': no answer')
  end
  S.remote_test = { ok = false, text = table.concat(tried, '; ') }
end

------------------------------------------------------------------------------
-- UI pieces

local function combo(label, current_label, items, on_pick, width)
  if width then ImGui.SetNextItemWidth(ctx, width) end
  if ImGui.BeginCombo(ctx, label, current_label) then
    for i, it in ipairs(items) do
      ImGui.PushID(ctx, i)
      if it.header then
        ImGui.SeparatorText(ctx, it.header)
      elseif ImGui.Selectable(ctx, it.label, it.selected) then
        on_pick(it.value)
      end
      ImGui.PopID(ctx)
    end
    ImGui.EndCombo(ctx)
  end
end

local function simple_combo(label, key, values, width)
  local items = {}
  for _, v in ipairs(values) do
    local value, text = v, v
    if type(v) == 'table' then value, text = v[1], v[2] end
    items[#items + 1] = { label = text, value = value, selected = cfg[key] == value }
  end
  local current = cfg[key]
  for _, it in ipairs(items) do if it.value == cfg[key] then current = it.label end end
  combo(label, tostring(current), items, function(v) set_cfg(key, v) end, width)
end

local function slider_double(label, key, lo, hi, fmt)
  ImGui.SetNextItemWidth(ctx, 220)
  local changed, v = ImGui.SliderDouble(ctx, label, cfg[key], lo, hi, fmt)
  if changed then cfg[key] = v end
  if ImGui.IsItemDeactivatedAfterEdit(ctx) then save_cfg(key) end
end

local function slider_int(label, key, lo, hi)
  ImGui.SetNextItemWidth(ctx, 220)
  local changed, v = ImGui.SliderInt(ctx, label, cfg[key], lo, hi)
  if changed then cfg[key] = v end
  if ImGui.IsItemDeactivatedAfterEdit(ctx) then save_cfg(key) end
end

local function checkbox(label, key)
  local changed, v = ImGui.Checkbox(ctx, label, cfg[key])
  if changed then set_cfg(key, v) end
  return changed
end

local function license_badge(commercial, text)
  ImGui.TextColored(ctx, commercial and COL.OK or COL.WARN, text or (commercial and 'Commercial use OK' or 'Placeholder only'))
end

local function voice_items(selected_id)
  local items = {}
  for _, v in ipairs(voices) do
    local tag = v.license == 'commercial' and '' or '  [PH]'
    items[#items + 1] = { label = v.name .. tag, value = v.id, selected = v.id == selected_id }
  end
  return items
end

local function rvc_voice_combo()
  local v = voice_by_id(cfg.rvc_voice)
  combo('Voice##rvc', v and v.name or (#voices == 0 and 'No voice: import one in Convert' or 'Choose...'),
    voice_items(cfg.rvc_voice), function(id) set_cfg('rvc_voice', id) end, 260)
  if v then
    ImGui.SameLine(ctx)
    license_badge(v.license == 'commercial', v.license == 'commercial' and 'Commercial use OK' or 'Placeholder')
    if v.index == '' then
      ImGui.SameLine(ctx)
      ImGui.TextDisabled(ctx, '(no .index)')
      tip('Without its .index the voice still converts, a little less like the original.')
    end
  end
end

local function rvc_settings()
  slider_int('Pitch (semitones)', 'rvc_pitch', -24, 24)
  tip('Transpose before conversion: +12 male to female, -12 female to male.')
  simple_combo('Pitch detection', 'rvc_f0', LIST.RVC_F0, 220)
  tip('rmvpe: the usual choice. crepe: smoother, slower. fcpe: fast.')
  slider_double('Index rate', 'rvc_index_rate', 0, 1, '%.2f')
  tip('How much of the voice\'s .index (its accent and timbre details) to use.')
  slider_double('Protect consonants', 'rvc_protect', 0, 0.5, '%.2f')
  tip('Keeps breaths and consonants from the input; 0.5 = off.')
  slider_double('Volume envelope', 'rvc_rms', 0, 1, '%.2f')
  tip('1 = the converted voice\'s own loudness; lower follows the input\'s envelope.')
end

local function reference_picker()
  local r = ref_by_name(cfg.ref)
  local items = {}
  for _, x in ipairs(refs) do items[#items + 1] = { label = x.name, value = x.name, selected = x.name == cfg.ref } end
  combo('Reference', r and r.name or (#refs == 0 and 'None: capture one' or 'Choose...'), items,
    function(name) set_cfg('ref', name) end, 260)
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, 'Capture selected item') then capture_reference() end
  tip('Saves the selected item (up to 30 s, best 5-15 s of clean speech) as a reference clip.')
  if r then
    local changed, text = ImGui.InputTextWithHint(ctx, 'Transcript##ref', 'What the reference says (optional)', r.text)
    if changed then r.text = text end
    if ImGui.IsItemDeactivatedAfterEdit(ctx) then write_all(refs_dir() .. '/' .. r.name .. '.txt', r.text) end
    tip('Qwen3-TTS clones more faithfully with the transcript; without it only the timbre is used.')
  end
end

------------------------------------------------------------------------------
-- Panels

local function draw_engine_combo()
  local items = {}
  for _, group in ipairs({ { true, 'Commercial use OK' }, { false, 'Placeholder only' } }) do
    local header = false
    for _, e in ipairs(ENGINES) do
      if e.commercial == group[1] then
        if not header then items[#items + 1] = { header = group[2] }; header = true end
        items[#items + 1] = { label = e.name .. (installed(e.id) and '' or '  (not installed)'),
          value = e.id, selected = cfg.engine == e.id }
      end
    end
  end
  local e = ENGINE_BY_ID[cfg.engine] or ENGINES[1]
  combo('Engine', e.name, items, function(id) set_cfg('engine', id) end, 260)
  ImGui.SameLine(ctx)
  license_badge(e.commercial, e.license)
  ImGui.TextDisabled(ctx, e.about)
end

local function draw_kokoro()
  local items = {}
  for _, lang in ipairs(LIST.KOKORO_LANGS) do
    items[#items + 1] = { header = lang.name }
    for _, v in ipairs(lang.voices) do
      items[#items + 1] = { label = v, value = v, selected = cfg.kokoro_voice == v }
    end
  end
  combo('Voice', cfg.kokoro_voice, items, function(v) set_cfg('kokoro_voice', v) end, 260)
  tip('The first letter sets the language: i = Italian, a/b = English, e = Spanish, f = French, p = Portuguese, h = Hindi. '
    .. 'Second letter: f = female, m = male.')
  slider_double('Speed', 'kokoro_speed', 0.5, 2.0, '%.2f')
end

local function draw_qwen()
  simple_combo('Mode', 'qwen_mode', LIST.QWEN_MODES, 260)
  if cfg.qwen_mode ~= 'design' then
    simple_combo('Model', 'qwen_size', { { '1.7B', '1.7B (better)' }, { '0.6B', '0.6B (faster)' } }, 260)
  end
  simple_combo('Language', 'qwen_lang', LIST.QWEN_LANGS, 260)
  if cfg.qwen_mode == 'preset' then
    simple_combo('Speaker', 'qwen_speaker', LIST.QWEN_SPEAKERS, 260)
  elseif cfg.qwen_mode == 'clone' then
    reference_picker()
  end
  if cfg.qwen_mode ~= 'clone' then
    local hint = cfg.qwen_mode == 'design'
      and 'Describe the voice: e.g. "old man, deep gravelly voice, tired, speaks slowly"'
      or 'Style (optional): e.g. "whispering, scared"'
    local changed, text = ImGui.InputTextWithHint(ctx, cfg.qwen_mode == 'design' and 'Description##instr' or 'Style##instr',
      hint, cfg.qwen_instruct)
    if changed then cfg.qwen_instruct = text end
    if ImGui.IsItemDeactivatedAfterEdit(ctx) then save_cfg('qwen_instruct') end
  end
  if cfg.qwen_mode == 'design' then
    ImGui.BeginDisabled(ctx, busy() or reaper.CountSelectedMediaItems(0) == 0)
    if ImGui.Button(ctx, 'Use selected item as voice') then use_as_voice() end
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, 'Use as OpenVoice character') then
      if use_as_ov_voice() then set_cfg('convert_engine', 'openvoice'); set_cfg('panel', 'convert') end
    end
    tip('Save one selected take as a new OpenVoice voice, then select your own acting in Convert. No RVC training.')
    -- The "Train an RVC voice on it..." button is hidden (refactor 2026-12-06): Train is not in the UI anymore.
    ImGui.EndDisabled(ctx)
    tip('Found the voice? Select the generated item and press this: it becomes a reference clip '
      .. '(its line as transcript) and the mode switches to Clone, so every next line keeps this timbre. '
      .. 'A line of 5-15 s works best.')
  end
end

-- The panels (Generate, Voices, Convert, Classic; Settings behind the gear). Train and
-- Jobs are hidden (refactor 2026-12-06): their code stays, their entries in
-- LIST.PANELS and the OLD_PANELS migration are gone. Each panel reads top to
-- bottom as numbered steps and ends with one action button, with the reason
-- next to it when it cannot run yet.
local P = {}

-- An engine this panel needs that is missing here: said where it is needed, with
-- its Install button. Nothing when the remote PC does that work now (kind: the
-- kind remote_for takes) or when it is installed.
function P.need(e, kind)
  if installed(e.id) or (kind and remote_for(kind)) then return end
  ImGui.TextColored(ctx, COL.WARN, e.name .. ' is not installed on this Mac'
    .. ((kind and cfg.remote_enabled) and ' (and the remote PC cannot take it now)' or '') .. '.')
  ImGui.SameLine(ctx)
  local installing = job_running() and job.kind == 'install'
  ImGui.BeginDisabled(ctx, busy())
  if ImGui.SmallButton(ctx, (installing and 'Installing...' or 'Install') .. '##need_' .. e.id) then install_engine(e) end
  ImGui.EndDisabled(ctx)
  tip(e.about .. '\nDisk: ' .. e.size .. '. The progress shows in the bar below.')
end

-- The run row: the button, or why it cannot run yet.
function P.run_button(caption, width, blocker, fn)
  ImGui.BeginDisabled(ctx, blocker ~= nil)
  if ui.accent_button(caption, width) then fn() end
  ImGui.EndDisabled(ctx)
  if blocker then ImGui.SameLine(ctx); ImGui.TextColored(ctx, COL.WARN, blocker) end
end

------------------------------------------------------------------------------
-- Generate

function P.generate()
  ImGui.SeparatorText(ctx, '1. Voice')
  draw_engine_combo()
  local e = ENGINE_BY_ID[cfg.engine] or ENGINES[1]
  P.need(e, e.id == 'qwen3' and 'qwen3' or nil)
  ImGui.Spacing(ctx)
  if e.id == 'kokoro' then draw_kokoro() else draw_qwen() end

  ImGui.SeparatorText(ctx, '2. Text')
  simple_combo('Lines from', 'text_source', { { 'typed', 'Typed text' }, { 'notes', 'Selected items: notes' },
    { 'takename', 'Selected items: take names' } }, 260)
  if cfg.text_source == 'typed' then
    local tb = transcribe_blocker()
    ImGui.BeginDisabled(ctx, tb ~= nil)
    if ImGui.Button(ctx, 'Extract from selected items') then start_transcription() end
    ImGui.EndDisabled(ctx)
    tip(tb or ('Whisper transcribes each selected item (any language) into the text below, one line per item. '
      .. 'Model and language: Settings (gear).'))
    if not installed('whisper') then
      ImGui.SameLine(ctx)
      ImGui.BeginDisabled(ctx, busy())
      if ImGui.SmallButton(ctx, 'Install Whisper') then install_engine(WHISPER) end
      ImGui.EndDisabled(ctx)
      tip('Needed by "Extract from selected items". ' .. WHISPER.size .. ' on disk.')
    end
    local changed, text = ImGui.InputTextMultiline(ctx, '##text', cfg.text, -1, 110)
    if changed then cfg.text = text end
    if ImGui.IsItemDeactivatedAfterEdit(ctx) then save_cfg('text') end
    if reaper.CountSelectedMediaItems(0) == 0 then
      checkbox('One item per line', 'split_lines')
      tip('With no item selected: each non-empty line becomes its own item, one after the other.')
    end
  end

  ImGui.SeparatorText(ctx, '3. Result')
  local n_sel = reaper.CountSelectedMediaItems(0)
  ImGui.TextDisabled(ctx, n_sel > 0
    and string.format('A new take on each of the %d selected item(s).', n_sel)
    or 'New item(s) at the edit cursor, on the selected track (or a new "AVT" track).')
  if n_sel > 0 then checkbox('Lengthen the item when the new take is longer', 'fit_item') end
  -- The "Then convert it with an RVC voice" option is hidden (refactor 2026-12-06):
  -- rvc_after is forced false at startup, so the generation branches stay inert.

  ImGui.Spacing(ctx)
  local ok, why = generation_clearance(e)
  license_badge(ok, ok and 'Output: commercial use OK' or ('Output: PLACEHOLDER (' .. why .. ')'))
  P.run_button('Generate', 200, generation_blocker(e), start_generation)
end

------------------------------------------------------------------------------
-- Convert, with the voice library

-- Imports dropped or picked files: .pth (with an .index beside it), .zip, or an
-- .index for the selected voice. The imported voice becomes the selected one.
local function import_paths(paths)
  local made, errs, pths, idxs = 0, {}, {}, {}
  local last
  for _, p in ipairs(paths) do
    local ext = extension(p)
    if ext == 'pth' then pths[#pths + 1] = p
    elseif ext == 'index' then idxs[#idxs + 1] = p
    elseif ext == 'zip' then
      local m, e = import_zip(p)
      made = made + #m
      for _, x in ipairs(e) do errs[#errs + 1] = x end
      if m[1] then last = m[1].id end
    else errs[#errs + 1] = basename(p) .. ': not a .pth, .index or .zip' end
  end
  for _, p in ipairs(pths) do
    local idx = match_index(p, #idxs > 0 and idxs or same_folder_indexes(p))
    local v, err = import_voice(p, idx, p)
    if v then made = made + 1; last = v.id else errs[#errs + 1] = err end
  end
  if #pths == 0 and #idxs > 0 then
    local v = voice_by_id(cfg.rvc_voice)
    if not v then errs[#errs + 1] = 'select the voice the .index belongs to'
    else
      local ok, err = set_voice_index(v, idxs[1])
      if not ok then errs[#errs + 1] = err or 'cannot copy the .index' end
    end
  end
  load_voices()
  if last then set_cfg('rvc_voice', last) end
  if #errs > 0 then say(table.concat(errs, '; '), COL.ERR)
  elseif made > 0 then say(made .. ' voice(s) imported. Set the licence of each (its details, in Convert).', COL.OK)
  else say('.index set.', COL.OK) end
end

local function pick_file(title, ext)
  local ok, path = reaper.GetUserFileNameForRead('', title, ext)
  if ok and path ~= '' then return path end
  return nil
end

function P.voice_details(v)
  if not ImGui.CollapsingHeader(ctx, 'Details of "' .. v.name .. '"###voice_details') then return end
  ImGui.SetNextItemWidth(ctx, 260)
  local changed, name = ImGui.InputText(ctx, 'Name##voice', v.name)
  if changed then v.name = name end
  if ImGui.IsItemDeactivatedAfterEdit(ctx) then
    if trim(v.name) == '' then v.name = v.id end
    save_voice(v)
    load_voices()
  end
  local items, cur = {}, 'Unknown'
  for _, l in ipairs(LIST.LICENSES) do
    items[#items + 1] = { label = l[2], value = l[1], selected = v.license == l[1] }
    if l[1] == v.license then cur = l[2] end
  end
  combo('Licence##voice', cur, items, function(val) v.license = val; save_voice(v) end, 260)
  tip('Commercial only when the voice model was trained on recordings you have the rights to '
    .. '(e.g. your own voice, or an actor under contract) and its author allows it.')
  ImGui.SetNextItemWidth(ctx, 260)
  changed, name = ImGui.InputText(ctx, 'Source##voice', v.source)
  if changed then v.source = name end
  if ImGui.IsItemDeactivatedAfterEdit(ctx) then save_voice(v) end
  local text
  changed, text = ImGui.InputTextMultiline(ctx, 'Notes##voice', v.notes, 0, 50)
  if changed then v.notes = text end
  if ImGui.IsItemDeactivatedAfterEdit(ctx) then save_voice(v) end
  ImGui.TextDisabled(ctx, 'Model: ' .. v.pth .. (v.index ~= '' and ('   Index: ' .. v.index) or '   Index: none'))
  if ImGui.SmallButton(ctx, v.index == '' and 'Add .index...' or 'Replace .index...') then
    local p = pick_file('Index file of ' .. v.name, 'index')
    if p then import_paths({ p }) end
  end
  ImGui.SameLine(ctx)
  if ImGui.SmallButton(ctx, 'Show in Finder') then reveal(v.dir) end
  ImGui.SameLine(ctx)
  if ImGui.SmallButton(ctx, 'Delete...') then ImGui.OpenPopup(ctx, 'confirm_delete') end
  if ImGui.BeginPopup(ctx, 'confirm_delete') then
    ImGui.Text(ctx, 'Delete "' .. v.name .. '" and its model files from the library?')
    if ImGui.Button(ctx, 'Delete') then
      delete_voice(v)
      if cfg.rvc_voice == v.id then set_cfg('rvc_voice', '') end
      load_voices()
      ImGui.CloseCurrentPopup(ctx)
    end
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, 'Cancel') then ImGui.CloseCurrentPopup(ctx) end
    ImGui.EndPopup(ctx)
  end
end

function P.voice_library()
  if ImGui.SmallButton(ctx, 'Import .pth...') then
    local p = pick_file('RVC voice model', 'pth')
    if p then import_paths({ p }) end
  end
  tip('An .index file in the same folder is taken along.')
  ImGui.SameLine(ctx)
  if ImGui.SmallButton(ctx, 'Import .zip...') then
    local p = pick_file('Zip with an RVC voice (.pth + .index)', 'zip')
    if p then import_paths({ p }) end
  end
  ImGui.SameLine(ctx)
  if ImGui.SmallButton(ctx, 'Library folder') then mkdir(voices_dir()); reveal(voices_dir()) end
  ImGui.SameLine(ctx)
  if ImGui.SmallButton(ctx, 'Rescan') then load_voices() end

  -- Drop zone: .pth / .index / .zip from the Finder.
  local w = ImGui.GetContentRegionAvail(ctx)
  ImGui.PushStyleColor(ctx, ImGui.Col_Button, 0x2A2D2EFF)
  ImGui.Button(ctx, 'Drop .pth / .index / .zip files here to import them', w, 28)
  ImGui.PopStyleColor(ctx)
  if ImGui.BeginDragDropTarget(ctx) then
    local ok, count = ImGui.AcceptDragDropPayloadFiles(ctx)
    if ok then
      local paths = {}
      for i = 0, count - 1 do
        local got, path = ImGui.GetDragDropPayloadFile(ctx, i)
        if got then paths[#paths + 1] = path end
      end
      import_paths(paths)
    end
    ImGui.EndDragDropTarget(ctx)
  end

  if #voices == 0 then
    ImGui.TextColored(ctx, COL.WARN, 'No voice yet: import a .pth (RVC v2, from Applio or RVC WebUI), '
      .. 'or train one in Train.')
    return
  end
  local flags = ImGui.TableFlags_Borders | ImGui.TableFlags_RowBg | ImGui.TableFlags_ScrollY
  local h = math.min(#voices + 1, 8) * ImGui.GetFrameHeight(ctx) + 6
  if ImGui.BeginTable(ctx, 'voices', 3, flags, 0, h) then
    ImGui.TableSetupScrollFreeze(ctx, 0, 1)
    ImGui.TableSetupColumn(ctx, 'Voice (click to use it)', ImGui.TableColumnFlags_WidthStretch)
    ImGui.TableSetupColumn(ctx, 'Licence', ImGui.TableColumnFlags_WidthFixed, 150)
    ImGui.TableSetupColumn(ctx, 'Index', ImGui.TableColumnFlags_WidthFixed, 50)
    ImGui.TableHeadersRow(ctx)
    for i, v in ipairs(voices) do
      ImGui.PushID(ctx, i)
      ImGui.TableNextRow(ctx)
      ImGui.TableNextColumn(ctx)
      if ImGui.Selectable(ctx, v.name, cfg.rvc_voice == v.id, ImGui.SelectableFlags_SpanAllColumns) then
        set_cfg('rvc_voice', v.id)
      end
      ImGui.TableNextColumn(ctx)
      local lic = v.license == 'commercial' and 'Commercial' or v.license == 'placeholder' and 'Placeholder' or 'Unknown'
      ImGui.TextColored(ctx, v.license == 'commercial' and COL.OK or COL.WARN, lic)
      ImGui.TableNextColumn(ctx)
      ImGui.Text(ctx, v.index ~= '' and 'yes' or '-')
      ImGui.PopID(ctx)
    end
    ImGui.EndTable(ctx)
  end
  local v = voice_by_id(cfg.rvc_voice)
  if v then
    P.voice_details(v)
  else
    ImGui.TextColored(ctx, COL.WARN, 'Click a voice to use it.')
  end
end

function P.ov_reference(label, key, optional)
  local r, choices = ref_by_name(cfg[key]), {}
  if optional then choices[1] = { label = 'Use each performance itself', value = '', selected = cfg[key] == '' } end
  for _, ref in ipairs(refs) do
    choices[#choices + 1] = { label = ref.name .. (ref.placeholder and ' [PH]' or ''), value = ref.name, selected = ref == r }
  end
  local empty = cfg[key] ~= '' and 'Reference missing' or (optional and 'Use each performance itself' or 'Choose a saved voice...')
  combo(label, r and r.name or empty, choices, function(name) set_cfg(key, name) end, 280)
  ImGui.SameLine(ctx)
  ImGui.BeginDisabled(ctx, busy() or reaper.CountSelectedMediaItems(0) ~= 1)
  if ImGui.SmallButton(ctx, 'Save selected take##' .. key) then capture_conversion_ref(key) end
  ImGui.EndDisabled(ctx)
  if r then
    ImGui.SameLine(ctx)
    if ImGui.SmallButton(ctx, 'Listen##' .. key) then reaper.OpenMediaExplorer(r.wav, true) end
    if r.placeholder then ImGui.TextColored(ctx, COL.WARN, 'This reference comes from a [PH] take.') end
  end
end

function P.ov_voice_combo()
  local v = ov_voice_by_name(cfg.ov_voice)
  local items = {}
  for _, ov in ipairs(ov_voices) do
    items[#items + 1] = { label = ov.name .. (ov.placeholder and ' [PH]' or '') .. (#ov.wavs == 0 and ' (empty)' or ''),
      value = ov.name, selected = ov.name == cfg.ov_voice }
  end
  if #items == 0 then items[1] = { label = '(no voices yet)', value = '', selected = true } end
  local current = v and v.name or (cfg.ov_voice ~= '' and 'Voice missing' or 'Choose a voice...')
  combo('Character reference', current, items, function(name) set_cfg('ov_voice', name) end, 280)
  ImGui.SameLine(ctx)
  if ImGui.SmallButton(ctx, 'Manage voices') then set_cfg('panel', 'voices') end
  if v and #v.wavs > 0 then
    ImGui.SameLine(ctx)
    if ImGui.SmallButton(ctx, 'Listen##ov_voice') then reaper.OpenMediaExplorer(v.wavs[1], true) end
  end
  if v and v.placeholder then ImGui.TextColored(ctx, COL.WARN, 'This voice comes partly from [PH] takes.') end
end

function P.ov_voice_details(v)
  if not ImGui.CollapsingHeader(ctx, 'Manage "' .. v.name .. '"###ov_voice_manage') then return end
  ImGui.TextDisabled(ctx, 'Folder: ' .. v.dir)
  ImGui.BeginDisabled(ctx, busy() or reaper.CountSelectedMediaItems(0) == 0)
  if ImGui.Button(ctx, 'Add selected items', 160) then add_selected_to_ov_voice(v) end
  ImGui.EndDisabled(ctx)
  tip('Each selected item is rendered (up to ' .. REF_MAX_S .. ' s) and becomes one reference of the voice; '
    .. 'OpenVoice averages them into the character.')
  ImGui.SameLine(ctx)
  if ImGui.SmallButton(ctx, 'Use in Convert') then set_cfg('ov_voice', v.name) end
  if ImGui.IsItemHovered(ctx) then tip('Convert uses this voice as its character reference.') end
  ImGui.SameLine(ctx)
  if ImGui.SmallButton(ctx, 'Show in Finder') then reveal(v.dir) end
  if #v.wavs > 0 then
    ImGui.SameLine(ctx)
    if ImGui.SmallButton(ctx, 'Listen first') then reaper.OpenMediaExplorer(v.wavs[1], true) end
  end
  if #v.wavs == 0 then ImGui.TextColored(ctx, COL.WARN, 'No reference yet: Convert needs at least one.') end
  if v.placeholder then ImGui.TextColored(ctx, COL.WARN, 'Part of this voice comes from [PH] takes: its conversions stay [PH].') end
  ImGui.SameLine(ctx)
  if ImGui.SmallButton(ctx, 'Delete...') then ImGui.OpenPopup(ctx, 'confirm_delete_ov') end
  if ImGui.BeginPopup(ctx, 'confirm_delete_ov') then
    ImGui.Text(ctx, 'Delete "' .. v.name .. '" and its ' .. #v.wavs .. ' reference WAV(s) from the disk?')
    if ImGui.Button(ctx, 'Delete') then
      delete_ov_voice(v)
      if S.ov_sel == v.name then S.ov_sel = nil end
      ImGui.CloseCurrentPopup(ctx)
    end
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, 'Cancel') then ImGui.CloseCurrentPopup(ctx) end
    ImGui.EndPopup(ctx)
  end
  if #v.wavs > 0 then
    ImGui.SeparatorText(ctx, 'References')
    for i, w in ipairs(v.wavs) do
      ImGui.Text(ctx, string.format('%d. %s%s', i, basename(w), reaper.file_exists(w:sub(1, -5) .. '.ph') and ' [PH]' or ''))
      ImGui.SameLine(ctx)
      if ImGui.SmallButton(ctx, 'Listen##ov_ref_' .. i) then reaper.OpenMediaExplorer(w, true) end
      ImGui.SameLine(ctx)
      ImGui.BeginDisabled(ctx, busy())
      if ImGui.SmallButton(ctx, 'Remove##ov_ref_' .. i) then remove_ov_ref(v, w) end
      ImGui.EndDisabled(ctx)
      if ImGui.IsItemHovered(ctx) then tip('Removes this WAV (and its [PH] marker) from the disk.') end
    end
  end
end

function P.voices()
  ImGui.SeparatorText(ctx, '1. Create a voice')
  ImGui.SetNextItemWidth(ctx, 260)
  local changed, name = ImGui.InputText(ctx, 'Name##ov_new', S.ov_new)
  if changed then S.ov_new = name end
  if ImGui.IsItemDeactivatedAfterEdit(ctx) then S.ov_new = name end
  ImGui.SameLine(ctx)
  ImGui.BeginDisabled(ctx, busy())
  if ImGui.Button(ctx, 'Create', 90) then
    if trim(S.ov_new) == '' then
      say('Type a name for the voice.', COL.WARN)
    else
      local v, why = create_ov_voice(S.ov_new)
      if v then
        S.ov_new, S.ov_sel = '', v.name
        say('Voice "' .. v.name .. '" created. Select your items and add them below.', COL.OK)
      else
        say('Create voice: ' .. tostring(why), COL.ERR)
      end
    end
  end
  ImGui.EndDisabled(ctx)
  ImGui.SameLine(ctx)
  if ImGui.SmallButton(ctx, 'Voices folder') then mkdir(ov_voices_root()); reveal(ov_voices_root()) end

  ImGui.SeparatorText(ctx, '2. Your voices')
  if #ov_voices == 0 then
    ImGui.TextColored(ctx, COL.WARN, 'No voice yet: create one above, then add the selected items to it.')
    return
  end
  local flags = ImGui.TableFlags_Borders | ImGui.TableFlags_RowBg | ImGui.TableFlags_ScrollY
  local h = math.min(#ov_voices + 1, 8) * ImGui.GetFrameHeight(ctx) + 6
  if ImGui.BeginTable(ctx, 'ov_voices', 3, flags, 0, h) then
    ImGui.TableSetupScrollFreeze(ctx, 0, 1)
    ImGui.TableSetupColumn(ctx, 'Voice (click to manage it)', ImGui.TableColumnFlags_WidthStretch)
    ImGui.TableSetupColumn(ctx, 'References', ImGui.TableColumnFlags_WidthFixed, 90)
    ImGui.TableSetupColumn(ctx, 'Source', ImGui.TableColumnFlags_WidthFixed, 70)
    ImGui.TableHeadersRow(ctx)
    for i, v in ipairs(ov_voices) do
      ImGui.PushID(ctx, i)
      ImGui.TableNextRow(ctx)
      ImGui.TableNextColumn(ctx)
      if ImGui.Selectable(ctx, v.name, S.ov_sel == v.name, ImGui.SelectableFlags_SpanAllColumns) then S.ov_sel = v.name end
      ImGui.TableNextColumn(ctx)
      ImGui.Text(ctx, tostring(#v.wavs))
      ImGui.TableNextColumn(ctx)
      if v.placeholder then ImGui.TextColored(ctx, COL.WARN, '[PH]') end
      ImGui.PopID(ctx)
    end
    ImGui.EndTable(ctx)
  end
  local v = ov_voice_by_name(S.ov_sel)
  if v then
    P.ov_voice_details(v)
  else
    ImGui.TextColored(ctx, COL.WARN, 'Click a voice to manage it.')
  end
end

-- OpenVoice only (refactor 2026-12-06): the RVC branch and the engine combo are
-- hidden. The character reference is a saved voice (Voices panel). The actor
-- reference (ov_actor) is no longer used by Convert: a leftover saved value was
-- silently distorting the conversion (2026-12-06); the performance is its own
-- source reference, like the Classic tab.
function P.convert()
  -- The explanatory paragraphs are gone (refactor 2026-12-06): the panel keeps
  -- only the controls and the section titles.
  ImGui.SeparatorText(ctx, '1. Character: whose voice should be heard?')
  P.ov_voice_combo()
  ImGui.SeparatorText(ctx, '2. Select your performances and convert')
  P.need(ENGINE_BY_ID.openvoice, 'openvoice')
  ImGui.TextDisabled(ctx, string.format('%d performance item(s) selected; up to %d s each.', reaper.CountSelectedMediaItems(0), MAX_CONVERT_S))
  -- The commercial-rights checkbox is gone (refactor 2026-12-06): the [PH] marker
  -- now follows only the references' own provenance.
  slider_double('Variation (tau)', 'ov_tau', 0, 1, '%.2f')
  tip('How much variation the converter adds: 0.00 = most faithful and stable, 1.00 = more variation but more artifacts. Default 0.30.')
  P.run_button('Convert Selected Items', 200, convert_blocker(), start_conversion)
end

-- Classic Convert (A/B test, 2026-12-06): the old single-reference flow, one
-- pinned reference and the selected items, exactly as before the voice library.
function P.classic()
  ImGui.SeparatorText(ctx, '1. Reference: pin one spoken take')
  local r = ref_by_name(cfg.ov_target)
  ImGui.TextDisabled(ctx, r and ('Pinned: ' .. r.name) or 'Nothing pinned yet.')
  ImGui.BeginDisabled(ctx, busy() or reaper.CountSelectedMediaItems(0) ~= 1)
  if ImGui.Button(ctx, 'Pin selected take', 160) then capture_conversion_ref('ov_target') end
  ImGui.EndDisabled(ctx)
  tip('Renders the selected take (up to ' .. REF_MAX_S .. ' s) as the single reference, like the old Convert.')
  if r then
    ImGui.SameLine(ctx)
    if ImGui.SmallButton(ctx, 'Listen##classic_ref') then reaper.OpenMediaExplorer(r.wav, true) end
    if ImGui.IsItemHovered(ctx) then tip('Plays the pinned reference.') end
  end
  ImGui.SeparatorText(ctx, '2. Select your performances and convert')
  P.need(ENGINE_BY_ID.openvoice, 'openvoice')
  ImGui.TextDisabled(ctx, string.format('%d performance item(s) selected; up to %d s each.', reaper.CountSelectedMediaItems(0), MAX_CONVERT_S))
  slider_double('Variation (tau)', 'ov_tau', 0, 1, '%.2f')
  tip('How much variation the converter adds: 0.00 = most faithful and stable, 1.00 = more variation but more artifacts. Default 0.30.')
  P.run_button('Convert Selected Items', 200, classic_blocker(), start_classic_conversion)
end

------------------------------------------------------------------------------
-- Train

-- Training material: the bundled English text (about 25 minutes of varied
-- speech, one line per item) goes into Generate, ready to run.
local TRAINING_TEXT = 'training_EN.txt'

local function load_training_text()
  local path = text_file(TRAINING_TEXT)
  local text = path and read_all(path)
  if not text then say('texts/' .. TRAINING_TEXT .. ' is missing next to the script.', COL.ERR) return end
  set_cfg('text', (text:gsub('\r\n', '\n')))
  set_cfg('text_source', 'typed')
  set_cfg('split_lines', true)
  -- With items selected, the whole text would become one take on each of them.
  reaper.SelectAllMediaItems(0, false)
  reaper.UpdateArrange()
  set_cfg('panel', 'generate')
  local e = ENGINE_BY_ID[cfg.engine]
  local hint = (e and e.id == 'qwen3' and cfg.qwen_mode ~= 'clone')
    and ' Qwen3-TTS: switch to Clone with your kept voice, or the timbre will drift line by line.' or ''
  say(#text_lines(text) .. ' lines loaded (items deselected). Check engine, voice and language (English), '
    .. 'then Generate: the new items stay selected for Train.' .. hint, hint ~= '' and COL.WARN or COL.OK)
end

LIST.TRAIN_SOURCES = {
  { 'items', 'Selected items', 'Your recordings, or lines generated here: 10-30 minutes of varied, clean speech.' },
  { 'kit', 'A Qwen3-TTS voice (voice kit)', 'Select one line generated with Qwen3-TTS whose voice you like: a '
    .. 'whole acting dataset is made in that voice (speech, emotions, shouts, reactions), then the RVC voice is '
    .. 'trained on it.' },
  { 'dataset', 'A dataset made earlier', 'The clips of an earlier voice kit, to train again (e.g. with other '
    .. 'settings, or on the other machine).' },
}

function T.draw_settings()
  ImGui.SeparatorText(ctx, '3. Settings')
  simple_combo('Sample rate', 'train_sr', LIST.TRAIN_SR, 220)
  slider_int('Epochs', 'train_epochs', 20, 1000)
  tip('300 is a good start for 10-30 minutes of speech. More is not always better (overtraining).')
  slider_int('Save a model every', 'train_save', 10, 200)
  tip('Epochs between saved models, which are also the points a paused training resumes from. Earlier models '
    .. 'can be imported from the list below (... > Import an earlier model) to compare.')
  slider_int('Batch size', 'train_batch', 1, 32)
  tip('Lower it when the training runs out of memory.')
  simple_combo('Pitch detection', 'train_f0', LIST.RVC_F0, 220)
  local d = cfg.train_source == 'dataset' and T.chosen_dataset()
  if cfg.train_source == 'kit' or (d and reaper.file_exists(d.dir .. '/kit-engine.txt')) then
    ImGui.TextColored(ctx, COL.WARN, 'Test kit: RVC weights are not commercially cleared. New kit voices are imported as Unknown.')
  else
    simple_combo('Licence of the voice', 'train_license', LIST.LICENSES, 220)
    tip('Clear the recordings and the weights used in training and conversion before marking a voice commercial.')
  end
end

-- Starts a training of the plan's kind on a specific training `tr` (continue, export).
function T.run_on(tr, mode)
  set_cfg('train_name', tr.name)
  T.mode, T.target = mode, tr
  start_training()
  T.mode, T.target = nil, nil
end

function T.continue_blocker(tr)
  return train_blocker({ model = tr.name, existing = tr, mode = 'continue', far = tr.where == 'pc' })
end

-- Deletes a training's folder, here or on the PC (no undo; voices in the library stay).
function T.delete(tr)
  if not tr.name:match('^[%w_%-]+$') then say('Cannot delete "' .. tr.name .. '": unexpected name.', COL.ERR) return end
  if T.progress(tr) == 'running' then say('It is running: stop it first.', COL.WARN) return end
  if tr.where == 'mac' then
    local logs = applio_dir() .. '/logs'
    reaper.ExecProcess('/bin/rm -rf ' .. dq(logs .. '/' .. tr.name), 30000)
    reaper.EnumerateSubdirectories(logs, -1)
    local still = false
    for _, d in ipairs(list_dirs(logs)) do if d == tr.name then still = true end end
    if still then say('Could not delete ' .. logs .. '/' .. tr.name .. '.', COL.ERR)
    else say('Training "' .. tr.name .. '" deleted from this Mac.', COL.OK) end
  else
    local url = string.format('http://%s:%d/trainings/%s/delete', remote.host or remote_hosts()[1],
      math.floor(cfg.remote_port), tr.name)
    local out = reaper.ExecProcess('/usr/bin/curl -sS -m 15 -X POST -H ' .. dq('X-AVT-Token: ' .. trim(cfg.remote_token))
      .. ' ' .. dq(url), 20000) or ''
    local body = trim(out:gsub('^[^\n]*\n', '', 1))
    if body == 'deleted' then
      say('Training "' .. tr.name .. '" deleted from the remote PC.', COL.OK)
      -- Out of the list now; the next answer of the PC confirms it.
      for i, t in ipairs(remote.trainings or {}) do if t.name == tr.name then table.remove(remote.trainings, i) break end end
    elseif body == 'not found' or body == 'no such file' then
      say('The remote PC cannot delete trainings yet: run the setup there again (new server).', COL.WARN)
    else say('The remote PC did not delete it: ' .. (body ~= '' and body or 'no answer'), COL.ERR) end
    remote.sent = -1000
  end
  T.list_t = -1
end

-- The one action a training's row offers first: Resume (paused), Import (has a
-- model) or Make model (checkpoints only). The rest is in its "..." menu.
function T.row_actions(tr, key)
  if T.progress(tr) == 'running' then
    ImGui.TextDisabled(ctx, '(bar below)')
    return
  end
  local w = tr.weights[1]
  if T.paused(tr) then
    T.resume_button(tr)
  elseif w then
    ImGui.BeginDisabled(ctx, busy() or (tr.where == 'pc' and not remote.online))
    if ImGui.SmallButton(ctx, 'Import') then T.import(tr, w) end
    ImGui.EndDisabled(ctx)
    tip('Adds its newest model (epoch ' .. w.epoch .. ') to the voice library (Convert).')
  elseif tr.ckpt or (tr.where == 'pc' and tr.epoch > 0) then
    local why = train_blocker({ model = tr.name, existing = tr, mode = 'export', far = tr.where == 'pc' })
    ImGui.BeginDisabled(ctx, why ~= nil)
    if ImGui.SmallButton(ctx, 'Make model') then T.run_on(tr, 'export') end
    ImGui.EndDisabled(ctx)
    tip(why or 'No model was saved, but the training has a checkpoint: makes the model from it '
      .. '(a few seconds) and adds it to the library.')
  else
    ImGui.TextDisabled(ctx, 'nothing saved')
  end
  ImGui.SameLine(ctx)
  if ImGui.SmallButton(ctx, '...') then ImGui.OpenPopup(ctx, 'row_menu') end
  tip('More: continue it, earlier models, delete.')
  if ImGui.BeginPopup(ctx, 'row_menu') then
    ImGui.TextDisabled(ctx, tr.name .. ' (' .. T.where_text(tr.where == 'pc') .. ')')
    if ImGui.Selectable(ctx, 'Continue training...') then S.tr_cont = key end
    if #tr.weights > 1 and ImGui.BeginMenu(ctx, 'Import an earlier model') then
      for j, wj in ipairs(tr.weights) do
        if j > 1 and ImGui.MenuItem(ctx, string.format('epoch %d%s', wj.epoch, wj.best and ' (best loss)' or ''))
          and not busy() then
          T.import(tr, wj)
        end
      end
      ImGui.EndMenu(ctx)
    end
    if tr.where == 'mac' and ImGui.Selectable(ctx, 'Show its folder') then reveal(tr.dir) end
    if ImGui.Selectable(ctx, 'Delete...') then S.tr_del = key end
    ImGui.EndPopup(ctx)
  end
  if S.tr_cont == key then
    S.tr_cont = nil
    if cfg.train_epochs <= tr.epoch then set_cfg('train_epochs', tr.epoch + 100) end
    ImGui.OpenPopup(ctx, 'tr_cont')
  end
  if ImGui.BeginPopup(ctx, 'tr_cont') then
    ImGui.Text(ctx, string.format('Continue "%s" from epoch %d, on %s.', tr.name, tr.epoch, T.where_text(tr.where == 'pc')))
    slider_int('Up to epoch', 'train_epochs', 20, math.max(1000, tr.epoch + 500))
    local why = T.continue_blocker(tr)
    ImGui.BeginDisabled(ctx, why ~= nil)
    if ui.accent_button('Continue', 120) then ImGui.CloseCurrentPopup(ctx); T.run_on(tr, 'continue') end
    ImGui.EndDisabled(ctx)
    if why then ImGui.SameLine(ctx); ImGui.TextColored(ctx, COL.WARN, why) end
    ImGui.EndPopup(ctx)
  end
  if S.tr_del == key then
    S.tr_del = nil
    ImGui.OpenPopup(ctx, 'tr_del')
  end
  if ImGui.BeginPopup(ctx, 'tr_del') then
    ImGui.Text(ctx, 'Delete the training "' .. tr.name .. '" and its checkpoints on ' .. T.where_text(tr.where == 'pc')
      .. '?\nVoices already imported from it stay in the library. This cannot be undone.')
    ImGui.BeginDisabled(ctx, busy())
    if ImGui.Button(ctx, 'Delete') then ImGui.CloseCurrentPopup(ctx); T.delete(tr) end
    ImGui.EndDisabled(ctx)
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, 'Keep') then ImGui.CloseCurrentPopup(ctx) end
    ImGui.EndPopup(ctx)
  end
end

function T.draw_trainings()
  ImGui.SeparatorText(ctx, 'Trainings')
  local list = T.all()
  if #list == 0 then
    ImGui.TextDisabled(ctx, 'None yet.')
  else
    local flags = ImGui.TableFlags_Borders | ImGui.TableFlags_RowBg | ImGui.TableFlags_SizingFixedFit
    if ImGui.BeginTable(ctx, 'trainings', 4, flags) then
      ImGui.TableSetupColumn(ctx, 'Name', ImGui.TableColumnFlags_WidthStretch)
      ImGui.TableSetupColumn(ctx, 'On')
      ImGui.TableSetupColumn(ctx, 'Progress')
      ImGui.TableSetupColumn(ctx, '##actions')
      ImGui.TableHeadersRow(ctx)
      for i, tr in ipairs(list) do
        ImGui.PushID(ctx, i)
        ImGui.TableNextRow(ctx)
        ImGui.TableNextColumn(ctx)
        ImGui.Text(ctx, tr.name)
        ImGui.TableNextColumn(ctx)
        ImGui.Text(ctx, tr.where == 'pc' and 'PC' or 'Mac')
        ImGui.TableNextColumn(ctx)
        ImGui.TextColored(ctx, tr.finished and COL.OK or COL.WARN, T.progress(tr))
        ImGui.TableNextColumn(ctx)
        T.row_actions(tr, tr.where .. ':' .. tr.name)
        ImGui.PopID(ctx)
      end
      ImGui.EndTable(ctx)
    end
  end
  if installed('rvc') and ImGui.SmallButton(ctx, 'Applio logs folder (this Mac)') then
    mkdir(applio_dir() .. '/logs'); reveal(applio_dir() .. '/logs')
  end
end

-- The voice kit in progress (running, paused, or its preview waiting), if any.
function T.kit_rec()
  if job_running() and job.rec and job.rec.kind == 'kit' then return job.rec end
  RJ.scan()
  local rec
  for _, r in ipairs(RJ.list) do if r.kind == 'kit' then rec = r end end
  return rec
end

-- Voice-kit datasets already made (Data/datasets/<name>_<time>/train). Listed every 5 s.
function T.kit_datasets()
  local now = reaper.time_precise()
  if T.ds_list and now - T.ds_t < 5 then return T.ds_list end
  local list, root = {}, data_dir() .. '/datasets'
  for _, d in ipairs(list_dirs(root)) do
    local n = 0
    for _, f in ipairs(list_files(root .. '/' .. d .. '/train')) do
      if f:match('%.wav$') and not f:match('%.part%.wav$') then n = n + 1 end
    end
    if n > 0 then list[#list + 1] = { dir = root .. '/' .. d, name = d:gsub('_%d+%-%d+$', ''), id = d, n = n } end
  end
  table.sort(list, function(a, b) return a.id > b.id end)
  T.ds_list, T.ds_t = list, now
  return list
end

function T.chosen_dataset()
  for _, d in ipairs(T.kit_datasets()) do if d.id == cfg.train_dataset then return d end end
  return nil
end

-- 1. From: the selected items.
function T.from_items()
  local n, secs = reaper.CountSelectedMediaItems(0), selection_seconds()
  local col, note = COL.OK, ''
  if n == 0 then col, note = COL.WARN, ': select the items to train on'
  elseif secs < T.min_seconds() then col, note = COL.ERR, ': too little, Applio needs more to train at all'
  elseif secs < 600 then col, note = COL.WARN, ': under 10 minutes, the voice will be rough' end
  ImGui.TextColored(ctx, col, string.format('%d item(s) selected, %d:%02d of audio%s', n, secs // 60,
    math.floor(secs % 60), note))
  if selection_has_placeholder() and cfg.train_license == 'commercial' then
    ImGui.TextColored(ctx, COL.WARN, 'Some selected takes are placeholders ([PH]): the voice should not be commercial.')
  end
  ImGui.BeginDisabled(ctx, busy())
  if ImGui.SmallButton(ctx, 'No material? Load the English training text into Generate') then load_training_text() end
  ImGui.EndDisabled(ctx)
  tip('About 25 minutes of varied English speech, one line per item. Deselects the items and opens Generate with '
    .. '"One item per line" on; after Generate the new items are selected, ready for Train.')
end

-- 1. From: a dataset made earlier.
function T.from_dataset()
  local list = T.kit_datasets()
  if #list == 0 then
    ImGui.TextDisabled(ctx, 'None yet: a voice kit keeps its clips in a dataset folder, listed here.')
    return
  end
  local cur = T.chosen_dataset()
  local items = {}
  for _, d in ipairs(list) do
    items[#items + 1] = { label = string.format('%s  (%d clips)', d.id, d.n), value = d.id, selected = cur == d }
  end
  combo('Dataset', cur and string.format('%s  (%d clips)', cur.id, cur.n) or 'Choose...', items, function(id)
    set_cfg('train_dataset', id)
    local d = T.chosen_dataset()
    if d then set_cfg('train_name', d.name) end
  end, 360)
  if cur then
    ImGui.SameLine(ctx)
    if ImGui.SmallButton(ctx, 'Folder') then reveal(cur.dir) end
    if cur.n < 20 then ImGui.TextColored(ctx, COL.ERR, 'Too few clips to train on (at least 20).') end
  end
end

-- 1. From: a Qwen3-TTS voice (the voice kit): the selected take, or the kit in progress.
function T.from_kit(rec)
  local sc = T.kit_script()
  if sc and not rec then
    ImGui.TextWrapped(ctx, string.format('VoxCPM2: %d English lines, %d acting styles. Each take uses the selected audio as its voice reference, plus a separate acting direction. Listen especially for timbre drift in shouts and breaths.', #sc.lines, #sc.styles))
    checkbox('Use Seed-VC performance guides instead of scripted reactions', 'kit_guides')
    if cfg.kit_guides then
      if ImGui.SmallButton(ctx, 'Open guide folder') then mkdir(T.guide_dir()); reveal(T.guide_dir()) end
      ImGui.TextWrapped(ctx, 'Put one short, clean performance per WAV there (your own or authorized). All WAVs directly in this folder are copied when the kit starts. Spoken lines still use VoxCPM2; Seed-VC converts the guides to the same target voice.')
    end
  end
  if not rec then
    local src, why = T.kit_source()
    if src then
      ImGui.TextColored(ctx, COL.OK, 'The selected take: "' .. src.text:gsub('%s+', ' '):sub(1, 70) .. '"')
      if src.design ~= '' then ImGui.TextDisabled(ctx, 'Originally designed as: ' .. src.design:gsub('%s+', ' '):sub(1, 110)) end
    else
      ImGui.TextColored(ctx, COL.WARN, why)
    end
    return
  end
  if rec.engine ~= 'voxcpm2' then
    ImGui.TextColored(ctx, COL.WARN, 'Legacy Qwen kit: uses style candidates, not fixed-anchor cloning. Discard it to start a new VoxCPM2 kit; its WAVs stay on disk.')
  end
  if rec.state ~= 'review' then
    if rec.note then ImGui.TextWrapped(ctx, 'Last error: ' .. rec.note) end
    ImGui.TextColored(ctx, COL.WARN, rec.title .. ': ' .. (job_running() and rec == job.rec and 'making its clips (bar below)'
      or ((rec.state or '') .. ', ' .. RJ.count_done(rec) .. ' of ' .. #rec.units .. ' clips made')))
    return
  end
  if rec.engine == 'voxcpm2' then
    if ImGui.SmallButton(ctx, 'Listen to original voice') then reaper.OpenMediaExplorer(rec.anchor, true) end
    ImGui.TextWrapped(ctx, 'Compare takes against the original. Choose a take under each style to play or redo it. Go keeps these exact WAVs and generates only the remaining takes.')
    for i, st in ipairs(rec.styles) do
      ImGui.PushID(ctx, i)
      local picks = {}
      local current = st._pick or 1
      for k, entry in ipairs(st.preview) do
        picks[#picks + 1] = { label = k .. '. ' .. entry.label, value = k, selected = k == current }
      end
      combo(st.id, picks[current].label, picks, function(k) st._pick = k end, 320)
      ImGui.SameLine(ctx)
      local unit = rec.units[st.preview[st._pick or current].unit]
      ImGui.BeginDisabled(ctx, not reaper.file_exists(unit.out))
      if ImGui.SmallButton(ctx, 'Play') then reaper.OpenMediaExplorer(unit.out, true) end
      ImGui.EndDisabled(ctx)
      ImGui.SameLine(ctx)
      if ImGui.SmallButton(ctx, 'Redo') and not busy() then
        if not reaper.file_exists(unit.out) or os.remove(unit.out) then
          unit.done = nil; RJ.save(rec); RJ.run(rec)
        else say('Cannot replace this take; stop playback and try again.', COL.ERR) end
      end
      ImGui.PopID(ctx)
    end
    return
  end
  ImGui.TextColored(ctx, COL.OK, 'Preview of "' .. rec.name .. '": listen to each style (its reference, and a line '
    .. 'made from it). Redo a style that sounds wrong or not like the voice, then Go below.')
  local flags = ImGui.TableFlags_Borders | ImGui.TableFlags_RowBg | ImGui.TableFlags_SizingFixedFit
  if ImGui.BeginTable(ctx, 'kit_styles', 3, flags) then
    ImGui.TableSetupColumn(ctx, 'Style')
    ImGui.TableSetupColumn(ctx, 'First line', ImGui.TableColumnFlags_WidthStretch)
    ImGui.TableSetupColumn(ctx, '##play')
    ImGui.TableHeadersRow(ctx)
    for i, st in ipairs(rec.styles) do
      ImGui.PushID(ctx, i)
      ImGui.TableNextRow(ctx)
      ImGui.TableNextColumn(ctx)
      ImGui.Text(ctx, st.id)
      ImGui.TableNextColumn(ctx)
      local lu = st.line_unit and rec.units[st.line_unit]
      local ru = st.ref_unit and rec.units[st.ref_unit]
      local has_ref = reaper.file_exists(st.ref)
      if not has_ref and ru and ru.dropped then
        -- The reference failed: its error is the one that matters (the line's follows from it).
        ImGui.TextColored(ctx, COL.ERR, 'no reference: ' .. ru.dropped)
      else
        ImGui.TextDisabled(ctx, (st.line or ''):sub(1, 60) .. ((lu and lu.dropped) and '  (dropped: ' .. lu.dropped .. ')' or ''))
      end
      local why = ((ru and ru.dropped) and ('Reference: ' .. ru.dropped .. '\n') or '')
        .. ((lu and lu.dropped) and ('Line: ' .. lu.dropped) or '')
      if why ~= '' then tip(why) end
      ImGui.TableNextColumn(ctx)
      ImGui.BeginDisabled(ctx, not has_ref)
      if ImGui.SmallButton(ctx, 'Reference') then reaper.OpenMediaExplorer(st.ref, true) end
      ImGui.EndDisabled(ctx)
      tip('Plays it in the Media Explorer.')
      ImGui.SameLine(ctx)
      ImGui.BeginDisabled(ctx, not (lu and reaper.file_exists(lu.out)))
      if ImGui.SmallButton(ctx, 'Line') then reaper.OpenMediaExplorer(lu.out, true) end
      ImGui.EndDisabled(ctx)
      ImGui.SameLine(ctx)
      ImGui.BeginDisabled(ctx, busy())
      if ImGui.SmallButton(ctx, 'Redo') then T.kit_redo(rec, st) end
      ImGui.EndDisabled(ctx)
      tip('New candidates for this style, a new reference and line.')
      ImGui.PopID(ctx)
    end
    ImGui.EndTable(ctx)
  end
end

-- 4. Run, for the voice kit.
function T.run_kit(rec)
  if not rec then
    ImGui.TextWrapped(ctx, 'First: up to five actual dataset takes per style. Listen before committing to the full batch. No RVC training starts at this step.')
    P.run_button('Make the preview##kit', 200, T.kit_blocker(), T.kit_start)
    return
  end
  if job_running() and rec == job.rec then
    ImGui.TextDisabled(ctx, 'Running: progress, Pause and Cancel in the bar below. Training starts only after preview approval and the completed dataset.')
    return
  end
  if rec.state == 'review' then
    ImGui.TextDisabled(ctx, 'Go completes the dataset (' .. #RJ.todo({ kind = 'kit', stage = 'full', units = rec.units })
      .. ' remaining clips), then trains the RVC voice with the settings above, '
      .. 'on the remote PC when it is on.')
    if rec.engine == 'voxcpm2' and #RJ.todo(rec) > 0 then
      P.run_button('Retry missing preview takes##kit', 260, RJ.blocker(rec), function() RJ.run(rec) end)
    else
      P.run_button('Go: dataset and training##kit', 260, RJ.blocker(rec), function() T.kit_go(rec) end)
    end
  else
    ImGui.TextDisabled(ctx, 'Resume makes the clips still missing, then the training.')
    P.run_button('Resume##kit', 200, RJ.blocker(rec), function() RJ.run(rec) end)
  end
  ImGui.SameLine(ctx)
  if ImGui.SmallButton(ctx, 'Dataset folder') then reveal(rec.out_dir) end
  ImGui.SameLine(ctx)
  if ImGui.SmallButton(ctx, 'Discard...') then ImGui.OpenPopup(ctx, 'kit_discard') end
  if ImGui.BeginPopup(ctx, 'kit_discard') then
    ImGui.Text(ctx, 'Forget this voice kit? Its clips stay in ' .. rec.out_dir .. '.')
    if ImGui.Button(ctx, 'Discard') then RJ.discard(rec); ImGui.CloseCurrentPopup(ctx) end
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, 'Keep') then ImGui.CloseCurrentPopup(ctx) end
    ImGui.EndPopup(ctx)
  end
end

-- Why a new training from the selected items or a dataset cannot start.
function T.new_blocker(src, name)
  if busy() then return 'A job is running.' end
  if remote.checking() then return 'Checking the remote PC...' end
  if not backend_file('avt_worker.py') then return 'backend/avt_worker.py is missing next to the script.' end
  if name == '' then return 'Name the voice (2. Name).' end
  if not remote_for('train') and not installed('rvc') then return 'RVC is not installed (above).' end
  if src == 'dataset' then
    local d = T.chosen_dataset()
    if not d then return 'Choose the dataset (1. From).' end
    if d.n < 20 then return 'Too few clips in that dataset.' end
    return nil
  end
  if reaper.CountSelectedMediaItems(0) == 0 then return 'Select the items to train on.' end
  local need = T.min_seconds()
  if selection_seconds() < need then
    return string.format('Too little audio: at least %d:%02d with batch size %d.', need // 60,
      math.floor(need % 60), cfg.train_batch)
  end
  return nil
end

-- 4. Run, for the selected items or a dataset: always a new training, under a free name.
function T.run_new(src)
  local name = trim(cfg.train_name) ~= '' and T.kit_free_name(trim(cfg.train_name)) or ''
  local far = remote_for('train')
  ImGui.TextDisabled(ctx, far
    and ('Runs on ' .. T.where_text(true) .. ': minutes to an hour. The voice comes into the library by itself.')
    or 'Runs on this Mac: hours. Pause it in the bar below and resume it from Jobs, also after closing REAPER.')
  P.run_button('Train##run', 200, T.new_blocker(src, name), function()
    set_cfg('train_name', name)
    T.mode, T.target = nil, nil
    if src == 'dataset' then
      local d = T.chosen_dataset()
      start_training({ ds = d.dir .. '/train', n = d.n, license = reaper.file_exists(d.dir .. '/kit-engine.txt') and 'unknown' or nil })
    else
      start_training()
    end
  end)
end

function P.train()
  local src = cfg.train_source
  local rec = src == 'kit' and T.kit_rec() or nil
  ImGui.SeparatorText(ctx, '1. From')
  for i, s in ipairs(LIST.TRAIN_SOURCES) do
    if i > 1 then ImGui.SameLine(ctx) end
    if ImGui.RadioButton(ctx, s[2], src == s[1]) then set_cfg('train_source', s[1]) end
    tip(s[3])
  end
  if src == 'kit' then T.from_kit(rec)
  elseif src == 'dataset' then T.from_dataset()
  else T.from_items() end

  ImGui.SeparatorText(ctx, '2. Name')
  if rec then
    ImGui.Text(ctx, rec.name)
    ImGui.SameLine(ctx)
    ImGui.TextDisabled(ctx, '(the voice kit in progress)')
  else
    ImGui.SetNextItemWidth(ctx, 260)
    local changed, name = ImGui.InputTextWithHint(ctx, 'Voice name', 'e.g. Old_Knight', cfg.train_name)
    if changed then cfg.train_name = name end
    if ImGui.IsItemDeactivatedAfterEdit(ctx) then save_cfg('train_name') end
    tip('A new training always gets a name of its own: a taken name gets _02, _03... To train an existing '
      .. 'one further, use "..." > Continue training in the list below.')
    local wanted = trim(cfg.train_name)
    if wanted ~= '' then
      local free = T.kit_free_name(wanted)
      if free ~= wanted then ImGui.SameLine(ctx); ImGui.TextDisabled(ctx, 'taken: it will be ' .. free) end
    end
  end

  T.draw_settings()

  ImGui.SeparatorText(ctx, '4. Run')
  if not remote_for('train') then P.need(RVC) end
  if src == 'kit' then
    local engine = rec and (rec.engine or 'qwen3') or 'voxcpm2'
    local guided = (rec and rec.guided) or (not rec and cfg.kit_guides)
    if not (remote_for(engine) and (not guided or remote_for('seedvc'))) then
      P.need(ENGINE_BY_ID[engine])
      if guided then P.need(ENGINE_BY_ID.seedvc) end
    end
    T.run_kit(rec)
  else
    T.run_new(src)
  end
  T.draw_trainings()
end

------------------------------------------------------------------------------
-- Jobs

-- Paused jobs and paused trainings (the Jobs tab's count).
function RJ.paused_count()
  RJ.scan()
  local n = #RJ.list
  for _, tr in ipairs(T.all()) do if T.paused(tr) then n = n + 1 end end
  return n
end

function P.log(open)
  if S.log == '' then return end
  if not ImGui.CollapsingHeader(ctx, (job_running() and 'Log of this job' or 'Log of the last job') .. '###log',
    nil, open and ImGui.TreeNodeFlags_DefaultOpen or 0) then return end
  if ImGui.BeginChild(ctx, 'log', 0, 220, ImGui.ChildFlags_Borders) then
    ImGui.PushTextWrapPos(ctx, 0)
    ImGui.TextDisabled(ctx, S.log)
    ImGui.PopTextWrapPos(ctx)
    if job_running() then ImGui.SetScrollHereY(ctx, 1) end
    ImGui.EndChild(ctx)
  end
  if ImGui.SmallButton(ctx, 'Copy log') then ImGui.SetClipboardText(ctx, S.log) end
  ImGui.SameLine(ctx)
  if ImGui.SmallButton(ctx, 'Jobs folder') then mkdir(jobs_dir()); reveal(jobs_dir()) end
end

function P.jobs()
  RJ.scan()
  ImGui.SeparatorText(ctx, 'Running')
  if job_running() then
    local frac, m = job_progress()
    local elapsed = reaper.time_precise() - job.t0
    ImGui.Text(ctx, job.label)
    ImGui.ProgressBar(ctx, frac or (-1 * ImGui.GetTime(ctx)), -1, 0,
      frac and string.format('%.0f%%', frac * 100) or '')
    local eta = S.eta(frac)
    ImGui.TextDisabled(ctx, string.format('%s\n%d:%02d elapsed%s', m or '', elapsed // 60, math.floor(elapsed % 60),
      eta and (', ' .. eta) or (frac and frac > 0 and ', estimating the time left...' or '')))
    if RJ.can_move() then
      if ui.accent_button('Move to the remote PC', 180) then RJ.move() end
      tip('The remote PC is free now: this stops here after the ' .. (job.kind == 'generate' and 'line' or 'item')
        .. ' in progress (what is done goes into the project) and the rest goes on there.')
    end
  else
    ImGui.TextDisabled(ctx, 'Nothing.')
  end

  ImGui.SeparatorText(ctx, 'Paused')
  local trainings = {}
  for _, tr in ipairs(T.all()) do if T.paused(tr) then trainings[#trainings + 1] = tr end end
  if #RJ.list == 0 and #trainings == 0 then
    ImGui.TextDisabled(ctx, 'None. A job paused with the bar\'s Pause, or stopped by closing REAPER, waits here.')
  else
    local flags = ImGui.TableFlags_Borders | ImGui.TableFlags_RowBg | ImGui.TableFlags_SizingFixedFit
    if ImGui.BeginTable(ctx, 'jobs', 4, flags) then
      ImGui.TableSetupColumn(ctx, 'Job', ImGui.TableColumnFlags_WidthStretch)
      ImGui.TableSetupColumn(ctx, 'For')
      ImGui.TableSetupColumn(ctx, 'Progress')
      ImGui.TableSetupColumn(ctx, '##actions')
      ImGui.TableHeadersRow(ctx)
      local row = 0
      for _, rec in ipairs(RJ.list) do
        row = row + 1
        ImGui.PushID(ctx, row)
        ImGui.TableNextRow(ctx)
        ImGui.TableNextColumn(ctx)
        ImGui.Text(ctx, (rec.kind == 'generate' and 'Generate: ' or rec.kind == 'convert' and 'Convert: ' or '')
          .. rec.title)
        tip('Started ' .. (rec.created or '?') .. (rec.note and ('\nLast error: ' .. rec.note) or ''))
        ImGui.TableNextColumn(ctx)
        ImGui.Text(ctx, rec.kind == 'kit' and 'dataset folder' or (rec.proj_name ~= '' and rec.proj_name or '(unsaved project)'))
        ImGui.TableNextColumn(ctx)
        ImGui.TextColored(ctx, rec.state == 'stopped' and COL.ERR or COL.WARN,
          rec.state == 'review' and 'preview ready' or string.format('%s, %d of %d done', rec.state,
            RJ.count_done(rec), #rec.units))
        ImGui.TableNextColumn(ctx)
        if rec.kind == 'kit' and rec.state == 'review' then
          if ui.accent_button('Open', 70) then set_cfg('train_source', 'kit'); set_cfg('panel', 'train') end
          tip('Its preview waits in Train: listen, then Go.')
        else
          local why = RJ.blocker(rec)
          ImGui.BeginDisabled(ctx, why ~= nil)
          if ui.accent_button('Resume', 70) then RJ.run(rec) end
          ImGui.EndDisabled(ctx)
          if why and why:find('not installed', 1, true) then why = why .. ' Install it in Settings (the gear).' end
          tip(why or (rec.kind == 'kit' and 'Makes the rest of its clips (then the training).'
            or 'Makes the rest; what is done goes into its project now.'))
        end
        ImGui.SameLine(ctx)
        if ImGui.SmallButton(ctx, 'Discard...') then ImGui.OpenPopup(ctx, 'discard') end
        if ImGui.BeginPopup(ctx, 'discard') then
          ImGui.Text(ctx, rec.kind == 'kit' and ('Forget this voice kit? Its clips stay in ' .. rec.out_dir .. '.')
            or 'Forget this job? What is done stays (it goes into its project if open); the rest is not made.')
          if ImGui.Button(ctx, 'Discard') then RJ.discard(rec); ImGui.CloseCurrentPopup(ctx) end
          ImGui.SameLine(ctx)
          if ImGui.Button(ctx, 'Keep') then ImGui.CloseCurrentPopup(ctx) end
          ImGui.EndPopup(ctx)
        end
        ImGui.PopID(ctx)
      end
      for _, tr in ipairs(trainings) do
        row = row + 1
        ImGui.PushID(ctx, row)
        ImGui.TableNextRow(ctx)
        ImGui.TableNextColumn(ctx)
        ImGui.Text(ctx, 'Train: ' .. tr.name)
        ImGui.TableNextColumn(ctx)
        ImGui.Text(ctx, tr.where == 'pc' and 'remote PC' or 'this Mac')
        ImGui.TableNextColumn(ctx)
        ImGui.TextColored(ctx, COL.WARN, T.progress(tr))
        ImGui.TableNextColumn(ctx)
        T.resume_button(tr)
        ImGui.SameLine(ctx)
        if ImGui.SmallButton(ctx, 'End here...') then ImGui.OpenPopup(ctx, 'end_t') end
        if ImGui.BeginPopup(ctx, 'end_t') then
          ImGui.Text(ctx, string.format('End "%s" at epoch %d? It leaves Jobs and stays in Train > Trainings as it '
            .. 'is: import its model from there, or continue it later (... > Continue training).', tr.name, tr.epoch))
          if ImGui.Button(ctx, 'End here') then T.hide(tr); ImGui.CloseCurrentPopup(ctx) end
          ImGui.SameLine(ctx)
          if ImGui.Button(ctx, 'Keep') then ImGui.CloseCurrentPopup(ctx) end
          ImGui.EndPopup(ctx)
        end
        ImGui.PopID(ctx)
      end
      ImGui.EndTable(ctx)
    end
  end
  ImGui.Spacing(ctx)
  P.log(false)
end

------------------------------------------------------------------------------
-- Settings (the gear)

function P.engines()
  ImGui.TextDisabled(ctx, 'Each engine installs into its own Python environment, with its models, in the data '
    .. 'folder below. Internet is needed only for that.')
  local flags = ImGui.TableFlags_Borders | ImGui.TableFlags_RowBg | ImGui.TableFlags_SizingFixedFit
  if ImGui.BeginTable(ctx, 'engines', 4, flags) then
    ImGui.TableSetupColumn(ctx, 'Engine')
    ImGui.TableSetupColumn(ctx, 'Licence', ImGui.TableColumnFlags_WidthStretch)
    ImGui.TableSetupColumn(ctx, 'Status')
    ImGui.TableSetupColumn(ctx, '##action')
    ImGui.TableHeadersRow(ctx)
    -- Only the engines the visible panels use (refactor 2026-12-06): Kokoro and
    -- Qwen3-TTS for Generate, OpenVoice for Convert, Whisper for transcription.
    local all = { ENGINES[1], ENGINES[2], ENGINE_BY_ID.openvoice, WHISPER }
    for i, e in ipairs(all) do
      ImGui.PushID(ctx, i)
      ImGui.TableNextRow(ctx)
      ImGui.TableNextColumn(ctx)
      ImGui.Text(ctx, e.name)
      tip(e.about .. '\nDisk: ' .. e.size)
      ImGui.TableNextColumn(ctx)
      ImGui.TextColored(ctx, e.commercial and COL.OK or COL.WARN, e.license)
      ImGui.TableNextColumn(ctx)
      local installing = job_running() and job.kind == 'install' and job.label:find(e.name, 1, true)
      if installing then ImGui.TextColored(ctx, COL.ACCENT, 'Installing...')
      elseif installed(e.id) then ImGui.TextColored(ctx, COL.OK, 'Installed')
      else ImGui.TextDisabled(ctx, 'Not installed') end
      ImGui.TableNextColumn(ctx)
      -- Always a real boolean: BeginDisabled takes nil as its default, true.
      ImGui.BeginDisabled(ctx, busy())
      if ImGui.SmallButton(ctx, installed(e.id) and 'Reinstall' or 'Install') then install_engine(e) end
      ImGui.EndDisabled(ctx)
      ImGui.PopID(ctx)
    end
    ImGui.EndTable(ctx)
  end
end

function P.remote()
  ImGui.TextDisabled(ctx, 'A Windows PC with an NVIDIA GPU: run remote/AVT_Remote_Setup.bat there once; '
    .. 'it shows these values at the end.')
  if checkbox('Use the remote PC when it is on', 'remote_enabled') then remote.sent = -1000 end
  tip('Qwen3-TTS, Convert and Train run on the PC when it answers and its GPU has the memory free '
    .. '(checked every 20 s); otherwise here. Kokoro and Whisper always run here.')
  -- Profiles: one per PC (e.g. home and studio); the fields below edit the chosen one.
  local cur, cur_i, list = remote.active()
  local locked = remote.locked()
  remote.combo('PC', 260)
  ImGui.SameLine(ctx)
  ImGui.BeginDisabled(ctx, locked)
  if ImGui.SmallButton(ctx, 'Add') then
    local n = #list + 1
    local taken = {}
    for _, p in ipairs(list) do taken[p.name] = true end
    while taken['PC ' .. n] do n = n + 1 end
    list[#list + 1] = { name = 'PC ' .. n, lan = '', vpn = '', port = 8642, token = '' }
    remote.save_profiles()
    remote.use('PC ' .. n)
    S.pc_name = nil
  end
  tip('Another PC (e.g. one at the studio): run the setup there, then give this one a name and put in its '
    .. 'address and token. WireGuard is only for reaching a PC from outside its network: leave it empty otherwise.')
  if #list > 1 then
    ImGui.SameLine(ctx)
    if ImGui.SmallButton(ctx, 'Remove') then ImGui.OpenPopup(ctx, 'remove_pc') end
  end
  ImGui.EndDisabled(ctx)
  if locked then ImGui.SameLine(ctx); ImGui.TextDisabled(ctx, '(a job runs on it)') end
  if ImGui.BeginPopup(ctx, 'remove_pc') then
    ImGui.Text(ctx, 'Remove "' .. cur.name .. '" from this list? (Nothing changes on that PC.)')
    if ImGui.Button(ctx, 'Remove') then
      table.remove(list, cur_i)
      remote.save_profiles()
      remote.use(list[1].name)
      S.pc_name = nil
      ImGui.CloseCurrentPopup(ctx)
    end
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, 'Keep') then ImGui.CloseCurrentPopup(ctx) end
    ImGui.EndPopup(ctx)
  end
  cur = remote.active()
  ImGui.BeginDisabled(ctx, locked)
  -- Name: renamed when the field is left (an empty or taken name is not taken).
  ImGui.SetNextItemWidth(ctx, 260)
  local changed_n, pname = ImGui.InputText(ctx, 'Name##pc', S.pc_name or cur.name)
  if changed_n then S.pc_name = pname end
  if ImGui.IsItemDeactivated(ctx) and S.pc_name then
    local new = trim(S.pc_name):gsub('[\t\n]', ' ')
    local clash = false
    for _, p in ipairs(list) do if p ~= cur and p.name == new then clash = true end end
    if new ~= '' and not clash then
      cur.name = new
      remote.save_profiles()
      set_cfg('remote_profile', new)
    elseif clash then
      say('There is already a PC named "' .. new .. '".', COL.WARN)
    end
    S.pc_name = nil
  end
  -- The other fields edit the profile; saved when a field is left.
  local edited = false
  for _, f in ipairs({ { 'lan', 'Network address', 'e.g. 192.168.1.50' },
                       { 'vpn', 'WireGuard address', 'optional, e.g. 10.77.0.1' } }) do
    ImGui.SetNextItemWidth(ctx, 260)
    local changed, v = ImGui.InputTextWithHint(ctx, f[2] .. '##pc', f[3], cur[f[1]])
    if changed then cur[f[1]] = v end
    if ImGui.IsItemDeactivatedAfterEdit(ctx) then edited = true end
  end
  ImGui.SetNextItemWidth(ctx, 260)
  local changed_t, tok = ImGui.InputText(ctx, 'Token##pc', cur.token, ImGui.InputTextFlags_Password)
  if changed_t then cur.token = tok end
  if ImGui.IsItemDeactivatedAfterEdit(ctx) then edited = true end
  ImGui.SetNextItemWidth(ctx, 260)
  local changed_p, port = ImGui.InputInt(ctx, 'Port##pc', math.floor(cur.port))
  if changed_p then cur.port = math.max(1, math.min(65535, port)); edited = true end
  ImGui.EndDisabled(ctx)
  if edited then
    remote.save_profiles()
    remote.apply()
  end
  ImGui.BeginDisabled(ctx, busy())
  if ImGui.SmallButton(ctx, 'Test connection') then test_remote() end
  ImGui.EndDisabled(ctx)
  tip('Asks the PC for its status, network address first, then WireGuard (up to a few seconds each).')
  if S.remote_test then
    ImGui.SameLine(ctx)
    ImGui.TextColored(ctx, S.remote_test.ok and COL.OK or COL.ERR, S.remote_test.text)
  end
end

function P.settings()
  ImGui.TextDisabled(ctx, 'Settings')
  ImGui.SameLine(ctx)
  ui.align_right(80)
  if ImGui.SmallButton(ctx, 'Done') then set_cfg('panel', S.prev_panel or 'generate') end
  ImGui.SeparatorText(ctx, 'Engines')
  P.engines()
  -- The Remote PC section is hidden (refactor 2026-12-06): everything runs
  -- locally; P.remote and the remote code stay in the file, out of the UI.
  ImGui.SeparatorText(ctx, 'Folders')
  ImGui.SetNextItemWidth(ctx, 380)
  local changed, v = ImGui.InputTextWithHint(ctx, 'Data folder', 'REAPER resource path/Data/mtt_ArtificialVoiceTool',
    cfg.data_dir)
  if changed then cfg.data_dir = v end
  if ImGui.IsItemDeactivatedAfterEdit(ctx) then
    save_cfg('data_dir'); refresh_installed(); load_voices(); load_refs(); T.list_t = -1; T.ds_list = nil
  end
  tip('Engines, models, the voice library and the voice-kit datasets (several GB). Empty = inside REAPER\'s '
    .. 'resource folder.')
  ImGui.SameLine(ctx)
  if ImGui.SmallButton(ctx, 'Show##data') then mkdir(data_dir()); reveal(data_dir()) end
  ImGui.SetNextItemWidth(ctx, 380)
  changed, v = ImGui.InputText(ctx, 'Output subfolder', cfg.out_sub)
  if changed then cfg.out_sub = v end
  if ImGui.IsItemDeactivatedAfterEdit(ctx) then save_cfg('out_sub') end
  tip('Generated files go into this folder inside the project\'s media folder.')
  ImGui.SeparatorText(ctx, 'Processing')
  simple_combo('Device', 'device', { { 'auto', 'Auto (GPU when available)' }, { 'cpu', 'CPU only' } }, 380)
  ImGui.SeparatorText(ctx, 'Whisper (Generate > Extract from selected items)')
  simple_combo('Model##whisper', 'whisper_model', LIST.WHISPER_MODELS, 380)
  tip('All are multilingual. Downloaded on first use (turbo: about 1.6 GB).')
  simple_combo('Language##whisper', 'whisper_lang', LIST.WHISPER_LANGS, 380)
  ImGui.SeparatorText(ctx, 'Takes')
  checkbox('Colour placeholder takes', 'color_ph')
  ImGui.SeparatorText(ctx, 'Appearance')
  ui.bg_setting()
  ImGui.SeparatorText(ctx, 'Diagnostics')
  checkbox('Keep job folders (logs, intermediate files)', 'keep_jobs')
  ImGui.SameLine(ctx)
  if ImGui.SmallButton(ctx, 'Show jobs folder') then mkdir(jobs_dir()); reveal(jobs_dir()) end
end

------------------------------------------------------------------------------
-- Tabs, status bar

LIST.PANELS = { { 'generate', 'Generate' }, { 'voices', 'Voices' }, { 'convert', 'Convert' }, { 'classic', 'Classic' } }
-- Panels of older versions (Train and Jobs are hidden now: they land on Generate).
LIST.OLD_PANELS = { backend = 'settings', train = 'generate', jobs = 'generate' }

local function draw_panel_bar()
  for i, p in ipairs(LIST.PANELS) do
    if i > 1 then ImGui.SameLine(ctx, 0, 2) end
    local active = cfg.panel == p[1]
    if active then
      ImGui.PushStyleColor(ctx, ImGui.Col_Button, COL.SELECTED)
      ImGui.PushStyleColor(ctx, ImGui.Col_ButtonHovered, COL.SELECTED_HOVER)
    end
    local caption = p[2]
    if p[1] == 'jobs' then
      local n = RJ.paused_count() + (job_running() and 1 or 0)
      if n > 0 then caption = caption .. ' (' .. n .. ')' end
      caption = caption .. '###jobs'
    end
    if ImGui.Button(ctx, caption, 100) then set_cfg('panel', p[1]) end
    if active then ImGui.PopStyleColor(ctx, 2) end
    if p[1] == 'jobs' then tip('The running job, the paused ones (to resume), and the log.') end
  end
  -- The gear at the right end of the row (mtt_FmodSync's settings icon): the Settings panel.
  local gs = ImGui.GetFrameHeight(ctx)
  ImGui.SameLine(ctx)
  ui.align_right(gs)
  local x, y = ImGui.GetCursorScreenPos(ctx)
  local open = cfg.panel == 'settings'
  if ImGui.InvisibleButton(ctx, '##gear', gs, gs) then
    if open then set_cfg('panel', S.prev_panel or 'generate')
    else S.prev_panel = cfg.panel; set_cfg('panel', 'settings') end
  end
  local hovered, held = ImGui.IsItemHovered(ctx), ImGui.IsItemActive(ctx)
  tip('Settings: engines (install), folders')
  local dl = ImGui.GetWindowDrawList(ctx)
  if hovered or open then
    ImGui.DrawList_AddRectFilled(dl, x, y, x + gs, y + gs,
      ImGui.GetColor(ctx, held and ImGui.Col_ButtonActive or ImGui.Col_ButtonHovered))
  end
  paint_gear(dl, math.floor(x), math.floor(y), gs, open and COL.ACCENT
    or hovered and ImGui.GetColor(ctx, ImGui.Col_Text) or ImGui.GetColor(ctx, ImGui.Col_TextDisabled))
end

-- The status bar is drawn only when it has something to say (a job, a
-- preparation, a message): idle it used to show "Ready.", now it is gone
-- (refactor 2026-12-06, same pass as the Jobs panel).
local function status_bar_shown()
  return prep or job_running() or S.msg or remote.line() ~= nil
end

local function draw_status_bar()
  if not status_bar_shown() then return end
  local line, col, action = remote.line()
  if line then
    if #remote.profiles() > 1 then
      remote.combo('##pc', 110)
      ImGui.SameLine(ctx)
    end
    ImGui.TextColored(ctx, col, line)
    if action == 'stop' then
      ImGui.SameLine(ctx)
      if ImGui.SmallButton(ctx, 'Stop the PC\'s job') then remote.stop_job() end
      tip('A job the PC is still running, e.g. from a closed window or a cancelled generation '
        .. 'still downloading its model. Stopping it frees the PC for the next job.')
    end
  end
  ImGui.Separator(ctx)
  if prep then
    ImGui.ProgressBar(ctx, prep.total > 0 and prep.done / prep.total or 0, -90, 0,
      string.format('%s  %d/%d', prep.label, prep.done, prep.total))
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, 'Cancel', 82) then abort_prep() end
  elseif job_running() then
    local frac, m = job_progress()
    local elapsed = reaper.time_precise() - job.t0
    local eta = S.eta(frac)
    local overlay = string.format('%s  %s  %d:%02d%s', job.label, m or '', elapsed // 60, math.floor(elapsed % 60),
      eta and ('  (' .. eta .. ')') or '')
    -- Pause is hidden (refactor 2026-12-06): with the Jobs panel gone a paused job
    -- could not be resumed from the UI, so only Cancel remains.
    ImGui.ProgressBar(ctx, frac or (-1 * ImGui.GetTime(ctx)), -90, 0, overlay)
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, job.kind == 'train' and 'Stop' or 'Cancel', 82) then cancel_job() end
    if job.kind == 'train' then
      tip('Stops now. It can still be resumed, from its last saved epoch (the epochs since are lost).')
    elseif job.rec then
      tip('Stops now and forgets the job: what is already done goes into the project, the rest is not made.')
    end
  elseif S.msg then
    ImGui.PushTextWrapPos(ctx, 0)
    ImGui.TextColored(ctx, S.msg_col or COL.DIM, S.msg)
    ImGui.PopTextWrapPos(ctx)
  end
end

------------------------------------------------------------------------------
-- Main loop

local function frame()
  poll_job()
  if S.after_job and not busy() and not remote.checking() then
    local f = S.after_job
    S.after_job = nil
    f()
  end
  step_prep()
  ui.push({ docked = S.docked })
  ImGui.SetNextWindowSize(ctx, 640, 720, ImGui.Cond_FirstUseEver)
  local visible, open = ImGui.Begin(ctx, 'Artificial Voice Tool', true, ImGui.WindowFlags_NoCollapse)
  if visible then
    S.docked = ImGui.IsWindowDocked(ctx)
    draw_panel_bar()
    ImGui.Spacing(ctx)
    local footer = status_bar_shown() and (ImGui.GetFrameHeightWithSpacing(ctx) * (cfg.remote_enabled and 3 or 2) + 8) or 0
    if LIST.OLD_PANELS[cfg.panel] then set_cfg('panel', LIST.OLD_PANELS[cfg.panel]) end
    if ImGui.BeginChild(ctx, 'content', 0, -footer) then
      local draw = P[cfg.panel]
      if not (draw and (cfg.panel == 'settings' or cfg.panel == 'generate' or cfg.panel == 'voices' or cfg.panel == 'convert' or cfg.panel == 'classic')) then draw = P.generate end
      draw()
      ImGui.EndChild(ctx)
    end
    draw_status_bar()
    ImGui.End(ctx)
  end
  ui.pop()
  return open
end

local cleaned = false
local function cleanup()
  if cleaned then return end
  cleaned = true
  -- A preparation is dropped with what it wrote. A generation or conversion
  -- still running is stopped and stays in Jobs, to resume next time (what it made
  -- goes into its project then); a transcription is stopped.
  -- An installation or a training goes on (their results stay on disk: the
  -- environment; the voice, imported from Train > Trainings in Applio); their
  -- job folder stays in jobs/.
  abort_prep()
  if job_running() and job.rec then cancel_job(nil, true)
  elseif job_running() and job.kind ~= 'install' and job.kind ~= 'train' then cancel_job() end
end

local function loop()
  local ok, open = xpcall(frame, debug.traceback)
  if not ok then
    reaper.ShowConsoleMsg('\n' .. TITLE .. ' stopped on an error:\n' .. tostring(open) .. '\n')
    cleanup()
    return
  end
  if open then reaper.defer(loop) else cleanup() end
end

math.randomseed(math.floor(reaper.time_precise() * 1000) % 0x7fffffff)
load_voices()
load_refs()
load_ov_voices()
reaper.atexit(cleanup)
reaper.defer(loop)
