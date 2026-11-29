local F = {}
function F.copy(value)
  if type(value) ~= 'table' then return value end
  local out = {}
  for k, v in pairs(value) do out[k] = F.copy(v) end
  return out
end
function F.position(lat, lon) return { latitude = lat == nil and 0 or lat, longitude = lon == nil and 0 or lon } end
function F.freightCatalog(tiles, capacity)
  local catalog = require('earthFreight/freightCatalog')
  local reads = {}
  local function read(key) reads[#reads + 1] = key; return tiles[key] end
  return catalog.new({ tiles = tiles, categories = { 'warehouse' } }, read, capacity), reads
end
-- Penrith, where a new game starts, and St Clair, its nearest neighbour in the place list.
F.PENRITH = { latitude = -33.75, longitude = 150.7 }
-- Far-off places to relocate to in tests (the Relocate tab once listed them).
F.PLACES = {
  coroico = { id = 'coroico', name = 'Coroico', region = 'Death Road, Yungas, Bolivia', latitude = -16.1939, longitude = -67.73 },
  bormio = { id = 'bormio', name = 'Bormio', region = 'Stelvio Pass, Italy', latitude = 46.4672, longitude = 10.3701 },
  leh = { id = 'leh', name = 'Leh', region = 'Ladakh, India', latitude = 34.165, longitude = 77.584 },
  penrith = { id = 'penrith', name = 'Penrith', region = 'Sydney, Australia', latitude = -33.75, longitude = 150.7 },
}
F.CONFIG = '/settings/earthFreight/config.json'
function F.config(base) return { base = F.copy(base or F.PENRITH), resumeRadiusMetres = 50 } end
function F.save(generation, lat, lon)
  return {
    schemaVersion = 1, generation = generation or 1, profileId = 'default', base = F.copy(F.PENRITH),
    resume = F.position(lat, lon), progression = { balance = 0, totalDistanceKm = 0 }, vehicle = { model = 'pickup' },
  }
end
-- The HUD pop-up's one showing (core.lua's hintHud) is taken as had, so it writes nothing in the other tests. Its own
-- tests set the file to false: not had yet.
F.HUD_HINT_FILE = '/settings/earthFreight/hudhint.json'
function F.io(files)
  local io = { files = files or {}, writes = 0, directories = 0 }
  if io.files[F.HUD_HINT_FILE] == nil then io.files[F.HUD_HINT_FILE] = { shown = true } end
  io.exists = function(path)
    if io.existsFails then error('permission denied') end
    return io.files[path] ~= nil
  end
  io.read = function(path)
    if io.readFails == path then error('unreadable') end
    return F.copy(io.files[path])
  end
  io.mkdir = function() io.directories = io.directories + 1; return not io.mkdirFails end
  io.remove = function(path) io.files[path] = nil end
  io.write = function(path, data)
    io.writes = io.writes + 1
    if io.writeFails then io.files[path] = 'partial JSON'; return false end
    io.files[path] = F.copy(data)
    if io.writeMismatch then io.files[path].generation = 99 end
    if io.writeRounds then io.files[path].resume.latitude = io.files[path].resume.latitude + 1e-9 end
    if io.readbackFails then io.readFails = path end
    if io.writeReturnsNil then return nil end
    return true
  end
  return io
end
-- Stand-in for Earth: the vehicle position, the GPS destinations set and the teleports asked for.
function F.adapter(pose)
  local a = { pose = pose or F.copy(F.PENRITH), valid = true, vehicle = { id = 1, model = 'pickup' }, gps = {}, teleports = {} }
  function a:invalidate() end
  function a:sample()
    if not self.valid then return { valid = false, reason = self.reason or 'vehicle_required' } end
    return {
      valid = true, latitude = self.pose.latitude, longitude = self.pose.longitude, vehicle = F.copy(self.vehicle),
    }
  end
  function a:setDestination(point, name)
    if self.gpsMissing then return false, 'gps_missing' end
    self.gps[#self.gps + 1] = { latitude = point.latitude, longitude = point.longitude, name = name }
    return true
  end
  -- The road route Earth's GPS planned: routeMetres (a test sets it; nil while planning) when the
  -- last GPS destination is point, else nil and 'other'.
  function a:gpsRouteLength(point)
    local last = self.gps[#self.gps]
    if not last then return nil, 'none' end
    if math.abs(last.latitude - point.latitude) > 1e-6 or math.abs(last.longitude - point.longitude) > 1e-6 then return nil, 'other' end
    if self.routeError then error(self.routeError) end
    if not self.routeMetres then return nil, 'planning' end
    return self.routeMetres
  end
  -- Earth's status bar names: nil unless a test sets them.
  function a:placeNames() return self.names end
  function a:teleport(point, name)
    if self.teleportRefused then return false, 'teleport_refused' end
    self.teleports[#self.teleports + 1] = { latitude = point.latitude, longitude = point.longitude, name = name }
    return true
  end
  return a
end
-- Stand-in for the garage: damage to report, fitted parts and whether the game accepts a respawn.
function F.garage()
  local g = { damage = 0, vehicleId = 1, model = 'pickup', repairs = 0, accepts = true,
    fitted = { engine = 'pickup_engine_v8', intake = 'pickup_intake_stock' },
    values = { pickup_engine_v8 = 4000, pickup_intake_stock = 100, pickup_turbo = 2400, pickup_intake_race = 800,
      pickup_cargo_load_box_m = 600, pickup_cargo_load_box_l = 1500 },
    names = { pickup_cargo_load_box_m = 'Cargo Load Box M', pickup_cargo_load_box_l = 'Cargo Load Box L' },
    carValues = { pickup = 20000, burnside = 3500, sport = 40000 }, parked = {} }
  function g:carValue(model) return self.carValues[model], model end
  function g:enter(id)
    -- Into the trailer and back: the player vehicle becomes that id; the car keeps its parts.
    if self.trailers[id] then
      self.inTrailer = { id = self.vehicleId, model = self.model, fitted = self.fitted }
      self.vehicleId = id
      return true
    end
    if self.inTrailer and id == self.inTrailer.id then
      self.vehicleId, self.inTrailer = id, nil
      return true
    end
    local car = self.parked[id]
    if not car then return false, 'vehicle_gone' end
    self.parked[id] = nil
    self.vehicleId, self.model, self.fitted, self.damage = id, car.model, car.fitted, car.damage
    return true
  end
  function g:inspect(id)
    if id ~= nil and self.trailers[id] then return { id = id, damage = self.trailers[id].damage } end
    if self.unreadable then return nil, 'damage_unavailable' end
    return { id = self.vehicleId, damage = self.damage }
  end
  function g:parts(id)
    if id ~= nil and self.trailers[id] then
      local t = self.trailers[id]
      local names = {}
      for _, part in pairs(t.fitted) do names[part] = self.names[part] or part end
      return { id = id, model = t.model, config = { model = t.model, parts = F.copy(t.fitted) },
        parts = F.copy(t.fitted), values = F.copy(self.values), names = names, name = t.model }
    end
    if self.partsUnreadable then return nil, 'parts_unavailable' end
    local names = {}
    for _, part in pairs(self.fitted) do names[part] = self.names[part] or part end
    return { id = self.vehicleId, model = self.model, config = { model = self.model, parts = F.copy(self.fitted) },
      parts = F.copy(self.fitted), values = F.copy(self.values), names = names,
      value = self.carValues[self.model], name = self.model }
  end
  -- Whether JATO rockets are fitted to the car, or to the trailer with id.
  function g:rockets(id)
    local rockets = require('earthFreight/rockets')
    if id ~= nil and self.trailers[id] then return rockets.inParts(self.trailers[id].fitted) end
    if self.partsUnreadable then return nil end
    return rockets.inParts(self.fitted)
  end
  -- Parts menu stand-in: fits parts for free and respawns, which mends the damage.
  function g:fit(slot, part)
    self.fitted[slot], self.damage = part, 0
  end
  g.spawns = {}
  function g:spawnConfig(model, config)
    if not self.accepts then return false, 'spawn_failed', 'rejected' end
    self.spawns[#self.spawns + 1] = { model = model, config = F.copy(config) }
    if type(config) == 'table' then
      self.model, self.fitted, self.damage = model, F.copy(config.parts), 0
    elseif self.configParts[config] then
      self.model, self.fitted, self.damage = model, F.copy(self.configParts[config]), 0
    elseif self.starter then
      self.model, self.fitted, self.damage = model, F.copy(self.starter), 0
    end
    return true
  end
  -- The game's car list, as garage:configs() gives it, and the parts each .pc file fits.
  g.configList = {
    { model = 'sport', key = 'gt', config = 'vehicles/sport/gt.pc', name = 'Sport GT', value = 40000, type = 'Car', source = 'BeamNG - Official' },
    { model = 'pickup', key = 'd15', config = 'vehicles/pickup/d15.pc', name = 'Pickup D15', value = 20000, type = 'Truck', source = 'BeamNG - Official' },
    { model = 'boxutility', key = 'earth_freight_trailer_boxes', config = 'vehicles/boxutility/earth_freight_trailer_boxes.pc', name = 'Cargo Boxes XL', value = 5000, type = 'Trailer', source = 'Mod' },
    { model = 'flatbed', key = 'logs', config = 'vehicles/flatbed/logs.pc', name = 'Log trailer', value = 4000, type = 'Trailer', source = 'BeamNG - Official' },
    { model = 'modcar', key = 'x', config = 'vehicles/modcar/x.pc', name = 'Mod car', value = 1000, type = 'Car', source = 'Mod' },
    { model = 'boxutility', key = 'earth_freight_trailer_fluid', config = 'vehicles/boxutility/earth_freight_trailer_fluid.pc', name = 'Fluid Tanks XL', value = 30000, type = 'Trailer' },
    { model = 'tanker', key = 'fuel', config = 'vehicles/tanker/fuel.pc', name = 'Fuel tanker', value = 3000, type = 'Trailer', source = 'BeamNG - Official' },
  }
  -- Trailers: spawnTrailer puts one behind the car with an id from 500; storage is its containers.
  g.trailers, g.nextTrailerId, g.removed = {}, 500, {}
  g.storage = { { kind = 'parcel', capacity = 100 } }
  function g:spawnTrailer(model, config)
    if self.trailerFails then return nil, 'spawn_failed' end
    local id = self.nextTrailerId
    self.nextTrailerId = id + 1
    self.trailers[id] = { model = model, config = config, damage = 0,
      fitted = type(config) == 'table' and F.copy(config.parts) or { deck = 'flatbed_deck' } }
    return id
  end
  function g:exists(id) return self.trailers[id] ~= nil end
  function g:removeVehicle(id) self.trailers[id] = nil; self.removed[#self.removed + 1] = id; return true end
  function g:cargoStorage() return F.copy(self.storage) end
  g.configParts = { ['vehicles/sport/gt.pc'] = { engine = 'sport_engine' }, ['vehicles/pickup/d15.pc'] = { engine = 'pickup_engine_v8' } }
  function g:configs() return self.configList end
  g.wears = {}
  function g:wear(km, look) self.wears[#self.wears + 1] = { km = km, look = look, model = self.model }; return true end
  -- Walking mode: getOut puts the player on foot, carAway metres from the car, in unicycle 99;
  -- towHere brings the car to them (resetting it when towResets) and puts them back in.
  g.carAway, g.tows, g.walkerId = 0, 0, 99
  function g:isWalker(id) return id == self.walkerId end
  function g:onFoot() return self.walking == true end
  function g:getOut()
    if self.noWalking then return false, 'walk_unavailable' end
    self.walking = true
    return true
  end
  function g:carDistance() return self.walking and self.carAway or nil end
  -- Traffic: keepParked takes the car out of the game's traffic while on foot; releaseParked gives it back.
  g.parked, g.unparked = {}, 0
  function g:keepParked(id) self.parked[#self.parked + 1] = id; return true end
  function g:releaseParked() self.unparked = self.unparked + 1; return true end
  function g:towHere(id)
    if self.towFails then return false, 'tow_failed', 'rejected' end
    self.tows, self.walking, self.carAway = self.tows + 1, false, 0
    if self.towResets then self.damage = 0 end
    return true
  end
  -- The recovery menu's teleport to the last road: moves the car back to the road it was on.
  g.roadTrips = 0
  function g:toRoad()
    if self.noRoad then return false, 'road_unavailable' end
    self.roadTrips = self.roadTrips + 1
    return true
  end
  g.partsMenus = 0
  function g:openPartsMenu() self.partsMenus = self.partsMenus + 1; return true end
  -- Respawns the player vehicle (or the vehicle with id) with config: a parts table, or a .pc path,
  -- which puts a trailer back to the deck it spawns with.
  g.trailerRepairs = 0
  function g:repair(config, id)
    if not self.accepts then return false, 'repair_failed', 'rejected' end
    local target = id or self.vehicleId
    if self.trailers[target] then
      if type(config) == 'table' then self.trailers[target].fitted = F.copy(config.parts)
      elseif type(config) == 'string' then self.trailers[target].fitted = { deck = 'flatbed_deck' } end
      self.trailers[target].damage = 0 -- a respawn leaves it as new
      self.trailerRepairs = self.trailerRepairs + 1
      return true
    end
    self.repairs, self.damage = self.repairs + 1, 0
    if config then self.fitted = F.copy(config.parts) end
    return true
  end
  return g
end
-- Stand-in for the puncture maker: counts bursts; tests set whether the car is off road.
function F.punctures()
  local p = { bursts = 0, off = false, checks = 0 }
  function p:burst()
    if self.fails then return false, 'burst_failed', 'rejected' end
    self.bursts = self.bursts + 1
    return true
  end
  function p:offRoad() self.checks = self.checks + 1; return self.off end
  return p
end
-- Stand-in for the cargo weight: records each weight set and each ask for the tanks' size. Tests
-- answer through the controller's tanksRead, as the car would.
function F.cargo()
  local c = { weights = {}, tankReads = 0 }
  function c:setWeight(kg, parts, fluid) self.weights[#self.weights + 1] = { kg = kg, parts = F.copy(parts), fluid = F.copy(fluid) }; return true end
  c.trailerWeights = {}
  function c:setWeightOn(id, kg, parts, fluid, hitchShare) self.trailerWeights[#self.trailerWeights + 1] = { id = id, kg = kg, fluid = F.copy(fluid), hitchShare = hitchShare }; return true end
  function c:readTanks() self.tankReads = self.tankReads + 1; return true end
  return c
end
-- Stand-in for the fuel tank: records reads and sets. Tests answer through the controller's
-- fuelReading and fuelSet, as the car would.
function F.fuel()
  local f = { reads = 0, sets = {} }
  function f:read() self.reads = self.reads + 1; return true end
  function f:set(litres, serial) self.sets[#self.sets + 1] = { litres = litres, serial = serial }; return true end
  -- The pump the car stands at (set f.pump), and the game's freeroam gas stations setting.
  function f:pumpNear() return self.pump end
  function f:showStations() self.shown = (self.shown or 0) + 1; return true end
  return f
end
-- Stand-in for the helicopter's game side: the player's vehicle stands at player, ground metres up.
function F.aircraft()
  local a = { player = { x = 0, y = 0, z = 0 }, ground = 0 }
  function a:where(id) if id == nil then return F.copy(self.player) end return nil end
  function a:height(id) if id == nil then return self.ground end return nil end
  return a
end
function F.controller(options)
  local Core = require('earthFreight/core')
  options = options or {}
  local io = options.io or F.io({ [F.CONFIG] = F.config(options.base) })
  local adapter = options.adapter or F.adapter()
  local garage = options.garage or F.garage()
  local cargo = options.cargo or F.cargo()
  local fuel = options.fuel or F.fuel()
  local events, logs = {}, {}
  local c = Core.new({ io = io, adapter = adapter, garage = garage, paused = options.paused, random = options.random,
    punctures = options.punctures, cargo = cargo, fuel = fuel, aircraft = options.aircraft,
    streetView = options.streetView, openUrl = options.openUrl, multiplayer = options.multiplayer,
    nametagsOff = options.nametagsOff, pickupWorld = options.pickupWorld, layout = options.layout, layouts = options.layouts,
    freightScene = options.freightScene, freightCatalog = options.freightCatalog,
    trialWorld = options.trialWorld,
    trigger = function(name, view) events[#events + 1] = { name = name, data = F.copy(view) } end,
    log = function(level, tag, message) logs[#logs + 1] = message end })
  -- Damage set in a test is a crash, not the car settling after a spawn: no settle time unless asked for.
  c.settleOff = not options.settle
  return c, io, adapter, garage, cargo, fuel, logs
end
-- Puts a job on every board, first: a good from wherever the board is to the place given. Returns its id.
function F.offer(c, to, good)
  local jobs = require('earthFreight/jobs')
  local board = c.board
  c.board = function(self, place)
    local list = board(self, place)
    if place.id ~= to.id then
      table.insert(list, 1, { id = good .. '_' .. to.id, good = good, from = place.id, to = to.id, km = jobs.roadKm(place, to) })
    end
    return list
  end
  return good .. '_' .. to.id
end
function F.advance(c, seconds)
  for _ = 1, math.ceil(seconds * 10) do c:tick(0.1) end
end
-- Drives from where the adapter is to a point in steps of at most 100 m at 50 m/s, then stops.
function F.drive(c, a, to)
  local location = require('earthFreight/location')
  local left = location.distance(a.pose, to)
  while left > 100 do
    a.pose = location.destination(a.pose, location.bearing(a.pose, to), 100)
    c:tick(2)
    left = location.distance(a.pose, to)
  end
  a.pose = F.copy(to); c:tick(2)
  c:tick(0.6); c:tick(0.6)
end
-- Stand-in for a time trial's game side (timeTrial/world.lua): a flat world around a point, the car where a test puts
-- it (game metres: x east, y north), what was set down, held still and drawn.
function F.trialWorld(lat0, lon0)
  local geoMod = require('earthFreight/timeTrial/geo')
  local frame = geoMod.flatFrame(lat0, lon0, 0)
  local w = { carNow = nil, placed = 0, frozen = false, draws = 0, gpsSet = {}, epoch = 0, ready = true }
  w.geo = {
    toGame = function(lat, lon, alt) local x, y, z = frame.toGame(lat, lon, alt); return { x = x, y = y, z = z } end,
    toGeo = function(p) return frame.toGeo(p.x, p.y, p.z) end,
    originEpoch = function() return w.epoch end,
    ready = function() return w.ready end,
    rebasing = function() return false end,
    onRebased = function() w.epoch = w.epoch + 1 end,
    headingToGame = function(lat, lon, alt, heading)
      local r = math.rad(heading or 0)
      return { x = math.sin(r), y = math.cos(r), z = 0 }
    end,
  }
  -- The car at a route point (lat, lon, alt), stopped unless speed is given.
  function w:at(point, speed)
    self.carNow = { id = 1, pos = self.geo.toGame(point.lat, point.lon, point.alt), speed = speed or 0, dir = { x = 0, y = 1 } }
  end
  function w:car() return self.carNow end
  function w:placeAtStart() self.placed = self.placed + 1; return true end
  function w:freeze(on) self.frozen = on and true or false end
  function w:refreeze() end
  function w:draw() self.draws = self.draws + 1 end
  function w:gps(point) self.gpsSet[#self.gpsSet + 1] = point or false end
  return w
end
return F
