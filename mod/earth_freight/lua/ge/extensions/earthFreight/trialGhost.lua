-- Time Trials ghosts: the path of a run, kept so a later run can race it. The path is where the car was every few
-- tenths of a second from GO, in metres east and north of the start, so it needs no game positions and Earth moving its
-- world can't shift it. From a path the game works out:
--   * where the ghost is at a moment of the clock (the ghost ball), and
--   * the live gap: the point of the path nearest the car, and how much sooner or later the ghost was there.
-- Pure maths; no game globals. The same path is kept on the PC (your best) and on the server (the week's fastest).
--
-- A path as kept and sent: { v = 1, dt = seconds between points, lat, lon = the start, time = the run's time,
-- e = { east }, n = { north } } with e and n in decimetres, each point after the first as the change from the one before
-- (small numbers, so the path stays small to keep and send).
local trialTimer = require('earthFreight/trialTimer')
local M = {}

-- Seconds between points as recorded; a long run is thinned so it keeps at most MAX_POINTS (about 10 KB to send).
M.STEP = 0.25
M.MAX_POINTS = 1200
-- The gap is only shown while the car is this close to the ghost's path (off it, there's nothing fair to compare).
M.OFF_PATH_METRES = 40
-- The nearest point is looked for this many points back and ahead of the last one found.
M.LOOK_BACK, M.LOOK_AHEAD = 20, 120

local function finite(v) return type(v) == 'number' and v == v and v > -math.huge and v < math.huge end

-- ----- Recording -----
-- A recorder for a run from start ({ lat, lon }): add(clock, lat, lon) every frame while the run is on (clock is the
-- run's, from GO), then finish(time) gives the path.
function M.recorder(start)
  local r = { start = { lat = start.lat, lon = start.lon }, xs = {}, ys = {}, last = nil }
  function r:add(clock, lat, lon)
    if not finite(clock) or not finite(lat) or not finite(lon) then return end
    local x, y = trialTimer.offset(self.start, lat, lon)
    local prev = self.last
    -- A point every STEP seconds, placed between the last frame and this one where the clock passed it.
    local k = #self.xs
    while k * M.STEP <= clock + 1e-9 do
      local at = k * M.STEP
      local px, py = x, y
      if prev and clock > prev.clock then
        local f = (at - prev.clock) / (clock - prev.clock)
        if f < 0 then f = 0 elseif f > 1 then f = 1 end
        px, py = prev.x + (x - prev.x) * f, prev.y + (y - prev.y) * f
      end
      k = k + 1
      self.xs[k], self.ys[k] = px, py
      if k > M.MAX_POINTS * 8 then break end
    end
    self.last = { clock = clock, x = x, y = y }
  end
  function r:finish(time)
    if not finite(time) or time <= 0 or #self.xs < 2 then return nil end
    local xs, ys, step = self.xs, self.ys, M.STEP
    -- The finish itself as the last point.
    if self.last then xs[#xs + 1], ys[#ys + 1] = self.last.x, self.last.y end
    while #xs > M.MAX_POINTS do
      local nx, ny = {}, {}
      for i = 1, #xs, 2 do nx[#nx + 1], ny[#ny + 1] = xs[i], ys[i] end
      xs, ys, step = nx, ny, step * 2
    end
    local e, n = {}, {}
    local lx, ly = 0, 0
    for i = 1, #xs do
      local dx, dy = math.floor(xs[i] * 10 + 0.5), math.floor(ys[i] * 10 + 0.5)
      e[i], n[i] = dx - lx, dy - ly
      lx, ly = dx, dy
    end
    return { v = 1, dt = step, lat = self.start.lat, lon = self.start.lon, time = math.floor(time * 1000 + 0.5) / 1000, e = e, n = n }
  end
  return r
end

-- ----- Checking one that came from a save or the server -----
-- The path, checked: nil when it doesn't add up. near: the track's start ({ lat, lon }), which the path must start at.
function M.clean(raw, near)
  if type(raw) ~= 'table' or raw.v ~= 1 then return nil end
  local dt, time = tonumber(raw.dt), tonumber(raw.time)
  if not finite(dt) or dt < 0.05 or dt > 8 or not finite(time) or time <= 0 or time > 86400 then return nil end
  if not finite(raw.lat) or not finite(raw.lon) or math.abs(raw.lat) > 90 or math.abs(raw.lon) > 180 then return nil end
  if type(raw.e) ~= 'table' or type(raw.n) ~= 'table' or #raw.e ~= #raw.n or #raw.e < 2 or #raw.e > M.MAX_POINTS + 1 then
    return nil
  end
  if near then
    local ex, ny = trialTimer.offset(near, raw.lat, raw.lon)
    if math.sqrt(ex * ex + ny * ny) > 50 then return nil end
  end
  local e, n = {}, {}
  for i = 1, #raw.e do
    local a, b = raw.e[i], raw.n[i]
    if not finite(a) or not finite(b) or a ~= math.floor(a) or b ~= math.floor(b) or math.abs(a) > 2e6 or math.abs(b) > 2e6 then
      return nil
    end
    e[i], n[i] = a, b
  end
  return { v = 1, dt = dt, lat = raw.lat, lon = raw.lon, time = time, e = e, n = n }
end

-- ----- Racing one -----
-- A path ready to race: { start, time, xs, ys, ts } in metres and seconds.
function M.load(path)
  if not path then return nil end
  local g = { start = { lat = path.lat, lon = path.lon }, time = path.time, xs = {}, ys = {}, ts = {}, hint = 1 }
  local x, y = 0, 0
  for i = 1, #path.e do
    x, y = x + path.e[i], y + path.n[i]
    g.xs[i], g.ys[i] = x / 10, y / 10
    g.ts[i] = math.min((i - 1) * path.dt, path.time)
  end
  -- The last point is the finish, at the run's time.
  g.ts[#g.ts] = path.time
  return g
end

-- Where the ghost is at clock seconds from GO: east, north of the start (it waits at the finish once it's there).
function M.at(g, clock)
  local ts, n = g.ts, #g.ts
  if clock <= 0 then return g.xs[1], g.ys[1] end
  if clock >= ts[n] then return g.xs[n], g.ys[n] end
  -- The points are evenly spaced in time, except the finish.
  local dt = ts[2] - ts[1]
  local i = dt > 0 and math.max(1, math.min(n - 1, math.floor(clock / dt) + 1)) or 1
  while i < n - 1 and ts[i + 1] < clock do i = i + 1 end
  while i > 1 and ts[i] > clock do i = i - 1 end
  local span = ts[i + 1] - ts[i]
  local f = span > 0 and (clock - ts[i]) / span or 0
  return g.xs[i] + (g.xs[i + 1] - g.xs[i]) * f, g.ys[i] + (g.ys[i + 1] - g.ys[i]) * f
end

-- Where the ghost is at clock, in latitude and longitude.
function M.latLon(g, clock)
  local x, y = M.at(g, clock)
  return trialTimer.shift(g.start, x, y)
end

-- The live gap for the car at lat, lon with the run's clock: clock minus when the ghost was at the nearest spot of its
-- path (less than 0: ahead of it). nil off the path. Looks near where it found the car last time, so it costs a few
-- sums a frame.
function M.gap(g, lat, lon, clock)
  if not finite(lat) or not finite(lon) or not finite(clock) then return nil end
  local x, y = trialTimer.offset(g.start, lat, lon)
  local n = #g.xs
  local from, to = math.max(1, g.hint - M.LOOK_BACK), math.min(n - 1, g.hint + M.LOOK_AHEAD)
  local best, bestI, bestF
  for i = from, to do
    local ax, ay, bx, by = g.xs[i], g.ys[i], g.xs[i + 1], g.ys[i + 1]
    local sx, sy = bx - ax, by - ay
    local len2 = sx * sx + sy * sy
    local f = len2 > 0 and ((x - ax) * sx + (y - ay) * sy) / len2 or 0
    if f < 0 then f = 0 elseif f > 1 then f = 1 end
    local dx, dy = ax + sx * f - x, ay + sy * f - y
    local d2 = dx * dx + dy * dy
    if not best or d2 < best then best, bestI, bestF = d2, i, f end
  end
  if not best or best > M.OFF_PATH_METRES * M.OFF_PATH_METRES then return nil end
  g.hint = bestI
  local ghostTime = g.ts[bestI] + (g.ts[bestI + 1] - g.ts[bestI]) * bestF
  return clock - ghostTime
end

return M
