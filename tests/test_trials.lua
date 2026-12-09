local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
local F = require('fixtures')
local trials = require('earthFreight/trials')
local trialGhost = require('earthFreight/trialGhost')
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

-- Tracks made up for the tests: straight lines north from a point, a checkpoint every step degrees of latitude.
local function line(n, step, lat0)
  local cps = {}
  for i = 1, n do cps[i] = { lat = (lat0 or 44) + (i - 1) * step, lon = 7.4, alt = 100, heading = 0, width = 12 } end
  return cps
end
local function track(id, kind, n)
  local cps = line(n or 4, 0.01)
  return { id = id, name = 'Track ' .. id, type = kind, checkpoints = cps, length = 1000 * (n or 4) }
end
local LIST = { track('a', 'sprint'), track('b', 'circuit'), track('c', 'sprint'), track('d', 'sprint'), track('e', 'circuit'),
  track('f', 'sprint') }
local IN_LIST = {}
for _, t in ipairs(LIST) do IN_LIST[t.id] = t end

do
  local index = trials.week(MONDAY).index
  local last
  for i = index, index + 20 do
    local ids = trials.pick(i, LIST)
    T.eq(#ids, 3, 'three tracks a week')
    local circuit, seen = false, {}
    for _, id in ipairs(ids) do
      T.check(IN_LIST[id] ~= nil, 'a real track: ' .. id)
      T.check(not seen[id], 'no track twice in a week')
      seen[id] = true
      circuit = circuit or IN_LIST[id].type == 'circuit'
      if last then T.check(not last[id], 'none of last week\'s tracks: ' .. id) end
    end
    T.check(circuit, 'at least one circuit each week')
    last = seen
    T.eq(table.concat(trials.pick(i, LIST), ','), table.concat(ids, ','), 'the same week always gets the same tracks')
  end
  T.eq(#trials.pick(index), 0, 'no built-in tracks while Time Trials are being rebuilt')
end
T.eq(#trials.TRACKS, 0, 'no built-in tracks')
T.eq(trials.PAUSED, nil, 'Time Trials are on')
T.eq(trials.clock(192.4081), '3:12.408', 'times read as minutes, seconds and milliseconds')
T.eq(trials.clock(48.02), '48.020', 'under a minute, just seconds')

do
  local sprint = track('s', 'sprint', 5)
  local sections = trials.sections(sprint)
  T.eq(#sections, #sprint.checkpoints - 1, 'a sprint has a section to each checkpoint after the start')
  local loop = track('l', 'circuit', 4)
  T.eq(#trials.sections(loop), #loop.checkpoints, 'a circuit goes back to the start too')
  local splits, total = {}, 0
  for i, m in ipairs(sections) do total = total + m / 30; splits[i] = total end
  T.check(trials.believable(sprint, total, splits), 'a run at 108 km/h is believed')
  local fast = {}
  for i, m in ipairs(sections) do fast[i] = (i == 1 and 0 or fast[i - 1]) + m / 200 end
  local ok, why = trials.believable(sprint, fast[#fast], fast)
  T.check(not ok and why == 'too_fast', 'one at 720 km/h is not')
  ok, why = trials.believable(sprint, total, { 1, 2 })
  T.check(not ok and why == 'splits', 'nor one with checkpoints missing')
end

-- ----- The Time Trials tab while they are paused (set PAUSED to pause them) --------------------------------------
trials.PAUSED = 'Time Trials are paused for now.'
local function game()
  local c, io, a, g = F.controller({ aircraft = F.aircraft() })
  c.now = function() return MONDAY + 3600 end
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = 100000
  c:fuelReading(1, 30, 50)
  return c, a, g, io
end

do
  local c = game()
  local v = c:view().trials
  T.check(v ~= nil, 'the tab is there')
  T.eq(v.paused, trials.PAUSED, 'and says Time Trials are being rebuilt')
  T.eq(#v.tracks, 0, 'with no tracks this week')
  T.check(v.car.owned, 'the race car is still yours')
  T.eq(v.maker, nil, 'no track maker')
  T.eq(c:raceTrack('a'), false, 'no run can start')
  T.eq(c.trialFeedback, trials.PAUSED, 'and it says why')
  T.eq(c.trial, nil, 'nothing is started')
  T.eq(c.hire, nil, 'and the truck stays')
end

-- The save keeps the race car's tuning and paint, and refuses nonsense.
do
  local base = F.save(3)
  base.raceCar = { model = 'moonhawk', vars = { ['$tirepressure_F'] = 30 }, paints = { { baseColor = { 1, 0, 0, 1 } } }, worth = 56000 }
  base.trials = { week = 2970, best = { turini = 300.5 }, medals = { turini = 2 }, records = { turini = 290 } }
  local clean = persistence.validate(base)
  T.check(clean ~= nil, 'a save with the race car and times loads')
  T.eq(clean.raceCar.vars['$tirepressure_F'], 30, 'with its tuning')
  base.raceCar.tyres = 'rally'
  T.eq(persistence.validate(base).raceCar.tyres, 'rally', 'and its tyres')
  base.raceCar.tyres = 'snow'
  T.eq(persistence.validate(base).raceCar.tyres, nil, 'tyres that don\'t exist are forgotten')
  base.raceCar.tyres = nil
  T.eq(clean.trials.medals.turini, 2, 'and the medals from when single player had Time Trials')
  base.trials.splits = { turini = { 50, 120.5, 290 }, pikes = { 10, 5 }, bushey = 'x' }
  clean = persistence.validate(base)
  T.eq(#clean.trials.splits.turini, 3, 'the record\'s checkpoint times')
  T.eq(clean.trials.splits.pikes, nil, 'times without a record, or going backwards, are dropped')
  T.eq(clean.trials.splits.bushey, nil, 'and nonsense'); base.trials.splits = nil
  base.trials.best = { ['../x'] = 1 }
  T.eq(persistence.validate(base), nil, 'a bad track id is refused')
  base.trials.best, base.trials.medals = {}, { turini = 7 }
  T.eq(persistence.validate(base), nil, 'and a medal that does not exist')
end

-- Online: the server's week and its boards are still shown, but no run starts.
do
  local sent, body = {}, nil
  local MPC = require('earthFreight/multiplayer')
  local session = MPC.new({ io = F.io(), send = function(event) sent[#sent + 1] = { event, body } end,
    encode = function(t) body = t; return 'json' end, decode = function(t) return t end })
  session.state = 'server'
  local c = game()
  c.mp = session
  local def = { id = 'c1', name = 'Admin Hill', type = 'sprint', checkpoints = line(4, 0.005), by = 'Sam', stars = 4.25,
    votes = 3, canRate = true, rated = 2 }
  session.trialsRaw = { week = 2970, left = 3600, tracks = { 'c1', 'nowhere' }, defs = { def }, prizes = { 500000, 250000, 100000 },
    boards = { c1 = { { name = 'Ann', time = 400.25, lap = 99.5 }, { name = 'Bob', time = 410 } } }, mine = { c1 = 2 },
    lastWeek = { { track = 'c0', winners = { { name = 'Ann', time = 99, prize = 500000 } } } }, names = { c0 = 'Old Made Track' } }
  c:trialsReceived()
  T.eq(#c:trialWeek().tracks, 1, 'the server\'s tracks, without unknown ones')
  T.eq(c:trialWeek().ends, MONDAY + 3600 + 3600, 'and when its week ends')
  local v = c:view().trials
  T.check(v.online, 'online')
  T.eq(v.prizes[1], 500000, 'the prizes')
  T.eq(v.paused, trials.PAUSED, 'being rebuilt online too')
  local row = v.tracks[1]
  T.eq(row.name, 'Admin Hill', 'a made track is on the tab')
  T.eq(row.board[1].name, 'Ann', 'the board'); T.eq(row.place, 2, 'and your place')
  T.eq(row.board[1].lap, 99.5, 'with a best lap when the server keeps one')
  -- Who made it and its stars, a picture of it, and stars from you once you've raced it.
  T.eq(row.by, 'Sam', 'who made it'); T.eq(row.stars, 4.3, 'its stars'); T.eq(row.votes, 3, 'and votes')
  T.eq(row.canRate, true, 'you can rate it'); T.eq(row.rated, 2, 'and see your stars')
  T.check(row.preview and row.preview.line:find(',') ~= nil, 'a map of it on the card')
  T.eq(row.laps, nil, 'a sprint has no laps')
  sent = {}
  session.trackRate = function(_, t) sent[#sent + 1] = { 'rate', t }; return true end
  T.eq(c:rateTrack('c1', 5), true, 'five stars from the week\'s card')
  T.eq(sent[1][2].stars, 5, 'sent'); T.eq(c:view().trials.tracks[1].rated, 5, 'and shown')
  T.eq(row.raceAllowed, false, 'but it can\'t be raced'); T.eq(row.problem, trials.PAUSED, 'and says why')
  T.eq(v.lastWeek[1].name, 'Old Made Track', 'last week\'s made track keeps its name')
  sent = {}
  T.eq(c:raceTrack('c1'), false, 'Race does nothing')
  T.eq(#sent, 0, 'and nothing is sent')
  T.eq(trialRuns.clean({ week = 1 }), nil, 'a message with no tracks is dropped')
  local odd = trialRuns.clean({ week = 2970, tracks = { 'nowhere', 'c1' }, boards = { c1 = { { name = 'x', time = -1 } } } }, 0)
  T.eq(#odd.tracks, 1, 'unknown tracks are dropped'); T.eq(#odd.boards.c1, 0, 'and impossible times')
end

-- Tracks players made: checked, listed on Player tracks and rated. Racing them waits for the rebuild.
do
  local made, why = trials.checkTrack({ id = 'c1', name = '  Col de "Test"  ', type = 'sprint', checkpoints = line(4, 0.005) })
  T.check(made ~= nil, 'a made track checks out')
  T.eq(made.name, 'Col de Test', 'its name is tidied')
  T.check(made.length > 1600 and made.length < 1700, 'its length is the straight lines between checkpoints')
  made, why = trials.checkTrack({ id = 'c1', name = 'Short', type = 'sprint', checkpoints = line(3, 0.001) })
  T.check(made == nil and why:find('short', 1, true), 'a track under 1 km is refused')
  made, why = trials.checkTrack({ id = 'c1', name = 'Loop', type = 'circuit', checkpoints = line(2, 0.01) })
  T.check(made == nil and why:find('circuit', 1, true), 'a circuit needs three checkpoints')
  made, why = trials.checkTrack({ id = 'c1', name = 'Close', type = 'sprint', checkpoints = { line(1, 0)[1], line(1, 0, 44.0001)[1], line(1, 0, 44.02)[1] } })
  T.check(made == nil and why:find('too close', 1, true), 'checkpoints on top of each other are refused')
  local bad = line(3, 0.005); bad[2].width = 500
  T.eq(trials.checkTrack({ id = 'c1', name = 'Wide', type = 'sprint', checkpoints = bad }), nil, 'and a checkpoint too wide')

  local sent, body = {}, nil
  local MPC = require('earthFreight/multiplayer')
  local session = MPC.new({ io = F.io(), send = function(event) sent[#sent + 1] = { event, body } end,
    encode = function(t) body = t; return 'json' end, decode = function(t) return t end })
  local c = game()
  T.eq(c:view().trials.community, nil, 'no Player tracks in single player')
  session.state = 'server'
  c.mp = session
  session.trialsRaw = { week = 2970, left = 3600, tracks = {} }
  c:trialsReceived()
  T.eq(c:view().trials.community.waiting, true, 'Player tracks wait for the server')
  T.eq(c:view().trials.maker, nil, 'and there is no track maker')

  c:multiplayerEvent('wwtcCommunity', { left = 1, perWeek = 2, tracks = {
    { id = 'c5', name = 'Sam Run', type = 'sprint', length = 1667, by = 'Sam', stars = 4.25, votes = 3,
      top = { { name = 'Ann', time = 70.5 }, { name = 'Bob', time = -3 } } },
    { id = 'c1', name = 'Admin Hill', type = 'sprint', length = 1667, by = 'You', yours = true, pick = true },
    { id = 'c7', name = 'Two Laps', type = 'circuit', laps = 2, length = 1500, by = 'Sam' },
    { id = 'c8', name = 'Odd Laps', type = 'circuit', laps = 99, length = 1500, by = 'Sam' },
    { id = 'turini', name = 'Not a player track', length = 1000 }, 'junk' } })
  local v = c:view().trials.community
  T.eq(#v.tracks, 4, 'only player tracks are listed')
  T.eq(v.tracks[3].laps, 2, 'a circuit\'s laps'); T.eq(v.tracks[4].laps, nil, 'not impossible ones')
  T.eq(v.tracks[1].laps, nil, 'and none on a sprint')
  T.eq(v.tracks[1].by, 'Sam', 'who made it'); T.eq(v.tracks[1].stars, 4.3, 'its stars'); T.eq(v.tracks[1].votes, 3, 'and votes')
  T.eq(#v.tracks[1].top, 1, 'its best times, without impossible ones'); T.eq(v.tracks[1].km, 1.7, 'and its length')
  T.eq(v.tracks[2].pick, true, 'in the weekly pick'); T.eq(v.tracks[2].yours, true, 'and yours')
  T.eq(v.tracks[1].raceAllowed, false, 'it can\'t be raced while Time Trials are being rebuilt')
  T.eq(v.tracks[1].problem, trials.PAUSED, 'and says why')
  sent = {}
  T.eq(c:reviewTrack('c5'), false, 'Race on Player tracks does nothing')
  T.eq(#sent, 0, 'and asks the server for nothing')
  T.eq(c:rateTrack('c5', 5), false, 'no stars before finishing a run on it')
  c:multiplayerEvent('wwtcCommunity', { left = 1, perWeek = 2, tracks = {
    { id = 'c5', name = 'Sam Run', type = 'sprint', length = 1667, by = 'Sam', canRate = true, best = 50 } } })
  sent = {}
  T.eq(c:rateTrack('c5', 9), false, 'stars go from 1 to 5')
  T.eq(c:rateTrack('c5', 4), true, 'four stars for one finished before')
  T.eq(sent[1][1], 'wwtcTrackRate', 'sent to the server'); T.eq(sent[1][2].stars, 4, 'with the stars')
  T.eq(c:view().trials.community.tracks[1].rated, 4, 'and shown at once')
  T.eq(c:reviewTrack('nowhere'), false, 'a track not on Player tracks can\'t be raced for review')

  -- The admin card: only for admins, with what the server sent, and each change sent to it.
  local cardMsg = { perWeek = 3, tracks = {
    { id = 'pikes', name = 'Pikes Peak', type = 'sprint', length = 19000, nextWeek = true, now = true, on = true, times = 4 },
    { id = 'c5', name = 'Sam Run', type = 'sprint', length = 1667, by = 'Sam', made = true, stars = 4.5, votes = 2, raced = 3 },
    { id = 'bosch', name = 'Bosch Ring', type = 'circuit', length = 5000, nextWeek = true },
    { id = 'BAD id', name = 'x', length = 100 } },
    next = { week = 2972, tracks = { 'pikes', 'bosch', 'c5' }, auto = { 'bosch', 'pikes', 'c5' }, chosen = true } }
  c:multiplayerEvent('wwtcTrialAdmin', cardMsg)
  T.eq(c:view().trials.admin, nil, 'no admin card for players who are not admins')
  T.eq(c:trialPool('add', 'c5'), false, 'and no changes')
  session.admin = { targets = {} }
  local card = c:view().trials.admin
  T.eq(#card.tracks, 3, 'every track, without broken ones'); T.eq(card.pool, 2, 'two in the pick')
  T.eq(card.tracks[2].by, 'Sam', 'who made it'); T.eq(card.tracks[2].raced, 3, 'and how many raced it')
  T.eq(card.next.tracks[3].name, 'Sam Run', 'next week\'s tracks by name'); T.eq(card.next.chosen, true, 'picked by hand')
  T.eq(card.next.auto[3].name, 'Sam Run', 'and the random pick')
  sent = {}
  T.eq(c:trialPool('add', 'c5'), true, 'Put in')
  T.eq(sent[1][1], 'wwtcTrialAdminDo', 'sent to the server'); T.eq(sent[1][2].action, 'add', 'to add'); T.eq(sent[1][2].id, 'c5', 'c5')
  T.eq(c:view().trials.admin.sending, true, 'waiting for the answer')
  cardMsg.feedback = 'Sam Run is in the weekly prize pick from next week.'
  cardMsg.tracks[2].nextWeek = true
  c:multiplayerEvent('wwtcTrialAdmin', cardMsg)
  T.eq(c:view().trials.admin.feedback, cardMsg.feedback, 'the server\'s answer')
  T.eq(c:view().trials.admin.sending, nil, 'no longer waiting')
  sent = {}
  T.eq(c:trialPool('delete', 'pikes'), false, 'built-in tracks can\'t be deleted')
  T.eq(c:trialPool('delete', 'c5'), false, 'Delete asks first')
  T.eq(c:view().trials.admin.tracks[2].deleteArmed, true, 'and shows Confirm')
  T.eq(c:trialPool('delete', 'c5'), true, 'Confirm deletes'); T.eq(sent[1][2].action, 'delete', 'sent')
  T.eq(c:trialNext({ 'pikes', 'bosch' }), false, 'next week needs three tracks')
  T.eq(c:trialNext({ 'pikes', 'bosch', 'bosch' }), false, 'three different ones')
  T.eq(c:trialNext({ 'pikes', 'bosch', 'nowhere' }), false, 'on the card')
  T.eq(c:trialNext({ 'c5', 'pikes', 'bosch' }), true, 'Set next week')
  T.eq(sent[#sent][2].action, 'next', 'sent'); T.eq(table.concat(sent[#sent][2].tracks, ','), 'c5,pikes,bosch', 'with the tracks')
  T.eq(c:trialPool('auto'), true, 'Use the random pick'); T.eq(sent[#sent][2].action, 'auto', 'sent')
  T.eq(c:trialPool('nuke', 'c5'), false, 'nothing else')
  -- This week, now: On this week, and Off this week (asks first, saying how many times go).
  card = c:view().trials.admin
  T.eq(card.onWeek, 1, 'one track on this week'); T.eq(card.weekMax, 6, 'of at most six'); T.eq(card.tracks[1].times, 4, 'with its times')
  T.eq(card.tracks[2].times, nil, 'times only for tracks on this week')
  sent = {}
  T.eq(c:trialPool('on', 'c5'), true, 'On this week'); T.eq(sent[1][2].action, 'on', 'sent')
  T.eq(c:trialPool('off', 'c5'), false, 'not on this week, so nothing to take off')
  T.eq(c:trialPool('off', 'pikes'), false, 'Off this week asks first')
  T.check(c:view().trials.admin.feedback:find('4 times go', 1, true), 'saying the times go: ' .. tostring(c:view().trials.admin.feedback))
  T.eq(c:view().trials.admin.tracks[1].offArmed, true, 'and shows Confirm')
  T.eq(c:view().trials.admin.tracks[1].deleteArmed, nil, 'not Delete\'s Confirm')
  T.eq(c:trialPool('off', 'pikes'), true, 'Confirm takes it off'); T.eq(sent[#sent][2].action, 'off', 'sent')
end

-- ----- A whole run on our own timer, online, as it will be once Time Trials are back --------------------------------
-- The game side is a stand-in world: the car's latitude and longitude, which the test moves.
local function fakeWorld()
  local w = { car = { lat = 0, lon = 0, alt = 100, speed = 0 }, frozen = false, placed = 0, gpsTo = {}, drawn = 0, rebasedCount = 0 }
  local W = {}
  function W:car() return { lat = w.car.lat, lon = w.car.lon, alt = w.car.alt, speed = w.car.speed } end
  function W:ready() return true end
  function W:carId() return 2 end
  function W:placeAtStart(track)
    w.placed = w.placed + 1
    w.car.lat, w.car.lon, w.car.speed = track.checkpoints[1].lat, track.checkpoints[1].lon, 0
    return true
  end
  function W:freeze(on) w.frozen = on end
  function W:refreeze() end
  function W:draw(run) w.drawn = w.drawn + 1; w.run = run end
  function W:rebased() w.rebasedCount = w.rebasedCount + 1 end
  function W:gps(cp, name) w.gpsTo[#w.gpsTo + 1] = cp or false end
  function W:drawGhost(lat, lon, trend) w.ghosts = (w.ghosts or 0) + 1; w.ghostAt = { lat = lat, lon = lon }; w.ghostTrend = trend; return true end
  W.state = w
  return W
end

trials.PAUSED = nil
do
  local was = trials.PAUSED
  trials.PAUSED = nil
  local world = fakeWorld()
  local c, _, a = F.controller({ aircraft = F.aircraft(), trialWorld = world })
  c.now = function() return MONDAY + 3600 end
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c:fuelReading(1, 30, 50)
  T.eq(c:raceTrack('a'), false, 'single player: no Time Trials')
  T.eq(c.trialFeedback, trialRuns.ONLINE_ONLY, 'they are online only')
  T.eq(c:view().trials.onlineOnly, trialRuns.ONLINE_ONLY, 'and the tab says so')

  local sent, body = {}, nil
  local MPC = require('earthFreight/multiplayer')
  local session = MPC.new({ io = F.io(), send = function(event) sent[#sent + 1] = { event, body } end,
    encode = function(t) body = t; return 'json' end, decode = function(t) return t end })
  session.state = 'server'
  c.mp = session
  local def = { id = 'c9', name = 'Our Hill', type = 'sprint', checkpoints = line(3, 0.005) }
  session.trialsRaw = { week = 2970, left = 3600, tracks = { 'c9' }, defs = { def }, prizes = { 500000, 250000, 100000 } }
  c:trialsReceived()
  T.eq(c:view().trials.onlineOnly, nil, 'online the tab does not say online only')
  T.eq(c:raceTrack('c9'), true, 'Race')
  -- The race car turns up.
  a.vehicle = { id = 2, model = 'etki' }
  c:vehicleSpawned(); c:tick(0.1)
  T.eq(c.hire.stage, 'flying', 'in the race car')
  local start = trials.BY_ID.c9.checkpoints[1]
  a.pose = { latitude = start.lat, longitude = start.lon }
  for _ = 1, 6 do c:tick(0.6) end
  T.eq(c.trial.stage, 'ready', 'set down at the start')
  T.check(world.state.placed >= 1, 'on the start line')
  c:trialUpdate(1 / 60, 1 / 60)
  T.eq(c:trialStartProblem(), nil, 'Start is on, stopped on the line')
  sent = {}
  local placedBefore = world.state.placed
  T.eq(c:trialStart(), true, 'Start')
  T.eq(world.state.placed, placedBefore, 'Start leaves the car where it is: no teleport, so no reset (the engine stays on)')
  T.eq(world.state.frozen, true, 'held still for the countdown')
  for _ = 1, 400 do if c.trial.run.state ~= 'staged' then break end; c:trialUpdate(1 / 60, 1 / 60) end
  T.eq(c.trial.run.state, 'running', 'GO')
  T.eq(world.state.frozen, false, 'let go at GO')
  T.eq(sent[1] and sent[1][1], 'wwtcTrialGo', 'the server is told the clock started')
  T.check(world.state.gpsTo[#world.state.gpsTo] == trials.BY_ID.c9.checkpoints[2], 'the GPS points at the next gate')
  -- North at 30 m/s, with an origin shift on the way.
  local metresPerDegree = 6371008.8 * math.pi / 180
  for f = 1, 60 * 60 do
    world.state.car.lat = start.lat + (f / 60) * 30 / metresPerDegree
    world.state.car.speed = 30
    if f == 900 then c:trialRebased({ purpose = 'origin' }) end
    c:trialUpdate(1 / 60, 1 / 60)
    if c.trial.run.state ~= 'running' then break end
  end
  T.eq(world.state.rebasedCount, 1, 'the world is told Earth moved')
  T.eq(c.trial.run.state, 'finished', 'finished, through an origin shift')
  local done
  for _, m in ipairs(sent) do if m[1] == 'wwtcTrialDone' then done = m[2] end end
  T.check(done ~= nil, 'the time is sent to the server')
  T.near(done.time, trials.BY_ID.c9.length / 30, 0.03, 'the time it took')
  T.eq(#done.splits, 2, 'with each gate\'s time')
  T.check(trials.believable(trials.BY_ID.c9, done.time, done.splits), 'which the server believes')
  T.eq(done.resets, 0, 'and no resets')
  T.eq(c:view().trials.run.state, 'finished', 'the tab shows the finish')
  T.eq(world.state.gpsTo[#world.state.gpsTo], false, 'and the GPS is the player\'s again')
  -- The run's path goes with the time, and is kept on this PC as the ghost of your best.
  T.check(type(done.path) == 'table' and #done.path.e > 100, 'the run\'s path is sent with its time')
  T.near(done.path.time, done.time, 0.001, 'with the run\'s time')
  T.check(c.ghosts.tracks.c9 ~= nil, 'and kept as your best path')
  T.eq(world.state.ghosts, nil, 'no ghost on the first run: there was no path yet')

  -- Again, racing your own ghost: the ball is drawn and the gap is live between gates.
  T.eq(c:trialAgain(), true, 'Again')
  for _ = 1, 6 do c:tick(0.6) end
  c:trialUpdate(1 / 60, 1 / 60)
  local gv = c:view().trials.run.ghost
  T.eq(gv.choice, 'mine', 'your best is the ghost to start with'); T.eq(gv.racing, 'mine', 'and it is raced')
  T.eq(c:view().trials.run.pickTyres, nil, 'Run again goes straight to the line, without pit prep')
  T.eq(c:view().trials.run.pitsAllowed, true, 'the run card can open pit prep')
  T.eq(c:trialPits(true), true, 'Pit prep')
  T.eq(c:view().trials.run.pickTyres, true, 'opens it')
  T.eq(c:setRaceTyres('rally'), true, 'Rally tyres')
  T.eq(c:view().trials.run.pickTyres, true, 'picking tyres no longer closes pit prep')
  T.eq(c:setRaceTyres('road'), true, 'back to Road')
  T.eq(c:trialPits(false), true, 'Go to the line')
  T.eq(c:view().trials.run.pickTyres, nil, 'closes it')
  c:trialPits(true)
  T.eq(c:trialStart(), true, 'Start')
  T.eq(c:view().trials.run.pickTyres, nil, 'which Start closes')
  T.eq(c:trialPits(true), false, 'no pit prep during a run')
  for _ = 1, 400 do if c.trial.run.state ~= 'staged' then break end; c:trialUpdate(1 / 60, 1 / 60) end
  T.check((world.state.ghosts or 0) > 0, 'the ghost waits on the start line during the countdown')
  T.eq(c:trialGhost('off'), false, 'the ghost can\'t be changed during a run')
  local gaps = {}
  for f = 1, 60 * 60 do
    -- 10% slower than the best for the first 20 s, then as fast.
    local speed = f <= 60 * 20 and 27 or 30
    world.state.car.lat = world.state.car.lat + (speed / 60) / metresPerDegree
    c:trialUpdate(1 / 60, 1 / 60)
    if c.trial.run.state ~= 'running' then break end
    if f == 60 * 5 or f == 60 * 20 then gaps[#gaps + 1] = c:view().trials.run.delta end
    if f == 15 then T.eq(world.state.ghostTrend, nil, 'the ball keeps its colour for the first half second') end
    if f == 60 * 5 then T.eq(world.state.ghostTrend, 'lose', 'and goes red while you lose time to it') end
  end
  T.near(gaps[1], 0.5, 0.15, 'the gap is live between gates: half a second behind after 5 s at 90%')
  T.near(gaps[2], 2, 0.2, 'and 2 s behind after 20 s')
  T.near(world.state.ghostAt.lat, start.lat + trials.BY_ID.c9.length / metresPerDegree, 1e-4,
    'the ghost waits at the finish')
  T.check(c.trial.result.delta > 0, 'slower than the best')
  local keptTime = c.ghosts.tracks.c9.time
  T.check(keptTime < c.trial.result.time, 'a slower run doesn\'t replace your best path')

  -- The week's fastest: asked for from the server, raced once it's here.
  -- Online, your best this week is your time on the board, not this game's.
  local function rowOf(id) for _, r in ipairs(c:view().trials.tracks) do if r.id == id then return r end end end
  session.trialsRaw.boards = { c9 = { { name = 'You', time = 55.5, you = true } } }
  c:trialsReceived()
  T.eq(rowOf('c9').best, 55.5, 'your best this week is your time on the board')
  session.trialsRaw.boards = { c9 = { { name = 'Ann', time = 40 } } }
  c:trialsReceived()
  T.eq(rowOf('c9').best, nil, 'and none when the server has no time from you')
  T.eq(c:trialGhost('week'), true, 'Week\'s best')
  T.eq(c.ghosts.choice, 'week', 'picked'); T.eq(c:view().trials.run.ghost.week, true, 'the board has one')
  sent = {}
  c:trialAgain()
  for _ = 1, 6 do c:tick(0.6) end
  c:trialUpdate(1 / 60, 1 / 60)
  local ask
  for _, m in ipairs(sent) do if m[1] == 'wwtcTrialGhostGet' then ask = m[2] end end
  T.eq(ask and ask.track, 'c9', 'the game asks the server for it')
  T.eq(c:view().trials.run.ghost.racing, nil, 'nothing to race until it comes')
  local annPath = trialGhost.recorder(start)
  for f = 0, 40 * 4 do annPath:add(f / 4, start.lat + (f / 4) * (trials.BY_ID.c9.length / 40) / metresPerDegree, start.lon) end
  local annSent = annPath:finish(40)
  c:multiplayerEvent('wwtcTrialGhost', { track = 'c9', week = 2970, name = 'Ann', time = 40, path = annSent })
  c:trialUpdate(1 / 60, 1 / 60)
  T.eq(c:view().trials.run.ghost.racing, 'week', 'the week\'s fastest is raced'); T.eq(c:view().trials.run.ghost.name, 'Ann', 'Ann\'s')
  c:multiplayerEvent('wwtcTrialGhost', { track = 'c9', week = 2970, name = 'Bob', time = 39, path = annSent })
  T.eq(c.weekGhosts.c9.name, 'Ann', 'a path whose time doesn\'t match is ignored')
  T.eq(c:trialGhost('off'), true, 'Off')
  c:trialUpdate(1 / 60, 1 / 60)
  T.eq(c:view().trials.run.ghost.racing, nil, 'no ghost')
  T.eq(c:trialGhost('mine'), true, 'back to your best')

  -- Again, with a reset on the way: it finishes but says it won't count.
  T.eq(c:trialAgain(), true, 'Again')
  for _ = 1, 6 do c:tick(0.6) end
  c:trialUpdate(1 / 60, 1 / 60)
  T.eq(c:trialStart(), true, 'Start again')
  for _ = 1, 400 do if c.trial.run.state ~= 'staged' then break end; c:trialUpdate(1 / 60, 1 / 60) end
  c.trial.ownResetUntil = nil
  c:trialVehicleReset(7)
  T.eq(c.trial.run.resets, 0, 'another car\'s reset (another player\'s, or traffic) isn\'t yours')
  c:trialVehicleReset(2)
  T.eq(c.trial.run.resets, 1, 'a reset is counted')
  T.eq(c:view().trials.run.resets, 1, 'and shown')
  local bestBefore = trialRuns.weekly(c.profile, c:trialWeek().index).best.c9
  for f = 1, 60 * 60 do
    -- Faster than any run so far.
    world.state.car.lat = start.lat + (f / 60) * 36 / metresPerDegree
    c:trialUpdate(1 / 60, 1 / 60)
    if c.trial.run.state ~= 'running' then break end
  end
  T.eq(c.trial.result.note, 'A run with a reset does not count for the board.', 'finished, but not for the board')
  T.check(c.trial.result.time < bestBefore, 'faster than your best')
  T.check(not c.trial.result.best, 'but not your best this week: a reset sets no time')
  T.eq(trialRuns.weekly(c.profile, c:trialWeek().index).best.c9, bestBefore, 'so the best kept is the clean one')

  -- Stop run: back to the start, with pit prep open there. Restart: straight to the line. The Start and Restart keys.
  c:trialAgain()
  for _ = 1, 6 do c:tick(0.6) end
  c:trialUpdate(1 / 60, 1 / 60)
  T.eq(c:trialStartKey(), true, 'the Start key starts at the line')
  for _ = 1, 400 do if c.trial.run.state ~= 'staged' then break end; c:trialUpdate(1 / 60, 1 / 60) end
  world.state.car.lat = start.lat + 500 / metresPerDegree
  T.eq(c:trialAbort(), true, 'Stop run')
  T.eq(c.trial.stage, 'going', 'goes back to the start')
  for _ = 1, 6 do c:tick(0.6) end
  T.eq(c.trial.stage, 'ready', 'and is there')
  T.eq(c:view().trials.run.pickTyres, true, 'with pit prep open')
  T.eq(c:trialAbort(), false, 'nothing to stop at the start')
  c:trialUpdate(1 / 60, 1 / 60)
  T.eq(c:trialStartKey(), true, 'the Start key closes pit prep and starts')
  for _ = 1, 400 do if c.trial.run.state ~= 'staged' then break end; c:trialUpdate(1 / 60, 1 / 60) end
  T.eq(c:trialRestartKey(), true, 'the Restart key during a run')
  T.eq(c.trial.stage, 'going', 'back to the start')
  T.eq(c:trialRestartKey(), false, 'not while on the way')
  for _ = 1, 6 do c:tick(0.6) end
  c:trialUpdate(1 / 60, 1 / 60)
  T.eq(c:view().trials.run.pickTyres, nil, 'straight to the line, no pit prep')

  -- A teleport during a run ends it.
  c:trialAgain()
  for _ = 1, 6 do c:tick(0.6) end
  c:trialUpdate(1 / 60, 1 / 60)
  c:trialStart()
  for _ = 1, 400 do if c.trial.run.state ~= 'staged' then break end; c:trialUpdate(1 / 60, 1 / 60) end
  c:trialTeleported()
  T.eq(c.trial.run.state, 'cancelled', 'a teleport cancels the run')
  T.eq(c.trial.feedback, 'Run cancelled: you teleported.', 'and says why')
  trials.PAUSED = was
end

T.done('time trials')
