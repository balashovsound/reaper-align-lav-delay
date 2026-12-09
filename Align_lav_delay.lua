-- Align_lav_delay.lua  (v2)
-- Aligns every item on the BOTTOM selected track to the overlapping item on the TOP selected track
-- by measuring pure time delay (cross-correlation). No polarity inversion.
--
-- Usage: select exactly TWO tracks (top = reference, bottom = to be aligned), run the script.
-- Pass 1: each pair measured on its own. Pass 2: weak pairs are re-searched in a narrow window
-- around the delay of the nearest good neighbour (receiver drift is slow).
-- Colours: red = skipped, orange = neighbour's delay applied without confirmation.

local MAX_LAG_MS  = 50        -- pass 1 search range, +/- ms
local MODE        = "contents" -- "contents" = shift take start offset, "position" = move item
local MIN_OVERLAP = 0.4       -- seconds; shorter overlaps are skipped
local MAX_WIN     = 4.0       -- seconds of overlap used for the coarse search
local FINE_WIN    = 3.0       -- seconds used for the fine search
local MIN_CORR    = 0.08      -- pass 1 threshold (normalised correlation)
local NARROW_MS   = 3.0       -- pass 2 half-width around neighbour's delay
local MIN_CORR_NARROW = 0.03  -- pass 2 threshold
local NEIGHBOUR_S = 60        -- max distance (s) to take a neighbour's delay from
local FALLBACK    = "neighbour" -- "neighbour" = apply neighbour's delay if still weak (orange), "none" = skip (red)
local PREPROC     = "band"    -- "band" = 100-3000 Hz band-pass, "preemph" = old pre-emphasis
local HP_HZ, LP_HZ = 100, 3000
local COARSE_SR   = 8000
local FINE_SR     = 48000

local function msg(s) reaper.ShowConsoleMsg(tostring(s) .. "\n") end

local function get_samples(take, sr, t0, dur)
  local n = math.floor(dur * sr)
  if n < 16 then return nil end
  local acc = reaper.CreateTakeAudioAccessor(take)
  local buf = reaper.new_array(n)
  local ret = reaper.GetAudioAccessorSamples(acc, sr, 1, t0, n, buf)
  reaper.DestroyAudioAccessor(acc)
  if ret ~= 1 then return nil end
  local t = buf.table()
  local out = {}
  if PREPROC == "band" then
    local dt = 1 / sr
    local rch = 1 / (2 * math.pi * HP_HZ)
    local ah = rch / (rch + dt)
    local rcl = 1 / (2 * math.pi * LP_HZ)
    local al = dt / (rcl + dt)
    local px, hy, l1, l2 = 0, 0, 0, 0
    for i = 1, n do
      local x = t[i]
      hy = ah * (hy + x - px); px = x
      l1 = l1 + al * (hy - l1)
      l2 = l2 + al * (l1 - l2)
      out[i] = l2
    end
  else
    local prev = 0
    for i = 1, n do local x = t[i]; out[i] = x - prev; prev = x end
  end
  return out, n
end

-- c(d) = sum a[i] * b[i+d], normalised. d>0 means B lags behind A.
local function xcorr(a, b, n, dmin, dmax)
  local ea, eb = 0, 0
  for i = 1, n do ea = ea + a[i] * a[i]; eb = eb + b[i] * b[i] end
  if ea <= 0 or eb <= 0 then return nil end
  local norm = math.sqrt(ea * eb)
  local best, bestd = -2, 0
  for d = dmin, dmax do
    local s = 0
    local i0 = (d < 0) and (1 - d) or 1
    local i1 = (d > 0) and (n - d) or n
    for i = i0, i1 do s = s + a[i] * b[i + d] end
    s = s / norm
    if s > best then best = s; bestd = d end
  end
  return bestd, best
end

-- returns shift (seconds, B lags A by this much) and correlation, or nil
local function measure(m, centre_ms, half_ms)
  local lo = math.floor((centre_ms - half_ms) / 1000 * COARSE_SR)
  local hi = math.ceil((centre_ms + half_ms) / 1000 * COARSE_SR)
  local dur = math.min(m.ov, MAX_WIN)
  local a, n = get_samples(m.ref.tk, COARSE_SR, m.t0 - m.ref.pos, dur)
  local b = get_samples(m.tk, COARSE_SR, m.t0 - m.pos, dur)
  if not (a and b) then return nil end
  if n < 4 * math.max(math.abs(lo), math.abs(hi)) then return nil end
  local dc = xcorr(a, b, n, lo, hi)
  if not dc then return nil end

  local fdur = math.min(m.ov, FINE_WIN)
  local a2, n2 = get_samples(m.ref.tk, FINE_SR, m.t0 - m.ref.pos, fdur)
  local b2 = get_samples(m.tk, FINE_SR, m.t0 - m.pos, fdur)
  if not (a2 and b2) then return nil end
  local centre = dc * (FINE_SR / COARSE_SR)
  local df, cf = xcorr(a2, b2, n2, centre - 12, centre + 12)
  if not df then return nil end
  return df / FINE_SR, cf
end

local function apply_shift(m, shift)
  if MODE == "position" then
    reaper.SetMediaItemInfo_Value(m.it, "D_POSITION", m.pos - shift)
  else
    local rate = reaper.GetMediaItemTakeInfo_Value(m.tk, "D_PLAYRATE")
    local off = reaper.GetMediaItemTakeInfo_Value(m.tk, "D_STARTOFFS")
    reaper.SetMediaItemTakeInfo_Value(m.tk, "D_STARTOFFS", off + shift * rate)
  end
end

local function colour(m, r, g, b)
  reaper.SetMediaItemInfo_Value(m.it, "I_CUSTOMCOLOR", reaper.ColorToNative(r, g, b) | 0x1000000)
end

local function main()
  if reaper.CountSelectedTracks(0) ~= 2 then
    reaper.ShowMessageBox("Select exactly two tracks: top = reference, bottom = to align.", "Align lav delay", 0)
    return
  end
  local trA = reaper.GetSelectedTrack(0, 0)
  local trB = reaper.GetSelectedTrack(0, 1)
  if reaper.GetMediaTrackInfo_Value(trA, "IP_TRACKNUMBER") > reaper.GetMediaTrackInfo_Value(trB, "IP_TRACKNUMBER") then
    trA, trB = trB, trA
  end

  local refs = {}
  for i = 0, reaper.CountTrackMediaItems(trA) - 1 do
    local it = reaper.GetTrackMediaItem(trA, i)
    local tk = reaper.GetActiveTake(it)
    if tk and not reaper.TakeIsMIDI(tk) then
      local p = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
      refs[#refs + 1] = { it = it, tk = tk, pos = p, fin = p + reaper.GetMediaItemInfo_Value(it, "D_LENGTH") }
    end
  end

  -- collect pairs
  local pairs_ = {}
  for i = 0, reaper.CountTrackMediaItems(trB) - 1 do
    local it = reaper.GetTrackMediaItem(trB, i)
    local tk = reaper.GetActiveTake(it)
    if tk and not reaper.TakeIsMIDI(tk) then
      local p = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
      local e = p + reaper.GetMediaItemInfo_Value(it, "D_LENGTH")
      local ref, bestov = nil, 0
      for _, r in ipairs(refs) do
        local ov = math.min(e, r.fin) - math.max(p, r.pos)
        if ov > bestov then bestov = ov; ref = r end
      end
      if ref and bestov >= MIN_OVERLAP then
        pairs_[#pairs_ + 1] = { it = it, tk = tk, pos = p, ref = ref, ov = bestov, t0 = math.max(p, ref.pos) }
      end
    end
  end

  reaper.ClearConsole()
  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)

  -- pass 1 (measure everything first, apply afterwards)
  local good = {}
  for _, m in ipairs(pairs_) do
    local s, c = measure(m, 0, MAX_LAG_MS)
    m.shift, m.corr = s, c
    if s and c >= MIN_CORR then m.good = true; good[#good + 1] = m end
  end

  -- pass 2 for weak pairs
  local n_ok, n_nb, n_skip = 0, 0, 0
  for _, m in ipairs(pairs_) do
    if m.good then
      apply_shift(m, m.shift)
      n_ok = n_ok + 1
      msg(string.format("%9.2f s  shift %+7.2f ms  corr %.2f", m.pos, m.shift * 1000, m.corr))
    else
      local nb, bd = nil, math.huge
      for _, g in ipairs(good) do
        local d = math.abs(g.pos - m.pos)
        if d < bd then bd = d; nb = g end
      end
      local done = false
      if nb and bd <= NEIGHBOUR_S then
        local s, c = measure(m, nb.shift * 1000, NARROW_MS)
        if s and c >= MIN_CORR_NARROW then
          apply_shift(m, s)
          n_ok = n_ok + 1; done = true
          msg(string.format("%9.2f s  shift %+7.2f ms  corr %.2f  (narrow, near %.0f s)", m.pos, s * 1000, c, nb.pos))
        elseif FALLBACK == "neighbour" then
          apply_shift(m, nb.shift)
          colour(m, 255, 160, 0)
          n_nb = n_nb + 1; done = true
          msg(string.format("%9.2f s  shift %+7.2f ms  NEIGHBOUR'S delay, unverified (orange)", m.pos, nb.shift * 1000))
        end
      end
      if not done then
        colour(m, 255, 0, 0)
        n_skip = n_skip + 1
        msg(string.format("%9.2f s  SKIPPED (corr %s) - check by hand", m.pos, m.corr and string.format("%.2f", m.corr) or "n/a"))
      end
    end
  end

  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock("Align lav delay", -1)
  msg(string.format("\nAligned: %d, neighbour delay (orange): %d, skipped (red): %d", n_ok, n_nb, n_skip))
end

main()
