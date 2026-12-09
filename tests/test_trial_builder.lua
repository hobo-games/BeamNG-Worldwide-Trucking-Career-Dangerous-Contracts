local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
local F = require('fixtures')
local trials = require('earthFreight/trials')
local builder = require('earthFreight/trialBuilder')

-- Make a track (trialBuilder.lua): drive, drop gates on the road, change them, test run, send.

local MONDAY = 1795957200
local R = 6371008.8
local LAT0, LON0 = 44, 7.4
local PER_DEG = R * math.pi / 180

-- A stand-in world: the car's latitude and longitude, which the test moves; Drop gate snaps where the car is.
local function fakeWorld()
  local w = { car = { lat = LAT0, lon = LON0, speed = 0 }, drawnGates = 0, onRoad = true }
  local W = { state = w }
  function W:car() return { lat = w.car.lat, lon = w.car.lon, speed = w.car.speed } end
  function W:ready() return true end
  function W:snap()
    return { lat = w.car.lat, lon = w.car.lon, alt = 0, heading = 0, width = 10, snapped = w.onRoad }
  end
  function W:snapAt(lat, lon, heading, width, alt)
    w.snappedAt = { lat = lat, lon = lon, heading = heading, width = width, alt = alt }
    return { lat = lat, lon = lon, alt = alt or 5, heading = heading, width = width or 10, snapped = w.onRoad }
  end
  function W:placeAtStart(track)
    w.car.lat, w.car.lon, w.car.speed = track.checkpoints[1].lat, track.checkpoints[1].lon, 0
    return true
  end
  function W:freeze() end
  function W:refreeze() end
  function W:draw() end
  function W:drawGates(gates, kind, picked) w.drawnGates, w.kind, w.picked = #gates, kind, picked end
  function W:gps() end
  function W:clear() w.cleared = (w.cleared or 0) + 1 end
  return W
end

local function online(c, admin)
  local sent, body = {}, nil
  local MPC = require('earthFreight/multiplayer')
  local session = MPC.new({ io = F.io(), send = function(event) sent[#sent + 1] = { event, body } end,
    encode = function(t) body = t; return 'json' end, decode = function(t) return t end })
  session.state = 'server'
  session.admin = admin and { targets = {} } or nil
  c.mp = session
  session.trialsRaw = { week = 2970, left = 3600, tracks = {} }
  c:trialsReceived()
  return sent
end

local world = fakeWorld()
local c, _, a = F.controller({ aircraft = F.aircraft(), trialWorld = world })
c.now = function() return MONDAY + 3600 end
c:tick(0.1); c:tick(0.6); c:tick(0.6)
c:fuelReading(1, 30, 50)

-- ----- Who can make a track ----------------------------------------------------------------------------------------
T.eq(c:view().trials.builder, nil, 'single player: no Make a track')
T.eq(c:builderStart('sprint'), false, 'and it does nothing')
local sent = online(c, false)
T.eq(trials.PAUSED, nil, 'Time Trials are on')
local v = c:view().trials.builder
T.eq(v.allowed, true, 'every player can make tracks')
trials.PAUSED = 'Paused.'
v = c:view().trials.builder
T.eq(v.allowed, false, 'while paused, players can\'t make tracks')
T.check(v.problem:find('admins', 1, true) ~= nil, 'only admins can: ' .. tostring(v.problem))
sent = online(c, true)
T.eq(c:view().trials.builder.allowed, true, 'admins can, to make the weekly tracks')
trials.PAUSED = nil

-- ----- Building --------------------------------------------------------------------------------------------------
T.eq(c:builderStart('sprint'), true, 'Make a sprint')
a.vehicle = { id = 2, model = 'etki' }
c:vehicleSpawned(); c:tick(0.1)
T.eq(c.hire.stage, 'flying', 'in the race car')
v = c:view().trials.builder
T.eq(v.open, true, 'the builder is open'); T.eq(v.count, 0, 'with no gates'); T.eq(v.inCar, true, 'in the car')

-- Drive north 1 m a frame and drop a gate every 400 m (a little wiggle east, so the road is longer than the line).
local function driveNorth(metres, wiggle)
  for _ = 1, metres do
    world.state.car.lat = world.state.car.lat + 1 / PER_DEG
    if wiggle then world.state.car.lon = LON0 + (math.random() * 0.2) / (PER_DEG * math.cos(math.rad(LAT0))) end
    c:builderUpdate(1 / 60, 1 / 60)
  end
end
c:builderUpdate(1 / 60, 1 / 60)
T.eq(c:builderDrop(), true, 'the start line')
T.eq(c:builderDrop(), false, 'not another on top of it')
driveNorth(400)
T.eq(c:builderDrop(), true, 'gate 2')
driveNorth(400)
T.eq(c:builderDrop(), true, 'gate 3')
c:builderUpdate(1 / 60, 1 / 60)
T.eq(world.state.drawnGates, 3, 'every gate is drawn as it is built')
local b = c.builder
T.near(b.road[1], 400, 1, 'the road driven to gate 2')
T.near(b.road[2], 400, 1, 'and to gate 3')
v = c:view().trials.builder
T.eq(v.count, 3, 'three gates'); T.eq(v.gates[1].start, true, 'the first is the start'); T.eq(v.gates[3].finish, true, 'the last the finish')
T.check(v.problem ~= nil and v.problem:find('short', 1, true), 'under 1 km is too short: ' .. tostring(v.problem))
T.eq(c:builderTest(), false, 'no test run until it checks out')
driveNorth(400)
c:builderDrop()
v = c:view().trials.builder
T.eq(v.problem, nil, '1.2 km checks out'); T.near(v.km, 1.2, 0.01, 'its length')

-- Undo, move, delete, reorder, width.
T.eq(c:builderUndo(), true, 'Undo')
T.eq(#c.builder.gates, 3, 'the last gate is gone')
c:builderDrop()
T.eq(#c.builder.gates, 4, 'and back')
T.eq(c:builderWidth(2, 99), true, 'wider')
T.eq(c.builder.gates[2].width, trials.MAX_WIDTH, 'within the rules')
T.eq(c:builderSelect(2), true, 'pick gate 2')
T.eq(c:view().trials.builder.picked, 2, 'picked')
T.eq(world.state.picked, nil, 'drawn next frame')
c:builderUpdate(1 / 60, 1 / 60)
T.eq(world.state.picked, 2, 'shown picked in the world')
local was = c.builder.gates[2].lat
driveNorth(30)
T.eq(c:builderDrop(), true, 'with a gate picked, Drop gate is Move here')
T.check(c.builder.gates[2].lat ~= was, 'gate 2 moved to the car')
T.eq(c.builder.road[1], nil, 'its sections\' roads are no longer known')
T.eq(c.builder.selected, nil, 'and it is no longer picked')
c:builderUndo()
T.eq(c.builder.gates[2].lat, was, 'Undo puts it back')
T.near(c.builder.road[1], 400, 1, 'with its road')
local three = c.builder.gates[3]
T.eq(c:builderReorder(3, -1), true, 'gate 3 up')
T.eq(c.builder.gates[2], three, 'now gate 2')
c:builderUndo()
T.eq(c:builderDelete(3), true, 'Delete gate 3')
T.eq(#c.builder.gates, 3, 'three left')
T.eq(c.builder.road[2], nil, 'the two sections either side become one, not driven')
T.near(c.builder.road[1], 400, 1, 'the one before it stays')
c:builderUndo()
T.eq(#c.builder.gates, 4, 'Undo brings it back')
-- An unknown road counts as the straight line.
local def = builder.def(c.builder)
T.eq(#def.road, 3, 'the road of each section')
T.check(def.road[1] >= 400, 'at least its straight line')

-- ----- Test run and send --------------------------------------------------------------------------------------------
T.eq(c:builderName('Hill "Climb"'), true, 'a name')
T.eq(c.builder.name, 'Hill Climb', 'tidied')
T.check(c:view().trials.builder.sendProblem:find('test run', 1, true) ~= nil, 'Send waits for a test run')
T.eq(c:builderSend(), false, 'Send does nothing yet')
T.eq(c:builderTest(), true, 'Test run')
T.eq(c.trial.test, true, 'a test run')
a.pose = { latitude = c.builder.gates[1].lat, longitude = c.builder.gates[1].lon }
for _ = 1, 6 do c:tick(0.6) end
T.eq(c.trial.stage, 'ready', 'set down on the start line')
c:trialUpdate(1 / 60, 1 / 60)
sent = {}
T.eq(c:trialStart(), true, 'Start')
for _ = 1, 400 do if c.trial.run.state ~= 'staged' then break end; c:trialUpdate(1 / 60, 1 / 60) end
T.eq(c.trial.run.state, 'running', 'GO')
local start = c.builder.gates[1]
for f = 1, 60 * 120 do
  world.state.car.lat = start.lat + (f / 60) * 30 / PER_DEG
  world.state.car.lon = start.lon
  c:trialUpdate(1 / 60, 1 / 60)
  if c.trial.run.state ~= 'running' then break end
end
T.eq(c.trial.run.state, 'finished', 'finished the test run')
T.eq(c:view().trials.builder.tested, true, 'tested')
T.eq(c.trial.result.first, true, 'the first clean test: the finish says so, with the new-best sound')
T.eq(c:view().trials.builder.sendAllowed, true, 'Send is on straight after the test run')
T.eq(c:view().trials.run.track:sub(1, 9), 'Test run:', 'the run card says it is a test run')
T.eq(c:builderBack(), true, 'Back to building')
T.eq(c.trial, nil, 'the run is cleared')
T.eq(trials.BY_ID.test, nil, 'and its test track')
v = c:view().trials.builder
T.eq(v.sendAllowed, true, 'Send is on')
-- Change it and it needs testing again.
c:builderWidth(2, 20)
T.eq(c:view().trials.builder.sendAllowed, false, 'a change needs a new test run')
c:builderUndo()
T.eq(c:view().trials.builder.sendAllowed, true, 'undone, the test counts again')

local mp = c.mp
local out = {}
local real = mp.trackAdd
function mp:trackAdd(t) out[#out + 1] = t; return true end
-- A second test run, a little faster, and Send straight from it.
local function testRun(speed)
  T.eq(c:builderTest(), true, 'Test run again')
  a.pose = { latitude = c.builder.gates[1].lat, longitude = c.builder.gates[1].lon }
  for _ = 1, 6 do c:tick(0.6) end
  c:trialUpdate(1 / 60, 1 / 60)
  c:trialStart()
  for _ = 1, 400 do if c.trial.run.state ~= 'staged' then break end; c:trialUpdate(1 / 60, 1 / 60) end
  for f = 1, 60 * 120 do
    world.state.car.lat = start.lat + (f / 60) * speed / PER_DEG
    world.state.car.lon = start.lon
    c:trialUpdate(1 / 60, 1 / 60)
    if c.trial.run.state ~= 'running' then break end
  end
  T.eq(c.trial.run.state, 'finished', 'finished')
end
testRun(32)
T.check(c.trial.result.delta < 0 and c.trial.result.best, 'faster than the last test: a new best')
T.eq(c:builderSend(), true, 'Send to server, straight from the test run')
T.eq(c.trial, nil, 'the test run is put away')
c:multiplayerEvent('wwtcTrackAdded', { ok = false, why = 'Busy.' })
testRun(28)
T.check(c.trial.result.delta > 0 and not c.trial.result.best, 'slower: the slower sound')
c:builderBack()
T.eq(c:builderSend(), true, 'Send to server')
T.eq(out[1].name, 'Hill Climb', 'its name'); T.eq(#out[1].checkpoints, 4, 'its gates'); T.eq(#out[1].road, 3, 'and its road')
T.eq(c:view().trials.builder.sending, true, 'waiting for the server')
c:multiplayerEvent('wwtcTrackAdded', { ok = false, why = 'A track has that name already.' })
T.eq(c:view().trials.builder.feedback, 'A track has that name already.', 'the server\'s why')
c:builderSend()
c:multiplayerEvent('wwtcTrackAdded', { ok = true, id = 'c12', name = 'Hill Climb' })
T.eq(c.builder, nil, 'sent: the builder closes')
T.check(c.trialFeedback:find('Player tracks', 1, true) ~= nil, 'and says where it went')
mp.trackAdd = real

-- ----- The Track maker page: the same track on a map -------------------------------------------------------------------
do
  T.eq(c:trackMakerView().open, false, 'no track open: the page says so')
  T.check(c:trackMakerView().problem ~= nil, 'and how to start one')
  T.eq(c:trackMakerEdit({ a = 'undo' }).ok, false, 'nothing to change')
  c:builderStart('circuit')
  for i = 1, 4 do
    if i > 1 then driveNorth(i == 3 and 300 or 400) end
    c:builderDrop()
  end
  local g = c.builder.gates
  local page = c:trackMakerView()
  T.eq(page.open, true, 'the page sees the track'); T.eq(#page.gates, 4, 'every gate')
  T.eq(page.gates[2].lat, g[2].lat, 'where each one is'); T.eq(page.type, 'circuit', 'and what kind')
  T.eq(page.maxGates, trials.MAX_CHECKPOINTS, 'with the rules')
  T.check(page.car and page.car.lat == world.state.car.lat, 'and where the car is')
  c.builder.tested = builder.signature(c.builder)
  T.eq(c:trackMakerView().tested, true, 'tested as it is')

  -- Dragging gate 2 on the map: it goes there, facing along the route, and the road there is no longer known.
  c.builder.road[1], c.builder.road[2] = 410, 330
  local east = 30 / (PER_DEG * math.cos(math.rad(LAT0)))
  local r = c:trackMakerEdit({ a = 'move', i = '2', lat = tostring(g[2].lat), lon = tostring(g[2].lon + east) })
  T.eq(r.ok, true, 'a gate moved on the map'); T.check(r.feedback:find('moved on the map', 1, true) ~= nil, r.feedback)
  T.check(math.abs(c.builder.gates[2].lon - (LON0 + east)) < 1e-9, 'to where it was dropped')
  T.check(world.state.snappedAt.heading > 350 or world.state.snappedAt.heading < 10, 'facing along the route: '
    .. world.state.snappedAt.heading)
  T.eq(world.state.snappedAt.width, 10, 'keeping its width')
  T.eq(c.builder.road[1], nil, 'the road before it is not known now'); T.eq(c.builder.road[2], nil, 'nor after')
  T.eq(c:trackMakerView().tested, false, 'so it needs a new test run')
  T.eq(c:trackMakerEdit({ a = 'undo' }).ok, true, 'Undo from the page')
  T.eq(c.builder.gates[2].lon, LON0, 'puts it back'); T.eq(c.builder.road[1], 410, 'road and all')
  T.eq(c:trackMakerView().tested, true, 'tested again, as it was')
  T.eq(c:trackMakerEdit({ a = 'move', i = '2', lat = tostring(g[1].lat + 5 / PER_DEG), lon = tostring(LON0) }).ok, false,
    'not within 20 m of the gate before')
  T.check(c.builder.feedback:find('20 m', 1, true) ~= nil, 'and says why')
  T.eq(c:trackMakerEdit({ a = 'move', i = '2', lat = '95', lon = '7' }).ok, false, 'not off the Earth')
  T.eq(c:trackMakerEdit({ a = 'move', i = '9', lat = tostring(LAT0), lon = tostring(LON0) }).ok, false, 'not a gate that isn\'t there')

  -- Adding a gate on the route line between gates 2 and 3: it is gate 3, and the rest move down.
  local mid = (g[2].lat + g[3].lat) / 2
  c.builder.road = { 400, 300, 400 }
  r = c:trackMakerEdit({ a = 'add', i = '3', lat = tostring(mid), lon = tostring(LON0) })
  T.eq(r.ok, true, 'a gate added on the route'); T.eq(#c.builder.gates, 5, 'five gates')
  T.check(math.abs(c.builder.gates[3].lat - mid) < 1e-9, 'as gate 3')
  T.eq(c.builder.road[1], 400, 'the road before it is kept')
  T.eq(c.builder.road[2], nil, 'the section it splits is not known'); T.eq(c.builder.road[3], nil, 'either half')
  T.eq(c.builder.road[4], 400, 'and the one after moves down one')
  T.eq(c:trackMakerEdit({ a = 'add', i = '9', lat = tostring(mid), lon = tostring(LON0) }).ok, false, 'not past the end')
  local last = c.builder.gates[5]
  T.eq(c:trackMakerEdit({ a = 'add', i = '6', lat = tostring(last.lat + 200 / PER_DEG), lon = tostring(LON0) }).ok, true,
    'one added at the end')
  T.eq(#c.builder.gates, 6, 'six gates')

  -- Turning, widening, picking, laps, the name and the kind, from the page.
  local h = c.builder.gates[4].heading
  T.eq(c:trackMakerEdit({ a = 'turn', i = '4', by = '180' }).ok, true, 'Flip')
  T.eq(c.builder.gates[4].heading, (h + 180) % 360, 'it faces the other way')
  T.eq(c:trackMakerEdit({ a = 'turn', i = '4', by = '-10' }).ok, true, 'turned 10 degrees left')
  T.eq(c.builder.gates[4].heading, (h + 170) % 360, 'by 10')
  T.eq(c:trackMakerEdit({ a = 'turn', i = '4', by = '400' }).ok, false, 'not more than half a turn at once')
  T.eq(c:trackMakerEdit({ a = 'width', i = '4', w = '16' }).ok, true, 'wider'); T.eq(c.builder.gates[4].width, 16, '16 m')
  T.eq(c:trackMakerEdit({ a = 'select', i = '4' }).ok, true, 'picked'); T.eq(c:trackMakerView().selected, 4, 'shown')
  T.eq(c:trackMakerEdit({ a = 'select', i = '0' }).ok, true, 'and unpicked'); T.eq(c.builder.selected, nil, 'none')
  T.eq(c:trackMakerEdit({ a = 'laps', n = '3' }).ok, true, 'three laps'); T.eq(c:trackMakerView().laps, 3, 'shown')
  T.eq(c:trackMakerEdit({ a = 'name', name = 'Map Loop' }).ok, true, 'named'); T.eq(c:trackMakerView().name, 'Map Loop', 'shown')
  T.eq(c:trackMakerEdit({ a = 'delete', i = '6' }).ok, true, 'deleted'); T.eq(#c.builder.gates, 5, 'five again')
  T.eq(c:trackMakerEdit({ a = 'type', kind = 'sprint' }).ok, true, 'made a sprint'); T.eq(c:trackMakerView().laps, nil, 'no laps')
  T.eq(c:trackMakerEdit({ a = 'nonsense' }).ok, false, 'an unknown change does nothing')

  -- Not during a test run.
  c.trial = { test = true }
  T.check(c:trackMakerEdit({ a = 'undo' }).feedback:find('test run', 1, true) ~= nil, 'not while a test run is going')
  c.trial = nil
  c:builderQuit()
end

-- Quit, and leaving the race car, throw a track away.
c:builderStart('circuit')
T.eq(c.builder.type, 'circuit', 'a circuit, in the race car already out')
c:builderDrop()
-- A circuit's laps: 1 to 10, sent with it, and not needing a new test.
T.eq(c:view().trials.builder.laps, 1, 'one lap to begin with')
T.eq(c:builderLaps(3), true, 'three laps'); T.eq(c:view().trials.builder.laps, 3, 'shown')
T.eq(c:builderLaps(11), false, 'not eleven'); T.eq(c:builderLaps(0), false, 'or none')
T.eq(builder.def(c.builder).laps, 3, 'the track has them')
local sig = builder.signature(c.builder)
c:builderLaps(2)
T.eq(builder.signature(c.builder), sig, 'changing laps needs no new test run')
c:builderType('sprint')
T.eq(c:builderLaps(2), false, 'a sprint has no laps'); T.eq(builder.def(c.builder).laps, nil, 'nor sends any')
c:builderType('circuit')
T.eq(c:builderQuit(), true, 'Throw away')
T.eq(c.builder, nil, 'gone')
c:builderStart('sprint'); c:builderDrop()
c:trialBack()
T.eq(c.builder, nil, 'Back to my car throws it away')

-- ----- The rules keep the road ----------------------------------------------------------------------------------------
do
  local cps = {}
  for i = 1, 3 do cps[i] = { lat = LAT0 + (i - 1) * 600 / PER_DEG, lon = LON0, alt = 0, heading = 0, width = 12 } end
  local t = trials.checkTrack({ id = 'r', name = 'Road', type = 'sprint', checkpoints = cps, road = { 900, 700 } })
  T.eq(t.road[1], 900, 'a road longer than the line is kept')
  local fast = { 900 / 70, 900 / 70 + 700 / 70 }
  T.check(trials.believable(t, fast[2], fast), '252 km/h along the road is believed')
  local tooFast = { 900 / 90, 900 / 90 + 700 / 90 }
  T.check(not trials.believable(t, tooFast[2], tooFast), 'but 324 km/h is not, though it is under 300 in a straight line')
  T.eq(trials.checkTrack({ id = 'r', name = 'Road', type = 'sprint', checkpoints = cps, road = { 100, 700 } }).road, nil,
    'a road shorter than the line is dropped')
  T.eq(trials.checkTrack({ id = 'r', name = 'Road', type = 'sprint', checkpoints = cps, road = { 900 } }).road, nil,
    'and one that does not fit the sections')
end

T.done('track builder')
