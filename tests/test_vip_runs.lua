local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
local F = require('fixtures')
local vip = require('earthFreight/vip')
local location = require('earthFreight/location')

-- The player in their pickup in Penrith, settled in, with a single-player board of two known jobs: Sydney Motorsport
-- Park from Western Sydney International, and Monaco from Nice.
local ROUTE = vip.BY_ID.sydney_motorsport_park_wsi
local function game()
  local c, io, a, g = F.controller({ aircraft = F.aircraft() })
  local tick = c.tick
  c.tick = function(self, dt)
    a.vehicle = { id = g.vehicleId, model = g.model }
    return tick(self, dt)
  end
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = 5000
  c.vipLocal = { seq = 2, jobs = {
    { id = 1, route = ROUTE.id, dir = vip.TO_TRACK, kind = 'driver', who = 0, state = 'open' },
    { id = 2, route = 'circuit_de_monaco_nce', dir = vip.TO_AIRPORT, kind = 'boss', who = 1, state = 'open' },
  } }
  return c, a, g, io
end

-- The board on the Town tab, Teleport to pickup, Pick up passenger, the run and the pay.
do
  local c, a = game()
  local v = c:view().vip
  T.check(v ~= nil and #v.jobs == 2, 'two VIP Race Transit jobs on the board')
  T.eq(v.kmh, 105, 'at 105 km/h in single player'); T.eq(v.startSeconds, 90, 'with 90 seconds to get going')
  local job = v.jobs[1]
  T.check(job.line:find('Sydney Motorsport Park', 1, true) ~= nil, 'the job says where')
  T.eq(job.pay, vip.pay(ROUTE.km), 'and what it pays')
  T.check(job.teleportAllowed and not job.pickUpAllowed, 'away from the pickup: teleport, not pick up')
  T.check(not c:vipPickUp(1), 'no pick up from Penrith'); T.check(c:view().vip.feedback:find('150 m', 1, true) ~= nil, 'drive there first')
  -- Teleport to pickup: free, a little off the pickup spot.
  T.check(c:vipTeleport(1), 'teleporting to the pickup')
  local spot = a.teleports[#a.teleports]
  local off = location.distance(spot, ROUTE.air)
  T.check(off >= vip.LAND_MIN_METRES - 1 and off <= vip.LAND_MAX_METRES + 1, 'landing a little off the pickup')
  a.pose = { latitude = spot.latitude, longitude = spot.longitude }
  F.advance(c, 5)
  T.eq(c.profile.progression.balance, 5000, 'the teleport was free')
  T.eq(c.booking, nil, 'and landed'); T.eq(c.stranded, nil, 'not stranded')
  job = c:view().vip.jobs[1]
  T.check(job.atPickup and job.pickUpAllowed, 'Pick up passenger is on: ' .. tostring(job.pickUpProblem))
  T.eq(c:view().vip.waiting and c:view().vip.waiting.id, 1, 'the top of the HUD shows the VIP waiting, on any tab')
  T.eq(c.vipRun, nil, 'after a teleport the VIP waits for Pick up passenger')
  T.check(c:vipPickUp(1), 'picked up')
  T.eq(a.gps[#a.gps].name, 'VIP drop-off: ' .. ROUTE.track, 'the GPS goes to the drop-off')
  T.check(c:view().vip.run.gps and c:view().vip.run.to == ROUTE.track, 'the timing panel names the drop-off')
  T.eq(c:view().flash.title, 'VIP ON BOARD: GO!', 'told to go')
  T.check(c:view().vip.run ~= nil, 'the live timing shows'); T.eq(c:view().vip.jobs, nil, 'and the board does not')
  T.check(c:tradeProblem(c:here()) == 'Drop your VIP off first.' or c:tradeProblem({}) == 'Drop your VIP off first.', 'no jobs meanwhile')
  T.check(c:shippingProblem() ~= nil, 'no relocation')
  F.advance(c, 30)
  T.eq(c:view().vip.run.elapsed, '0:30', 'the clock runs')
  -- Standing still at the pickup, 30 s in: still about on the pace, as the 90 seconds to get going aren't used up.
  local r = c:view().vip.run
  T.check(r.gap ~= nil, 'a gap shows: ' .. tostring(r.gap))
  local gapAt = function(run) local m, s = run.gap:match('(%d+):(%d+)'); return tonumber(m) * 60 + tonumber(s) end
  T.check(gapAt(r) <= 15, 'about on the pace after 30 s standing: ' .. r.gap)
  T.check(not r.bonusPace, 'not on for the bonus after standing still')
  F.advance(c, 120)
  r = c:view().vip.run
  T.check(not r.ahead and gapAt(r) >= 50, 'behind after two more minutes standing: ' .. r.gap)
  -- Drive there (F.drive moves at 50 m/s, well inside the time) and stop: early, so the 20% bonus.
  F.drive(c, a, ROUTE.circuit)
  F.advance(c, 3)
  T.eq(c.vipRun, nil, 'dropped off')
  local pay = select(2, vip.grade(1, vip.targetSeconds(ROUTE.km), ROUTE.km))
  T.eq(c.profile.progression.balance, 5000 + pay, 'paid with the bonus')
  T.eq(c:view().flash.title, 'VIP DELIVERED: +' .. require('earthFreight/pricing').dollars(pay), 'told so')
  local done = c:view().vip.jobs[1]
  T.check(done.done and done.left > 170, 'the job is done, replaced in 3 minutes')
  F.advance(c, vip.REPLACE_SECONDS + 1)
  T.check(not c:view().vip.jobs[1].done and c:view().vip.jobs[1].id == 3, 'a new job took its place')
end

-- GPS to the pickup, drive there and stop: the VIP gets in by themselves and the GPS goes on to the drop-off.
do
  local c, a = game()
  T.check(c:vipGps(1), 'the GPS is set to the pickup')
  T.eq(a.gps[#a.gps].name, 'VIP pickup: ' .. ROUTE.airport, 'to the airport')
  T.check(c:view().vip.feedback:find(ROUTE.track, 1, true) ~= nil, 'and says where the VIP goes next')
  F.drive(c, a, ROUTE.air)
  F.advance(c, 3)
  T.check(c.vipRun ~= nil and c.vipRun.job.id == 1, 'picked up on stopping at the pickup')
  T.eq(c:view().flash.title, 'VIP ON BOARD: GO!', 'told to go')
  T.eq(a.gps[#a.gps].name, 'VIP drop-off: ' .. ROUTE.track, 'the GPS goes on to the drop-off')
  -- Lost the route: the timing panel's GPS sets it again.
  a.gps = {}
  T.check(c:vipGpsDropOff(), 'GPS to the drop-off again')
  T.eq(a.gps[1].name, 'VIP drop-off: ' .. ROUTE.track, 'to the track')
end

-- GPS on a pickup, then Teleport to pickup: the VIP waits for Pick up passenger, and that waits for the world to load.
do
  local c, a = game()
  local loaded = false
  c.trialWorld = { ready = function() return loaded end }
  T.check(c:vipGps(1), 'the GPS is set to the pickup')
  T.check(c:vipTeleport(1), 'then teleporting there')
  T.check(c:view().vip.feedback:find('Pick up passenger', 1, true) ~= nil, 'told the clock waits for Pick up passenger')
  local spot = a.teleports[#a.teleports]
  a.pose = { latitude = spot.latitude, longitude = spot.longitude }
  F.advance(c, 5)
  T.eq(c.vipRun, nil, 'landing with the GPS on that pickup does not start the run')
  local w = c:view().vip.waiting
  T.check(w ~= nil and not w.pickUpAllowed and w.pickUpProblem:find('loading', 1, true) ~= nil, 'Pick up waits for the world: ' .. tostring(w and w.pickUpProblem))
  T.check(not c:vipPickUp(1), 'no pick up while it loads')
  loaded = true
  F.advance(c, 60)
  T.eq(c.vipRun, nil, 'still waiting a minute later')
  T.check(c:view().vip.waiting.pickUpAllowed, 'Pick up passenger is on once the world has loaded')
  T.check(c:vipPickUp(1), 'picked up when the player is ready')
  T.eq(c.vipRun.elapsed, 0, 'the clock starts at the pick up')
end

-- Setting the GPS somewhere else cancels the choice: stopping at the airport then doesn't pick the VIP up.
do
  local c, a = game()
  T.check(c:vipGps(1), 'the GPS is set to the pickup')
  c.vipGpsId = nil -- as any other GPS button does
  F.drive(c, a, ROUTE.air)
  F.advance(c, 3)
  if c.stranded then c:unstrand() end
  T.eq(c.vipRun, nil, 'no VIP on board without a choice')
  local w = c:view().vip.waiting
  T.check(w ~= nil and w.id == 1 and w.to == ROUTE.track, 'but the top of the HUD offers Pick up passenger, naming the drop-off')
  T.check(w.label:find(w.name, 1, true) ~= nil and w.from == ROUTE.airport, 'and who is waiting where, for the Jobs page')
end

-- Too late: more than 10% over ends the run with no pay.
do
  local c, a = game()
  a.pose = F.copy(ROUTE.air); F.advance(c, 2)
  -- Stood near the pickup without a teleport: a far jump strands, so start from the pickup as a fresh game would.
  if c.stranded then c:unstrand() end
  T.check(c:vipPickUp(1), 'picked up: ' .. tostring(c:view().vip and c:view().vip.feedback))
  F.advance(c, vip.targetSeconds(ROUTE.km) * vip.LATE_SHARE + 2)
  T.eq(c.vipRun, nil, 'the run is over')
  T.eq(c.profile.progression.balance, 5000, 'nothing paid')
  T.eq(c:view().flash.title, 'VIP RACE TRANSIT OVER', 'told so')
end

-- Cancel VIP run: asked twice, no pay, and the board moves on to the next job straight away.
do
  local c, a = game()
  a.pose = F.copy(ROUTE.air); F.advance(c, 2)
  if c.stranded then c:unstrand() end
  T.check(c:vipPickUp(1), 'picked up')
  F.advance(c, 20)
  T.check(c:view().vip.run.cancelAllowed, 'Cancel VIP run shows on the timing panel')
  T.check(not c:vipCancel(), 'the first press only asks'); T.check(c.vipRun ~= nil, 'the run goes on')
  T.check(c:view().vip.run.cancelArmed, 'Confirm cancel shows')
  T.check(c:vipCancel(), 'the second press cancels')
  T.eq(c.vipRun, nil, 'the run is over'); T.eq(c.profile.progression.balance, 5000, 'nothing paid')
  T.eq(c:view().flash.title, 'VIP RUN CANCELLED', 'told so')
  F.advance(c, 1)
  local jobs = c:view().vip.jobs
  T.check(jobs[1].id == 3 and not jobs[1].done, 'the next VIP job took its place at once')
  T.eq(jobs[2].id, 2, 'the other job stays')
  -- A new run asks again before cancelling.
  T.check(not c:vipCancel(), 'nothing to cancel now')
end

-- A teleport ends a run.
do
  local c, a = game()
  a.pose = F.copy(ROUTE.air); F.advance(c, 2)
  if c.stranded then c:unstrand() end
  T.check(c:vipPickUp(1), 'picked up')
  a.pose = location.destination(ROUTE.air, 0, 50000); F.advance(c, 1)
  T.eq(c.vipRun, nil, 'a teleport ended it'); T.check(c:view().vip.feedback:find('teleported', 1, true) ~= nil, 'and says so')
end

-- Online: the server's board and pace, the start and finish go to the server, and the money comes as a reward.
do
  local c, a = game()
  local sent, body = {}, nil
  local MPC = require('earthFreight/multiplayer')
  local session = MPC.new({ io = F.io(), send = function(event) sent[#sent + 1] = { event, body } end,
    encode = function(b) body = b; return 'json' end, decode = function(b) return b end })
  session.state = 'server'
  c.mp = session
  local function last(event)
    for i = #sent, 1, -1 do if sent[i][1] == event then return sent[i][2] end end
  end
  c.mp.vipRaw = { kmh = 90, jobs = { { id = 41, route = ROUTE.id, dir = vip.TO_TRACK, kind = 'mechanic', who = 7, state = 'open' } } }
  c:vipReceived()
  local v = c:view().vip
  T.eq(v.kmh, 90, "the server's pace"); T.eq(#v.jobs, 1, "the server's board")
  T.eq(v.jobs[1].target, vip.clock(vip.targetSeconds(ROUTE.km, 90, 0)), 'timed at its pace, with no start allowance from a server that sends none')
  a.pose = F.copy(ROUTE.air); F.advance(c, 2)
  if c.stranded then c:unstrand() end
  T.check(c:vipPickUp(41), 'picked up'); T.eq(last('wwtcVipGo').job, 41, 'the server heard which job')
  F.drive(c, a, ROUTE.circuit); F.advance(c, 3)
  local done = last('wwtcVipDone')
  T.check(done ~= nil and done.job == 41 and done.time > 0, 'the drop-off and its time went to the server')
  T.eq(c.profile.progression.balance, 5000, 'not paid by the game')
  c:vipAnswered({ job = 41, ok = true, grade = 'early', pay = 12345, time = done.time })
  T.eq(c.vipRun, nil, 'done'); T.check(c:view().flash.title:find('12,345', 1, true) ~= nil, 'the pay the server worked out')
  -- Cancel online: the server hears it and moves its board on.
  c.mp.vipRaw = { kmh = 105, start = 90, jobs = { { id = 42, route = ROUTE.id, dir = vip.TO_AIRPORT, kind = 'boss', who = 3, state = 'open' } } }
  c:vipReceived()
  T.eq(c:view().vip.jobs[1].target, vip.clock(vip.targetSeconds(ROUTE.km, 105, 90)), 'timed with the server\'s start allowance')
  a.pose = F.copy(ROUTE.circuit); F.advance(c, 2)
  if c.stranded then c:unstrand() end
  T.check(c:vipPickUp(42), 'picked up again')
  c:vipCancel()
  T.check(c:vipCancel(), 'cancelled'); T.eq(last('wwtcVipCancel').job, 42, 'the server heard which job')
  T.eq(c.vipRun, nil, 'the run is over')
end

T.done('VIP Race Transit runs')
