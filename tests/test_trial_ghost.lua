local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
local ghost = require('earthFreight/trialGhost')

-- Ghost paths (trialGhost.lua): recorded every STEP seconds, kept small, raced back.
local R = 6371008.8
local PER_DEG = R * math.pi / 180
local start = { lat = 44, lon = 7.4 }
local function north(m) return start.lat + m / PER_DEG end
local function east(m) return start.lon + m / (PER_DEG * math.cos(math.rad(start.lat))) end

-- 60 s north at 20 m/s, recorded at an uneven frame rate.
local rec = ghost.recorder(start)
local clock = 0
while clock < 60 do
  rec:add(clock, north(clock * 20), start.lon)
  clock = clock + (math.floor(clock * 7) % 3 == 0 and 0.013 or 0.021)
end
rec:add(60, north(1200), start.lon)
local path = rec:finish(60)
T.eq(#path.e, 60 / ghost.STEP + 2, 'a point every STEP seconds, and the finish')
T.eq(path.e[2], 0, 'stored as changes from the point before'); T.eq(path.n[2], 50, '5 m north (in decimetres)')
T.check(ghost.clean(path, start) ~= nil, 'it checks out')
T.eq(ghost.clean(path, { lat = 45, lon = 7.4 }), nil, 'but not for a track that starts somewhere else')
local g = ghost.load(path)
local x, y = ghost.at(g, 30)
T.near(y, 600, 0.2, 'halfway in time, halfway along'); T.near(x, 0, 0.01, 'on the line')
x, y = ghost.at(g, 99)
T.near(y, 1200, 0.2, 'it waits at the finish')
T.near(ghost.latLon(g, 30), north(600), 1e-6, 'in latitude and longitude too')

-- The live gap: behind is more than 0, ahead less than 0, off the path nothing.
T.near(ghost.gap(g, north(100), start.lon, 6), 1, 0.02, '100 m in 6 s: a second behind')
T.near(ghost.gap(g, north(140), start.lon, 6.5), -0.5, 0.02, '140 m in 6.5 s: half a second ahead')
T.near(ghost.gap(g, north(140), east(10), 7), 0, 0.02, 'beside the path, along it is what counts')
T.eq(ghost.gap(g, north(160), east(200), 8), nil, 'far off the path: no gap')

-- A long run is thinned to MAX_POINTS so it stays small to keep and send.
local long = ghost.recorder(start)
for i = 0, 3600 * 10 do long:add(i / 10, north(i / 10 * 20), start.lon) end
local lp = long:finish(3600)
T.check(#lp.e <= ghost.MAX_POINTS + 1, 'an hour long run keeps at most MAX_POINTS: ' .. #lp.e)
T.check(lp.dt > ghost.STEP, 'with more time between points')
local lg = ghost.load(lp)
T.near(select(2, ghost.at(lg, 1800)), 36000, 1, 'and still in the right place')

-- Junk is refused.
T.eq(ghost.clean(nil), nil, 'nothing')
T.eq(ghost.clean({ v = 1, dt = 0.25, lat = 44, lon = 7.4, time = 10, e = { 1 }, n = { 1, 2 } }), nil, 'uneven lists')
T.eq(ghost.clean({ v = 1, dt = 0.25, lat = 44, lon = 7.4, time = 10, e = { 1, 0.5 }, n = { 1, 2 } }), nil, 'not whole decimetres')
T.eq(ghost.clean({ v = 2, dt = 0.25, lat = 44, lon = 7.4, time = 10, e = { 1, 1 }, n = { 1, 2 } }), nil, 'another version')

-- A circuit ends where it starts: the gap looks near where the car was last, so the start isn't taken for the finish.
local lap = ghost.recorder(start)
for i = 0, 400 do
  local a = i / 400 * 2 * math.pi
  lap:add(i / 10, north(math.sin(a) * 300), east(300 - math.cos(a) * 300))
end
local lg2 = ghost.load(lap:finish(40))
T.near(ghost.gap(lg2, north(0), east(0), 0.2), 0.2, 0.05, 'at the start, just after GO: the start')
for i = 1, 39 do ghost.gap(lg2, north(math.sin(i / 40 * 2 * math.pi) * 300), east(300 - math.cos(i / 40 * 2 * math.pi) * 300), i) end
T.near(ghost.gap(lg2, north(-2), east(0.1), 40.5), 0.5, 0.2, 'back at the start a lap later: the finish')

T.done('ghosts')
