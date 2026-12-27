-- Crash cover (crashCover.lua): each crash on a job takes 10% of its pay at delivery, at most 30%; with no job on, a
-- crash costs 2% of the truck's worth now (owed when short). Repairs are free, a reset once stopped fixes the truck
-- for free, and a reset while moving counts as a crash. Dangerous contracts keep their own rules.
local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
-- Exercise the legacy crash and garage rules retained for sessions without automatic cover.
require('earthFreight/policyConfig').enabled=false
local F = require('fixtures')
local places = require('earthFreight/places')
local location = require('earthFreight/location')
local cover = require('earthFreight/crashCover')
local P = require('earthFreight/persistence')

local function placeNamed(name)
  for _, p in ipairs(places.list) do if p.name == name then return p end end
end
local stClair = placeNamed('St Clair')

-- The sums.
do
  T.eq(cover.jobCut(10000, 0), 0, 'no crash, nothing off')
  T.eq(cover.jobCut(10000, 1), 1000, 'one crash: 10%')
  T.eq(cover.jobCut(10000, 2), 2000, 'two: 20%')
  T.eq(cover.jobCut(10000, 3), 3000, 'three: 30%')
  T.eq(cover.jobCut(10000, 9), 3000, 'never more than 30%')
  T.eq(cover.jobCut(0, 3), 0, 'a job that pays nothing loses nothing')
  T.eq(cover.noJobFee(3500), 100, 'a rust bucket: at least $100')
  T.eq(cover.noJobFee(100000), 2000, 'a $100,000 rig: 2%')
  T.eq(cover.noJobFee(nil), 100, 'worth unknown: the least')
end

-- On a job: crashes are counted, the job is kept, repairs are free and the cut comes off at delivery.
do
  local c, io, a, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  T.check(c:takeJob(F.offer(c, stClair, 'food')), 'a job')
  local pay = c.load.pay
  T.check(c:view().crashCover ~= nil, 'the Garage tab explains the cover'); T.eq(c:view().crashCover.percent, 10, '10% a crash')
  g.damage = 500; c:tick(0.1)
  T.eq(c:view().crashes, nil, 'a scrape is no crash')
  -- Damage that creeps up as a heavy truck settles under its load is no crash, however far it creeps (Hobo, 24 Dec).
  for _ = 1, 20 do g.damage = g.damage + 300; c:tick(1) end
  T.eq(c:view().crashes, nil, 'slow creep is no crash'); T.eq(c.load.crashes, nil, 'nothing counted')
  -- A hit spread over a few frames still counts.
  local from = g.damage
  for i = 1, 5 do g.damage = from + i * 220; c:tick(0.1) end
  T.eq(c.load.crashes, 1, 'a hit over half a second is a crash'); c.load.crashes = nil
  -- Start again from a mended truck for the rest.
  g.damage = 0; for _ = 1, 3 do c:tick(1) end
  c.owedDamage, c.insured, c.flash = 0, nil, nil
  g.damage = 1600; c:tick(0.1)
  T.eq(c.load.crashes, 1, 'a crash'); T.eq(c:view().flash.title, 'CRASH', 'told so')
  T.check(c:view().flash.text:find('comes off this job', 1, true), 'that it comes off the pay')
  T.eq(c:view().crashes.cut, cover.jobCut(pay, 1), 'the job card shows the cut')
  T.eq(c:view().insurance, nil, 'no claim to make'); T.eq(c:view().repairOwed, nil, 'no repair owed')
  -- One big crash counts once.
  g.damage = 40000; c:tick(0.1); c:tick(0.1)
  T.eq(c.load.crashes, 2, 'a big crash is one crash')
  T.check(c.load ~= nil, 'the job is kept'); T.eq(c:view().insurance, nil, 'still no claim')
  -- Repairs cost nothing.
  local balance = c:view().balance
  T.check(c:requestRepairQuote(), 'quoted'); T.eq(c.quote.cost, 0, 'free')
  T.check(c:repairVehicle(), 'repaired'); T.eq(c:view().balance, balance, 'nothing charged')
  c:vehicleSpawned(); g.damage = 0; c:tick(0.1); c:tick(0.6); c:tick(0.6)
  T.eq(c.load.crashes, 2, 'the repair is no crash')
  -- Stopped, a reset of a damaged truck is free: its crash was already counted, and nothing is owed.
  g.damage = 3000; c:tick(0.1); c:tick(0.6); c:tick(0.6)
  T.eq(c.load.crashes, 3, 'a third crash')
  T.check(c.odometer:stopped(), 'stopped')
  c:crashCoverReset(1); c:vehicleReset(1); g.damage = 0
  for _ = 1, 10 do c:tick(0.6) end
  T.eq(c.load.crashes, 3, 'the reset once stopped is free'); T.eq(c.owedDamage, 0, 'and owes nothing')
  T.check(not (c:view().flash and c:view().flash.title == 'REPAIR STILL OWED'), 'no repair warning')
  -- Other damage is not insured: a normal repair, paid. Small knocks that are no crash...
  for _ = 1, 4 do g.damage = g.damage + 300; c:tick(1) end
  local balance2 = c:view().balance
  T.check(c:requestRepairQuote(), 'quoted'); local price = c.quote.cost
  T.eq(price, c:repairPrice(1200, c:carValueOf(1)), 'the knocks are priced as a normal repair')
  -- ...are charged by a reset once stopped.
  for _ = 1, 3 do c:tick(0.6) end
  c:crashCoverReset(1); c:vehicleReset(1); g.damage = 0
  for _ = 1, 10 do c:tick(0.6) end
  T.eq(c:view().balance, balance2 - price, 'the reset charged the repair'); T.eq(c.load.crashes, 3, 'and is no crash')
  T.check(c:view().flash.title:find('REPAIRED', 1, true), 'told so')
  -- A tow's reset leaves them owed on the Garage tab instead.
  for _ = 1, 4 do g.damage = g.damage + 300; c:tick(1) end
  c.towedAt = c.clock; c:crashCoverReset(1); c:vehicleReset(1); g.damage = 0
  for _ = 1, 10 do c:tick(0.6) end
  T.check(c:view().repairOwed ~= nil, 'owed after a tow'); c.towedAt = nil
  balance2 = c:view().balance
  T.check(c:requestRepairQuote(), 'quoted'); local owedPrice = c.quote.cost; T.check(owedPrice > 0, 'at a price')
  T.check(c:repairVehicle(), 'paid'); T.eq(c:view().balance, balance2 - owedPrice, 'charged'); T.eq(c:view().repairOwed, nil, 'nothing owed now')
  c:vehicleSpawned(); for _ = 1, 3 do c:tick(0.6) end
  -- A fourth crash takes nothing more.
  g.damage = 2000; c:tick(0.1)
  T.eq(c.load.crashes, 4, 'counted'); T.check(c:view().flash.text:find('already lost the most', 1, true), 'but the cut is capped')
  -- Saved and reloaded, the crashes are still there.
  T.check(c:manualSave(), 'saved')
  local sa, sb = io.files[P.DIRECTORY .. 'save-a.json'], io.files[P.DIRECTORY .. 'save-b.json']
  local newest = (not sa or (sb and sb.generation > sa.generation)) and sb or sa
  T.eq(newest.load.crashes, 4, 'the save keeps them')
  -- Delivered: 30% off, and the message says so.
  local before = c:view().balance
  F.drive(c, a, stClair); T.check(c:deliver(), 'delivered')
  local net = pay - cover.jobCut(pay, 4)
  T.eq(c:view().balance, before + net, 'paid less 30%')
  T.check(c:view().flash.title:find(tostring(net):sub(1, 1), 1, true) ~= nil, 'the headline shows what was paid')
  T.check(c:view().flash.text:find('Insurance took', 1, true), 'the message says why')
end

-- A reset while moving is a crash; with no job on, a crash is paid now, and owed when short.
do
  local c, _, a, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  local worth = c:carWorth()
  local fee = cover.noJobFee(worth)
  -- Moving.
  for _ = 1, 5 do a.pose = location.destination(a.pose, 0, 20); c:tick(1) end
  T.check(not c.odometer:stopped(), 'moving')
  local balance = c:view().balance
  c:crashCoverReset(1); c:vehicleReset(1)
  T.eq(c:view().balance, balance - fee, 'the reset while moving cost the no-job fee')
  T.eq(c:view().flash.title, 'RESET WHILE MOVING', 'told why')
  -- Stopped: free.
  for _ = 1, 10 do c:tick(0.6) end
  T.check(c.odometer:stopped(), 'stopped')
  balance = c:view().balance
  c:crashCoverReset(1); c:vehicleReset(1)
  T.eq(c:view().balance, balance, 'a reset once stopped is free')
  -- A reset caused by the mod's own move (a tow, Recover rig) is not the player's.
  for _ = 1, 10 do c:tick(0.6) end
  for _ = 1, 5 do a.pose = location.destination(a.pose, 0, 20); c:tick(1) end
  c.towedAt = c.clock; balance = c:view().balance
  c:crashCoverReset(1); c:vehicleReset(1)
  T.eq(c:view().balance, balance, 'a tow is not a crash'); c.towedAt = nil
  -- A crash with no job, short of the fee: owed as insurance debt.
  for _ = 1, 10 do c:tick(0.6) end
  c.profile.progression.balance = 30
  g.damage = 5000; c:tick(0.1)
  T.eq(c:view().balance, 0, 'took what there was'); T.eq(c:insuranceOwed(), fee - 30, 'the rest is owed')
  T.check(c:view().insuranceDebt ~= nil, 'shown as insurance debt')
end

-- Saved, the uninsured repair stays owed with the car; an older save's unpaid repairs are written off once.
do
  local c, io, _, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  for _ = 1, 3 do g.damage = g.damage + 200; c:tick(1) end
  T.check(c:manualSave(), 'saved')
  local sa, sb = io.files[P.DIRECTORY .. 'save-a.json'], io.files[P.DIRECTORY .. 'save-b.json']
  local newest = (not sa or (sb and sb.generation > sa.generation)) and sb or sa
  T.eq(newest.vehicle.damage, 600, 'the knocks are saved'); T.eq(newest.progression.damageRules, cover.DAMAGE_RULES, 'under these rules')
  local r = F.controller({ io = io }); r:tick(0.1); r:tick(0.6); r:tick(0.6)
  T.eq(r.owedDamage, 600, 'still owed after a reload')
  newest.progression.damageRules = nil
  local old = F.controller({ io = io }); old:tick(0.1); old:tick(0.6); old:tick(0.6)
  T.eq(old.owedDamage, 0, 'an older save owes nothing')
end

-- A dangerous contract keeps its own rules: no crash cut, and repairs priced as before.
do
  local c, _, _, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.load = { good = 'food', units = 1, slots = 1, kg = 1, pay = 5000, from = stClair.id, drivenKm = 0,
    drop = location.copy(stClair), contract = 'test' }
  T.check(not c:repairCovered(), 'not covered')
  g.damage = 5000; c:tick(0.1)
  T.eq(c.load.crashes, nil, 'no crash counted'); T.eq(c:view().crashCover, nil, 'no cover shown')
  T.check(c:carRepairPrice(5000, 20000) > 0, 'repairs cost money')
  -- A failed part with next to no damage showing (a clutch) can still be repaired, for the call-out fee.
  g.damage = 0; for _ = 1, 3 do c:tick(1) end
  c.owedDamage = 0
  T.check(c:requestRepairQuote(), 'quoted with no damage'); T.eq(c.quote.cost, 100, 'the call-out fee')
  T.check(c:repairVehicle(), 'repaired')
  c.load = nil
end

T.done('crash cover')
