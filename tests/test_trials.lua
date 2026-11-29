local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
local F = require('fixtures')
local trials = require('earthFreight/trials')
local trialRuns = require('earthFreight/trialRuns')
local persistence = require('earthFreight/persistence')
local location = require('earthFreight/location')

-- ----- The week and the tracks ----------------------------------------------------------------------------------
-- 2026-11-29 13:00 UTC is Monday 30 November 00:00 in Sydney (summer time, UTC+11).
local MONDAY = 1795957200
T.eq(trials.sydneyOffset(MONDAY), 11 * 3600, 'Sydney is on summer time in November')
T.eq(trials.week(MONDAY).starts, MONDAY, 'the week starts at Monday midnight in Sydney')
T.eq(trials.week(MONDAY - 1).index, trials.week(MONDAY).index - 1, 'a second before is last week')
T.eq(trials.week(MONDAY).ends - MONDAY, 7 * 86400, 'and lasts seven days')
-- Winter: 2026-06-14 14:00 UTC is Monday 15 June 00:00 (UTC+10).
T.eq(trials.sydneyOffset(1781445600), 10 * 3600, 'winter time in June')
T.eq(trials.week(1781445600).starts, 1781445600, 'a winter week starts at Monday midnight too')
-- The week the clocks go forward (Sunday 4 October 2026) is an hour short.
local w = trials.week(1791158400) -- 2026-10-05 00:00 UTC
T.eq(w.ends - w.starts, 7 * 86400, 'the week after the change is a whole week')
local before = trials.week(w.starts - 1)
T.eq(before.ends - before.starts, 7 * 86400 - 3600, 'the week the clocks go forward is an hour short')

do
  local index = trials.week(MONDAY).index
  local last
  for i = index, index + 20 do
    local ids = trials.pick(i)
    T.eq(#ids, 3, 'three tracks a week')
    local circuit, seen = false, {}
    for _, id in ipairs(ids) do
      T.check(trials.BY_ID[id] ~= nil, 'a real track: ' .. id)
      T.check(not seen[id], 'no track twice in a week')
      seen[id] = true
      circuit = circuit or trials.BY_ID[id].type == 'circuit'
      if last then T.check(not last[id], 'none of last week\'s tracks: ' .. id) end
    end
    T.check(circuit, 'at least one circuit each week')
    last = seen
    T.eq(table.concat(trials.pick(i), ','), table.concat(ids, ','), 'the same week always gets the same tracks')
  end
end
T.eq(#trials.TRACKS, 6, 'the six tracks from Time Trials for BeamNG.Earth')
T.eq(trials.clock(192.4081), '3:12.408', 'times read as minutes, seconds and milliseconds')
T.eq(trials.clock(48.02), '48.020', 'under a minute, just seconds')

do
  local track = trials.BY_ID.turini
  local sections = trials.sections(track)
  T.eq(#sections, #track.checkpoints - 1, 'a sprint has a section to each checkpoint after the start')
  T.eq(#trials.sections(trials.BY_ID.bushey), #trials.BY_ID.bushey.checkpoints, 'a circuit goes back to the start too')
  local splits, total = {}, 0
  for i, m in ipairs(sections) do total = total + m / 30; splits[i] = total end
  T.check(trials.believable(track, total, splits), 'a run at 108 km/h is believed')
  local fast = {}
  for i, m in ipairs(sections) do fast[i] = (i == 1 and 0 or fast[i - 1]) + m / 200 end
  local ok, why = trials.believable(track, fast[#fast], fast)
  T.check(not ok and why == 'too_fast', 'one at 720 km/h is not')
  ok, why = trials.believable(track, total, { 1, 2 })
  T.check(not ok and why == 'splits', 'nor one with checkpoints missing')
  local medals = trials.medalTimes(track)
  T.eq(#medals, 3, 'gold, silver and bronze')
  T.check(medals[1].seconds < medals[2].seconds and medals[2].seconds < medals[3].seconds, 'gold is the fastest')
  T.eq(#trials.medalsFor(track, medals[1].seconds), 3, 'a gold time wins all three')
  T.eq(trials.medalsFor(track, medals[2].seconds + 1)[1].id, 'bronze', 'just slower than silver is bronze')
end

-- ----- A run in single player -------------------------------------------------------------------------------
local RACE = trials.RACE_CAR
local function game(options)
  options = options or {}
  local track = trials.BY_ID[options.track or 'turini']
  local start = track.checkpoints[1]
  local world = F.trialWorld(start.lat, start.lon)
  local c, io, a, g = F.controller({ aircraft = F.aircraft(), trialWorld = world, multiplayer = options.multiplayer })
  g.configParts[RACE.config] = { body = 'moonhawk_body' }
  g.carValues.moonhawk = 56000
  function g:readConfig(path) if path == RACE.config then return { model = 'moonhawk', parts = { body = 'moonhawk_body' } } end end
  function g:stockParts() return { body = 'moonhawk_body' } end
  local tick = c.tick
  c.tick = function(self, dt)
    a.vehicle = { id = g.vehicleId, model = g.model }
    return tick(self, dt)
  end
  c.now = function() return MONDAY + 3600 end
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = options.balance or 100000
  c:fuelReading(1, 30, 50)
  return c, a, g, io, world, track
end

-- Drives the car in a straight line from one route point to another at 40 m/s, 20 m a step.
local function lerp(p, q, f) return { lat = p.lat + (q.lat - p.lat) * f, lon = p.lon + (q.lon - p.lon) * f, alt = p.alt + (q.alt - p.alt) * f } end
local function driveTo(c, world, from, to)
  local d = location.distance({ latitude = from.lat, longitude = from.lon }, { latitude = to.lat, longitude = to.lon })
  local n = math.max(1, math.ceil(d / 20))
  for i = 1, n do
    world:at(lerp(from, to, i / n), 40)
    c.clock = c.clock + 0.5
    c:trialUpdate(0.5, 0.5 * (d / n) / 20)
  end
end
-- From standing in the start: Start, the countdown, and every checkpoint in turn (and a circuit back to the start).
local function race(c, world, track)
  world:at(track.checkpoints[1], 0)
  c:trialUpdate(0.1, 0.1)
  T.check(c:trialStart(), 'Start')
  for _ = 1, 10 do c.clock = c.clock + 0.5; c:trialUpdate(0.5, 0.5) end
  T.eq(c.trial.session.state, 'running', 'GO after the countdown')
  local cps = track.checkpoints
  for i = 2, #cps do driveTo(c, world, cps[i - 1], cps[i]) end
  if track.type == 'circuit' then driveTo(c, world, cps[#cps], cps[1]) end
end
-- From the Time Trials tab into the race car, at the start of a track.
local function toStart(c, a, g, world, track)
  T.check(c:raceTrack(track.id), 'Race')
  c:vehicleSpawned(); c:tick(0.1)
  T.eq(c.hire.stage, 'flying', 'in the race car')
  c:tick(0.1)
  T.eq(c.trial.stage, 'teleporting', 'off to the start')
  local cp = track.checkpoints[1]
  a.pose = { latitude = cp.lat, longitude = cp.lon }
  F.advance(c, 3)
  T.eq(c.trial.stage, 'ready', 'at the start')
end

do
  local c, a, g, io, world, track = game()
  local v = c:view().trials
  T.check(v ~= nil, 'the Time Trials tab')
  T.eq(#v.tracks, 3, 'three tracks this week')
  T.check(not v.car.owned and v.car.buyAllowed, 'the race car is for sale')
  T.eq(v.car.price, 56000, 'for the config\'s value')
  T.check(not v.tracks[1].raceAllowed and v.tracks[1].problem:find('Buy the race car', 1, true) ~= nil, 'no racing without it')
  T.check(not c:buyRaceCar(), 'the first press asks to confirm'); T.eq(c.profile.progression.balance, 100000, 'nothing paid yet')
  T.check(c:buyRaceCar(), 'bought'); T.eq(c.profile.progression.balance, 44000, 'for $56,000')
  T.check(c.profile.raceCar ~= nil, 'and kept with the career')
  local saved = c.store:load()
  T.check(saved and saved.raceCar ~= nil, 'saved straight away')
  T.check(not c:buyRaceCar(), 'not twice')
  -- A track not on this week can't be raced.
  local off
  for _, t in ipairs(trials.TRACKS) do
    local on = false
    for _, id in ipairs(c:trialWeek().tracks) do on = on or id == t.id end
    if not on then off = t.id end
  end
  T.check(not c:raceTrack(off), 'not a track from another week')
  local onWeek = c:trialWeek().tracks
  local id
  for _, t in ipairs(onWeek) do if trials.BY_ID[t].type == 'sprint' then id = t end end
  track = trials.BY_ID[id]
  world = F.trialWorld(track.checkpoints[1].lat, track.checkpoints[1].lon)
  c.trialWorld = world
  local writes = io.writes
  toStart(c, a, g, world, track)
  T.check(io.writes > writes, 'the game was saved before leaving the car')
  T.eq(g.spawns[#g.spawns].model, 'moonhawk', 'the race car took the car\'s place')
  T.eq(a.teleports[#a.teleports].latitude, track.checkpoints[1].lat, 'teleported to the start for free')
  T.eq(c.profile.progression.balance, 44000, 'nothing charged for it')
  T.check(world.placed >= 1, 'set down on the start line')
  T.check(not c:view().saveAllowed, 'no Save in the race car')
  T.check(not c:goSightseeing(), 'no sightseeing from the race car')
  -- Damaged: Start waits for the free repair.
  g.damage = 5000
  world:at(track.checkpoints[1], 0); c:trialUpdate(0.1, 0.1)
  T.check(c:trialStartProblem():find('Repair for free', 1, true) ~= nil, 'a damaged car needs the free repair')
  T.check(c:trialRepair(), 'repaired'); T.eq(g.damage, 0, 'as new'); T.eq(c.profile.progression.balance, 44000, 'for free')
  race(c, world, track)
  local snap = c.trial.session:snapshot()
  T.eq(snap.state, 'finished', 'the run finished at the last checkpoint')
  local result = c.trial.result
  T.check(result ~= nil and result.time > 0, 'with a time')
  T.check(result.best and result.record, 'the week\'s best and the track\'s record')
  local medals = trials.medalsFor(track, result.time)
  T.check(#medals > 0, 'fast enough for a medal')
  local pay = 0
  for _, m in ipairs(medals) do pay = pay + m.pay end
  T.eq(c.profile.progression.balance, 44000 + pay, 'medals pay out')
  T.eq(c.profile.trials.best[id], result.time, 'kept as this week\'s best')
  -- The same medals don't pay again this week.
  T.check(c:trialAgain(), 'Run again'); c:tick(0.1); F.advance(c, 3)
  race(c, world, track)
  T.eq(c.profile.progression.balance, 44000 + pay, 'medals pay once a week')
  local tv = c:view().trials
  local row
  for _, r in ipairs(tv.tracks) do if r.id == id then row = r end end
  T.check(row.here and row.best ~= nil, 'the tab shows your best')
  T.check(row.medals[#row.medals].won, 'and the medals won')
  -- Back to my car: the car and the career come back, and the times are saved.
  world:at(track.checkpoints[#track.checkpoints], 0)
  T.check(c:trialBack(), 'Back to my car'); F.advance(c, 1)
  a.pose = F.copy(F.PENRITH); F.advance(c, 5)
  T.eq(c.hire, nil, 'back in the pickup'); T.eq(c.trial, nil, 'the run is over')
  T.eq(g.model, 'pickup', 'the pickup came back')
  F.advance(c, 5)
  local s2 = c.store:load()
  T.check(s2 and s2.trials and s2.trials.best[id] ~= nil, 'the week\'s best was saved')
  T.check(s2.trials.medals[id] ~= nil, 'and the medals')
  T.eq(s2.raceCar.worth, 56000, 'the race car\'s worth goes in the save')
  -- A new week starts the best and medals again; the record stays.
  c.now = function() return MONDAY + 7 * 86400 + 60 end
  local t2 = trialRuns.weekly(c.profile, trials.week(c.now()).index)
  T.eq(next(t2.best), nil, 'a new week, no best yet'); T.check(t2.records[id] ~= nil, 'the record stays')
end

-- A circuit is one lap from a standing start; a reset costs the penalty.
do
  local c, a, g, io, world = game()
  c:buyRaceCar(); c:buyRaceCar()
  local id
  for _, t in ipairs(c:trialWeek().tracks) do if trials.BY_ID[t].type == 'circuit' then id = t end end
  local track = trials.BY_ID[id]
  world = F.trialWorld(track.checkpoints[1].lat, track.checkpoints[1].lon)
  c.trialWorld = world
  toStart(c, a, g, world, track)
  world:at(track.checkpoints[1], 0); c:trialUpdate(0.1, 0.1)
  c:trialStart(); for _ = 1, 10 do c.clock = c.clock + 0.5; c:trialUpdate(0.5, 0.5) end
  local cps = track.checkpoints
  driveTo(c, world, cps[1], cps[2])
  c:trialVehicleReset(1)
  T.eq(c.trial.resets, 1, 'a reset is counted')
  for i = 3, #cps do driveTo(c, world, cps[i - 1], cps[i]) end
  driveTo(c, world, cps[#cps], cps[1])
  T.eq(c.trial.session.state, 'finished', 'one lap and the circuit is done')
  T.check(c.trial.result and c.trial.result.time > 0, 'with the lap time')
  -- A teleport during a run cancels it.
  T.check(c:trialAgain(), 'again'); F.advance(c, 3)
  world:at(cps[1], 0); c:trialUpdate(0.1, 0.1)
  c:trialStart(); for _ = 1, 10 do c:trialUpdate(0.5, 0.5) end
  c:trialTeleported()
  T.eq(c.trial.session.state, 'cancelled', 'a teleport cancels the run')
  T.check(c:view().trials.run.feedback:find('teleported', 1, true) ~= nil, 'and says so')
end

-- The save keeps the race car's tuning and paint, and refuses nonsense.
do
  local base = F.save(3)
  base.raceCar = { model = 'moonhawk', vars = { ['$tirepressure_F'] = 30 }, paints = { { baseColor = { 1, 0, 0, 1 } } }, worth = 56000 }
  base.trials = { week = 2970, best = { turini = 300.5 }, medals = { turini = 2 }, records = { turini = 290 } }
  local clean = persistence.validate(base)
  T.check(clean ~= nil, 'a save with the race car and times loads')
  T.eq(clean.raceCar.vars['$tirepressure_F'], 30, 'with its tuning')
  T.eq(clean.trials.medals.turini, 2, 'and the medals')
  base.trials.best = { ['../x'] = 1 }
  T.eq(persistence.validate(base), nil, 'a bad track id is refused')
  base.trials.best, base.trials.medals = {}, { turini = 7 }
  T.eq(persistence.validate(base), nil, 'and a medal that does not exist')
end

-- Online: the server's week, its board, and the run sent to it.
do
  local sent, body = {}, nil
  local MPC = require('earthFreight/multiplayer')
  local session = MPC.new({ io = F.io(), send = function(event) sent[#sent + 1] = { event, body } end,
    encode = function(t) body = t; return 'json' end, decode = function(t) return t end })
  session.state = 'server'
  local c, a, g, io, world = game()
  c.mp = session
  session.trialsRaw = { week = 2970, left = 3600, tracks = { 'bushey', 'turini', 'pikes' }, prizes = { 500000, 250000, 100000 },
    boards = { turini = { { name = 'Ann', time = 400.25 }, { name = 'Bob', time = 410 } } }, mine = { turini = 2 } }
  c:trialsReceived()
  T.eq(c:trialWeek().tracks[2], 'turini', 'the server\'s tracks')
  T.eq(c:trialWeek().ends, MONDAY + 3600 + 3600, 'and when its week ends')
  c:buyRaceCar(); c:buyRaceCar()
  local v = c:view().trials
  T.check(v.online, 'online')
  T.eq(v.prizes[1], 500000, 'the prizes')
  local row = v.tracks[2]
  T.eq(row.board[1].name, 'Ann', 'the board'); T.eq(row.place, 2, 'and your place')
  T.eq(row.medals, nil, 'no medals online')
  local track = trials.BY_ID.turini
  world = F.trialWorld(track.checkpoints[1].lat, track.checkpoints[1].lon)
  c.trialWorld = world
  toStart(c, a, g, world, track)
  local money = c.profile.progression.balance
  race(c, world, track)
  local function find(event) for _, e in ipairs(sent) do if e[1] == event then return e end end end
  local go, done = find('wwtcTrialGo'), find('wwtcTrialDone')
  T.check(go ~= nil and go[2].track == 'turini', 'GO is sent, for the track')
  sent = { go, done }
  T.check(done ~= nil, 'and the time'); T.eq(#sent[2][2].splits, #track.checkpoints - 1, 'with its splits')
  T.eq(sent[2][2].car, RACE.config, 'and the car'); T.check(sent[2][2].parts, 'with its own parts')
  T.eq(c.profile.progression.balance, money, 'no medal money online')
  c:trialAnswered({ track = 'turini', ok = true, place = 1 })
  T.eq(c.trial.result.place, 1, 'the server\'s place')
  c:trialAnswered({ track = 'turini', ok = false, why = 'too_fast' })
  T.check(c.trial.result.refused:find('faster', 1, true) ~= nil, 'or why it was not taken')
  T.eq(trialRuns.clean({ week = 1 }), nil, 'a message with no tracks is dropped')
  local odd = trialRuns.clean({ week = 2970, tracks = { 'nowhere', 'turini' }, boards = { turini = { { name = 'x', time = -1 } } } }, 0)
  T.eq(#odd.tracks, 1, 'unknown tracks are dropped'); T.eq(#odd.boards.turini, 0, 'and impossible times')
end

T.done('time trials')
