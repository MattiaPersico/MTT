-- mtt_Recorder.lua
-- A circular recorder of a microphone, in a strip made to live in a long
-- horizontal docker: whatever came in lately is always there to be taken.
--
-- The recording is made by mtt_Recorder.jsfx on a capture track the
-- script creates and looks after in every project (hidden unless asked,
-- armed, input monitoring on, record mode "none", master send off). Each
-- project tab keeps its own recording; only the active one records.
--
-- The strip is the recorder's ring itself: a head runs from left to right,
-- writing the newest sound and overwriting the oldest, and starts again at
-- the left. Shift+wheel turns the ring (the content and the head together),
-- so any moment, the last one included, can be brought to the middle; the
-- wheel zooms (a zoomed view follows the head page by page), Cmd/Ctrl+wheel
-- scales the waveform height. Left-drag selects (the edges drag too, and
-- snap to the sounds found in the recording), double-click selects the sound
-- under the mouse, and dragging the selection takes it out onto the arrange
-- as a new, selected item with handles on both sides; released with Cmd
-- held, it lands where it was played in the project (if the transport was
-- running then). Holding the right button listens from that point.
-- While the strip holds still under the mouse it shows a snapshot: the
-- recorder keeps recording aside, so nothing shown is overwritten.
-- A gear in the bottom right corner opens the settings in a floating window.
-- Needs ReaImGui and SWS (BR_ for the drop).

if not reaper.APIExists('ImGui_GetBuiltinPath') then
  reaper.MB('ReaImGui is required (ReaPack: ReaTeam Extensions).', 'Missing dependency', 0)
  return
end
if not reaper.APIExists('BR_GetMouseCursorContext') then
  reaper.MB('The SWS extension is required (www.sws-extension.org).', 'Missing dependency', 0)
  return
end
package.path = reaper.ImGui_GetBuiltinPath() .. '/?.lua;' .. package.path
local ImGui = require 'imgui' '0.10'

local SCRIPT_DIR = debug.getinfo(1, 'S').source:match[[^@?(.*[\/])[^\/]-$]]
local SEP = reaper.GetOS():find('Win') and '\\' or '/'
local EXT = 'mtt_Recorder'
local ctx = ImGui.CreateContext('mtt_Recorder')

------------------------------------------------------------------------------
-- Pure helpers (no reaper.*, no ImGui): run on their own in .scratch tests.
-- BEGIN PURE

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

-- Takes found in a file: bursts of sound separated by quieter gaps, or by a
-- dip followed by a new attack when one take's tail runs into the next.
-- env: linear peak per analysis point (1-based), rate: points per second.
-- sens_db: how far a take must rise (above the noise floor, and out of the dip
-- before it); gap_ms: the shortest quiet gap that separates two takes.
-- Continuous material (ambiences, music) gives no takes.
-- Returns { { s = sec, e = sec }, ... }.
local function detect_takes(env, rate, sens_db, gap_ms)
  local n = #env
  if n < 4 then return {} end
  local FLOOR_DB = -120
  local db, hist = {}, {}
  for i = 1, n do
    local v = env[i]
    local d = v > 1e-6 and 20 * math.log(v, 10) or FLOOR_DB
    d = clamp(d, FLOOR_DB, 24)
    db[i] = d
    local k = math.floor(d - FLOOR_DB)
    hist[k] = (hist[k] or 0) + 1
  end
  local function percentile(p)
    local want, acc = p * n, 0
    for k = 0, 150 do
      acc = acc + (hist[k] or 0)
      if acc >= want then return FLOOR_DB + k end
    end
    return FLOOR_DB + 150
  end
  local floor_db, top_db = percentile(0.05), percentile(0.995)
  local range = top_db - floor_db
  if range < sens_db + 6 then return {} end
  local on = floor_db + math.max(sens_db, range * 0.3)
  local off = floor_db + math.max(sens_db * 0.5, range * 0.15)
  local gap = math.max(1, math.floor(gap_ms / 1000 * rate))
  local min_len = math.max(1, math.floor(0.02 * rate))

  local regions, i = {}, 1
  while i <= n do
    if db[i] >= on then
      -- The take starts where the sound first rose above the lower threshold.
      local s = i
      local prev_end = regions[#regions] and regions[#regions].ie or 0
      while s > prev_end + 1 and db[s - 1] >= off do s = s - 1 end
      -- It ends once the sound stays under the lower threshold for a gap.
      local last, j = i, i + 1
      while j <= n and j - last <= gap do
        if db[j] >= off then last = j end
        j = j + 1
      end
      if last - s + 1 >= min_len then regions[#regions + 1] = { is = s, ie = last } end
      i = j
    else
      i = i + 1
    end
  end

  local covered = 0
  for _, r in ipairs(regions) do covered = covered + (r.ie - r.is + 1) end
  if #regions == 0 or covered > 0.85 * n or (#regions == 1 and covered > 0.6 * n) then
    return {}
  end

  -- Inside a region (where a tail never went quiet), a dip that stays sens_db
  -- under the peak before it for at least a gap, followed by a rise of
  -- sens_db, starts a new take at the bottom of the dip. Shorter dips
  -- (dropouts, tremolo) do not. The envelope is first held over 25 ms so the
  -- grains of a crackle do not count as dips.
  local HOLD = math.max(1, math.floor(0.0125 * rate))
  local min_piece = math.max(min_len, math.floor(math.max(0.06, gap_ms / 2000) * rate))
  local takes = {}
  for _, r in ipairs(regions) do
    local sd = {}
    for k = r.is, r.ie do
      local m = FLOOR_DB
      for q = math.max(r.is, k - HOLD), math.min(r.ie, k + HOLD) do
        if db[q] > m then m = db[q] end
      end
      sd[k] = m
    end
    local cuts = { r.is }
    local peak, valley, vi, low_from = sd[r.is], math.huge, nil, nil
    for k = r.is + 1, r.ie do
      local d = sd[k]
      if vi and d - valley >= sens_db and k - low_from >= gap and vi - cuts[#cuts] >= min_piece then
        cuts[#cuts + 1] = vi
        peak, valley, vi, low_from = d, math.huge, nil, nil
      elseif d >= peak then
        peak, valley, vi, low_from = d, math.huge, nil, nil
      elseif d > peak - sens_db then
        -- Back near the peak: the dip before separated nothing.
        valley, vi, low_from = math.huge, nil, nil
      else
        low_from = low_from or k
        if d < valley then valley, vi = d, k end
      end
    end
    -- A last piece too short to be a take stays with the one before.
    if #cuts > 1 and r.ie - cuts[#cuts] + 1 < min_piece then cuts[#cuts] = nil end
    for k = 1, #cuts do
      local s, e = cuts[k], (cuts[k + 1] and cuts[k + 1] - 1 or r.ie)
      takes[#takes + 1] = { s = (s - 1) / rate, e = e / rate }
    end
  end
  return takes
end

-- The sounds inside one recorder segment (between its pre-roll and its hold,
-- both near silence). levels: linear peak per bin (1-based), rate: bins per
-- second. Several sounds are split as takes are in a file; a segment that is
-- sound throughout is only trimmed of its quiet ends. Returns
-- { { s = sec, e = sec }, ... } from the segment's first bin.
local function segment_sounds(levels, rate, sens_db, gap_ms)
  local n = #levels
  if n < 4 then return { { s = 0, e = n / rate } } end
  local tk = detect_takes(levels, rate, sens_db, gap_ms)
  if #tk > 0 then return tk end
  -- Trim: the first and last bins clearly above the quietest 5 %.
  local db = {}
  for i = 1, n do
    local v = levels[i]
    db[i] = v > 1e-6 and 20 * math.log(v, 10) or -120
  end
  local sorted = {}
  for i = 1, n do sorted[i] = db[i] end
  table.sort(sorted)
  local floor_db, top_db = sorted[math.max(1, math.floor(n * 0.05))], sorted[n]
  if top_db - floor_db < sens_db then return { { s = 0, e = n / rate } } end
  local thr = floor_db + math.max(6, (top_db - floor_db) * 0.15)
  local a, b = 1, n
  while a < n and db[a] < thr do a = a + 1 end
  while b > a and db[b] < thr do b = b - 1 end
  return { { s = (a - 1) / rate, e = b / rate } }
end

-- Pulls frame f onto the nearest boundary (s or e of any span in segs)
-- closer than tol frames.
local function snap_frame(f, segs, tol)
  local best, dist = f, tol
  for _, sg in ipairs(segs) do
    local d = math.abs(sg.s - f)
    if d <= dist then best, dist = sg.s, d end
    d = math.abs(sg.e - f)
    if d <= dist then best, dist = sg.e, d end
  end
  return best
end

-- Where a sound really starts, to the sample. levels: per-frame peak over
-- all channels (1-based); the first `lead` frames come before the selection
-- and hold only noise; peak: the loudest sample of the selection. The onset
-- is the first frame after the lead that clearly rises above that noise (and
-- above -60 dB under the peak); the cut goes `margin` frames before it.
-- Returns the 0-based frame to start from (lead when nothing rises).
local function find_onset(levels, lead, peak, margin)
  local noise = 0
  for i = 1, lead do
    if levels[i] > noise then noise = levels[i] end
  end
  local thr = math.max(noise * 2, peak * 10 ^ (-60 / 20), 1e-6)
  if lead == 0 then thr = math.max(thr, peak * 10 ^ (-50 / 20)) end
  for i = lead + 1, #levels do
    if levels[i] >= thr then return math.max(0, i - 1 - margin) end
  end
  return lead
end

-- 32-bit float WAV (format 3), interleaved.
local function wav_header(nch, srate, frames)
  local data_bytes = frames * nch * 4
  return 'RIFF' .. string.pack('<I4', 36 + data_bytes) .. 'WAVE'
    .. 'fmt ' .. string.pack('<I4I2I2I4I4I2I2', 16, 3, nch, srate, srate * nch * 4, nch * 4, 32)
    .. 'data' .. string.pack('<I4', data_bytes)
end

local PACK_BATCH = 2048
local PACK_FMT = '<' .. string.rep('f', PACK_BATCH)
local function pack_floats(t, n)
  local parts = {}
  local i = 1
  while i <= n do
    local m = math.min(PACK_BATCH, n - i + 1)
    local fmt = m == PACK_BATCH and PACK_FMT or ('<' .. string.rep('f', m))
    parts[#parts + 1] = string.pack(fmt, table.unpack(t, i, i + m - 1))
    i = i + m
  end
  return table.concat(parts)
end


-- END PURE
------------------------------------------------------------------------------
-- Settings: saved in ExtState, edited in the gear panel.

local DEFAULTS = {
  auto_track = true,   -- every project gets its capture track by itself
  show_track = false,  -- the capture track shows in the arrange and the mixer
  rec_input = 0,       -- the capture track's I_RECINPUT: 0 = input 1 mono, 1024 + n = stereo pair from n
  rec_lowcut = true,   -- 30 Hz 24 dB/oct low-cut filter on the input
  rec_gate = true,     -- record only while the input is above the threshold
  rec_threshold = -60, -- dBFS
  rec_preroll = 300,   -- ms kept from before the input crossed the threshold
  rec_hold = 1000,     -- ms the recorder keeps going after the input fell below
  rec_length = 300,    -- s the recorder keeps
  take_sens = 12,      -- dB above the noise floor a sound must rise
  take_gap = 150,      -- ms of quiet that separates two sounds
  drop_snap = true,    -- dropped recordings snap to the grid when snapping is on
  drop_handles = 500,  -- ms of extra audio kept in the file before and after the item
  wave_gamma = 0.5,    -- waveform display curve: 1 = linear, lower = dynamics compressed
}
local cfg = {}
for k, v in pairs(DEFAULTS) do
  local s = reaper.GetExtState(EXT, k)
  if s == '' then cfg[k] = v
  elseif type(v) == 'boolean' then cfg[k] = s == '1'
  else cfg[k] = tonumber(s) or v end
end
local function save_cfg(k)
  local v = cfg[k]
  if type(v) == 'boolean' then v = v and '1' or '0' end
  reaper.SetExtState(EXT, k, tostring(v), true)
end

------------------------------------------------------------------------------
-- Look: the shared MTT style (Lib/mtt_ui.lua) and mtt_FmodSync's gear; the
-- ring view's model is Lib/mtt_ring.lua.

-- A Lib/ file beside this script (ReaPack) or in Lib/ above it (repository).
local function load_lib(name)
  local dir = SCRIPT_DIR
  for _ = 0, 3 do
    for _, p in ipairs({ dir .. name, dir .. 'Lib/' .. name }) do
      if reaper.file_exists(p) then return dofile(p) end
    end
    dir = dir .. '../'
  end
  return nil
end
local UI, RING = load_lib('mtt_ui.lua'), load_lib('mtt_ring.lua')
if not UI or not RING then
  reaper.MB((UI and 'mtt_ring.lua' or 'mtt_ui.lua') .. ' is missing: reinstall mtt_Recorder.', 'mtt_Recorder', 0)
  return
end
local ui = UI.new(ImGui, ctx, { vars = { [ImGui.StyleVar_WindowPadding] = { 6, 5 } } })

local COL_ACCENT = ui.COL.ACCENT
local COL_REC = ui.COL.ERR

local function push_style() ui.push({ docked = true }) end
local function pop_style() ui.pop() end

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

-- Same colour with another alpha (0..255).
local function with_alpha(col, a) return (col & 0xFFFFFF00) | a end

------------------------------------------------------------------------------
-- The recorder: mtt_Recorder.jsfx on the capture track, reached through
-- gmem. These slots must match the G_*/L_* ones in the JSFX.

local G = { MAGIC = 0, PROTO = 1, HB = 2, GEN = 3, SRATE = 4, NCH = 5, CAP = 6, W = 7,
  K = 8, NB = 9, GATE = 10, LEVEL = 11, SEGTOT = 12, PLAYPOS = 13, EXPDONE = 14,
  EXPN = 15, EXPSTART = 16, INST = 17, SNAPW = 18, SNAPACK = 19, QFULL = 40, EXPPOS = 41 }
local L = { HB = 20, THR = 21, PRE = 22, HOLD = 23, LEN = 24, PAUSE = 25, PLAY = 26,
  PLAYID = 27, PLAYFROM = 28, EXPID = 29, EXPSTART = 30, EXPN = 31, CLEAR = 32, CFG = 33,
  SNAP = 34, SNAPID = 35, GATE = 36, NCH = 37, LOWCUT = 38 }
local SEG_BASE, SEGN = 64, 2048
local EXP_BASE, EXP_FLOATS = 8192, 32768
local PK_BASE = 65536
local MAGIC, PROTO = 7742, 3 -- PROTO must match the JSFX's
local JSFX_FILE = 'mtt_Recorder.jsfx'
local JSFX_DESC = 'mtt_Recorder'
local JSFX_MEMTOP = 128000000 -- the JSFX's options:maxmem
local JSFX_PRE_BASE = 64 + 2 * 2048 + 2048 + 2 * 262144 + 2 * 1000000 -- its PRE_BASE
local REC_LEN_MIN, REC_LEN_MAX = 10, 1800 -- s; the JSFX accepts 5..1800

-- gmem is restored to what this script had attached before, in atexit.
local prev_gmem = reaper.gmem_attach('mtt_Recorder')
local rd, wr = reaper.gmem_read, reaper.gmem_write

-- Channels the recorder keeps: two for a stereo input, else one.
local function input_nch() return (cfg.rec_input & 1024) ~= 0 and 2 or 1 end

local R = {
  alive = false, proto_ok = true, hb = -1, hb_time = 0, lua_hb = 0, gen = -1,
  srate = 48000, nch = 1, cap = 0, K = 128, nb = 0, W = 0, oldest = 0,
  pmax = {}, pmin = {}, next_bin = 0, segs = {},
  sounds = {}, snaps = {}, sound_cache = {}, -- sounds found inside the segments
  gate = false, level = 0, playpos = -1,
  sel = nil,      -- { a, b } frames
  S = 0,          -- the window's start in the unrolled ring (see Lib/mtt_ring.lua)
  span = nil,     -- frames shown; nil = the whole ring
  follow = true,  -- the window keeps the head in view
  gain = 1,
}

local function recorder_update(now)
  R.lua_hb = R.lua_hb % 1000000 + 1
  wr(L.HB, R.lua_hb)
  wr(L.THR, cfg.rec_threshold); wr(L.PRE, cfg.rec_preroll); wr(L.HOLD, cfg.rec_hold)
  wr(L.LEN, cfg.rec_length); wr(L.GATE, cfg.rec_gate and 1 or 0); wr(L.NCH, input_nch())
  wr(L.LOWCUT, cfg.rec_lowcut and 1 or 0)
  wr(L.CFG, 1)

  local hb = rd(G.HB)
  if hb ~= R.hb then R.hb, R.hb_time = hb, now end
  R.alive = rd(G.MAGIC) == MAGIC and now - R.hb_time < 1.0
  R.proto_ok = rd(G.PROTO) == PROTO
  if not R.alive then return end

  local gen = rd(G.GEN)
  if gen ~= R.gen then
    -- The recorder was (re)started, cleared or resized: start over, the head
    -- at the left edge.
    R.gen = gen
    R.srate, R.nch, R.cap = rd(G.SRATE), math.floor(rd(G.NCH)), rd(G.CAP)
    R.K, R.nb = math.floor(rd(G.K)), math.floor(rd(G.NB))
    R.pmax, R.pmin, R.next_bin, R.sel = {}, {}, 0, nil
    R.S, R.span, R.follow = rd(G.W), nil, true
    R.sound_cache = {}
    R.snap, R.snap_want = nil, false -- a held snapshot is asked for again
  end
  R.gate = rd(G.GATE) > 0
  R.level = rd(G.LEVEL)
  R.playpos = rd(G.PLAYPOS)
  R.qfull = rd(G.QFULL) > 0

  -- Snapshot: once the recorder answers, read up to its last frame one more
  -- time, then stop reading: nothing shown changes until it is let go.
  local W = rd(G.W)
  if R.snap_want and not R.snap and rd(G.SNAPACK) == R.snap_id then
    R.snap = { W = rd(G.SNAPW), synced = false }
  end
  if R.snap then
    if R.snap.synced then return end
    W, R.snap.synced = R.snap.W, true
  end
  R.W = W
  R.oldest = math.max(0, R.W - R.cap)
  if R.nb <= 0 or R.K <= 0 then return end

  -- Peaks: the bins completed since last frame, plus the one being filled.
  local full = math.floor(R.W / R.K)
  local last = math.floor((R.W - 1) / R.K)
  -- (bin full - nb shares its slot with the bin being filled: skip it)
  for b = math.max(R.next_bin, full - R.nb + 1), last do
    local slot = b % R.nb
    R.pmax[slot] = rd(PK_BASE + 2 * slot)
    R.pmin[slot] = rd(PK_BASE + 2 * slot + 1)
  end
  R.next_bin = full

  -- Segments still (partly) in the buffer, oldest first.
  local tot = math.floor(rd(G.SEGTOT))
  local segs = {}
  for k = tot - 1, math.max(0, tot - SEGN), -1 do
    local slot = k % SEGN
    local s, e = rd(SEG_BASE + 2 * slot), rd(SEG_BASE + 2 * slot + 1)
    if e < 0 or e > R.W then e = R.W end
    if e <= R.oldest then break end
    if s < R.W then segs[#segs + 1] = { s = math.max(s, R.oldest), e = e, raw = s } end
  end
  R.segs = {}
  for k = #segs, 1, -1 do R.segs[#R.segs + 1] = segs[k] end

  if R.sel then
    if R.sel[2] <= R.oldest then R.sel = nil else R.sel[1] = math.max(R.sel[1], R.oldest) end
  end
end

-- Max and min of the recording over frames [f0, f1), or nil where there is none.
local function rec_peak(f0, f1)
  local lo, hi = math.max(f0, R.oldest), math.min(f1, R.W)
  if hi <= lo or R.nb <= 0 then return nil end
  local mx, mn = 0, 0
  local pmax, pmin, nb = R.pmax, R.pmin, R.nb
  local b0 = math.max(math.floor(lo / R.K), math.floor(R.W / R.K) - nb + 1)
  for b = b0, math.floor((hi - 1) / R.K) do
    local slot = b % nb
    local a = pmax[slot]
    if a and a > mx then mx = a end
    a = pmin[slot]
    if a and a < mn then mn = a end
  end
  return mx, mn
end

-- The sounds inside each segment, onset to tail (segment_sounds on the peak
-- bins), padded a little and cut at the segment. A segment that is closed and
-- whole never changes, so its sounds are kept; the one still recording (or
-- being overwritten at the old end) is looked at again every 0.25 s.
local SOUND_PRE, SOUND_POST = 0, 0.010 -- s kept before an onset / after a tail
local function segment_sound_list(sg, now)
  local params = cfg.take_sens .. '|' .. cfg.take_gap
  local c = R.sound_cache[sg.raw]
  if c and c.params == params and ((c.e == sg.e and c.s == sg.s) or now - c.t < 0.25) then
    return c.list
  end
  local K, nb = R.K, R.nb
  local b0 = math.max(math.floor(sg.s / K), math.floor(R.W / K) - nb + 1)
  local b1 = math.floor((sg.e - 1) / K)
  local levels = {}
  for b = b0, b1 do
    local slot = b % nb
    local a, m = R.pmax[slot] or 0, -(R.pmin[slot] or 0)
    levels[#levels + 1] = a > m and a or m
  end
  local list = {}
  for _, t in ipairs(segment_sounds(levels, R.srate / K, cfg.take_sens, cfg.take_gap)) do
    local a = math.floor(clamp(b0 * K + (t.s - SOUND_PRE) * R.srate, sg.s, sg.e))
    local e = math.floor(clamp(b0 * K + (t.e + SOUND_POST) * R.srate, sg.s, sg.e))
    if #list > 0 and a < list[#list].e then a = list[#list].e end
    if e > a then list[#list + 1] = { s = a, e = e } end
  end
  R.sound_cache[sg.raw] = { s = sg.s, e = sg.e, t = now, params = params, list = list }
  return list
end

local function recorder_sounds(now)
  R.sounds, R.snaps = {}, {}
  if R.nb <= 0 then return end
  -- Every few seconds, forget the segments that left the buffer.
  if now - (R.cache_pruned or 0) > 5 then
    R.cache_pruned = now
    local keep = {}
    for _, sg in ipairs(R.segs) do keep[sg.raw] = R.sound_cache[sg.raw] end
    R.sound_cache = keep
  end
  for _, sg in ipairs(R.segs) do
    R.snaps[#R.snaps + 1] = sg
    for _, so in ipairs(segment_sound_list(sg, now)) do
      R.sounds[#R.sounds + 1] = so
      R.snaps[#R.snaps + 1] = so
    end
  end
end

-- The segment holding frame f, or nil.
local function segment_at(f)
  for _, sg in ipairs(R.segs) do
    if f >= sg.s and f <= sg.e then return sg end
  end
  return nil
end

-- The longest buffer the JSFX memory holds at the input's channel count and
-- the device's sample rate: two thirds of what follows its pre-roll ring (the
-- rest is the snapshot queue), within REC_LEN_MIN..REC_LEN_MAX.
local function rec_len_max()
  if not R.alive or R.srate <= 0 then return REC_LEN_MAX end
  local nch = input_nch()
  local pre = math.ceil(1.0 * R.srate)
  local frames = (JSFX_MEMTOP - JSFX_PRE_BASE - pre * nch) / nch * 2 / 3
  return clamp(math.floor(frames / R.srate), REC_LEN_MIN, REC_LEN_MAX)
end

local function rec_play_start(frame)
  wr(L.PLAYFROM, frame)
  wr(L.PLAYID, rd(L.PLAYID) + 1)
  wr(L.PLAY, 1)
end

local function rec_play_stop()
  wr(L.PLAY, 0)
end

-- Holds the recorder's snapshot while hold is true (the view holds still, or
-- an export is fetching): it then records aside, so nothing shown can be
-- overwritten. Let go, it moves what it recorded meanwhile into the buffer.
local function recorder_hold(hold)
  if hold and not R.snap_want then
    R.snap_want, R.snap = true, nil
    R.snap_id = rd(L.SNAPID) + 1
    wr(L.SNAPID, R.snap_id)
    wr(L.SNAP, 1)
  elseif not hold and R.snap_want then
    R.snap_want, R.snap = false, nil
    wr(L.SNAP, 0)
  end
end

------------------------------------------------------------------------------
-- The capture track: one per project, found by its P_EXT mark. The script
-- keeps its settings as they must be (checked twice a second, or at once on
-- a tab change); the master send opens only while the user listens.

local TRACK_MARK = 'P_EXT:mtt_Recorder'
local TRACK_NAME = 'Capture (mtt_Recorder)'
local CT = {
  track = nil, proj = nil, check = 0, fx_idx = nil,
  auto_attempted = false,   -- one automatic add per observed absence
  update_attempted = false, -- one automatic replace per observed protocol mismatch
  tab_time = 0,             -- when the active tab changed (gmem takeover delay)
  send_open = false,        -- the master send is open for listening
  send_close_at = nil,      -- when to close it (after the playback's fade-out)
}
local install_error = nil

local function is_capture_track(tr)
  local ok, v = reaper.GetSetMediaTrackInfo_String(tr, TRACK_MARK, '', false)
  return ok and v == '1'
end

local function find_capture_track()
  for i = 0, reaper.CountTracks(0) - 1 do
    local tr = reaper.GetTrack(0, i)
    if is_capture_track(tr) then return tr end
  end
  return nil
end

-- The recorder in the track's chain, or nil.
local function find_recorder(tr)
  for i = 0, reaper.TrackFX_GetCount(tr) - 1 do
    local _, name = reaper.TrackFX_GetFXName(tr, i)
    local _, ident = reaper.TrackFX_GetNamedConfigParm(tr, i, 'fx_ident')
    if (name or ''):find(JSFX_DESC, 1, true) or (ident or ''):find(JSFX_FILE, 1, true) then
      return i
    end
  end
  return nil
end

-- One track attribute, written only when it differs (no needless refresh).
local function set_track_value(tr, key, v)
  if reaper.GetMediaTrackInfo_Value(tr, key) ~= v then
    reaper.SetMediaTrackInfo_Value(tr, key, v)
    return true
  end
  return false
end

-- Armed, monitoring its input, recording nothing when REAPER records, the
-- input from the settings, shown or hidden, the master send open only while
-- listening.
local function apply_track_settings(tr)
  set_track_value(tr, 'I_RECARM', 1)
  set_track_value(tr, 'I_RECMON', 1)
  set_track_value(tr, 'I_RECMODE', 2)
  set_track_value(tr, 'I_RECINPUT', cfg.rec_input)
  set_track_value(tr, 'B_MAINSEND', CT.send_open and 1 or 0)
  local show = cfg.show_track and 1 or 0
  local a = set_track_value(tr, 'B_SHOWINTCP', show)
  local b = set_track_value(tr, 'B_SHOWINMIXER', show)
  if a or b then reaper.TrackList_AdjustWindows(false) end
end

-- Copies the JSFX next to this script into <resources>/Effects/mtt/ (when it
-- is missing or differs). Returns true when it is there.
local function install_jsfx_file()
  local f = io.open(SCRIPT_DIR .. JSFX_FILE, 'rb')
  if not f then install_error = JSFX_FILE .. ' is missing next to the script.'; return false end
  local data = f:read('a')
  f:close()
  local dir = reaper.GetResourcePath() .. SEP .. 'Effects' .. SEP .. 'mtt'
  local dst = dir .. SEP .. JSFX_FILE
  local cur
  local g = io.open(dst, 'rb')
  if g then cur = g:read('a'); g:close() end
  if cur ~= data then
    reaper.RecursiveCreateDirectory(dir, 0)
    local h = io.open(dst, 'wb')
    if not h then install_error = 'Cannot write ' .. dst; return false end
    h:write(data)
    h:close()
  end
  return true
end

-- Adds the recorder at the end of the track's chain. replace: the one there
-- goes first (an older version); its recording is lost.
local function add_recorder(tr, replace)
  if replace then
    local i = find_recorder(tr)
    if i then reaper.TrackFX_Delete(tr, i) end
  end
  local idx = -1
  for _, name in ipairs({ 'JS:mtt/' .. JSFX_FILE, 'mtt/' .. JSFX_FILE, 'JS:mtt/mtt_Recorder' }) do
    idx = reaper.TrackFX_AddByName(tr, name, false, -1)
    if idx >= 0 then break end
  end
  if idx < 0 then install_error = 'REAPER could not load the recorder (Effects/mtt/' .. JSFX_FILE .. ').' end
  return idx >= 0
end

-- Makes the capture track at the end of the project (track numbers stay as
-- they are), or puts the recorder back on it.
local function install_capture(replace)
  install_error = nil
  if not install_jsfx_file() then return end
  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)
  local tr = find_capture_track()
  local made = false
  if not tr then
    local n = reaper.CountTracks(0)
    reaper.InsertTrackInProject(0, n, 0)
    tr = reaper.GetTrack(0, n)
    reaper.GetSetMediaTrackInfo_String(tr, TRACK_MARK, '1', true)
    reaper.GetSetMediaTrackInfo_String(tr, 'P_NAME', TRACK_NAME, true)
    made = true
  end
  apply_track_settings(tr)
  if replace or not find_recorder(tr) then add_recorder(tr, replace) end
  reaper.PreventUIRefresh(-1)
  reaper.TrackList_AdjustWindows(false)
  reaper.Undo_EndBlock(made and 'mtt_Recorder: add capture track'
    or 'mtt_Recorder: add recorder to capture track', -1)
  CT.check = 0
end

local function capture_scan(now)
  local proj = reaper.EnumProjects(-1)
  local tab_changed = proj ~= CT.proj
  if tab_changed then
    install_error, CT.auto_attempted, CT.update_attempted = nil, false, false
    CT.proj, CT.track, CT.tab_time = proj, nil, now
  end
  if CT.send_close_at and now >= CT.send_close_at then
    CT.send_open, CT.send_close_at = false, nil
    CT.check = 0
  end
  if not tab_changed and now - CT.check < 0.5 then return end
  CT.check = now
  if not (CT.track and reaper.ValidatePtr2(0, CT.track, 'MediaTrack*') and is_capture_track(CT.track)) then
    CT.track = find_capture_track()
  end
  if CT.track then CT.auto_attempted = false end
  if not CT.track and cfg.auto_track and not CT.auto_attempted then
    CT.auto_attempted = true -- a failed add must not retry on every scan
    install_capture()
    CT.track = find_capture_track()
  end
  CT.fx_idx = nil
  if CT.track then
    apply_track_settings(CT.track)
    CT.fx_idx = find_recorder(CT.track)
  end
end

-- Listening opens the capture track's master send (the recorder's output is
-- silent but for its playback); never while the recorder is bypassed, as the
-- input would then reach the master.
local function listen_start(frame)
  local tr = CT.track
  if not tr or not reaper.ValidatePtr2(0, tr, 'MediaTrack*') then return false end
  local fx = find_recorder(tr) -- looked up now: the chain may have changed since the scan
  if not fx or not reaper.TrackFX_GetEnabled(tr, fx) then return false end
  CT.send_open, CT.send_close_at = true, nil
  set_track_value(tr, 'B_MAINSEND', 1)
  rec_play_start(frame)
  return true
end

local function listen_stop()
  rec_play_stop()
  if CT.send_open then CT.send_close_at = reaper.time_precise() + 0.1 end
end

-- At exit: the master send closes now, whatever the fade.
local function close_send_now()
  CT.send_open, CT.send_close_at = false, nil
  local tr = CT.track
  if tr and reaper.ValidatePtr2(0, tr, 'MediaTrack*') then set_track_value(tr, 'B_MAINSEND', 0) end
end

------------------------------------------------------------------------------
-- Export: the selection and its handles (kept inside the segment, where the
-- frames follow each other) are fetched from the recorder one chunk per round
-- trip straight into a WAV in the project's recording folder; the item then
-- plays the selection (from the sound's first sample when the selection
-- starts on a sound) and the file holds the handles around it. It starts
-- when the drag starts, so it is usually done by the drop.

local job = nil
local peak_jobs = {} -- sources of inserted items whose peaks are being built

local function export_cancel(msg)
  if not job then return end
  if job.out_f then job.out_f:close(); job.out_f = nil end
  -- Only the file this job wrote, by its exact path.
  if job.path and job.state ~= 'done' then os.remove(job.path) end
  job.state, job.msg = 'failed', msg
end

local function unique_path(dir, base, ext)
  local path, n = dir .. SEP .. base .. ext, 1
  while reaper.file_exists(path) do
    n = n + 1
    path = dir .. SEP .. base .. '_' .. n .. ext
  end
  return path
end

-- trim: the selection starts on a sound found in the recording; a few ms
-- before it are read too (within its segment) to measure the noise, and the
-- item starts at the sound's first sample.
local ONSET_LEAD, ONSET_SCAN, ONSET_MARGIN = 0.005, 0.02, 0.00025 -- s
local function export_start(a, b, trim)
  if job and job.state ~= 'done' and job.state ~= 'failed' then export_cancel() end
  local sa, sb = segment_at(a), segment_at(b)
  local lo, hi = sa and sa.s or a, sb and sb.e or b
  local handle = math.floor(cfg.drop_handles / 1000 * R.srate)
  local pre, post = math.max(0, math.min(handle, a - lo)), math.max(0, math.min(handle, hi - b))
  local lead = trim and math.max(0, math.min(math.floor(ONSET_LEAD * R.srate), a - lo)) or 0
  local fs, fe = a - math.max(pre, lead), b + post
  local srate = math.floor(R.srate + 0.5)
  local dir = reaper.GetProjectPath()
  reaper.RecursiveCreateDirectory(dir, 0)
  local name = 'rec_' .. os.date('%Y%m%d_%H%M%S')
  job = { a = a, b = b, fs = fs, fe = fe, next = fs, nin = R.nch, srate = srate,
    name = name, path = unique_path(dir, name, '.wav'), trim = trim, lead = lead,
    levels = {}, peak = 0, exppos = nil, gen = R.gen, state = 'request', t = 0 }
  job.out_f = io.open(job.path, 'wb')
  if not job.out_f then
    job.path = nil
    job.state, job.msg = 'failed', 'Cannot write in ' .. dir
    return
  end
  job.out_f:write(wav_header(job.nin, srate, fe - fs))
end

-- One chunk from gmem into the file. On the way: the per-frame level of the
-- stretch where the onset is looked for, and the peak of the selection.
local function export_read_chunk(n)
  local nin = job.nin
  local scan_lo = job.a - job.lead
  local scan_hi = math.min(job.b, job.a + math.floor(ONSET_SCAN * job.srate))
  local out, k = {}, 0
  for i = 0, n - 1 do
    local f = job.next + i
    local o = EXP_BASE + i * nin
    local m = 0
    for c = 1, nin do
      local v = rd(o + c - 1)
      k = k + 1
      out[k] = v
      if v < 0 then v = -v end
      if v > m then m = v end
    end
    if f >= scan_lo and f < scan_hi then job.levels[f - scan_lo + 1] = m end
    if f >= job.a and f < job.b and m > job.peak then job.peak = m end
  end
  job.out_f:write(pack_floats(out, k))
  job.next = job.next + n
end

-- All written: where the item starts in the file, and where it was played.
local function export_finish()
  job.out_f:close()
  job.out_f = nil
  local start = job.a
  if job.trim then
    start = job.a - job.lead + find_onset(job.levels, job.lead, job.peak, math.floor(ONSET_MARGIN * job.srate))
  end
  job.start = math.min(start, job.b - 1)
  -- The project position it was played at, earlier by the device's input and
  -- output latency (what was heard then, and the way back in).
  if job.exppos and job.exppos >= 0 then
    local inl, outl = reaper.GetInputOutputLatency()
    job.orig_pos = job.exppos + (job.start - job.fs) / job.srate - (inl + outl) / job.srate
  end
  job.state = 'written'
end

local function insert_recording(target)
  local pos = target.pos
  job.note = nil
  if target.orig then
    if job.orig_pos then
      pos = math.max(0, job.orig_pos)
    else
      job.note = 'Not recorded while the project played: dropped at the mouse.'
    end
  end
  -- 1157 = Options: Toggle snapping (the magnet); its toggle state is "snap on".
  if not (target.orig and job.orig_pos) and cfg.drop_snap and reaper.GetToggleCommandState(1157) == 1 then
    pos = reaper.SnapToGrid(0, pos)
  end
  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)
  local track = target.track
  if not track or track == CT.track then
    reaper.InsertTrackInProject(0, reaper.CountTracks(0), 1)
    track = reaper.GetTrack(0, reaper.CountTracks(0) - 1)
  end
  local item = reaper.AddMediaItemToTrack(track)
  local take = reaper.AddTakeToMediaItem(item)
  local src = reaper.PCM_Source_CreateFromFile(job.path)
  reaper.SetMediaItemTake_Source(take, src)
  reaper.SetMediaItemTakeInfo_Value(take, 'D_STARTOFFS', (job.start - job.fs) / job.srate)
  reaper.SetMediaItemInfo_Value(item, 'D_POSITION', pos)
  reaper.SetMediaItemInfo_Value(item, 'D_LENGTH', (job.b - job.start) / job.srate)
  reaper.GetSetMediaItemTakeInfo_String(take, 'P_NAME', job.name, true)
  reaper.SelectAllMediaItems(0, false)
  reaper.SetMediaItemSelected(item, true)
  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock('mtt_Recorder: insert recording', -1)
  peak_jobs[#peak_jobs + 1] = { src = reaper.GetMediaItemTake_Source(take), started = false }
end

local function export_step(now)
  if not job or job.state == 'done' or job.state == 'failed' then return end
  if job.state == 'request' or job.state == 'wait' then
    if not R.alive or R.gen ~= job.gen then return export_cancel('The recorder was reset.') end
  end
  for _ = 1, 4 do
    if job.state == 'request' then
      local n = math.min(job.fe - job.next, EXP_FLOATS // job.nin)
      if n <= 0 then
        export_finish()
        break
      end
      job.id = rd(L.EXPID) + 1
      wr(L.EXPSTART, job.next)
      wr(L.EXPN, n)
      wr(L.EXPID, job.id)
      job.state, job.t = 'wait', now
    end
    if job.state == 'wait' then
      if rd(G.EXPDONE) ~= job.id then
        if now - job.t > 2 then export_cancel('The recorder did not answer.') end
        break
      end
      local n = math.floor(rd(G.EXPN))
      if n < 0 or rd(G.EXPSTART) ~= job.next then
        return export_cancel('That part of the recording was overwritten.')
      end
      if job.next == job.fs then job.exppos = rd(G.EXPPOS) end
      export_read_chunk(n)
      job.state = 'request'
    end
  end
  if job.state == 'written' then
    if job.drop then
      insert_recording(job.drop)
      job.state = 'done'
    elseif job.dropped then
      export_cancel() -- released outside the arrange
    end
  end
end

-- Peaks of inserted recordings are built in the background.
local function peak_jobs_step()
  for i = #peak_jobs, 1, -1 do
    local pj = peak_jobs[i]
    if not reaper.ValidatePtr2(0, pj.src, 'PCM_source*') then
      table.remove(peak_jobs, i) -- the item was deleted meanwhile
    elseif not pj.started then
      pj.started = true
      if reaper.PCM_Source_BuildPeaks(pj.src, 0) == 0 then table.remove(peak_jobs, i) end
    elseif reaper.PCM_Source_BuildPeaks(pj.src, 1) == 0 then
      reaper.PCM_Source_BuildPeaks(pj.src, 2)
      table.remove(peak_jobs, i)
      reaper.UpdateArrange()
    end
  end
end

-- What lies under the mouse on release: a track lane, or the empty arrange
-- below the tracks (a new track is made there).
local function drop_target()
  local window, segment = reaper.BR_GetMouseCursorContext()
  if window ~= 'arrange' then return nil end
  local pos = reaper.BR_GetMouseCursorContext_Position()
  if segment == 'track' or segment == 'envelope' then
    local tr = reaper.BR_GetMouseCursorContext_Track()
    if tr then return { track = tr, pos = pos } end
  elseif segment == 'empty' then
    return { track = nil, pos = pos }
  end
  return nil
end

------------------------------------------------------------------------------
-- Drawing and mouse.

local S = {
  press = nil,    -- left button held in the waveform: what it started
  listen = false, -- right button held: the recording is playing
  drag = nil,     -- selection being dragged out
  gear_rect = nil,
}

local function in_rect(x, y, r)
  return r and x >= r[1] and x < r[3] and y >= r[2] and y < r[4]
end

-- Colour a mixed into b by t (0..1), opaque.
local function blend(a, b, t)
  local function ch(c, sh) return (c >> sh) & 0xFF end
  local function mix(sh) return math.floor(ch(a, sh) * t + ch(b, sh) * (1 - t) + 0.5) end
  return (mix(24) << 24) | (mix(16) << 16) | (mix(8) << 8) | 0xFF
end

-- Orange is what the user selected. Waveforms are opaque, so the centre line
-- stays under them.
local function wave_colors()
  local text = ImGui.GetColor(ctx, ImGui.Col_Text)
  local bg = ImGui.GetColor(ctx, ImGui.Col_WindowBg) -- the REAPER theme background (theme_palette)
  return {
    bg = bg,
    wave = blend(text, bg, 0.55),
    hi = COL_ACCENT,
    hi_bg = with_alpha(COL_ACCENT, 0x24),
    mid = ImGui.GetColor(ctx, ImGui.Col_Separator),
    dim = ImGui.GetColor(ctx, ImGui.Col_TextDisabled),
    text = text,
  }
end

-- Zoomed in, the waveform fades out at the left and right edges of the view,
-- so it vanishes there instead of being cut: the background drawn over it,
-- opaque at the edge and clear EDGE_FADE px inside. Highlighted zones (keep:
-- a list of { x1, x2 }) are left out: they always show whole. The whole ring
-- has no edges (the left one goes on from the right one): no fades.
local EDGE_FADE = 16
local function draw_edge_fades(dl, x0, y0, w, h, col, keep)
  local fw = math.min(EDGE_FADE, w * 0.1)
  if fw <= 0 then return end
  -- One fade from xa (opaque) to xb (clear), minus the kept zones.
  local function fade(xa, xb)
    local lo, hi = math.min(xa, xb), math.max(xa, xb)
    local parts = { { lo, hi } }
    for _, k in ipairs(keep or {}) do
      local out = {}
      for _, p in ipairs(parts) do
        if k[2] <= p[1] or k[1] >= p[2] then out[#out + 1] = p
        else
          if k[1] > p[1] then out[#out + 1] = { p[1], k[1] } end
          if k[2] < p[2] then out[#out + 1] = { k[2], p[2] } end
        end
      end
      parts = out
    end
    local function col_at(x)
      local t = clamp(1 - math.abs(x - xa) / fw, 0, 1)
      return with_alpha(col.bg, math.floor(t * 255 + 0.5))
    end
    for _, p in ipairs(parts) do
      local cl, cr = col_at(p[1]), col_at(p[2])
      ImGui.DrawList_AddRectFilledMultiColor(dl, p[1], y0, p[2], y0 + h, cl, cr, cr, cl)
    end
  end
  fade(x0, x0 + fw)
  fade(x0 + w, x0 + w - fw)
end

-- While zoomed in, a thin bar along the top: the whole ring from the oldest
-- frame (left) to the newest (right) and, lighter, the part in view (two
-- pieces when the view runs across the head).
local function draw_zoom_bar(dl, x0, y0, w, frac_start, frac_len, col)
  if frac_len >= 0.999 then return end
  local y1, y2 = y0 + 1, y0 + 4
  ImGui.DrawList_AddRectFilled(dl, x0, y1, x0 + w, y2, with_alpha(col.text, 0x22))
  local function piece(f0, f1)
    local a = x0 + clamp(f0, 0, 1) * w
    local b = x0 + clamp(f1, 0, 1) * w
    ImGui.DrawList_AddRectFilled(dl, a, y1, math.max(b, a + 3), y2, with_alpha(col.text, 0xA0))
  end
  if frac_start + frac_len <= 1 then
    piece(frac_start, frac_start + frac_len)
  else
    piece(frac_start, 1)
    piece(0, frac_start + frac_len - 1)
  end
end

-- Sound brackets show only while the mouse is over the strip.
local function marks_visible()
  return ImGui.IsWindowHovered(ctx, ImGui.HoveredFlags_ChildWindows | ImGui.HoveredFlags_AllowWhenBlockedByActiveItem)
end

-- Display curve: the height follows |a| ^ wave_gamma (1 = linear, as REAPER
-- draws; lower values lift quiet material and squeeze the loud peaks).
local function shape(v, gain)
  local a = v * gain
  local neg = a < 0
  if neg then a = -a end
  a = a >= 1 and 1 or a ^ cfg.wave_gamma
  return neg and -a or a
end

-- One stroke per pixel column, from max to min. A filled rectangle, not a
-- line: ImGui draws 1 px lines anti-aliased (never fully opaque), so the
-- centre line under the waveform showed through.
local function stroke(dl, x, cy, half, mx, mn, gain, col)
  local y1 = cy - shape(mx, gain) * half
  local y2 = cy - shape(mn, gain) * half
  if y2 - y1 < 1 then y2 = y1 + 1 end
  x = math.floor(x)
  ImGui.DrawList_AddRectFilled(dl, x, y1, x + 1, y2, col)
end

-- Wheel over the waveform: zoom (around the mouse), turn the ring with Shift
-- (or a horizontal wheel), height with Cmd/Ctrl. Returns zoom factor, scroll,
-- gain factor. Shift is read here rather than left to ImGui: with a trackpad
-- on macOS, Shift+swipe still arrives as vertical wheel. A swipe that is
-- mostly sideways scrolls too.
local function wheel_input()
  local v, h = ImGui.GetMouseWheel(ctx)
  if v == 0 and h == 0 then return nil end
  local mods = ImGui.GetKeyMods(ctx)
  if mods & ImGui.Mod_Ctrl ~= 0 then
    return 1, 0, (v ~= 0 and 1.15 ^ v or 1)
  end
  if mods & ImGui.Mod_Shift ~= 0 then
    return 1, (h ~= 0 and h or v), 1
  end
  if math.abs(h) > math.abs(v) then return 1, h, 1 end
  return 0.85 ^ v, 0, 1
end

local function header_text(dl, x, y, parts, col)
  ImGui.DrawList_AddText(dl, x, y, col, table.concat(parts, '   '))
end

local function fmt_time(sec)
  if sec >= 60 then return string.format('%d:%04.1f', math.floor(sec / 60), sec % 60) end
  return string.format('%.2f s', sec)
end

------------------------------------------------------------ recorder view
local function recorder_status()
  if reaper.GetNumAudioInputs() < 1 then return 'no_inputs' end
  if not CT.track then return 'no_track' end
  if not CT.fx_idx then return 'no_fx' end
  if not R.alive then return 'stopped' end
  if not R.proto_ok then return 'old' end
  return 'ok'
end

local function recorder_buttons(status)
  if status == 'no_track' then
    if ImGui.Button(ctx, 'Add capture track') then install_capture() end
  elseif status == 'no_fx' then
    if ImGui.Button(ctx, 'Add recorder to capture track') then install_capture() end
  elseif status == 'old' then
    if ImGui.Button(ctx, 'Update recorder') then install_capture(true) end
  end
end

-- In place of the strip while there is no running recorder.
local function draw_recorder_message(status)
  ImGui.TextDisabled(ctx, status == 'no_inputs' and 'REAPER has no audio inputs: enable them in Preferences > Audio > Device.'
    or status == 'no_track' and 'This project has no capture track.'
    or status == 'no_fx' and 'The capture track has no recorder.'
    or status == 'old' and (CT.update_attempted and not install_error
      and 'Updating recorder to the current version...'
      or 'The recorder is an older version (its recording is lost on update).')
    or 'The recorder is not running (audio device stopped?).')
  if install_error then ImGui.TextColored(ctx, COL_REC, install_error) end
  recorder_buttons(status)
end

local ZOOM_MIN = 0.5 -- s: the narrowest view

local function draw_recorder_view(x0, y0, w, h, dl, col)
  local now = reaper.time_precise()
  recorder_sounds(now)
  local mx_, my_ = ImGui.GetMousePos(ctx)
  local hovered = ImGui.IsItemHovered(ctx) and not in_rect(mx_, my_, S.gear_rect)
  S.rec_hover = hovered
  local busy = S.press or S.listen or S.drag

  local cap = math.max(1, R.cap)
  local Wv = R.W
  local VL = clamp(R.span or cap, math.min(cap, math.max(1, R.srate * ZOOM_MIN)), cap)
  -- Live, the window keeps up with the head (under the mouse the snapshot
  -- holds Wv still, so nothing moves).
  R.S = RING.follow(R.S, VL, Wv, cap, R.follow)
  local function x_to_u(x) return R.S + (x - x0) / w * VL end
  local function u_to_x(u) return x0 + (u - R.S) / VL * w end
  local function f_to_x(f) return u_to_x(RING.u(f, R.S, cap)) end
  local u_mouse = x_to_u(mx_)

  -- Wheel: zoom around the mouse, Shift turns the ring.
  if hovered then
    local zf, scroll, gf = wheel_input()
    if zf then
      local nl = clamp(VL * zf, math.min(cap, math.max(1, R.srate * ZOOM_MIN)), cap)
      -- The window follows the head again once the head is back in it.
      R.S, R.follow = RING.wheel(R.S, VL, nl, (mx_ - x0) / w, scroll * 0.1, Wv, cap)
      R.span = nl < cap and nl or nil
      VL = nl
      R.gain = clamp(R.gain * gf, 1, 256)
      u_mouse = x_to_u(mx_)
    end
  end
  local f_mouse = RING.real(u_mouse, Wv, cap)
  local has_data = f_mouse >= R.oldest and f_mouse < Wv

  local tol = 8 / w * VL -- sound and burst edges pull the selection within 8 px
  -- The frame under the mouse for a drag that began on one side of the head.
  local function drag_frame(new_side)
    local f = RING.drag_real(u_mouse, Wv, cap, new_side)
    return snap_frame(clamp(f, R.oldest, Wv), R.snaps, tol)
  end
  local has_sel = R.sel and R.sel[2] > R.sel[1]
  local pieces = has_sel and RING.pieces(R.sel[1], R.sel[2], R.S, cap) or {}
  local sx1, sx2 -- the selection's edges on screen
  if has_sel then sx1, sx2 = f_to_x(R.sel[1]), f_to_x(R.sel[2]) end
  if has_sel and R.sel[2] == R.S then sx2 = u_to_x(R.S + cap) end
  local function in_sel_x(x)
    for _, p in ipairs(pieces) do
      if x > u_to_x(p[1]) and x < u_to_x(p[2]) then return true end
    end
    return false
  end

  -- What the left button would grab: an edge of the selection (5 px either
  -- side), or the selection itself (to take it out).
  local EDGE_PX = 5
  local edge_hover, grip_hover
  if has_sel and hovered and not busy then
    local d1, d2 = math.abs(mx_ - sx1), math.abs(mx_ - sx2)
    if d1 <= EDGE_PX and d1 <= d2 then edge_hover = 1 elseif d2 <= EDGE_PX then edge_hover = 2 end
    if not edge_hover and in_sel_x(mx_) then grip_hover = true end
  end

  -- Right button held: listen from that point.
  if hovered and ImGui.IsMouseClicked(ctx, ImGui.MouseButton_Right) and has_data then
    S.listen = listen_start(math.floor(f_mouse))
  end
  if S.listen and not ImGui.IsMouseDown(ctx, ImGui.MouseButton_Right) then
    listen_stop()
    S.listen = false
  end

  -- Left button: double-click selects the sound (or the burst) under the
  -- mouse; on an edge it moves that edge; inside the selection it takes it
  -- out to the arrange; anywhere else it drags a new selection (a click alone
  -- clears it). A drag stays on the side of the head it began on.
  if hovered and ImGui.IsMouseDoubleClicked(ctx, ImGui.MouseButton_Left) then
    S.press = nil
    local pick, best = nil, tol
    if has_data then
      for _, so in ipairs(R.sounds) do
        if f_mouse >= so.s and f_mouse <= so.e then pick = so; break end
        local d = f_mouse < so.s and so.s - f_mouse or f_mouse - so.e
        if d <= best then pick, best = so, d end
      end
      if not pick then pick = segment_at(f_mouse) end
    end
    if pick then R.sel = { pick.s, pick.e } end
  elseif hovered and ImGui.IsMouseClicked(ctx, ImGui.MouseButton_Left) then
    if edge_hover then
      -- The edge keeps to its side of the head: frames from S on are before it.
      S.press = { edge = edge_hover, new_side = R.sel[edge_hover] >= R.S }
    elseif grip_hover then
      S.press = { grip = true, x = mx_, y = my_ }
    elseif has_data then
      local new_side = u_mouse < Wv
      local f = drag_frame(new_side)
      S.press = { select = true, x = mx_, anchor = f, new_side = new_side }
      R.sel = { f, f }
    end
  end
  if S.press then
    if ImGui.IsMouseDown(ctx, ImGui.MouseButton_Left) then
      if S.press.edge and R.sel then
        R.sel[S.press.edge] = drag_frame(S.press.new_side)
        if R.sel[1] > R.sel[2] then -- dragged past the other edge
          R.sel = { R.sel[2], R.sel[1] }
          S.press.edge = 3 - S.press.edge
        end
      elseif S.press.grip and not S.drag then
        local dx, dy = mx_ - S.press.x, my_ - S.press.y
        if dx * dx + dy * dy > 16 then
          S.drag = {}
          -- A selection that starts on a sound found in the recording is cut
          -- at that sound's first sample.
          local on_sound = false
          for _, so in ipairs(R.sounds) do
            if math.abs(so.s - R.sel[1]) < 1 then on_sound = true; break end
          end
          export_start(math.floor(R.sel[1]), math.floor(R.sel[2]), on_sound)
        end
      elseif S.press.select then
        local f, a = drag_frame(S.press.new_side), S.press.anchor
        R.sel = { math.min(a, f), math.max(a, f) }
      end
    else
      if S.drag then
        if job then
          local target = drop_target()
          if target then
            -- Cmd (Ctrl) held on release: where it was played in the project.
            target.orig = ImGui.GetKeyMods(ctx) & ImGui.Mod_Ctrl ~= 0
            job.drop = target
          else
            job.dropped = true
          end
        end
        S.drag = nil
      end
      if S.press.select and math.abs(mx_ - S.press.x) < 3 then R.sel = nil end
      if S.press.edge and R.sel and R.sel[2] <= R.sel[1] then R.sel = nil end
      S.press = nil
    end
  end
  if S.drag or grip_hover then
    ImGui.SetMouseCursor(ctx, ImGui.MouseCursor_Hand)
  elseif edge_hover or (S.press and S.press.edge) then
    ImGui.SetMouseCursor(ctx, ImGui.MouseCursor_ResizeEW)
  end
  has_sel = R.sel and R.sel[2] > R.sel[1]
  pieces = has_sel and RING.pieces(R.sel[1], R.sel[2], R.S, cap) or {}
  local keep = {}
  for _, p in ipairs(pieces) do keep[#keep + 1] = { u_to_x(p[1]), u_to_x(p[2]) } end

  -- Paint
  local cy, half = y0 + h / 2, h / 2 - 2
  ImGui.DrawList_AddLine(dl, x0, cy, x0 + w, cy, col.mid, 1)
  for _, k in ipairs(keep) do
    ImGui.DrawList_AddRectFilled(dl, math.max(x0, k[1]), y0, math.min(x0 + w, k[2]), y0 + h, col.hi_bg)
  end
  -- The oldest part of the ring, the next to be overwritten, is a little
  -- fainter: from AGE_FADE of the ring's length on, down to AGE_DIM.
  local AGE_FADE, AGE_DIM = 0.85, 0.55
  local fpp = VL / w
  for i = 0, math.floor(w) - 1 do
    local u0 = R.S + i * fpp
    local f0, f1 = RING.span(u0, u0 + fpp, Wv, cap)
    local mx, mn = rec_peak(f0, f1)
    if mx then
      local x = x0 + i
      local c
      if has_sel and f0 >= R.sel[1] and f0 < R.sel[2] then
        c = col.hi
      else
        local age = (Wv - f0) / cap
        c = col.wave
        if age > AGE_FADE then
          c = blend(col.wave, col.bg, 1 - (1 - AGE_DIM) * (age - AGE_FADE) / (1 - AGE_FADE))
        end
      end
      stroke(dl, x, cy, half, mx, mn, R.gain, c)
    end
  end
  -- Where one burst ends and the next begins (the silence between them was
  -- not recorded): a faint line with a tick on top.
  for k, sg in ipairs(R.segs) do
    if k > 1 then
      local x = f_to_x(sg.s)
      if x >= x0 and x <= x0 + w then
        ImGui.DrawList_AddLine(dl, x, y0, x, y0 + h, with_alpha(col.dim, 0x30), 1)
        ImGui.DrawList_AddRectFilled(dl, x - 1, y0, x + 1, y0 + 4, col.dim)
      end
    end
  end
  if VL < cap then draw_edge_fades(dl, x0, y0, w, h, col, keep) end
  draw_zoom_bar(dl, x0, y0, w, RING.bar_start(R.S, Wv, cap), VL / cap, col)
  -- The sounds found inside the bursts: a thin bracket along the bottom.
  for _, so in ipairs(marks_visible() and R.sounds or {}) do
    for _, p in ipairs(RING.pieces(so.s, so.e, R.S, cap)) do
      local a, b = u_to_x(p[1]), u_to_x(p[2])
      if b >= x0 and a <= x0 + w then
        local first = p[1] == RING.u(so.s, R.S, cap)
        a, b = math.max(a, x0), math.min(b, x0 + w)
        ImGui.DrawList_AddLine(dl, a, y0 + h - 2, b, y0 + h - 2, col.dim, 2)
        if first then ImGui.DrawList_AddLine(dl, a, y0 + h - 6, a, y0 + h - 1, col.dim, 1) end
      end
    end
  end
  if has_sel then
    sx1, sx2 = f_to_x(R.sel[1]), f_to_x(R.sel[2])
    if R.sel[2] == R.S then sx2 = u_to_x(R.S + cap) end
    for k, x in ipairs({ sx1, sx2 }) do
      if x >= x0 and x <= x0 + w then
        local grabbed = edge_hover == k or (S.press and S.press.edge == k)
        ImGui.DrawList_AddLine(dl, x, y0, x, y0 + h, col.hi, grabbed and 3 or 1)
      end
    end
  end
  -- While the mouse is over the selection (or dragging it out) it lights up.
  if has_sel and ((grip_hover and not busy) or S.drag) then
    for _, k in ipairs(keep) do
      ImGui.DrawList_AddRectFilled(dl, math.max(x0, k[1]), y0, math.min(x0 + w, k[2]), y0 + h,
        with_alpha(COL_ACCENT, 0x18))
    end
  end
  -- The head: red while the recorder writes, faint while it waits for sound.
  local hx = u_to_x(Wv)
  if hx >= x0 and hx <= x0 + w then
    ImGui.DrawList_AddLine(dl, hx, y0, hx, y0 + h, R.gate and COL_REC or with_alpha(col.text, 0x70), 2)
  end
  if R.playpos >= 0 then
    local x = f_to_x(R.playpos)
    if x >= x0 and x <= x0 + w then ImGui.DrawList_AddLine(dl, x, y0, x, y0 + h, col.text, 1) end
  end

  -- No captions: only a line when something needs attention.
  local info = {}
  if R.W == 0 then
    info[#info + 1] = cfg.rec_gate and 'Waiting for sound above the threshold (see the settings).' or 'Waiting for the input.'
  end
  if R.snap and R.qfull then info[#info + 1] = 'Recording paused: the snapshot held too long. Move the mouse off the strip.' end
  if job and job.state == 'failed' and job.msg then info[#info + 1] = job.msg end
  if job and job.state == 'done' and job.note then info[#info + 1] = job.note end
  header_text(dl, x0 + 6, y0 + 3, info, col.dim)
end

-- The selection following the mouse while it is dragged out.
local function draw_drag_overlay()
  if not S.drag or not R.sel then return end
  local mx, my = ImGui.GetMousePos(ctx)
  local W_, H_ = 190, 46
  -- Offset from the cursor so the arrange, not this window, is under the mouse.
  ImGui.SetNextWindowPos(ctx, mx + 16, my + 14, ImGui.Cond_Always)
  ImGui.SetNextWindowSize(ctx, W_, H_, ImGui.Cond_Always)
  local flags = ImGui.WindowFlags_NoDecoration | ImGui.WindowFlags_NoInputs | ImGui.WindowFlags_NoSavedSettings
    | ImGui.WindowFlags_NoFocusOnAppearing | ImGui.WindowFlags_NoDocking | ImGui.WindowFlags_NoNav
    | ImGui.WindowFlags_TopMost
  local visible = ImGui.Begin(ctx, '##mtt_Recorder_drag', nil, flags)
  if visible then
    local dl = ImGui.GetWindowDrawList(ctx)
    local x0, y0 = ImGui.GetWindowPos(ctx)
    local text_col = ImGui.GetColor(ctx, ImGui.Col_Text)
    ImGui.DrawList_AddRectFilled(dl, x0, y0, x0 + W_, y0 + H_, with_alpha(ImGui.GetColor(ctx, ImGui.Col_WindowBg), 0xF0))
    ImGui.DrawList_AddRect(dl, x0, y0, x0 + W_, y0 + H_, COL_ACCENT, 0, 0, 1)
    local cy = y0 + 18
    local a, b = R.sel[1], R.sel[2]
    local fpp = (b - a) / (W_ - 8)
    for i = 0, W_ - 9 do
      local mx_, mn_ = rec_peak(a + i * fpp, a + (i + 1) * fpp)
      if mx_ then stroke(dl, x0 + 4 + i, cy, 13, mx_, mn_, R.gain, COL_ACCENT) end
    end
    local orig = ImGui.GetKeyMods(ctx) & ImGui.Mod_Ctrl ~= 0
    local label = fmt_time((b - a) / R.srate) .. (orig and '   AS PLAYED' or '')
    ImGui.DrawList_AddText(dl, x0 + 5, y0 + H_ - 15, text_col, label)
    ImGui.End(ctx)
  end
end

----------------------------------------------------------------- settings
-- As FMOD Sync Mini: a floating window over the docker, sections with a
-- title rule, a label column with tooltips, the controls at its right.
local LABEL_W = 190
local CONTROL_W = 320

-- Tooltip for the item just drawn, also while it is disabled (as in mtt_FmodSync).
local function tip(text)
  if text and text ~= '' and ImGui.IsItemHovered(ctx, ImGui.HoveredFlags_AllowWhenDisabled) then
    if ImGui.BeginTooltip(ctx) ~= false then
      ImGui.PushTextWrapPos(ctx, ImGui.GetFontSize(ctx) * 30)
      ImGui.Text(ctx, text)
      ImGui.PopTextWrapPos(ctx)
      ImGui.EndTooltip(ctx)
    end
  end
end

local function setting_label(text, help)
  ImGui.AlignTextToFramePadding(ctx)
  ImGui.Text(ctx, text)
  tip(help)
  ImGui.SameLine(ctx, LABEL_W)
end

local function slider(id, key, lo, hi, fmt, apply_on_release)
  ImGui.SetNextItemWidth(ctx, CONTROL_W)
  local v = S.pending and S.pending[key] or cfg[key]
  local changed, nv = ImGui.SliderDouble(ctx, id, v, lo, hi, fmt, ImGui.SliderFlags_AlwaysClamp)
  if apply_on_release then
    -- Applied when released: a change empties the recording.
    if changed then S.pending = S.pending or {}; S.pending[key] = nv end
    if ImGui.IsItemDeactivatedAfterEdit(ctx) and S.pending and S.pending[key] then
      cfg[key] = math.floor(S.pending[key] + 0.5)
      S.pending[key] = nil
      save_cfg(key)
    end
  elseif changed then
    cfg[key] = nv
    save_cfg(key)
  end
end

local function checkbox(label, key)
  local changed, v = ImGui.Checkbox(ctx, label, cfg[key])
  if changed then cfg[key] = v; save_cfg(key) end
  return changed
end

local function draw_level_meter(w)
  local x, y = ImGui.GetCursorScreenPos(ctx)
  local h = ImGui.GetFrameHeight(ctx)
  local dl = ImGui.GetWindowDrawList(ctx)
  local function db_x(db) return x + clamp((db + 100) / 100, 0, 1) * w end
  local lvl = R.alive and R.level > 0 and 20 * math.log(R.level, 10) or -100
  local by1, by2 = y + h / 2 - 3, y + h / 2 + 3
  ImGui.DrawList_AddRectFilled(dl, x, by1, x + w, by2, ImGui.GetColor(ctx, ImGui.Col_FrameBg))
  local over = not cfg.rec_gate or lvl >= cfg.rec_threshold
  ImGui.DrawList_AddRectFilled(dl, x, by1, db_x(lvl), by2, over and COL_ACCENT
    or ImGui.GetColor(ctx, ImGui.Col_TextDisabled))
  if cfg.rec_gate then
    local tx = db_x(cfg.rec_threshold)
    ImGui.DrawList_AddLine(dl, tx, by1 - 3, tx, by2 + 3, ImGui.GetColor(ctx, ImGui.Col_Text), 1)
  end
  ImGui.Dummy(ctx, w, h)
end

-- The inputs REAPER offers: each one mono, then each adjacent pair stereo.
local function input_choices()
  local n = reaper.GetNumAudioInputs()
  local list = {}
  for i = 0, n - 1 do
    list[#list + 1] = { v = i, label = 'Mono: ' .. (reaper.GetInputChannelName(i) or ('In ' .. (i + 1))) }
  end
  for i = 0, n - 2 do
    list[#list + 1] = { v = 1024 + i, label = string.format('Stereo: %s / %s',
      reaper.GetInputChannelName(i) or ('In ' .. (i + 1)), reaper.GetInputChannelName(i + 1) or ('In ' .. (i + 2))) }
  end
  return list
end

local function draw_input_combo()
  local list = input_choices()
  local preview = 'Input ' .. tostring(cfg.rec_input)
  for _, c in ipairs(list) do if c.v == cfg.rec_input then preview = c.label end end
  ImGui.SetNextItemWidth(ctx, CONTROL_W)
  if ImGui.BeginCombo(ctx, '##input', preview) then
    for k, c in ipairs(list) do
      ImGui.PushID(ctx, k)
      if ImGui.Selectable(ctx, c.label, c.v == cfg.rec_input) then
        cfg.rec_input = c.v
        save_cfg('rec_input')
        CT.check = 0
      end
      ImGui.PopID(ctx)
    end
    ImGui.EndCombo(ctx)
  end
end

local function draw_settings()
  ImGui.SeparatorText(ctx, 'Capture track')
  local status = recorder_status()
  setting_label('This project', 'A track at the end of the project, armed with input monitoring and record mode "none" (REAPER\'s own recording ignores it), master send off. mtt_Recorder.jsfx on it keeps the input.')
  if status == 'ok' then
    ImGui.Text(ctx, string.format('running, %s, %.0f s kept', R.nch == 2 and 'stereo' or 'mono', R.cap / R.srate))
  elseif status == 'no_inputs' then ImGui.TextDisabled(ctx, 'REAPER has no audio inputs')
  elseif status == 'no_track' then ImGui.TextDisabled(ctx, 'no capture track')
  elseif status == 'no_fx' then ImGui.TextDisabled(ctx, 'the recorder is missing from the track')
  elseif status == 'stopped' then ImGui.TextDisabled(ctx, 'not running (audio device stopped?)')
  else ImGui.TextDisabled(ctx, 'an older version (updating it loses its recording)') end
  if status == 'no_track' or status == 'no_fx' or status == 'old' then
    ImGui.SetCursorPosX(ctx, LABEL_W)
    recorder_buttons(status)
  end
  if install_error then
    ImGui.SetCursorPosX(ctx, LABEL_W)
    ImGui.TextColored(ctx, COL_REC, install_error)
  end
  setting_label('Auto-create', 'Every project gets its capture track by itself, also after it was deleted. If adding fails, the script does not keep retrying.')
  if checkbox('Add the capture track to every project##auto_track', 'auto_track') then CT.auto_attempted = false end
  setting_label('Show', 'The capture track is hidden in the arrange and the mixer unless this is on.')
  if checkbox('Show the capture track##show_track', 'show_track') then CT.check = 0 end
  setting_label('Input', 'What the capture track records. A stereo pair keeps two channels (half as long a buffer). Changing between mono and stereo clears the recording.')
  draw_input_combo()

  ImGui.SeparatorText(ctx, 'Recorder')
  setting_label('Level', 'What reaches the recorder now; the line is the threshold.')
  draw_level_meter(CONTROL_W)
  setting_label('Low-cut', 'Applies a 30 Hz 24 dB/oct high-pass filter to the input (replacing the 20 Hz DC blocker). On by default; affects the gate, meter, and recorded audio.')
  checkbox('30 Hz low-cut (24 dB/oct)##rec_lowcut', 'rec_lowcut')
  setting_label('Gate', 'On: the recorder writes only while the input is above the threshold, so silence takes no room. Off: it records all the time.')
  checkbox('Record only above the threshold##rec_gate', 'rec_gate')
  ImGui.BeginDisabled(ctx, not cfg.rec_gate)
  setting_label('Threshold', 'The recorder writes only while the input is above this.')
  slider('##thr', 'rec_threshold', -100, -20, '%.0f dB')
  setting_label('Pre-roll', 'Kept from just before the input crossed the threshold, so that attacks are whole.')
  slider('##pre', 'rec_preroll', 0, 1000, '%.0f ms')
  setting_label('Hold', 'How long the recorder goes on after the input fell under the threshold, so that tails and short pauses stay.')
  slider('##hold', 'rec_hold', 0, 5000, '%.0f ms')
  ImGui.EndDisabled(ctx)
  local len_max = rec_len_max()
  setting_label('Keep', "How much the recorder keeps. The most it can hold depends on the input's channels and the sample rate. Changing it clears the recording.")
  slider('##len', 'rec_length', REC_LEN_MIN, len_max, '%.0f s', true)
  ImGui.SameLine(ctx)
  ImGui.TextDisabled(ctx, REC_LEN_MIN .. ' to ' .. len_max .. ' s')
  if R.alive then
    ImGui.SetCursorPosX(ctx, LABEL_W)
    if ImGui.Button(ctx, 'Clear recording') then wr(L.CLEAR, rd(L.CLEAR) + 1) end
  end

  ImGui.SeparatorText(ctx, 'Display')
  setting_label('Dynamics', 'How the waveform is drawn: 1 = linear, as REAPER draws it; lower values compress it, so quiet sounds show and loud peaks stay inside.')
  slider('##gamma', 'wave_gamma', 0.25, 1, '%.2f')
  setting_label('Background', "Shared across all docked MTT scripts. Off follows REAPER's theme background.")
  ui.bg_setting()

  ImGui.SeparatorText(ctx, 'Sounds')
  setting_label('Sensitivity', 'How far a sound must rise above the noise floor, and out of a dip, to count as one.')
  slider('##sens', 'take_sens', 4, 40, '%.0f dB')
  setting_label('Gap', 'The shortest quiet stretch (or dip) that separates two sounds.')
  slider('##gap', 'take_gap', 20, 2000, '%.0f ms')

  ImGui.SeparatorText(ctx, 'Drag to the arrange')
  setting_label('Handles', 'Extra audio kept in the file before and after the item (within the same burst), to extend it or fade it later.')
  slider('##handles', 'drop_handles', 0, 5000, '%.0f ms')
  setting_label('Snap', "Dropped recordings land on the grid while REAPER's snapping is on.")
  checkbox('Snap to grid##drop_snap', 'drop_snap')
  setting_label('As played', 'Release the drag with Cmd (Ctrl) held: the item lands where it was played in the project, on the track under the mouse. Only for what was recorded while the project played.')
  ImGui.TextDisabled(ctx, 'Cmd + drop')
  setting_label('Files', 'Where dropped recordings are written: the project recording folder.')
  ImGui.TextDisabled(ctx, reaper.GetProjectPath())
end

------------------------------------------------------------------- frame
local function frame()
  local now = reaper.time_precise()
  capture_scan(now)
  recorder_update(now)
  -- Automatically replace the recorder JSFX when its protocol differs from the
  -- script's. Wait past the JSFX gmem takeover delay (0.3 s) after a tab switch,
  -- and attempt at most once per mismatch until the protocol aligns again.
  if R.alive and R.proto_ok then
    CT.update_attempted = false
  elseif CT.track and CT.fx_idx and R.alive and not R.proto_ok
    and not CT.update_attempted and now - CT.tab_time > 0.5 then
    CT.update_attempted = true
    install_capture(true)
    CT.fx_idx = CT.track and find_recorder(CT.track) or nil
  end
  export_step(now)
  peak_jobs_step()

  S.rec_hover = false
  push_style()
  ImGui.SetNextWindowSize(ctx, 1200, 160, ImGui.Cond_FirstUseEver)
  local visible, open = ImGui.Begin(ctx, 'mtt_Recorder', true,
    ImGui.WindowFlags_NoCollapse | ImGui.WindowFlags_NoScrollbar | ImGui.WindowFlags_NoScrollWithMouse)
  if visible then

    local x0, y0 = ImGui.GetCursorScreenPos(ctx)
    local w, h = ImGui.GetContentRegionAvail(ctx)
    w, h = math.max(w, 40), math.max(h, 30)
    local gs = ImGui.GetFrameHeight(ctx)
    S.gear_rect = { x0 + w - gs, y0 + h - gs, x0 + w, y0 + h } -- bottom right corner
    local dl = ImGui.GetWindowDrawList(ctx)

    -- Space plays / stops REAPER while the strip has the focus (as in mtt_FmodSync).
    if ImGui.IsWindowFocused(ctx, ImGui.FocusedFlags_RootAndChildWindows)
      and not ImGui.IsAnyItemActive(ctx) and ImGui.IsKeyPressed(ctx, ImGui.Key_Space, false) then
      reaper.Main_OnCommand(40044, 0) -- Transport: Play/stop
    end

    -- The gear is submitted before the waveform it sits on, so it gets the mouse
    -- first (with overlapping items the first one submitted takes the hover).
    ImGui.SetCursorScreenPos(ctx, S.gear_rect[1], S.gear_rect[2])
    if ImGui.InvisibleButton(ctx, '##gear', gs, gs) then ImGui.OpenPopup(ctx, 'mtt_Recorder_settings') end
    local gear_hovered, gear_held = ImGui.IsItemHovered(ctx), ImGui.IsItemActive(ctx)
    tip('Settings')
    local settings_open = ImGui.IsPopupOpen(ctx, 'mtt_Recorder_settings')
    ImGui.SetCursorScreenPos(ctx, x0, y0)

    local col = wave_colors()
    local status = recorder_status()
    if status == 'ok' then
      ImGui.InvisibleButton(ctx, '##wave', w, h,
        ImGui.ButtonFlags_MouseButtonLeft | ImGui.ButtonFlags_MouseButtonRight)
      ImGui.DrawList_AddRectFilled(dl, x0, y0, x0 + w, y0 + h, col.bg)
      ImGui.DrawList_PushClipRect(dl, x0, y0, x0 + w, y0 + h, true)
      draw_recorder_view(x0, y0, w, h, dl, col)
      ImGui.DrawList_PopClipRect(dl)
    else
      if S.listen then listen_stop(); S.listen = false end
      S.press, S.drag = nil, nil
      ImGui.SetCursorScreenPos(ctx, x0 + 8, y0 + 6)
      draw_recorder_message(status)
    end

    -- The gear shows only while the mouse is over the strip (or its settings
    -- are open), a little faded; it lights up under the mouse.
    local r = S.gear_rect
    if settings_open or marks_visible() then
      if gear_hovered or settings_open then
        ImGui.DrawList_AddRectFilled(dl, r[1], r[2], r[3], r[4],
          ImGui.GetColor(ctx, gear_held and ImGui.Col_ButtonActive or ImGui.Col_ButtonHovered))
      end
      paint_gear(dl, math.floor(r[1]), math.floor(r[2]), gs, settings_open and COL_ACCENT
        or gear_hovered and ImGui.GetColor(ctx, ImGui.Col_Text) or ImGui.GetColor(ctx, ImGui.Col_TextDisabled, 0.8))
    end
    -- The settings open in a floating window over the docker (as FMOD Sync Mini).
    ImGui.SetNextWindowSizeConstraints(ctx, 560, 0, 900, 760)
    if ImGui.BeginPopup(ctx, 'mtt_Recorder_settings') then
      draw_settings()
      ImGui.EndPopup(ctx)
    end
    -- Replace the content clip for the window outline only.
    local wx, wy = ImGui.GetWindowPos(ctx)
    local ww, wh = ImGui.GetWindowSize(ctx)
    ImGui.DrawList_PushClipRect(dl, wx, wy, wx + ww, wy + wh, false)
    ImGui.DrawList_AddRect(dl, wx, wy, wx + ww, wy + wh, ImGui.GetColor(ctx, ImGui.Col_Separator), 0, 0, 1)
    ImGui.DrawList_PopClipRect(dl)
    ImGui.End(ctx)
  end
  draw_drag_overlay()
  pop_style()
  -- The recorder's snapshot holds while the strip holds still (mouse over it,
  -- a press, a listen, a drag-out) and while an export is still fetching.
  local fetching = job and (job.state == 'request' or job.state == 'wait')
  recorder_hold(R.alive and (S.rec_hover or S.press or S.listen or S.drag or fetching) and true or false)
  return open
end

local cleaned = false
local function cleanup()
  if cleaned then return end
  cleaned = true
  rec_play_stop()
  close_send_now()
  recorder_hold(false)
  if job and job.state ~= 'done' and job.state ~= 'failed' then export_cancel() end
  reaper.gmem_attach(prev_gmem or '')
end

-- A script error stops the script and writes where it happened to REAPER's console.
local function loop()
  local ok, open = xpcall(frame, debug.traceback)
  if not ok then
    reaper.ShowConsoleMsg('\nmtt_Recorder stopped on an error:\n' .. tostring(open) .. '\n')
    cleanup()
    return
  end
  if open then reaper.defer(loop) end
end

reaper.atexit(cleanup)
reaper.defer(loop)
