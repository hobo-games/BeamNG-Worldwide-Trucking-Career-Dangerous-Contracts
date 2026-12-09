local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
require('fixtures')
local vip = require('earthFreight/vip')
local location = require('earthFreight/location')

-- The routes: every one has a unique id, both points, and its two ends within 50 km of each other.
do
  T.eq(#vip.ROUTES, 94, 'the 94 airport and racetrack pairs')
  local seen = {}
  for _, r in ipairs(vip.ROUTES) do
    T.check(not seen[r.id], 'route ids are unique: ' .. r.id)
    seen[r.id] = true
    T.check(location.valid(r.air) and location.valid(r.circuit), r.id .. ' has both points')
    local metres = location.distance(r.air, r.circuit)
    T.check(metres <= 51000, r.id .. ' is within about 50 km in a straight line')
    T.check(r.km * 1000 >= metres * 0.9, r.id .. ' road km is no shorter than the straight line')
    T.check(type(r.iata) == 'string' and #r.iata == 3, r.id .. ' has an airport code')
    T.eq(vip.BY_ID[r.id], r, 'looked up by id')
  end
end

-- The clock: from when the passenger gets in, 90 seconds to get going plus the road at 105 km/h.
do
  T.eq(vip.targetSeconds(0), 0, 'nothing to drive')
  T.eq(vip.targetSeconds(105), 3690, '105 km in an hour and a half minute')
  T.eq(vip.targetSeconds(32.1), 1191, 'Monaco from Nice: 19:51')
  T.eq(vip.targetSeconds(70, 70, 0), 3600, 'no start allowance: the road alone')
  T.eq(vip.clock(1651), '27:31', 'shown as minutes and seconds')
  T.eq(vip.clock(3826), '1:03:46', 'past the hour')
end

-- MadMerick's two runs on the server (6 Dec) that were far too easy at 70 km/h: now a real race.
do
  local indy, buriram = vip.BY_ID.indianapolis_ind, vip.BY_ID.buriram_international_circuit_bfv
  T.eq(vip.targetSeconds(indy.km, 70, 0), 1152, 'Indianapolis was 19:12 to beat')
  T.eq(vip.targetSeconds(buriram.km, 70, 0), 2160, 'Buriram was 36:00 to beat')
  T.eq(vip.clock(vip.targetSeconds(indy.km)), '14:18', 'Indianapolis is now 14:18')
  T.eq(vip.clock(vip.targetSeconds(buriram.km)), '25:30', 'Buriram is now 25:30')
  T.eq(select(1, vip.grade(823, vip.targetSeconds(indy.km), indy.km)), 'on_time', '13:43 at Indianapolis: on time, no bonus')
  T.eq(select(1, vip.grade(1276, vip.targetSeconds(buriram.km), buriram.km)), 'early', '21:16 at Buriram (118 km/h): still the bonus')
  T.eq(select(1, vip.grade(1400, vip.targetSeconds(buriram.km), buriram.km)), 'on_time', 'but 23:20 is not')
end

-- Pay: $3,400 a km, 20% more for 10% early, half pay up to 10% late, nothing after.
do
  local target = 1191
  local pay = vip.pay(32.1)
  T.eq(pay, 109100, 'Monaco from Nice pays $109,100')
  local g, p = vip.grade(target * 0.9, target, 32.1)
  T.eq(g, 'early', '10% early'); T.eq(p, math.floor(pay * 1.2 + 0.5), 'gets the 20% bonus')
  g, p = vip.grade(target * 0.95, target, 32.1)
  T.eq(g, 'on_time', 'inside the time'); T.eq(p, pay, 'pays the fee')
  g, p = vip.grade(target * 1.05, target, 32.1)
  T.eq(g, 'late', 'a little late'); T.eq(p, math.floor(pay / 2 + 0.5), 'pays half')
  g, p = vip.grade(target * 1.1 + 1, target, 32.1)
  T.eq(g, 'failed', 'over 10% late fails'); T.eq(p, 0, 'and pays nothing')
  T.eq(select(1, vip.grade(0 / 0, target, 32.1)), 'failed', 'a broken time fails')
  -- At 70 km/h about $4,000 a minute, what the best big-truck fuel runs earn.
  T.near(vip.PAY_PER_KM * 70 / 60, 4000, 100, 'about $4,000 a minute at 70 km/h')
end

-- The pace: 105 km/h to start, the server's between 90 and 150, and the pay stays the same.
do
  T.eq(vip.pace(nil), 105, 'no pace from the server: 105 km/h')
  T.eq(vip.pace(96), 96, "the server's pace"); T.eq(vip.pace(500), 150, 'at most 150'); T.eq(vip.pace(20), 90, 'at least 90')
  T.eq(vip.targetSeconds(32, 96), 1290, '32 km at 96 km/h is 20:00, and 1:30 to get going')
  local slow = vip.job({ id = 1, route = 'circuit_de_monaco_nce', dir = vip.TO_TRACK, kind = 'driver', who = 0 })
  local fast = vip.job({ id = 1, route = 'circuit_de_monaco_nce', dir = vip.TO_TRACK, kind = 'driver', who = 0 }, 130)
  T.check(fast.target < slow.target, 'a faster pace gives less time'); T.eq(fast.pay, slow.pay, 'for the same pay')
  T.eq(vip.clean({ kmh = 101, jobs = {} }).kmh, 101, 'the board brings the pace')
  -- An older server: 70 km/h and no start allowance, shown as the server grades it.
  local old = vip.clean({ kmh = 70, jobs = {} })
  T.eq(old.kmh, 70, "an older server's pace as it is"); T.eq(old.start, 0, 'and no start allowance')
  T.eq(vip.clean({ kmh = 105, start = 90, jobs = {} }).start, 90, "the server's start allowance")
  T.eq(vip.clean({ kmh = 0 / 0, jobs = {} }).kmh, 105, 'a broken pace: the game\'s')
end

-- Jobs: built from the board's entries, both ways round, with a made-up VIP.
do
  local j = vip.job({ id = 7, route = 'circuit_de_monaco_nce', dir = vip.TO_TRACK, kind = 'driver', who = 0 })
  T.check(j ~= nil, 'a job on a known route')
  T.eq(j.from.short, 'NCE', 'airport to track starts at the airport'); T.check(j.from.airport, 'marked as the airport')
  T.eq(j.to.name, 'Circuit de Monaco', 'and ends at the track')
  T.eq(j.pay, 109100, 'its pay'); T.eq(j.bonusPay, math.floor(109100 * 1.2 + 0.5), 'and with the bonus')
  T.check(j.line:find('first practice', 1, true) ~= nil, 'the line says why: first practice')
  local back = vip.job({ id = 8, route = 'circuit_de_monaco_nce', dir = vip.TO_AIRPORT, kind = 'family', who = 3 })
  T.eq(back.to.short, 'NCE', 'track to airport ends at the airport')
  T.check(back.line:find('flight', 1, true) ~= nil, 'the line says why: their flight')
  T.eq(vip.job({ id = 9, route = 'nowhere', dir = vip.TO_TRACK }), nil, 'an unknown route is no job')
  T.eq(vip.job({ id = 9, route = 'circuit_de_monaco_nce', dir = 'sideways' }), nil, 'nor an unknown way')
  -- Every kind and many numbers give a name and title.
  for _, kind in ipairs(vip.KINDS) do
    for who = 0, 300, 37 do
      local v = vip.vip(kind, who)
      T.check(type(v.name) == 'string' and v.name ~= '' and type(v.title) == 'string', kind .. ' ' .. who .. ' named')
    end
  end
  T.eq(vip.vip('alien', 1).kind, 'driver', 'an unknown kind is a driver')
  T.check(#vip.NAMES.driver >= 60 and #vip.NAMES.boss >= 25 and #vip.NAMES.mechanic >= 25 and #vip.NAMES.family >= 25,
    'a big pool of names')
end

-- The board: new jobs avoid routes already on it; the server's board is checked.
do
  local seq = { 1, 2, 1, 50 }
  local i = 0
  local function random(n)
    if not n then return 0.5 end
    i = i + 1
    return math.min(n, seq[(i - 1) % #seq + 1])
  end
  local a = vip.newJob(1, {}, random)
  T.eq(a.route, vip.ROUTES[1].id, 'the first free route')
  T.eq(a.state, 'open', 'open')
  local b = vip.newJob(2, { [vip.ROUTES[1].id] = true }, function(n) return n and 1 or 0.5 end)
  T.check(b.route ~= a.route, 'not a route already on the board')
  local clean = vip.clean({ jobs = { a, { id = 3, route = 'nowhere', dir = 'to_track' }, { id = 'x' },
    { id = 4, route = a.route, dir = 'to_airport', kind = 'boss', who = 5, state = 'done', left = 120 } } })
  T.eq(#clean.jobs, 2, 'only good jobs are kept')
  T.eq(clean.jobs[2].state, 'done', 'a done job'); T.eq(clean.jobs[2].left, 120, 'with its time to the next')
  T.eq(vip.clean('nope'), nil, 'not a board')
  local land = vip.landing({ latitude = 43.7, longitude = 7.2 }, function() return 0.5 end)
  local d = location.distance(land, { latitude = 43.7, longitude = 7.2 })
  T.check(d >= vip.LAND_MIN_METRES - 0.5 and d <= vip.LAND_MAX_METRES + 0.5, 'a landing a little off the pickup spot')
end

T.done('vip')
