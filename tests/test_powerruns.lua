local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
local F = require('fixtures')
local P = require('earthFreight/persistence')
local places = require('earthFreight/places')
local goods = require('earthFreight/goods')
local business = require('earthFreight/business')
local fuelruns = require('earthFreight/fuelruns')
local powerruns = require('earthFreight/powerruns')
local location = require('earthFreight/location')
local A = P.DIRECTORY .. 'save-a.json'

-- Coal is only for power runs: never posted on a town's board.
do
  T.check(goods.get('coal') ~= nil and goods.get('coal').kind == 'parcel', 'coal is carried in cargo boxes')
  for _, g in ipairs(goods.carried()) do T.check(g.id ~= 'coal', 'coal is not a town good') end
end

-- The square degree a point is in, the same for everyone.
do
  local key, middle = powerruns.cell({ latitude = -33.75, longitude = 150.69 })
  T.eq(key, 's34e150:coalmine', 'named after its south-west corner')
  T.near(middle.latitude, -33.5, 1e-9, 'its middle'); T.near(middle.longitude, 150.5, 1e-9, 'its middle')
  T.eq(powerruns.cell({ latitude = 51.2, longitude = -0.4 }), 'n51w1:coalmine', 'north and west')
  T.eq(powerruns.cell({ latitude = 51.2, longitude = -0.4 }, 'sawmill'), 'n51w1:sawmill', 'one key for each source')
end

-- Earth's plants: only working coal plants, with ids safe for the HUD.
local PLANTS = {
  { id = 'osm:w1', lat = -32.395, lon = 150.95, name = 'Bayswater Power Station', fuel = 'C', mw = 2640, closed = false },
  { id = 'osm:w2', lat = -33.062, lon = 151.52, name = 'Eraring Power Station', fuel = 'C', mw = 2880, closed = false },
  { id = 'osm:w3', lat = -33.62, lon = 150.55, name = 'Test Coal', fuel = 'C', mw = 300, closed = false },
  { id = 'osm:w4', lat = -33.358, lon = 150.03, name = 'Mount Piper Power Station', fuel = 'C', mw = 1400, closed = false },
  { id = 'osm:w5', lat = -33.40, lon = 150.12, name = 'Wallerawang Power Station', fuel = 'C', mw = 1000, closed = true },
  { id = 'osm:w6', lat = -33.20, lon = 150.80, name = 'A Gas Plant', fuel = 'G', mw = 600, closed = false },
}
do
  local list = powerruns.cleanPlants(PLANTS, { C = true })
  T.eq(#list, 4, 'the closed plant and the gas plant are left out')
  T.eq(#powerruns.cleanPlants(PLANTS, { G = true, O = true }), 1, 'only the gas plant for other fuels')
  T.eq(list[1].id, 'osm_w1', 'ids made safe'); T.eq(list[1].latitude, -32.395, 'its position')
  T.eq(#powerruns.cleanPlants(nil), 0, 'no list'); T.eq(#powerruns.cleanPlants({ { fuel = 'C' } }), 0, 'no position')
end

-- Pay: a power run pays as a fuel run of the same weight and distance.
do
  local penrith = places.get(F.PENRITH.id) or places.nearest(F.PENRITH, 1)[1].place
  local far = places.nearest(location.destination(penrith, 0, 100000), 1)[1].place
  local job = { good = 'coal', from = penrith.id, to = far.id, km = 100, powerRun = true }
  local q = powerruns.quote(job, 60)
  local f = fuelruns.quote({ good = 'coal', from = penrith.id, to = far.id, km = 100, fuelRun = true }, 60)
  T.check(q.pay > 0 and q.pay == f.pay, 'pays as a fuel run would')
  T.eq(powerruns.quote(job, 0).pay, 0, 'nothing for no load')
end

-- A business kind bigger than a shop: a plant may be well out of town, and is delivered at within its radius.
do
  local town = places.nearest(F.PENRITH, 1)[1].place
  local far = location.destination(town, 90, 30000)
  T.check(business.clean({ name = 'Plant', kind = 'power_plant', latitude = far.latitude, longitude = far.longitude }, town) ~= nil, 'a plant 30 km out')
  T.eq(business.clean({ name = 'Shop', kind = 'hardware', latitude = far.latitude, longitude = far.longitude }, town), nil, 'a shop is not')
  T.eq(business.radius({ kind = 'power_plant' }), 500, 'a plant: 500 m'); T.eq(business.radius({ kind = 'fuel' }), business.RADIUS, 'a shop: as before')
end

-- The controller: plant supplies from the town the truck is in to any plant, coal included: the plants from Earth, the
-- card, GPS, loading at the pickup point, save and delivery. Nothing is looked up on the web.
do
  local a = F.adapter()
  a.plantAsks, a.answers, a.routes = {}, {}, {}
  function a:canAskPlants() return true end
  function a:askPlants(point, rKm) self.plantAsks[#self.plantAsks + 1] = { point = point, rKm = rKm }; return #self.plantAsks end
  function a:takePlants(id) return self.answers[id] end
  function a:setRoute(stops) self.routes[#self.routes + 1] = stops; return true end
  local c, io, _, g = F.controller({ adapter = a })
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  local v = c:view()
  T.check(v.powerRuns ~= nil, 'the Power runs card shows')
  T.eq(#v.powerRuns.lookups, 0, 'nothing to look up on the web'); T.eq(v.powerRuns.searching, nil, 'never searching')
  local place = c:here()
  local pickup = c:pickupSpot(place)
  T.eq(#a.plantAsks, 1, 'Earth asked round the town'); T.eq(a.plantAsks[1].rKm, powerruns.PLANT_ASK_KM, 'as far as the longest run')
  T.check(v.powerRuns.sources[1].finding, 'finding the plants'); T.eq(#v.powerRuns.runs, 0, 'no runs until Earth answers')
  c:tick(0.1); T.eq(#a.plantAsks, 1, 'not asked again while waiting')
  a.answers[1] = { items = PLANTS }
  c:tick(0.1)
  v = c:view()
  T.eq(#v.powerRuns.runs, 2, 'a shorter and a longer run')
  local short, long = v.powerRuns.runs[1], v.powerRuns.runs[2]
  T.eq(short.plant, 'Mount Piper Power Station', 'the shorter one to the coal plant 30 to 100 km out')
  T.check(long.plant == 'Bayswater Power Station' or long.plant == 'Eraring Power Station', 'the longer one to a big plant: ' .. long.plant)
  T.eq(short.good, 'Plant supplies', 'plant supplies, coal plants too'); T.eq(short.fuel, 'Coal', 'says it is a coal plant')
  for _, r in ipairs(v.powerRuns.runs) do
    T.check(r.plant ~= 'Test Coal', 'never a plant too close'); T.check(r.plant ~= 'Wallerawang Power Station', 'never a closed one')
  end
  T.check(c:view().powerRuns.runs[1].id == short.id, 'the same runs for the same seed')
  -- GPS on a run: the pickup point, then the plant.
  T.check(c:gpsToPowerRun(short.id), 'GPS on a run')
  T.eq(a.routes[#a.routes][1].name, place.name, 'the pickup first'); T.eq(a.routes[#a.routes][2].name, short.plant, 'then the plant')
  -- Loaded at the pickup point.
  F.drive(c, a, pickup)
  v = c:view()
  T.eq(v.powerRuns.atSource, 'town', 'at the pickup point'); T.eq(v.powerRuns.problem, nil, 'nothing in the way')
  local run = v.powerRuns.runs[1]
  T.check(run.allowed and run.units > 0, 'plant supplies fit in the boot')
  T.check(not c:takePowerRun('power_nowhere'), 'only a run on offer')
  T.check(c:takePowerRun(run.id), 'loaded')
  T.check(c.load.powerRun and c.load.pay == run.pay and c.load.good == 'plant_supplies', 'its pay locked in')
  T.eq(c.load.business.name, run.plant, 'delivered at the plant'); T.eq(c.load.business.kind, 'power_plant', 'as a power plant')
  T.eq(c:view().powerRuns, nil, 'the card is hidden on a job'); T.check(c:view().load.powerRun, 'the job card knows')
  T.eq(c:view().load.lookup, nil, 'no business lookup for it')
  -- Saved mid-run, and back after a reload.
  T.check(c:manualSave(), 'saved'); T.check(io.files[A].load.powerRun, 'the save keeps the power run')
  local r = F.controller({ io = io, adapter = a, garage = g })
  r:tick(0.1); r:tick(0.6); r:tick(0.6)
  T.check(r.load and r.load.powerRun and r.load.business and r.load.business.name == run.plant, 'the run resumes, to its plant')
  -- Short of the plant is not there; within 500 m is.
  local plant = r.load.business
  F.drive(r, a, location.destination(plant, 0, 900))
  T.check(not r:deliver(), 'not 900 m out')
  F.drive(r, a, location.destination(plant, 0, 400))
  local before = r.profile.progression.balance
  local delivery = r:view().load.business
  T.check(delivery.inZone and delivery.delivery.allowed, 'HUD and acceptance use the same plant radius')
  T.check(r:deliver(), 'delivered 400 m from the plant'); T.eq(r.profile.progression.balance, before + run.pay, 'paid in full')
  T.check(r:view().flash.title:find('POWER RUN DELIVERED') ~= nil, 'the message says so')
end

-- A save from before, with coal on board from a mine, still delivers at its plant.
do
  local a = F.adapter()
  local c, io, _, g = F.controller({ adapter = a })
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  local place = c:here()
  local plant = { name = 'Bayswater Power Station', kind = 'power_plant', latitude = -32.395, longitude = 150.95 }
  local far = places.nearest(plant, 1)[1].place
  c.load = { good = 'coal', units = 10, slots = 10, kg = 400, pay = 5000, from = place.id, to = far.id, drivenKm = 0,
    powerRun = true, business = plant }
  T.check(c:manualSave(), 'saved'); T.eq(io.files[A].load.good, 'coal', 'with coal')
  local r = F.controller({ io = io, adapter = a, garage = g })
  r:tick(0.1); r:tick(0.6); r:tick(0.6)
  T.check(r.load and r.load.good == 'coal' and r.load.business.name == plant.name, 'the coal run resumes')
  F.drive(r, a, location.destination(plant, 0, 400))
  T.check(r:deliver(), 'and delivers')
end

-- An Earth without power plants: the town shows, with no runs and no questions.
do
  local c = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  local v = c:view()
  T.eq(#v.powerRuns.runs, 0, 'no runs'); T.eq(v.powerRuns.earth, nil, 'the card says Earth has no plants'); T.eq(v.powerRuns.sources[1].finding, nil, 'not finding')
end

-- Plant supplies: from the town the truck is in to every kind of plant, loaded at its pickup point.
do
  local a = F.adapter()
  a.plantAsks, a.answers = {}, {}
  function a:canAskPlants() return true end
  function a:askPlants(point, rKm) self.plantAsks[#self.plantAsks + 1] = { point = point }; return #self.plantAsks end
  function a:takePlants(id) return self.answers[id] end
  local c = F.controller({ adapter = a })
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  for _, w in ipairs(c:view().powerRuns.lookups) do T.check(w.good ~= 'town', 'nothing on the web to look up for the town') end
  local place = c:here()
  T.check(place ~= nil, 'in a town')
  local pickup = c:pickupSpot(place)
  T.eq(#a.plantAsks, 1, 'Earth asked round the town')
  T.near(a.plantAsks[1].point.latitude, pickup.latitude, 1e-9, 'round its pickup point')
  local gas = { id = 'osm:w9', lat = -34.20, lon = 150.90, name = 'Tallawarra', fuel = 'G', mw = 435, closed = false }
  local bio = { id = 'osm:w8', lat = -32.80, lon = 151.70, name = 'Bio Plant', fuel = 'B', mw = 50, closed = false }
  a.answers[1] = { items = { gas, bio } }
  c:tick(0.1)
  local v = c:view()
  local runs, townView = {}, nil
  for _, r in ipairs(v.powerRuns.runs) do if r.source == 'town' then runs[#runs + 1] = r end end
  for _, s in ipairs(v.powerRuns.sources) do if s.id == 'town' then townView = s end end
  T.eq(#runs, 2, 'a shorter and a longer run')
  T.eq(runs[1].plant, 'Tallawarra', 'to the gas plant'); T.eq(runs[1].good, 'Plant supplies', 'with plant supplies')
  T.eq(runs[1].fuel, 'Gas', 'says it is a gas plant'); T.eq(runs[1].from, place.name, 'from the town')
  T.eq(runs[2].plant, 'Bio Plant', 'and the biomass plant')
  T.eq(townView.name, place.name, 'the card names the town'); T.eq(townView.kind, 'Pickup point', 'at its pickup point')
  T.check(townView.town and not townView.teleportAllowed, 'no Teleport within the town')
  T.check(not c:teleportToMine('town'), 'and none asked')
  F.drive(c, a, location.destination(pickup, 0, 300))
  v = c:view()
  T.check(v.powerRuns.atSource ~= 'town', 'not at the pickup point 300 m away')
  T.check(not c:takePowerRun(runs[1].id), 'so not loaded there'); T.check(c.tradeFeedback:find('pickup point') ~= nil, 'and told where to go')
  F.drive(c, a, pickup)
  v = c:view()
  T.eq(v.powerRuns.atSource, 'town', 'at the pickup point')
  T.check(c:takePowerRun(runs[1].id), 'loaded'); T.eq(c.load.good, 'plant_supplies', 'plant supplies')
  T.eq(c.load.business.name, 'Tallawarra', 'to the gas plant')
  T.eq(c:powerRunPickup().name, place.name, 'the navigation pin is the town')
end

-- Every source's good is a power run good, and each source goes to plants of its own kinds.
do
  local seen = {}
  for _, s in ipairs(powerruns.SOURCES) do
    local g = goods.get(s.good)
    T.check(g and g.run, s.id .. ': its good is only for power runs')
    T.check(business.KINDS[s.kind] ~= nil, s.id .. ': its kind is a business kind')
    for f in pairs(s.fuels) do T.check(not seen[f], 'one source for ' .. f); seen[f] = true end
  end
  T.check(seen.C and seen.B and seen.G and seen.O and seen.N and seen.T, 'every kind of plant gets runs')
end

T.done('power runs')
