-- Two alternating JSON save slots; the newest readable one is loaded. Loading never writes files.
-- Copied from Enduro: the slots, validation and vehicle config copy are the same, and the schema
-- holds Earth Freight's money, vehicle and current load.
local depotLayout = require('earthFreight/depotLayout')
local depotFleet = require('earthFreight/depotFleet')
local location = require('earthFreight/location')
local trailers = require('earthFreight/trailers')
local business = require('earthFreight/business')
local M = { DIRECTORY = '/settings/earthFreight/', SCHEMA = 1 }
local MAX_INTEGER = 9007199254740991

local function integer(n, minimum)
  return location.finite(n) and n >= minimum and n <= MAX_INTEGER and n == math.floor(n)
end
local function optionalString(s)
  return s == nil or (type(s) == 'string' and #s > 0 and #s <= 512 and not s:find('%c'))
end
local function amount(n)
  return n == nil or (location.finite(n) and n >= 0 and n <= MAX_INTEGER)
end
-- The player's name, as typed on the start page: up to 80 bytes (20 letters in any alphabet),
-- with no control characters, quotes or backslashes, and no spaces at either end.
M.NAME_BYTES = 80
function M.validName(s)
  return type(s) == 'string' and #s > 0 and #s <= M.NAME_BYTES and not s:find('[%c"\\]')
    and not s:find('^%s') and not s:find('%s$')
end

-- Copies a saved vehicle config (the game's own config table: model, partsTree, vars, paints),
-- keeping only plain JSON data and refusing anything oversized. Returns nil when unusable.
local MAX_CONFIG_DEPTH, MAX_CONFIG_VALUES = 64, 50000
local function plainConfig(config)
  local count = 0
  local function copy(value, depth)
    count = count + 1
    if count > MAX_CONFIG_VALUES or depth > MAX_CONFIG_DEPTH then return nil, false end
    local kind = type(value)
    if kind == 'string' then return value, #value <= 4096 end
    if kind == 'boolean' then return value, true end
    if kind == 'number' then return value, location.finite(value) end
    if kind ~= 'table' then return nil, false end
    local out = {}
    for k, v in pairs(value) do
      if type(k) ~= 'string' and not (type(k) == 'number' and integer(k, 1)) then return nil, false end
      local item, ok = copy(v, depth + 1)
      if not ok then return nil, false end
      out[k] = item
    end
    return out, true
  end
  if type(config) ~= 'table' or type(config.model) ~= 'string' or config.model == '' then return nil end
  local out, ok = copy(config, 1)
  return ok and out or nil
end
M.plainConfig = plainConfig

-- The most dangerous contract roads kept as delivered; a longer list is cut, not refused.
local MAX_CONTRACTS_DONE = 4096

-- The money and distance driven, how many jobs are done (the job
-- boards are seeded from it), the dangerous contract roads delivered (a list of section ids,
-- counted on the career page; they stay in rotation on the boards), and what is owed for tows
-- and for insurance claims.
-- Returns a clean copy, or nil. A loan owed in a save from before the short term loan was
-- removed is dropped, so that debt is cleared.
local function progression(p)
  if type(p) ~= 'table' or not integer(p.balance, 0) or not location.finite(p.totalDistanceKm)
      or p.totalDistanceKm < 0 or p.totalDistanceKm > MAX_INTEGER then return nil end
  if p.jobsDone ~= nil and not integer(p.jobsDone, 0) then return nil end
  -- The jobs done count when the player last pressed Roll: a bad value only gives the roll back.
  local rolledAt = integer(p.rolledAt, 0) and p.rolledAt or nil
  if p.towOwed ~= nil and not integer(p.towOwed, 1) then return nil end
  if p.policy ~= nil and not require('earthFreight/policyLedger').valid(p.policy) then return nil end
  if p.insuranceOwed ~= nil and not integer(p.insuranceOwed, 1) then return nil end
  local done
  if p.contractsDone ~= nil then
    if type(p.contractsDone) ~= 'table' then return nil end
    -- A long list is cut, not refused, so a career with many roads driven still loads.
    done = {}
    for i = 1, math.min(#p.contractsDone, MAX_CONTRACTS_DONE) do
      local id = p.contractsDone[i]
      if type(id) ~= 'string' or not optionalString(id) then return nil end
      done[i] = id
    end
  end
  -- The licence (licence.lua): a career saved before licences, or with an unreadable one, gets one
  -- worked out again from the rigs it owns.
  return { balance = p.balance, totalDistanceKm = p.totalDistanceKm, jobsDone = p.jobsDone, rolledAt = rolledAt,
    policy = p.policy, contractsDone = done, towOwed = p.towOwed, insuranceOwed = p.insuranceOwed,
    damageRules = integer(p.damageRules, 1) and p.damageRules or nil, licence = require('earthFreight/licence').clean(p.licence),
    pilot = p.pilot == true or nil,
    worldTour = p.worldTour and require('earthFreight/worldTour').clean(p.worldTour) or nil,
    licenceRules = p.licenceRules == require('earthFreight/licence').RULES and p.licenceRules or nil }
end

-- A saved position, with the altitude and heading when present. Returns a clean copy, or nil and why.
local function pose(r)
  if not location.valid(r) then return nil, 'invalid_coordinates' end
  local out = location.copy(r)
  if r.altitude ~= nil then
    if not location.finite(r.altitude) or r.altitude < -20000 or r.altitude > 1000000 then return nil, 'invalid_altitude' end
    out.altitude = r.altitude
  end
  if r.heading ~= nil then
    if not location.finite(r.heading) or r.heading < 0 or r.heading >= 360 then return nil, 'invalid_heading' end
    out.heading = r.heading
  end
  if type(r.depotHome) == 'string' and #r.depotHome <= 90 and r.depotHome:match('^[-%d%./%w]+$') then out.depotHome = r.depotHome end
  if location.finite(r.rigLength) and r.rigLength > 0 and r.rigLength <= 130 then out.rigLength = r.rigLength end
  if location.finite(r.rigWidth) and r.rigWidth > 0 and r.rigWidth <= 20 then out.rigWidth = r.rigWidth end
  if location.finite(r.depotOffset) and r.depotOffset >= -0.15 and r.depotOffset <= 4 then out.depotOffset = r.depotOffset end
  return out
end

-- The job on board: which good, how many units, slots and kilograms, what it pays, the place it
-- was taken at and the place it goes to (place ids) and the distance driven with it. Saves from
-- before the job board carry bought cargo instead: no pay, but what was paid for it, which the
-- controller refunds. Saves from before cargo damage was removed carry a condition, which is
-- ignored. An off-road drop carries its spot: { latitude, longitude }. A dangerous contract also
-- carries its section's id, whether it has started and the relocation fee paid. The
-- controller drops a job whose good, places or section it does not know.
local function drop(d)
  if type(d) ~= 'table' or not location.valid(d) then return nil end
  return { latitude = d.latitude, longitude = d.longitude }
end

-- A positive km, or nil.
local function km(v)
  if type(v) == 'number' and v == v and v > 0 and v < 100000 then return v end
end

local function endpoint(value, id)
  if not location.valid(value) or value.id ~= id or type(value.name) ~= 'string' or not optionalString(value.name) then return nil end
  local kind = value.type
  if kind == 'town' then
    if not id:match('^gn%d+$') then return nil end
  elseif kind ~= 'business' or #id ~= 32 or not id:match('^[0-9a-f]+$') then
    return nil
  end
  return { id = id, type = kind, name = value.name, latitude = value.latitude, longitude = value.longitude,
    access = kind == 'town' and location.copy(value.access) or nil,
    accessPending = kind == 'town' and value.accessPending == true and not location.valid(value.access) or nil,
    boost = location.finite(value.boost) and value.boost or nil }
end

local function load(l)
  if type(l) ~= 'table' or type(l.good) ~= 'string' or not optionalString(l.good) or not integer(l.slots, 1)
      or not amount(l.kg) or type(l.from) ~= 'string' or not optionalString(l.from)
      or not optionalString(l.to) or not amount(l.drivenKm) then return nil end
  if (l.pay ~= nil and not integer(l.pay, 0)) or (l.paid ~= nil and not integer(l.paid, 0))
      or (l.pay == nil and l.paid == nil) or (l.units ~= nil and not integer(l.units, 1)) then return nil end
  if l.drop ~= nil and not drop(l.drop) then return nil end
  local origin, destination
  if l.origin ~= nil or l.destination ~= nil then
    if not l.to or l.drop or l.beacon or l.fuelRun then return nil end
    origin, destination = endpoint(l.origin, l.from), endpoint(l.destination, l.to)
    if not origin or not destination or l.from == l.to then return nil end
  end
  local pickup = drop(l.pickup)
  if l.pickup ~= nil and not pickup then return nil end
  if l.beacon ~= nil and (l.beacon ~= true or l.pickup == nil) then return nil end
  -- How many of the units are in the player's trailer.
  if l.trailerUnits ~= nil and (not integer(l.trailerUnits, 1) or not integer(l.units, 1) or l.trailerUnits > l.units) then return nil end
  if l.contract ~= nil and (type(l.contract) ~= 'string' or not optionalString(l.contract) or l.drop == nil
      or (l.started ~= nil and type(l.started) ~= 'boolean') or (l.fee ~= nil and not integer(l.fee, 0))) then return nil end
  -- The special delivery (special.lua), a contract too: what its load cost, where it was taken (Give up goes back
  -- there) and whether its free full tank has gone in.
  if l.cost ~= nil and (l.contract == nil or not integer(l.cost, 0)) then return nil end
  if l.back ~= nil and (l.contract == nil or not drop(l.back)) then return nil end
  if l.fuelled ~= nil and l.fuelled ~= true then return nil end
  -- Its EMP charges left (desertRun.lua).
  if l.emps ~= nil and (l.cost == nil or not integer(l.emps, 0)) then return nil end
  -- A Ship Day container from before Mayday Rescue replaced it: which ship and which container on it.
  local container
  if l.ship ~= nil then
    if type(l.ship) ~= 'table' or type(l.ship.ship) ~= 'number' or l.ship.ship ~= math.floor(l.ship.ship)
        or not integer(l.ship.n, 1) then return nil end
    container = { ship = l.ship.ship, n = l.ship.n }
  end
  -- A town job's real business: its name, kind and the spot outside it.
  local shop
  if l.business ~= nil then
    local b = l.business
    if l.drop ~= nil or type(b) ~= 'table' or not location.valid(b) or not optionalString(b.name) or type(b.name) ~= 'string'
        or type(b.kind) ~= 'string' or not optionalString(b.kind) then return nil end
    shop = { name = b.name, kind = b.kind, latitude = b.latitude, longitude = b.longitude }
  end
  -- A direct freight load has a business at each end. Off-road loads still require a drop point.
  local directFreight = pickup and l.freight == true and shop and l.to ~= nil and not l.fuelRun
  if pickup and l.drop == nil and (not directFreight or not business.clean(shop)) then return nil end
  if l.beacon and not l.drop then return nil end
  if l.jobId ~= nil and (not (origin or directFreight) or type(l.jobId) ~= 'string' or #l.jobId > 112
      or not l.jobId:match('^[a-z0-9_]+$')) then return nil end
  -- A fuel run (fuelruns.lua).
  if l.fuelRun ~= nil and (l.fuelRun ~= true or l.drop ~= nil) then return nil end
  -- A power run (powerruns.lua): always to its plant.
  if l.powerRun ~= nil and (l.powerRun ~= true or l.drop ~= nil or l.business == nil or l.fuelRun ~= nil) then return nil end
  -- The turf toll the job's pay already had taken off (Magnate 2): who it goes to and how much. Dropped if odd.
  local toll
  if type(l.toll) == 'table' and type(l.toll.owner) == 'string' and optionalString(l.toll.owner) and integer(l.toll.amount, 0) then
    toll = { owner = l.toll.owner:sub(1, 32), amount = l.toll.amount }
  end
  return { good = l.good, units = l.units, slots = l.slots, kg = l.kg or 0, pay = l.pay, paid = l.paid,
    from = l.from, to = l.to, origin = origin, destination = destination, drivenKm = l.drivenKm or 0, drop = drop(l.drop),
    contract = l.contract, started = l.contract and l.started == true or nil, fee = l.contract and l.fee or nil,
    cost = l.cost, back = l.back and drop(l.back) or nil, fuelled = l.fuelled, emps = l.emps,
    pickup = pickup, jobId = l.jobId, beacon = l.beacon, trailerUnits = l.trailerUnits, business = shop, ship = container,
    -- JATO rockets were fitted on this job online (rockets.lua): it pays nothing.
    toll = toll, fuelRun = l.fuelRun, powerRun = l.powerRun, freight = l.freight == true or nil, rockets = l.rockets == true or nil,
    -- A town job's measured road km, or the estimate it was taken at while its road is still to be measured.
    roadKm = km(l.roadKm), estimateKm = not km(l.roadKm) and km(l.estimateKm) or nil,
    -- Crashes on this job so far (crashCover.lua): each takes a share of its pay at delivery. Dropped if odd.
    crashes = integer(l.crashes, 1) and l.crashes <= 1000 and l.crashes or nil }
end

-- A "don't ask questions" job found and not yet picked up: its pickup and drop spots, which line
-- describes it, and the seconds of play it has left.
local function beacon(b)
  if type(b) ~= 'table' or not drop(b.pickup) or not drop(b.drop) or not integer(b.line, 1) or b.line > 100
      or not location.finite(b.left) or b.left < 0 then return nil end
  return { pickup = drop(b.pickup), drop = drop(b.drop), line = b.line, left = b.left }
end

-- Recent deliveries, which lower what a town pays for that good for a while: a list of
-- { place, good, drop, at } (at in wall-clock seconds). Returns a clean copy, or nil.
M.MAX_NEEDS = 500
local function needs(list)
  if type(list) ~= 'table' or #list > M.MAX_NEEDS then return nil end
  local out = {}
  for i = 1, #list do
    local n = list[i]
    if type(n) ~= 'table' or type(n.place) ~= 'string' or not optionalString(n.place) or type(n.good) ~= 'string'
        or not optionalString(n.good) or not location.finite(n.drop) or n.drop < 0 or n.drop > 10
        or not location.finite(n.at) then return nil end
    out[i] = { place = n.place, good = n.good, drop = n.drop, at = n.at }
  end
  return out
end

-- The base of operations (once the home) the player bought: { latitude, longitude, paid, name }, the
-- spot they parked on. Since the Magnate update also its circle's centre, the town it is in
-- ({ latitude, longitude, name, boost }, its region multiplier), and peak, the most wealth the owner
-- has had, which sizes the circle. Older homes have neither and get them in game. Returns a clean
-- copy, or nil.
local function property(p)
  if type(p) ~= 'table' or not location.valid(p) or not integer(p.paid, 0) or not optionalString(p.name) then return nil end
  if not amount(p.peak) then return nil end
  local town = nil
  if p.town ~= nil then
    local t = p.town
    if type(t) ~= 'table' or not location.valid(t) or not optionalString(t.name)
        or not location.finite(t.boost) or t.boost < 1 or t.boost > 10 then return nil end
    town = { latitude = t.latitude, longitude = t.longitude, name = t.name, boost = t.boost }
  end
  return { latitude = p.latitude, longitude = p.longitude, paid = p.paid, name = p.name, town = town, peak = p.peak }
end

-- The corp the player is a member of, on a server (Magnate 3): its owner's name, town and the yard,
-- the owner's spot where members keep a trailer. Returns a clean copy, or nil.
local function corp(c)
  if type(c) ~= 'table' or not location.valid(c) or not optionalString(c.owner) or not optionalString(c.town) then return nil end
  return { latitude = c.latitude, longitude = c.longitude, owner = c.owner, town = c.town }
end
M.cleanCorp = corp

-- Vehicles of ours that have been renamed: a car saved under the old name gets the new one when it is loaded.
local RENAMED = { ['EF-2 Packhorse'] = 'EF-2 Waler' }
local function carName(name) return RENAMED[name or ''] or name end

-- A parked car (Your cars, fleet.lua), kept as the active car is: its config, name, the damage it owes, its fuel,
-- and for a second-hand car what was paid for it and its kilometres. Returns a clean copy, or nil.
function M.storedCar(car)
  if type(car) ~= 'table' then return nil end
  local config = plainConfig(car.config)
  if not config or not optionalString(car.name) or not amount(car.damage) or not amount(car.fuelLitres)
      or not amount(car.value) or not amount(car.km) or not amount(car.worth) then return nil end
  -- worth: what it was worth with its parts when it was parked, for its card in Your cars.
  return { config = config, name = carName(car.name), damage = car.damage, fuelLitres = car.fuelLitres, value = car.value, km = car.km,
    worth = car.worth, assetId = depotFleet.identity(car.assetId), parking = depotFleet.clean(car.parking), parkingSize = depotFleet.cleanSize(car.parkingSize) }
end

-- The most cars a save keeps parked besides the one being driven. How many a player may fill is up to
-- fleet.lua (fewer without a base); a save with more than that still loads, so nobody loses a car.
M.PARKED_SLOTS = 4
-- The most trailers a save keeps parked: every trailer slot but the one in use, and dollies.
M.PARKED_TRAILERS = trailers.PARKED_RECORD_LIMIT
local function storedCars(list)
  if type(list) ~= 'table' or #list > M.PARKED_SLOTS then return nil end
  local out = {}
  for i = 1, #list do
    out[i] = M.storedCar(list[i])
    if not out[i] then return nil end
  end
  return out
end

function M.validate(s)
  if type(s) ~= 'table' then return nil, 'invalid_document' end
  if s.schemaVersion ~= M.SCHEMA then return nil, 'unsupported_schema' end
  if s.profileId ~= 'default' or not integer(s.generation, 1) then return nil, 'invalid_identity' end
  if not location.valid(s.base) then return nil, 'invalid_coordinates' end
  local p = progression(s.progression)
  if not p then return nil, 'invalid_progression' end
  if type(s.vehicle) ~= 'table' or not optionalString(s.vehicle.model)
      or not optionalString(s.vehicle.configuration) or not optionalString(s.vehicle.name) then return nil, 'invalid_vehicle' end
  local vehicleConfig = nil
  if s.vehicle.config ~= nil then
    vehicleConfig = plainConfig(s.vehicle.config)
    if not vehicleConfig then return nil, 'invalid_vehicle' end
  end
  -- Damage the saved car had and nobody has paid to repair, and the fuel in its tank.
  if not amount(s.vehicle.damage) or not amount(s.vehicle.fuelLitres) then return nil, 'invalid_vehicle' end
  -- A second-hand car keeps what was paid for it (its value) and the kilometres it came with.
  if not amount(s.vehicle.value) or not amount(s.vehicle.km) then return nil, 'invalid_vehicle' end
  -- What the car was worth when saved, for a server's leaderboard.
  if not amount(s.vehicle.worth) then return nil, 'invalid_vehicle' end
  local resume, poseWhy = pose(s.resume)
  if not resume then return nil, poseWhy end
  -- atStart marks a new game the player has not reached the start of yet.
  if s.atStart ~= nil and s.atStart ~= true then return nil, 'invalid_identity' end
  -- A paid-shipping offer not yet paid back: where to deliver, the town's name and the fee.
  local offer = nil
  if s.offer ~= nil then
    local o = s.offer
    if type(o) ~= 'table' or not location.valid(o) or type(o.name) ~= 'string' or not optionalString(o.name)
        or not integer(o.fee, 0) then return nil, 'invalid_offer' end
    offer = { latitude = o.latitude, longitude = o.longitude, name = o.name, fee = o.fee }
  end
  if s.playerName ~= nil and not M.validName(s.playerName) then return nil, 'invalid_identity' end
  -- On a server, the last batch of base commission added to the money (multiplayer.lua).
  if s.commissionId ~= nil and not integer(s.commissionId, 0) then return nil, 'invalid_identity' end
  if s.rewardId ~= nil and not integer(s.rewardId, 0) then return nil, 'invalid_identity' end
  -- The extra car slot bought on the Garage tab (fleet.lua).
  if s.extraCarSlot ~= nil and s.extraCarSlot ~= true then return nil, 'invalid_home' end
  -- The old "Robbers can rob me" opt-out: still read so an old save loads, but no longer used or saved.
  if s.noRobbers ~= nil and s.noRobbers ~= true then return nil, 'invalid_identity' end
  -- Robbers and thieves switched off on the Route tab (roadRobber.lua): single player only, ignored online.
  if s.robbersOff ~= nil and s.robbersOff ~= true then return nil, 'invalid_identity' end
  -- The play counted towards the hourly base thief (thief.lua): whole seconds.
  local thiefClock = nil
  if s.thiefClock ~= nil then
    local k = s.thiefClock
    if type(k) ~= 'table' or not integer(k.played, 0) or (k.hour ~= nil and not integer(k.hour, 0))
        or (k.due ~= nil and not integer(k.due, 0)) or (k.last ~= nil and not integer(k.last, 0)) then
      return nil, 'invalid_identity'
    end
    thiefClock = { played = k.played, hour = k.hour, due = k.due, last = k.last }
  end
  -- A Raider's EMP ended the desert's dangerous contract (desertRun.lua): what the lost load cost and where to go back
  -- to, kept until the player closes the message.
  local caught = nil
  if s.raiderCaught ~= nil then
    local g = s.raiderCaught
    if type(g) ~= 'table' or not integer(g.cost, 0) or (g.back ~= nil and not location.valid(g.back)) then
      return nil, 'invalid_load'
    end
    caught = { cost = g.cost, back = g.back and { latitude = g.back.latitude, longitude = g.back.longitude } or nil }
  end
  -- The desert's dangerous contract delivered (desertRun.lua): what the sheikh paid, what the load cost, a note on any
  -- relocation paid back, and where to go back to, kept until the player closes the message.
  local done = nil
  if s.desertDone ~= nil then
    local g = s.desertDone
    if type(g) ~= 'table' or not integer(g.pay, 0) or not integer(g.cost, 0) or (g.back ~= nil and not location.valid(g.back))
        or (g.note ~= nil and (type(g.note) ~= 'string' or #g.note > 400)) then
      return nil, 'invalid_load'
    end
    done = { pay = g.pay, cost = g.cost, note = g.note,
      back = g.back and { latitude = g.back.latitude, longitude = g.back.longitude } or nil }
  end
  -- The desert's dangerous contract delivered (special.lua's RUNS_PER_DAY): when, in real seconds, the latest few.
  local runs = nil
  if s.specialRuns ~= nil then
    if type(s.specialRuns) ~= 'table' or #s.specialRuns > 10 then return nil, 'invalid_identity' end
    runs = {}
    for i, t in ipairs(s.specialRuns) do
      if not integer(t, 0) then return nil, 'invalid_identity' end
      runs[i] = t
    end
  end
  -- The Time Trials tab's race car (trialRuns.lua): bought once, with the tuning and paint the player gave it.
  local raceCar = nil
  if s.raceCar ~= nil then
    local r = s.raceCar
    if type(r) ~= 'table' or type(r.model) ~= 'string' then return nil, 'invalid_identity' end
    raceCar = plainConfig({ model = r.model, vars = r.vars, paints = r.paints })
    if not raceCar or (r.worth ~= nil and not integer(r.worth, 0)) then return nil, 'invalid_identity' end
    raceCar.worth = r.worth
    -- Road or Rally tyres (trials.TYRES); anything else is forgotten, and Road is used.
    raceCar.tyres = (r.tyres == 'road' or r.tyres == 'rally') and r.tyres or nil
  end
  -- The weekly Time Trials times (trialRuns.lua): this week's best and medals for each track, and each track's record.
  local trialTimes = nil
  if s.trials ~= nil then
    local t = s.trials
    if type(t) ~= 'table' or (t.week ~= nil and not integer(t.week, 0)) then return nil, 'invalid_identity' end
    local function times(list, medal)
      if list == nil then return {} end
      if type(list) ~= 'table' then return nil end
      local out, n = {}, 0
      for id, v in pairs(list) do
        n = n + 1
        if n > 64 or type(id) ~= 'string' or not id:match('^[a-z0-9_]+$') or #id > 24 then return nil end
        if medal then
          if not integer(v, 1) or v > 3 then return nil end
        elseif not location.finite(v) or v <= 0 or v > 86400 then return nil end
        out[id] = v
      end
      return out
    end
    local best, medals, records = times(t.best), times(t.medals, true), times(t.records)
    if not best or not medals or not records then return nil, 'invalid_identity' end
    -- Each record's checkpoint times, for the gap to it during a run. One that doesn't add up is dropped.
    local splits, n = {}, 0
    for id, list in pairs(type(t.splits) == 'table' and t.splits or {}) do
      local ok = records[id] ~= nil and type(list) == 'table' and #list >= 1 and #list <= 64 and n < 64
      for i = 1, ok and #list or 0 do
        ok = ok and location.finite(list[i]) and list[i] >= 0 and list[i] <= 86400 and (i == 1 or list[i] >= list[i - 1])
      end
      if ok then splits[id], n = list, n + 1 end
    end
    trialTimes = { week = t.week, best = best, medals = medals, records = records, splits = splits }
  end
  local cargo = nil
  if s.load ~= nil then
    cargo = load(s.load)
    if not cargo then return nil, 'invalid_load' end
  end
  local found = nil
  if s.beacon ~= nil then
    found = beacon(s.beacon)
    if not found then return nil, 'invalid_beacon' end
  end
  -- The trailers owned: the one in use (out, hitched, or stored at the base or the depot) and, with a
  -- base, a second one stored.
  local function trailerOf(raw)
    local size = type(raw) == 'table' and depotFleet.cleanSize(raw.parkingSize)
    local assetId = type(raw) == 'table' and depotFleet.identity(raw.assetId)
    local parking = type(raw) == 'table' and depotFleet.clean(raw.parking)
    -- A trailer with parts fitted keeps its whole config, checked like the car's.
    if type(raw) == 'table' and type(raw.config) == 'table' then
      local config = plainConfig(raw.config)
      if not config then return nil end
      raw = { model = raw.model, config = config, name = raw.name, paid = raw.paid, maxKg = raw.maxKg, damage = raw.damage,
        stored = raw.stored, at = raw.at }
    end
    local trailer = trailers.clean(raw)
    if trailer then trailer.assetId, trailer.parking, trailer.parkingSize = assetId, parking, size end
    return trailer
  end
  local trailer, spareTrailers = nil, nil
  if s.trailer ~= nil then
    trailer = trailerOf(s.trailer)
    if not trailer then return nil, 'invalid_trailer' end
  end
  -- The parked trailers (an older save kept one as spareTrailer): never out, only kept beside the
  -- one in use, and no more than the most car slots.
  local spares = s.spareTrailers
  if spares == nil and s.spareTrailer ~= nil then spares = { s.spareTrailer } end
  if spares ~= nil then
    if type(spares) ~= 'table' or #spares > M.PARKED_TRAILERS or not trailer then return nil, 'invalid_trailer' end
    spareTrailers = {}
    for i = 1, #spares do
      local t = trailerOf(spares[i])
      if not t or not t.stored then return nil, 'invalid_trailer' end
      spareTrailers[i] = t
    end
    if #spareTrailers == 0 then spareTrailers = nil end
  end
  -- The road train behind the trailer in use (trailers.lua): out behind it when saved, never stored.
  local train = nil
  if s.train ~= nil then
    if type(s.train) ~= 'table' or #s.train > trailers.TRAIN_BEHIND or not trailer then return nil, 'invalid_trailer' end
    train = {}
    for i = 1, #s.train do
      local t = trailerOf(s.train[i])
      if not t or t.stored then return nil, 'invalid_trailer' end
      train[i] = t
    end
    if #train == 0 then train = nil end
  end
  -- The 5th trailer slot bought on the Garage tab (trailers.lua).
  if s.extraTrailerSlot ~= nil and s.extraTrailerSlot ~= true then return nil, 'invalid_trailer' end
  local recent = nil
  if s.needs ~= nil then
    recent = needs(s.needs)
    if not recent then return nil, 'invalid_needs' end
  end
  -- A home, and the parked cars (any player can have them; before Your cars only a base or corp yard kept one).
  local home, stored = nil, nil
  if s.property ~= nil then
    home = property(s.property)
    if not home then return nil, 'invalid_home' end
  end
  if s.storedCars ~= nil then
    stored = storedCars(s.storedCars)
    if not stored then return nil, 'invalid_home' end
  end
  -- A member's corp yard.
  local infra, invalid = require('earthFreight/infrastructure').clean(s)
  if invalid then return nil, invalid end
  local member = nil
  if s.corp ~= nil then
    member = corp(s.corp)
    if not member or home then return nil, 'invalid_corp' end
  end
  return {
    schemaVersion = M.SCHEMA, profileId = 'default', generation = s.generation,
    base = location.copy(s.base), resume = resume, progression = p,
    vehicle = { model = s.vehicle.model, configuration = s.vehicle.configuration, config = vehicleConfig, name = carName(s.vehicle.name),
      damage = s.vehicle.damage, fuelLitres = s.vehicle.fuelLitres, value = s.vehicle.value, km = s.vehicle.km,
      worth = s.vehicle.worth, assetId = depotFleet.identity(s.vehicle.assetId), parking = depotFleet.clean(s.vehicle.parking) },
    atStart = s.atStart, load = cargo, offer = offer, playerName = s.playerName, needs = recent, beacon = found,
    trailer = trailer, spareTrailers = spareTrailers, train = train, extraTrailerSlot = s.extraTrailerSlot, property = home, infrastructure = infra, storedCars = stored, commissionId = s.commissionId, rewardId = s.rewardId,
    corp = member, extraCarSlot = s.extraCarSlot, noRobbers = s.noRobbers, robbersOff = s.robbersOff, thiefClock = thiefClock,
    raiderCaught = caught, desertDone = done, specialRuns = runs, raceCar = raceCar, trials = trialTimes,
  }
end

function M.equal(a, b)
  if type(a) ~= type(b) then return false end
  if type(a) ~= 'table' then return a == b end
  for k, v in pairs(a) do if not M.equal(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

function M.newProfile(base, pose, vehicle, balance)
  return {
    schemaVersion = M.SCHEMA, profileId = 'default', generation = 0,
    base = location.copy(base), resume = location.copy(pose),
    progression = { balance = balance or 0, totalDistanceKm = 0, licence = { class = 'L', km = 0 } },
    vehicle = { model = vehicle and vehicle.model, configuration = vehicle and vehicle.configuration },
  }
end

-- Backups: up to BACKUPS older saves kept in the career's backups/ folder, which the start page can restore. At the
-- first save of each session the career as it was when the session started is kept, then a save every BACKUP_EVERY
-- seconds, and the career as it was just before it is replaced (New game, Restore, the server's career). Each file is
-- { seq, at, why, save }; the oldest goes when all BACKUPS are used.
M.BACKUPS = 5
M.BACKUP_EVERY = 30 * 60
M.BACKUP_DIR = 'backups/'

-- A backup's line on the start page: no save fields beyond what it shows.
local function backupSummary(id, b)
  local s = b.save
  local car = type(s.vehicle) == 'table' and (s.vehicle.name or s.vehicle.model) or nil
  return { id = id, seq = b.seq, at = b.at, why = b.why, generation = s.generation, balance = s.progression.balance,
    totalDistanceKm = s.progression.totalDistanceKm, jobsDone = s.progression.jobsDone, car = type(car) == 'string' and car or nil }
end

-- The store of one career: the two slots in directory (the single-player folder when none is given; a multiplayer
-- career has a folder of its own, see multiplayer.lua). now (optional) gives the wall clock in seconds for backups.
function M.new(io, directory, now)
  directory = directory or M.DIRECTORY
  now = now or os.time
  local store = { generation = 0, slot = nil, blocked = true, backups = {} }
  local paths = { a = directory .. 'save-a.json', b = directory .. 'save-b.json' }
  local backupDir = directory .. M.BACKUP_DIR
  local function backupPath(i) return backupDir .. 'backup-' .. i .. '.json' end

  -- Reads the backups kept, newest first, into self.backups (summaries); returns the raw ones by slot number too.
  function store:readBackups()
    local list, raw = {}, {}
    for i = 1, M.BACKUPS do
      local ok, present = pcall(io.exists, backupPath(i))
      if ok and present then
        local readOK, data = pcall(io.read, backupPath(i))
        local save = readOK and type(data) == 'table' and M.validate(data.save) or nil
        if save and type(data.seq) == 'number' then
          raw[i] = { seq = data.seq, at = tonumber(data.at), why = type(data.why) == 'string' and data.why or nil, save = save }
          list[#list + 1] = backupSummary('backup-' .. i, raw[i])
        end
      end
    end
    table.sort(list, function(a, b) return a.seq > b.seq end)
    self.backups = list
    return raw
  end

  -- Keeps save as a backup, in place of the oldest when all BACKUPS are used. why: 'session', 'timed', 'new_game',
  -- 'restore' or 'server'. Returns true when it is written and reads back.
  function store:keepBackup(save, why)
    local clean = M.validate(save)
    if not clean then return false end
    local raw = self:readBackups()
    local newest = self.backups[1]
    -- The same save twice is kept once.
    if newest and newest.generation == clean.generation and newest.balance == clean.progression.balance then
      self.backedUpAt = self.backedUpAt or newest.at
      return true
    end
    local slot, oldest, seq = nil, nil, 0
    for i = 1, M.BACKUPS do
      local b = raw[i]
      if not b then slot = slot or i
      else
        seq = math.max(seq, b.seq)
        if not oldest or b.seq < raw[oldest].seq then oldest = i end
      end
    end
    slot = slot or oldest or 1
    local at = now()
    local dirOK = pcall(io.mkdir, backupDir)
    if not dirOK then return false end
    local ok, result = pcall(io.write, backupPath(slot), { seq = seq + 1, at = at, why = why, save = clean })
    if not ok or result == false then return false end
    local readOK, back = pcall(io.read, backupPath(slot))
    local checked = readOK and type(back) == 'table' and M.validate(back.save) or nil
    if not checked or checked.generation ~= clean.generation then return false end
    self.backedUpAt = at
    self:readBackups()
    return true
  end

  -- The save in backup id ('backup-3'), checked, or nil.
  function store:backup(id)
    local i = type(id) == 'string' and tonumber(id:match('^backup%-(%d+)$'))
    if not i or i < 1 or i > M.BACKUPS then return nil end
    local ok, present = pcall(io.exists, backupPath(i))
    if not ok or not present then return nil end
    local readOK, data = pcall(io.read, backupPath(i))
    return readOK and type(data) == 'table' and M.validate(data.save) or nil
  end

  -- Makes backup id the career again: the career now is kept as a backup first, so a restore can itself be undone.
  -- The restored save is written as the next generation, as Save would. Returns it, or nil and why.
  function store:restore(id)
    if self.blocked then return nil, 'storage_locked' end
    local save = self:backup(id)
    if not save then return nil, 'backup_unreadable' end
    if self.current and not self:keepBackup(self.current, 'restore') then return nil, 'backup_failed' end
    return self:save(save)
  end

  -- Returns the newest readable save, or nil and why: 'missing' (no save files), 'unreadable'
  -- (files exist but none can be read; saving replaces them), 'newer_version' or 'storage_unavailable'.
  function store:load()
    self.generation, self.slot, self.blocked, self.current = 0, nil, true, nil
    self:readBackups()
    local valid, unreadable = {}, false
    for _, slot in ipairs({ 'a', 'b' }) do
      local ok, present = pcall(io.exists, paths[slot])
      if not ok or type(present) ~= 'boolean' then return nil, 'storage_unavailable' end
      if present then
        local readOK, data = pcall(io.read, paths[slot])
        -- A save from a newer Earth Freight is never overwritten, even if the other slot is readable.
        if readOK and type(data) == 'table' and data.schemaVersion ~= nil and data.schemaVersion ~= M.SCHEMA then
          return nil, 'newer_version'
        end
        local save = readOK and M.validate(data) or nil
        if save then valid[#valid + 1] = { slot = slot, data = save } else unreadable = true end
      end
    end
    self.blocked = false
    if #valid == 0 then return nil, unreadable and 'unreadable' or 'missing' end
    table.sort(valid, function(a, b)
      if a.data.generation ~= b.data.generation then return a.data.generation > b.data.generation end
      return a.slot < b.slot
    end)
    local best = valid[1]
    self.generation, self.slot, self.current = best.data.generation, best.slot, best.data
    return best.data, 'loaded'
  end

  -- Writes the slot not holding the newest save, so a failed write never touches it. A failure
  -- changes nothing here, so Save can simply be tried again.
  function store:save(candidate)
    if self.blocked then return nil, 'storage_locked' end
    if self.generation >= MAX_INTEGER then return nil, 'generation_limit' end
    -- Build a new value: never change the caller's profile.
    local prepared = {
      schemaVersion = candidate.schemaVersion, profileId = candidate.profileId,
      generation = self.generation + 1, base = candidate.base, resume = candidate.resume,
      progression = candidate.progression, vehicle = candidate.vehicle,
      atStart = candidate.atStart, load = candidate.load, offer = candidate.offer,
      playerName = candidate.playerName, needs = candidate.needs, beacon = candidate.beacon,
      trailer = candidate.trailer, spareTrailers = candidate.spareTrailers, train = candidate.train,
      extraTrailerSlot = candidate.extraTrailerSlot, property = candidate.property, infrastructure = candidate.infrastructure, storedCars = candidate.storedCars, commissionId = candidate.commissionId, rewardId = candidate.rewardId,
      corp = candidate.corp, extraCarSlot = candidate.extraCarSlot, noRobbers = candidate.noRobbers, robbersOff = candidate.robbersOff,
      thiefClock = candidate.thiefClock, raiderCaught = candidate.raiderCaught, desertDone = candidate.desertDone, specialRuns = candidate.specialRuns,
      raceCar = candidate.raceCar, trials = candidate.trials,
    }
    local clean, why = M.validate(prepared)
    if not clean then return nil, why end
    local dirOK, made = pcall(io.mkdir, directory)
    if not dirOK or made == false then return nil, 'directory_failed' end
    local slot = self.slot == 'a' and 'b' or 'a'
    local ok, result = pcall(io.write, paths[slot], clean)
    if not ok or result == false then return nil, 'write_failed' end
    -- The file must read back as a valid save of this generation. Decimals are not compared
    -- exactly, because the game's JSON writer may round them.
    local readOK, readback = pcall(io.read, paths[slot])
    local checked = readOK and M.validate(readback) or nil
    local expected = clean.progression.policy
    local actual = checked and checked.progression.policy
    if expected and actual then
      if expected.maximum~=actual.maximum or not M.equal(expected.history,actual.history)
        or not M.equal(expected.account,actual.account) or not M.equal(expected.job,actual.job)
        or not M.equal(expected.unpriced,actual.unpriced) or not M.equal(expected.damage,actual.damage) then return nil,'verification_failed' end
    end
    if expected and (not actual or actual.seq ~= expected.seq or actual.score ~= expected.score
        or actual.debt ~= expected.debt or actual.repairs ~= expected.repairs or actual.plan ~= expected.plan
        or (actual.job and actual.job.cut) ~= (expected.job and expected.job.cut)) then
      return nil, 'verification_failed'
    end
    if not checked or checked.generation ~= clean.generation
        or checked.progression.balance ~= clean.progression.balance then
      return nil, 'verification_failed'
    end
    local before = self.current
    self.slot, self.generation, self.current = slot, clean.generation, clean
    -- At the first save of the session, the career as it was when the session started is kept as a backup (the two
    -- slots soon hold only the last two saves); after that a save every BACKUP_EVERY seconds. A backup that fails
    -- doesn't fail the save: it is tried again at the next one.
    if not self.sessionKept then
      if before and self:keepBackup(before, 'session') then self.sessionKept = true end
      if not before then self.sessionKept, self.backedUpAt = true, self.backedUpAt or now() end
    elseif not self.backedUpAt or now() - self.backedUpAt >= M.BACKUP_EVERY then
      self:keepBackup(clean, 'timed')
    end
    return clean, 'saved'
  end
  return store
end

return M
