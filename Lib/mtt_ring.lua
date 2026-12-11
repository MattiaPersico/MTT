-- mtt_ring.lua
-- The ring view of the MTT recorder strips (mtt_dock, mtt_Recorder): the
-- recorder's ring buffer shown as it is, a head running from left to right
-- that writes the newest sound over the oldest and starts again at the left.
-- Turning the ring (Shift+wheel in the scripts) moves the content and the
-- head together, so any moment can be brought to the middle.
--
-- Not an action: loaded with dofile by the scripts, found as mtt_ui.lua is
-- (beside the script, or in Lib/ up to three folders above it). Pure Lua: no
-- reaper.*, no ImGui, so it runs on its own in .scratch tests.
--
-- The model. Frames are numbered from the recorder's first one; Wv is the
-- newest frame shown (where the head stands) and cap the ring's length. The
-- strip shows the window [S, S + L) of the ring unrolled at the head: a
-- window position u below Wv is that frame itself; from Wv on it is the
-- older frame u - cap, which the head overwrites next. S stays in
-- (Wv - cap, Wv], so the head sits (Wv - S) frames from the left edge.
-- Frames before 0 were never recorded (the ring is not full yet).

local M = {}

M.VERSION = 1

-- The same window, its start brought back into (Wv - cap, Wv].
function M.norm(S, Wv, cap)
  return Wv - (Wv - S) % cap
end

-- The frame at window position u.
function M.real(u, Wv, cap)
  if u < Wv then return u end
  return u - cap
end

-- The window position of frame f (Wv - cap <= f <= Wv).
function M.u(f, S, cap)
  if f >= S then return f end
  return f + cap
end

-- The frames a stretch [u0, u1) of the window shows, as one span. A stretch
-- across the head shows only its part before the head.
function M.span(u0, u1, Wv, cap)
  if u1 <= Wv then return u0, u1 end
  if u0 >= Wv then return u0 - cap, u1 - cap end
  return u0, Wv
end

-- Where the live window goes when the head moved on to Wv. follow: the head
-- was in the window, so the window keeps it there; zoomed in, once the head
-- leaves the right edge, the window turns a page (the head starts again at
-- the left). Not following, the window holds its frames while they last.
-- Returns the new S.
function M.follow(S, L, Wv, cap, follow)
  if L >= cap then return M.norm(S, Wv, cap) end
  if follow then
    if Wv - S > L or Wv < S then return Wv end
    return S
  end
  return M.norm(S, Wv, cap)
end

-- The frame under window position u for a drag that started on one side of
-- the head (new_side: before it, the newer frames; else after it, the older
-- ones): it never crosses the head, where the newest frame meets the oldest.
function M.drag_real(u, Wv, cap, new_side)
  if new_side then
    if u > Wv then u = Wv end
    return u
  end
  if u < Wv then u = Wv end
  return u - cap
end

-- The pieces of the window (as { u0, u1 } pairs) a span of frames [a, b]
-- covers: one, or two when it runs past the window's right edge and goes on
-- at the left (in a ring the frames there follow each other).
function M.pieces(a, b, S, cap)
  local ua, ub = M.u(a, S, cap), M.u(b, S, cap)
  if b == S then ub = S + cap end -- its end is the window's last position
  if ua <= ub then return { { ua, ub } } end
  return { { ua, S + cap }, { S, ub } }
end

-- Where the window sits in the ring, for a zoom bar running from the oldest
-- frame (0) to the newest (1): the start of the window as a fraction.
function M.bar_start(S, Wv, cap)
  return ((S - Wv + cap) % cap) / cap
end

-- Zoom and turn: the window of length L becomes nl long, the window position
-- under the mouse (at fraction t of the width) stays put, then the ring turns
-- by `turn` windows. Returns the new S and whether the head is in the window
-- (the live window follows it from then on).
function M.wheel(S, L, nl, t, turn, Wv, cap)
  local u_mouse = S + t * L
  local ns = u_mouse - t * nl - turn * nl
  ns = M.norm(ns, Wv, cap)
  return ns, Wv - ns <= nl
end

return M
