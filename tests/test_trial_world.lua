local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
local world = require('earthFreight/trialWorld')
local timer = require('earthFreight/trialTimer')
local trials = require('earthFreight/trials')

-- The game side of a run (trialWorld.lua), with a stand-in game: a car, Earth's latitude and longitude for it, the
-- ground, BeamNG's spawn module and its race markers.

local R = 6371008.8
local LAT0, LON0 = 44, 7.4
local function at(east, north)
  return LAT0 + math.deg(north / R), LON0 + math.deg(east / (R * math.cos(math.rad(LAT0))))
end
local function gate(east, north, heading)
  local lat, lon = at(east, north)
  return { lat = lat, lon = lon, alt = 100, heading = heading, width = 12 }
end
local track = trials.checkTrack({ id = 'w', name = 'World', type = 'sprint',
  checkpoints = { gate(0, 0, 0), gate(0, 600, 0), gate(0, 1200, 0) } })

local function game()
  local g = { pos = { x = 5000, y = -300, z = 40 }, vel = { x = 0, y = 0, z = 0 }, commands = {}, teleports = {}, made = {},
    lat = LAT0, lon = LON0, ground = 40 }
  local car = {}
  function car:getPosition() return { x = g.pos.x, y = g.pos.y, z = g.pos.z } end
  function car:getVelocity() return g.vel end
  function car:getID() return 42 end
  function car:queueLuaCommand(text) g.commands[#g.commands + 1] = text end
  function car:setPositionRotation() end
  local adapter = { gps = {} }
  function adapter:sample() return { valid = true, latitude = g.lat, longitude = g.lon, altitude = g.alt } end
  function adapter:setDestination(point, name) self.gps[#self.gps + 1] = { point = point, name = name }; return true end
  local loader = {}
  function loader.createRaceMarker(detached, kind)
    local m = { detached = detached, kind = kind, modes = {}, placed = {}, updates = 0, cleared = false }
    function m:setToCheckpoint(wp) self.placed[#self.placed + 1] = wp end
    function m:setMode(mode) self.modes[#self.modes + 1] = mode; self.mode = mode end
    function m:update() self.updates = self.updates + 1 end
    function m:clearMarkers() self.cleared = true end
    g.made[#g.made + 1] = m
    return m
  end
  local env = {
    vehicle = function() if g.noCar then return nil end return car end,
    point = function(x, y, z) return { x = x, y = y, z = z } end,
    upright = function(dir) return { x = dir.x, y = dir.y, z = 0, w = 1 } end,
    spawn = function() return { safeTeleport = function(_, pos, rot) g.teleports[#g.teleports + 1] = { pos = pos, rot = rot } end } end,
    groundBelow = function() return g.ground end,
    others = function(ownId) g.askedOwn = ownId; return g.others or {} end,
    playerNumber = function() return g.player end,
    map = function() return g.map end,
    markers = function() if g.noMarkers then return nil end return loader end,
    sphere = function(pos, radius, r, gg, b, a) g.spheres = g.spheres or {}; g.spheres[#g.spheres + 1] = { pos = pos, radius = radius, r = r, g = gg, a = a }; return true end,
  }
  return world.new(adapter, env), g, adapter
end

do
  local w, g = game()
  local c = w:car()
  T.eq(c.lat, LAT0, 'the car\'s latitude is Earth\'s')
  T.eq(c.alt, nil, 'no height when Earth gives none, so the timer leaves heights out')
  local p = w:gatePos(track.checkpoints[2])
  T.near(p.x, 5000, 0.01, 'a gate due north is straight up the y axis from the car')
  T.near(p.y, -300 + 600, 0.05, '600 m north')
  T.eq(p.z, 40, 'on the ground')
  T.check(w:ready(), 'ready when Earth has ground under the car')
  g.ground = nil
  T.eq(w:ready(), false, 'not before')
  g.ground = 40

  -- BeamNG.Earth moves its world: the car's game position jumps, its latitude and longitude don't. The gate moves with
  -- the world, so it stays 600 m north of the car.
  g.pos = { x = 5000 - 4000, y = -300 + 2500, z = 40 }
  w:rebased()
  p = w:gatePos(track.checkpoints[2])
  T.near(p.x, 1000, 0.01, 'after an origin shift the gate is where the world put the road')
  T.near(p.y, 2200 + 600, 0.05, 'still 600 m north of the car')
end

-- Setting down on the start, and holding still.
do
  local w, g = game()
  T.check(w:placeAtStart(track), 'set down at the start')
  local tp = g.teleports[1]
  T.near(tp.pos.x, 5000, 0.01, 'on the line')
  T.near(tp.pos.y, -300 - world.BEHIND_START, 0.01, 'a little behind it')
  T.near(tp.rot.y, 1, 0.001, 'facing the way the start faces (north)')
  w:freeze(true); w:freeze(true)
  T.eq(#g.commands, 1, 'held still, told once')
  T.eq(g.commands[1], 'controller.setFreeze(1)', 'with the game\'s freeze')
  w:refreeze()
  T.eq(g.commands[2], 'controller.setFreeze(1)', 'held again after a reset')
  w:freeze(false)
  T.eq(g.commands[3], 'controller.setFreeze(0)', 'let go at GO')
  w:refreeze()
  T.eq(#g.commands, 3, 'not held again once let go')
  T.check(w:gps(track.checkpoints[2], 'World'), 'the GPS to a gate')
  T.eq(w:gps(nil), false, 'nil leaves the GPS alone')
  g.noCar = true
  T.eq(w:placeAtStart(track), false, 'no car, nothing to set down')
  T.eq(w:car(), nil, 'and no car to time')
end

-- Online: another car already on the start. The car goes to a free spot beside or behind it, never on top of it,
-- and two players starting at the same moment take different spots.
do
  -- The start line's middle is at game (5000, -300), facing north; a spot is { right, back } from it.
  local function placed(others, player)
    local w, g = game()
    g.others, g.player = others, player
    T.check(w:placeAtStart(track), 'set down')
    local tp = g.teleports[#g.teleports]
    return tp.pos.x - 5000, -300 - tp.pos.y, g
  end
  local right, back, g = placed({ { x = 5000, y = -302 } }, 1)
  T.eq(g.askedOwn, 42, 'the race car itself is not another car')
  T.check(math.abs(right) >= world.SLOT_ACROSS or math.abs(back - 2) >= world.SLOT_ALONG, 'not on the car already there')
  local dist = math.sqrt(right * right + back * back)
  T.check(dist <= timer.START_METRES, 'still close enough to the line to start')
  -- Two players arrive together (Earth set both down on the line): each takes a different free spot.
  local both = { { x = 5000, y = -300 } }
  local r1, b1 = placed(both, 1)
  local r2, b2 = placed(both, 2)
  T.check(r1 ~= r2 or b1 ~= b2, 'two players starting at once take different spots')
  local r3, b3 = placed({ { x = 5000, y = -300 }, { x = 5000 + r1, y = -300 - b1 } }, 2)
  T.check(r3 ~= r1 or b3 ~= b1, 'and a third skips the spot already taken')
  -- A car far away changes nothing.
  local rf, bf = placed({ { x = 5500, y = -300 } }, 3)
  T.eq(rf, 0, 'the usual spot when nobody is near the start')
  T.near(bf, world.BEHIND_START, 0.01, 'a little behind the line')
  -- A narrow start: no side spots, so the next one is behind.
  local narrow = trials.checkTrack({ id = 'n', name = 'Narrow', type = 'sprint',
    checkpoints = { (function() local c = gate(0, 0, 0); c.width = 4; return c end)(), gate(0, 600, 0), gate(0, 1200, 0) } })
  local w, ng = game()
  ng.others, ng.player = { { x = 5000, y = -302 } }, 0
  T.check(w:placeAtStart(narrow), 'set down on a narrow start')
  local tp = ng.teleports[#ng.teleports]
  T.near(tp.pos.x, 5000, 0.01, 'in the middle of the road')
  T.check(-300 - tp.pos.y > 7, 'behind the car already there')
end

-- The markers: BeamNG's own, two of ours, on the next gate and the one after.
do
  local w, g = game()
  local run = timer.new(track)
  w:car(); w:draw(run, 0.016, 0.016)
  T.eq(#g.made, 2, 'two markers')
  T.eq(g.made[1].kind, world.MARKER, 'BeamNG\'s ' .. world.MARKER)
  T.eq(g.made[1].detached, true, 'ours alone, so the game\'s races never clear them')
  T.eq(g.made[1].mode, 'start', 'before the run: the start, in green')
  T.eq(g.made[2].mode, 'default', 'and the first gate')
  T.near(g.made[1].placed[1].radius, 6, 0.001, 'as wide as the gate')
  T.near(g.made[2].placed[1].pos.y, -300 + 600, 0.05, 'where the gate is')
  T.check(g.made[1].updates > 0, 'updated every frame')
  local placed = #g.made[2].placed
  w:car(); w:draw(run, 0.016, 0.016)
  T.eq(#g.made[2].placed, placed, 'not moved while nothing moves')
  g.pos.x = g.pos.x + 3000
  w:car(); w:draw(run, 0.016, 0.016)
  T.eq(#g.made[2].placed, placed + 1, 'moved when Earth moves the world')
  T.near(g.made[2].placed[#g.made[2].placed].pos.x, 8000, 0.01, 'to the gate\'s new place')

  local plan
  run.state, run.next = 'running', 1
  plan = world.plan(run)
  T.eq(plan[1].gate, track.checkpoints[2], 'running: the next gate')
  T.eq(plan[1].mode, 'default', 'in red')
  T.eq(plan[2].gate, track.checkpoints[3], 'and the one after')
  T.eq(plan[2].mode, 'next', 'shown as next')
  run.next = 2
  plan = world.plan(run)
  T.eq(plan[1].mode, 'final', 'the finish in blue')
  T.eq(plan[2].gate, nil, 'nothing after it')
  run.state = 'finished'
  T.eq(#world.plan(run), 0, 'finished: no gates')
  w:car(); w:draw(run, 0.016, 0.016)
  T.eq(g.made[1].mode, 'hidden', 'the markers are hidden')
  w:clear()
  T.check(g.made[1].cleared and g.made[2].cleared, 'and cleared at the end')

  local loop = trials.checkTrack({ id = 'l', name = 'Loop', type = 'circuit',
    checkpoints = { gate(0, 0, 90), gate(300, 300, 0), gate(0, 600, 270), gate(-300, 300, 180) } })
  local lr = timer.new(loop)
  lr.state, lr.next = 'running', 4
  T.eq(world.plan(lr)[1].mode, 'lap', 'a circuit\'s finish is the start, in green')
  T.eq(world.plan(lr)[1].gate, loop.checkpoints[1], 'back through the start')
end

-- No race markers in the game (an update renamed them): the run still runs, with no gates drawn.
do
  local w, g = game()
  g.noMarkers = true
  local run = timer.new(track)
  w:car(); w:draw(run, 0.016, 0.016)
  T.eq(#g.made, 0, 'no markers made')
  w:clear()
  T.check(true, 'and nothing breaks')
end

-- The ghost ball: where the ghost is, worked out from the car like a gate, a little above the ground.
do
  local w, g = game()
  w:car()
  local lat, lon = at(30, 40)
  T.eq(w:drawGhost(lat, lon), true, 'drawn')
  local s = g.spheres[1]
  T.near(s.pos.x, 5000 + 30, 0.01, '30 m east of the car'); T.near(s.pos.y, -300 + 40, 0.05, '40 m north')
  T.near(s.pos.z, 40 + world.GHOST_HEIGHT, 0.001, 'above the ground')
  T.eq(s.radius, world.GHOST_RADIUS, 'its size'); T.check(s.a < 1, 'see-through')
  T.eq(s.a, world.GHOST_COLOR[4], 'fully there 50 m away'); T.eq(s.r, world.GHOST_COLOR[1], 'blue with no trend')
  w:drawGhost(lat, lon, 'gain'); T.eq(g.spheres[2].g, world.GHOST_GAIN_COLOR[2], 'green while gaining')
  w:drawGhost(lat, lon, 'lose'); T.eq(g.spheres[3].r, world.GHOST_LOSE_COLOR[1], 'red while losing')
  local nlat, nlon = at(12, 0)
  T.eq(w:drawGhost(nlat, nlon), true, 'closer')
  T.check(g.spheres[4].a > 0 and g.spheres[4].a < world.GHOST_COLOR[4], 'it fades as the car gets close')
  local clat, clon = at(2, 0)
  T.eq(w:drawGhost(clat, clon), false, 'right next to the car it isn\'t drawn')
  T.eq(w:carId(), 42, 'the race car\'s id')
  g.noCar = true; w.last = nil
  T.eq(w:drawGhost(lat, lon), false, 'no car: nothing drawn')
  T.eq(w:carId(), nil, 'and none with no car')
end

-- A gate placed on the Track maker's map: onto the road there when the game has it, else just where it was put.
do
  local w, g = game()
  -- A road running north, 30 m east of the car, 8 m wide.
  local nodes = { a = { pos = { x = 5030, y = -1300 }, radius = 4 }, b = { pos = { x = 5030, y = 700 }, radius = 4 } }
  g.map = {
    findClosestRoad = function(p) return true, 'a', 'b', math.abs(p.x - 5030) end,
    getMap = function() return { nodes = nodes } end,
  }
  local lat, lon = at(33, 100)
  local p = w:snapAt(lat, lon, 170, 14, 120)
  T.eq(p.snapped, true, 'onto the road')
  local e, n = timer.offset({ lat = LAT0, lon = LON0 }, p.lat, p.lon)
  T.near(e, 30, 0.05, 'in its middle'); T.near(n, 100, 0.05, 'level with where it was put')
  T.eq(p.heading, 180, 'along the road, the way it was asked to face')
  T.eq(p.width, 14, 'keeping its width')
  T.eq(p.alt, 120, 'no height from Earth here: the one it had')
  T.eq(w:snapAt(lat, lon, 10).width, 10, 'with no width, as wide as the road')
  g.alt = 300
  T.eq(w:snapAt(lat, lon, 10).alt, 300, 'with Earth\'s heights: the ground\'s there, the car\'s ground being 300 m up')
  g.ground = 52
  T.eq(w:snapAt(lat, lon, 10).alt, 312, 'ground 12 m higher there')
  local flat, flon = at(400, 100)
  local q = w:snapAt(flat, flon, 45, 12, 100)
  T.eq(q.snapped, false, 'no road near: not snapped')
  T.eq(q.lat, flat, 'just where it was put'); T.eq(q.heading, 45, 'facing the way asked')
  T.eq(w:snapAt(0 / 0, flon, 45), nil, 'not a place')
  g.noCar = true
  T.eq(w:snapAt(flat, flon, 45), nil, 'no car: nothing')
end

T.done('trial world')
