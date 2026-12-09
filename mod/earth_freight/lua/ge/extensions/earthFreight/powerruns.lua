-- Power runs (MadMerick, 7 Dec: "mine to power plant deliveries of solids, as a parallel task like fuel runs", then
-- 8 Dec: "turn all power runs into plant supplies, from towns to any power station"): plant supplies (spare parts,
-- salt, lime and the like) loaded at the pickup point of the town the truck is in, on its jobs board, and hauled 30 to
-- 250 km to a real, working power plant of any kind, for BeamNG.Earth's steam plumes and cooling towers. Paid like a
-- fuel run: in a straight line with distance past 20 km.
-- Where things are:
-- - The source (SOURCES): the town the truck is in, at its pickup point. A source that the HUD looks up on the web, as
--   the coal mines once were (one for each square degree, remembered with the businesses), still works if one is added.
-- - The plants: BeamNG.Earth's own world list of power plants (1.11 and later, the list its map's Power plants layer
--   and its steam plumes come from), asked around each source. That is not part of Earth's modding API yet, so the
--   adapter reads it from Earth's core and an Earth without it simply offers no runs.
-- A run is delivered stopped within business.RADII.power_plant metres of the plant's middle. Pure maths and picks
-- first, then the controller's side.
local location = require('earthFreight/location')
local places = require('earthFreight/places')
local goods = require('earthFreight/goods')
local jobs = require('earthFreight/jobs')
local business = require('earthFreight/business')
local trailers = require('earthFreight/trailers')
local rockets = require('earthFreight/rockets')
local fuelruns = require('earthFreight/fuelruns')
local M = {}

-- One-line settings. Tune these after testing in game.
-- Where each plant's load comes from: the source's id (its lookup's good and the end of its business key), the
-- business kind the HUD sends for it, the good, Earth's fuel letters of the plants it goes to ('C' coal, 'N' nuclear,
-- 'G' gas, 'O' oil, 'B' biomass, 'T' geothermal), and how far the HUD looks for one, then once more further out (km).
-- A town source (town = true) is loaded at the pickup point of the town the truck is in, so the HUD looks for nothing.
-- MadMerick, 8 Dec: "lets just turn all power runs into plant supplies. They work from towns to any power station
-- including coal. We dont need to look for coal mines." So there is one source, the town; coal stays a good only so a
-- save with coal on board still delivers, and the machinery for a looked-up source stays for another kind later.
M.SOURCES = {
  { id = 'town', kind = 'town_pickup', good = 'plant_supplies', fuels = { C = true, N = true, G = true, O = true, B = true, T = true },
    town = true },
}
-- A run is this many km by road (the straight line times places.ROAD_FACTOR), from the source to the plant.
M.MIN_KM, M.MAX_KM = 30, 250
-- Each source offers one run in each band (road km), a shorter and a longer one, each to one of the PICK_FROM biggest
-- plants in it. The runs change after every job.
M.BANDS = { { 30, 100 }, { 100, 250 } }
M.PICK_FROM = 4
-- Pay as a fuel run (fuelruns.distanceFactor and roadBonus), times BONUS.
M.BONUS = 1
-- The sources are looked for round the middle of the square degree the truck is in, and shown on the card while within
-- REACH_KM of the truck. One already on the card stays while the truck is within KEEP_KM of it, so crossing into the
-- next square on the way in doesn't swap it.
M.CELL_DEGREES, M.REACH_KM, M.KEEP_KM = 1, 1000, 20
-- Earth is asked for the plants within this many km of a source (the longest run in a straight line), and asked again
-- after PLANT_RETRY_SECONDS when it gave no answer.
M.PLANT_ASK_KM = math.ceil(M.MAX_KM / places.ROAD_FACTOR)
M.PLANT_RETRY_SECONDS = 60

local sourceById = {}
for _, s in ipairs(M.SOURCES) do sourceById[s.id] = s end
function M.source(id) return sourceById[id] end

local function round10(n) return math.floor(n / 10 + 0.5) * 10 end

-- The square degree a point is in, as a source's business key ('n33e151:coalmine'), and its middle.
function M.cell(point, sourceId)
  if not location.valid(point) then return nil end
  local d = M.CELL_DEGREES
  local row, col = math.floor(point.latitude / d), math.floor(point.longitude / d)
  local key = (row < 0 and ('s' .. -row) or ('n' .. row)) .. (col < 0 and ('w' .. -col) or ('e' .. col)) .. ':' .. (sourceId or 'coalmine')
  return key, { latitude = math.min(89.9, (row + 0.5) * d), longitude = (col + 0.5) * d }
end

-- A clean copy of the plants Earth gave: its working plants of these fuels (a set of letters, any when not given), as
-- { id, name, fuel, latitude, longitude, mw }. An id is made safe for the HUD (letters, digits and _).
function M.cleanPlants(items, fuels)
  local out = {}
  for _, p in ipairs(type(items) == 'table' and items or {}) do
    if type(p) == 'table' and type(p.fuel) == 'string' and (fuels or { C = true })[p.fuel] and p.closed ~= true
        and location.valid({ latitude = p.lat, longitude = p.lon }) then
      local id = tostring(p.id or ''):lower():gsub('[^%w]', '_'):sub(1, 40)
      if id == '' then id = string.format('%d_%d', math.floor(p.lat * 1e4), math.floor(p.lon * 1e4)):gsub('-', 'm') end
      local name = type(p.name) == 'string' and p.name or ''
      out[#out + 1] = { id = id, name = name, fuel = p.fuel, latitude = p.lat, longitude = p.lon, mw = tonumber(p.mw) }
    end
  end
  return out
end

local KIND_NAMES = { C = 'Coal', N = 'Nuclear', G = 'Gas', O = 'Oil', B = 'Biomass', T = 'Geothermal' }

-- A plant as the business it is delivered at; nil when it doesn't check out. One with no name is called after its kind.
function M.plantBusiness(plant, town)
  local name = plant.name ~= '' and plant.name or ((KIND_NAMES[plant.fuel] or 'Coal') .. ' power plant')
  return business.clean({ name = name, kind = 'power_plant', latitude = plant.latitude, longitude = plant.longitude }, town)
end

-- The town a source or plant belongs to: the nearest place to it, with its tiles loaded first.
function M.townOf(point)
  places.ensure(point)
  local n = places.nearest(point, 1)[1]
  return n and n.place or nil
end

-- What a power run pays for this many units: its distance as a fuel run, BONUS and its road bonus, plus the base
-- bonus (see jobs.quote; shareAt is the same). Shaped like jobs.quote's answer.
function M.quote(job, units, shareAt)
  local good, from, to = goods.get(job.good), places.get(job.from), places.get(job.to)
  local extra = jobs.baseExtra(shareAt, from, to)
  local road = fuelruns.roadBonus(from, to) + extra
  local base = jobs.weightPay(units * (good.payKg or good.kg)) * (good.rate or 1) * jobs.PAY_PERCENT / 100 * fuelruns.distanceFactor(job.km)
  return { pay = units > 0 and math.max(10, round10(base * M.BONUS * road)) or 0, base = round10(base), factor = M.BONUS,
    need = 1, road = road, baseBonus = extra > 0 and extra or nil, shortage = false, level = 'power' }
end

-- The runs on offer from a source to these plants, for a seed (the controller's count of jobs done): one in each
-- band, to one of its PICK_FROM biggest plants, nearest first. spot is the source's business, town its town and
-- source its entry in SOURCES (the first when not given).
function M.offers(spot, town, plants, seed, source)
  source = source or M.SOURCES[1]
  seed = tostring(seed or 0)
  local inBand = {}
  for i in ipairs(M.BANDS) do inBand[i] = {} end
  for _, p in ipairs(plants or {}) do
    local km = (places.roadEstimate(spot, p) or 0) / 1000
    for i, band in ipairs(M.BANDS) do
      if km > band[1] and km <= band[2] then table.insert(inBand[i], { plant = p, km = km }) end
    end
  end
  local out = {}
  for i, list in ipairs(inBand) do
    table.sort(list, function(a, b)
      local am, bm = a.plant.mw or 0, b.plant.mw or 0
      if am ~= bm then return am > bm end
      return a.plant.id < b.plant.id
    end)
    local pool = {}
    for k = 1, math.min(M.PICK_FROM, #list) do pool[k] = list[k] end
    local start = #pool > 0 and math.floor(jobs.hash01(town.id .. ':' .. seed .. ':powerrun:' .. source.id .. ':' .. i) * #pool) or 0
    for t = 0, #pool - 1 do
      local x = pool[(start + t) % #pool + 1]
      local plantTown = M.townOf(x.plant)
      local plant = plantTown and M.plantBusiness(x.plant, plantTown)
      if plant then
        local id = source.id == 'coalmine' and ('power_' .. x.plant.id) or ('power_' .. source.id .. '_' .. x.plant.id)
        out[#out + 1] = { id = id, good = source.good, from = town.id, to = plantTown.id, km = x.km,
          powerRun = true, plant = plant, mw = x.plant.mw, fuel = x.plant.fuel, source = source.id }
        break
      end
    end
  end
  table.sort(out, function(a, b) if a.km ~= b.km then return a.km < b.km end return a.id < b.id end)
  return out
end

local ON_FOOT = 'You are on foot. Get back in your car first.'
local NOWHERE = 'There is nowhere to load near you.'

-- The controller's side: the Power runs card, the sources and the plants, the GPS, teleport and loading at a source.
-- Delivery itself is a town job's at a business (core.lua deliver), at the plant.
function M.attach(c)
  local function sampleNow(self) return self.lastSample and self.lastSample.valid and self.lastSample or nil end

  -- A source's place for the card, or nil, how far it is and its key: the one already shown while the truck is near
  -- it, else the one found for the truck's square degree, when it is within REACH_KM.
  function c:powerSource(current, source)
    self.powerKeys = self.powerKeys or {}
    if source.town then
      -- The town the truck is in, loaded at its pickup point; its plants are kept by the town.
      local place = location.valid(current) and self:here()
      local at = place and self:pickupSpot(place)
      if not at then return nil end
      local spot = { name = place.name, kind = source.kind, latitude = at.latitude, longitude = at.longitude, town = place.id }
      return spot, location.distance(current, spot), 'town:' .. place.id .. ':' .. source.id
    end
    local list = self:businesses()
    local keptKey = self.powerKeys[source.id]
    local kept = keptKey and list[keptKey]
    if kept and not kept.none then
      local d = location.distance(current, kept)
      if d and d <= M.KEEP_KM * 1000 then return business.clean(kept), d, keptKey end
    end
    local key = M.cell(current, source.id)
    local found = key and list[key]
    if not found or found.none then self.powerKeys[source.id] = nil; return nil end
    local d = location.distance(current, found)
    if not d or d > M.REACH_KM * 1000 then self.powerKeys[source.id] = nil; return nil end
    self.powerKeys[source.id] = key
    return business.clean(found), d, key
  end

  -- What the HUD should look up for a source: its place for the truck's square degree, while none is known.
  function c:powerSourceWanted(current, source)
    if source.town or self.load or not location.valid(current) then return nil end
    local key, middle = M.cell(current, source.id)
    if not key or self:businesses()[key] then return nil end
    return { key = key, latitude = middle.latitude, longitude = middle.longitude, good = source.id,
      metres = source.searchKm * 1000, widerMetres = source.widerKm * 1000 }
  end

  -- The HUD found the place of a source for a square degree (name percent-encoded, as for a business).
  function c:setMine(key, name, kind, latitude, longitude)
    local source = M.source(tostring(key):match(':([%w_]+)$') or '')
    local wanted = source and self:powerSourceWanted(sampleNow(self), source)
    if not wanted or key ~= wanted.key or kind ~= source.kind then return false end
    local found = business.clean({ name = business.decode(name), kind = kind, latitude = latitude, longitude = longitude })
    local d = found and location.distance(wanted, found)
    if not found or not d or d > (source.widerKm + 10) * 1000 then
      self.diag:event('power_source', 'refused:' .. key, 'W')
      return false
    end
    self:rememberBusiness(key, found)
    self.diag:event('power_source', key)
    return true
  end

  function c:noMine(key)
    local source = M.source(tostring(key):match(':([%w_]+)$') or '')
    local wanted = source and self:powerSourceWanted(sampleNow(self), source)
    if not wanted or key ~= wanted.key then return false end
    self:rememberBusiness(key, { none = true })
    self.diag:event('power_source', 'none:' .. key)
    return true
  end

  -- Whether Earth can be asked for its power plants.
  function c:earthPlants()
    return self.adapter.askPlants ~= nil and self.adapter:canAskPlants() == true
  end

  -- Asks Earth for the plants round each source on the card, once a source and one question at a time, and picks up
  -- the answers (every kind of plant, kept for the last few sources).
  function c:watchPlants()
    local current = sampleNow(self)
    if self.load or not current or not self:earthPlants() then return end
    self.powerPlants = self.powerPlants or {}
    local all = self.powerPlants
    for key, p in pairs(all) do
      if p.ask then
        local answer = self.adapter:takePlants(p.ask)
        if answer then
          if answer.error then
            self.diag:event('power_plants', 'failed:' .. tostring(answer.error), 'W')
            all[key] = { failedAt = self.clock }
          else
            all[key] = { items = answer.items }
            self.diag:event('power_plants', key .. ':' .. #answer.items)
          end
        elseif self.clock - p.at > M.PLANT_RETRY_SECONDS then
          all[key] = nil
        end
        return
      end
    end
    for _, source in ipairs(M.SOURCES) do
      local spot, _, key = self:powerSource(current, source)
      local p = key and all[key]
      local settled = p and (p.items or (p.failedAt and self.clock - p.failedAt < M.PLANT_RETRY_SECONDS))
      if spot and not settled then
        local n = 0
        for _ in pairs(all) do n = n + 1 end
        if n >= 12 then self.powerPlants, all = {}, {} end
        local ask = self.adapter:askPlants(spot, M.PLANT_ASK_KM)
        -- Not sent (Earth's companion server not connected yet): asked again a little later.
        all[key] = ask and { ask = ask, at = self.clock } or { failedAt = self.clock - M.PLANT_RETRY_SECONDS + 5 }
        return
      end
    end
  end

  -- The runs on offer from a source's place now.
  function c:powerRunOffers(source, spot, key)
    local p = self.powerPlants and key and self.powerPlants[key]
    if not spot or not p or not p.items then return {} end
    local town = spot.town and places.get(spot.town) or M.townOf(spot)
    if not town then return {} end
    local progression = self.profile and self.profile.progression
    return M.offers(spot, town, M.cleanPlants(p.items, source.fuels), progression and progression.jobsDone or 0, source)
  end

  function c:atMine(current, spot)
    local d = current and spot and location.distance(current, spot)
    return d ~= nil and d <= business.radius(spot)
  end

  -- Why a power run cannot be loaded at this source's place now, or nil when it can.
  function c:powerRunProblem(current, spot)
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived then return 'Power runs are unavailable right now.' end
    if self.load then return 'Deliver or abandon your job first.' end
    if self.vipRun then return 'Drop your VIP off first.' end
    if self.rockets then return rockets.TAKE_PROBLEM end
    if not spot then return NOWHERE end
    if self.hire then return self:awayText() end
    if self.onFoot then return ON_FOOT end
    if not self:atMine(current, spot) and spot.town then
      return 'Drive to the pickup point in ' .. spot.name .. ' and stop within ' .. business.radius(spot) .. ' m of it to load.'
    end
    if not self:atMine(current, spot) then
      return 'Drive to ' .. spot.name .. ' and stop within ' .. business.radius(spot) .. ' m of the spot to load.'
    end
    if not self.odometer:stopped() then return 'Stop the truck to load.' end
    if self.pendingParts or self.pendingCar or self.pendingTrailerParts or self.pendingTrailer then return 'Settle your garage bill first.' end
    if self.stranded then return 'You teleported without paying for a relocation. Pay in the pop-up, or go back to where you left from.' end
    return nil
  end

  -- The Power runs card: each source's place, how far, and the runs from it with what they pay this truck. runs is
  -- every source's runs together; atSource names the source the truck is stopped at. Not shown while on a job.
  function c:powerRunsView(current)
    if not current or self.load or not self.profile or self.error or self.state ~= 'READY' or not self.arrived then return nil end
    local out = { minKm = M.MIN_KM, maxKm = M.MAX_KM, reachKm = M.REACH_KM, earth = self:earthPlants() or nil,
      lookups = {}, sources = {}, runs = {} }
    for _, source in ipairs(M.SOURCES) do
      local good = goods.get(source.good)
      local wanted = self:powerSourceWanted(current, source)
      if wanted then out.lookups[#out.lookups + 1] = wanted end
      local spot, away, key = self:powerSource(current, source)
      local view = { id = source.id, good = good.name, kind = business.KINDS[source.kind], searching = wanted ~= nil or nil,
        town = source.town or nil }
      if spot then
        local problem = self:powerRunProblem(current, spot)
        view.name, view.latitude, view.longitude = spot.name, spot.latitude, spot.longitude
        view.distanceMetres = away
        view.direction = away and away > 0 and location.compassPoint(location.bearing(current, spot)) or nil
        view.at = self:atMine(current, spot)
        view.gps = self.gpsMine == key or nil
        view.teleportAllowed = not view.at and not source.town and self:mineTripProblem(current, spot) == nil
        view.teleporting = self.booking ~= nil and self.booking.id == 'mine' and self.powerTeleportKey == key
          and self.bookingTeleportAt ~= nil and self.clock - self.bookingTeleportAt < 30 or nil
        local p = self.powerPlants and self.powerPlants[key]
        view.finding = out.earth and not (p and p.items) or nil
        view.runs = 0
        if view.at and not out.atSource then out.atSource, out.problem = source.id, problem end
        for _, job in ipairs(self:powerRunOffers(source, spot, key)) do
          local q, to = self:jobQuote(job), places.get(job.to)
          local road = q.road - (q.baseBonus or 0)
          view.runs = view.runs + 1
          out.runs[#out.runs + 1] = { id = job.id, source = source.id, from = spot.name, good = good.name,
            fluid = good.kind == 'fluid' or nil, plant = job.plant.name, fuel = KIND_NAMES[job.fuel], to = to.name, toId = to.id,
            region = to.region, mw = job.mw, distanceMetres = job.km * 1000, pay = q.pay, units = q.units, kg = q.kg,
            litres = good.kind == 'fluid' and q.units * good.litres or nil, unitKg = good.kg,
            road = road > 1.005 and road or nil,
            basePercent = q.baseBonus and math.floor(q.baseBonus / road * 100 + 0.5) or nil,
            tollTo = q.toll and q.toll.owner or nil, gps = self.gpsPowerRun == job.id or nil,
            allowed = problem == nil and q.units > 0 }
        end
      end
      out.sources[#out.sources + 1] = view
    end
    out.searching = #out.lookups > 0 or nil
    return out
  end

  -- The source and its place for a source id (the coal mine when not given), from where the truck is.
  local function sourceAt(self, sourceId)
    local current = sampleNow(self)
    local source = M.source(sourceId or M.SOURCES[1].id)
    if not current or not source then return nil, nil, nil, current end
    local spot, _, key = self:powerSource(current, source)
    return source, spot, key, current
  end

  -- Sets the GPS to a source's place on the card.
  function c:gpsToMine(sourceId)
    local _, spot, key = sourceAt(self, sourceId)
    if not spot or not self.adapter.setDestination or self.state ~= 'READY' or not self.arrived or self.hire then
      self.gpsFeedback = 'The GPS cannot be set right now.'
      return false
    end
    local ok, why = self.adapter:setDestination(spot, spot.name)
    self.diag:event('gps', ok and ('power_source:' .. key) or tostring(why), ok and 'I' or 'W')
    self.gpsTown, self.gpsContract, self.gpsDepot, self.gpsRun, self.gpsPowerRun = nil, nil, nil, nil, nil
    self.gpsMine = ok and key or nil
    self.gpsPickup, self.vipGpsId = nil, nil
    self.gpsFeedback = ok and ('The GPS is set to ' .. spot.name .. '.')
      or ('Could not set the GPS. Paste ' .. string.format('%.5f, %.5f', spot.latitude, spot.longitude) .. ' into the BeamNG.Earth map instead.')
    return ok == true
  end

  -- Why the truck cannot be teleported to a source's place now, or nil.
  function c:mineTripProblem(current, spot)
    if not spot then return NOWHERE end
    if spot.town then return 'You are in ' .. spot.name .. ': drive to its pickup point.' end
    if not self.adapter.teleport then return 'BeamNG.Earth cannot teleport right now.' end
    if self:atMine(current, spot) then return 'You are there.' end
    if self.booking and self.booking.id == 'mine' then return nil end
    return self:shippingProblem()
  end

  -- Teleport to a source's place: a free relocation to its loading spot, and the teleport there, in one press, so the
  -- player starts the run there (as the fuel depot's Teleport).
  function c:teleportToMine(sourceId)
    local source, spot, key, current = sourceAt(self, sourceId)
    local problem = self:mineTripProblem(current, spot)
    if not problem and self.booking and self.booking.id == 'mine' and self.powerTeleportKey ~= key then
      problem = 'You are already on your way somewhere else.'
    end
    if not problem and not self.booking then
      local town = M.townOf(spot)
      if not self:book({ id = 'mine', name = spot.name, region = town and town.region,
        latitude = spot.latitude, longitude = spot.longitude }, true, true) then problem = self.shippingFeedback end
    end
    if problem then
      self.tradeFeedback = problem
      return false
    end
    -- The card stays on this place while the truck is away.
    self.powerKeys[source.id], self.powerTeleportKey = key, key
    local ok = self:teleportToBooking()
    self.tradeFeedback = ok and ('Off to ' .. spot.name .. '. The terrain takes a few seconds to load.')
      or (self.shippingFeedback or 'BeamNG.Earth did not take the teleport.')
    return ok
  end

  -- A run on offer, by id, with its source's place.
  local function offerById(self, jobId)
    local current = sampleNow(self)
    if not current then return nil end
    for _, source in ipairs(M.SOURCES) do
      local spot, _, key = self:powerSource(current, source)
      for _, j in ipairs(spot and self:powerRunOffers(source, spot, key) or {}) do
        if j.id == jobId then return j, spot, current, key end
      end
    end
    return nil, nil, current
  end

  -- GPS on a run, to check the route before going: the source then the plant as one route where Earth can plan
  -- through stops, else straight to the plant.
  function c:gpsToPowerRun(jobId)
    local job, spot = offerById(self, jobId)
    if not job or not self.adapter.setDestination or self.state ~= 'READY' or not self.arrived or self.hire then
      self.gpsFeedback = 'The GPS cannot be set right now.'
      return false
    end
    local ok, why, both
    if self.adapter.setRoute then
      ok, why = self.adapter:setRoute({ { point = spot, name = spot.name }, { point = job.plant, name = job.plant.name } })
      both = ok
    end
    if not ok then ok, why = self.adapter:setDestination(job.plant, job.plant.name) end
    self.diag:event('gps', ok and ('power_run:' .. job.id .. (both and ':route' or '')) or tostring(why), ok and 'I' or 'W')
    self.gpsTown, self.gpsContract, self.gpsDepot, self.gpsRun, self.gpsMine = nil, nil, nil, nil, nil
    self.gpsPowerRun = ok and job.id or nil
    self.gpsPickup, self.vipGpsId = nil, nil
    self.gpsFeedback = ok and (both and ('The GPS shows the whole run: ' .. spot.name .. ', then ' .. job.plant.name .. '.')
      or ('The GPS is set to ' .. job.plant.name .. '.')) or 'Could not set the GPS.'
    return ok == true
  end

  -- Loads a power run at its source: the truck and its trailer filled with the good, or the share of a full load
  -- picked on the slider (a percentage, 100 when not given) for that share of the pay, the pay locked in, and the GPS
  -- set to the plant.
  function c:takePowerRun(jobId, share)
    share = share or 100
    local job, spot, current, key = offerById(self, jobId)
    local problem = self:powerRunProblem(current, spot)
    if not job and (problem == nil or problem == NOWHERE) then problem = 'That power run is no longer on offer.' end
    local quote = job and not problem and self:jobQuote(job) or nil
    local good = job and goods.get(job.good)
    if quote and quote.units == 0 and good.kind == 'fluid' then
      problem = good.name .. ' needs a tanker: a truck with a fluid tank, or a tanker trailer. Fit a Cargo Load fluid tank with Buy parts on the Garage tab, or buy a tanker.'
    elseif quote and quote.units == 0 then
      problem = 'Not enough cargo space or payload for ' .. good.name:lower() .. ': one unit takes ' .. good.slots
        .. (good.slots == 1 and ' slot' or ' slots') .. ' and ' .. string.format('%g', good.kg) .. ' kg. Fit a cargo box in the parts menu.'
    end
    if problem then
      self.tradeFeedback = problem
      return false
    end
    local full = quote.units
    local units, pay = jobs.share(quote.units, quote.pay, share)
    quote.units, quote.slots, quote.kg, quote.pay = units, units * good.slots, units * good.kg, pay
    self.load = { good = good.id, units = quote.units, slots = quote.slots, kg = quote.kg, pay = quote.pay,
      from = job.from, to = job.to, drivenKm = 0, toll = quote.toll, powerRun = true, business = job.plant }
    self.powerLoadKey = key
    self.powerLoadSpot = { name = spot.name, kind = spot.kind, latitude = spot.latitude, longitude = spot.longitude }
    local inTrailer = trailers.split(units, full, quote.trailerUnits)
    if inTrailer > 0 then self.load.trailerUnits = inTrailer end
    self.abandonArmed, self.gpsMine, self.gpsPowerRun = false, nil, nil
    self:applyWeight()
    self.tradeFeedback = nil
    self:gpsToJob()
    self.diag:event('job_taken', string.format('power run %s %d kg %s -> %s %.0f km for %d', good.id, quote.kg, job.from,
      job.plant.name, job.km, quote.pay))
    self:saveNowOrSoon('your new job')
    return true
  end

  -- Where the power run on board was loaded, for the navigation page's pickup pin; nil when not known.
  function c:powerRunPickup()
    if not (self.load and self.load.powerRun) then return nil end
    local key = self.powerLoadKey
    return key and business.clean(self:businesses()[key] or {}) or self.powerLoadSpot or nil
  end
end

return M
