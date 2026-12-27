local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
-- This suite exercises the original unguarded recovery action.
require('earthFreight/policyConfig').enabled=false
local F = require('fixtures')
local TR = require('earthFreight/trailers')
local jobs = require('earthFreight/jobs')
local places = require('earthFreight/places')
local location = require('earthFreight/location')

-- A truck and trailer that fall through BeamNG.Earth's ground as it streams in (reported by a player
-- on long runs): the trailer drops out of the world. That is not the player's doing, so the job is
-- kept and the trailer comes back behind the truck with its load. Recover rig puts the truck back on
-- the last road it was on, for free, and brings the trailer back behind it.
local function placeNamed(name)
  for _, p in ipairs(places.list) do if p.name == name then return p end end
end
local stClair = placeNamed('St Clair')

-- A truck with a hitched box trailer, on a job with part of the load in the trailer.
local function rig()
  local hitched = F.garage(); hitched.fitted.hitch = 'pickup_tow_hitch'
  local c, io, a, g, w = F.controller({ garage = hitched })
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = 100000
  T.check(c:buyTrailer(1), 'bought a trailer')
  c.trailer.maxKg = 5000; c:readTrailerSpace()
  local id = c.trailerOut.id
  c:couplerChanged(1, id, true)
  F.advance(c, TR.SETTLE_SECONDS + 0.2)
  T.check(c:takeJob(F.offer(c, stClair, 'parts')), 'job taken'); T.check(c.load.trailerUnits > 0, 'part of it in the trailer')
  return c, io, a, g, w, id
end

-- The trailer falls out of the world mid-route: the job is kept and nothing is charged.
do
  local c, _, a, g, w, id = rig()
  F.advance(c, TR.SETTLE_SECONDS + 0.2)
  g.trailers[id].damage = 2000; F.advance(c, 1.2)
  local owed = c:trailerDamage(); T.check(owed > 0, 'a crash before the fall is billed')
  local balance, units, trailerUnits = c:view().balance, c.load.units, c.load.trailerUnits
  local weighed = #w.trailerWeights
  -- Still moving: it does not come back yet.
  g.trailers[id] = nil
  a.pose = location.destination(a.pose, 0, 30); c:tick(0.6)
  T.check(c.load ~= nil, 'the job is kept'); T.eq(c.load.units, units, 'with all its load')
  T.eq(c.load.trailerUnits, trailerUnits, 'the trailer share is held for it')
  T.eq(c:view().balance, balance, 'no abandon fee')
  T.eq(c.trailerOut, nil, 'not out'); T.check(not c.trailer.stored, 'not sent to the depot')
  T.check(c.trailerReturning, 'coming back')
  T.check(c:view().trailer.owned.returning, 'the Garage tab says it is coming back')
  T.check(c.flash and c.flash.title == 'TRAILER LOST', 'the player is told')
  T.check(c.flash.text:find('job is kept', 1, true), 'that the job is kept')
  T.eq(c:trailerDamage(), owed, 'the damage it had stays owed')
  -- Delivering waits for it.
  T.check(c:trailerDeliveryProblem() ~= nil, 'cannot deliver without the trailer')
  -- Stopped on the road: it comes back behind the truck with its load.
  F.advance(c, 3)
  T.check(c.trailerOut ~= nil, 'back out behind the truck'); T.check(not c.trailerReturning, 'no longer waiting')
  local back = c.trailerOut.id
  T.check(back ~= id and g.trailers[back] ~= nil, 'a new trailer in the world')
  T.eq(g.trailers[back].config, 'vehicles/boxutility/earth_freight_trailer_boxes.pc', 'the same trailer')
  T.check(#w.trailerWeights > weighed, 'its load put back on')
  T.eq(w.trailerWeights[#w.trailerWeights].id, back, 'on the new one')
  T.eq(c:trailerDamage(), owed, 'still owing its damage')
  T.eq(c:view().balance, balance, 'nothing charged for bringing it back')
  c:couplerChanged(1, back, true)
  T.eq(c:trailerDeliveryProblem(), nil, 'hitched again, it can be delivered')
end

-- An empty trailer that falls out of the world still goes to the depot for free, as before.
do
  local hitched = F.garage(); hitched.fitted.hitch = 'pickup_tow_hitch'
  local c, _, _, g = F.controller({ garage = hitched })
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = 100000
  T.check(c:buyTrailer(1), 'bought'); local id = c.trailerOut.id
  local balance = c:view().balance
  g.trailers[id] = nil; F.advance(c, 1.2)
  T.check(c.trailer.stored, 'stored'); T.eq(c.trailer.at, 'depot', 'at the depot'); T.eq(c:view().balance, balance, 'for nothing')
  T.check(not c.trailerReturning, 'not coming back by itself')
end

-- If it cannot come back out, it waits at the depot and bringing it out is free; the job is kept.
do
  local c, _, _, g, _, id = rig()
  g.trailers[id] = nil; g.trailerFails = true
  F.advance(c, 4)
  T.check(c.load ~= nil, 'the job is kept'); T.check(c.trailer.stored, 'stored'); T.eq(c.trailer.at, 'depot', 'at the depot')
  T.eq(c:view().trailer.bringOutFee, 0, 'bringing it out is free')
  g.trailerFails = false
  local balance = c:view().balance
  T.check(c:bringOutTrailer(), 'brought out'); T.eq(c:view().balance, balance, 'for nothing')
end

-- Recover rig: the truck goes back to the road, free; the trailer comes off and back behind it.
do
  local c, _, a, g, _, id = rig()
  local balance, roadTrips = c:view().balance, g.roadTrips
  T.check(c:view().recover ~= nil, 'shown on the Route tab'); T.eq(c:view().recover.problem, nil, 'and allowed')
  T.check(c:recoverRig(), 'recovered'); T.eq(g.roadTrips, roadTrips + 1, 'the game put the truck on the last road')
  T.eq(g.trailers[id], nil, 'the trailer came off'); T.check(c.trailerReturning, 'and is coming back')
  T.check(c.recoverFeedback:find('back on the road', 1, true), 'the player is told')
  -- The move back to the road is not a teleport: the job is kept.
  a.pose = location.destination(a.pose, 180, 3000); c:tick(0.6)
  T.check(c.load ~= nil, 'the job is kept after the jump'); T.eq(c.stranded, nil, 'not stranded')
  T.check(c:view().recover.problem:find('Wait', 1, true), 'not again straight away')
  T.check(not c:recoverRig(), 'refused')
  F.advance(c, 3)
  T.check(c.trailerOut ~= nil, 'the trailer is back behind the truck')
  T.eq(c:view().balance, balance, 'all for free')
  F.advance(c, TR.RECOVER_COOLDOWN_SECONDS)
  T.eq(c:view().recover.problem, nil, 'allowed again later')
  -- With no road to go to, nothing changes.
  g.noRoad = true
  local out = c.trailerOut.id
  T.check(not c:recoverRig(), 'no road'); T.check(c.recoverFeedback:find('Could not', 1, true), 'told why')
  T.check(g.trailers[out] ~= nil, 'the trailer stays where it is')
end

-- Recover rig with no trailer, and on foot.
do
  local c, _, _, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  T.check(c:recoverRig(), 'recovered without a trailer'); T.eq(g.roadTrips, 1, 'once')
  T.check(not c.trailerReturning, 'no trailer to bring back')
end

T.done('Trucks and trailers that fall through the ground')
