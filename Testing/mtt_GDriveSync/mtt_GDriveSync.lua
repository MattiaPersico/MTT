-- @description mtt_GDriveSync - On-demand one-way sync from a Google Drive folder into a local project subfolder via rclone
-- @author mattia
-- @about
--   Pulls new and updated tracks from a shared Google Drive folder into a local
--   folder using rclone (one-way copy: never deletes local files, never writes
--   to Google Drive). Shows a live progress bar with per-file progress, speed,
--   and ETA. When an already-downloaded file is updated on Drive, the previous
--   local version is preserved with an _OLD_<timestamp> suffix while the new
--   file takes its original path, and the UI highlights all updated tracks.

if not reaper.APIExists('ImGui_GetBuiltinPath') then
  reaper.MB('ReaImGui is required (install via ReaPack: ReaTeam Extensions).', 'MTT GDrive Sync', 0)
  return
end

local TITLE       = 'MTT GDrive Sync'
local EXT_GLOBAL  = 'mtt_GDriveSync'
local EXT_PROJ    = 'mtt_GDriveSync'
local SEP         = reaper.GetOS():find('Win') and '\\' or '/'
local IS_MAC      = reaper.GetOS():find('OSX') ~= nil or reaper.GetOS():find('macOS') ~= nil
local POLL_DT     = 0.12
local MAX_WAIT_S  = 3600

local ctx = reaper.ImGui_CreateContext(TITLE, reaper.ImGui_ConfigFlags_DockingEnable())

package.path = reaper.ImGui_GetBuiltinPath() .. '/?.lua;' .. package.path
local ImGui = require 'imgui' '0.10'
local UI
do
  local dir = debug.getinfo(1, 'S').source:match([[^@?(.*[\/])[^\/]-$]])
  for _ = 0, 3 do
    for _, p in ipairs({ dir .. 'mtt_ui.lua', dir .. 'Lib/mtt_ui.lua' }) do
      if not UI and reaper.file_exists(p) then UI = dofile(p) end
    end
    dir = dir .. '../'
  end
end
if not UI then
  reaper.MB('mtt_ui.lua is missing: reinstall the script.', TITLE, 0)
  return
end

local ui = UI.new(ImGui, ctx)
local _, FLT_MAX = ImGui.NumericLimits_Float()
local ui_docked = false

-- ============================================================================
-- Pure-Lua helpers (string, path, formatting, minimal JSON decoder)
-- ============================================================================

local function trim(s)
  return (tostring(s or ''):gsub('^%s+', ''):gsub('%s+$', ''))
end

local function strip_trailing_sep(p)
  p = trim(p)
  while #p > 1 and (p:sub(-1) == '/' or p:sub(-1) == '\\') do
    p = p:sub(1, -2)
  end
  return p
end

local function dirname(p)
  p = strip_trailing_sep(p)
  local parent = p:match('^(.*)[/\\][^/\\]+$')
  if parent == '' then return '/' end
  return parent
end

local function sh_quote(s)
  return "'" .. tostring(s or ''):gsub("'", "'\\''") .. "'"
end

local function sanitize_tag(s)
  local clean = trim(s):gsub('[^%w_%-]', '')
  if clean == '' then return 'OLD' end
  return clean
end

local function fmt_bytes(b)
  b = tonumber(b) or 0
  if b < 0 then return '?' end
  local units = { 'B', 'KB', 'MB', 'GB', 'TB' }
  local u = 1
  while b >= 1024 and u < #units do
    b = b / 1024
    u = u + 1
  end
  if u == 1 then return string.format('%d %s', math.floor(b + 0.5), units[u]) end
  if b >= 100 then return string.format('%.0f %s', b, units[u]) end
  return string.format('%.1f %s', b, units[u])
end

local function fmt_duration(sec)
  sec = tonumber(sec)
  if not sec or sec < 0 or sec ~= sec or sec == math.huge then return '--:--' end
  local total = math.floor(sec + 0.5)
  local h = math.floor(total / 3600)
  local m = math.floor((total % 3600) / 60)
  local s = total % 60
  if h > 0 then
    return string.format('%d:%02d:%02d', h, m, s)
  end
  return string.format('%02d:%02d', m, s)
end

-- Extract Google Drive folder ID from a Drive URL or bare folder ID,
-- or resolve a remote:path string.
local function parse_gdrive_target(raw, remote_name)
  local s = trim(raw)
  local rem = trim(remote_name):gsub(':+$', '')
  if s == '' then return nil, 'Google Drive folder URL, ID, or path is empty.' end
  if rem == '' then return nil, 'rclone remote name is empty.' end

  -- Match Drive folder URLs:
  --   https://drive.google.com/drive/folders/<ID>?...
  --   https://drive.google.com/drive/u/0/folders/<ID>
  --   https://drive.google.com/open?id=<ID>
  local id = s:match('drive%.google%.com/.-/folders/([%w_%-]+)')
    or s:match('drive%.google%.com/open%?.-id=([%w_%-]+)')
    or s:match('[?&]id=([%w_%-]+)')
  if id then
    return { mode = 'id', id = id, src = rem .. ':', label = 'Folder ID: ' .. id }
  end

  -- Explicit remote:path (e.g. gdrive:ProjectMemory/Music)
  if s:find(':', 1, true) and not s:find('^https?://') then
    return { mode = 'path', src = s, label = 'Remote path: ' .. s }
  end

  -- Bare Google Drive folder ID (no slashes, >= 15 URL-safe chars)
  if not s:find('[/\\:]') and #s >= 15 and s:match('^[%w_%-]+$') then
    return { mode = 'id', id = s, src = rem .. ':', label = 'Folder ID: ' .. s }
  end

  -- Relative path on the configured remote
  local clean_path = s:gsub('^/+', '')
  return { mode = 'path', src = rem .. ':' .. clean_path, label = 'Remote path: ' .. rem .. ':' .. clean_path }
end

-- Given a backed-up relative path like "Combat/Boss_OLD_20261228_114500.wav"
-- and the suffix "_OLD_20261228_114500", recover "Combat/Boss.wav".
local function original_path_from_backup(backup_rel, suffix)
  if not suffix or suffix == '' then return backup_rel end
  local dir, file = backup_rel:match('^(.*[/\\])([^/\\]+)$')
  if not dir then
    dir, file = '', backup_rel
  end
  local stem, ext = file:match('^(.*)(%.[^%.]+)$')
  if stem and #stem >= #suffix and stem:sub(-#suffix) == suffix then
    return dir .. stem:sub(1, -#suffix - 1) .. ext
  end
  if #file >= #suffix and file:sub(-#suffix) == suffix then
    return dir .. file:sub(1, -#suffix - 1)
  end
  return backup_rel
end

-- Minimal strict JSON decoder (Lua 5.4, no external dependencies) for rclone --use-json-log.
local function json_decode(str)
  if type(str) ~= 'string' or str == '' then return nil end
  local pos = 1
  local len = #str

  local function skip_ws()
    local _, e = str:find('^[ \t\r\n]+', pos)
    if e then pos = e + 1 end
  end

  local parse_value

  local function parse_string()
    pos = pos + 1 -- skip opening quote
    local out = {}
    while pos <= len do
      local c = str:sub(pos, pos)
      if c == '"' then
        pos = pos + 1
        return table.concat(out)
      elseif c == '\\' then
        pos = pos + 1
        local esc = str:sub(pos, pos)
        if esc == '"' or esc == '\\' or esc == '/' then
          out[#out + 1] = esc
        elseif esc == 'b' then out[#out + 1] = '\b'
        elseif esc == 'f' then out[#out + 1] = '\f'
        elseif esc == 'n' then out[#out + 1] = '\n'
        elseif esc == 'r' then out[#out + 1] = '\r'
        elseif esc == 't' then out[#out + 1] = '\t'
        elseif esc == 'u' then
          local hex = str:sub(pos + 1, pos + 4)
          local cp = tonumber(hex, 16)
          if cp then
            pos = pos + 4
            if cp >= 0xD800 and cp <= 0xDBFF and str:sub(pos + 1, pos + 2) == '\\u' then
              local hex2 = str:sub(pos + 3, pos + 6)
              local cp2 = tonumber(hex2, 16)
              if cp2 and cp2 >= 0xDC00 and cp2 <= 0xDFFF then
                cp = 0x10000 + ((cp - 0xD800) << 10) + (cp2 - 0xDC00)
                pos = pos + 6
              end
            end
            out[#out + 1] = utf8.char(cp)
          end
        else
          out[#out + 1] = esc
        end
        pos = pos + 1
      else
        local s_end = str:find('["\\]', pos)
        if not s_end then return nil end
        out[#out + 1] = str:sub(pos, s_end - 1)
        pos = s_end
      end
    end
    return nil
  end

  local function parse_number()
    local s, e = str:find('^-?%d+%.?%d*[eE]?[+-]?%d*', pos)
    if not s then return nil end
    local n = tonumber(str:sub(s, e))
    pos = e + 1
    return n
  end

  local function parse_array()
    pos = pos + 1
    local arr = {}
    skip_ws()
    if str:sub(pos, pos) == ']' then
      pos = pos + 1
      return arr
    end
    while pos <= len do
      local v, ok = parse_value()
      if not ok then return nil end
      arr[#arr + 1] = v
      skip_ws()
      local c = str:sub(pos, pos)
      if c == ']' then
        pos = pos + 1
        return arr
      elseif c == ',' then
        pos = pos + 1
      else
        return nil
      end
    end
    return nil
  end

  local function parse_object()
    pos = pos + 1
    local obj = {}
    skip_ws()
    if str:sub(pos, pos) == '}' then
      pos = pos + 1
      return obj
    end
    while pos <= len do
      skip_ws()
      if str:sub(pos, pos) ~= '"' then return nil end
      local k = parse_string()
      if k == nil then return nil end
      skip_ws()
      if str:sub(pos, pos) ~= ':' then return nil end
      pos = pos + 1
      local v, ok = parse_value()
      if not ok then return nil end
      obj[k] = v
      skip_ws()
      local c = str:sub(pos, pos)
      if c == '}' then
        pos = pos + 1
        return obj
      elseif c == ',' then
        pos = pos + 1
      else
        return nil
      end
    end
    return nil
  end

  parse_value = function()
    skip_ws()
    local c = str:sub(pos, pos)
    if c == '"' then
      local v = parse_string()
      return v, v ~= nil
    elseif c == '{' then
      local v = parse_object()
      return v, v ~= nil
    elseif c == '[' then
      local v = parse_array()
      return v, v ~= nil
    elseif c == 't' and str:sub(pos, pos + 3) == 'true' then
      pos = pos + 4
      return true, true
    elseif c == 'f' and str:sub(pos, pos + 4) == 'false' then
      pos = pos + 5
      return false, true
    elseif c == 'n' and str:sub(pos, pos + 3) == 'null' then
      pos = pos + 4
      return nil, true
    elseif c == '-' or (c >= '0' and c <= '9') then
      local v = parse_number()
      return v, v ~= nil
    end
    return nil, false
  end

  local val, ok = parse_value()
  if not ok then return nil end
  return val
end

-- ============================================================================
-- File I/O helpers
-- ============================================================================

local function read_all(path)
  local f = io.open(path, 'rb')
  if not f then return nil end
  local data = f:read('*a')
  f:close()
  return data
end

local function write_all(path, content)
  local f = io.open(path, 'wb')
  if not f then return false end
  f:write(content)
  f:close()
  return true
end

local function temp_dir()
  local d = os.getenv('TMPDIR') or os.getenv('TEMP') or os.getenv('TMP') or '/tmp'
  return strip_trailing_sep(d)
end

local function detect_rclone_bin()
  local candidates = {
    '/opt/homebrew/bin/rclone',
    '/usr/local/bin/rclone',
    '/usr/bin/rclone',
  }
  for _, p in ipairs(candidates) do
    if reaper.file_exists(p) then return p end
  end
  return '/opt/homebrew/bin/rclone'
end

local function get_project_root()
  local _, proj_fn = reaper.EnumProjects(-1)
  if proj_fn and proj_fn ~= '' then
    local d = dirname(proj_fn)
    if d and d ~= '' then return d end
  end
  local rec_dir = reaper.GetProjectPathEx(0)
  if rec_dir and rec_dir ~= '' then
    return strip_trailing_sep(rec_dir)
  end
  return ''
end

local function resolve_local_dir(raw)
  local p = strip_trailing_sep(raw)
  if p == '' then return '' end
  if p:sub(1, 2) == '~/' then
    local home = os.getenv('HOME') or ''
    if home ~= '' then return strip_trailing_sep(home) .. p:sub(2) end
  end
  if p:sub(1, 1) == '/' or p:match('^%a:[/\\]') then
    return p
  end
  local root = get_project_root()
  if root ~= '' then
    return root .. SEP .. p
  end
  return p
end

local function open_in_finder(path, reveal_file)
  if not path or path == '' then return end
  if IS_MAC then
    local flag = reveal_file and '-R ' or ''
    reaper.ExecProcess('/usr/bin/open ' .. flag .. sh_quote(path), -2)
  else
    local target = reveal_file and (dirname(path) or path) or path
    reaper.ExecProcess('/usr/bin/xdg-open ' .. sh_quote(target), -2)
  end
end

-- ============================================================================
-- Persistent settings (project-level for folders, global for rclone & options)
-- ============================================================================

local cfg = {
  rclone_bin       = '',
  remote_name      = 'gdrive',
  gdrive_target    = '',
  local_folder     = '',
  old_tag          = 'OLD',
  old_in_subfolder = false,
  audio_only       = false,
  shared_with_me   = false,
  auto_sync_open   = false,
}

local function load_settings()
  local saved_bin = reaper.GetExtState(EXT_GLOBAL, 'rclone_bin')
  cfg.rclone_bin = (saved_bin ~= '' and saved_bin) or detect_rclone_bin()

  local saved_remote = reaper.GetExtState(EXT_GLOBAL, 'remote_name')
  cfg.remote_name = (saved_remote ~= '' and saved_remote) or 'gdrive'

  local saved_tag = reaper.GetExtState(EXT_GLOBAL, 'old_tag')
  cfg.old_tag = (saved_tag ~= '' and saved_tag) or 'OLD'

  cfg.old_in_subfolder = reaper.GetExtState(EXT_GLOBAL, 'old_in_subfolder') == '1'
  cfg.audio_only       = reaper.GetExtState(EXT_GLOBAL, 'audio_only') == '1'
  cfg.shared_with_me   = reaper.GetExtState(EXT_GLOBAL, 'shared_with_me') == '1'
  cfg.auto_sync_open   = reaper.GetExtState(EXT_GLOBAL, 'auto_sync_open') == '1'

  local ok1, proj_gdrive = reaper.GetProjExtState(0, EXT_PROJ, 'gdrive_target')
  local ok2, proj_local  = reaper.GetProjExtState(0, EXT_PROJ, 'local_folder')
  local ok3, proj_remote = reaper.GetProjExtState(0, EXT_PROJ, 'remote_name')
  local ok4, proj_tag    = reaper.GetProjExtState(0, EXT_PROJ, 'old_tag')

  if ok1 == 1 and proj_gdrive ~= '' then
    cfg.gdrive_target = proj_gdrive
  else
    cfg.gdrive_target = reaper.GetExtState(EXT_GLOBAL, 'last_gdrive_target')
  end
  if ok2 == 1 and proj_local ~= '' then
    cfg.local_folder = proj_local
  else
    cfg.local_folder = reaper.GetExtState(EXT_GLOBAL, 'last_local_folder')
  end
  if ok3 == 1 and proj_remote ~= '' then cfg.remote_name = proj_remote end
  if ok4 == 1 and proj_tag ~= '' then cfg.old_tag = proj_tag end
end

local function save_settings()
  reaper.SetExtState(EXT_GLOBAL, 'rclone_bin', cfg.rclone_bin, true)
  reaper.SetExtState(EXT_GLOBAL, 'remote_name', cfg.remote_name, true)
  reaper.SetExtState(EXT_GLOBAL, 'old_tag', cfg.old_tag, true)
  reaper.SetExtState(EXT_GLOBAL, 'old_in_subfolder', cfg.old_in_subfolder and '1' or '0', true)
  reaper.SetExtState(EXT_GLOBAL, 'audio_only', cfg.audio_only and '1' or '0', true)
  reaper.SetExtState(EXT_GLOBAL, 'shared_with_me', cfg.shared_with_me and '1' or '0', true)
  reaper.SetExtState(EXT_GLOBAL, 'auto_sync_open', cfg.auto_sync_open and '1' or '0', true)
  reaper.SetExtState(EXT_GLOBAL, 'last_gdrive_target', cfg.gdrive_target, true)
  reaper.SetExtState(EXT_GLOBAL, 'last_local_folder', cfg.local_folder, true)

  reaper.SetProjExtState(0, EXT_PROJ, 'gdrive_target', cfg.gdrive_target)
  reaper.SetProjExtState(0, EXT_PROJ, 'local_folder', cfg.local_folder)
  reaper.SetProjExtState(0, EXT_PROJ, 'remote_name', cfg.remote_name)
  reaper.SetProjExtState(0, EXT_PROJ, 'old_tag', cfg.old_tag)
end

-- ============================================================================
-- rclone environment probe (binary + configured remotes)
-- ============================================================================

local env_state = {
  rclone_ok = false,
  remotes   = {},
  checked   = false,
  message   = '',
}

local function check_rclone_env()
  env_state.checked = true
  env_state.remotes = {}
  env_state.rclone_ok = reaper.file_exists(cfg.rclone_bin)
  if not env_state.rclone_ok then
    env_state.message = 'rclone binary not found at: ' .. cfg.rclone_bin
    return
  end
  local out = reaper.ExecProcess(sh_quote(cfg.rclone_bin) .. ' listremotes', 4000)
  if not out then
    env_state.message = 'Failed to run rclone listremotes.'
    return
  end
  local code_line, rest = out:match('^([^\r\n]*)\r?\n?(.*)$')
  local code = tonumber(code_line)
  if code ~= 0 then
    env_state.message = 'rclone listremotes returned exit code ' .. tostring(code)
    return
  end
  for line in (rest or ''):gmatch('[^\r\n]+') do
    local r = trim(line):gsub(':+$', '')
    if r ~= '' then env_state.remotes[#env_state.remotes + 1] = r end
  end
  if #env_state.remotes == 0 then
    env_state.message = 'No rclone remote configured yet.'
  else
    -- If current remote isn't in the list, default to the first detected remote.
    local found = false
    for _, r in ipairs(env_state.remotes) do
      if r == trim(cfg.remote_name):gsub(':+$', '') then found = true; break end
    end
    if not found then
      cfg.remote_name = env_state.remotes[1]
      save_settings()
    end
    env_state.message = 'rclone ready (' .. table.concat(env_state.remotes, ', ') .. ')'
  end
end

-- ============================================================================
-- Background sync job management (non-blocking ExecProcess + JSON log tail)
-- ============================================================================

local job = nil
local last_result = nil

local function make_job_files(base)
  return {
    script  = base .. '.sh',
    pid     = base .. '.pid',
    done    = base .. '.done',
    log     = base .. '.log',
    err     = base .. '.err',
    updated = base .. '.updated',
    cancel  = base .. '.cancel',
  }
end

local function remove_job_files(files)
  if not files then return end
  for _, p in pairs(files) do
    os.remove(p)
  end
end

local function stop_job_process(files)
  if not files then return end
  local pid = tonumber((read_all(files.pid) or ''):match('%d+') or '')
  if pid and pid > 1 then
    reaper.ExecProcess('/bin/kill ' .. pid, -2)
  end
end

local function build_runner_script(opts)
  local q = {}
  for k, v in pairs(opts.files) do q[k] = sh_quote(v) end

  local args = {
    sh_quote(opts.rclone_bin),
    'copy',
    sh_quote(opts.target.src),
    sh_quote(opts.local_dir),
    '--use-json-log',
    '--log-level', 'INFO',
    '--stats', '0.3s',
    '--stats-log-level', 'NOTICE',
    '--log-file', q.log,
    '--filter', sh_quote('- .DS_Store'),
    '--filter', sh_quote('- Thumbs.db'),
    '--filter', sh_quote('- desktop.ini'),
    '--filter', sh_quote('- *.reapeaks'),
    '--filter', sh_quote('- *.rpp-bak'),
  }

  -- Drive-specific flags only when targeting a remote (keeps local dry-testing possible).
  if opts.target.src:find(':', 1, true) then
    args[#args + 1] = '--drive-skip-gdocs'
    if opts.target.mode == 'id' then
      args[#args + 1] = '--drive-root-folder-id'
      args[#args + 1] = sh_quote(opts.target.id)
    elseif opts.shared_with_me then
      args[#args + 1] = '--drive-shared-with-me'
    end
  end

  if opts.audio_only then
    args[#args + 1] = '--filter'
    args[#args + 1] = sh_quote('+ *.{wav,WAV,aif,AIF,aiff,AIFF,flac,FLAC,mp3,MP3,ogg,OGG,m4a,M4A}')
    args[#args + 1] = '--filter'
    args[#args + 1] = sh_quote('- *')
  end

  if opts.dry_run then
    args[#args + 1] = '--dry-run'
  else
    args[#args + 1] = '--backup-dir'
    args[#args + 1] = '"$BACKUP_DIR"'
    args[#args + 1] = '--suffix'
    args[#args + 1] = sh_quote(opts.suffix)
    args[#args + 1] = '--suffix-keep-extension'
  end

  local lines = {
    '#!/bin/sh',
    'LOCAL_DIR=' .. sh_quote(opts.local_dir),
    'mkdir -p "$LOCAL_DIR" || { echo 98 > ' .. q.done .. '; exit 98; }',
  }

  if not opts.dry_run then
    -- Put temporary backup dir beside LOCAL_DIR (same filesystem = instant atomic mv),
    -- falling back to TMPDIR if the parent directory is not writable.
    local parent = dirname(opts.local_dir)
    lines[#lines + 1] = 'BACKUP_DIR=' .. sh_quote((parent or temp_dir()) .. '/.mtt_gdrive_bak_' .. opts.job_id)
    lines[#lines + 1] = 'if ! mkdir -p "$BACKUP_DIR" 2>/dev/null; then'
    lines[#lines + 1] = '  BACKUP_DIR=' .. sh_quote(temp_dir() .. '/.mtt_gdrive_bak_' .. opts.job_id)
    lines[#lines + 1] = '  mkdir -p "$BACKUP_DIR" || { echo 97 > ' .. q.done .. '; exit 97; }'
    lines[#lines + 1] = 'fi'
  end

  lines[#lines + 1] = table.concat(args, ' ') .. ' > /dev/null 2> ' .. q.err .. ' &'
  lines[#lines + 1] = 'pid=$!'
  lines[#lines + 1] = 'echo $pid > ' .. q.pid
  lines[#lines + 1] = 'wait $pid'
  lines[#lines + 1] = 'rc=$?'

  if not opts.dry_run then
    -- Move every backed-up old version out of BACKUP_DIR into LOCAL_DIR (or LOCAL_DIR/_OLD)
    -- and record its relative path in updated file. Only empty dirs are removed via rmdir.
    local dest_root = opts.old_in_subfolder and '"$LOCAL_DIR/_OLD"' or '"$LOCAL_DIR"'
    lines[#lines + 1] = 'if [ -d "$BACKUP_DIR" ]; then'
    lines[#lines + 1] = '  find "$BACKUP_DIR" -type f | while IFS= read -r f; do'
    lines[#lines + 1] = '    rel=${f#"$BACKUP_DIR"/}'
    lines[#lines + 1] = '    dst=' .. dest_root .. '/"$rel"'
    lines[#lines + 1] = '    mkdir -p "$(dirname "$dst")"'
    lines[#lines + 1] = '    if mv -f "$f" "$dst"; then'
    lines[#lines + 1] = '      printf "%s\\n" "$rel" >> ' .. q.updated
    lines[#lines + 1] = '    fi'
    lines[#lines + 1] = '  done'
    lines[#lines + 1] = '  find "$BACKUP_DIR" -depth -type d -exec rmdir {} + 2>/dev/null || true'
    lines[#lines + 1] = 'fi'
  end

  lines[#lines + 1] = 'echo $rc > ' .. q.done
  lines[#lines + 1] = 'if [ -f ' .. q.cancel .. ' ]; then rm -f ' .. table.concat({
    q.script, q.pid, q.done, q.log, q.err, q.updated, q.cancel,
  }, ' ') .. '; fi'

  return table.concat(lines, '\n') .. '\n'
end

local function consume_log_lines(j)
  local f = io.open(j.files.log, 'rb')
  if not f then return end
  f:seek('set', j.log_offset)
  local chunk = f:read('*a')
  f:close()
  if not chunk or chunk == '' then return end

  local last_nl = chunk:match('^.*()\n')
  if not last_nl then return end
  local complete = chunk:sub(1, last_nl)
  j.log_offset = j.log_offset + last_nl

  for line in complete:gmatch('[^\r\n]+') do
    local entry = json_decode(line)
    if type(entry) == 'table' then
      if type(entry.stats) == 'table' then
        j.stats = entry.stats
      end
      if entry.level == 'error' or entry.level == 'critical' then
        local msg = entry.msg or 'Unknown error'
        if entry.object and entry.object ~= '' then
          msg = entry.object .. ': ' .. msg
        end
        j.errors[#j.errors + 1] = msg
      end
      if j.dry_run then
        if entry.skipped == 'copy' and entry.object and not j.seen_copied[entry.object] then
          j.seen_copied[entry.object] = true
          local full = j.local_dir .. SEP .. entry.object
          if reaper.file_exists(full) then
            j.preview_updated[#j.preview_updated + 1] = { path = entry.object, size = entry.size or 0 }
          else
            j.preview_new[#j.preview_new + 1] = { path = entry.object, size = entry.size or 0 }
          end
        end
      else
        if entry.object and type(entry.msg) == 'string' and entry.msg:match('^Copied %(') then
          if not j.seen_copied[entry.object] then
            j.seen_copied[entry.object] = true
            j.copied_list[#j.copied_list + 1] = { path = entry.object, size = entry.size or 0 }
          end
        end
      end
    end
  end
end

local function finish_job(j, cancelled, timed_out)
  j.finished = true
  consume_log_lines(j)

  local code = tonumber((read_all(j.files.done) or ''):match('%-?%d+') or '')
  local stderr_txt = trim(read_all(j.files.err) or '')
  local updated_raw = read_all(j.files.updated) or ''
  remove_job_files(j.files)

  local updated_list = {}
  local updated_active_set = {}
  if j.dry_run then
    for _, item in ipairs(j.preview_updated) do
      updated_list[#updated_list + 1] = {
        active = item.path,
        old    = '(will be renamed with ' .. j.suffix .. ')',
        size   = item.size,
      }
    end
  else
    for rel in updated_raw:gmatch('[^\r\n]+') do
      local bak_rel = trim(rel)
      if bak_rel ~= '' then
        local active_rel = original_path_from_backup(bak_rel, j.suffix)
        local display_old = j.old_in_subfolder and ('_OLD/' .. bak_rel) or bak_rel
        updated_active_set[active_rel] = true
        local sz = 0
        for _, c in ipairs(j.copied_list) do
          if c.path == active_rel then sz = c.size; break end
        end
        updated_list[#updated_list + 1] = {
          active = active_rel,
          old    = display_old,
          size   = sz,
        }
      end
    end
  end

  local added_list = {}
  if j.dry_run then
    added_list = j.preview_new
  else
    for _, c in ipairs(j.copied_list) do
      if not updated_active_set[c.path] then
        added_list[#added_list + 1] = c
      end
    end
  end

  local errors = j.errors
  if stderr_txt ~= '' and code ~= 0 and not cancelled then
    errors[#errors + 1] = stderr_txt
  end

  last_result = {
    dry_run   = j.dry_run,
    cancelled = cancelled or false,
    timed_out = timed_out or false,
    exit_code = code,
    elapsed   = reaper.time_precise() - j.t0,
    local_dir = j.local_dir,
    added     = added_list,
    updated   = updated_list,
    errors    = errors,
    stats     = j.stats,
    timestamp = os.date('%H:%M:%S'),
  }
  job = nil
end

local function start_sync(dry_run)
  if job then return end
  if reaper.GetOS():find('Win') then
    last_result = {
      dry_run = dry_run, exit_code = -1, elapsed = 0, local_dir = '',
      added = {}, updated = {}, errors = { 'Windows is not supported yet (runner uses /bin/sh).' },
      timestamp = os.date('%H:%M:%S'),
    }
    return
  end

  save_settings()
  if not reaper.file_exists(cfg.rclone_bin) then
    last_result = {
      dry_run = dry_run, exit_code = -1, elapsed = 0, local_dir = '',
      added = {}, updated = {},
      errors = { 'rclone not found at ' .. cfg.rclone_bin .. '. Install via Homebrew: brew install rclone' },
      timestamp = os.date('%H:%M:%S'),
    }
    return
  end

  local target, target_err = parse_gdrive_target(cfg.gdrive_target, cfg.remote_name)
  if not target then
    last_result = {
      dry_run = dry_run, exit_code = -1, elapsed = 0, local_dir = '',
      added = {}, updated = {}, errors = { target_err },
      timestamp = os.date('%H:%M:%S'),
    }
    return
  end

  local local_dir = resolve_local_dir(cfg.local_folder)
  if local_dir == '' then
    last_result = {
      dry_run = dry_run, exit_code = -1, elapsed = 0, local_dir = '',
      added = {}, updated = {}, errors = { 'Local target folder is empty.' },
      timestamp = os.date('%H:%M:%S'),
    }
    return
  end

  local ts = os.date('%Y%m%d_%H%M%S')
  local tag = sanitize_tag(cfg.old_tag)
  local suffix = '_' .. tag .. '_' .. ts
  local job_id = ts .. '_' .. string.format('%06x', math.random(0, 0xffffff))
  local files = make_job_files(temp_dir() .. '/mtt_gdrive_' .. job_id)

  local script_src = build_runner_script({
    rclone_bin       = cfg.rclone_bin,
    target           = target,
    local_dir        = local_dir,
    suffix           = suffix,
    job_id           = job_id,
    files            = files,
    dry_run          = dry_run,
    audio_only       = cfg.audio_only,
    shared_with_me   = cfg.shared_with_me,
    old_in_subfolder = cfg.old_in_subfolder,
  })

  if not write_all(files.script, script_src) then
    last_result = {
      dry_run = dry_run, exit_code = -1, elapsed = 0, local_dir = local_dir,
      added = {}, updated = {}, errors = { 'Cannot write temporary runner script: ' .. files.script },
      timestamp = os.date('%H:%M:%S'),
    }
    return
  end

  last_result = nil
  job = {
    files            = files,
    t0               = reaper.time_precise(),
    last_poll        = 0,
    log_offset       = 0,
    dry_run          = dry_run,
    local_dir        = local_dir,
    suffix           = suffix,
    old_in_subfolder = cfg.old_in_subfolder,
    finished         = false,
    stats            = nil,
    copied_list      = {},
    seen_copied      = {},
    preview_new      = {},
    preview_updated  = {},
    errors           = {},
  }

  reaper.ExecProcess('/bin/sh ' .. sh_quote(files.script), -2)
end

local function cancel_sync()
  if not job or job.finished then return end
  write_all(job.files.cancel, '')
  stop_job_process(job.files)
  finish_job(job, true, false)
end

local function poll_job()
  if not job or job.finished then return end
  local now = reaper.time_precise()
  if now - job.last_poll < POLL_DT then return end
  job.last_poll = now

  consume_log_lines(job)

  if tonumber((read_all(job.files.done) or ''):match('%-?%d+') or '') then
    finish_job(job, false, false)
    return
  end

  if now - job.t0 > MAX_WAIT_S then
    write_all(job.files.cancel, '')
    stop_job_process(job.files)
    job.errors[#job.errors + 1] = 'Sync exceeded timeout (' .. MAX_WAIT_S .. ' s) and was stopped.'
    finish_job(job, false, true)
  end
end

local function on_exit()
  if job and not job.finished then
    write_all(job.files.cancel, '')
    stop_job_process(job.files)
  end
end

-- ============================================================================
-- UI rendering
-- ============================================================================

local copy_feedback_until = 0

local function draw_setup_banner()
  if env_state.rclone_ok and #env_state.remotes > 0 then return end

  local col = env_state.rclone_ok and ui.COL.WARN or ui.COL.ERR
  if not env_state.rclone_ok then
    ImGui.TextColored(ctx, col, 'rclone not found at: ' .. cfg.rclone_bin)
    ImGui.TextWrapped(ctx, 'Install it in Terminal with: brew install rclone')
  else
    ImGui.TextColored(ctx, col, 'Google Drive remote not connected yet.')
    ImGui.TextWrapped(ctx, 'Run this one-liner in Terminal once to sign in (read-only access):')
    local cmd = 'rclone config create gdrive drive scope=drive.readonly'
    ImGui.TextColored(ctx, ui.COL.ACCENT, cmd)
    if ImGui.SmallButton(ctx, 'Copy Terminal command') then
      ImGui.SetClipboardText(ctx, cmd)
      copy_feedback_until = reaper.time_precise() + 2.0
    end
    ImGui.SameLine(ctx)
    if ImGui.SmallButton(ctx, 'Recheck remotes') then
      check_rclone_env()
    end
    if reaper.time_precise() < copy_feedback_until then
      ImGui.SameLine(ctx)
      ImGui.TextColored(ctx, ui.COL.OK, 'Copied!')
    end
  end
  ImGui.Separator(ctx)
end

local function draw_config_section()
  local is_configured = trim(cfg.gdrive_target) ~= '' and trim(cfg.local_folder) ~= ''
  local flags = is_configured and 0 or ImGui.TreeNodeFlags_DefaultOpen
  if not ImGui.CollapsingHeader(ctx, 'Configuration', nil, flags) then return end

  local running = job ~= nil
  ImGui.BeginDisabled(ctx, running)

  local avail_w = ImGui.GetContentRegionAvail(ctx)
  local label_w = 130
  local btn_w = ui.button_width('Browse...')
  local proj_w = ui.button_width('Project Root')

  -- Google Drive URL / ID / path
  ImGui.Text(ctx, 'GDrive URL / ID')
  ImGui.SameLine(ctx, label_w)
  ImGui.SetNextItemWidth(ctx, math.max(120, avail_w - label_w))
  local ch_gd, new_gd = ImGui.InputText(ctx, '##gdrive_target', cfg.gdrive_target)
  if ch_gd then
    cfg.gdrive_target = new_gd
    save_settings()
  end
  ui.tip('Paste the shared Google Drive folder URL, its folder ID, or a remote path (e.g. ProjectMemory/Music).')

  local parsed, parse_err = parse_gdrive_target(cfg.gdrive_target, cfg.remote_name)
  if trim(cfg.gdrive_target) ~= '' then
    ImGui.Dummy(ctx, label_w - 8, 0)
    ImGui.SameLine(ctx, label_w)
    if parsed then
      ImGui.TextColored(ctx, ui.COL.DIM, parsed.label)
    else
      ImGui.TextColored(ctx, ui.COL.ERR, parse_err)
    end
  end

  -- Local Target Folder
  local has_browse = reaper.APIExists('JS_Dialog_BrowseForFolder')
  ImGui.Text(ctx, 'Local Folder')
  ImGui.SameLine(ctx, label_w)
  local input_w = math.max(100, avail_w - label_w - btn_w - proj_w - 2 * UI.ITEM_SPACING_X)
  ImGui.SetNextItemWidth(ctx, input_w)
  local ch_loc, new_loc = ImGui.InputText(ctx, '##local_folder', cfg.local_folder)
  if ch_loc then
    cfg.local_folder = new_loc
    save_settings()
  end
  ui.tip('Absolute path, or subfolder name relative to the current REAPER project root.')

  ImGui.SameLine(ctx)
  ImGui.BeginDisabled(ctx, not has_browse)
  if ImGui.Button(ctx, 'Browse...', btn_w) then
    local start_dir = resolve_local_dir(cfg.local_folder)
    if start_dir == '' then start_dir = get_project_root() end
    local ok, picked = reaper.JS_Dialog_BrowseForFolder('Choose local music sync folder', start_dir)
    if ok == 1 and picked and picked ~= '' then
      cfg.local_folder = strip_trailing_sep(picked)
      save_settings()
    end
  end
  ImGui.EndDisabled(ctx)
  if not has_browse then
    ui.tip('Requires js_ReaScriptAPI (ReaPack) for native folder picker; type or paste the path instead.')
  end

  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, 'Project Root', proj_w) then
    local root = get_project_root()
    if root ~= '' then
      cfg.local_folder = root .. SEP .. 'Music_GDrive'
      save_settings()
    end
  end
  ui.tip('Set path to <current REAPER project folder>/Music_GDrive.')

  local resolved_local = resolve_local_dir(cfg.local_folder)
  if resolved_local ~= '' and resolved_local ~= trim(cfg.local_folder) then
    ImGui.Dummy(ctx, label_w - 8, 0)
    ImGui.SameLine(ctx, label_w)
    ImGui.TextColored(ctx, ui.COL.DIM, 'Resolved: ' .. resolved_local)
  end

  -- Row: Remote name + Old version tag
  ImGui.Text(ctx, 'rclone Remote')
  ImGui.SameLine(ctx, label_w)
  ImGui.SetNextItemWidth(ctx, 130)
  local ch_rem, new_rem = ImGui.InputText(ctx, '##remote_name', cfg.remote_name)
  if ch_rem then
    cfg.remote_name = new_rem
    save_settings()
  end
  ui.tip('Name of your rclone Google Drive remote (default: gdrive).')

  ImGui.SameLine(ctx)
  ImGui.Text(ctx, '  Old Tag:')
  ImGui.SameLine(ctx)
  ImGui.SetNextItemWidth(ctx, 90)
  local ch_tag, new_tag = ImGui.InputText(ctx, '##old_tag', cfg.old_tag)
  if ch_tag then
    cfg.old_tag = new_tag
    save_settings()
  end
  ui.tip('Suffix tag for superseded tracks: e.g. Track_' .. sanitize_tag(cfg.old_tag) .. '_YYYYMMDD_HHMMSS.wav')

  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, 'Refresh Remotes') then
    check_rclone_env()
  end

  -- Checkboxes
  local ch_sub, v_sub = ImGui.Checkbox(ctx, 'Put _OLD files into _OLD/ subfolder', cfg.old_in_subfolder)
  if ch_sub then cfg.old_in_subfolder = v_sub; save_settings() end
  ui.tip('Unchecked (default): keeps Track_OLD_<date>.wav right next to the updated Track.wav.')

  ImGui.SameLine(ctx)
  local ch_aud, v_aud = ImGui.Checkbox(ctx, 'Audio files only', cfg.audio_only)
  if ch_aud then cfg.audio_only = v_aud; save_settings() end
  ui.tip('Sync only .wav, .aif, .aiff, .flac, .mp3, .ogg, .m4a (skip notes/PDFs/MIDI).')

  local ch_auto, v_auto = ImGui.Checkbox(ctx, 'Auto-start sync when script opens', cfg.auto_sync_open)
  if ch_auto then cfg.auto_sync_open = v_auto; save_settings() end

  if parsed and parsed.mode == 'path' then
    ImGui.SameLine(ctx)
    local ch_swm, v_swm = ImGui.Checkbox(ctx, 'Shared with me (path mode)', cfg.shared_with_me)
    if ch_swm then cfg.shared_with_me = v_swm; save_settings() end
    ui.tip('Enable when using a folder path from "Shared with me" instead of a Drive URL/ID.')
  end

  ImGui.EndDisabled(ctx)
  ui.bg_setting({ label = 'Custom docked background' })
  ImGui.Separator(ctx)
end

local function draw_action_bar()
  local running = job ~= nil
  local can_start = (not running) and env_state.rclone_ok
    and trim(cfg.gdrive_target) ~= '' and trim(cfg.local_folder) ~= ''

  ImGui.BeginDisabled(ctx, not can_start)
  if ui.accent_button('Sync Now', 110) then
    start_sync(false)
  end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, 'Preview (Dry Run)') then
    start_sync(true)
  end
  ImGui.EndDisabled(ctx)

  ImGui.SameLine(ctx)
  ImGui.BeginDisabled(ctx, not running)
  if ImGui.Button(ctx, 'Cancel') then
    cancel_sync()
  end
  ImGui.EndDisabled(ctx)

  local resolved = resolve_local_dir(cfg.local_folder)
  local open_w = ui.button_width('Open Folder')
  ImGui.SameLine(ctx)
  ui.align_right(open_w)
  ImGui.BeginDisabled(ctx, resolved == '')
  if ImGui.Button(ctx, 'Open Folder', open_w) then
    open_in_finder(resolved, false)
  end
  ImGui.EndDisabled(ctx)
end

local function draw_live_progress()
  if not job then return end

  ImGui.Spacing(ctx)
  local elapsed = reaper.time_precise() - job.t0
  local st = job.stats
  local mode_label = job.dry_run and 'Checking Google Drive (Dry Run)...' or 'Syncing from Google Drive...'

  if not st or ((st.totalBytes or 0) == 0 and (st.totalTransfers or 0) == 0) then
    local listed = st and st.listed or 0
    local checks = st and st.checks or 0
    local overlay = listed > 0
      and string.format('%s  (%d listed, %d checked)', mode_label, listed, checks)
      or mode_label
    ImGui.ProgressBar(ctx, -1.0 * ImGui.GetTime(ctx), -1, 0, overlay)
    ImGui.TextColored(ctx, ui.COL.DIM, 'Elapsed: ' .. fmt_duration(elapsed))
    return
  end

  local bytes       = tonumber(st.bytes) or 0
  local total_bytes = tonumber(st.totalBytes) or 0
  local done_files  = tonumber(st.transfers) or 0
  local total_files = tonumber(st.totalTransfers) or 0
  local speed       = tonumber(st.speed) or 0
  local eta         = tonumber(st.eta)

  -- Fallback instantaneous speed from active transfers during the first second.
  local active = type(st.transferring) == 'table' and st.transferring or {}
  if speed <= 0 and #active > 0 then
    for _, t in ipairs(active) do
      speed = speed + (tonumber(t.speed) or 0)
    end
  end

  local frac = 0
  if total_bytes > 0 then
    frac = math.max(0, math.min(1, bytes / total_bytes))
  elseif total_files > 0 then
    frac = math.max(0, math.min(1, done_files / total_files))
  end

  local pct = math.floor(frac * 100 + 0.5)
  local overlay = string.format(
    '%d%%  —  %s / %s  (%d / %d files)',
    pct, fmt_bytes(bytes), fmt_bytes(total_bytes), done_files, total_files
  )
  ImGui.ProgressBar(ctx, frac, -1, 0, overlay)

  local speed_str = speed > 0 and (fmt_bytes(speed) .. '/s') or '--'
  local eta_str = eta and fmt_duration(eta) or '--:--'
  ImGui.TextColored(ctx, ui.COL.DIM, string.format(
    'Speed: %s   |   ETA: %s   |   Elapsed: %s',
    speed_str, eta_str, fmt_duration(elapsed)
  ))

  if #active > 0 then
    ImGui.Spacing(ctx)
    ImGui.Text(ctx, 'Downloading now:')
    for i, tr in ipairs(active) do
      ImGui.PushID(ctx, i)
      local t_bytes = tonumber(tr.bytes) or 0
      local t_size  = tonumber(tr.size) or 0
      local t_frac  = t_size > 0 and math.max(0, math.min(1, t_bytes / t_size))
        or ((tonumber(tr.percentage) or 0) / 100)
      local t_pct   = math.floor(t_frac * 100 + 0.5)
      local t_eta   = tonumber(tr.eta)
      local t_name  = tostring(tr.name or '...')
      local t_over  = string.format('%d%%  (%s / %s%s)',
        t_pct, fmt_bytes(t_bytes), fmt_bytes(t_size),
        t_eta and (', ETA ' .. fmt_duration(t_eta)) or '')

      ImGui.TextColored(ctx, ui.COL.ACCENT, t_name)
      ImGui.ProgressBar(ctx, t_frac, -1, 16, t_over)
      ImGui.PopID(ctx)
    end
  end
end

local function draw_results()
  if job or not last_result then return end
  local r = last_result

  ImGui.Spacing(ctx)
  ImGui.Separator(ctx)
  ImGui.Spacing(ctx)

  -- Status summary banner
  local prefix = r.dry_run and '[Preview] ' or ''
  if r.cancelled then
    ImGui.TextColored(ctx, ui.COL.WARN, prefix .. 'Sync cancelled at ' .. r.timestamp
      .. ' (local files intact).')
  elseif r.timed_out or (r.exit_code and r.exit_code ~= 0) or #r.errors > 0 then
    ImGui.TextColored(ctx, ui.COL.ERR, string.format(
      '%sSync finished with errors (exit %s, %s).',
      prefix, tostring(r.exit_code), fmt_duration(r.elapsed)))
  elseif #r.updated > 0 then
    ImGui.TextColored(ctx, ui.COL.WARN, string.format(
      '%s%d track%s UPDATED (old version%s preserved)  |  %d new  —  %s (%s)',
      prefix,
      #r.updated, #r.updated == 1 and '' or 's',
      #r.updated == 1 and '' or 's',
      #r.added, r.timestamp, fmt_duration(r.elapsed)))
  elseif #r.added > 0 then
    ImGui.TextColored(ctx, ui.COL.OK, string.format(
      '%sDownloaded %d new track%s  —  %s (%s)',
      prefix, #r.added, #r.added == 1 and '' or 's', r.timestamp, fmt_duration(r.elapsed)))
  else
    ImGui.TextColored(ctx, ui.COL.OK, string.format(
      '%sAlready up to date (0 new, 0 updated)  —  %s (%s)',
      prefix, r.timestamp, fmt_duration(r.elapsed)))
  end

  ImGui.Spacing(ctx)

  -- Scrollable results area
  if ImGui.BeginChild(ctx, 'results_scroll', 0, 0) then
    -- 1. Prominent UPDATED tracks alert section
    if #r.updated > 0 then
      ImGui.PushStyleColor(ctx, ImGui.Col_Text, ui.COL.WARN)
      local open_upd = ImGui.CollapsingHeader(
        ctx,
        string.format('UPDATED TRACKS (%d) — Previous versions renamed', #r.updated),
        nil,
        ImGui.TreeNodeFlags_DefaultOpen
      )
      ImGui.PopStyleColor(ctx, 1)

      if open_upd then
        if not r.dry_run then
          ImGui.TextColored(ctx, ui.COL.DIM,
            'New files replaced the active filenames. Rebuild peaks / reload media in REAPER if already in timeline.')
        end
        local tbl_flags = ImGui.TableFlags_BordersInnerH | ImGui.TableFlags_RowBg | ImGui.TableFlags_SizingStretchProp
        if ImGui.BeginTable(ctx, 'updated_tbl', 3, tbl_flags) then
          ImGui.TableSetupColumn(ctx, 'Updated Track (Active)', ImGui.TableColumnFlags_WidthStretch, 0.45)
          ImGui.TableSetupColumn(ctx, 'Previous Version (Backup)', ImGui.TableColumnFlags_WidthStretch, 0.45)
          ImGui.TableSetupColumn(ctx, '', ImGui.TableColumnFlags_WidthFixed, 60)
          ImGui.TableHeadersRow(ctx)
          for i, item in ipairs(r.updated) do
            ImGui.PushID(ctx, 'upd_' .. i)
            ImGui.TableNextRow(ctx)
            ImGui.TableNextColumn(ctx)
            ImGui.TextColored(ctx, ui.COL.WARN, item.active)
            ImGui.TableNextColumn(ctx)
            ImGui.TextColored(ctx, ui.COL.DIM, item.old)
            ImGui.TableNextColumn(ctx)
            if not r.dry_run and r.local_dir ~= '' then
              if ImGui.SmallButton(ctx, 'Reveal') then
                open_in_finder(r.local_dir .. SEP .. item.active, true)
              end
            else
              ImGui.TextColored(ctx, ui.COL.DIM, fmt_bytes(item.size))
            end
            ImGui.PopID(ctx)
          end
          ImGui.EndTable(ctx)
        end
        ImGui.Spacing(ctx)
      end
    end

    -- 2. Newly downloaded tracks
    if #r.added > 0 then
      ImGui.PushStyleColor(ctx, ImGui.Col_Text, ui.COL.OK)
      local open_new = ImGui.CollapsingHeader(
        ctx,
        string.format('%s (%d)', r.dry_run and 'Would Download (New)' or 'New Tracks Downloaded', #r.added),
        nil,
        ImGui.TreeNodeFlags_DefaultOpen
      )
      ImGui.PopStyleColor(ctx, 1)

      if open_new then
        local tbl_flags = ImGui.TableFlags_BordersInnerH | ImGui.TableFlags_RowBg | ImGui.TableFlags_SizingStretchProp
        if ImGui.BeginTable(ctx, 'added_tbl', 3, tbl_flags) then
          ImGui.TableSetupColumn(ctx, 'Track', ImGui.TableColumnFlags_WidthStretch, 0.72)
          ImGui.TableSetupColumn(ctx, 'Size', ImGui.TableColumnFlags_WidthFixed, 76)
          ImGui.TableSetupColumn(ctx, '', ImGui.TableColumnFlags_WidthFixed, 60)
          ImGui.TableHeadersRow(ctx)
          for i, item in ipairs(r.added) do
            ImGui.PushID(ctx, 'add_' .. i)
            ImGui.TableNextRow(ctx)
            ImGui.TableNextColumn(ctx)
            ImGui.Text(ctx, item.path)
            ImGui.TableNextColumn(ctx)
            ImGui.TextColored(ctx, ui.COL.DIM, fmt_bytes(item.size))
            ImGui.TableNextColumn(ctx)
            if not r.dry_run and r.local_dir ~= '' then
              if ImGui.SmallButton(ctx, 'Reveal') then
                open_in_finder(r.local_dir .. SEP .. item.path, true)
              end
            end
            ImGui.PopID(ctx)
          end
          ImGui.EndTable(ctx)
        end
        ImGui.Spacing(ctx)
      end
    end

    -- 3. Errors
    if #r.errors > 0 then
      ImGui.PushStyleColor(ctx, ImGui.Col_Text, ui.COL.ERR)
      local open_err = ImGui.CollapsingHeader(
        ctx,
        string.format('Errors (%d)', #r.errors),
        nil,
        ImGui.TreeNodeFlags_DefaultOpen
      )
      ImGui.PopStyleColor(ctx, 1)

      if open_err then
        for _, e in ipairs(r.errors) do
          ImGui.TextColored(ctx, ui.COL.ERR, e)
        end
      end
    end

    ImGui.EndChild(ctx)
  end
end

-- ============================================================================
-- Main loop
-- ============================================================================

local function loop()
  poll_job()

  ui.push({ docked = ui_docked })
  ImGui.SetNextWindowSize(ctx, 640, 440, ImGui.Cond_FirstUseEver)
  ImGui.SetNextWindowSizeConstraints(ctx, 480, 280, FLT_MAX, FLT_MAX)
  local visible, open = ImGui.Begin(ctx, TITLE, true)
  if visible then
    ui_docked = ImGui.IsWindowDocked(ctx)
    draw_setup_banner()
    draw_config_section()
    draw_action_bar()
    draw_live_progress()
    draw_results()
    ImGui.End(ctx)
  end
  ui.pop()

  if open then
    reaper.defer(loop)
  end
end

-- Startup
load_settings()
check_rclone_env()
reaper.atexit(on_exit)

if cfg.auto_sync_open and env_state.rclone_ok and #env_state.remotes > 0
    and trim(cfg.gdrive_target) ~= '' and trim(cfg.local_folder) ~= '' then
  start_sync(false)
end

reaper.defer(loop)
