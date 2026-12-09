-- A Time Trials run: its states, the gates in the order they are driven, when the car crosses each one and the clock.
-- Written for Earth Freight from its own spec. Pure maths, no game calls: the car is given each frame as latitude,
-- longitude and height, so BeamNG.Earth moving its world under the car (an origin shift) can't move a gate or break a
-- run. Drawing the gates and holding the car on the line are the game side's (trialRuns.lua's world).
--
-- A track's checkpoints are its gates: { lat, lon, alt, heading, width }. The first is the start line. A sprint is
-- driven through the rest in order and ends at the last; a circuit is one lap or more (track.laps) from a standing
-- start, through the rest and back through the start each lap. A gate is a line across the road, width metres wide, square to its heading: the car's
-- centre crossing it, going the way it faces, counts.
--
--   approach  -> start()  -> staged (held on the line, counting down) -> running (clock going) -> finished
--   any state -> cancel(reason) -> cancelled;  again() from finished or cancelled -> approach
--
-- update(car) is called every frame with { lat, lon, alt, speed, dt } (dt the simulation's step, so pause and slow
-- motion stop the clock) and returns what happened that frame, in order: { what = 'go' }, { what = 'gate', index,
-- time }, { what = 'finished', time }, { what = 'cancelled', reason }.
local M = {}

-- How long the countdown is, in seconds (3, 2, 1, GO).
M.COUNTDOWN = 3
-- The car can start when it is this close to the start line's middle, and slower than this.
M.START_METRES, M.START_SPEED = 8, 1
-- A crossing counts when the car is within this many metres above or below the gate (bridges and roads under it don't).
M.HEIGHT_METRES = 8
-- A crossing counts going within this many degrees of the way the gate faces.
M.FACING_DEGREES = 90
-- In one frame the car can't move further than this plus what its speed would take it: more is a teleport or a jump.
M.JUMP_METRES = 50

local R = 6371008.8
local rad, cos, sin = math.rad, math.cos, math.sin

local function finite(v) return type(v) == 'number' and v == v and v > -math.huge and v < math.huge end

-- Metres east and north of a point (lat, lon), on a flat map around it: a few centimetres out over a couple of km.
local function offset(from, lat, lon)
  local dlon = lon - from.lon
  if dlon > 180 then dlon = dlon - 360 elseif dlon < -180 then dlon = dlon + 360 end
  return rad(dlon) * R * cos(rad(from.lat)), rad(lat - from.lat) * R
end
M.offset = offset
-- The point this many metres east and north of a point (lat, lon): the other way from offset.
function M.shift(from, east, north)
  local lat = from.lat + math.deg(north / R)
  local lon = from.lon + math.deg(east / (R * cos(rad(from.lat))))
  if lon > 180 then lon = lon - 360 elseif lon < -180 then lon = lon + 360 end
  return lat, lon
end

-- Where along the step from a to b (each { x, y } in metres around the gate) the car crossed the gate's line, 0 to 1,
-- or nil. The gate's line runs through (0, 0) across the heading, half its width each side.
local function crossing(gate, ax, ay, bx, by)
  local h = rad(gate.heading)
  local fx, fy = sin(h), cos(h)   -- the way the gate faces (east, north)
  local sx, sy = fy, -fx          -- along the line, to the right
  local da, db = ax * fx + ay * fy, bx * fx + by * fy
  -- From behind the line (or on it) to in front of it.
  if not (da <= 0 and db > 0) then return nil end
  local f = da / (da - db)
  local side = (ax + (bx - ax) * f) * sx + (ay + (by - ay) * f) * sy
  if math.abs(side) > gate.width / 2 then return nil end
  -- Going the way the gate faces (the step's direction, not only which side it ended).
  local mx, my = bx - ax, by - ay
  local len = math.sqrt(mx * mx + my * my)
  if len > 0 and (mx * fx + my * fy) / len < cos(rad(M.FACING_DEGREES)) then return nil end
  return f
end
M.crossing = crossing

-- The gates in the order driven: a sprint's checkpoints after the start; a circuit's, then the start again, once for
-- each lap (track.laps, 1 when not given).
local function laps(track)
  local n = track.type == 'circuit' and tonumber(track.laps) or 1
  return (n and n >= 1 and n == math.floor(n)) and n or 1
end
local function order(track)
  local cps, out = track.checkpoints, {}
  for _ = 1, laps(track) do
    for i = 2, #cps do out[#out + 1] = cps[i] end
    if track.type == 'circuit' then out[#out + 1] = cps[1] end
  end
  return out
end

local Run = {}
Run.__index = Run

-- A new run on a checked track (trials.checkTrack's shape).
function M.new(track)
  local run = setmetatable({ track = track, gates = order(track), state = 'approach' }, Run)
  run:again()
  return run
end

-- Back to the start for another go: nothing passed, no time.
function Run:again()
  self.state, self.clock, self.countdown, self.next, self.splits, self.resets = 'approach', 0, nil, 1, {}, 0
  self.time, self.reason, self.last, self.skip, self.canStart = nil, nil, nil, nil, false
end

-- Whether the car is stopped on the start: close to the line's middle and barely moving.
function Run:atStart(car)
  local start = self.track.checkpoints[1]
  if type(car) ~= 'table' or not finite(car.lat) or not finite(car.lon) then return false end
  local x, y = offset(start, car.lat, car.lon)
  return math.sqrt(x * x + y * y) <= M.START_METRES and (tonumber(car.speed) or 0) < M.START_SPEED
end

-- Start: from the approach, once the car is on the start. The countdown begins.
function Run:start()
  if self.state ~= 'approach' or not self.canStart then return false end
  self.state, self.countdown = 'staged', M.COUNTDOWN
  return true
end

-- Ends the run before its finish: 'abort' (Stop), 'reset' (in the countdown), 'vehicle', 'teleport' or 'jump'.
function Run:cancel(reason)
  if self.state ~= 'staged' and self.state ~= 'running' then return false end
  self.state, self.reason, self.countdown = 'cancelled', reason or 'abort', nil
  self.news = self.news or {}
  self.news[#self.news + 1] = { what = 'cancelled', reason = self.reason }
  return true
end

-- The car was reset. In the countdown the run is off; while running it goes on and the reset is counted (online a run
-- with one isn't put on the board).
function Run:reset()
  if self.state == 'staged' then return self:cancel('reset') end
  if self.state == 'running' then
    self.resets = self.resets + 1
    -- The car is somewhere new: the next frame starts from there, with no crossing between.
    self.last = nil
    return true
  end
  return false
end

-- BeamNG.Earth moved its world. Latitude and longitude don't change, but the frame it happened in may read the car's
-- place from before and after: that frame is skipped, and the run goes on.
function Run:rebased() self.last, self.skip = nil, true end

-- The checkpoint number of the next gate (2 for the first after the start; 1 for a circuit's finish), or nil.
function Run:nextCheckpoint()
  if self.state ~= 'running' and self.state ~= 'staged' then return nil end
  local n = #self.track.checkpoints
  if self.next > #self.gates then return nil end
  if self.track.type ~= 'circuit' then return math.min(self.next + 1, n) end
  local inLap = (self.next - 1) % n + 1
  return inLap == n and 1 or inLap + 1
end
-- The lap the car is on (1 to laps) and how many there are.
function Run:lap()
  local per = #self.gates / laps(self.track)
  return math.min(laps(self.track), math.floor((math.min(self.next, #self.gates) - 1) / per) + 1), laps(self.track)
end
-- The next gate itself, and the one after (nil past the finish).
function Run:nextGate() return self.gates[self.next] end
function Run:gateAfter() return self.gates[self.next + 1] end

-- What happened since the last update that wasn't given out yet (a cancel from Stop, say), oldest first.
function Run:take()
  local out = self.news or {}
  self.news = nil
  return out
end

-- One frame. car = { lat, lon, alt, speed, dt }. Returns what happened, oldest first.
function Run:update(car)
  local out = self:take()
  if type(car) ~= 'table' or not finite(car.lat) or not finite(car.lon) then return out end
  local dt = finite(car.dt) and car.dt > 0 and car.dt or 0
  local speed = finite(car.speed) and math.abs(car.speed) or 0
  if self.state == 'approach' then
    self.canStart = self:atStart(car)
    return out
  end
  if self.state == 'staged' then
    self.countdown = self.countdown - dt
    if self.countdown <= 0 then
      self.state, self.countdown, self.clock = 'running', nil, 0
      self.last = { lat = car.lat, lon = car.lon, alt = car.alt, clock = 0 }
      out[#out + 1] = { what = 'go' }
    end
    return out
  end
  if self.state ~= 'running' then return out end
  local before = self.clock
  self.clock = self.clock + dt
  local last = self.last
  self.last = { lat = car.lat, lon = car.lon, alt = car.alt, clock = self.clock }
  if self.skip then self.skip = nil; return out end
  if not last then return out end
  -- How far the car went this frame: much further than it could drive is a teleport (or Earth jumping it).
  local ex, ny = offset(last, car.lat, car.lon)
  local moved = math.sqrt(ex * ex + ny * ny)
  if moved > M.JUMP_METRES + speed * dt * 2 then
    self:cancel('jump')
    for _, n in ipairs(self:take()) do out[#out + 1] = n end
    return out
  end
  local gate = self.gates[self.next]
  local ax, ay = offset(gate, last.lat, last.lon)
  local bx, by = offset(gate, car.lat, car.lon)
  local f = crossing(gate, ax, ay, bx, by)
  if f and finite(gate.alt) and finite(car.alt) then
    local alt = (finite(last.alt) and last.alt or car.alt) + (car.alt - (finite(last.alt) and last.alt or car.alt)) * f
    if math.abs(alt - gate.alt) > M.HEIGHT_METRES then f = nil end
  end
  if not f then return out end
  -- The time it crossed: between this frame and the last, where the step met the line.
  local at = before + dt * f
  self.splits[self.next] = at
  out[#out + 1] = { what = 'gate', index = self.next, time = at }
  self.next = self.next + 1
  if self.next > #self.gates then
    self.state, self.time = 'finished', at
    out[#out + 1] = { what = 'finished', time = at }
  end
  return out
end

-- For the HUD: { state, time, countdown, next, total, canStart, resets, lap, laps }.
function Run:snapshot()
  local lap, count = self:lap()
  return { lap = count > 1 and lap or nil, laps = count > 1 and count or nil, state = self.state, time = self.state == 'finished' and self.time or self.clock,
    countdown = self.countdown, next = math.min(self.next, #self.gates), total = #self.gates, canStart = self.canStart,
    resets = self.resets }
end

return M
