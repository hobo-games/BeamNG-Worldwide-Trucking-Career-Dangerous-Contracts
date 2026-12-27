-- The Earth Freight controller: ties the Earth position, the save, the garage, the places and the
-- job boards together, and builds the HUD's state. The garage side lives in workshop.lua.
local location = require('earthFreight/location')
local config = require('earthFreight/config')
local persistence = require('earthFreight/persistence')
local modswap = require('earthFreight/modswap')
local diagnostics = require('earthFreight/diagnostics')
local browser = require('earthFreight/browser')
local hud = require('earthFreight/hud')
local earthAdapter = require('earthFreight/earthAdapter')
local garage = require('earthFreight/garage')
local pricing = require('earthFreight/pricing')
local crashCover = require('earthFreight/crashCover')
local odometer = require('earthFreight/odometer')
local places = require('earthFreight/places')
local goods = require('earthFreight/goods')
local jobs = require('earthFreight/jobs')
local cargo = require('earthFreight/cargo')
local fuel = require('earthFreight/fuel')
local workshop = require('earthFreight/workshop')
local camera = require('earthFreight/camera')
local shipping = require('earthFreight/shipping')
local contracts = require('earthFreight/contracts')
local beacons = require('earthFreight/beacons')
local flights = require('earthFreight/flights')
local aircraft = require('earthFreight/aircraft')
local trailers = require('earthFreight/trailers')
local home = require('earthFreight/home')
local fleet = require('earthFreight/fleet')
local streetView = require('earthFreight/streetView')
local business = require('earthFreight/business')
local multiplayer = require('earthFreight/multiplayer')
local rockets = require('earthFreight/rockets')
local mayday = require('earthFreight/mayday')
local magnate = require('earthFreight/magnate')
local fuelruns = require('earthFreight/fuelruns')
local thief = require('earthFreight/thief')
local thiefCar = require('earthFreight/thiefCar')
local trialWorld = require('earthFreight/trialWorld')
local raiderCar = require('earthFreight/raiderCar')
local emp = require('earthFreight/emp')
local roadRobber = require('earthFreight/roadRobber')
local menuPick = require('earthFreight/menuPick')
local adminRobber = require('earthFreight/adminRobber')
local heli = require('earthFreight/heli')
local pickupLogic = { town = require('earthFreight/pickups'), freight = require('earthFreight/freightDepots') }
local pickupWorld = require('earthFreight/pickupWorld')
local freightEntrance = require('earthFreight/freightEntrance')
local freightCatalog = require('earthFreight/freightCatalog')
local roadLengths = require('earthFreight/roadLengths')
local M = {}
-- How often the champion plates are checked on everyone's cars online (showPlates).
M.PLATES_SECONDS = 3
-- Money a new game starts with.
local STARTING_MONEY = 6000 -- the radiator the starter car needs, fuel, and room for a few cargo boxes
local MAX_BALANCE = 9007199254740991
-- How often the game's name tags are checked and turned off again (watchNametags).
local NAMETAGS_EVERY_SECONDS = 2
M.STARTING_MONEY = STARTING_MONEY
-- What the game's traffic police take when they catch the player, for a ticket or an arrest.
local POLICE_FINE = 200
M.POLICE_FINE = POLICE_FINE
M.STARTER_MODEL, M.STARTER_CONFIG = workshop.STARTER_MODEL, workshop.STARTER_CONFIG
-- How many places the nearby list shows.
local NEARBY_COUNT = 6
-- How long the HUD shows a delivery, a cancelled job or a crash.
local FLASH_SECONDS = 8
-- After Teleport there, the button waits this long for Earth to load the terrain and place the car.
local TELEPORT_WAIT_SECONDS = 30
-- After a booked relocation lands, BeamNG.Earth can still read the car somewhere else for a moment
-- (back where it left, or off a little) before it settles. For this long, any jump that ends near the
-- booked place is that settling, not a teleport, and being near it frees a player stranded meanwhile.
M.LANDING_GRACE_SECONDS = 120
-- After a teleport by the big map, the pop-up waits this long for the car to stop moving about before Pay works,
-- as Earth can read the car somewhere on the way while the terrain loads.
M.PAY_WAIT_SECONDS = 3
-- On foot this far from the car after a teleport, the player is taken back to it.
M.FOOT_FAR_METRES = 2000
-- A job's weight goes back on the truck this long after the player gets back in from walking.
M.LOAD_AFTER_SECONDS = 2
-- After a delivery, a purchase, a repair or a relocation, the game saves itself once the car has
-- been stopped this long and nothing else is going on.
local AUTOSAVE_SECONDS = 3
-- Every this many seconds of play with something new to keep (distance driven, money earned or spent, a new
-- name), the game also saves itself, in the same way: at the next stop, never while driving.
local TIMED_SAVE_SECONDS = 5 * 60
-- Whether the Street View window was on, so it starts again with the game.
local STREET_VIEW_FILE = '/settings/earthFreight/streetview.json'
-- The real businesses found for towns, so each town is only looked up once (see business.lua).
local BUSINESS_FILE = '/settings/earthFreight/businesses.json'
-- The road lengths measured between towns by Earth's GPS (see roadLengths.lua).
local ROADS_FILE = '/settings/earthFreight/roads.json'
-- Time Trials ghosts kept on this PC: the player's fastest path on each track, and which ghost they race.
local GHOSTS_FILE = '/settings/earthFreight/ghosts.json'
M.GHOSTS_FILE = GHOSTS_FILE
M.DEPOT_LOADS_FILE = '/settings/earthFreight/depotloads.json'
M.ROADS_FILE = ROADS_FILE
M.AUTOSAVE_SECONDS, M.TIMED_SAVE_SECONDS = AUTOSAVE_SECONDS, TIMED_SAVE_SECONDS
local dollars = pricing.dollars

local labels = {
  CONFIG_REQUIRED = 'BASE CONFIGURATION REQUIRED', EARTH_UNAVAILABLE = 'EARTH UNAVAILABLE',
  READY = 'READY', ERROR = 'FREIGHT PAUSED',
}
-- What the HUD asks of the player until they reach the resume point. A new game with no start yet
-- asks them to choose one: anywhere on Earth they teleport to, then Start here.
local goMessages = {
  resume = 'Press Teleport there to carry on, or copy these coordinates into the BeamNG.Earth map.',
  start = 'Press Teleport there to go back to your start, or teleport anywhere in the BeamNG.Earth map and press Start here.'
    .. ' You get your starter car when you start.',
  choose = 'Open the BeamNG.Earth map, find anywhere on Earth, such as your home town, and teleport there.'
    .. ' Then press Start here. You get your starter car there.',
}
local messages = {
  earth_missing = 'Enable BeamNG.Earth to continue.',
  earth_starting = 'Waiting for BeamNG.Earth to finish starting.',
  earth_level_required = 'Load the BeamNG.Earth Freeroam level to continue.',
  earth_interface_error = 'Earth information is unavailable. Load the level again when Earth is ready.',
  vehicle_required = 'Enter an active vehicle to continue.',
  position_invalid = 'Waiting for a valid geographic position.',
}
-- What the player sees for each problem that pauses Earth Freight.
local errorMessages = {
  newer_version = 'Your save was made by a newer version of Worldwide Trucking Career. Update the mod to keep playing.',
  storage_unavailable = 'Worldwide Trucking Career could not open its save folder. Load the level again to try again.',
  mp_waiting = 'Getting your trucking career from the server. This takes a few seconds.',
  -- While waiting, when the career is slow or can't be kept (multiplayer.lua's waitingProblem).
  mp_slow = 'Still waiting for your trucking career from the server. Asking it again.',
  mp_lost = 'The server never sent your trucking career. Leave the server and join again. Nothing you saved is lost.',
  mp_write_failed = 'Your career came from the server but could not be written to this PC, so the copy here is kept as it'
    .. ' was. Trying again.',
  mp_bad_save = 'The server sent a career this version of Worldwide Trucking Career can\'t read, so the copy on this PC is'
    .. ' kept as it was. Update the mod, then join again.',
  internal_error = 'Worldwide Trucking Career hit a problem and paused. Load the level again to carry on from your last save.'
    .. ' What went wrong is in beamng.log: search it for internal_error.',
}
local loadMessages = {
  loaded = 'Loaded your last save.',
  missing = 'No save yet. Press Save to keep your progress.',
  unreadable = 'Your save file could not be read, so this is a fresh start. Saving will replace it.',
  -- With a backup to go back to (persistence.lua's backups).
  unreadable_backup = 'Your save file could not be read. Restore a backup on the start page, or carry on with a fresh'
    .. ' start: saving will replace the unreadable file.',
}

-- How much of a good, as the player reads it: '20 parts', or '400 L of water' for a fluid.
local function amount(good, units)
  if good.kind == 'fluid' then return require('earthFreight/measurements').litres(units * good.litres) .. ' of ' .. good.name:lower() end
  return units .. ' ' .. good.name:lower()
end

-- A start this far from every town is called "your start", not after a town far away.
local START_TOWN_METRES = 20000
-- Farther than this from every town, the HUD says you are far from any town.
local WHERE_NEAR_METRES = 50000

-- The name of the town at a point, or of the nearest one close enough; nil when there is none.
local function townName(point)
  if not location.valid(point) then return nil end
  places.ensure(point)
  local here = places.at(point)
  if not here then
    local nearest = places.nearest(point, 1)[1]
    here = nearest and nearest.metres <= START_TOWN_METRES and nearest.place or nil
  end
  return here and here.name or nil
end

local function copy(value)
  if type(value) ~= 'table' then return value end
  local out = {}
  for k, v in pairs(value) do out[k] = copy(v) end
  return out
end

-- Controller dependencies permit deterministic headless tests. No game globals below this factory.
function M.new(deps)
  -- Required here, not at the top: M.new is at LuaJIT's limit of 60 outside locals.
  local distanceUnits = require('earthFreight/distanceUnits')
  local c = {
    state = 'CONFIG_REQUIRED', clock = 0, sessionVerified = false,
    diag = diagnostics.new(deps.log), adapter = deps.adapter,
    store = persistence.new(deps.io, nil, deps.now), ui = hud.new(deps.trigger),
    feedback = 'Not saved this session.', garage = deps.garage,
    paused = deps.paused or function() return false end,
    random = deps.random or math.random,
    -- Wall-clock seconds, which the paid-shipping offers rotate by.
    now = deps.now or os.time,
    -- Adds the load's weight to the car, and reads and sets its fuel; without them the load has no
    -- weight and there is no Refuel.
    cargo = deps.cargo, fuelTank = deps.fuel,
    -- Reads where the hired helicopter is and how high; without it there are no heli flights.
    aircraft = deps.aircraft,
    -- The base thief's car (thiefCar.lua); without it a thief can't be chased.
    thiefCar = deps.thiefCar,
    -- The special delivery's Raider cars (raiderCar.lua); without them there are no Raiders.
    raiderCar = deps.raiderCar,
    -- Finds the road nearest a town's pickup point (pickupWorld.lua); without it each town's pickup
    -- point stays at the town's own point.
    pickupWorld = deps.pickupWorld,
    townSite = deps.freightScene and deps.freightScene.townSite,
    odometer = odometer.new(),
    -- Sends game UI events, such as the pop-ups that show over the game's own menus.
    trigger = deps.trigger,
    -- The game's camera: whether it is the free camera, which one the car is on, and back to one of
    -- the car's own (camera.lua). Without it the camera is left as the parts menu or a teleport leaves it.
    camera = deps.camera,
    -- The Street View window's little web server, and how a web page is opened in the player's
    -- browser; without them there is no Street View button.
    streetView = deps.streetView, openUrl = deps.openUrl,
    -- Turns the game's multiplayer name tags off; returns true when they were on (see watchNametags).
    nametagsOff = deps.nametagsOff,
    -- The name of the HUD layout the game has up now, or nil.
    layout = deps.layout,
    -- The game's HUD layouts: the one that's up (current) and adding the HUD to it (add); without them the player is
    -- given the steps to add the HUD themselves.
    layouts = deps.layouts,
    -- The game side of a time trial run; without it there are no Time Trials (none while they are being rebuilt).
    trialWorld = deps.trialWorld,
    owedDamage = 0, refuelSerial = 0,
  }
  workshop.attach(c)
  crashCover.attach(c)
  require('earthFreight/policyStartup').attach(c)
  camera.attach(c, deps.io)
  flights.attach(c)
  trailers.attach(c)
  home.attach(c)
  require('earthFreight/depotController').attach(c)
  fleet.attach(c)
  require('earthFreight/worldTour').attach(c)
  require('earthFreight/lootDrops').attach(c)
  require('earthFreight/carYard').attach(c)
  fuelruns.attach(c)
  -- (Required where used, not as a local: the controller already sees as many locals as Lua allows.)
  require('earthFreight/powerruns').attach(c)
  -- VIP Race Transit (vipRuns.lua). Required here: this function is at Lua's limit of upvalues.
  require('earthFreight/vipRuns').attach(c)
  thief.attach(c)
  emp.attach(c)
  roadRobber.attach(c)
  adminRobber.attach(c)
  pickupLogic.town.attach(c)
  if deps.freightScene then
    c.freight = pickupLogic.freight.new(c.adapter, deps.freightScene, function(event, text) c.diag:event(event, text) end,
      deps.freightCatalog, function(stop) return c:pickupSpot(stop) end)
  end
  contracts.desertRun.attach(c)

  function c:transition(nextState, reason)
    if self.state == nextState and self.reason == reason then return end
    self.state, self.reason = nextState, reason
    self.diag:event('state', nextState .. ':' .. tostring(reason or ''))
  end

  -- A saved job is kept only when its good and both its towns are known to this version, and an
  -- off-road drop's spot is a real position, and a dangerous contract's section is known. A
  -- contract's finish is taken from its section, so a road moved since the save finishes in its new place.
  local function knownLoad(l)
    if type(l) ~= 'table' or not l.pay or not goods.get(l.good) then return nil end
    if l.drop ~= nil and not location.valid(l.drop) then return nil end
    if l.contract ~= nil and not contracts.get(l.contract) then return nil end
    if l.pickup ~= nil and not location.valid(l.pickup) then return nil end
    if l.origin and l.destination then return copy(l) end
    local directFreight = l.freight and l.pickup and l.business and not l.drop
    if directFreight then
      -- Recover the town references for accounting from the saved endpoints, even on a cold start.
      if not places.get(l.from) then places.nearest(l.pickup, 1) end
      if not places.get(l.to) then places.nearest(l.business, 1) end
    end
    if not places.get(l.from) or not places.get(l.to) then return nil end
    local out = copy(l)
    out.paid = nil
    if l.contract ~= nil then out.drop = location.copy(contracts.get(l.contract).finish) end
    -- Only a town's optional business lookup is limited to the area around its town pin.
    if l.business ~= nil and not directFreight then
      out.business = not l.drop and business.clean(l.business, places.get(l.to)) or nil
    end
    return out
  end

  -- The recent deliveries from a save, as jobs.lua keeps them: { ['place:good'] = { drop, at } }.
  local function needsFrom(list)
    local out = {}
    for _, n in ipairs(list or {}) do out[n.place .. ':' .. n.good] = { drop = n.drop, at = n.at } end
    return out
  end

  function c:reload()
    self:policyRelease()
    self:resetCameraMemory()
    if self.freight then self.freight:clear() end
    self:clearDepotFleet()
    if self.depot then self.depot:clear() end
    self.freightGpsPending = nil
    self.browsing, self.nearbySnapshot, self.cachedCompass, self.nearestPickup = nil, nil, nil, nil
    self.freightBoards, self.freightOrigin, self.pendingFreightTake, self.freightRoadFailures = {}, nil, nil, {}
    self.freightOriginSelected = nil
    self.nearbyBusinessPins, self.previousNearbyBusinessPins = nil, nil
    self.adapter:invalidate()
    self.odometer:reset()
    self.sessionVerified, self.lastSample, self.error = false, nil, nil
    self.quote, self.repairFeedback = nil, nil
    self.partsFeedback, self.carFeedback, self.tradeFeedback, self.fuelFeedback = nil, nil, nil, nil
    self.vehicleProvided, self.arrivingModel, self.arrivingValue, self.arrived = false, nil, nil, false
    self.arrivingName, self.arrivingConfigFile, self.arrivingParts, self.recentArrival = nil, nil, nil, nil
    self.newGameArmed, self.flash, self.refunded = false, nil, nil
    self.teleportAskedAt, self.teleportFeedback, self.contractTeleportAt, self.bookingTeleportAt = nil, nil, nil, nil
    -- Shipping booked and not yet used, and where an unbooked teleport left from. Neither is saved:
    -- Save waits until both are settled.
    self.roadsideLanding=nil
    self.tourSnap = nil
    self.booking, self.stranded, self.shippingFeedback, self.lastDriven, self.landing = nil, nil, nil, nil, nil
    self.fuel, self.fuelReadAt, self.refuelPending, self.appliedWeight, self.tankReading = nil, nil, nil, nil, nil
    self.pump, self.pumpBill = nil, nil
    self.ourRespawn, self.rawDamage = nil, nil
    self.rockets, self.rocketsOnCar, self.rocketsCheckedAt = nil, nil, nil
    self.autoSave, self.gpsTown, self.gpsContract, self.gpsFeedback = nil, nil, nil, nil; self.gpsJob = nil
    self.configuration, self.configError = config.load(deps.io)
    self:configurePolicy()
    self.diag:event('configuration', self.configuration and 'loaded' or self.configError, self.configuration and 'I' or 'W')
    -- A trailer still in the world from before is taken away: the save says where it is.
    if self.trailerOut and self.garage and self.garage.removeVehicle then self.garage:removeVehicle(self.trailerOut.id) end
    for _, el in ipairs(self.train or {}) do
      if self.garage and self.garage.removeVehicle then self.garage:removeVehicle(el.out.id) end
    end
    -- On a BeamMP server the career is the server's, kept apart from the single-player one (multiplayer.lua).
    -- The session lasts until the level ends, so a reload in it (such as New game) keeps talking to the same server.
    local mp = deps.multiplayer
    if not (mp and mp.inSession()) then
      self.mp = nil
    elseif not self.mp then
      mp.listen(function(event, data) self:multiplayerEvent(event, data) end)
      self.mpGame = mp
      self.mp = multiplayer.new({ send = mp.send, encode = mp.encode, decode = mp.decode, io = deps.io, now = deps.now })
      self.mp:start(self.clock)
      self.diag:event('multiplayer', 'asking the server for the career')
    end
    self.store = self.mp and multiplayer.store(self.mp, deps.io, deps.now) or persistence.new(deps.io, nil, deps.now)
    self.restoreArmed = nil
    self.profile, self.loadStatus = self.store:load()
    -- The trailers owned: one saved out comes back behind the car once it is back (watchTrailer). The
    -- others are parked (Your trailers); an older save kept one as spareTrailer.
    self.trailer = self.profile and trailers.clean(self.profile.trailer) or nil
    self.depotActiveCarId = self.profile and self.profile.vehicle and self.profile.vehicle.assetId
    self.depotActiveCarBay = self.profile and self.profile.vehicle and self.profile.vehicle.parking
    self.depotParkingSerial, self.depotVehicleSwitch = 0, nil
    self.spareTrailers = {}
    for _, raw in ipairs(self.profile and self.profile.spareTrailers or { self.profile and self.profile.spareTrailer }) do
      local t = trailers.clean(raw)
      if t then self.spareTrailers[#self.spareTrailers + 1] = t end
    end
    self.trailerOut, self.trailerRestored, self.foreignTrailer, self.trailersOpen = nil, nil, nil, false
    self.trailerReturning, self.recoveredAt, self.recoverUntil, self.recoverFeedback = nil, nil, nil, nil
    self.trailerFeedback, self.storeArmed, self.sellArmed, self.spareSellArmed = nil, false, false, nil
    self.pendingTrailerParts, self.pendingTrailer, self.trailerPick, self.truckBack = nil, nil, nil, nil
    -- The road train behind the lead trailer comes back behind it once it is out and hitched.
    self.train, self.trainComing = {}, nil
    self.depotConnections, self.depotLastCoupling, self.depotLastCouplingRejection = nil, nil, nil
    for _, raw in ipairs(self.profile and self.profile.train or {}) do
      local t = trailers.clean(raw)
      if t then self.trainComing = self.trainComing or {}; self.trainComing[#self.trainComing + 1] = t end
    end
    self.extraTrailerSlot = self.profile and self.profile.extraTrailerSlot or nil
    -- The home owned; like money, a home bought since the last Save is not kept.
    self.property = self.profile and copy(self.profile.property) or nil
    self.depotGps,self.consumption=nil,nil
    self.infrastructure = self.profile and copy(self.profile.infrastructure) or nil
    self:resolveInfrastructure()
    -- Your cars: the parked ones (a car kept at a base or corp yard before Your cars is one of them now).
    self.storedCars = self.profile and copy(self.profile.storedCars) or {}
    -- A save from before crash cover kept the old, unpaid repair bills with its cars: written off once (crashCover.lua).
    if self.profile and not self:policyActive() and crashCover.ON and self.profile.progression.damageRules ~= crashCover.DAMAGE_RULES then
      if type(self.profile.vehicle) == 'table' then self.profile.vehicle.damage = nil end
      for _, car in ipairs(self.storedCars) do car.damage = nil end
    end
    self:refreshDepotParking()
    self.carCards, self.fleetFeedback = nil, nil
    self.extraCarSlot = self.profile and self.profile.extraCarSlot or nil
    -- Robbers and thieves switched off on the Route tab: single player only (roadRobber.lua's robbersOff).
    self.robbersOffSaved = self.profile and self.profile.robbersOff or nil
    -- The play counted towards the hourly base thief (thief.lua).
    self.thiefClock = self.profile and copy(self.profile.thiefClock) or nil
    -- A Raider's EMP message still open (desertRun.lua): shown again after a reload.
    self.raiderCaught = self.profile and copy(self.profile.raiderCaught) or nil
    self.desertDone = self.profile and copy(self.profile.desertDone) or nil
    -- When the desert's dangerous contract was last delivered (special.lua's RUNS_PER_DAY).
    self.specialRuns = self.profile and copy(self.profile.specialRuns) or nil
    -- On a server, the corp the player is a member of (its yard keeps their second trailer).
    self.corp = self.profile and copy(self.profile.corp) or nil
    self.homeFeedback, self.homeCard, self.corpSeen, self.leaveArmed, self.corpAskedAt = nil, nil, nil, nil, nil
    -- A trailer stored before trailers had a place (the garage that went everywhere) is at the base,
    -- or the depot without one.
    self:placeStoredTrailers()
    -- A paid-shipping offer the player shipped in on, paid back by their first delivery near it.
    self.offer = self.profile and copy(self.profile.offer) or nil
    -- The saved load's places are near where the player left off.
    if self.profile then places.ensure(self.profile.resume) end
    self.diag:event('save_loaded_or_rejected', self.loadStatus, self.profile and 'I' or 'W')
    self.feedback = loadMessages[self.loadStatus] or ''
    if self.loadStatus == 'unreadable' and self:restoreAllowed() then self.feedback = loadMessages.unreadable_backup end
    if self.mp and self.mp.state == 'server' then
      self.feedback = self.loadStatus == 'loaded' and 'Loaded your career from this server.'
        or self.loadStatus == 'missing' and 'A new career on this server. Every Save is kept on the server.' or self.feedback
      if self.loadStatus == 'missing' and self.mp.carriedTour then
        self.feedback = self.feedback .. ' Your World Tour carries on from last season.'
      end
      -- Saves made on this PC that never reached the server were kept, and are being sent to it.
      local recovered = self.mp.recovered
      if recovered and self.loadStatus == 'loaded' then
        self.feedback = 'Your last saves never reached the server, so they were kept on this PC and sent to it now: '
          .. pricing.dollars(recovered.balance) .. '.'
        self.diag:event('multiplayer_unsent_kept', tostring(recovered.balance), 'W')
      end
      self.mp.recovered = nil
    elseif self.mp and self.mp.state == 'local' then
      self.feedback = 'This server does not keep trucking careers, so your career here is saved on your PC,'
        .. ' apart from your single-player one. ' .. self.feedback
    end
    if not self.profile and not loadMessages[self.loadStatus] then self.error = self.loadStatus end
    self.load = self.profile and knownLoad(self.profile.load) or nil
    self.needs = needsFrom(self.profile and self.profile.needs)
    self.abandonArmed, self.insuranceArmed, self.insurancePending, self.insuredUntil = false, false, nil, nil
    self.towArmed, self.towedAt = false, nil
    -- A heli hire is not saved: the saved car comes back on arrival. A beacon found and not yet
    -- picked up is, by Save, like money.
    self.hire, self.heliArmed, self.backArmed, self.heliFeedback = nil, false, false, nil
    self.beacon, self.beaconArmed = copy(self.profile and self.profile.beacon), false
    local oldLoad = self.profile and self.profile.load
    if oldLoad and not self.load then
      self.diag:event('load_dropped', tostring(oldLoad.good), 'W')
      -- Cargo bought before the job board: it is taken off and its money given back.
      if not oldLoad.pay and oldLoad.paid then
        self.profile.progression.balance = math.min(MAX_BALANCE, self.profile.progression.balance + oldLoad.paid)
        self.refunded = oldLoad.paid
      end
    end
    self.savedDistanceKm = self.profile and self.profile.progression.totalDistanceKm or 0
    -- Before the first save the starting money counts as saved, since it was not earned.
    self.savedBalance = self.profile and self.profile.progression.balance or STARTING_MONEY
    if self.refunded then self.savedBalance = self.savedBalance - self.refunded end
    -- A restored car looks new, but the repair it needed when saved is still owed.
    self.owedDamage = self.profile and self.profile.vehicle and self.profile.vehicle.damage or 0
    -- The name typed on the start page; like money, a changed name is kept by Save.
    self.playerName = self.profile and self.profile.playerName or nil
    self.savedName = self.playerName
    -- The five minutes before the next timed save start again with each load and each save.
    self.savedAt = self.clock
    self.mode = (self.profile and not self.profile.atStart) and 'resume' or 'start'
    self.creationBase = location.copy(self.profile and self.profile.base or self.unsavedBase
      or (self.configuration and self.configuration.base))
    self.startupTarget = location.copy(self.profile and not self.profile.atStart and self.profile.resume or self.creationBase)
    self.manualSaveStatus, self.selectorVehicle, self.vehicleEvent = nil, nil, nil
    self:prepareDepotResume()
    if self.startupTarget then
      self.diag:event('target', self.mode .. ':' .. string.format('%.8f,%.8f', self.startupTarget.latitude, self.startupTarget.longitude))
    end
    if not self.configuration then self:transition('CONFIG_REQUIRED', 'configuration')
    elseif self.error then self:transition('ERROR', self.error)
    else self:transition('EARTH_UNAVAILABLE', 'position_invalid') end
  end

  -- The town the player's start is in: where a new game starts. Remembered for the last base asked.
  function c:startTown()
    local base = self.profile and self.profile.base or self.creationBase
    if not base then return nil end
    local key = string.format('%.6f,%.6f', base.latitude, base.longitude)
    if self.startTownKey ~= key then self.startTownKey, self.startTownName = key, townName(base) end
    return self.startTownName
  end

  -- Teleport there: asks Earth to take the player to the resume point (the last save, or the start
  -- of a new game), as pasting its coordinates into Earth's map does. Arriving is seen in observe.
  function c:teleportToResume()
    if self.state ~= 'READY' or self.arrived or self.error or not self.startupTarget then return false end
    if not self.adapter.teleport then
      self.teleportFeedback = 'Teleporting is not available. Copy the coordinates into the BeamNG.Earth map instead.'
      return false
    end
    local name = self.mode == 'start' and ('Worldwide Trucking: ' .. (self:startTown() or 'start')) or (self.depotResume and not self.arrived and 'Worldwide Trucking: depot approach' or 'Worldwide Trucking: last save')
    local ok, why, detail = self.adapter:teleport(self.startupTarget, name)
    self.diag:event('teleport_to_resume', ok and 'requested' or (tostring(why) .. ':' .. tostring(detail or '')), ok and 'I' or 'W')
    if not ok then
      self.teleportAskedAt = nil
      self.teleportFeedback = 'BeamNG.Earth did not take the teleport. Copy the coordinates into its map instead.'
      return false
    end
    self.teleportAskedAt = self.clock
    self.teleportFeedback = self.depotResume and 'Going to the depot approach. Stop outside the yard while the game checks the assembly lane.'
      or 'Teleporting. The terrain takes a few seconds to load.'
    return true
  end

  function c:interrupt(reason)
    self.odometer:reset()
    if self.configuration and not self.error then self:transition('EARTH_UNAVAILABLE', reason) end
  end

  -- The server's answers (multiplayer.lua). Its career arriving loads it.
  function c:multiplayerEvent(event, data)
    if not self.mp then return end
    local waiting, before = not self.mp:ready(), self.mp.state
    self.mp:receive(event, data)
    if waiting and self.mp:ready() and self.loadStatus == 'mp_waiting' then self:reload()
    elseif before == 'local' and self.mp.state == 'server' then
      -- The server answered late, after the career was kept on this PC: its own career replaces that one.
      self.diag:event('multiplayer', 'the server answered late: its career is loaded', 'W')
      self:reload()
    end
    if event == 'wwtcMayday' then
      local before = self.mayday
      self.mayday = mayday.clean(self.mp.mayday, self.clock)
      -- A new call, or the old one won: a run from before is over. Say so, or the run just vanishes from the HUD.
      if self.maydayRun and not self:maydayRunning() then self:maydayCallEnded(before) end
    elseif event == 'wwtcMaydayWon' then
      self:maydayAnswered(mayday.cleanAnswer(self.mp.maydayWon))
    elseif event == 'wwtcLocate' then
      self:answerLocate(self.mp.locate)
    elseif event == 'wwtcFound' then
      self:playerFound(self.mp.found)
    elseif event == 'wwtcWatch' then
      self:watchChanged(self.mp.watch)
    elseif event == 'wwtcBaseClaimed' then
      self:baseClaimAnswered(self.mp.baseClaimed)
    elseif event == 'wwtcOutpostDone' then
      self:outpostAnswered(self.mp.outpostDone)
    elseif event == 'wwtcAdminSpot' then
      self:adminSpotAnswered(self.mp.adminSpot)
    elseif event == 'wwtcAdminState' then
      self:adminStateChanged(self.mp.adminState)
    elseif event == 'wwtcRobAsk' then
      self:answerRobAsk(self.mp.robAsk)
    elseif event == 'wwtcRob' then
      self:robNews(self.mp.rob)
    elseif event == 'wwtcTrials' then
      self:trialsReceived()
    elseif event == 'wwtcTrialResult' then
      self:trialAnswered(self.mp.trialResult)
    elseif event == 'wwtcCommunity' then
      self:communityReceived()
    elseif event == 'wwtcTrackDef' then
      self:trackDefReceived(self.mp.trackDef)
    elseif event == 'wwtcTrackAdded' then
      self:builderAnswered(self.mp.trackAdded)
    elseif event == 'wwtcTrialAdmin' then
      self:trialAdminReceived()
    elseif event == 'wwtcTrialGhost' then
      self:trialGhostReceived(self.mp.trialGhost)
    elseif event == 'wwtcVip' then
      self:vipReceived()
    elseif event == 'wwtcVipResult' then
      self:vipAnswered(self.mp.vipResult)
    end
    if event == 'wwtcSaveNow' then self:saveForRestart() end
    if event == 'wwtcSaved' and self.mp.saveError then
      -- The server's checks on the special delivery (special.lua) say what was wrong in words.
      local why = contracts.special.REFUSED[self.mp.saveError]
      self.feedback = why and ('The server did not keep your last save: ' .. why .. '.')
        or ('The server did not keep your last save (' .. self.mp.saveError .. '). Press Save to try again.')
      self.diag:event('multiplayer_save_refused', self.mp.saveError, 'W')
    end
  end

  -- BeamMP drops a joining player into the world as a free camera, with no car, and the career can't start without
  -- one. After a few seconds without a car, once the career is in, a car is put down where the camera is, as the game's
  -- vehicle menu would: the player's own saved car when the career has one, else the starter car. From there the usual
  -- start (Start here, or Teleport to last save) carries on; arriving at the save with the saved car already under them
  -- keeps it instead of spawning it a second time (workshop.lua's provideVehicle). Once per level, so a player who
  -- leaves their car on purpose isn't given another.
  M.FIRST_CAR_SECONDS = 3
  function c:spawnFirstCar(sample, dt)
    if not self.mp or not self.mp:ready() or self.firstCarSpawned or not self.garage or not self.garage.spawnFirst
        or self.loadStatus == 'mp_waiting' or type(sample) ~= 'table' or sample.reason ~= 'vehicle_required' then
      self.noCarFor = 0
      return
    end
    self.noCarFor = (self.noCarFor or 0) + dt
    if self.noCarFor < M.FIRST_CAR_SECONDS then return end
    self.firstCarSpawned = true
    local saved = self.mode == 'resume' and self.profile and self.profile.vehicle
    local config = saved and type(saved.config) == 'table' and type(saved.config.model) == 'string' and saved.config or nil
    local model = config and config.model or M.STARTER_MODEL
    local ok, why = self.garage:spawnFirst(model, config and copy(config) or M.STARTER_CONFIG)
    self.firstCarSaved = ok and config and model or nil
    self.diag:event('first_car', ok and (config and ('your saved ' .. model) or 'spawned') or tostring(why), ok and 'I' or 'W')
  end

  -- The loading curtain: while a BeamNG.Earth level loads, the HUD covers the screen with the title card and one line
  -- saying what is happening, so the player sees neither the free camera, nor the terrain freezing as it loads, nor their
  -- car arriving. It lifts once the player can take over (their car is in place, or the start page needs them) and the
  -- game has gone LOAD_IN_CALM_SECONDS without a frame longer than LOAD_IN_HITCH_SECONDS, or after LOAD_IN_MAX_SECONDS
  -- whatever happens. Once per level; never over a setup problem the HUD has to show.
  M.LOAD_IN_CALM_SECONDS = 2
  M.LOAD_IN_HITCH_SECONDS = 0.25
  M.LOAD_IN_MAX_SECONDS = 45
  function c:startLoadIn()
    self.loadIn = { seconds = 0, calm = 0, text = 'Loading the world' }
  end
  -- What the curtain says now, and true once the player can take over.
  function c:loadInStep()
    if not self.configuration then return nil, true end
    if self.error == 'mp_waiting' or self.loadStatus == 'mp_waiting' then return 'Getting your career from the server' end
    if self.error then return nil, true end
    local sample = self.lastSample
    local reason = sample and not sample.valid and sample.reason
    if reason == 'earth_missing' then return nil, true end
    local saved = self.profile and self.profile.vehicle
    local name = self.mode == 'resume' and saved and type(saved.name) == 'string' and saved.name ~= '' and #saved.name <= 60
      and saved.name or nil
    local bringing = name and ('Bringing out your ' .. name) or 'Bringing out your car'
    if reason == 'vehicle_required' then return bringing end
    if self.state ~= 'READY' then return 'Loading the world' end
    -- Not at the save or a start yet: the start page takes over from here.
    if not self.arrived then return 'Ready', true end
    if not self.vehicleProvided or self.ourRespawn or self.partsCheckDue or self.arrivingModel then return bringing end
    return 'Ready', true
  end
  function c:watchLoadIn(dt)
    local l = self.loadIn
    if not l then return end
    l.seconds = l.seconds + dt
    l.calm = dt >= M.LOAD_IN_HITCH_SECONDS and 0 or l.calm + dt
    local text, ready = self:loadInStep()
    l.text = text or l.text
    if (ready and (text == nil or l.calm >= M.LOAD_IN_CALM_SECONDS)) or l.seconds >= M.LOAD_IN_MAX_SECONDS then
      self.loadIn = nil
      self.diag:event('load_in', string.format('%.1f s%s', l.seconds, ready and '' or ' (gave up waiting)'))
    end
  end
  -- The HUD's Show the game on the curtain.
  function c:skipLoadIn()
    if self.loadIn then self.diag:event('load_in', string.format('skipped after %.1f s', self.loadIn.seconds)) end
    self.loadIn = nil
    return true
  end

  -- The HUD is a UI app on the game's screen layout. A player who has never added it (often someone joining a server,
  -- who got the mod from it) sees nothing of the mod at all, so while BeamNG.Earth is loaded and the HUD hasn't been
  -- on screen this level, the game is asked to add it: after HUD_HINT_SECONDS (online, once the career is in, so the
  -- join has settled), a pop-up asks whether to add the HUD to the layout that's up, and one press of Add the HUD puts
  -- it there (BeamNG's own ui_appLayouts, as the HUD Apps menu does). Without that (an older BeamNG, or no layout to
  -- add it to), a pop-up gives the steps instead, with an OK button. Either pop-up shows once, ever: HUD_HINT_FILE
  -- remembers it, so a player who keeps the mod but drives .Earth without the HUD isn't asked again (MPG, 27 Nov: the
  -- old steps pop-up came back every couple of minutes).
  M.HUD_HINT_SECONDS = 15
  M.HUD_HINT_FILE = '/settings/earthFreight/hudhint.json'
  M.HUD_APP = 'TruckingCareerDC'
  M.HUD_APP_NAME = 'Worldwide Trucking HUD'
  -- Where the HUD goes on the layout: the same as app.json's css, where + Add to layout in the HUD Apps menu puts it.
  M.HUD_PLACEMENT = { top = '100px', left = '20px', width = '380px', height = '620px' }
  M.HUD_HINT_TITLE = 'Turn on the trucking HUD'
  M.HUD_ASK_TITLE = 'Add the trucking HUD?'
  M.HUD_ADDED_TITLE = 'Trucking HUD added'
  -- The titles players see in the HUD Apps menu for the layouts the game names by type, for when the game can't say.
  M.LAYOUT_TITLES = { beamngEarth = '.Earth', beamngEarthMP = '.Earth multiplayer', beammp = 'BeamMP', freeroam = 'Freeroam' }
  local function cleanTitle(title)
    if type(title) ~= 'string' then return nil end
    title = title:gsub('[%c"<>]', ''):match('^%s*(.-)%s*$')
    if title == '' or #title > 40 then return nil end
    return M.LAYOUT_TITLES[title] or title
  end
  local function hudHint(layout, extra)
    return 'Worldwide Trucking needs its HUD on screen. Press Esc, go to System > HUD Apps > ' .. layout .. ' (edit layout), '
      .. 'press + Add app, pick "' .. M.HUD_APP_NAME .. '" near the bottom of the list, press + Add to layout, move it '
      .. 'where you like and press Save.' .. (extra or '')
  end
  M.HUD_HINT_OTHER = ' Each layout has its own apps, so a HUD added to another layout does not show on this one.'
  M.HUD_HINT_STOPS = ' This reminder only shows once.'
  M.HUD_HINT_TEXT = hudHint('.Earth', M.HUD_HINT_STOPS)
  M.HUD_HINT_TEXT_SERVER = hudHint('BeamMP', ' Added it in single player already? The server uses the BeamMP layout, '
    .. 'so it needs adding there too.' .. M.HUD_HINT_STOPS)
  -- The layout that's up, as the game's layouts say it ({ filename, title, has }: has, the HUD is on it), or nil.
  function c:hudLayout()
    if not self.layouts then return nil end
    local ok, layout = pcall(self.layouts.current)
    if not ok or type(layout) ~= 'table' or type(layout.filename) ~= 'string' or layout.filename == '' then return nil end
    return layout
  end
  -- The name of the layout that's up, as the HUD Apps menu shows it, or nil.
  function c:layoutTitle(layout)
    local title = layout and cleanTitle(layout.title)
    if title then return title end
    local ok, name = pcall(function() return self.layout and self.layout() end)
    return ok and cleanTitle(name) or nil
  end
  function c:hudHintText(layout)
    local title = self:layoutTitle(layout)
    if title then return hudHint(title, M.HUD_HINT_OTHER .. M.HUD_HINT_STOPS) end
    return self.mp and M.HUD_HINT_TEXT_SERVER or M.HUD_HINT_TEXT
  end
  -- The pop-up that adds the HUD for the player: the game's own dialog, over everything, with two buttons.
  function c:askToAddHud(layout)
    if not self.trigger then return false end
    local call = "if earthFreight_core then earthFreight_core.addHud(%s) end"
    local title = self:layoutTitle(layout)
    local ok = pcall(self.trigger, 'showConfirmationDialog', {
      title = M.HUD_ASK_TITLE,
      text = 'Worldwide Trucking needs its HUD on screen, and it isn\'t on your ' .. (title and ('<b>' .. title .. '</b> ') or '')
        .. 'layout yet.<br><br>Press <b>Add the HUD</b> and it appears straight away. You can move it later in Esc > '
        .. 'System > HUD Apps.<br><br>This only asks once. To add it later yourself: Esc > System > HUD Apps, edit '
        .. 'the layout, + Add app and pick "' .. M.HUD_APP_NAME .. '".',
      buttons = {
        { label = 'No thanks', luaCallback = string.format(call, 'false'), isCancel = true },
        { label = 'Add the HUD', luaCallback = string.format(call, 'true'), default = true, isConfirm = true },
      },
    })
    return ok
  end
  -- The steps, when the HUD can't be added for the player: the game's own dialog with one OK button (a corner pop-up
  -- if the dialog can't be shown).
  function c:showHudSteps(layout)
    local text = self:hudHintText(layout)
    local ok = self.trigger and pcall(self.trigger, 'showConfirmationDialog', {
      title = M.HUD_HINT_TITLE, text = text,
      buttons = { { label = 'OK', luaCallback = 'if earthFreight_core then earthFreight_core.addHud(false) end',
        isCancel = true, default = true, isConfirm = true } },
    })
    if not ok then self:toast('info', M.HUD_HINT_TITLE, text, 30) end
  end
  -- The HUD pop-up has shown: never again, on any level or after a restart.
  function c:hudHintShown()
    self.hudHintDone = true
    if not deps.io then return end
    pcall(function()
      deps.io.mkdir('/settings/earthFreight')
      deps.io.write(M.HUD_HINT_FILE, { shown = true })
    end)
  end
  -- Add the HUD (yes): puts the HUD on the layout that's up and has the game show it. No thanks (no): nothing more.
  -- True when the HUD was added.
  function c:addHud(yes)
    if not yes then
      self.diag:event('hud_add', 'not_now')
      return false
    end
    local layout = self:hudLayout()
    if layout and layout.has then return true end
    local ok, added = false, false
    if layout then ok, added = pcall(self.layouts.add, layout.filename, M.HUD_APP, M.HUD_PLACEMENT) end
    if ok and added then
      self.diag:event('hud_add', 'added')
      self:toast('success', M.HUD_ADDED_TITLE, 'The HUD is on your ' .. (self:layoutTitle(layout) or 'screen') .. ' layout now. '
        .. 'To move it, press Esc and go to System > HUD Apps.', 12)
      return true
    end
    self.diag:event('hud_add', 'failed', 'W')
    self.hudMissingFor = 0
    self:toast('info', M.HUD_HINT_TITLE, 'The HUD could not be added for you. ' .. self:hudHintText(layout), 30)
    return false
  end
  function c:hintHud(sample, dt)
    local earth = type(sample) == 'table' and (sample.valid or sample.reason == 'vehicle_required')
    if self.hudSeen or not earth or self.error then return end
    -- Online, not before the career is in: the join has settled by then, and a HUD built during it can upset BeamMP's.
    if self.mp and (not self.mp:ready() or self.loadStatus == 'mp_waiting') then return end
    -- Counted for the server's reminders (reportHud) even once the pop-up has had its one showing.
    self.hudMissingFor = (self.hudMissingFor or 0) + dt
    if self.hudHintDone or self.hudMissingFor < M.HUD_HINT_SECONDS then return end
    local layout = self:hudLayout()
    -- On the layout already: it is on its way to the screen (or the game's menus are open), nothing to tell.
    if layout and layout.has then return end
    self:hudHintShown()
    if layout and self:askToAddHud(layout) then
      self.diag:event('hud_ask', self:layoutTitle(layout) or '?')
      return
    end
    self:showHudSteps(layout)
    self.diag:event('hud_hint', 'shown')
  end
  -- Online: tells the server whether the HUD is on screen (off once it has been missing for HUD_HINT_SECONDS), each
  -- time that changes, so the server's chat reminders go only to players without it.
  function c:reportHud()
    if not self.mp or self.mp.state ~= 'server' or not self.mp.hud then return end
    local on
    if self.hudSeen then on = true
    elseif (self.hudMissingFor or 0) >= M.HUD_HINT_SECONDS then on = false
    else return end
    if self.hudSent == on then return end
    if self.mp:hud(on) then self.hudSent = on end
  end

  -- For the server page: the town the player is in or nearest (its centre, never the player's own position), and what
  -- they're doing, told to the server every WHERE_SECONDS and whenever either changes.
  M.WHERE_SECONDS = 60
  function c:doingText()
    local load = self.load
    if not load then
      if self:maydayRunning() then return 'On a Mayday Rescue' end
      return 'Looking for work'
    end
    local good = goods.get(load.good)
    local to = load.to and places.get(load.to)
    if load.contract then
      local section = contracts.get(load.contract)
      return 'Dangerous contract' .. (section and (': ' .. section.name) or '')
    end
    if load.beacon then return 'Asking no questions' end
    if load.drop then return 'Off-road drop: ' .. amount(good, load.units) end
    return 'Carrying ' .. amount(good, load.units) .. (to and (' to ' .. to.name) or '')
  end

  function c:reportWhere(sample)
    if not self.mp or self.mp.state ~= 'server' or not self.arrived or type(sample) ~= 'table' or not sample.valid then return end
    local near = places.nearest(sample, 1)[1]
    if not near then return end
    local place, doing = near.place, self:doingText()
    -- Whether an admin could rob this player now (adminRobber.lua): only the server's admins are shown it.
    local robbable = self:adminRobProblem() == nil
    local watchable = self.mp:watchable()
    local key = place.id .. '|' .. doing .. '|' .. tostring(robbable) .. '|' .. tostring(watchable)
    if key == self.whereSent and self.clock - (self.whereAt or -math.huge) < M.WHERE_SECONDS then return end
    self.whereSent, self.whereAt = key, self.clock
    self.mp:where({ town = place.name, region = place.region, latitude = place.latitude, longitude = place.longitude,
      doing = doing, robbable = robbable or nil, watchable = watchable or nil })
  end

  -- Watch a player live: while someone watches this player on the server page (and they let people), where the car
  -- is every LIVE_SECONDS, with its heading and speed; or that they're out of it. Nothing is sent otherwise.
  M.LIVE_SECONDS = 6
  function c:reportLive(sample)
    local watch = self.mp and self.mp.state == 'server' and self.mp.watch
    if not (watch and watch.on) or not self.mp:watchable() then self.liveLast = nil; return end
    if self.liveAt and self.clock - self.liveAt < M.LIVE_SECONDS then return end
    self.liveAt = self.clock
    if self.state ~= 'READY' or not self.arrived or self.hire or self.onFoot or type(sample) ~= 'table' or not sample.valid
        or not location.valid(sample) then
      self.liveLast = nil
      self.mp:live({ away = true })
      return
    end
    local last, kmh = self.liveLast, nil
    if last and self.clock > last.at then
      kmh = math.floor(location.distance(last, sample) / (self.clock - last.at) * 3.6 + 0.5)
    end
    self.liveLast = { latitude = sample.latitude, longitude = sample.longitude, at = self.clock }
    local heading = location.finite(sample.heading) and sample.heading or self.heading
    self.mp:live({ latitude = sample.latitude, longitude = sample.longitude,
      heading = location.finite(heading) and math.floor(heading + 0.5) % 360 or nil, kmh = kmh })
  end

  -- Someone started or stopped watching this player live. Nothing shows in the game (MadMerick: not needed).
  function c:watchChanged(watch)
    local on = type(watch) == 'table' and watch.on == true
    if on and not self.watchedLive then self.diag:event('watched_live', tostring(watch.viewers)) end
    self.watchedLive = on or nil
    if not on then self.liveAt, self.liveLast = nil, nil end
  end



  -- The two ends of a delivery for the server's commission (magnate.lua): the town centres only, never a spot.
  local function townEnds(a, b)
    if not a or not b then return nil end
    return { { latitude = a.latitude, longitude = a.longitude }, { latitude = b.latitude, longitude = b.longitude } }
  end
  M.townEnds = townEnds

  -- Commission from the server for the player's base: added to the money once (by batch id), told in a toast, and
  -- saved, which is what tells the server it's paid. Waits until the career is in and the player is on the road.
  function c:watchCommission()
    local d = self.mp and self.mp.commission
    if not d or not self.profile or self.error or self.state ~= 'READY' or not self.arrived then return end
    self.mp.commission = nil
    if d.id <= (self.profile.commissionId or 0) then return end
    self.profile.commissionId = d.id
    if d.amount > 0 then
      self:addMoney(d.amount)
      self:cashSound()
      -- In a corp the tolls are split equally between everyone in it: this is the player's share.
      local shared = self.corp ~= nil
      for _, b in ipairs(self.mp.bases or {}) do if b.mine and #(b.members or {}) > 0 then shared = true end end
      local turf = self.corp and 'your corp\'s turf' or 'your turf'
      self:toast('info', 'Commission', d.jobs == 1 and d.by
        and (shared and string.format('%s delivered in %s. Your share of the turf toll: %s.', d.by, turf, dollars(d.amount))
          or string.format('%s delivered in %s and paid you a %s turf toll.', d.by, turf, dollars(d.amount)))
        or string.format('%d deliveries in %s paid you %s in turf tolls%s.', d.jobs, turf, dollars(d.amount), shared and ' (your share)' or ''))
      self.diag:event('commission', string.format('#%d %d from %d jobs', d.id, d.amount, d.jobs))
    end
    self:autoSaveSoon('your commission')
  end

  -- The "While you were away" card, on a server after joining: what the server kept for this player while they were
  -- off it, until they press Got it. Shown once they're back at their save, so it doesn't sit under the start page.
  function c:awayView()
    local a = self.mp and self.mp.away
    if not a or not self.arrived then return nil end
    return { since = a.since, place = a.place, was = a.was, of = a.of, tolls = a.tolls, news = #a.news > 0 and a.news or nil }
  end

  function c:dismissAway()
    if self.mp then self.mp.away = nil end
    return true
  end

  -- JATO rockets (rockets.lua), online only: every CHECK_SECONDS the car and its hitched trailer are looked at.
  -- Seen on a job, the job is marked and pays nothing; seen on a Mayday Rescue run, the run is over.
  function c:rocketsBanned() return self.mp ~= nil end

  function c:watchRockets()
    if not self:rocketsBanned() or not self.garage or not self.garage.rockets then self.rockets = nil; return end
    if self.hire or self.onFoot or self.state ~= 'READY' or not self.arrived then return end
    if self.rocketsCheckedAt and self.clock - self.rocketsCheckedAt < rockets.CHECK_SECONDS then return end
    self.rocketsCheckedAt = self.clock
    -- A car whose parts can't be read keeps what was last seen on it.
    local okCar, onCar = pcall(self.garage.rockets, self.garage)
    if okCar and onCar ~= nil then self.rocketsOnCar = onCar == true end
    local out, onTrailer = self.trailerOut, false
    if out and out.hitched and out.id ~= nil then
      local ok, seen = pcall(self.garage.rockets, self.garage, out.id)
      onTrailer = ok and seen == true
    end
    local fitted = self.rocketsOnCar == true or onTrailer
    if fitted and not self.rockets then self.diag:event('rockets_fitted', self.load and 'on a job' or '', 'W') end
    self.rockets = fitted or nil
    if not fitted then return end
    if self.load and not self.load.rockets then
      self.load.rockets = true
      self:showFlash('cancelled', 'NO PAY FOR THIS JOB', rockets.JOB_LOST)
      self:autoSaveSoon('the job losing its pay')
    end
    if self.maydayRun then self:endMaydayRun('rockets') end
  end

  -- A job that had rockets fitted pays nothing, and no toll is taken from it.
  function c:loseRocketPay(load)
    if load and load.rockets then load.pay, load.toll = 0, nil end
  end

  -- Tells the server a delivery happened, for its live feed, today's totals and base owners' commission.
  function c:reportDelivery(kind, good, units, from, to, pay, ends, toll, rocketsFitted)
    self:tourDelivery(pay)
    if not self.mp or self.mp.state ~= 'server' then return end
    self.mp:delivered({ kind = kind, what = good and amount(good, units) or nil, from = from, to = to, pay = pay, ends = ends,
      toll = toll and toll.amount or nil, rockets = rocketsFitted or nil })
  end

  -- The turf toll (magnate.lua): a delivery whose drop-off town is in someone else's turf pays them part of its pay.
  -- Returns the pay left and the toll { owner, amount }, or the pay and nil.
  function c:applyToll(pay, point)
    local owner = pay > 0 and point and self:baseTollAt(point)
    if not owner then return pay, nil end
    local left, toll = magnate.afterToll(pay)
    return left, { owner = owner, amount = toll }
  end

  -- The line the delivery message adds for a toll.
  local function tollLine(load)
    return load.toll and (' ' .. load.toll.owner .. ' took a ' .. dollars(load.toll.amount) .. ' turf toll.') or ''
  end

  function c:endMission()
    if self.saveRepairOnExit then pcall(self.saveRepairOnExit,self) end
    self:policyRelease()
    if self.freight then self.freight:clear() end
    if self.depot then self.depot:clear() end
    self.whereSent, self.whereAt = nil, nil
    self.hudSeen, self.hudMissingFor, self.hudSent = nil, nil, nil
    self.mayday, self.maydayRun, self.maydayClaim, self.maydayFeedback = nil, nil, nil, nil
    self.finding = nil
    self.turf, self.turfKey, self.turfPending, self.turfCheckedAt = nil, nil, nil, nil
    self.mp, self.firstCarSpawned, self.noCarFor, self.firstCarSaved, self.loadIn = nil, nil, nil, nil, nil
    self.sessionVerified, self.lastSample = false, nil
    -- A road robber's car went with the level (roadRobber.lua). The hourly base thief's count is in the save (thief.lua).
    self.robber, self.robberJob, self.robberAtKm, self.empFiredAt = nil, nil, nil, nil
    self.adminDrive, self.adminFeedback = nil, nil
    -- The pickup points are kept, by where they are on Earth.
    self:interrupt('earth_level_required')
    self.adapter:invalidate()
  end

  function c:addMoney(amount)
    local progression = self.profile.progression
    progression.balance = math.min(MAX_BALANCE, progression.balance + math.floor(amount))
  end

  -- Transient feedback for confirmed actions. Never replay on load or HUD rebuild.
  function c:cabCue(cue)
    if self.trigger then pcall(self.trigger, 'EarthFreightCabSound', { cue = cue }) end
  end

  -- The cha-ching on the HUD: counted for money the player earns or wins back (deliveries, rewards, a caught robber,
  -- sales), not for fees refunded. The HUD plays it once for each new count.
  function c:cashSound() self.cashSounds = (self.cashSounds or 0) + 1 end

  function c:canAfford(amount)
    return self.profile ~= nil and not self.error and type(amount) == 'number' and amount >= 0
      and amount == math.floor(amount) and amount <= self.profile.progression.balance
  end

  -- Every purchase pays through here: refuses when the balance is short, never goes below zero.
  -- Like earnings, the new balance is only kept on disk by Save.
  function c:spend(amount, label)
    if not self:canAfford(amount) then
      self.diag:event('spend_rejected', tostring(label) .. ':' .. tostring(amount), 'W')
      return false
    end
    self.profile.progression.balance = self.profile.progression.balance - amount
    self.diag:event('spend', tostring(label) .. ':' .. tostring(amount))
    return true
  end

  -- The game's traffic police caught the player's car: 'arrest' ends every pursuit they win, and a
  -- pursuit at its first level (mode 1) is a ticket. Takes POLICE_FINE, or all the money when the
  -- player has less. The game shows its own arrest message, which says nothing of money, so the fine
  -- goes on a line of its own under it, and on the HUD. Nothing before the player has arrived.
  function c:policeAction(action, data)
    if action ~= 'arrest' or not self.profile or self.error or not self.arrived then return false end
    local ticket = type(data) ~= 'table' or tonumber(data.mode) == nil or tonumber(data.mode) <= 1
    local progression = self.profile.progression
    local taken = math.min(POLICE_FINE, progression.balance)
    progression.balance = progression.balance - taken
    self.diag:event('police_fine', (ticket and 'ticket:' or 'arrest:') .. tostring(taken))
    local text = 'Police fine: ' .. dollars(taken) .. ' taken'
      .. (taken < POLICE_FINE and (' (all you had, of ' .. dollars(POLICE_FINE) .. ')') or '')
      .. '. You have ' .. dollars(progression.balance) .. ' left.'
    self:showFlash('cancelled', ticket and 'POLICE TICKET' or 'ARRESTED BY THE POLICE', text)
    if self.trigger then
      pcall(self.trigger, 'Message', { msg = text, ttl = 8, category = 'earthFreightPoliceFine', icon = 'warning' })
    end
    self:autoSaveSoon('your police fine')
    return true
  end

  -- Name tags stay off: checked every NAMETAGS_EVERY_SECONDS, so turning them on in Options doesn't last.
  function c:watchNametags()
    if not self.nametagsOff or (self.nametagsAt and self.clock - self.nametagsAt < NAMETAGS_EVERY_SECONDS) then return end
    self.nametagsAt = self.clock
    local ok, changed = pcall(self.nametagsOff)
    if ok and changed then self.diag:event('nametags', 'turned off') end
  end

  function c:showFlash(kind, title, text)
    self.flash = { kind = kind, title = title, text = text, at = self.clock }
  end

  -- A pop-up in the corner of the screen. Unlike the HUD it shows over the game's own menus.
  function c:toast(kind, title, text, seconds)
    if self.trigger then
      pcall(self.trigger, 'toastrMsg', { type = kind, title = title, msg = text, config = { timeOut = (seconds or 12) * 1000 } })
    end
  end

  -- Adds the player's name to a greeting: "Welcome back" becomes "Welcome back, Sam".
  function c:named(greeting)
    return self.playerName and (greeting .. ', ' .. self.playerName) or greeting
  end

  -- Online, the name the player joined the BeamMP server with; nil offline or where BeamMP doesn't say.
  function c:onlineName()
    if not self.mp then return nil end
    local mp = rawget(_G, 'MPConfig')
    if type(mp) ~= 'table' or type(mp.getNickname) ~= 'function' then return nil end
    local ok, name = pcall(mp.getNickname)
    if not ok or type(name) ~= 'string' then return nil end
    name = name:gsub('%s+', ' '):match('^ ?(.-) ?$')
    return name ~= '' and name or nil
  end

  -- Sets the player's name. Spaces are tidied, and an empty name clears it. Returns false when the
  -- name is too long or has characters a save cannot hold.
  function c:setPlayerName(name)
    if type(name) ~= 'string' then return false end
    name = name:gsub('%s+', ' '):match('^ ?(.-) ?$')
    if name == '' then self.playerName = nil; return true end
    if not persistence.validName(name) then
      self.diag:event('name_rejected', tostring(#name), 'W')
      return false
    end
    self.playerName = name
    return true
  end

  -- The cargo space of the car the player owns, from its paid-for parts. Once the car has said how
  -- many litres its fluid containers really hold, that replaces the size guessed from the part names.
  -- A vanilla tanker's tank is part of its body, with no Cargo Load tank part to match on, so its
  -- space comes only from the car's answer.
  function c:space()
    local space = cargo.capacity(self.ownedParts)
    local reading = self.tankReading
    if reading and reading.litres and self.ownedParts and reading.vehicleId == self.ownedParts.id then
      space.litres, space.tankKg = reading.litres, reading.litres
      if #space.tanks == 0 then space.tanks = { cargo.BUILT_IN_TANK } end
    end
    return space
  end

  -- Puts the load's weight on the car, when it changed or the car respawned. A fluid load pours
  -- into the tank, so it sloshes.
  -- Paid depot shipments keep their own settlement record because the
  -- ordinary freight save format requires a board offer and paying customer.
  function c:activeCargo()
    return self.load or self.bulkLoad
  end

  function c:applyWeight(force)
    if self.insideDepotRigHold then return end
    -- The load waits in the car while the player flies a helicopter or is on foot.
    if not self.cargo or self.hire or self.onFoot then return end
    -- The job's truck parked for a robber chase keeps its load: none of it goes on the chase car (thief.lua).
    local load = not self:jobCarParked() and self:activeCargo() or nil
    local kg = load and load.kg or 0
    local good = load and goods.get(load.good)
    local key = tostring(kg) .. ':' .. tostring(good and good.id) .. ':' .. tostring(self.trailerOut and self.trailerOut.id)
    if not force and self.appliedWeight == key then return end
    -- The load going on or off is where the truck and its trailers stay if the game resets them (#419).
    if self.appliedWeight ~= key then self:pinRig() end
    if self.bulkLoad then self.appliedWeight,self.bulkWeightFailed=nil,nil end
    local space = self:space()
    -- The trailer's share goes on the trailer; the rest is in the car. A trailer left behind with the parked truck
    -- keeps what it has.
    if not self:jobCarParked() then kg = self:applyTrailerWeight(kg, good) end
    local carUnits = load and (load.units - (load.trailerUnits or 0)) or 0
    local fluid = { litres = 0, density = 1, tanks = space.tankParts }
    if good and good.kind == 'fluid' then
      fluid.litres = carUnits * good.litres
      fluid.density = good.kg / good.litres
    end
    -- A tanker truck with a Load Volume setting carries its fluid by that setting, as a tanker
    -- trailer does (trailers.lua): the game weighs it, and the mod adds none of its own.
    if not good or good.kind == 'fluid' then
      local handled, respawning = self:carLoadVolume(fluid.litres)
      if respawning then return end
      if handled then kg, fluid.litres = 0, 0 end
    end
    local ok, why, detail = self.cargo:setWeight(kg, cargo.partsFor(space, good), fluid)
    if ok and not (self.bulkLoad and self.bulkWeightFailed) then
      self.appliedWeight = key
      -- The car sinks under the new weight and bounces: see workshop.SETTLE_SECONDS.
      if self.startSettle then self:startSettle(true) end
    else self.diag:event('weight_failed', tostring(why) .. (detail and (': ' .. detail) or ''), 'W') end
  end

  -- Makes where the player's truck and every trailer of its rig stand now their reset point (garage.pinReset), so a
  -- reset the player didn't ask for leaves the rig where it is. Not while the job's truck is parked for a chase.
  function c:pinRig()
    if not (self.garage and self.garage.pinReset) or self:jobCarParked() then return end
    local ids = {}
    if self.ownedParts and self.ownedParts.id then ids[#ids + 1] = self.ownedParts.id end
    if self.trailerOut and self.trailerOut.id then ids[#ids + 1] = self.trailerOut.id end
    for _, el in ipairs(self.train or {}) do
      if el.out and el.out.id then ids[#ids + 1] = el.out.id end
    end
    for _, id in ipairs(ids) do self.garage:pinReset(id) end
  end

  -- The car's answer: how many litres its fluid containers hold. None (0) keeps the guess.
  function c:tanksRead(vehicleId, litres)
    if not location.finite(litres) or litres < 0 then return end
    local current = self.lastSample and self.lastSample.vehicle and self.lastSample.vehicle.id
    if current ~= nil and vehicleId ~= current then return end
    self.tankReading = { vehicleId = vehicleId, litres = litres > 0 and math.floor(litres + 0.5) or nil }
  end

  -- Sets the player's own truck's Load Volume (the tuning setting a tanker truck has, as the game's
  -- tanker trailers do) to litres. Returns handled (the truck has the setting, so the game carries
  -- the fluid) and respawning (a respawn to change it was just asked for). The respawn leaves the
  -- truck as new, so the damage it had is kept owed, and its fuel is put back afterwards. Asked
  -- once for each amount, so a respawn the game did not take is not asked for over and over.
  function c:carLoadVolume(litres)
    local owned = self.ownedParts
    if not owned or not self.garage or not self.garage.loadVolume then return false end
    local setting = self.garage:loadVolume(owned.id)
    if not setting then return false end
    litres = math.max(0, math.floor((litres or 0) + 0.5))
    if setting.max and setting.max > 0 then litres = math.min(litres, setting.max) end
    if math.abs(setting.value - litres) < 1 then self.carLoadVolumeAsked = nil; return true end
    if self.carLoadVolumeAsked == litres then return true end
    if not self.garage.setLoadVolume or self.respawned or self.partsCheckDue then return false end
    local raw = self:vehicleDamage()
    self:beforeRespawn()
    local ok, why, detail = self.garage:setLoadVolume(owned.id, setting.name, litres)
    if not ok then
      self.ourRespawn = nil
      if self.fuel then self.fuel.restore = nil end
      self.diag:event('car_load_volume_failed', tostring(why) .. (detail and (': ' .. detail) or ''), 'W')
      return false
    end
    if raw and raw.id == owned.id and type(raw.damage) == 'number' and raw.damage > 0 then
      self.owedDamage = (self.owedDamage or 0) + raw.damage
    end
    self.carLoadVolumeAsked = litres
    if self.trailerOut and self.garage.hitch then self.garage:hitch(self.trailerOut.id) end
    self.diag:event('car_load_volume', string.format('%s %d L', setting.name, litres))
    return true, true
  end

  -- A respawn (repair, part change or reverted car) fills the tank and drops the load's weight;
  -- the fuel the car had is put back once it has spawned, and so is the weight.
  function c:beforeRespawn()
    if self.fuel and self.ownedParts and self.fuel.vehicleId == self.ownedParts.id then self.fuel.restore = true end
    self.appliedWeight, self.tankReading = nil, nil
    -- Its damage drops as it respawns, which is not the game resetting it.
    self.ourRespawn = true
  end

  -- The respawn did not happen, so the car keeps its fuel and weight.
  function c:respawnFailed()
    self.ourRespawn = nil
    if self.fuel then self.fuel.restore = nil end
    self:applyWeight()
  end

  -- After a spawn of the player's own car: puts its fuel back and the load's weight on.
  function c:afterRespawn()
    if not self.respawned or self.partsCheckDue or not self.ownedParts then return end
    local vehicleId = self.lastSample and self.lastSample.valid and self.lastSample.vehicle and self.lastSample.vehicle.id
    if vehicleId ~= nil and vehicleId ~= self.ownedParts.id then return end
    self.respawned = false
    if self.fuel and self.fuel.restore and self.fuelTank then
      self.fuel.restore = nil
      local ok, why = self.fuelTank:set(self.fuel.litres, 0)
      if not ok then self.diag:event('fuel_restore_failed', tostring(why), 'W') end
    end
    self:applyWeight(true)
  end

  local function coordinates(p) return string.format('%.5f, %.5f', p.latitude, p.longitude) end

  -- The place a booked relocation just landed at, while the car may still be settling in there
  -- (LANDING_GRACE_SECONDS), or nil.
  function c:recentLanding()
    local l = self.landing
    if l and self.clock - l.at <= M.LANDING_GRACE_SECONDS then return l end
  end

  -- Whether a point is the place a booked relocation just landed at.
  function c:settling(point)
    local l = self:recentLanding()
    return l ~= nil and shipping.arrived(point, l)
  end

  -- Driving. Distance counts only once the player has arrived. A teleport-sized jump never counts;
  -- one longer than a short hop goes through teleported. While stranded nothing counts.
  function c:drive(sample, dt)
    -- Earth can pause while it teleports, which resets the odometer, so the last place driven to
    -- is kept as well.
    local fresh = self.odometer.last == nil
    local before = location.copy(self.odometer.last or self.lastDriven)
    local metres, jump = self.odometer:step(sample, dt)
    self.lastDriven = location.copy(sample)
    -- Which way the car is going, for the drop arrow when Earth does not say which way it points.
    if before and not jump and (location.distance(before, sample) or 0) > 0.5 then self.heading = location.bearing(before, sample) end
    -- Flying a hired helicopter, or on foot, nothing counts: not the distance, nor the teleport back to the car.
    if self.hire then return end
    if fresh and before then
      local gap = location.distance(before, sample)
      if gap and gap > odometer.SHORT_HOP_METRES then jump = gap end
    end
    -- On foot, a teleport (the big map's Teleport here) moves only the walker: back to the car it goes.
    if self.onFoot then
      if jump and jump > odometer.SHORT_HOP_METRES then self:walkedAway(sample) end
      return
    end
    if jump then
      -- The insurance claim's, tow's or Recover rig's move back to the road is not a teleport.
      local insured = (self.insuredUntil and self.clock <= self.insuredUntil)
        or (self.recoverUntil and self.clock <= self.recoverUntil)
      if jump > odometer.SHORT_HOP_METRES and not insured then self:teleported(before, sample)
      elseif jump > mayday.HOP_METRES and not insured then
        if not self:maydaySettling(before, sample) then self:endMaydayRun('hop') end
        if self.vipRun then self:endVip('hop') end
      end
      return
    end
    -- Landing at a booking is seen from where the car is, not only from a jump: while Earth loads the
    -- terrain the car can turn up first somewhere near the destination (which strands it, booking still
    -- held), then reach the booking in a long loading frame that does not read as a jump.
    if self:atBooking(sample) then
      self:landAtBooking('', before)
      return
    end
    if self.stranded and self:settling(sample) then
      self:settled(sample)
      return
    end
    if self.consumption and not self.stranded and not self.onFoot and not self.hire and metres and metres>0 then
      self.consumption.distance=self.consumption.distance+metres
    end
    if self.stranded then
      if shipping.returned(sample, self.stranded) then self:unstrand() end
      return
    end
    if metres <= 0 then return end
    local progression = self.profile.progression
    if progression.worldTour then self:tourDrive(before, sample, metres) end
    progression.totalDistanceKm = progression.totalDistanceKm + metres / 1000
    self:policyDrive(metres / 1000)
    if self.licenceDrive and not self:policyIllegal() then self:licenceDrive(metres / 1000, sample) end
    -- Away chasing a thief, the job waits where it was left (thief.lua).
    if self.load and not self:awayFromJob() then self.load.drivenKm = self.load.drivenKm + metres / 1000 end
  end

  function c:unstrand()
    self.stranded, self.strandedAt, self.goingBackAt = nil, nil, nil
    self:showFlash('delivered', 'BACK ON THE ROAD', 'You are back where you teleported from. Deliveries and driving count again.')
    self.diag:event('unstranded', '')
  end

  -- A long teleport. Any load on board is lost, with the money paid for it. A booked one that lands
  -- at the destination is shipping; a jump back to where an unbooked one left from undoes it;
  -- anything else strands the player until they go back or book shipping. A dangerous contract not
  -- yet started is relocated to its start by a teleport that lands there, and starts.
  function c:teleported(from, to)
    -- Earth drops the car in while the terrain loads: its bumps on the way down are not damage.
    if self.startSettle then self:startSettle(true, workshop.LANDING_SETTLE_SECONDS) end
    -- And can leave the free camera on: the car's own camera back (camera.lua).
    self:cameraSettle(camera.LONG_CHECKS, true)
    -- A VIP on board: a teleport ends the run (vipRuns.lua). The teleport to the pickup comes before it starts.
    if self.vipRun then self:endVip('teleport') end
    -- Back from the desert after giving up a special delivery (abandonJob): where the job was taken, not a teleport.
    local back = self.specialReturn
    if back then
      self.specialReturn = nil
      local away = location.distance(to, back)
      if away and away <= contracts.START_RADIUS then
        self.diag:event('special_returned', coordinates(to))
        return
      end
    end
    -- To the base to chase a thief, or back again: the job and any Mayday Rescue run are held, not lost (thief.lua).
    local b = self.booking
    if b and (b.thief or b.thiefReturn) then
      if b.thief and self.trailerOut then self:trailerTeleported() end
      if self:atBooking(to) then self:landAtBooking('') end
      return
    end
    -- Earth still settling the car in at a booking that just landed: not a teleport.
    if not self.booking and not self:activeCargo() and self:settling(to) then
      if self.stranded then self:settled(to)
      else self.diag:event('landing_settled', coordinates(from) .. ' -> ' .. coordinates(to)) end
      return
    end
    -- The trailer is left behind, so it goes into the garage.
    local trailerNote = self:trailerTeleported()
    if trailerNote ~= '' then self.trailerFeedback = trailerNote:gsub('^ ', '') end
    if not (self.booking and self.booking.mayday and self:atBooking(to)) then self:endMaydayRun('teleport') end
    local section = self.load and self.load.contract and not self.load.started and contracts.get(self.load.contract)
    if section and contracts.atStart(to, section) then
      self:pauseTour(self.stranded or from)
      self.load.started, self.load.drivenKm, self.stranded = true, 0, nil
      self.contractTeleportAt = nil
      -- The special delivery: no roads and no GPS, just the arrow north to the shed. The tank is filled once the car
      -- reports it (fuelReading).
      if section.special then
        self.load.emps = contracts.special.EMP_CHARGES
        self:showFlash('delivered', 'DANGEROUS CONTRACT: THE SHED IN THE DESERT', section.summary
          .. ' No roads: follow the arrow on the Jobs page and stop within ' .. contracts.FINISH_RADIUS
          .. ' m of the shed. Your tank is filled. Fail to make the drop and you lose the lot.')
        self.diag:event('special_started', section.id)
        self:reportDesert('set off', self.load.cost)
        self:saveNowOrSoon('the dangerous contract')
        return
      end
      local gps = self:gpsToFinish(section)
      self:showFlash('delivered', 'DANGEROUS CONTRACT: ' .. section.name:upper(), section.summary
        .. (gps and ' The GPS is set to the finish.' or ' Follow the arrow on the Jobs page to the finish.')
        .. ' Stop there to deliver. A crash ends the contract.')
      self.diag:event('contract_started', section.id)
      return
    end
    local lost = ''
    if self:activeCargo() then
      local fee = self:dropJob('teleport')
      lost = ' Your job is cancelled' .. (fee > 0 and (', which cost ' .. dollars(fee)) or '') .. '.'
    end
    if self:atBooking(to) then
      self:landAtBooking(lost, from)
    elseif self.stranded and shipping.returned(to, self.stranded) then
      self:unstrand()
      if lost ~= '' then self:showFlash('cancelled', 'LOAD LOST', 'You are back where you teleported from.' .. lost) end
    else
      -- Straight after landing at a booking, the place left from is the booking, not wherever Earth
      -- read the car for a moment on the way in.
      local landed = self:recentLanding()
      self.stranded = self.stranded or (landed and location.copy(landed)) or from
      -- The pop-up asks to pay for the relocation here, once the car has stopped moving about (relocateHereView).
      self.strandedAt = self.clock
      self:showFlash('cancelled', 'RELOCATE HERE?', 'Pay the relocation fee in the pop-up, or press Go back.'
        .. ' Deliveries and driving do not count until you do.' .. lost)
      self.diag:event('stranded', coordinates(self.stranded) .. ' (' .. coordinates(from) .. ' -> ' .. coordinates(to) .. ')', 'W')
    end
  end

  -- The car is at its booked relocation: the booking is used up, and anything the teleport on the way
  -- there looked like (stranded somewhere in between while Earth loaded) is forgiven.
  -- Whether a point is where the booked relocation goes: anywhere in its town, or right on a Mayday Rescue edge.
  function c:atBooking(point)
    local b = self.booking
    if not b then return false end
    if b.tour then return (location.distance(point, b) or math.huge) <= 100 end
    -- Keep the original home arrival radius centred on the base. A
    -- roadside offset must not consume a booking before the player leaves.
    if b.id=='home' and self.depotSite and self.property and not b.thief then
      return shipping.arrived(point,self.property) or (location.distance(point,b) or math.huge)<35
    end
    if not b.mayday then return shipping.arrived(point, b) end
    local d = location.distance(point, b)
    return d ~= nil and d <= mayday.LAND_METRES
  end

  function c:landAtBooking(lost, from)
    local b = self.booking
    if not (b.tour or b.thief or b.thiefReturn) then self:pauseTour(self.stranded or from) end
    self.booking, self.stranded, self.bookingTeleportAt, self.strandedAt, self.goingBackAt = nil, nil, nil, nil, nil
    if b.roadside and self.depotSite and b.roadside==self.depotSite.depot then
      self.roadsideLanding={site=self.depotSite,point=b,id=b.vehicleId,untilTime=self.clock+12,next=self.clock}
    end
    self.landing = { latitude = b.latitude, longitude = b.longitude, at = self.clock, name = b.name, region = b.region }
    if b.tour then self:tourLanding(b.tour); return end
    if b.thiefReturn then
      self:thiefReturned()
      return
    end
    if b.thief then
      self:thiefLanded()
      self.diag:event('shipped', 'thief')
      return
    end
    if b.mayday then
      self.landing.mayday = true
      local call = self:maydayCall()
      if call and call.state == 'open' and call.round == b.mayday.round then
        self:startMaydayRun(call, b.mayday.edge)
      else
        self:showFlash('cancelled', 'MAYDAY RESCUE IS OVER', 'That call ended while you were on the way. Watch for the next one.')
      end
      self.diag:event('shipped', 'mayday:' .. b.mayday.edge)
      return
    end
    self:cabCue('departure')
    local paid = b.offer and (' ' .. b.name .. ' paid for your relocation.') or ''
    self:showFlash(lost ~= '' and 'cancelled' or 'delivered', 'RELOCATED TO ' .. b.name:upper(),
      'Welcome to ' .. b.region .. '. Find a load in town.' .. paid .. lost)
    self:autoSaveSoon('your relocation')
    local here = self.lastSample and self.lastSample.valid and location.valid(self.lastSample) and self.lastSample
    self.diag:event('shipped', b.id .. (here and (' at ' .. coordinates(here)) or ''))
  end

  -- A stranding while Earth settled the car in at the booking it just landed at is undone.
  function c:settled(point)
    local l = self.landing
    self.stranded, self.strandedAt, self.goingBackAt = nil, nil, nil
    self:showFlash('delivered', 'RELOCATED TO ' .. l.name:upper(), 'Welcome to ' .. l.region .. '. Find a load in town.')
    self:autoSaveSoon('your relocation')
    self.diag:event('landing_settled', coordinates(point))
  end

  -- What the player is told while on foot. (Away in a helicopter or the sightseeing car: c:awayText.)
  local ON_FOOT = 'You are on foot. Get back in your car first.'

  -- Why booking shipping is not possible now, or nil when it is.
  function c:shippingProblem()
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived then return 'Relocation is unavailable right now.' end
    if self.hire then return self:awayText() end
    if self.onFoot then return ON_FOOT end
    if self:activeCargo() then return 'Deliver or abandon your job first: cargo cannot be relocated.' end
    if self.vipRun then return 'Drop your VIP off first.' end
    if self.pendingParts or self.pendingCar or self.pendingTrailerParts or self.pendingTrailer then return 'Settle your garage bill first.' end
    if self.booking then return 'You already have a relocation booked to ' .. self.booking.name .. '.' end
    return nil
  end

  -- The class index of the rig a relocation moves (the truck and its hitched trailers, licence.lua), which sets
  -- its price: the licence held when the rig can't be read yet, else Learner.
  function c:relocationClass()
    local licence = require('earthFreight/licence')
    -- An aircraft is moved at a heavy truck's price.
    if self.ownAircraft and self:ownAircraft() then return licence.index('HR') end
    local class = self.rigClass and self:rigClass() or nil
    if class then return class end
    local held = self.profile and self.profile.progression and self.profile.progression.licence
    return held and licence.index(held.class) or 1
  end

  -- What relocating the rig from one point to another costs. kind: 'base' (half), 'sponsored' (free) or nil.
  function c:relocationFee(from, to, kind)
    return shipping.fee(from, to, self:relocationClass(), kind)
  end

  -- The relocation to a spot reached with the big map: free when it's within reach of the town sponsoring
  -- relocations now. Returns the fee and that town, or nil.
  function c:mapRelocationFee(from, here)
    local offer = self:currentOffer()
    local sponsored = offer and shipping.offerPays(here, offer) and offer or nil
    return self:relocationFee(from, here, sponsored and 'sponsored' or nil), sponsored
  end

  -- The player's bases to relocate to, at half price: their base (or their corp's yard), then their corp's further
  -- bases (Magnate 4), each by its town.
  function c:baseDestinations()
    local list = {}
    local home = self:homeDestination()
    if home then
      home.kind = 'base'
      list[1] = home
    end
    local mine = self.myCorpEntry and self:myCorpEntry() or nil
    for i, o in ipairs(mine and mine.outposts or {}) do
      if location.valid(o) then
        list[#list + 1] = { id = 'outpost_' .. i, name = o.town or ('Base ' .. (i + 1)), region = (o.town and (o.town .. ', ') or '') .. 'your corp\'s base',
          latitude = o.latitude, longitude = o.longitude, kind = 'base' }
      end
    end
    return list
  end

  -- Books the relocation to one of the player's bases (baseDestinations), the places booked from the Relocate tab.
  -- Anywhere else is reached with the big map's Teleport here, and paid for in the pop-up after (payRelocation).
  function c:bookShipping(destinationId)
    for _, b in ipairs(self:baseDestinations()) do
      if b.id == destinationId then return self:book(b) end
    end
    self.shippingFeedback = 'Open the big map to go anywhere else.'
    return false
  end

  -- The paid-shipping offer showing now, and the seconds until the next one.
  function c:currentOffer()
    return shipping.offer(self.now(), places.hardest())
  end

  -- Books the offer showing now: the town pays, so it's free.
  function c:bookOffer()
    local offer = self:currentOffer()
    if not offer then
      self.shippingFeedback = 'No offer right now.'
      return false
    end
    if not self:book({ id = offer.id, name = offer.name, region = offer.region,
      latitude = offer.latitude, longitude = offer.longitude, kind = 'sponsored' }) then return false end
    self.booking.offer = true
    self.shippingFeedback = 'Booked to ' .. offer.name .. ': the town pays. Press Teleport there, or copy the coordinates into the BeamNG.Earth map.'
    return true
  end

  -- Books shipping to a destination: pay the fee, then teleport there with the coordinates.
  -- anywhere: book it even when already near (an edge of the Mayday Rescue circle, which lands only right on it).
  function c:book(destination, free, anywhere)
    local here = self.lastSample
    local problem = self:shippingProblem()
    if not problem and not destination then problem = 'Pick a destination.' end
    if not problem then problem = self:maydayBars(destination) end
    if not problem and not anywhere and shipping.arrived(here, destination) then problem = destination.id == 'home' and 'You are already at your base.' or ('You are already in ' .. destination.name .. '.') end
    local fee = not problem and (free and 0 or self:relocationFee(here, destination, destination.kind)) or nil
    -- Quote and check eligibility against the original base. Only the
    -- booked coordinates change, including those shown for manual entry.
    if not problem and destination.id=='home' and self.depotSite then
      destination,problem=require('earthFreight/depotArrival').target(self)
    end
    if not problem and not self:spend(fee, 'shipping') then problem = 'Not enough money. Relocating to ' .. destination.name .. ' costs ' .. dollars(fee) .. '.' end
    if problem then
      self.shippingFeedback = problem
      return false
    end
    self.booking = { id = destination.id, name = destination.name, region = destination.region, fee = fee,
      latitude = destination.latitude, longitude = destination.longitude, kind = destination.kind }
    self.bookingTeleportAt = nil
    self.shippingFeedback = 'Booked to ' .. destination.name .. ' for ' .. dollars(fee) .. '. Press Teleport there, or copy the coordinates into the BeamNG.Earth map.'
    self.diag:event('shipping_booked', destination.id .. ':' .. fee)
    return true
  end


  -- ===== Relocating with the big map ===============================================================================
  -- The player opens the big map (BeamNG.Earth's world map), right-clicks anywhere and presses Teleport here. That
  -- teleport strands them as any unbooked one does (teleported), and a pop-up asks them to pay the relocation fee for
  -- it, worked out from where they left, as a booking would have cost. Pay makes it a relocation like any other:
  -- the stranding is lifted and the car settles in (landing). Go back takes them back where they left, free.

  -- Why the relocation here can't be paid for now, or nil when it can.
  function c:payHereProblem(here, fee)
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived then return 'Relocation is unavailable right now.' end
    if self.hire then return self:awayText() end
    if self.onFoot then return ON_FOOT end
    if self.load then return 'Cargo cannot be relocated. Go back to deliver it.' end
    if self.pendingParts or self.pendingCar or self.pendingTrailerParts or self.pendingTrailer then return 'Settle your garage bill on the Garage tab first.' end
    local barred = self:maydayBars({ latitude = here.latitude, longitude = here.longitude })
    if barred then return barred end
    if not self:canAfford(fee) then
      return 'Not enough money: relocating here costs ' .. dollars(fee) .. '. You need '
        .. dollars(fee - self.profile.progression.balance) .. ' more, so go back.'
    end
    return nil
  end

  -- The place a spot is in, for the pop-up and the welcome: the nearest town, or its region when far from one.
  local function spotName(point)
    places.ensure(point)
    local near = places.nearest(point, 1)[1]
    if not near then return 'somewhere remote', 'somewhere remote' end
    if near.metres < 50000 then return near.place.name, near.place.region end
    return near.place.region, near.place.region
  end

  -- Pay: the fee from where the player left to where the car is now.
  function c:payRelocation()
    local from, here = self.stranded, self.lastSample
    if not from or self.booking or not (here and here.valid and location.valid(here)) then return false end
    if self.strandedAt and self.clock - self.strandedAt < M.PAY_WAIT_SECONDS then return false end
    local fee, sponsor = self:mapRelocationFee(from, here)
    local problem = self:payHereProblem(here, fee)
    if not problem and not self:spend(fee, 'shipping') then problem = 'Not enough money: relocating here costs ' .. dollars(fee) .. '.' end
    if problem then
      self.shippingFeedback = problem
      return false
    end
    local name, region = spotName(here)
    self:pauseTour(from)
    self.stranded, self.strandedAt, self.goingBackAt, self.shippingFeedback = nil, nil, nil, nil
    self.landing = { latitude = here.latitude, longitude = here.longitude, at = self.clock, name = name, region = region }
    -- Within reach of the town sponsoring relocations, the town paid.
    local paid = sponsor and (sponsor.name .. ' paid for your relocation.') or ('You paid ' .. dollars(fee) .. '.')
    self:showFlash('delivered', 'RELOCATED TO ' .. name:upper(), paid .. ' Welcome to ' .. region .. '. Find a load in town.')
    self:autoSaveSoon('your relocation')
    self.diag:event('shipped', 'map:' .. fee .. ' at ' .. coordinates(here))
    return true
  end

  -- Go back: Earth teleports the car back where it left, free. Back there, the stranding is lifted (unstrand).
  function c:goBackUnpaid()
    local from = self.stranded
    if not from or self.booking or self.error then return false end
    if self.onFoot then
      self.shippingFeedback = ON_FOOT
      return false
    end
    local ok, why, detail = false, 'teleport_missing', nil
    if self.adapter.teleport then ok, why, detail = self.adapter:teleport(from, 'Worldwide Trucking: where you left') end
    self.diag:event('go_back_unpaid', ok and coordinates(from) or (tostring(why) .. ':' .. tostring(detail or '')), ok and 'I' or 'W')
    self.goingBackAt = ok and self.clock or nil
    self.shippingFeedback = not ok and ('BeamNG.Earth did not take the teleport. Paste ' .. coordinates(from)
      .. ' into its map to go back.') or nil
    return ok == true
  end

  -- On foot, a teleport takes only the walker: the car stays where it was left, so the player is taken back to it
  -- (nobody relocates on foot). The pop-up shows the car's coordinates and Copy, in case Earth's teleport fails.
  function c:walkedAway(sample)
    local car = self.footCar
    local away = car and location.distance(sample, car)
    if not away or away <= M.FOOT_FAR_METRES then return end
    self.footJumped = true
    self.diag:event('walked_away', coordinates(car) .. ' -> ' .. coordinates(sample), 'W')
    -- Already on the way back: Earth is still loading.
    if self.footBackAt and self.clock - self.footBackAt < TELEPORT_WAIT_SECONDS then return end
    self:showFlash('cancelled', 'BACK TO YOUR TRUCK', 'Teleporting on foot leaves your truck behind, so you are going back to it.'
      .. ' To move your truck, get in it and use the Relocate tab.')
    self:goBackToCar()
  end

  -- Back to my truck: Earth teleports the walker to the car. Free.
  function c:goBackToCar()
    local car = self.footCar
    if not car or not self.onFoot then return false end
    local ok, why, detail = false, 'teleport_missing', nil
    if self.adapter.teleport then ok, why, detail = self.adapter:teleport(car, 'Worldwide Trucking: your truck') end
    self.diag:event('back_to_car', ok and coordinates(car) or (tostring(why) .. ':' .. tostring(detail or '')), ok and 'I' or 'W')
    self.footBackAt = ok and self.clock or nil
    self.footFeedback = not ok and 'BeamNG.Earth did not take the teleport. Copy your truck\'s coordinates and paste them into its map.' or nil
    return ok == true
  end

  -- The pop-up while on foot far from the car, or nil.
  function c:footAwayView(current)
    local car = self.footCar
    local away = self.onFoot and car and current and location.distance(current, car)
    if not away or away <= M.FOOT_FAR_METRES then return nil end
    local teleporting = self.footBackAt ~= nil and self.clock - self.footBackAt < TELEPORT_WAIT_SECONDS
    return { latitude = car.latitude, longitude = car.longitude, distanceMetres = away, teleporting = teleporting or nil,
      backAllowed = not teleporting and self.adapter.teleport ~= nil, feedback = self.footFeedback }
  end

  -- The backup to the big map: teleport to coordinates pasted on the Relocate tab. Landing there is like the big
  -- map's Teleport here: the pop-up asks to pay (relocateHereView).
  function c:relocateTo(latitude, longitude)
    local point = { latitude = latitude, longitude = longitude }
    local problem = self:shippingProblem()
    if not problem and not location.valid(point) then problem = 'Those are not coordinates. Paste latitude, longitude, like -16.19, -67.73.' end
    local here = self.lastSample
    local d = not problem and here and here.valid and location.distance(here, point)
    if not problem and d and d <= odometer.SHORT_HOP_METRES then problem = 'That spot is less than ' .. distanceUnits.metres(odometer.SHORT_HOP_METRES, '%d') .. ' away. Drive there.' end
    if not problem and not self.adapter.teleport then problem = 'BeamNG.Earth cannot teleport right now. Copy the coordinates and paste them into its map.' end
    if problem then
      self.shippingFeedback = problem
      return false
    end
    local ok, why, detail = self.adapter:teleport(point, 'Worldwide Trucking: relocation')
    self.diag:event('relocate_to', ok and coordinates(point) or (tostring(why) .. ':' .. tostring(detail or '')), ok and 'I' or 'W')
    self.shippingFeedback = ok and 'Teleporting. Once the terrain loads, pay for the relocation in the pop-up.'
      or 'BeamNG.Earth did not take the teleport. Copy the coordinates and paste them into its map.'
    return ok == true
  end

  -- The pop-up while stranded, or nil.
  function c:relocateHereView(current)
    local from = self.stranded
    if not from or self.booking or not current or self.hire or self.state ~= 'READY' or not self.arrived then return nil end
    local goingBack = self.goingBackAt ~= nil and self.clock - self.goingBackAt < TELEPORT_WAIT_SECONDS
    local fee, sponsor = self:mapRelocationFee(from, current)
    local landing = self.strandedAt ~= nil and self.clock - self.strandedAt < M.PAY_WAIT_SECONDS
    local problem = not landing and self:payHereProblem(current, fee) or nil
    local name, region = spotName(current)
    return {
      name = name, region = region, fee = fee, sponsor = sponsor and sponsor.name or nil, distanceMetres = location.distance(current, from),
      latitude = from.latitude, longitude = from.longitude,
      landing = landing or nil, problem = problem, payAllowed = not landing and not goingBack and problem == nil,
      goingBack = goingBack or nil, backAllowed = not goingBack and self.adapter.teleport ~= nil,
      feedback = self.shippingFeedback,
    }
  end

  -- ===== Mayday Rescue (multiplayer): see mayday.lua ==============================================================
  -- The call out now, while this game's career is the server's.
  function c:maydayCall()
    return self.mp and self.mp.state == 'server' and self.mayday or nil
  end

  -- The run this player is on: { round, edge, at }, from landing on an edge of the current call's circle.
  function c:maydayRunning()
    local call, run = self:maydayCall(), self.maydayRun
    return call and call.state == 'open' and run and run.round == call.round and run or nil
  end

  -- Why an edge button can't be pressed now, or nil when it can.
  function c:maydayEdgeProblem(call)
    if not call then return 'No Mayday Rescue call is out right now.' end
    if call.state ~= 'open' then return 'This call is over. The next one goes out soon.' end
    if self.rockets then return rockets.MAYDAY_PROBLEM end
    if self.booking and self.booking.mayday then return nil end
    return self:shippingProblem()
  end

  -- Whether a relocation to a destination is barred: inside the circle of an open call, except to its edges.
  function c:maydayBars(destination)
    local call = self:maydayCall()
    if not destination or destination.id == 'mayday' or not mayday.inside(call, destination) then return nil end
    return 'Mayday Rescue is on near ' .. call.spot.name .. ': nobody can relocate inside its circle. Use the edge'
      .. ' buttons on the Mayday Rescue tab, or pick somewhere outside it.'
  end

  -- Earth still putting the car down on the edge it just landed on: the terrain loads and the car can be read a few
  -- hundred metres off for a moment, then back. Not a hop, as long as it stays by the landing spot (within twice the
  -- landing's reach: a landing can count from up to LAND_METRES out, and the odd reading lands on the other side).
  function c:maydaySettling(from, to)
    local l = self.landing
    if not (l and l.mayday and self.clock - l.at <= mayday.SETTLE_SECONDS) then return false end
    local near = function(p) local d = p and location.distance(p, l); return d ~= nil and d <= 2 * mayday.LAND_METRES end
    return near(from) and near(to)
  end

  -- A run starts: on an edge of the circle, now. The server hears of it, which starts its clock.
  function c:startMaydayRun(call, edge)
    -- The run is in one car: the one the player has now (see watchMayday).
    self.maydayRun = { round = call.round, edge = edge, at = self.clock, model = self.ownedParts and self.ownedParts.model }
    self.maydayClaim = nil
    self.mp:maydayStart(call.round, edge)
    local name = mayday.edgeName(edge):lower()
    self.maydayFeedback = nil
    self:showFlash('delivered', 'MAYDAY RESCUE: GO!', 'You are on the ' .. name .. ' edge, '
      .. distanceUnits.km(call.radiusKm, '%d') .. ' from the scene near ' .. call.spot.name .. '. Get there first for '
      .. dollars(call.reward) .. '. Teleporting or changing cars ends your run, but you can start again from any edge.')
    self.diag:event('mayday_start', call.round .. ':' .. edge)
  end

  -- A run ends without a win. why: 'teleport', 'hop', 'tow', 'heli', 'car'.
  local RUN_ENDED = {
    teleport = 'You teleported, so your Mayday Rescue run is over. Start again from any edge.',
    hop = 'Your car jumped ahead, so your Mayday Rescue run is over. Start again from any edge.',
    tow = 'Towing your car ended your Mayday Rescue run. Start again from any edge.',
    heli = 'Leaving your car for a helicopter or sightseeing ended your Mayday Rescue run. Start again from any edge.',
    car = 'Changing cars ended your Mayday Rescue run: a run is one car from the edge to the scene. Start again from any edge.',
    rockets = 'JATO rockets are not allowed online, so your Mayday Rescue run is over. Remove them and start again from any edge.',
  }
  function c:endMaydayRun(why)
    if not self.maydayRun then return end
    self.maydayRun, self.maydayClaim = nil, nil
    self.maydayFeedback = RUN_ENDED[why] or 'Your Mayday Rescue run is over.'
    if why == 'hop' or why == 'car' or why == 'rockets' then self:showFlash('cancelled', 'MAYDAY RUN OVER', self.maydayFeedback) end
    self.diag:event('mayday_run_ended', tostring(why))
  end

  -- The call this player was racing to ended under them: someone else got there first, or it moved on (nobody
  -- reached the scene in time). before is the call as it was when the run started, if this game still has it.
  function c:maydayCallEnded(before)
    local run, call = self.maydayRun, self.mayday
    self.maydayRun, self.maydayClaim = nil, nil
    local place = before and before.round == run.round and before.spot and before.spot.name
    local near = place and (' near ' .. place) or ''
    local why
    if call and call.round == run.round and call.state == 'won' then
      self.maydayFeedback = (call.winner or 'Someone else') .. ' reached the scene' .. near
        .. ' first, so your Mayday Rescue run is over. The next call goes out soon.'
      why = 'beaten'
    else
      self.maydayFeedback = 'Nobody reached the scene' .. near .. ' in time, so that call moved on and your Mayday '
        .. 'Rescue run is over. Check the Mayday Rescue tab for the new call.'
      why = 'moved_on'
    end
    self:showFlash('cancelled', 'MAYDAY RUN OVER', self.maydayFeedback)
    self.diag:event('mayday_run_ended', why)
  end

  -- An edge button: a free relocation to that edge (an empty car, as any relocation) and the teleport there, in one
  -- press. Already on that edge, the run starts from where the car is.
  function c:maydayEdge(edge)
    local call = self:maydayCall()
    local problem = self:maydayEdgeProblem(call)
    local spot = call and call.edges[edge]
    if not problem and not spot then problem = 'Pick north, east, south or west.' end
    if problem then
      self.maydayFeedback = problem
      return false
    end
    local name = mayday.edgeName(edge):lower()
    local here = self.lastSample
    if not self.booking and here and here.valid and (location.distance(here, spot) or math.huge) <= mayday.LAND_METRES then
      self:startMaydayRun(call, edge)
      return true
    end
    local b = self.booking
    if b and b.mayday and (b.mayday.edge ~= edge or b.mayday.round ~= call.round) then
      self.booking, self.bookingTeleportAt = nil, nil
      b = nil
    end
    if not b then
      -- Not the edge's exact point: two players on the same edge would land on top of each other.
      local land = mayday.landing(spot)
      if not self:book({ id = 'mayday', name = 'the ' .. name .. ' edge',
        region = call.spot.name .. (call.spot.region ~= '' and (', ' .. call.spot.region) or ''),
        latitude = land.latitude, longitude = land.longitude }, true, true) then
        self.maydayFeedback = self.shippingFeedback
        return false
      end
      self.booking.mayday = { round = call.round, edge = edge }
    end
    local ok = self:teleportToBooking()
    self.maydayFeedback = ok and ('Off to the ' .. name .. ' edge. The terrain takes a few seconds to load.')
      or (self.shippingFeedback or 'BeamNG.Earth did not take the teleport.')
    return ok
  end

  -- Every tick: at the scene on a run, the server is asked whether this player was first. Asked again if it doesn't
  -- answer, while the player is still there.
  function c:watchMayday()
    if self.maydayClaim and self.clock - self.maydayClaim.at > mayday.WIN_WAIT_SECONDS then self.maydayClaim = nil end
    local call, run = self:maydayCall(), self:maydayRunning()
    -- One car per run: picking another car (a bill for it opens) or a different model under the player ends it.
    if run and (self.pendingCar or (run.model and self.ownedParts and self.ownedParts.model ~= run.model)) then
      self:endMaydayRun('car')
      return
    end
    if not run or self.maydayClaim then return end
    local sample = self.lastSample
    if self.state ~= 'READY' or not self.arrived or self.stranded or self.hire or self.onFoot or self.load or self:awayFromJob()
        or type(sample) ~= 'table' or not sample.valid then return end
    local d = location.distance(sample, call.spot)
    -- Every POS_SECONDS, how far from the scene (to 100 m), for the standings everyone sees.
    if d and self.clock - (run.posAt or -math.huge) >= mayday.POS_SECONDS then
      run.posAt = self.clock
      self.mp:maydayPos(call.round, math.floor(d / 100 + 0.5) * 100)
    end
    if not d or d > mayday.WIN_METRES then return end
    self.maydayClaim = { round = call.round, at = self.clock }
    self.mp:maydayWin(call.round)
    self.maydayFeedback = 'You reached the scene! Checking with the server that you were first...'
    self.diag:event('mayday_reached', tostring(call.round))
  end

  -- The server's answer: this player won (the money comes as a reward), or why not.
  local NOT_WON = {
    beaten = 'Someone else reached the scene first. The next call goes out soon.',
    over = 'That call is over. Watch for the next one.',
    no_start = 'The server never heard you set off from an edge, so this run does not count. Start again from any edge.',
    too_fast = 'The server could not believe that run: it was too fast from the edge. Start again from any edge.',
    rockets = 'JATO rockets are not allowed online, so the server did not count that run. Remove them and start again from any edge.',
  }
  function c:maydayAnswered(d)
    local claim = self.maydayClaim
    if not d or not claim or d.round ~= claim.round then return end
    self.maydayClaim, self.maydayRun = nil, nil
    if d.ok then
      self.maydayFeedback = nil
      self:showFlash('delivered', 'MAYDAY RESCUE: YOU GOT THERE FIRST', self:named('Great driving') .. '. '
        .. dollars(d.reward or 0) .. ' is on its way to your money.')
      self.diag:event('mayday_won', tostring(d.round))
    else
      self.maydayFeedback = NOT_WON[d.why] or 'The server did not count that run.'
      self.diag:event('mayday_refused', tostring(d.why), 'W')
    end
  end

  -- Money from the server (a Mayday Rescue win, or Time Trials prizes): added once (by id), told in a toast, and saved, which tells the
  -- server it's paid. Waits until the career is in and the player is on the road.
  function c:watchReward()
    local r = self.mp and self.mp.reward
    if not r or not self.profile or self.error or self.state ~= 'READY' or not self.arrived then return end
    self.mp.reward = nil
    if r.id <= (self.profile.rewardId or 0) then return end
    self.profile.rewardId = r.id
    if r.amount > 0 then
      self:addMoney(r.amount)
      self:cashSound()
      -- What the server says it's for: a Mayday Rescue win, last week's Time Trials prizes, or both.
      if r.why == 'trials' then
        self:toast('info', 'Time Trials prize', dollars(r.amount) .. ' for your places on last week\'s Time Trials.')
      elseif r.why == 'vip' then
        self:toast('info', 'VIP Race Transit', dollars(r.amount) .. ' for getting your VIP there.')
      elseif r.why == 'prizes' then
        self:toast('info', 'Server prizes', dollars(r.amount) .. ' for your VIP Race Transit runs, Mayday Rescue or Time Trials wins.')
      else
        self:toast('info', 'Mayday Rescue', dollars(r.amount) .. ' for reaching the scene first.')
      end
      self.diag:event('reward', string.format('#%d %d %s', r.id, r.amount, tostring(r.why)))
    end
    self:autoSaveSoon('your reward')
  end

  -- This player's place in the standings, as '2nd', or nil when they're not in them yet.
  local function placeIn(standings)
    for i, e in ipairs(standings or {}) do if e.you then return mayday.ordinal(i) end end
    return nil
  end

  -- The Mayday Rescue tab.
  function c:maydayView(current)
    local call = self:maydayCall()
    if not call then return nil end
    local here = type(current) == 'table' and location.valid(current) and current or nil
    local away = here and location.distance(here, call.spot) or nil
    -- The off-road drop's arrow: the scene's bearing from the way the car points (or last went), 0 straight ahead.
    local bearing = away and away > 1 and location.bearing(here, call.spot) or nil
    local heading = self.lastSample and location.finite(self.lastSample.heading) and self.lastSample.heading or self.heading
    local problem = self:maydayEdgeProblem(call)
    local run = self:maydayRunning()
    local edges = {}
    for _, e in ipairs(mayday.EDGES) do
      local p = call.edges[e.id]
      edges[#edges + 1] = { id = e.id, name = e.name, allowed = problem == nil and p ~= nil,
        distanceMetres = here and p and location.distance(here, p) or nil }
    end
    return {
      round = call.round, open = call.state == 'open', name = call.spot.name, region = call.spot.region,
      story = call.story, reward = call.reward, winner = call.winner, racers = call.racers,
      radiusKm = call.radiusKm, winMetres = mayday.WIN_METRES, secondsLeft = mayday.secondsLeft(call, self.clock),
      scene = { latitude = call.spot.latitude, longitude = call.spot.longitude },
      distanceMetres = away, direction = bearing and location.compassPoint(bearing) or nil,
      arrow = bearing and heading and (bearing - heading) % 360 or nil,
      inside = here and mayday.inside(call, here) or false,
      running = run and { edge = mayday.edgeName(run.edge), seconds = math.max(0, self.clock - run.at) } or nil,
      checking = self.maydayClaim ~= nil or nil,
      standings = call.state == 'open' and #call.standings > 0 and call.standings or nil,
      place = run and placeIn(call.standings) or nil, field = #call.standings,
      edges = edges, problem = call.state == 'open' and problem or nil,
      booked = self.booking and self.booking.mayday and mayday.edgeName(self.booking.mayday.edge) or nil,
      feedback = self.maydayFeedback,
    }
  end

  -- ===== Relocate to a player (multiplayer) ======================================================================
  -- The Relocate tab lists the other players on the server by name and town. Picking one asks the server, which asks
  -- that player's game where it is; the answer comes back to this game only, and books the usual relocation (the same
  -- fee, an empty car, never on a job) to a spot LAND_BEHIND_METRES behind their car, and teleports there.
  M.FIND_WAIT_SECONDS = 10
  M.LAND_BEHIND_METRES = 20

  function c:otherPlayers()
    return self.mp and self.mp.state == 'server' and self.mp.players or nil
  end

  -- Asks where another player is, to relocate to them.
  function c:findPlayer(id)
    local who
    for _, p in ipairs(self:otherPlayers() or {}) do if p.id == id then who = p end end
    local problem = self:shippingProblem()
    if not problem and not who then problem = 'That player is not on the server any more.' end
    if not problem and self.finding then problem = 'Waiting for ' .. self.finding.name .. ' to answer.' end
    if problem then
      self.shippingFeedback = problem
      return false
    end
    self.finding = { id = id, name = who.name, at = self.clock }
    self.mp:find(id)
    self.shippingFeedback = 'Asking ' .. who.name .. ' where they are...'
    self.diag:event('find_player', tostring(id))
    return true
  end

  -- Their answer: book the relocation to them and teleport, or say why not.
  function c:playerFound(d)
    local f = self.finding
    if not f or type(d) ~= 'table' or tonumber(d.to) ~= f.id then return false end
    self.finding = nil
    local spot = d.ok == true and location.valid(d) and location.copy(d) or nil
    if not spot then
      self.shippingFeedback = d.why == 'off' and (f.name .. ' does not let other players relocate to them.')
        or d.why == 'gone' and (f.name .. ' is not on the server any more.')
        or (f.name .. ' is not driving their car right now. Try again in a moment.')
      return false
    end
    -- Never on top of their car: behind it, or to one side when its heading isn't known.
    local behind = location.finite(d.heading) and (d.heading + 180) % 360 or 180
    local land = location.destination(spot, behind, M.LAND_BEHIND_METRES) or spot
    if shipping.arrived(self.lastSample, land) then
      self.shippingFeedback = f.name .. ' is less than ' .. distanceUnits.km(math.floor(shipping.ARRIVE_METRES / 1000), '%d') .. ' away. Drive to them.'
      return false
    end
    places.ensure(land)
    local near = places.nearest(land, 1)[1]
    local booked = self:book({ id = 'player', name = f.name,
      region = near and (near.place.name .. ', ' .. near.place.region) or 'somewhere remote',
      latitude = land.latitude, longitude = land.longitude })
    if not booked then return false end
    local fee = self.booking.fee
    local ok = self:teleportToBooking()
    if ok then self.shippingFeedback = 'Off to ' .. f.name .. ' for ' .. dollars(fee) .. '. The terrain takes a few seconds to load.' end
    return ok
  end

  function c:watchFind()
    if self.finding and self.clock - self.finding.at > M.FIND_WAIT_SECONDS then
      self.shippingFeedback = self.finding.name .. '\'s game did not answer. Try again.'
      self.finding = nil
    end
  end

  -- Someone wants to relocate to this player: where the car is, unless it's turned off or the player is away from it.
  function c:answerLocate(ask)
    if not ask or not self.mp then return end
    local sample = self.lastSample
    if not self.mp:findable() then
      self.mp:here({ ask = ask.ask, ok = false, why = 'off' })
      return
    end
    if self.state ~= 'READY' or not self.arrived or self.hire or self.onFoot or type(sample) ~= 'table' or not sample.valid then
      self.mp:here({ ask = ask.ask, ok = false, why = 'away' })
      return
    end
    local heading = location.finite(sample.heading) and sample.heading or self.heading
    self.mp:here({ ask = ask.ask, ok = true, latitude = sample.latitude, longitude = sample.longitude, heading = heading })
    self:toast('info', 'A trucker is on the way', ask.name .. ' is relocating to you. Turn this off on the Relocate tab.', 8)
    self.diag:event('located', ask.name)
  end

  function c:setFindable(on)
    if not self.mp or self.mp.state ~= 'server' then return false end
    self.mp:setFindable(on == true)
    self.shippingFeedback = on and 'Other players can relocate to you.' or 'Other players can no longer relocate to you.'
    return true
  end

  -- The players on the Relocate tab, with roughly what it costs to reach each (from their town; the real fee is
  -- worked out from where they are when you press Join).
  function c:playersView(current, problem)
    local list = self:otherPlayers()
    if not list then return nil end
    local rows = {}
    for _, p in ipairs(list) do
      local fee = p.near and self:relocationFee(current, p.near) or nil
      rows[#rows + 1] = { id = p.id, name = p.name, town = p.town, region = p.region, doing = p.doing, fee = fee, wins = p.wins,
        distanceMetres = p.near and location.distance(current, p.near) or nil,
        allowed = problem == nil and not self.finding and (fee == nil or self:canAfford(fee)) }
    end
    return { list = rows, findable = self.mp:findable(), finding = self.finding and self.finding.name or nil }
  end

  -- Asks Earth to take the car to the booked destination, as pasting its coordinates into Earth's
  -- map does. Landing there uses up the booking, seen in teleported.
  function c:teleportToBooking()
    if self.bulkLoad then self.shippingFeedback='Unload your bulk fuel first.' return false end
    local b = self.booking
    if not b or self.error or self.state ~= 'READY' or not self.adapter.teleport then return false end
    if self.onFoot then
      self.shippingFeedback = ON_FOOT
      return false
    end
    if b.id=='home' and self.depotSite and not b.thief then
      local target,problem=require('earthFreight/depotArrival').target(self)
      if not target then self.shippingFeedback=problem; return false end
      b.latitude,b.longitude=target.latitude,target.longitude
    end
    local ok, why, detail = self.adapter:teleport(b, 'Worldwide Trucking: ' .. b.name)
    if ok and b.id=='home' and self.depotSite and not b.thief then
      b.roadside=self.depotSite.depot
      b.vehicleId=self.lastSample and self.lastSample.vehicle and self.lastSample.vehicle.id
    end
    self.diag:event('teleport_to_booking', ok and b.id or (tostring(why) .. ':' .. tostring(detail or '')), ok and 'I' or 'W')
    self.bookingTeleportAt = ok and self.clock or nil
    -- On the way, the HUD says so under the button for as long as the button rests.
    self.shippingFeedback = not ok and 'BeamNG.Earth did not take the teleport. Copy the coordinates into its map instead.' or nil
    return ok == true
  end

  -- Cancels a booking not yet used and refunds its fee.
  function c:cancelShipping()
    if not self.booking or not self.profile or self.error then return false end
    self:addMoney(self.booking.fee)
    self.shippingFeedback = 'Booking cancelled. ' .. dollars(self.booking.fee) .. ' refunded.'
    self.diag:event('shipping_cancelled', self.booking.id)
    self.booking, self.bookingTeleportAt = nil, nil
    return true
  end

  function c:observe(sample, dt)
    self.lastSample = sample
    self.diag:event('earth', tostring(sample.reason or 'available') .. ':' .. tostring(sample.detail or sample.source or ''))
    if not self.configuration then self:transition('CONFIG_REQUIRED', 'configuration'); return end
    if self.error then self:transition('ERROR', self.error); return end
    if not sample.valid or not location.valid(sample) then
      self:interrupt(sample.reason or 'position_invalid'); return
    end
    -- The places around the player, wherever in the world they are.
    places.ensure(sample)
    -- Any valid vehicle position starts the session: saving and driving work wherever the vehicle is.
    if not self.profile then
      self.profile = persistence.newProfile(self.creationBase, sample, sample.vehicle, STARTING_MONEY)
      self.profile.atStart = true
      -- A new season on a server: the World Tour carries on from the last one.
      local carried = self.mp and self.mp.carriedTour
      if carried then
        self.profile.progression.worldTour = require('earthFreight/worldTour').carry(carried.tour, carried.at)
        self.mp.carriedTour = nil
      end
      self.unsavedBase = location.copy(self.profile.base)
      self.diag:event('profile_initialised', 'default (in memory, not yet saved)')
    end
    self.sessionVerified = true
    -- Arriving within the radius of the resume point, usually by teleporting there from the map,
    -- confirms the player is back where they left off.
    self:checkArrival(sample)
    if self.arrived then self:drive(sample, dt) end
    self:transition('READY', 'verified')
  end

  function c:checkArrival(sample)
    if not self.arrived and self.startupTarget then
      local away = location.distance(sample, self.startupTarget)
      local repositioning = self.depotResume and self.depotResume.mode == 'placing_home'
      if away and (repositioning or away <= self.configuration.resumeRadiusMetres) and self:depotArrivalReady(sample) then
        self.arrived = true
        self.odometer:reset()
        -- Usually by Earth's teleport, which can leave the free camera on.
        self:cameraSettle(camera.LONG_CHECKS, true)
        if self.mode == 'start' then
          local town = self:startTown()
          self:showFlash('delivered', self:named('Welcome to ' .. (town or 'your start')):upper(),
            'Your starter car needs a radiator: press Buy parts on the Garage tab, fit one, then pay there.')
        else
          self:showFlash('delivered', self:named('Welcome back'):upper(),
            (self.depotResume and self.depotResume.mode == 'exterior'
              and ((self.depotResume.reason or '') .. ' Your truck resumed at a clear depot entrance.')
              or self.insideDepotRigHold and 'Restoring your vehicle in the depot.' or 'You are where you last saved.')
            .. (self.refunded and (' Buying cargo has been replaced by job boards, so the cargo you bought was taken off and its '
              .. dollars(self.refunded) .. ' refunded. Find a job on the Jobs page.') or ''))
        end
        self.diag:event('arrived', string.format('%.1f m', away))
      end
    end
  end

  -- Start here: on a new game, makes wherever the player stands their start, and starts there. A
  -- new game later starts there again. Like everything else, it is kept by Save.
  function c:startHereAllowed()
    return self.state == 'READY' and self.mode == 'start' and not self.arrived and not self.error and self.profile ~= nil
  end

  function c:startHere()
    if not self:startHereAllowed() then return false end
    local fresh = self.adapter:sample()
    if not fresh.valid or not location.valid(fresh) then
      self.lastSample = fresh
      self:interrupt(fresh.reason or 'position_invalid')
      self.diag:event('start_here_rejected', fresh.reason or 'position_invalid', 'W')
      return false
    end
    places.ensure(fresh)
    local spot = location.copy(fresh)
    self.profile.base, self.profile.resume = location.copy(spot), location.copy(spot)
    self.creationBase, self.startupTarget, self.unsavedBase = location.copy(spot), location.copy(spot), location.copy(spot)
    self.teleportAskedAt, self.teleportFeedback = nil, nil
    self.lastSample = fresh
    self.diag:event('start_here', string.format('%.8f,%.8f', spot.latitude, spot.longitude))
    self:checkArrival(fresh)
    return self.arrived
  end

  -- Where the player is: the place whose arrival circle they are in, once arrived.
  function c:here()
    local sample = self.lastSample
    if self.state ~= 'READY' or not self.arrived or not sample or not sample.valid then return nil end
    return places.at(sample)
  end

  -- Why the player's own Waler can't load or unload yet: a hover counts as stopped, but it has to be on the ground.
  -- Nil on the ground, in any other vehicle, and when the height can't be read.
  function c:flyingProblem()
    if self.onFoot or not self.aircraft or not self.ownedParts or self.ownedParts.model ~= heli.PACKHORSE.model then return nil end
    local height = self.aircraft:height()
    return height and height > heli.LANDED_METRES and 'Land first: the Waler has to be on the ground.' or nil
  end

  -- Why taking or delivering a job at this place is not possible now, or nil when it is.
  function c:tradeProblem(place, allowOnFoot)
    if self.bulkLoad then return 'Unload your bulk fuel first.' end
    if self.insideDepotRigHold then return 'Finish restoring the depot rig before handling freight.' end
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived then return 'Jobs are unavailable right now.' end
    if self.hire then return self:awayText() end
    if self.onFoot and not allowOnFoot then return ON_FOOT end
    if self.vipRun then return 'Drop your VIP off first.' end
    if not place then return 'Drive into a town to find a job.' end
    if not allowOnFoot and not self.odometer:stopped() then return 'Stop the car to take or deliver a job.' end
    if not allowOnFoot and self:flyingProblem() then return self:flyingProblem() end
    if self.pendingParts or self.pendingCar or self.pendingTrailerParts or self.pendingTrailer then return 'Settle your garage bill first.' end
    if self.stranded then return 'You teleported without paying for a relocation. Pay in the pop-up, or go back to where you left from.' end
    return nil
  end

  -- Why taking a job at this place is not possible now, or nil when it is: in the car, stopped
  -- within pickupLogic.town.RADIUS of the town's pickup point (pickups.lua).
  function c:takeProblem(place)
    if self.bulkLoad then return 'Unload your bulk fuel first.' end
    local problem = self:tradeProblem(place)
    if problem then return problem end
    return self:pickupProblem(place, false)
  end

  -- What a board is seeded by: how many jobs the player has done, and whether they have used their
  -- one Roll since the last delivery. The roll is saved (progression.rolledAt), so reloading a save
  -- doesn't hand out another one (MadMerick, 24 Dec: unlimited rolls let you cheat out better jobs).
  function c:boardRolled()
    local progression = self.profile and self.profile.progression
    return progression ~= nil and progression.rolledAt ~= nil and progression.rolledAt == (progression.jobsDone or 0)
  end

  function c:boardSeed()
    local progression = self.profile and self.profile.progression
    local done = progression and progression.jobsDone or 0
    if not self:boardRolled() then return done end
    return done .. 'r1'
  end

  -- Roll on the jobs board: every board is dealt again, with new drop-offs and pay. Once between
  -- deliveries.
  function c:rollJobs()
    local progression = self.profile and self.profile.progression
    if not progression or self.load or self.pendingFreightTake or self:boardRolled() then return false end
    progression.rolledAt = progression.jobsDone or 0
    self.browsing, self.freightBoards = nil, {}
    return true
  end

  -- The job board of a place: its jobs, seeded by boardSeed, in the band picked on the Distance filter.
  function c:board(place)
    local seed, now = self:boardSeed(), self.now()
    local freight = self.freight
    -- A saved business may still be the active stop before live data is available.
    if place and place.type == 'business' and not freight then return {} end
    if not place or not freight or (place.type ~= 'business' and not freight:hasLocations()) then
      return self:withSpecialJobs(place, jobs.board(place, seed, self.needs, now, self.jobDistance))
    end
    local cache = self.freightBoards
    local function boardKey()
      return table.concat({place.id, place.latitude, place.longitude, self.jobDistance or 'any', seed,
        math.floor(now / jobs.SHORTAGE_SECONDS), freight.revision, #places.list}, ':')
    end
    local key = boardKey()
    if cache[key] then return self:withSpecialJobs(place, cache[key]) end
    if #cache >= 32 then cache = {}; self.freightBoards = cache end
    local board = jobs.board(freight:context(place), seed, self.needs, now, self.jobDistance,
      function(...) return freight:candidates(...) end,
      function(stop) return freight:context(stop) end)
    if place.type ~= 'business' then
      -- Keep the native town offers, including shortage priority and special routes.
      local townJobs = jobs.board(place, seed, self.needs, now, self.jobDistance)
      for _, job in ipairs(board) do townJobs[#townJobs + 1] = job end
      board = townJobs
    end
    -- Resolving the selected endpoints may itself have loaded town tiles.
    key = boardKey()
    cache[#cache + 1], cache[key] = key, board
    return self:withSpecialJobs(place, board)
  end

  function c:boardOrigin(here, current)
    if not current or not self.freight then return here end
    local selected = self.freightOriginSelected and self.freightOrigin
    local origins = self.freight:origins(here and here.id)
    local destination = self.onFoot and self.load and self.load.destination
    if destination and destination.type == 'business' and self.freight:proximity(destination, current, true) then
      return destination
    end
    if not self.onFoot and not selected and here and self.gpsTown == here.id and self:atPickup(here, current) then
      return here
    end
    local stop = not self.onFoot and selected and self.freight:proximity(selected, current, false) and selected
      or self.freight:nearPickup(current, origins, self.onFoot)
    if stop then
      if not self.freightOrigin or self.freightOrigin.id ~= stop.id then self.freightOriginSelected = nil end
      self.freightOrigin = stop
      return stop
    end
    if here and not self.freightOriginSelected and self:atPickup(here, current) then
      self.freightOrigin = nil
      return here
    end
    return self.freightOrigin or here or origins[1]
  end

  function c:freightInteractionProblem(place, stop, delivering)
    if stop and stop.source=='private_depot' and not (self.depot and self.depot.verified and not self.depot.preview) then
      return 'Wait for depot construction and collision checks.'
    end
    local close, metres, door, radius = self.freight:proximity(stop, self.lastSample, self.onFoot, nil, delivering)
    local problem = self:tradeProblem(place, self.onFoot and door)
    if not problem and self.onFoot then
      local parked = location.distance(self.footCar, self.freight:accessPoint(stop))
      if delivering then parked = math.min(parked or math.huge, location.distance(self.footCar, stop) or math.huge) end
      if not self.ownedParts or (parked or math.huge) > pickupLogic.freight.VEHICLE_RADIUS then
        problem = 'Park your truck within ' .. pickupLogic.freight.VEHICLE_RADIUS .. ' m of the business first.'
      elseif not close then
        problem = 'Walk up to the freight door at ' .. stop.name .. '.'
      end
    elseif not problem and not close then
      problem = 'Stop within ' .. radius .. ' m of ' .. stop.name .. ' to ' .. (delivering and 'deliver.' or 'collect.')
    end
    return problem, metres, door
  end

  function c:freightOffer(place, jobId)
    if not place then return nil end
    for _, job in ipairs(self:board(place)) do
      if job.id == jobId and job.origin then return job end
    end
  end

  function c:gpsToFreight(placeId, depotKey)
    local depots = self.freight and self.freight:depots(placeId)
    if not depots or self.hire or not self.adapter.setDestination then return false end
    for _, depot in ipairs(depots) do
      if not depotKey or depot.id == depotKey then
        return self.adapter:setDestination(self.freight:accessPoint(depot), depot.name)
      end
    end
    return false
  end

  function c:gpsToFreightCatalog(key)
    if not self.freight or self.hire or not self.adapter.setDestination then return false end
    local stop = (self.nearbyBusinessPins or {})[key] or (self.previousNearbyBusinessPins or {})[key]
    if stop then
      self.freightOrigin, self.freightOriginSelected = stop, true
      return self.adapter:setDestination(self.freight:accessPoint(stop), stop.name)
    end
    for _, row in ipairs(self.freight:catalogNearby(self.lastSample, 'approach')) do
      if row.place.id == key then
        self.freightOrigin, self.freightOriginSelected = row.place, true
        return self.adapter:setDestination(self.freight:accessPoint(row.place), row.place.name)
      end
    end
    return false
  end

  function c:gpsToFreightJob(jobId)
    local place = self:boardOrigin(self:here(), self.lastSample)
    local job = self:freightOffer(place, jobId)
    if not job or self.hire or not self.adapter.setDestination then return false end
    local point = job.origin.type == 'business' and self.freight:accessPoint(job.origin) or self:pickupSpot(job.origin)
    return self.adapter:setDestination(point, job.origin.name)
  end

  -- GPS on a job to a business, like GPS on a fuel run: shows the route, lights the job's GPS button and
  -- says where the GPS is set.
  function c:gpsToFreightDrop(jobId)
    local job = self:freightOffer(self:boardOrigin(self:here(), self.lastSample), jobId)
    if not job or self.hire or self.pendingFreightTake or not self.adapter.setDestination then
      self.gpsFeedback = 'The GPS cannot be set right now.'
      return false
    end
    local ok = self:routeFreightOffer(job) == true
    self.diag:event('gps', ok and ('job:' .. job.id) or 'job_failed', ok and 'I' or 'W')
    self.gpsTown, self.gpsContract, self.gpsDepot, self.gpsRun = nil, nil, nil, nil
    self.gpsMine, self.gpsPowerRun = nil, nil
    self.gpsPickup = nil
    self.vipGpsId, self.vipRouteId = nil, nil
    self.gpsJob = ok and job.id or nil
    local town = job.destination and self:jobTown(job.destination)
    local name = job.destination and job.destination.name or 'the delivery'
    if town and town.name ~= name then name = name .. ', ' .. (town.near and 'near ' or '') .. town.name end
    self.gpsFeedback = ok and ('The GPS shows the route to ' .. name .. '.') or 'Could not set the GPS.'
    return ok
  end

  function c:withSpecialJobs(place, list)
    -- The special delivery's two cards (special.lua), while it is shown to this player.
    if place and place.type ~= 'business' and self:specialShown() then
      local combined = {}
      for _, job in ipairs(list) do combined[#combined + 1] = job end
      list = combined
      for _, job in ipairs(contracts.special.jobs(place)) do list[#list + 1] = job end
    end
    return list
  end

  -- Whether the special delivery is shown: to the server's admins online, or with its switch in config.json in single
  -- player, until contracts.special.OPEN shows it to everyone.
  function c:specialShown()
    local online = self.mp ~= nil
    return contracts.special.visible(online, online and self.mp.state == 'server' and self.mp.admin ~= nil,
      self.configuration and self.configuration.specialDelivery)
  end

  -- Why the desert's dangerous contract can't be taken yet (RUNS_PER_DAY done in the last day), or nil.
  function c:specialWait()
    local _, opensAt = contracts.special.recentRuns(self.specialRuns, self.now())
    if not opensAt then return nil end
    local minutes = math.max(1, math.ceil((opensAt - self.now()) / 60))
    local h, m = math.floor(minutes / 60), minutes % 60
    -- MadMerick (27 Nov): said plainly on the card, as a countdown.
    local runs = contracts.special.RUNS_PER_DAY
    return 'Time to next precursor drop: ' .. (h > 0 and (h .. ' h ') or '') .. m .. ' min. You get '
      .. (runs == 1 and 'one paid drop' or (runs .. ' paid drops')) .. ' every 24 hours, and you have made '
      .. (runs == 1 and 'it' or 'them') .. '.'
  end

  -- The Distance filter: 'short', 'medium' or 'long' sends every town job that far; anything else
  -- shows the usual mix. The HUD keeps the choice and sends it again when it opens.
  function c:setFreightPanel(panel)
    if panel ~= 'town' and panel ~= 'route' then panel = nil end
    if panel ~= self.freightPanel then
      self.freightPanel, self.browsing, self.nearbySnapshot = panel, nil, nil
    end
  end

  function c:setJobDistance(distance, explicit)
    self.jobDistance = jobs.DISTANCES[distance] and distance or nil
    self.browsing, self.nearbySnapshot = nil, nil
    if explicit and self.freightPanel == 'route' and self.freight
        and self.arrived and self.lastSample and self.lastSample.valid then
      self:refreshNearby(self.lastSample, true)
    end
    return true
  end

  -- The road km measured between a town job's two towns, or nil: not measured yet, or not a town job
  -- (an off-road drop has no road, a fuel run goes by a depot, a contract is its own road).
  function c:jobRoadKm(job)
    if job.drop or job.contract or job.fuelRun or job.powerRun then return nil end
    return roadLengths.lookup(self:roadList(), job.from, job.to)
  end

  -- The job as it is paid: by the measured road where there is one, never less than the estimate.
  function c:pricedJob(job)
    local road = self:jobRoadKm(job)
    if not road or road <= job.km then return job, road end
    local out = {}
    for k, v in pairs(job) do out[k] = v end
    out.km = road
    return out, road
  end

  -- What a job on the board pays the player's car now: how many units of its good fit, and the pay.
  function c:jobQuote(job)
    local road
    job, road = self:pricedJob(job)
    local good = goods.get(job.good)
    -- A hitched trailer adds its room to the car's. A dangerous contract only loads the car: its
    -- teleport to the start leaves the trailer behind.
    local units, slots, kg, inTrailer = trailers.fits(self:space(), not job.contract and self:trailerSpace() or nil, good)
    -- The special delivery: no more than its cap buys (special.lua's MAX_COST).
    if job.special and units > contracts.special.maxUnits(good) then
      units = contracts.special.maxUnits(good)
      slots, kg = units * good.slots, units * good.kg
    end
    -- Ends inside the player's base circle pay more (magnate.lua).
    local quote = job.fuelRun and fuelruns.quote(job, units, self:baseShareFunction())
      or job.powerRun and require('earthFreight/powerruns').quote(job, units, self:baseShareFunction())
      or jobs.quote(job, units, self.needs, self.now(), self:baseShareFunction())
    quote.units, quote.slots, quote.kg, quote.trailerUnits = units, slots, kg, inTrailer
    quote.roadKm = road
    -- Delivering in someone else's turf pays them the toll: at the drop-off town, or for an off-road drop the town it
    -- was taken in (what the server checks). Dangerous contracts pay none.
    if not job.contract then
      quote.pay, quote.toll = self:applyToll(quote.pay, job.destination or places.get(job.drop and job.from or job.to))
    end
    return quote
  end

  -- Business offer IDs carry their origin, even if a different stop has taken HUD focus.
  function c:freightOfferOrigin(key, here)
    if not self.freight then return nil end
    if self.freightOrigin and self.freightOrigin.id == key then return self.freightOrigin end
    for _, stop in ipairs(self.freight:origins(here and here.id)) do
      if stop.id == key then return stop end
    end
  end

  -- Takes a job from the board here: the car is filled with its good, or the share of a full load
  -- picked on the slider (a percentage, 100 when not given), and its pay is locked in.
  function c:takeJob(jobId, share, measured, acceptedOffer)
    if self.survey.pending then return false end
    if self.bulkLoad then return false end
    if self.pendingFreightTake and not measured then return false end
    share = share or 100
    local here = self:freightTownHere(self:here())
    local key = jobId and jobId:match('^route_([a-f0-9]+)_')
    if key and #key ~= 32 then key = nil end
    local place, job
    if key then
      place = acceptedOffer and acceptedOffer.origin or self:freightOfferOrigin(key, here)
      job = acceptedOffer or self:freightOffer(place, jobId)
      if not measured then self.diag:event('freight_take_request', (self.onFoot and 'foot ' or 'cab ') .. jobId) end
    else
      place = self:boardOrigin(here, self.lastSample)
      if place then
        for _, offer in ipairs(self:board(place)) do if offer.id == jobId then job = offer; break end end
      end
    end
    local problem
    local depot = job and job.origin and job.origin.type == 'business' and job.origin
    if key then
      if place then problem = self:freightInteractionProblem(place, place)
      else problem = 'Return to the business pickup to take this job.' end
    elseif depot then
      problem = self:freightInteractionProblem(place, depot)
    else
      problem = self:takeProblem(here)
    end
    if not problem and self.load then problem = 'You already have a job. Deliver it or abandon it first.' end
    if not problem and self.rockets then problem = rockets.TAKE_PROBLEM end
    if not problem and not job then problem = 'That job is no longer on the board.' end
    local quote = job and not problem and self:jobQuote(job) or nil
    local good = job and goods.get(job.good)
    if quote and quote.units == 0 and good.kind == 'fluid' then
      problem = good.name .. ' needs a fluid tank. Drive a tanker, or press Buy parts on the Garage tab, fit a Cargo Load fluid tank and pay for it there.'
    elseif quote and quote.units == 0 then
      problem = 'Not enough cargo space or payload for ' .. good.name:lower() .. ': one unit takes ' .. good.slots
        .. (good.slots == 1 and ' slot' or ' slots') .. ' and ' .. require('earthFreight/measurements').kilograms(good.kg) .. '. Fit a cargo box in the parts menu.'
    end
    if not problem and job.contract and not job.special and not self:canAfford(contracts.FEE) then
      problem = 'Not enough money. The relocation to the start of a dangerous contract costs ' .. dollars(contracts.FEE) .. '.'
    end
    if problem then
      self.tradeFeedback = problem
      if key then self.diag:event('freight_take_rejected', jobId .. ': ' .. problem, 'W') end
      return false
    end
    if job.origin and not measured and not quote.roadKm and self.configuration.autoGps and self.adapter.setRoute
        and self:routeFreightOffer(job, true) and self.roadMeasure and self.roadMeasure.jobId == job.id then
      self.pendingFreightTake = { id = job.id, share = share, offer = depot and job }
      if key then self.diag:event('freight_take_route', jobId) end
      self.tradeFeedback = 'Checking the road distance before collecting.'
      return true
    end
    self.pendingFreightTake = nil
    local destination = job.destination or places.get(job.to)
    local full = quote.units
    local units, pay = jobs.share(quote.units, quote.pay, share)
    if job.origin then
      self.diag:event('freight_quote_locked', string.format('%s | %d%% | estimate %.3f km | road %.3f km | %d units | $%d',
        job.id, share, job.km, quote.roadKm or 0, units, pay))
    end
    -- The special delivery's load is bought here: paid for in full, and the shed pays its multiple of that.
    if job.special then
      local wait = self:specialWait()
      if wait then
        self.tradeFeedback = wait
        return false
      end
      quote.cost = contracts.special.cost(good, units)
      pay = contracts.special.pay(quote.cost)
      if not self:canAfford(quote.cost) then
        self.tradeFeedback = 'Not enough money: that much ' .. good.name:lower() .. ' costs ' .. dollars(quote.cost)
          .. '. Take less with the Load slider.'
        return false
      end
    end
    quote.units, quote.slots, quote.kg, quote.pay = units, units * good.slots, units * good.kg, pay
    if self:policyActive() and not job.contract and not job.special and self:rigNeedsRepair(true) then
      self.tradeFeedback='Repair your rig before accepting freight.'
      return false
    end
    self.load = { good = good.id, units = quote.units, slots = quote.slots, kg = quote.kg, pay = quote.pay,
      from = place.id, to = destination.id, drivenKm = 0, drop = location.copy(job.drop), toll = quote.toll }
    -- A town job is paid by its measured road; one not measured yet is measured once the GPS plans it.
    if job.origin then
      local function endpoint(stop, point)
        return { id = stop.id, type = stop.type, name = stop.name, latitude = point.latitude,
          longitude = point.longitude, boost = stop.boost }
      end
      local from, to = self:freightRoutePoints(job)
      self.load.origin, self.load.destination = endpoint(job.origin, from), endpoint(job.destination, to)
      if destination.type == 'town' and self.townSite then
        local resolved = self.pickupSpots and self.pickupSpots[destination.id]
        self.load.destination = endpoint(destination, destination)
        self.load.destination.access = location.copy(resolved)
        self.load.destination.accessPending = not resolved or nil
      end
      self.load.jobId, self.load.freight, self.load.roadKm = job.id, true, quote.roadKm
    elseif not job.drop and not job.contract and not job.fuelRun then
      if quote.roadKm then self.load.roadKm = quote.roadKm else self.load.estimateKm = job.km end
    end
    -- Split between the car and the trailer, each loaded to the same share of its room.
    local inTrailer = trailers.split(units, full, quote.trailerUnits)
    if inTrailer > 0 then self.load.trailerUnits = inTrailer end
    self.abandonArmed = false
    if job.contract then return self:takeContract(job, good, quote) end
    self:policyStart()
    self:cabCue('manifest')
    self:applyWeight()
    if job.drop then
      -- No GPS: an off-road drop is found by the arrow on the Route tab, whose card says so. The job
      -- card above the tabs already shows the load, where it goes and the pay, so no message repeats it.
      self.tradeFeedback = nil
      self.diag:event('job_taken', string.format('%s x%d %s -> drop %.5f,%.5f for %d', good.id, quote.units, place.id,
        job.drop.latitude, job.drop.longitude, quote.pay))
      self:saveNowOrSoon('your new job')
      return true
    end
    -- The job card shows the load and the pay; a message is only needed when the GPS could not be set.
    self.tradeFeedback = nil
    -- A real business in that town, when one was found before; otherwise the HUD looks for one.
    if not job.origin then
      local known = self:businesses()[business.key(destination.id, good.id)]
      if known and not known.none then self.load.business = business.clean(known, destination) end
    end
    if self.onFoot and depot then
      self.freightGpsPending = true
      self.tradeFeedback = 'Freight collected. Get back in your truck to load it.'
    elseif not (measured and quote.roadKm) then
      self:gpsToJob()
    end
    if depot then self.diag:event('freight_collected', depot.name) end
    self.diag:event('job_taken', string.format('%s x%d %s -> %s for %d', good.id, quote.units, place.id, destination.id, quote.pay))
    self:saveNowOrSoon('your new job')
    return true
  end

  -- Sets the GPS to the job's drop-off: its business when it has one, else its town's pickup point.
  function c:gpsToJob(requested)
    if self.bulkLoad then return require('earthFreight/corporationFuel').navigate(self) end
    local load = self.load
    if not load or load.drop or (not requested and not self.configuration.autoGps)
        or not self.adapter.setDestination then return false end
    if requested and (self.state ~= 'READY' or not self.arrived or self.hire or self:awayFromJob()) then return false end
    local town = load.destination or places.get(load.to)
    local spot, access = self:jobDropSpot(true)
    local name = load.business and (load.business.name .. ', ' .. town.name) or town.name
    local ok, why = self.adapter:setDestination(spot, name)
    if ok then
      self.freightGpsAccess = access
      if load.estimateKm then self:measureRoad(load.from, load.to, spot) end
    end
    self.gpsTown, self.gpsContract, self.gpsFeedback = ok and not load.business and town.id or nil, nil, nil; self.gpsJob = nil
    self.gpsPickup = nil
    self.vipGpsId, self.vipRouteId = nil, nil
    if not ok then self.tradeFeedback = 'Set the GPS yourself: copy the drop-off coordinates on the Jobs page.' end
    self.diag:event('gps', ok and (load.business and ('business:' .. town.id) or town.id) or tostring(why), ok and 'I' or 'W')
    return ok == true
  end

  -- The depot loads file (depotController.lua): how many reloads in a row didn't finish inside the depot, on this PC.
  function c:depotLoadFile(write)
    if not deps.io then return nil end
    if write then
      return pcall(function()
        deps.io.mkdir('/settings/earthFreight')
        deps.io.write(M.DEPOT_LOADS_FILE, write)
      end)
    end
    local ok, value = pcall(function() return deps.io.exists(M.DEPOT_LOADS_FILE) and deps.io.read(M.DEPOT_LOADS_FILE) end)
    return ok and type(value) == 'table' and value or {}
  end

  -- The Time Trials ghosts file (trialRuns.lua): read once, written when a new best path is kept or the choice changes.
  function c:ghostFile(write)
    if not deps.io then return nil end
    if write then
      return pcall(function()
        deps.io.mkdir('/settings/earthFreight')
        deps.io.write(GHOSTS_FILE, write)
      end)
    end
    local ok, value = pcall(function() return deps.io.exists(GHOSTS_FILE) and deps.io.read(GHOSTS_FILE) end)
    return ok and type(value) == 'table' and value or nil
  end

  -- The road lengths measured so far, read from their file the first time.
  function c:roadList()
    if not self.roadPairs then
      local saved
      if deps.io then
        local ok, value = pcall(function() return deps.io.exists(ROADS_FILE) and deps.io.read(ROADS_FILE) end)
        saved = ok and value or nil
      end
      self.roadPairs = roadLengths.clean(saved)
    end
    return self.roadPairs
  end

  function c:rememberRoad(from, to, km)
    if not roadLengths.remember(self:roadList(), from, to, km, self.now()) or not deps.io then return end
    pcall(function()
      deps.io.mkdir('/settings/earthFreight')
      deps.io.write(ROADS_FILE, { pairs = self.roadPairs })
    end)
  end

  -- Starts measuring the road from town fromId to town toId, whose GPS point is point: watchRoad reads
  -- the route Earth plans. Only with an Earth that can say (the adapter's gpsRouteLength).
  function c:measureRoad(fromId, toId, point)
    self.roadMeasure = nil
    local sample = self.lastSample
    if not self.adapter.gpsRouteLength or not roadLengths.key(fromId, toId) or not location.valid(point)
        or not sample or not sample.valid or not location.valid(sample) then return false end
    self.roadMeasure = { from = fromId, to = toId, point = location.copy(point), start = location.copy(sample),
      at = self.clock, checked = -math.huge }
    return true
  end

  function c:freightRoutePoints(job)
    local origin, destination = job.origin, job.destination
    local from = origin.type == 'business' and origin or self:pickupSpot(origin)
    local to = destination.type == 'business' and destination or self:pickupSpot(destination)
    return from, to
  end

  function c:routeFreightOffer(job, forAcceptance)
    if self.hire or self.pendingFreightTake or not self.adapter.setDestination then return false end
    local from, to = self:freightRoutePoints(job)
    local access = job.destination.type == 'business' and self.freight:accessPoint(job.destination) or to
    local key = roadLengths.key(job.from, job.to)
    if self.clock >= (self.freightFailureReset or 0) then
      self.freightRoadFailures, self.freightFailureReset = {}, self.clock + roadLengths.WAIT_SECONDS
    end
    local active = self.roadMeasure
    if active and active.jobId and active.from == job.from and active.to == job.to then
      active.jobId = job.id
      return true
    end
    local failedAt = self.freightRoadFailures[key]
    if self:jobRoadKm(job) or failedAt and self.clock - failedAt < roadLengths.WAIT_SECONDS
        or not self.adapter.setRoute or not self.adapter.gpsRouteLength then
      return not forAcceptance and self.adapter:setDestination(access, job.destination.name)
    end
    if not self.adapter:setRoute({ { point = from, name = job.origin.name }, { point = to, name = job.destination.name } }) then
      self.freightRoadFailures[key] = self.clock
      return not forAcceptance and self.adapter:setDestination(access, job.destination.name)
    end
    self.roadMeasure = { from = job.from, to = job.to, point = location.copy(to), start = location.copy(from),
      at = self.clock, checked = -math.huge, jobId = job.id }
    return true
  end

  -- Reads the road length of the route being measured, once a second, and remembers it. A job taken
  -- before its road was measured is paid more if the road is longer than the estimate, never less.
  -- Gives up quietly when Earth plans nothing in time, the GPS goes elsewhere or the route is odd.
  function c:watchRoad()
    local m = self.roadMeasure
    if not m or not m.jobId and self.pendingFreightTake then
      local pending = self.pendingFreightTake
      self.pendingFreightTake = nil
      if pending then self:takeJob(pending.id, pending.share, true, pending.offer) end
      return
    end
    if self.clock - m.checked < roadLengths.CHECK_SECONDS then return end
    m.checked = self.clock
    local ok, metres, why = pcall(self.adapter.gpsRouteLength, self.adapter, m.point, m.jobId and m.start or nil)
    if not ok then metres, why = nil, 'error' end
    if m.jobId then
      local timeout = self.pendingFreightTake and 8 or roadLengths.WAIT_SECONDS
      if not metres and why ~= 'other' and why ~= 'none' and why ~= 'error' and self.clock - m.at < timeout then return end
      self.roadMeasure = nil
      local km = metres and roadLengths.accept(metres, location.distance(m.start, m.point), true)
      if km then self:rememberRoad(m.from, m.to, km)
      else
        self.freightRoadFailures[roadLengths.key(m.from, m.to)] = self.clock
      end
      local pending = self.pendingFreightTake
      self.pendingFreightTake = nil
      if pending and pending.id == m.jobId then self:takeJob(pending.id, pending.share, true, pending.offer) end
      return
    end
    if not metres then
      if why == 'other' or why == 'none' or why == 'error' or self.clock - m.at > roadLengths.WAIT_SECONDS then
        self.roadMeasure = nil
        self.diag:event('road_measure', tostring(why) .. ':' .. m.from .. '>' .. m.to, 'W')
      end
      return
    end
    self.roadMeasure = nil
    local km = roadLengths.accept(metres, location.distance(m.start, m.point))
    self.diag:event('road_measure', string.format('%s>%s %.0f m%s', m.from, m.to, metres, km and '' or ' refused'), km and 'I' or 'W')
    if not km then return end
    self:rememberRoad(m.from, m.to, km)
    self:repriceLoad(m.from, m.to, km)
  end

  -- A town job taken before its road was measured, now that it has been: paid by the road where it is
  -- longer than the estimate, never less. The turf toll grows with it.
  function c:repriceLoad(from, to, km)
    local load = self.load
    if not load or not load.estimateKm or load.drop or roadLengths.key(load.from, load.to) ~= roadLengths.key(from, to) then
      return false
    end
    local estimate = load.estimateKm
    load.estimateKm, load.roadKm = nil, km
    local town = places.get(load.to)
    local name = town and town.name or 'the drop-off'
    if km <= estimate or (load.pay or 0) <= 0 then
      self.tradeFeedback = string.format('The road to %s is %s. Your pay stays %s.', name, distanceUnits.km(km), dollars(load.pay or 0))
      self:saveNowOrSoon('your job')
      return true
    end
    local ratio = jobs.distanceFactor(km) / math.max(1e-9, jobs.distanceFactor(estimate))
    local before = load.pay
    load.pay = math.max(before, math.floor(before * ratio / 10 + 0.5) * 10)
    if load.toll and load.toll.amount then load.toll.amount = math.floor(load.toll.amount * ratio + 0.5) end
    self.tradeFeedback = string.format('The road to %s is %s, longer than the %s estimate. Your pay went up from %s to %s.',
      name, distanceUnits.km(km), distanceUnits.km(estimate), dollars(before), dollars(load.pay))
    self.diag:event('job_repriced', string.format('%s %.1f>%.1f km %d>%d', load.to, estimate, km, before, load.pay))
    self:saveNowOrSoon('your new pay')
    return true
  end

  -- The businesses found so far, read from their file the first time.
  function c:businesses()
    if not self.businessList then
      local saved
      if deps.io then
        local ok, value = pcall(function() return deps.io.exists(BUSINESS_FILE) and deps.io.read(BUSINESS_FILE) end)
        saved = ok and value or nil
      end
      self.businessList = business.remembered(saved)
    end
    return self.businessList
  end

  function c:rememberBusiness(key, entry)
    business.remember(self:businesses(), key, entry, self.now())
    if not deps.io then return end
    pcall(function()
      deps.io.mkdir('/settings/earthFreight')
      deps.io.write(BUSINESS_FILE, { towns = self.businessList })
    end)
  end

  -- What the HUD should look up: the town job's town and good, while no business is known for it.
  function c:businessWanted()
    local load = self.load
    if not load or load.drop or load.business or load.freight then return nil end
    local town, good = places.get(load.to), goods.get(load.good)
    local key = business.key(town.id, good.id)
    if self:businesses()[key] then return nil end
    return { key = key, town = town.name, latitude = town.latitude, longitude = town.longitude, good = good.id,
      metres = business.SEARCH_METRES, widerMetres = business.WIDER_METRES }
  end

  -- The HUD found a business for the job's town: it becomes the drop-off. name and kind come
  -- percent-encoded. Only taken for the town job on board, and only while it has none.
  function c:setBusiness(key, name, kind, latitude, longitude)
    local wanted = self:businessWanted()
    if not wanted or key ~= wanted.key then
      return self:setFuelDepot(key, name, kind, latitude, longitude) or self:setMine(key, name, kind, latitude, longitude)
    end
    local town = places.get(self.load.to)
    local found = business.clean({ name = business.decode(name), kind = kind, latitude = latitude, longitude = longitude }, town)
    if not found then
      self.diag:event('business', 'refused:' .. wanted.key, 'W')
      return false
    end
    self:rememberBusiness(wanted.key, business.clean(found))
    self.load.business = found
    self:gpsToJob()
    self.diag:event('business', wanted.key .. ':' .. found.kind)
    return true
  end

  -- The HUD looked and found nothing that fits: the town's usual drop-off stays, and is remembered.
  function c:noBusiness(key)
    local wanted = self:businessWanted()
    if not wanted or key ~= wanted.key then return self:noFuelDepot(key) or self:noMine(key) end
    self:rememberBusiness(wanted.key, { none = true })
    self.diag:event('business', 'none:' .. wanted.key)
    return true
  end

  -- Why the job cannot be delivered at its business now (nil when it can).
  function c:businessProblem()
    local sample, load = self.lastSample, self.load
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived or not sample or not sample.valid then
      return 'Deliveries are unavailable right now.'
    end
    if self.hire then return self:awayText() end
    local stop = load.destination or load.business
    local freight = load.destination and stop.type == 'business' and self.freight
    if freight then
      local problem = self:freightInteractionProblem(stop, stop, true)
      if problem then return problem end
    else
      if self.onFoot then return ON_FOOT end
      local radius = stop.type == 'town' and pickupLogic.town.RADIUS or business.radius(stop)
      local away = location.distance(sample, stop)
      if stop.access then away = math.min(away or math.huge, location.distance(sample, stop.access) or math.huge) end
      if not away or away > radius then
        return 'Drive to ' .. stop.name .. ' and stop within ' .. radius .. ' m of it.'
      end
    end
    if self.stranded then return 'You teleported without paying for a relocation. Pay in the pop-up, or go back to where you left from.' end
    if self.pendingParts or self.pendingCar or self.pendingTrailerParts or self.pendingTrailer then return 'Settle your garage bill first.' end
    local trailerProblem = self:trailerDeliveryProblem()
    if trailerProblem then return trailerProblem end
    local needed = jobs.drivenNeeded(load.origin or load.pickup or places.get(load.from),
      load.destination or load.pickup and load.business or places.get(load.to))
    if load.drivenKm * 1000 < needed then
      return 'Drive it here: you have driven ' .. distanceUnits.km(load.drivenKm) .. ' of the '
        .. distanceUnits.metres(needed) .. ' this job needs.'
    end
    if not self.onFoot and not self.odometer:stopped() then return 'Stop the truck to deliver.' end
    return self:flyingProblem()
  end

  -- Takes a dangerous contract: pays the relocation and asks Earth to teleport the car to the start.
  function c:takeContract(job, good, quote)
    local section = contracts.get(job.contract)
    if section.special then
      -- The special delivery: the load is bought with the player's own money, and Give up brings them back here.
      local sample = self.lastSample
      self:spend(quote.cost, 'special')
      self.load.contract, self.load.started, self.load.cost = section.id, false, quote.cost
      self.load.back = sample and location.valid(sample) and { latitude = sample.latitude, longitude = sample.longitude } or nil
    else
      self:spend(contracts.FEE, 'contract')
      self.load.contract, self.load.started, self.load.fee = section.id, false, contracts.FEE
    end
    self:applyWeight()
    self:cabCue('manifest')
    self.diag:event('job_taken', string.format('%s x%d %s -> contract %s for %d', good.id, quote.units, job.from, section.id, quote.pay))
    -- Saved before the teleport starts, while the car is still in town: the fee is paid, so the job must be kept.
    self:saveNowOrSoon('your new job')
    -- The job card and the contract card on the Route tab show the rest; a message is only needed
    -- when Earth is not taking the car there now (teleportToContract may already have said why).
    self.tradeFeedback = nil
    if not self:teleportToContract() and not self.tradeFeedback then
      self.tradeFeedback = 'Press Teleport to the start on the Jobs page, or copy its coordinates into the BeamNG.Earth map.'
    end
    return true
  end

  -- GPS on the Route tab's Nearby list: sets BeamNG.Earth's GPS to a town's pickup point, where
  -- its jobs are taken. A job's own GPS is set again with the button on its own row.
  function c:gpsToTown(placeId)
    local place = placeId and places.get(placeId)
    if not place or not self.adapter.setDestination or self.state ~= 'READY' or not self.arrived or self.hire then
      self.gpsFeedback = 'The GPS cannot be set right now.'
      return false
    end
    self.freightOrigin, self.freightOriginSelected = nil, nil
    local spot = self:pickupSpot(place)
    local ok, why = self.adapter:setDestination(spot, place.name)
    self.diag:event('gps', ok and ('town:' .. place.id) or tostring(why), ok and 'I' or 'W')
    -- From a town, the route Earth plans measures the road between the two towns (roadLengths.lua).
    local here = ok and self:here()
    if here and here.id ~= place.id then self:measureRoad(here.id, place.id, spot)
    elseif ok then self.roadMeasure = nil end
    self.gpsTown, self.gpsContract, self.gpsDepot, self.gpsRun = ok and place.id or nil, nil, nil, nil; self.gpsJob = nil
    self.gpsMine, self.gpsPowerRun = nil, nil
    self.gpsPickup = nil
    self.vipGpsId, self.vipRouteId = nil, nil
    self.gpsFeedback = ok and ('The GPS is set to ' .. place.name .. '.')
      or ('Could not set the GPS. Paste ' .. coordinates(place) .. ' into the BeamNG.Earth map instead.')
    return ok == true
  end

  -- GPS on a dangerous contract on the job board: sets the GPS to the start of its road, so the
  -- player can see where it is before paying for the relocation.
  function c:gpsToContract(contractId)
    local section = contractId and contracts.get(contractId)
    if not section or not self.adapter.setDestination or self.state ~= 'READY' or not self.arrived or self.hire then
      self.gpsFeedback = 'The GPS cannot be set right now.'
      return false
    end
    local ok, why = self.adapter:setDestination(section.start, section.name .. ' start')
    self.diag:event('gps', ok and ('contract_start:' .. section.id) or tostring(why), ok and 'I' or 'W')
    self.gpsTown, self.gpsContract, self.gpsDepot, self.gpsRun = nil, ok and section.id or nil, nil, nil; self.gpsJob = nil
    self.gpsMine, self.gpsPowerRun = nil, nil
    self.gpsPickup = nil
    self.vipGpsId, self.vipRouteId = nil, nil
    self.gpsFeedback = ok and ('The GPS is set to the start of ' .. section.name .. ', ' .. section.region .. '.')
      or ('Could not set the GPS. Paste ' .. coordinates(section.start) .. ' into the BeamNG.Earth map instead.')
    return ok == true
  end

  -- Sets the GPS to a dangerous contract's finish. Returns whether it was set.
  function c:gpsToFinish(section)
    if not self.adapter.setDestination then return false end
    local ok, why = self.adapter:setDestination(section.finish, section.name .. ' finish')
    if ok then self.gpsTown, self.gpsContract, self.gpsFeedback, self.vipGpsId, self.vipRouteId = nil, nil, nil, nil, nil; self.gpsJob = nil end
    self.diag:event('gps', ok and ('contract:' .. section.id) or tostring(why), ok and 'I' or 'W')
    return ok == true
  end

  -- Asks Earth to take the car to the start of the dangerous contract on board.
  function c:teleportToContract()
    local section = self.load and self.load.contract and not self.load.started and contracts.get(self.load.contract)
    if not section or self.error or self.state ~= 'READY' or not self.adapter.teleport then return false end
    if self.hire or self.onFoot then
      self.tradeFeedback = self.hire and self:awayText() or ON_FOOT
      return false
    end
    local ok, why, detail = self.adapter:teleport(section.start, 'Worldwide Trucking: ' .. section.name)
    self.diag:event('teleport_to_contract', ok and section.id or (tostring(why) .. ':' .. tostring(detail or '')), ok and 'I' or 'W')
    self.contractTeleportAt = ok and self.clock or nil
    if not ok then
      self.tradeFeedback = 'BeamNG.Earth did not take the teleport. Copy the start coordinates on the Route tab into its map instead.'
    end
    return ok == true
  end

  -- Why the job cannot be delivered here (nil when it can).
  function c:deliveryProblem(place)
    if not self.load or not place then return 'You have no job to deliver.' end
    if place.id ~= self.load.to then return nil end
    if self.load.destination or self.load.business then return self:businessProblem() end
    local pickupProblem = self:pickupProblem(place, true, self.load.fuelRun and self:fuelTownSpot(place) or nil)
    if pickupProblem then return pickupProblem end
    local trailerProblem = self:trailerDeliveryProblem()
    if trailerProblem then return trailerProblem end
    local needed = jobs.drivenNeeded(places.get(self.load.from), place)
    if self.load.drivenKm * 1000 < needed then
      return 'Drive it here: you have driven ' .. distanceUnits.km(self.load.drivenKm) .. ' of the '
        .. distanceUnits.metres(needed) .. ' this job needs.'
    end
    return nil
  end

  -- Why an off-road drop cannot be delivered where the car is now (nil when it can).
  function c:dropProblem()
    local sample, load = self.lastSample, self.load
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived or not sample or not sample.valid then
      return 'Deliveries are unavailable right now.'
    end
    if self.hire then return self:awayText() end
    if self.onFoot then return ON_FOOT end
    local section = load.contract and contracts.get(load.contract)
    if section and not load.started then return 'Teleport to the start of ' .. section.name .. ' first.' end
    local away = location.distance(sample, load.drop)
    if section and section.special and (not away or away > contracts.FINISH_RADIUS) then
      return 'Follow the arrow to the shed and stop within ' .. contracts.FINISH_RADIUS .. ' m of it.'
    end
    if section and (not away or away > contracts.FINISH_RADIUS) then
      return 'Drive to the finish and stop within ' .. contracts.FINISH_RADIUS .. ' m of it.'
    end
    local radius = load.beacon and beacons.RADIUS or jobs.DROP_RADIUS
    if not away or away > radius then
      return 'Drive to the drop spot and stop within ' .. radius .. ' m of it.'
    end
    if self.stranded then return 'You teleported without paying for a relocation. Pay in the pop-up, or go back to where you left from.' end
    if self.pendingParts or self.pendingCar or self.pendingTrailerParts or self.pendingTrailer then return 'Settle your garage bill first.' end
    local trailerProblem = self:trailerDeliveryProblem()
    if trailerProblem then return trailerProblem end
    local needed = jobs.drivenNeeded(section and section.start or load.pickup or places.get(load.from), load.drop)
    if section and section.driveKm then needed = math.max(needed, section.driveKm * 1000) end
    if load.drivenKm * 1000 < needed then
      return 'Drive it here: you have driven ' .. distanceUnits.km(load.drivenKm) .. ' of the '
        .. distanceUnits.metres(needed) .. ' this job needs.'
    end
    if not self.odometer:stopped() then return 'Stop the car to deliver.' end
    return self:flyingProblem()
  end

  -- Delivers an off-road drop at its spot, paid in full. No town's need changes.
  function c:deliverDrop()
    if self.survey.pending then return false end
    local problem = self:dropProblem()
    if problem then
      self.tradeFeedback = problem
      return false
    end
    local load, good = self.load, goods.get(self.load.good)
    self:loseRocketPay(load)
    -- Crash cover: the job's crashes come off its pay (crashCover.lua). Never on a dangerous contract.
    local crashLine
    load.pay, crashLine = self:payAfterCrashes(load)
    self:addMoney(load.pay)
    self:cashSound()
    -- A delivered dangerous contract's road is counted for the career page (it stays on the boards).
    local specialLoad = load.cost ~= nil and load.contract ~= nil
    if load.contract and not specialLoad then
      local progression = self.profile.progression
      progression.contractsDone = progression.contractsDone or {}
      local listed = false
      for _, id in ipairs(progression.contractsDone) do listed = listed or id == load.contract end
      if not listed then table.insert(progression.contractsDone, load.contract) end
    end
    self:finishJob()
    local refund = ''
    if self.offer and shipping.offerPays(load.drop, self.offer) then
      self:addMoney(self.offer.fee)
      refund = ' ' .. self.offer.name .. ' paid back your ' .. dollars(self.offer.fee) .. ' relocation.'
      self.diag:event('offer_paid', self.offer.name .. ':' .. self.offer.fee)
      self.offer = nil
    end
    refund = crashLine .. refund .. self:payDebtFrom(load.pay) .. (load.rockets and (' ' .. rockets.PAID_NOTHING) or '')
    local section = load.contract and contracts.get(load.contract)
    -- An off-road drop counts for the turf of the town it was taken in, at both ends.
    local town = not load.beacon and not section and places.get(load.from) or nil
    if specialLoad then
      -- Counted towards RUNS_PER_DAY: only the latest few are kept.
      local recent = contracts.special.recentRuns(self.specialRuns, self.now())
      recent[#recent + 1] = math.floor(self.now())
      while #recent > contracts.special.RUNS_PER_DAY do table.remove(recent, 1) end
      self.specialRuns = recent
      -- Kept off the server's feed while the special delivery is hidden (contracts.special.OPEN).
      if contracts.special.OPEN then self:reportDelivery('special', good, load.units, nil, section.name, load.pay, nil, nil, load.rockets) end
      -- The message with a Close button, which takes the player back (desertRun.lua).
      self:desertDelivered(load, refund)
      self.tradeFeedback = nil
      self:saveNowOrSoon('your delivery')
      self.diag:event('job_delivered', 'special for ' .. load.pay)
      return true
    end
    self:reportDelivery(load.beacon and 'beacon' or (section and 'contract' or 'drop'), not load.beacon and good or nil,
      load.units, nil, section and section.name or nil, load.pay, townEnds(town, town), load.toll, load.rockets)
    if load.beacon then
      self:showFlash('delivered', 'DELIVERED: +' .. dollars(load.pay), 'Dropped off. Nobody saw a thing, and nobody asked.'
        .. refund)
      self.tradeFeedback = nil
      self:saveNowOrSoon('your delivery')
      self.diag:event('job_delivered', 'beacon for ' .. load.pay)
      return true
    end
    self:showFlash('delivered', 'DELIVERED: +' .. dollars(load.pay), amount(good, load.units)
      .. (section and (' over ' .. section.name .. '. ' .. self:named('You made it') .. '.') or (' dropped off road. ' .. self:named('Nice driving') .. '.'))
      .. tollLine(load) .. refund)
    self.tradeFeedback = nil
    self:saveNowOrSoon('your delivery')
    self.diag:event('job_delivered', string.format('%s x%d -> drop for %d', good.id, load.units, load.pay))
    return true
  end

  -- Delivers the job at its drop-off: paid in full, and the town needs that good a little less.
  function c:deliver()
    if self.survey.pending then return false end
    if self.load and self:policyIllegal() then
      self.tradeFeedback = 'This rig exceeds your licence. The job remains active. Switch rigs or requalify to deliver.'
      return false
    end
    if self.bulkLoad then return require('earthFreight/corporationFuel').action(self,'unload',self.stock.revision) end
    if self:awayFromJob() then
      self.tradeFeedback = 'You left this job to chase a thief. Go back to it first.'
      return false
    end
    if self.load and self.load.drop then return self:deliverDrop() end
    local place, problem
    if self.load and (self.load.destination or self.load.business) then
      -- At a business the truck may be past the edge of town: the spot is what counts.
      place = self.load.destination or places.get(self.load.to)
      problem = self:businessProblem()
    else
      place = self:here()
      if not (self.load and self.load.fuelRun) then place = self:freightTownHere(place) end
      problem = self:tradeProblem(place)
      if not problem and not self.load then problem = 'You have no job to deliver.' end
      if not problem and place.id ~= self.load.to then problem = 'This job goes to ' .. places.get(self.load.to).name .. '.' end
      if not problem then problem = self:deliveryProblem(place) end
    end
    if problem then
      self.tradeFeedback = problem
      return false
    end
    local load, good = self.load, goods.get(self.load.good)
    self:loseRocketPay(load)
    -- Crash cover: the job's crashes come off its pay (crashCover.lua).
    local crashLine
    load.pay, crashLine = self:payAfterCrashes(load)
    self:addMoney(load.pay)
    self:cashSound()
    local economicTown = places.economicTown(place)
    if economicTown then jobs.delivered(self.needs, economicTown, good, self.now()) end
    self:finishJob()
    local from = load.origin or places.get(load.from)
    self:reportDelivery('job', good, load.units, from and from.name or nil, load.powerRun and load.business and load.business.name or place.name, load.pay, townEnds(from, place), load.toll, load.rockets)
    local refund = ''
    if self.offer and shipping.offerPays(place, self.offer) then
      self:addMoney(self.offer.fee)
      refund = ' ' .. self.offer.name .. ' paid back your ' .. dollars(self.offer.fee) .. ' relocation.'
      self.diag:event('offer_paid', self.offer.name .. ':' .. self.offer.fee)
      self.offer = nil
    end
    refund = crashLine .. refund .. self:payDebtFrom(load.pay) .. (load.rockets and (' ' .. rockets.PAID_NOTHING) or '')
    self:showFlash('delivered', (load.fuelRun and 'FUEL RUN DELIVERED: +' or load.powerRun and 'POWER RUN DELIVERED: +' or 'DELIVERED: +') .. dollars(load.pay), amount(good, load.units) .. ' to '
      .. (load.business and (load.business.name .. ', ') or '') .. place.name
      .. '. ' .. self:named('Nice driving') .. '.' .. tollLine(load) .. refund)
    self.tradeFeedback = nil
    self:saveNowOrSoon('your delivery')
    self.diag:event('job_delivered', string.format('%s x%d -> %s for %d', good.id, load.units, place.id, load.pay))
    return true
  end

  -- Clears the job and its weight; the boards reshuffle.
  function c:finishJob()
    if self:policyActive() and self:policyState().job then
      self:policyClose(true)
      self:autoSaveSoon('cancelled freight')
    end
    if self.bulkLoad then
      require('earthFreight/corporationFuel').finish(self)
      self.abandonArmed=false
      self:applyWeight(true)
      self:autoSaveSoon('depot fuel job closed')
      return
    end
    local progression = self.profile.progression
    progression.jobsDone = (progression.jobsDone or 0) + 1
    self.load, self.abandonArmed, self.trailerComesFree = nil, false, nil
    self:applyWeight()
  end

  -- Cancels the job: the abandon fee is charged, or all the money if there is less. Returns the fee.
  -- A dangerous contract abandoned before its start gives back the relocation fee first.
  function c:dropJob(why)
    local load = self:activeCargo()
    if not load then return 0 end
    -- The special delivery: given up or lost on the way, the load and its cost are gone, with no abandon fee on top.
    -- Before its start (still where it was bought) the cost is paid back.
    if load.cost and load.contract then
      if not load.started then self:addMoney(load.cost) end
      self.diag:event('job_abandoned', tostring(why) .. ':special:' .. load.good .. ':' .. (load.started and load.cost or 0))
      self:finishJob()
      return 0
    end
    if why == 'abandoned' and load.contract and not load.started and (load.fee or 0) > 0 then self:addMoney(load.fee) end
    local fee = math.min(jobs.ABANDON_FEE, self.profile.progression.balance)
    if fee > 0 then self:spend(fee, 'abandon') end
    self.diag:event('job_abandoned', tostring(why) .. ':' .. load.good .. ':' .. fee)
    self:finishJob()
    return fee
  end

  -- Abandons the job anywhere, for the abandon fee. Asks once first.
  function c:abandonJob()
    if self.survey.pending then return false end
    local load=self:activeCargo()
    if not load or not self.profile or self.error then return false end
    if load.cost and load.contract then return self:giveUpSpecial() end
    if not self.abandonArmed then
      self.abandonArmed = true
      local refund = load.contract and not load.started and (load.fee or 0) > 0
      local policy=self:policyState()
      if policy and policy.job then
        local due=policy.job.cut-(policy.job.prepaid or 0)
        local total=jobs.ABANDON_FEE+due
        local paid=math.min(total,self.profile.progression.balance)
        self.tradeFeedback='Confirm abandonment. Fee '..dollars(jobs.ABANDON_FEE)..', repairs '..dollars(due)
          ..'. Pay '..dollars(paid)..' now. Waived '..dollars(total-paid)..'.'
        return false
      end
      self.tradeFeedback = 'Press Confirm abandon to give up this job. It costs ' .. dollars(jobs.ABANDON_FEE)
        .. (refund and (', and your ' .. dollars(self.load.fee) .. ' relocation is paid back.') or '.')
      return false
    end
    local fee = self:dropJob('abandoned')
    self.tradeFeedback = 'Job abandoned' .. (fee > 0 and (' for ' .. dollars(fee)) or '') .. '.'
    return true
  end

  -- Give up on the special delivery: the load and what it cost are lost, and the player is taken back to where they
  -- took it. Asks once first. Before the start, the cost is paid back instead.
  function c:giveUpSpecial()
    local load = self.load
    if not self.abandonArmed then
      self.abandonArmed = true
      self.tradeFeedback = load.started
        and ('Press Confirm give up to give up the dangerous contract. You lose the load and the ' .. dollars(load.cost)
          .. ' you paid for it, and you are taken back to where you took it.')
        or ('Press Confirm give up to cancel the dangerous contract. Your ' .. dollars(load.cost) .. ' is paid back.')
      return false
    end
    self:dropJob('abandoned')
    if not load.started then
      self.tradeFeedback = 'Dangerous contract cancelled. Your ' .. dollars(load.cost) .. ' is paid back.'
      self:saveNowOrSoon('the cancelled dangerous contract')
      return true
    end
    self.tradeFeedback = 'You gave up the dangerous contract and lost the load.'
    self:reportDesert('gave up', load.cost)
    self:returnFromDesert(load.back)
    self:saveNowOrSoon('the dangerous contract')
    return true
  end

  -- After a lost special delivery: Earth takes the player back to where they took it (back).
  function c:returnFromDesert(back)
    if not (back and self.adapter.teleport and not self.hire) then return false end
    local ok, why = self.adapter:teleport(back, 'Worldwide Trucking: back from the desert')
    self.diag:event('special_return', ok and coordinates(back) or tostring(why), ok and 'I' or 'W')
    if ok then
      self.specialReturn = location.copy(back)
      self.tradeFeedback = (self.tradeFeedback or '') .. ' Taking you back to where you took it.'
    end
    return ok
  end

  -- Why the beacon's package cannot be picked up now, or nil when it can.
  function c:beaconProblem()
    if self.bulkLoad then return 'Unload your bulk fuel first.' end
    local sample, b = self.lastSample, self.beacon
    if not b then return 'There is no beacon.' end
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived or not sample or not sample.valid then
      return 'Pickups are unavailable right now.'
    end
    if self.hire then return self:awayText() end
    if self.onFoot then return ON_FOOT end
    if self.load then return 'Deliver or abandon your job first. The package will wait until the beacon goes quiet.' end
    if self.rockets then return rockets.TAKE_PROBLEM end
    local away = location.distance(sample, b.pickup)
    if not away or away > beacons.RADIUS then return 'Drive to the beacon and stop within ' .. beacons.RADIUS .. ' m of it.' end
    if self.stranded then return 'You teleported without paying for a relocation. Pay in the pop-up, or go back to where you left from.' end
    if self.pendingParts or self.pendingCar or self.pendingTrailerParts or self.pendingTrailer then return 'Settle your garage bill first.' end
    if not self.odometer:stopped() then return 'Stop the car to pick it up.' end
    return self:flyingProblem()
  end

  -- Picks up the beacon's package: a job with no weight, delivered off road at the beacon's drop
  -- like an off-road drop, for beacons.PAY. Its towns are the nearest one, as for a saved job.
  function c:pickUpBeacon()
    local problem = self:beaconProblem()
    local b = self.beacon
    local nearest = not problem and places.nearest(b.pickup, 1)[1]
    if not problem and not nearest then problem = 'Pickups are unavailable right now.' end
    if problem then
      self.tradeFeedback = problem
      return false
    end
    local away = location.distance(b.pickup, b.drop)
    self.load = { good = 'package', units = 1, slots = 1, kg = 0, pay = beacons.PAY, from = nearest.place.id,
      to = nearest.place.id, drivenKm = 0, drop = location.copy(b.drop), pickup = location.copy(b.pickup), beacon = true }
    self.beacon, self.beaconArmed, self.abandonArmed = nil, false, false
    self:applyWeight()
    self.tradeFeedback = 'Picked up: ' .. beacons.line(b.line):lower():gsub('%.$', '') .. '. Take it '
      .. distanceUnits.metres(away) .. ' to the ' .. location.compassPoint(location.bearing(b.pickup, b.drop))
      .. ', off road: follow the arrow and stop within ' .. beacons.RADIUS .. ' m of the drop. It pays ' .. dollars(beacons.PAY)
      .. '.'
    self.diag:event('beacon_picked_up', string.format('%.5f,%.5f', b.drop.latitude, b.drop.longitude))
    self:saveNowOrSoon('your pickup')
    return true
  end

  -- Ignores the beacon: it goes, for nothing. Asks once first.
  function c:ignoreBeacon()
    if not self.beacon then return false end
    if not self.beaconArmed then
      self.beaconArmed = true
      self.tradeFeedback = 'Press Confirm to ignore the beacon. It costs nothing, and it is gone for good.'
      return false
    end
    self.beacon, self.beaconArmed = nil, false
    self.tradeFeedback = 'Beacon ignored.'
    self.diag:event('beacon_ignored', '')
    return true
  end

  -- Counts down a waiting beacon while the game runs; it goes quiet when its time is up.
  function c:watchBeacon(dt)
    local b = self.beacon
    if not b or self.state ~= 'READY' or not self.arrived or self.paused() then return end
    b.left = math.max(0, b.left - dt)
    if b.left > 0 then return end
    self.beacon, self.beaconArmed = nil, false
    self:showFlash('cancelled', 'BEACON WENT QUIET', 'Nobody picked up the package in time. Keep flying to find another.')
    self.diag:event('beacon_expired', '')
  end

  -- The beacon waiting, as the HUD shows it from where the player is.
  function c:beaconView(current)
    local b = self.beacon
    if not b or self.state ~= 'READY' or not self.arrived then return nil end
    local away = current and location.distance(current, b.pickup)
    local bearing = away and away > 0 and location.bearing(current, b.pickup) or nil
    local heading = self.lastSample and location.finite(self.lastSample.heading) and self.lastSample.heading or self.heading
    local problem = self:beaconProblem()
    return {
      line = beacons.line(b.line), pay = beacons.PAY, insurance = beacons.INSURANCE_FEE, secondsLeft = math.ceil(b.left),
      pickup = location.copy(b.pickup), distanceMetres = away, direction = bearing and location.compassPoint(bearing) or nil,
      arrow = bearing and heading and (bearing - heading) % 360 or nil,
      dropMetres = location.distance(b.pickup, b.drop), radiusMetres = beacons.RADIUS,
      inZone = away ~= nil and away <= beacons.RADIUS, problem = problem, pickUpAllowed = problem == nil,
      ignoreArmed = self.beaconArmed,
    }
  end

  -- Fuel. The car is asked for its tank every READ_EVERY_SECONDS once arrived; the answer comes back
  -- through fuelReading. Refuel fills the tank as far as the money goes, stopped anywhere: at a petrol
  -- station pump, dearer inside a place's arrival circle, dearest at the roadside. It is charged when
  -- the car reports how much went in.
  -- Filling up with the game's own Refuel prompt at a pump is charged too, from the readings.
  function c:watchFuel()
    if not self.fuelTank or self.state ~= 'READY' or not self.arrived or self.partsCheckDue or self.hire or self.onFoot then
      self.pump, self.pumpBill = nil, nil
      return
    end
    if self.fuelReadAt and self.clock - self.fuelReadAt < fuel.READ_EVERY_SECONDS then return end
    self.fuelReadAt = self.clock
    -- Earth only lists its stations with the game's freeroam gas stations on: turned on once.
    if not self.stationsAsked and self.fuelTank.showStations then
      self.stationsAsked = true
      if self.fuelTank:showStations() then self.diag:event('gas_stations_shown', 'freeroam setting turned on') end
    end
    local pump = self.fuelTank.pumpNear and self.fuelTank:pumpNear(self.clock) or nil
    if not pump then self.pumpBill = nil end
    self.pump = pump
    local ok, why = self.fuelTank:read()
    if not ok then self.diag:event('fuel_read_failed', tostring(why), 'W') end
    -- The fluid containers' real size, once per car: a fitted tank's, or a tanker's own.
    local space = cargo.capacity(self.ownedParts)
    if self.cargo and self.cargo.readTanks and not self.tankReading then self.cargo:readTanks(space.tankParts) end
  end

  -- What fuel costs here: the continent from the nearest town's country, the car's fuel (petrol
  -- until it says diesel), and where: at a pump, a town's dearer Refuel, or the roadside's dearest.
  function c:fuelPrice()
    local sample = self.lastSample
    local nearest = sample and sample.valid and (places.nearest(sample, 1)[1] or {}).place
    local continent = fuel.continent(nearest and nearest.region)
    local fuelType = self.fuel and self.fuel.fuelType == 'diesel' and 'diesel' or 'gasoline'
    local atPump = self.pump ~= nil
    local where = atPump and 'pump' or (self:here() and 'town' or 'roadside')
    return { perLitre = fuel.price(continent, fuelType, where), pumpPerLitre = fuel.price(continent, fuelType, 'pump'),
      continent = continent, fuelType = fuelType, atPump = atPump, where = where, times = fuel.times(where) }
  end

  -- The game's own pump prompt put fuel in: charged at the pump's price, as far as the money goes;
  -- what the money does not cover is taken back out of the tank.
  function c:chargePumpFill(vehicleId, before, after)
    local price = self:fuelPrice().pumpPerLitre
    local added = after - before
    local balance = self.profile and self.profile.progression.balance or 0
    local paid = math.min(added, math.floor(balance / price))
    local cost = math.min(fuel.cost(paid, price), balance)
    if cost > 0 then self:spend(cost, 'fuel') end
    local bill = self.pumpBill or { litres = 0, cost = 0 }
    bill.litres, bill.cost = bill.litres + paid, bill.cost + cost
    self.pumpBill = bill
    local station = self.pump and (self.pump.brand or self.pump.name) or 'the pump'
    self.fuelFeedback = 'Filled ' .. require('earthFreight/measurements').litres(bill.litres, 1) .. ' at ' .. station .. ' for ' .. dollars(bill.cost)
      .. ' (' .. string.format('$%.2f', price) .. ' a litre).'
    self.diag:event('pump_fill', string.format('%.1f L of %.1f, %d', paid, added, cost))
    if paid < added then
      local ok = self.fuelTank:set(before + paid, 0)
      if ok then self.fuel.restore = nil end
      self.fuelFeedback = self.fuelFeedback .. ' You could only pay for ' .. require('earthFreight/measurements').litres(paid, 1) .. ', so the rest went back.'
      return before + paid
    end
    return after
  end

  function c:fuelReading(vehicleId, litres, capacity, fuelType)
    if not location.finite(litres) or not location.finite(capacity) or capacity <= 0 or litres < 0 then return end
    local current = self.lastSample and self.lastSample.vehicle and self.lastSample.vehicle.id
    if current ~= nil and vehicleId ~= current then return end
    -- A reading taken before a respawn's restore has gone in would undo it.
    if self.fuel and self.fuel.restore then return end
    litres = math.min(litres, capacity)
    -- The special delivery starts with a full tank (special.lua), free, once.
    local load = self.load
    if load and load.cost and load.started and not load.fuelled and self.fuelTank then
      load.fuelled = true
      if litres < capacity - fuel.FULL_MARGIN_LITRES then
        local ok, why = self.fuelTank:set(capacity, 0)
        self.specialFuelAt = ok and self.clock or nil
        self.diag:event('special_fuelled', ok and string.format('%.1f L to %.1f L', litres, capacity) or tostring(why), ok and 'I' or 'W')
      end
    end
    local before = self.fuel
    -- A Refuel the car answered before its tanks showed the change: charged once a reading shows it.
    local pending = self.refuelPending
    local refuelled = pending and (not pending.stock or pending.stock==self.stock and pending.vehicle==vehicleId) and pending.from and before and before.vehicleId == vehicleId
      and litres > pending.from + (pending.stock and 0 or fuel.PUMP_MARGIN_LITRES)
    if refuelled then self:finishRefuel(pending, math.min(litres, pending.to) - pending.from) end
    if not refuelled and before and before.at and before.vehicleId == vehicleId and not self.refuelPending and self.profile
        and litres > before.litres + fuel.PUMP_MARGIN_LITRES then
      if self.pump then
        litres = self:chargePumpFill(vehicleId, before.litres, litres)
      elseif not self.pendingCar and self.ownedParts and self.ownedParts.id == vehicleId
          and not (self.specialFuelAt and self.clock - self.specialFuelAt < contracts.special.FILL_SECONDS) then
        -- Away from a pump the tank only rises when the game resets the car (a relocation, a tow,
        -- Insert or the recovery menu), which fills it: put back, free and quietly, as the damage is.
        local ok, why = self.fuelTank:set(before.litres, 0)
        if ok then
          self.diag:event('fuel_reset_undone', string.format('%.1f L back to %.1f L', litres, before.litres))
          litres = before.litres
        else
          self.diag:event('fuel_restore_failed', tostring(why), 'W')
        end
      end
    end
    fuelType = (fuelType == 'diesel' and 'diesel') or (fuelType == 'gasoline' and 'gasoline') or (before and before.fuelType)
    local usage=self.consumption
    if not usage or usage.vehicle~=vehicleId or not before or litres>before.litres or refuelled or capacity~=before.capacity then
      self.consumption={vehicle=vehicleId,start=litres,distance=0}
    elseif usage.distance>=500 and litres<usage.start then
      usage.rate=(usage.start-litres)*100000/usage.distance
    end
    self.fuel = { vehicleId = vehicleId, litres = litres, capacity = capacity, at = self.clock, fuelType = fuelType }
  end

  -- Nil until the car has reported its tank: fuel from a save is only litres to put back, with no
  -- capacity or reading time.
  function c:refuelQuote()
    local f = self.fuel
    if not f or not f.at or not f.capacity or self.clock - f.at > fuel.STALE_SECONDS then return nil end
    local price = self:fuelPrice()
    local wanted = math.max(0, f.capacity - f.litres)
    local balance = self.profile and self.profile.progression.balance or 0
    local litres = math.min(wanted, math.floor(balance / price.perLitre))
    return { wanted = wanted, litres = litres, cost = fuel.cost(litres, price.perLitre), full = wanted <= fuel.FULL_MARGIN_LITRES,
      price = price }
  end

  -- Why Refuel is not possible now, or nil: stopped anywhere in your own car. At a pump it is the
  -- pump price; in a town or at the roadside dearer, and only with the garage bill settled and not
  -- stranded, as for a job.
  function c:refuelProblem()
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived then return 'Fuel is unavailable right now.' end
    if self.hire then return self:awayText() end
    if self.onFoot then return ON_FOOT end
    if not self.odometer:stopped() then return self.pump and 'Stop at the pump to refuel.' or 'Stop the car to refuel.' end
    if self.pump then return nil end
    if self.pendingParts or self.pendingCar or self.pendingTrailerParts or self.pendingTrailer then return 'Settle your garage bill first.' end
    if self.stranded then return 'You teleported without booking a relocation. Go back to where you left from, or book a relocation on the Relocate tab.' end
    return nil
  end

  function c:refuel()
    local service=require('earthFreight/corporationFuel')
    local depot=service.garage(self)
    if depot then
      self.fuelFeedback=depot.problem
      return depot.allowed and service.action(self,'fill',depot.revision)
    end
    local problem = self:refuelProblem()
    local quote = self:refuelQuote()
    if not problem and not quote then problem = 'Could not read your fuel gauge. Try again in a moment.' end
    if not problem and quote.full then problem = 'Your tank is already full.' end
    if not problem and quote.litres <= 0 then problem = 'Not enough money for fuel: ' .. string.format('$%.2f', quote.price.perLitre) .. ' a litre.' end
    if not problem and self.refuelPending then problem = 'Refuelling...' end
    if problem then
      self.fuelFeedback = problem
      return false
    end
    self.refuelSerial = self.refuelSerial + 1
    local from = self.fuel.litres
    self.refuelPending = { serial = self.refuelSerial, at = self.clock, price = quote.price.perLitre, times = quote.price.times,
      from = from, to = from + quote.litres }
    local ok, why = self.fuelTank:set(from + quote.litres, self.refuelSerial)
    if not ok then
      self.refuelPending = nil
      self.fuelFeedback = 'Could not refuel. You have not been charged.'
      self.diag:event('refuel_failed', tostring(why), 'E')
      return false
    end
    self.fuelFeedback = 'Refuelling...'
    return true
  end

  -- Charges a Refuel for the litres that went in, once.
  function c:finishRefuel(pending, litres)
    if self.refuelPending ~= pending then return end
    self.refuelPending = nil
    self.consumption=nil
    if pending.stock then return require("earthFreight/corporationFuel").settle(self,pending,litres) end
    litres = math.max(0, litres)
    local cost = math.min(fuel.cost(litres, pending.price), self.profile and self.profile.progression.balance or 0)
    if cost > 0 and self:spend(cost, 'fuel') then self:cabCue('receipt') end
    self.fuelFeedback = 'Refuelled ' .. require('earthFreight/measurements').litres(litres, 1) .. ' for ' .. dollars(cost) .. '.'
    if (pending.times or 1) > 1 then
      self.fuelFeedback = self.fuelFeedback .. ' A petrol station pump would have cost ' .. dollars(fuel.cost(litres, pending.price / pending.times)) .. '.'
    end
    self.diag:event('refuelled', string.format('%.1f L, %d', litres, cost))
  end

  -- The car's answer to a fuel change: a refuel is charged for what went in; a restore is free.
  -- In game the tanks can still read their old level in the same frame they are set, so an answer
  -- that shows no change leaves the Refuel waiting: the next reading that shows the fuel charges it
  -- (fuelReading), and one that never does gives up uncharged after STALE_SECONDS.
  function c:fuelSet(vehicleId, serial, before, after, capacity)
    if not location.finite(before) or not location.finite(after) or not location.finite(capacity) then return end
    local pending = self.refuelPending
    if serial and serial>0 and (not pending or pending.serial~=serial) then return end
    if pending and serial == pending.serial then
      if pending.stock and (pending.vehicle~=vehicleId or self.stock~=pending.stock) then return end
      if after - before <= (pending.stock and 0 or fuel.PUMP_MARGIN_LITRES) then
        pending.answered, pending.at = true, self.clock
        return
      end
      self:finishRefuel(pending, after - before)
    end
    if capacity > 0 then
      self.fuel = { vehicleId = vehicleId, litres = math.min(after, capacity), capacity = capacity, at = self.clock,
        fuelType = self.fuel and self.fuel.fuelType or nil }
    end
  end

  -- The Garage tab's Fuel section: where you can fill up, at what price, and whether Refuel works.
  function c:refuelView()
    if not self.profile then return nil end
    local depot=require('earthFreight/corporationFuel').garage(self)
    if depot then return depot end
    local quote = self:refuelQuote()
    local price = self:fuelPrice()
    local problem = self:refuelProblem()
    return {
      atPump = price.atPump, station = self.pump and (self.pump.brand or self.pump.name) or nil,
      continent = price.continent or 'Rest of the world', fuelType = price.fuelType == 'diesel' and 'Diesel' or 'Petrol',
      pricePerLitre = price.perLitre, pumpPricePerLitre = price.pumpPerLitre, townTimes = fuel.TOWN_PRICE_TIMES,
      roadsideTimes = fuel.ROADSIDE_PRICE_TIMES, where = price.where, roadside = price.where == 'roadside',
      litres = quote and quote.litres or nil, cost = quote and quote.cost or nil, full = quote and quote.full or nil,
      reading = quote == nil, problem = problem,
      -- Away from a pump: the town's Refuel costs TOWN_PRICE_TIMES the pump price, the roadside's
      -- ROADSIDE_PRICE_TIMES, and says so.
      warning = not price.atPump and ((price.where == 'roadside' and 'Roadside fuel' or 'Town fuel') .. ' costs '
        .. price.times .. ' times the pump price: '
        .. string.format('$%.2f', price.perLitre) .. ' a litre here, ' .. string.format('$%.2f', price.pumpPerLitre)
        .. ' at a petrol station. Fill up at a pump instead.') or nil,
      allowed = problem == nil and self.fuelTank ~= nil and quote ~= nil and not quote.full and quote.litres > 0
        and not self.refuelPending and not self.hire and not self.onFoot,
    }
  end

  -- Online, the season winners' champion plates (S1 CHAMP and so on, from the server) on their cars, every
  -- PLATES_SECONDS: ours and everyone else's, as BeamMP spawns and respawns them. Only for show.
  function c:showPlates()
    if not (self.mp and self.mp.state == 'server' and self.mpGame and self.mpGame.applyPlates) then return end
    if self.platesAt and self.clock < self.platesAt then return end
    self.platesAt = self.clock + M.PLATES_SECONDS
    local plates, any = multiplayer.plates(self.mp)
    if any then self.mpGame.applyPlates(plates) end
  end
  function c:tick(dtReal)
    local dt = location.finite(dtReal) and math.max(0, dtReal) or 0
    self.clock = self.clock + dt
    -- On foot, in the game's walking mode, the car waits where it was left.
    local wasOnFoot = self.onFoot
    self.onFoot = self.garage ~= nil and self.garage.onFoot ~= nil and self.garage:onFoot() or false
    -- Back from walking, the job's weight goes back on the truck LOAD_AFTER_SECONDS after the player
    -- is in it, once the game has really put them in the driver's seat.
    if wasOnFoot and not self.onFoot and (self.load or self.appliedWeight) then
      self.loadWeightAt = self.clock + M.LOAD_AFTER_SECONDS
    end
    -- Getting out: where the car stands, to take the player back to it after a teleport on foot (walkedAway).
    if self.onFoot and not wasOnFoot then
      local s = self.lastSample
      self.footCar = s and s.valid and location.valid(s) and location.copy(s) or nil
      self.footCarId = s and s.vehicle and s.vehicle.id or nil
    elseif wasOnFoot and not self.onFoot then
      -- Back in the car after the walker teleported: the car never moved, so the step from the walker to it is no teleport.
      if self.footJumped then self.odometer:reset(); self.lastDriven = nil end
      self.footCar, self.footCarId, self.footBackAt, self.footFeedback, self.footJumped = nil, nil, nil, nil, nil
    end
    if self.onFoot then self.loadWeightAt = nil end
    if self.loadWeightAt and self.clock >= self.loadWeightAt then
      self.loadWeightAt = nil
      self:applyWeight()
    end
    if self.garage and self.garage.keepParked then
      if not self.onFoot then self.garage:releaseParked()
      elseif self.ownedParts then self.garage:keepParked(self.ownedParts.id) end
    end
    -- A server that never answers keeps the multiplayer career on this PC instead.
    if self.mp then
      self:showPlates()
      local waiting = not self.mp:ready()
      self.mp:tick(self.clock)
      if waiting and self.mp:ready() and self.loadStatus == 'mp_waiting' then self:reload() end
    end
    local sample = self.adapter:sample()
    self:noteStartCamera()
    self:observe(sample, dt)
    if self.freightGpsPending and not self.onFoot and sample.valid then
      self.freightGpsPending = nil
      self:gpsToJob()
    end
    self:spawnFirstCar(sample, dt)
    self:hintHud(sample, dt)
    self:reportHud()
    self:watchMayday()
    self:watchVip(dt)
    self:watchThief(dt)
    self:watchRobber(dt)
    self:watchRaiders(dt)
    self:watchAdminDrive()
    self:watchNametags()
    self:watchFind()
    self:watchCommission()
    self:watchReward()
    self:watchCorp()
    self:watchDepot(sample)
    self:watchTurf()
    self:drawTourBeam()
    self:watchLoot(sample)
    self:drawLootBeam()
    self:reportWhere(sample)
    self:reportLive(sample)
    self:provideVehicle()
    self:watchLoadIn(dt)
    self:watchHire()
    self:watchTrial()
    self:watchBeacon(dt)
    self:watchParts()
    self:watchRockets()
    self:watchPartsBill()
    self:watchMenuPick()
    self:watchCamera()
    self:checkDepotSpawnHeight()
    self:watchTrailer()
    self:watchTrain()
    self:watchHomeRig()
    self:reconcileDepotCoupling()
    self:watchTrailerBill()
    self:watchTrailerPick()
    self:afterRespawn()
    self:watchFuel()
    self:watchStations()
    self:watchPlants()
    self:watchPickups()
    if self.freight and (sample.valid or self.hire or not self.arrived) then
      local current = self.state == 'READY' and self.arrived and not self.hire
        and sample.valid and sample or nil
      self.freight:setOwnedDepot(self.depotSite, self.playerName)
      self.freight:update(current, current and self:freightTownHere(self:here()), self.clock, self.load,
        self.freightOriginSelected and self.freightOrigin)
      local _, access = self:jobDropSpot(true)
      if access ~= self.freightGpsAccess and not self.onFoot and current then
        self.freightGpsAccess = access
        if self.load and self.load.destination and self.load.destination.type == 'business' then self:gpsToJob() end
      end
    end
    self:watchRoad()
    self:watchInsurance()
    if self:policyActive() or self.survey.blocked or self.survey.lock then
      self:policyTick()
    end
    self:watchTow()
    self:watchTimedSave()
    self:watchAutoSave()
    if self.streetView then
      self.streetView:poll(self.clock, function() return self:streetViewPosition() end, function()
        local map=self:baseMapData()
        map.installation=self.depotSite and location.copy(self.depotSite) or nil
        return map
      end,
        self.trackMakerPage, function()
          local p = self:streetViewPosition() or {}
          return { tracks = self:trialsOnline() == true, place = p.ok and p.place or nil, country = p.ok and p.country or nil }
        end, self.navigationPage)
    end
    -- A refuel the car never answered is given up, uncharged.
    if self.refuelPending and self.clock - self.refuelPending.at > fuel.STALE_SECONDS then
      if self.refuelPending.stock then
        require('earthFreight/corporationFuel').unconfirmed(self.refuelPending)
        self.homeFeedback='No tank acknowledgement. Reserved fuel withheld to prevent duplication.'
        self:autoSaveSoon('unconfirmed tank transfer')
      end
      self.fuelFeedback = self.refuelPending.stock and 'Refuelling was not confirmed.' or 'Refuelling did not go through. You have not been charged.'
      self.refuelPending = nil
    end
    if self.freight and self.arrived and self.state == 'READY' and sample.valid then
      self:updateFreightPanel(sample)
    end
    -- The HUD state is only built when the HUD will take it (4 times a second while it is mounted): building it every
    -- frame was most of the mod's time and garbage. The game's messages still follow the player's distance unit.
    if self.ui:due(self.clock) then
      self.ui:publish(self:view(), self.clock)
    elseif not self.unitsAt or self.clock - self.unitsAt >= 1 then
      self.unitsAt = self.clock
      require('earthFreight/distanceUnits').set(require('earthFreight/measurements').read().distance)
    end
  end

  -- What a town is known for, as the Town tab says it.
  local characterText = { city = 'City: wants parts', building = 'Building town: wants bricks', farming = 'Farming town: wants water' }

  -- A place's dots, one per good: how much it pays to deliver that good there now.
  function c:dots(place, now)
    local town = places.economicTown(place)
    local out = {}
    for _, good in ipairs(goods.carried()) do
      local level = town and (jobs.shortage(town, good, now) and 'sweet' or jobs.level(jobs.need(town, good, self.needs, now)))
      out[#out + 1] = { id = good.id, name = good.name, level = level }
    end
    return out
  end

  -- The shortages within a job's reach of a place, nearest first: at most three.
  function c:shortagesNear(anchor, now)
    local out = {}
    local destinations = jobs.destinations(anchor)
    for i = 0, #destinations do
      local d = i == 0 and { place = anchor, km = 0 } or destinations[i]
      for _, good in ipairs(goods.carried()) do
        local short, left = jobs.shortage(d.place, good, now)
        if short and #out < 3 then
          out[#out + 1] = { town = d.place.name, good = good.name, distanceMetres = d.km * 1000, secondsLeft = left, pays = jobs.SHORTAGE_PAY }
          if #out == 3 then return out end
        end
      end
    end
    return out
  end

  -- The town a business job goes to, for the jobs board: the town it is in, or else the nearest one ('near').
  -- Remembered for each business, as it never changes.
  function c:jobTown(to)
    if not to or to.type ~= 'business' then return nil end
    self.jobTowns = self.jobTowns or {}
    local known = self.jobTowns[to.id]
    if known == nil then
      known = false
      local town = places.economicTown(to)
      if town and town.type ~= 'business' then
        known = { name = town.name }
      else
        for _, n in ipairs(places.nearest(to, 3) or {}) do
          if n.place and n.place.type ~= 'business' then known = { name = n.place.name, near = true }; break end
        end
      end
      self.jobTowns[to.id] = known
    end
    return known or nil
  end

  -- A board's jobs as the HUD shows them, with what each pays the player's car.
  function c:boardView(place, allowed, offers)
    local out = {}
    local pickupProblem, pickupMetres, pickupDoor
    if place.type == 'business' then
      pickupProblem, pickupMetres, pickupDoor = self:freightInteractionProblem(place, place)
    end
    for _, job in ipairs(offers or self:board(place)) do
      local q, good, to = self:jobQuote(job), goods.get(job.good), job.destination or places.get(job.to)
      local section = job.contract and contracts.get(job.contract)
      local canTake = allowed
      local depot
      if job.origin and job.origin.type == 'business' then
        local problem = pickupProblem
        if self.pendingFreightTake and self.pendingFreightTake.id == job.id then
          problem = 'Checking the road distance before collecting.'
        end
        depot = { name = place.name, distanceMetres = pickupMetres, door = pickupDoor, problem = problem }
        canTake = not self.load and not self.rockets and problem == nil
      end
      if self.pendingFreightTake then canTake = false end
      out[#out + 1] = { id = job.id, good = good.name, goodId = good.id,
        depot = depot, network = job.origin ~= nil,
        to = section and section.name or job.drop and 'Off-road drop' or to.name, toId = to.id,
        -- Where the job goes, for the jobs board's map: the drop-off, an off-road drop's spot or a contract's start
        -- (none for the Shed in the Desert, a world away).
        at = location.copy(section and section.start or not section and (job.drop or to) or nil),
        -- A job's GPS button, before it is taken: a town job's goes to the drop-off town, a dangerous
        -- contract's to the start of its road. Off-road drops have no road to route along.
        gps = (section and self.gpsContract == section.id or not job.drop and not section and self.gpsTown == to.id or job.origin ~= nil and self.gpsJob == job.id) or nil,
        size = not job.drop and to.size or nil, drop = job.drop ~= nil and not section or nil,
        contract = section and { id = section.id, name = section.name, region = section.region, summary = section.summary,
          fee = not section.special and contracts.FEE or nil, pays = section.pay,
          -- The special delivery: what a unit of its load costs, and the multiple the shed pays.
          special = section.special or nil, unitPrice = section.special and contracts.special.unitPrice(good) or nil,
          times = section.special and contracts.special.PAY_TIMES or nil, cost = section.special and q.cost or nil,
          wait = section.special and self:specialWait() or nil,
          -- Why its Take job is off for want of money: the price of one unit.
          short = section.special and not self:canAfford(contracts.special.unitPrice(good))
            and ('You need ' .. dollars(contracts.special.unitPrice(good)) .. ' to buy even one unit.') or nil } or nil,
        direction = job.drop and not section and location.compassPoint(location.bearing(place, job.drop)) or nil,
        -- Which way the drop-off is from here, as letters (NE), and a business's town, so a player can tell where it goes.
        compass = not job.drop and not section and location.valid(to) and location.compassLetters(location.bearing(place, to)) or nil,
        town = not job.drop and not section and self:jobTown(to) or nil,
        -- The measured road where there is one (byRoad), else the estimate; measuring while Earth plans it.
        distanceMetres = (q.roadKm or job.km) * 1000, byRoad = q.roadKm ~= nil or nil,
        measuring = not q.roadKm and self.roadMeasure ~= nil and roadLengths.key(self.roadMeasure.from, self.roadMeasure.to)
          == roadLengths.key(job.from, job.to) or nil,
        pay = q.pay, base = jobs.quote(self:pricedJob(job), q.units, nil, 0).base, level = q.level,
        units = q.units, kg = q.kg, unitSlots = good.slots, unitKg = good.kg,
        fluid = good.kind == 'fluid' or nil, unitLitres = good.litres, litres = good.litres and q.units * good.litres or nil,
        shortage = q.shortage or nil, jackpot = q.jackpot, road = q.road - (q.baseBonus or 0) > 1.005 and q.road - (q.baseBonus or 0) or nil,
        -- What the player's base adds, as a percentage of the pay without it.
        basePercent = q.baseBonus and math.floor(q.baseBonus / (q.road - q.baseBonus) * 100 + 0.5) or nil, outside = job.outside, long = job.long,
        tollTo = q.toll and q.toll.owner or nil, tollPercent = q.toll and math.floor(magnate.TOLL * 100 + 0.5) or nil,
        allowed = canTake and q.units > 0 and not (section and section.special and self:specialWait())
          and (not section or self:canAfford(section.special and contracts.special.unitPrice(good) or contracts.FEE)) }
    end
    return out, pickupProblem, pickupMetres, pickupDoor
  end

  -- The best-paying job on a board for the player's car, for the Route tab.
  function c:bestJob(place, board)
    local best
    for _, j in ipairs(board or self:boardView(place, true)) do
      if j.units > 0 and not j.contract and (not best or j.pay > best.pay) then best = j end
    end
    return best and { good = best.good, from = best.depot and best.depot.name or place.name,
      to = best.to, pay = best.pay, distanceMetres = best.distanceMetres } or nil
  end

  -- Where the car is, by name, for the dash and the top of the desk. Earth's names come
  -- first (its status bar's street, town, state and country); the mod's own towns fill in whatever
  -- Earth has not got. In a town, it is the town the Town tab trades in.
  function c:whereView(current, place, anchor)
    if not current then return nil end
    local earth = self.adapter.placeNames and self.adapter:placeNames() or nil
    local title = place and place.name or (earth and earth.place)
    if not title then
      local near = places.nearest(current, 1)[1]
      if near and near.metres <= WHERE_NEAR_METRES then
        local km = near.metres / 1000
        title = string.format('%s %s of %s', distanceUnits.km(km, km < 10 and '%.1f' or '%d'),
          location.compassPoint(location.bearing(near.place, current)) or 'away', near.place.name)
      else
        title = 'Far from any town'
      end
    end
    local area = {}
    for _, part in ipairs({ earth and earth.region, earth and earth.country }) do
      if part and part ~= title and part ~= area[#area] then area[#area + 1] = part end
    end
    if #area == 0 and anchor and anchor.region then area[1] = anchor.region end
    return { title = title, area = table.concat(area, ', '), street = earth and earth.street or nil, fromEarth = earth ~= nil }
  end

  -- Where the car is, for the Street View page: the live position, which way it points, and its
  -- street and town as the HUD shows them. Built only when the page asks, every 6, 10 or 20 seconds.
  function c:streetViewPosition()
    local sample = self.lastSample
    if not sample or not sample.valid or not location.valid(sample) then
      return { ok = false, reason = sample and sample.reason or 'earth_starting' }
    end
    local place = self:here()
    local anchor = place or (places.nearest(sample, 1)[1] or {}).place
    local where = self:whereView(sample, place, anchor) or {}
    local earth = self.adapter.placeNames and self.adapter:placeNames() or {}
    return {
      ok = true, latitude = sample.latitude, longitude = sample.longitude,
      heading = location.finite(sample.heading) and math.floor(sample.heading * 10 + 0.5) / 10 or nil,
      cameraHeading = location.finite(sample.cameraHeading) and math.floor(sample.cameraHeading * 10 + 0.5) / 10 or nil,
      speed = location.finite(sample.speed) and sample.speed or nil,
      place = where.title, street = where.street, region = earth.region, country = earth.country,
    }
  end

  -- The browser window (hubPage.lua) at one of its tabs: when it is already open, its tab is switched; otherwise
  -- it is opened in the player's browser. 'switched', 'opened', or 'copy' when no browser came up.
  function c:showInWindow(tab)
    if self.streetView:windowOpen(self.clock) then
      self.streetView:show(tab)
      return 'switched'
    end
    local okOpen, opened = false, false
    if self.openUrl then okOpen, opened = pcall(self.openUrl, self.streetView:windowUrl(tab)) end
    return (okOpen and opened ~= false) and 'opened' or 'copy'
  end

  -- Street View: starts the web server if it is not running yet and opens its page in the
  -- player's browser. Once used, it starts by itself next time, so an open tab carries on.
  function c:openStreetView()
    if not self.streetView then return false end
    local ok, why = self.streetView:start()
    if not ok then
      self.streetViewFeedback = why == 'port_busy'
        and 'Street View could not start: something else on your computer is using port ' .. self.streetView.port .. '.'
        or 'Street View could not start in this version of BeamNG.'
      self.diag:event('street_view', tostring(why), 'W')
      return false
    end
    self:rememberStreetView(true)
    -- The HUD shows the address with a Copy button, in case the browser does not come up.
    local how = self:showInWindow('street-view')
    self.streetViewFeedback = how == 'switched' and 'Street View is showing in your browser window.'
      or how == 'opened' and 'Street View is opening in your web browser. If it does not, copy the address below into your browser.'
      or 'To see Street View, copy the address below into your web browser.'
    self.diag:event('street_view', 'started')
    return true
  end

  -- The Base map: the same little web server as Street View, at its /bases page, opened in the browser.
  function c:openBaseMap()
    if not self.streetView then return false end
    local ok, why = self.streetView:start()
    if not ok then
      self.baseMapFeedback = why == 'port_busy'
        and 'The base map could not start: something else on your computer is using port ' .. self.streetView.port .. '.'
        or 'The base map could not start in this version of BeamNG.'
      self.diag:event('base_map', tostring(why), 'W')
      return false
    end
    self:rememberStreetView(true)
    local how = self:showInWindow('base-map')
    self.baseMapFeedback = how == 'switched' and 'The base map is showing in your browser window.'
      or how == 'opened' and 'The base map is opening in your web browser. If it does not, copy the address below into your browser.'
      or 'To see the base map, copy the address below into your web browser.'
    self.diag:event('base_map', 'started')
    return true
  end

  -- The Radio: the same little web server, at its /radio page, opened in the browser. The game's own
  -- browser can't fetch from the web, so the music plays in the player's browser instead.
  function c:openRadio()
    if not self.streetView then return false end
    local ok, why = self.streetView:start()
    if not ok then
      self.radioFeedback = why == 'port_busy'
        and 'The radio could not start: something else on your computer is using port ' .. self.streetView.port .. '.'
        or 'The radio could not start in this version of BeamNG.'
      self.diag:event('radio', tostring(why), 'W')
      return false
    end
    self:rememberStreetView(true)
    local how = self:showInWindow('radio')
    self.radioFeedback = how == 'switched' and 'The radio is showing in your browser window.'
      or how == 'opened' and 'The radio is opening in your web browser. If it does not, copy the address below into your browser.'
      or 'To listen, copy the address below into your web browser.'
    self.diag:event('radio', 'started')
    return true
  end

  function c:controlCabRadio(action)
    local server = self.streetView
    if not server or not server.controlCab then return false end
    local ok, why = server:controlCab(action, self.clock)
    if not ok then
      if action == 'enable' then
        self.cabFeedback = why == 'port_busy' and 'Radio port in use. Close the other server and retry.'
          or 'The local radio connection is unavailable.'
      end
      return false
    end
    if action == 'enable' or action == 'disable' then self.cabFeedback = nil end
    if action == 'up' or action == 'down' or action == 'enable' or action == 'disable' or action == 'follow' then self:rememberStreetView(server.on) end
    return true
  end

  function c:radioView()
    if not self.streetView then return nil end
    local live = self.streetView.radio and self.streetView:radio(self.clock) or nil
    return { on = self.streetView.on, url = self.streetView:windowUrl('radio'), feedback = self.streetView.on and self.radioFeedback or nil, cabFeedback = self.cabFeedback,
      cab = self.streetView.cabRadio and self.streetView:cabRadio(self.clock) or nil,
      open = live ~= nil, playing = live and live.playing or nil }
  end

  -- The Track maker: the same little web server, at its /track-maker page, opened in the browser. The track being
  -- made in Time Trials on a map, to drag, add and change gates there.
  c.trackMakerPage = {
    view = function() return c:trackMakerView() end,
    edit = function(q) return c:trackMakerEdit(q) end,
  }
  function c:openTrackMaker()
    if not self.streetView then return false end
    local ok, why = self.streetView:start()
    local b = self.builder
    if not ok then
      if b then
        b.feedback = why == 'port_busy'
          and 'The map could not start: something else on your computer is using port ' .. self.streetView.port .. '.'
          or 'The map could not start in this version of BeamNG.'
      end
      self.diag:event('track_maker', tostring(why), 'W')
      return false
    end
    self:rememberStreetView(true)
    local how = self:showInWindow('track-maker')
    if b then
      b.feedback = how == 'switched' and 'The map is showing in your browser window.'
        or how == 'opened' and 'The map is opening in your web browser. If it does not, copy the address below into your browser.'
        or 'To edit on the map, copy the address below into your web browser.'
    end
    self.diag:event('track_maker', 'started')
    return true
  end

  function c:baseMapView()
    if not self.streetView then return nil end
    return { on = self.streetView.on, url = self.streetView:windowUrl('base-map'), feedback = self.streetView.on and self.baseMapFeedback or nil }
  end

  function c:navigationJob()
    if not self.load and not self.suspended then
      local p=self.bulkLoad and require('earthFreight/corporationFuel').destination(self) or self.depotGps
      if p then
        local pin=location.copy(p)
        pin.name=self.bulkLoad and 'Depot tanker unloading' or p.name
        return {ok=true,job={id='depot-'..tostring(self.stock and self.stock.revision),dropoff=pin,activeLeg='dropoff'}}
      end
    end
    local load = self.load
    if self.navigationLoad ~= load then
      self.navigationLoad = load
      self.navigationJobNumber = (self.navigationJobNumber or 0) + 1
    end
    if not load then return { ok = true } end
    local from, to = load.origin or places.get(load.from), load.destination or places.get(load.to)
    local section = load.contract and contracts.get(load.contract)
    local depot = load.fuelRun and from and self:fuelDepot(from)
    depot = depot or (load.powerRun and self:powerRunPickup())
    local pickup = section and section.start or load.origin or load.pickup or depot or (from and self:pickupSpot(from))
    local dropoff = section and section.finish or load.drop or self:jobDropSpot(true)
    local function pin(point, name)
      if not location.valid(point) then return nil end
      return { latitude = point.latitude, longitude = point.longitude, name = name }
    end
    return { ok = true, job = {
      id = self.navigationJobNumber,
      pickup = pin(pickup, section and (section.name .. ' start') or (depot and depot.name) or (from and from.name)),
      dropoff = pin(dropoff, section and (section.name .. ' finish') or (load.drop and 'Off-road drop')
        or (load.business and load.business.name) or (to and to.name)),
      activeLeg = section and not load.started and 'pickup' or 'dropoff',
    } }
  end

  c.navigationPage = {
    job = function() return c:navigationJob() end,
    earthRoute = function()
      if c.adapter.navigationRoute then return c.adapter:navigationRoute() end
      return { ok = false, reason = 'unavailable' }
    end,
  }

  function c:openNavigation()
    if not self.streetView then return false end
    local ok, why = self.streetView:start()
    if not ok then
      self.navigationFeedback = why == 'port_busy' and 'The WW Trucking browser port is in use.'
        or 'The browser window is unavailable in this version of BeamNG.'
      return false
    end
    self:rememberStreetView(true)
    local how = self:showInWindow('stickman_gps')
    self.navigationFeedback = how == 'switched' and 'Stickman GPS is showing in your browser window.'
      or how == 'opened' and 'Stickman GPS is opening in your web browser.'
      or 'To open Stickman GPS, copy the address below into your web browser.'
    return true
  end

  function c:navigationView()
    if not self.streetView then return nil end
    return { on = self.streetView.on, url = self.streetView:windowUrl('stickman_gps'), feedback = self.navigationFeedback }
  end

  function c:stopStreetView()
    if not self.streetView then return false end
    self.streetView:stop()
    self:rememberStreetView(false)
    self.streetViewFeedback = 'Street View is off.'
    return true
  end

  function c:rememberStreetView(on)
    if not deps.io then return end
    pcall(function()
      deps.io.mkdir('/settings/earthFreight')
      deps.io.write(STREET_VIEW_FILE, { on = on == true, cab = self.streetView.cabEnabled == true,
        volume = self.streetView.cabVolume, follow = self.streetView.cabFollow })
    end)
  end

  function c:streetViewView()
    if not self.streetView then return nil end
    return { on = self.streetView.on, url = self.streetView:windowUrl('street-view'), feedback = self.streetViewFeedback }
  end

  -- What Nearby lists from here: the nearest towns and the nearest businesses, NEARBY_COUNT of each, or once the
  -- player picks a distance, those in its band; nearest first by estimated road distance. The place the player is
  -- at is left out. Returns the rows as { place, metres }.
  function c:nearbyPlaces(current, here, place, pickup, explicit)
    local freight = self.freight
    local band = freight and explicit and (jobs.FILTERS[self.jobDistance] or { 0, jobs.LONG_KM }) or nil
    local businesses = freight and freight:nearby(current, explicit and (self.jobDistance or 'any') or 'nearest')
    local except = pickup and pickup.inZone and place.type == 'business' and place.id or here and here.id
    return places.nearby(current, band, NEARBY_COUNT, except, businesses)
  end

  function c:nearbyView(current, here, place, pickup, now, explicit)
    local nearbyRows, found = {}, {}
    if current then
      found = self:nearbyPlaces(current, here, place, pickup, explicit)
      local pins = {}
      local changed = false
      local currentPins = self.nearbyBusinessPins or {}
      for _, row in ipairs(found) do
        local stop = row.place
        local isBusiness = stop.type == 'business'
        local bearing = location.bearing(current, stop)
        nearbyRows[#nearbyRows + 1] = { id = stop.id, name = stop.name, type = stop.type, category = stop.category,
          source = stop.source, latitude = stop.latitude, longitude = stop.longitude, region = stop.region, size = stop.size,
          distanceMetres = row.metres, dots = self:dots(stop, now),
          direction = location.compassPoint(bearing), letters = location.compassLetters(bearing),
          gps = not isBusiness and self.gpsTown == stop.id or nil,
          destination = self.load ~= nil and not self.load.drop and self.load.to == stop.id }
        if isBusiness then
          pins[stop.id] = stop
          if not currentPins[stop.id] then changed = true end
        end
      end
      for id in pairs(currentPins) do if not pins[id] then changed = true; break end end
      if changed then self.previousNearbyBusinessPins = currentPins end
      self.nearbyBusinessPins = pins
    end
    return nearbyRows, found
  end

  -- Whether a Nearby search made at snap.point is out of date: the businesses changed, or the player has driven on.
  function c:nearbyStale(snap, current)
    return not snap or snap.generation ~= self.freight.generation or snap.revision ~= self.freight.revision
      or self.clock - snap.at >= 1 and location.distance(snap.point, current) >= 25
  end

  -- The top of Nearby's local preview, for the dash's compass, kept like a Nearby search.
  local function nearestStop(self, current, rows)
    return { point = location.copy(current), revision = self.freight.revision, generation = self.freight.generation,
      at = self.clock, place = rows[1] and rows[1].place }
  end

  function c:refreshNearby(current, explicit)
    local here = self:freightTownHere(self:here())
    local place = self:boardOrigin(here, current)
    local pickup = place and self:pickupView(place, current)
    local rows, found = self:nearbyView(current, here, place, pickup, self.now(), explicit)
    self.nearbySnapshot = { point = location.copy(current), revision = self.freight.revision,
      generation = self.freight.generation, explicit = explicit, at = self.clock, rows = rows }
    if not explicit then
      self.nearestPickup = nearestStop(self, current, found)
    end
  end

  -- The dash's compass to the nearest pickup, town or business alike: the top of Nearby's local preview (even while
  -- Nearby shows a chosen distance), with the same estimated road distance. Nearby leaves out where the player is:
  -- the town they are in counts until they reach its pickup point, and the business pickup they are at counts so
  -- that on foot the needle leads to its door.
  -- Within pickups.COUNTDOWN_METRES it counts down the metres to the pickup point itself.
  function c:pickupCompass(current, heading)
    local nearest, here = self.nearestPickup, self:freightTownHere(self:here())
    local place = self:boardOrigin(here, current)
    if self:nearbyStale(nearest, current) then
      nearest = nearestStop(self, current, self:nearbyPlaces(current, here, place, place and self:pickupView(place, current), false))
      self.nearestPickup = nearest
    end
    local stop = nearest.place
    local function nearer(other, untilThere)
      if not other or other == stop then return end
      local pickup = untilThere and self:pickupView(other, current)
      if pickup and pickup.inZone then return end
      if not stop or (location.distance(current, other) or math.huge) <= (location.distance(current, stop) or math.huge) then
        stop = other
      end
    end
    nearer(here, true)
    if place and place.type == 'business' then nearer(place) end
    if not stop then return nil end
    local view
    if stop.type == 'business' then
      view = self.freight:guide(stop, current, heading, self.onFoot)
    else
      view = pickupLogic.town.compass(current, self:pickupSpot(stop), heading)
      if view then
        view.id, view.name, view.radiusMetres = stop.id, stop.name, pickupLogic.town.RADIUS
        view.inZone = view.distanceMetres <= view.radiusMetres
      end
    end
    if not view then return nil end
    view.type = stop.type or 'town'
    if view.distanceMetres > pickupLogic.town.COUNTDOWN_METRES then
      view.distanceMetres = places.roadEstimate(current, stop) or view.distanceMetres
    end
    return view
  end

  -- The route filter is a one-shot search. Driving only updates the local
  -- preview. The job board has a separate lifetime tied to the Dispatch tab.
  function c:updateFreightPanel(current)
    local heading = self.onFoot and current.cameraHeading or current.heading
    local snapshot = self.nearbySnapshot
    if not snapshot or snapshot.generation ~= self.freight.generation or snapshot.revision ~= self.freight.revision
        or not snapshot.explicit and self:nearbyStale(snapshot, current) then
      self:refreshNearby(current, false)
    end
    self.cachedCompass = not self.load and not self.hire
      and self:pickupCompass(current, heading or self.heading) or nil
    if self.freightPanel ~= 'town' or self.load or self.hire then
      self.browsing = nil
      return
    end
    local here = self:freightTownHere(self:here())
    local place = self:boardOrigin(here, current)
    if not place then self.browsing = nil; return end
    local previous = self.browsing
    local seed = self:boardSeed()
    local window = math.floor(self.now() / jobs.SHORTAGE_SECONDS)
    if previous and previous.id == place.id and previous.revision == self.freight.revision
        and previous.seed == seed and previous.window == window then return end
    self.browsing = nil
    local pickup = self:pickupView(place, current)
    if not pickup or not pickup.inZone then return end
    if place.type == 'business' then
      if self:freightInteractionProblem(place, place) then return end
    elseif self:takeProblem(here) then return end
    self.browsing = { id = place.id, revision = self.freight.revision, seed = seed, window = window,
      offers = self:board(place) }
  end

  local noOffers = {}
  function c:tradeView(current)
    local now = self.now()
    local here = current and self:freightTownHere(self:here())
    local place = self:boardOrigin(here, current)
    local pickup = place and self:pickupView(place, current)
    local anchor = place or (current and (places.nearest(current, 1)[1] or {}).place)
    local freightCompass = self.freight and not self.load and not self.hire
      and current and self.cachedCompass or nil
    local nearbyRows = self.nearbySnapshot and self.nearbySnapshot.rows or {}
    if current and not self.freight then
      nearbyRows = self:nearbyView(current, here, place, pickup, now)
    end
    local town
    if place then
      local problem = self:tradeProblem(place)
      local takeProblem = self:takeProblem(here)
      local kind = jobs.character(place)
      local delivery
      if self.load and not self.load.drop and self.load.to == place.id then
        local why = self:deliveryProblem(place)
        -- The reason Deliver is off, whichever check stopped it, so the HUD can say why.
        delivery = { pay = self.load.pay, problem = problem or why, allowed = problem == nil and why == nil }
      end
      local refuel = self:refuelQuote()
      local offers
      if self.freight then
        offers = self.browsing and self.browsing.id == place.id and self.browsing.offers or noOffers
      end
      local board, freightProblem, metres, door = self:boardView(place, takeProblem == nil and not self.load, offers)
      local freightBoard = place.type == 'business'
      town = {
        id = place.id, name = place.name, size = place.size, stopped = self.odometer:stopped(),
        business = freightBoard or nil,
        problem = not freightBoard and (problem == ON_FOOT and 'Get back in your truck for town pickup and delivery.' or problem) or nil,
        region = place.region, boost = jobs.roadBonusFor(places.boost(place)), character = characterText[kind],
        jobs = board, distance = self.jobDistance or 'any',
        -- Whether this board's one Roll is used (until the next delivery).
        rolled = self:boardRolled() or nil,
        -- The board's town and the player (with the way they face), for the jobs board's map.
        at = location.copy(place),
        me = location.valid(current) and { latitude = current.latitude, longitude = current.longitude,
          heading = self.lastSample and location.finite(self.lastSample.heading) and self.lastSample.heading or self.heading } or nil,
        -- Why the jobs can't be taken here, such as not being at the pickup point.
        takeProblem = freightBoard and freightProblem or (not freightBoard and takeProblem or nil),
        pickup = pickup,
        delivery = delivery,
        refuel = refuel and { litres = refuel.litres, cost = refuel.cost, full = refuel.full } or nil,
        refuelAllowed = self:refuelProblem() == nil and self.fuelTank ~= nil and refuel ~= nil and not refuel.full and refuel.litres > 0
          and not self.refuelPending and not self.hire and not self.onFoot,
      }
      if freightBoard and pickup and (pickup.inZone or (location.distance(current, place) or math.huge) <= 65) then
        local context = table.concat({ place.id, self.onFoot and 'foot' or 'cab',
          door and 'door' or 'pin', pickup.inZone and 'pickup ready' or 'preview',
          self.odometer:stopped() and 'stopped' or 'moving', freightProblem or 'in range' }, ' | ')
        if self.freightPickupContext ~= context then
          self.freightPickupContext = context
          local eligible = 0
          for _, row in ipairs(board) do if row.allowed then eligible = eligible + 1 end end
          local truckMetres = self.onFoot and location.distance(self.footCar, place)
          self.diag:event('freight_pickup_context', string.format('%s | %.2f m | truck %.2f m | %d/%d eligible',
            context, metres or -1, truckMetres or (not self.onFoot and metres) or -1, eligible, #board))
        end
      elseif self.freightPickupContext then
        self.freightPickupContext = nil
        self.diag:clear('freight_pickup_context')
      end
    end
    local loadView
    if self.load and self.load.drop then
      local good, from, drop = goods.get(self.load.good), places.get(self.load.from), self.load.drop
      local bearing = current and location.bearing(current, drop)
      local heading = self.lastSample and location.finite(self.lastSample.heading) and self.lastSample.heading or self.heading
      local away = current and location.distance(current, drop)
      local problem = self:dropProblem()
      local section = self.load.contract and contracts.get(self.load.contract)
      local radius = section and contracts.FINISH_RADIUS or self.load.beacon and beacons.RADIUS or jobs.DROP_RADIUS
      local teleporting = self.contractTeleportAt ~= nil and self.clock - self.contractTeleportAt < TELEPORT_WAIT_SECONDS
      loadView = {
        good = good.name, goodId = good.id, units = self.load.units or self.load.slots, slots = self.load.slots,
        kg = self.load.kg, pay = self.load.pay, drivenKm = self.load.drivenKm, from = from.name,
        to = section and section.name or 'off-road drop', beacon = self.load.beacon or nil,
        insurance = self.load.beacon and beacons.INSURANCE_FEE or nil,
        contract = section and { name = section.name, region = section.region, summary = section.summary,
          special = section.special or nil, cost = self.load.cost,
          started = self.load.started == true, start = location.copy(section.start),
          startMetres = current and location.distance(current, section.start) or nil,
          teleportAllowed = not self.load.started and self.adapter.teleport ~= nil and not teleporting,
          teleporting = not self.load.started and teleporting or nil } or nil,
        distanceMetres = away, direction = bearing and location.compassPoint(bearing) or nil,
        drop = {
          distanceMetres = away, bearing = bearing,
          -- Which way to turn: the spot's bearing from the way the car points (or last went), 0 is straight ahead.
          arrow = bearing and heading and (bearing - heading) % 360 or nil,
          inZone = away ~= nil and away <= radius, radiusMetres = radius,
          delivery = { allowed = problem == nil, problem = problem },
        },
      }
    elseif self.load then
      local good, to, from = goods.get(self.load.good), self.load.destination or places.get(self.load.to),
        self.load.origin or places.get(self.load.from)
      local spot = self:jobDropSpot()
      loadView = {
        good = good.name, goodId = good.id, units = self.load.units or self.load.slots, slots = self.load.slots,
        kg = self.load.kg, pay = self.load.pay, drivenKm = self.load.drivenKm, fuelRun = self:fuelRunLoadView(), powerRun = self.load.powerRun or nil,
        -- A fluid load's slots are its litres.
        litres = good.kind == 'fluid' and self.load.slots or nil,
        from = from.name, to = to.name, destination = location.copy(spot),
        distanceMetres = current and places.roadEstimate(current, spot) or nil,
        direction = current and location.compassPoint(location.bearing(current, spot)) or nil,
        lookup = self:businessWanted(),
        point = self:dropPointView(current),
      }
      local b = self.load.destination or self.load.business
      if b then
        local point = loadView.point or {}
        local problem = self:businessProblem()
        loadView.business = { name = b.name, kind = business.label(b) or (b.type == 'town' and 'Town pickup point' or 'Freight stop'),
          distanceMetres = point.distanceMetres,
          -- In range whenever Deliver works: the marker's radius online can be smaller than the one delivery checks.
          near = point.near == true or problem == nil, inZone = point.inZone == true or problem == nil, door = point.door, id = b.id,
          radiusMetres = point.radiusMetres, delivery = { allowed = problem == nil, problem = problem } }
      end
    end
    -- A job that had JATO rockets fitted pays nothing (rockets.lua).
    if loadView and self.load.rockets then loadView.pay, loadView.rockets = 0, true end
    if self.bulkLoad then loadView=require('earthFreight/corporationFuel').delivery(self) end
    local fuelRuns = not self.bulkLoad and self:fuelRunsView(current) or nil
    if self.freight then
      local pickupState = pickup and pickup.inZone and (town.takeProblem or 'in range') or 'outside pickup'
      local fuelState = not fuelRuns and 'unavailable' or not fuelRuns.hub and 'no hub'
        or string.format('%s %s %d offers%s', fuelRuns.hub.id, fuelRuns.atDepot and 'at depot' or 'away',
          #fuelRuns.runs, fuelRuns.finding and ' finding stations' or '')
      local context = table.concat({ self.onFoot and 'foot' or 'cab', place and place.id or 'no town',
        self.load and 'active load' or pickupState, fuelState }, ' | ')
      if self.dispatchContext ~= context then
        self.dispatchContext = context
        self.diag:event('dispatch_context', context)
      end
    end
    return {
      here = place and { id = place.id, name = place.name, size = place.size } or nil,
      -- The region you are in, from the nearest place, and what its roads add to a job's pay.
      region = anchor and { name = anchor.region, boost = jobs.roadBonusFor(places.boost(anchor)) } or nil,
      where = self:whereView(current, place, anchor),
      nearbyRows = nearbyRows,
      -- Out of town, the player (with the way they face), for the Nearby map.
      nearbyMe = not place and location.valid(current) and { latitude = current.latitude, longitude = current.longitude,
        heading = self.lastSample and location.finite(self.lastSample.heading) and self.lastSample.heading or self.heading } or nil,
      nearbyLocal = self.freight and not (self.nearbySnapshot and self.nearbySnapshot.explicit) or nil,
      freightCompass = freightCompass,
      town = town, load = loadView,
      bestJob = not self.load and place and self:bestJob(place, town and town.jobs) or nil,
      shortages = anchor and self:shortagesNear(anchor, now) or {},
      fuelRuns = fuelRuns,
      powerRuns = self:powerRunsView(current),
      abandonAllowed = self:activeCargo() ~= nil, abandonArmed = self.abandonArmed, abandonFee = jobs.ABANDON_FEE,
      -- The special delivery is given up instead: its load and cost are lost, with no fee.
      giveUp = self.load and self.load.cost and self.load.contract and { started = self.load.started == true, cost = self.load.cost } or nil,
    }
  end

  function c:shippingView(current)
    if not current or self.state ~= 'READY' or not self.arrived then return nil end
    local problem = self:shippingProblem()
    -- The rig being moved sets the price (relocationClass): its class, and what each class costs before distance.
    local licence = require('earthFreight/licence')
    local class = self:relocationClass()
    local ladder = {}
    for i, k in ipairs(licence.CLASSES) do ladder[i] = { id = k.id, name = k.name, fee = shipping.classFee(i), mine = i == class or nil } end
    -- The player's bases, at half price. home: the first, as before.
    local bases = {}
    for _, spot in ipairs(self:baseDestinations()) do
      local here, fee = shipping.arrived(current, spot), self:relocationFee(current, spot, 'base')
      bases[#bases + 1] = { id = spot.id, name = spot.name, region = spot.region, fee = fee, here = here,
        fullFee = self:relocationFee(current, spot), distanceMetres = location.distance(current, spot),
        allowed = problem == nil and not here and self:canAfford(fee) }
    end
    local homeView = bases[1]
    -- The town sponsoring relocations: free.
    local offer, left = self:currentOffer()
    local offerView
    if offer then
      local here = shipping.arrived(current, offer)
      offerView = { id = offer.id, name = offer.name, region = offer.region, boost = jobs.roadBonusFor(offer.boost), fee = 0,
        fullFee = self:relocationFee(current, offer), distanceMetres = location.distance(current, offer),
        secondsLeft = left, here = here, allowed = problem == nil and not here }
    end
    local playersView = self:playersView(current, problem)
    local b = self.booking
    -- Teleport there rests while Earth carries out the last press.
    local teleporting = self.bookingTeleportAt ~= nil and self.clock - self.bookingTeleportAt < TELEPORT_WAIT_SECONDS
    return {
      offer = offerView, home = homeView, bases = bases, players = playersView, mapAllowed = problem == nil,
      rig = { id = licence.CLASSES[class].id, name = licence.CLASSES[class].name, fee = shipping.classFee(class),
        farFee = math.floor(shipping.classFee(class) * shipping.MAX_TIMES + 0.5) },
      ladder = ladder,
      problem = problem, feedback = self.shippingFeedback,
      pending = self.offer and { name = self.offer.name, fee = self.offer.fee, radiusKm = shipping.OFFER_RADIUS_METRES / 1000,
        distanceMetres = location.distance(current, self.offer) } or nil,
      booking = b and { id = b.id, name = b.name, region = b.region, fee = b.fee, offer = b.offer == true, kind = b.kind, latitude = b.latitude, longitude = b.longitude,
        distanceMetres = location.distance(current, b),
        teleportAllowed = self.adapter.teleport ~= nil and not teleporting, teleporting = teleporting or nil } or nil,
    }
  end

  function c:view()
    local units=require('earthFreight/measurements').read()
    require('earthFreight/distanceUnits').set(units.distance)
    local current = self.lastSample and self.lastSample.valid and location.copy(self.lastSample) or nil
    -- Where the player goes to carry on: the last save, or the start before the first save.
    local resume = not self.arrived and not self.error and location.copy(self.startupTarget) or nil
    local base = location.copy(self.profile and self.profile.base or self.creationBase)
    local status = messages[self.reason]
    -- A quote only stands for the vehicle it was made for.
    local quote = self.quote
    local vehicleId = self.lastSample and self.lastSample.valid and self.lastSample.vehicle and self.lastSample.vehicle.id
    if quote and (self.error or vehicleId ~= quote.vehicleId) then quote = nil end
    if self.state == 'CONFIG_REQUIRED' then
      status = 'Set valid base coordinates in the Worldwide Trucking Career configuration, then load the level again.'
    elseif self.state == 'ERROR' then
      local waitingProblem = self.error == 'mp_waiting' and self.mp and self.mp:waitingProblem(self.clock)
      status = waitingProblem and errorMessages['mp_' .. waitingProblem] or errorMessages[self.error] or errorMessages.internal_error
    elseif self.state == 'READY' and not self.arrived then
      status = self.depotResume and 'Resume at the depot approach. Stop clear of the yard. Your truck can return outside if the yard is not ready.'
        or goMessages[(self.mode == 'start' and not resume) and 'choose' or self.mode]
    elseif self.state == 'READY' then
      status = nil
    elseif not status then status = messages.position_invalid end
    local teleporting = self.teleportAskedAt ~= nil and self.clock - self.teleportAskedAt < TELEPORT_WAIT_SECONDS
    local label = labels[self.state]
    local startTown = self:startTown()
    if self.state == 'READY' and not self.arrived then
      if self.mode == 'resume' then label = self.depotResume and 'GO TO YOUR DEPOT APPROACH' or 'GO TO YOUR LAST SAVE'
      elseif resume then label = 'GO TO ' .. (startTown or 'YOUR START'):upper()
      else label = 'CHOOSE WHERE YOU START' end
    end
    local active = self.profile ~= nil and not self.error
    local flashShown = self.flash ~= nil and self.clock - self.flash.at < FLASH_SECONDS
    -- Before the player is back at their save, the card and the cargo space are the saved car's.
    local car, savedSpace = self:carCard()
    local space = savedSpace or self:space()
    local trade = (self.state == 'READY' and self.arrived) and self:tradeView(current) or {}
    return {
      measurements=units, state = self.state, stateLabel = label, mode = self.mode,
      loadIn = self.loadIn and { text = self.loadIn.text } or nil,
      sessionStatus = self.policyFault or status, arrived = self.arrived,
      -- The base is not shown; it stays in the state for tools and tests.
      base = base,
      resume = resume,
      resumeDistanceMetres = current and resume and location.distance(current, resume) or nil,
      resumeRadiusMetres = self.configuration and self.configuration.resumeRadiusMetres or nil,
      -- Teleport there is offered until arrival, and rests while Earth carries out the last press.
      teleportAllowed = resume ~= nil and self.state == 'READY' and self.adapter.teleport ~= nil and not teleporting,
      -- Respawn my truck at base (depotController.lua): for a saved career that won't come back where it was.
      rescueAllowed = resume ~= nil and self.rescueTarget ~= nil and self:rescueTarget() ~= nil and self.adapter.teleport ~= nil
        and not teleporting or nil,
      teleportFeedback = resume and (self.teleportAskedAt and not teleporting
        and 'Not there yet? Press Teleport there again, or copy the coordinates into the BeamNG.Earth map.'
        or self.teleportFeedback) or nil,
      startTown = startTown,
      startHereAllowed = self:startHereAllowed(),
      startingMoney = STARTING_MONEY,
      -- On a BeamMP server: the start page then calls the career the server's, not the offline one on this PC.
      online = self.mp ~= nil or nil,
      playerName = self.playerName,
      -- Online, with no name typed yet: the name the player joined the server with, to fill in the name box.
      onlineName = not self.playerName and self:onlineName() or nil,
      nameUnsaved = self.playerName ~= self.savedName,
      newGameAllowed = self:newGameAllowed(),
      newGameArmed = self.newGameArmed,
      -- Backups on the start page, newest first (persistence.lua): on a trucking server the career is the server's.
      backups = self:restoreAllowed() and self.store.backups or nil,
      restoreArmed = self.restoreArmed,
      restoreFeedback = self.restoreFeedback,
      vehicle = current and self.lastSample.vehicle and {
        model = self.lastSample.vehicle.model, id = self.lastSample.vehicle.id,
      } or nil,
      -- The start page's Your truck card and the career so far.
      car = car,
      career = self.profile and {
        jobsDone = self.profile.progression.jobsDone or 0,
        contractsDone = #(self.profile.progression.contractsDone or {}), contractsTotal = #contracts.LIST, contractsOn = jobs.CONTRACTS or nil,
      } or nil,
      balance = self.profile and self.profile.progression.balance or STARTING_MONEY,
      totalDistanceKm = self.profile and self.profile.progression.totalDistanceKm or 0,
      unsavedDistanceKm = self.profile and math.max(0, self.profile.progression.totalDistanceKm - self.savedDistanceKm) or 0,
      unsavedBalance = self.profile and math.max(0, self.profile.progression.balance - self.savedBalance) or 0,
      unsavedSpending = self.profile and math.max(0, self.savedBalance - self.profile.progression.balance) or 0,
      -- Cargo space from the boxes on the car, the fuel in the tank, and trading.
      space = { slots = space.slots, kg = space.kg, boxes = space.boxes, boot = space.boot, litres = space.litres, tanks = space.tanks },
      fuel = self.fuel and { consumption=self.consumption and self.consumption.rate, litres = self.fuel.litres, capacity = self.fuel.capacity, pricePerLitre = self:fuelPrice().perLitre } or nil,
      refuel = self:refuelView(),
      here = trade.here, region = trade.region, where = trade.where, town = trade.town, load = trade.load, bestJob = trade.bestJob,
      nearbyLocal = trade.nearbyLocal, nearbyRows = trade.nearbyRows, nearbyMe = trade.nearbyMe,
      jobDistance = trade.nearbyRows and (self.jobDistance or 'any') or nil,
      freightCompass = trade.freightCompass,
      -- Whose turf the truck is in, for the line under the town name (the same check as the turf messages).
      turf = self.turf or nil,
      -- The land race on a server: the share of Earth's land the player's corp holds, and who leads.
      land = self:landView(),
      -- The Land Race tab's race and season leaderboard, on a server only.
      standings = self:standingsView(),
      shortages = trade.shortages, fuelRuns = trade.fuelRuns, powerRuns = trade.powerRuns,
      streetView = self:streetViewView(),
      baseMap = self:baseMapView(),
      navigation = self:navigationView(),
      radio = self:radioView(),
      sightseeing = self:sightseeingView(current),
      trials = self:trialsView(current),
      -- Whether the truck is stopped, so the HUD can open the jobs board once the player stops at a pickup point.
      stopped = self.odometer ~= nil and self.odometer:stopped() or false,
      gpsAllowed = self.adapter.setDestination ~= nil and self.state == 'READY' and self.arrived and not self.hire,
      gpsFeedback = self.gpsFeedback,
      abandonAllowed = trade.abandonAllowed, abandonArmed = trade.abandonArmed, abandonFee = trade.abandonFee, giveUp = trade.giveUp,
      -- Recover rig, on the Route tab (trailers.lua).
      recover = (self.state == 'READY' and self.arrived and not self.hire)
        and { problem = self:recoverProblem(), feedback = self.recoverFeedback } or nil,
      -- The special delivery's Raiders and rounds (desertRun.lua).
      desert = self:desertView(),
      raiderCaught = self:raiderCaughtView(), desertDone = self:desertDoneView(),
      tradeFeedback = self.tradeFeedback,
      depotRigWaiting = self.insideDepotRigHold and self.teleportFeedback,
      depotRigCancel = self.insideDepotRigHold and { reason = self:homeRigCancelProblem() } or nil,
      depotRigRetry = self.insideDepotRigHold and ((self.insideDepotRigHold.failures or 0) >= 4 or self.insideDepotRigHold.unfrozen) or false,
      fuelFeedback = self.fuelFeedback,
      flash = flashShown and { kind = self.flash.kind, title = self.flash.title, text = self.flash.text } or nil,
      repairQuoteAllowed = active and self.garage ~= nil and not self.hire and not self.onFoot and not (self.desertLoad and self:desertLoad()),
      repairQuote = quote and quote.cost or nil,
      -- Crash cover (crashCover.lua): what it costs, and the crashes on the job on board.
      policy = self:policyView(),
      crashCover = self:crashCoverView(),
      crashes = not self:policyActive() and self.load and (self.load.crashes or 0) > 0 and self:crashCut() > 0 and { count = self.load.crashes, cut = self:crashCut(),
        percent = math.floor(crashCover.JOB_SHARE * 100 + 0.5), maxPercent = math.floor(crashCover.MAX_JOB_SHARE * 100 + 0.5) } or nil,
      repairOwed = not self:policyActive() and self.owedDamage > 0 and pricing.repairCost(self.owedDamage, self:carValueOf(self.ownedParts and self.ownedParts.id)) or nil,
      repairAllowed = quote ~= nil and not self.pendingParts and not self.pendingCar and not self.onFoot,
      repairFeedback = self.repairFeedback,
      insurance = self:insuranceView(),
      tow = self:towView(),
      insuranceDebt = self:insuranceOwed() > 0 and { owed = self:insuranceOwed(), payAllowed = self:payInsuranceAllowed(),
        sharePercent = math.floor(workshop.DEBT_SHARE * 100 + 0.5) } or nil,
      onFoot = self.onFoot == true,
      -- Why Buy parts, Buy new truck or trailer and Buy second hand are off, or nil when they are on.
      garageLocked = self.onFoot and 'Get back in your car to change parts or cars.' or self:towDebtProblem(),
      partsChange = self.pendingParts and {
        added = self.pendingParts.added, removed = self.pendingParts.removed,
        partsCost = self.pendingParts.partsCost, repair = self.pendingParts.repair, cost = self.pendingParts.cost,
      } or nil,
      buyPartsAllowed = self:buyPartsAllowed(),
      -- The trailer's parts bill, on the Trailer card (trailers.lua).
      trailerPartsChange = self.pendingTrailerParts and {
        added = self.pendingTrailerParts.added, removed = self.pendingTrailerParts.removed, cost = self.pendingTrailerParts.cost,
        payAllowed = self:buyTrailerPartsAllowed(), problem = self:trailerPartsProblem(),
      } or nil,
      revertPartsAllowed = self.pendingParts ~= nil,
      partsFeedback = self.partsFeedback,
      carChange = self.pendingCar and {
        name = self.pendingCar.name, price = self.pendingCar.price, extras = self.pendingCar.extras,
        tradeIn = self.pendingCar.tradeIn, repair = self.pendingCar.repair, cost = self.pendingCar.cost,
        -- With a free slot in Your cars: what keeping the old car costs, or that every slot is taken.
        keepCost = self:carSlotFree() and self.pendingCar.keepCost or nil,
        slotsFull = not self:carSlotFree() or nil, keepSlot = self:carSlotFree() and #self:parkedCars() + 2 or nil,
        slotHint = not self:carSlotFree() and self:slotHint() or nil,
        oldName = self.ownedParts and self.ownedParts.name or nil,
        used = self.pendingCar.used and { km = self.pendingCar.used.km, newPrice = self.pendingCar.used.newPrice } or nil,
      } or nil,
      -- Goes up each time a car picked in the vehicle menu closes it: the HUD opens the Garage tab on its bill.
      carBillShown = self.carBillShown,
      usedCars = self:usedCarsView(),
      carYard = self:carYardView(),
      trailer = self:trailerView(),
      buyCarAllowed = self:buyCarAllowed(),
      keepCarAllowed = self:keepCarAllowed(),
      revertCarAllowed = self.pendingCar ~= nil,
      carFeedback = self.carFeedback,
      saveAllowed = self:saveProblem() == nil,
      saveProblem = self:saveProblem(), manualSaveStatus = self.manualSaveStatus,
      heli = self:heliView(current), beacon = self:beaconView(current),
      shipping = self:shippingView(current),
      mayday = self:maydayView(current),
      loot = self:lootView(),
      vip = self:vipView(current),
      thief = self:thiefView() or self:robberView() or self:robberyResultView(),
      robbery = self:robberyView(),
      robMe = self:robMeView(),
      rules = self:rulesView(),
      -- The Licence card on the Garage page, and why a bill or the jobs board is locked (licence.lua).
      tour = self:tourView(),
      licence = self.licenceView and self:licenceView() or nil,
      admin = self:adminView(),
      empSound = self.empSounds or 0,
      gateSound = self.gateSounds or 0,
      cashSound = self.cashSounds or 0,
      away = self:awayView(),
      home = self:infrastructureView(self:homeView(current)),
      fleet = self:fleetView(),
      repairAtHome = self:homeSpot() ~= nil and self:atHome() or nil,
      rockets = self.rockets or nil,
      relocateHere = self:relocateHereView(current),
      footAway = self:footAwayView(current),
      stranded = self.stranded and current and {
        latitude = self.stranded.latitude, longitude = self.stranded.longitude,
        distanceMetres = location.distance(current, self.stranded),
      } or nil,
      saveFeedback = self:serverSaveWarning() or self.feedback,
    }
  end

  -- The game's own numbers for the HUD's help page, so its text always matches the prices and rules in play,
  -- and whether this game is online (some help sections are for online play only).
  function c:rulesView()
    -- Weights and volumes in the help follow BeamNG's own Units setting (measurements.lua).
    local units = require('earthFreight/measurements').read()
    local percent = function(share) return math.floor(share * 100 + 0.5) .. '%' end
    local rules = {
      online = self.mp ~= nil and self.mp.state == 'server',
      -- Backups on the start page (persistence.lua).
      backups = persistence.BACKUPS, backupMinutes = math.floor(persistence.BACKUP_EVERY / 60 + 0.5),
      -- What robbers and thieves take is kept off the help page on purpose (MadMerick): the alerts show the amount.
      robberMinKm = math.floor(roadRobber.MIN_JOB_METRES / 1000 + 0.5),
      thiefMinutes = math.floor(thief.HOUR_SECONDS / 60 + 0.5), thiefAwayKm = math.floor(thief.MIN_AWAY_METRES / 1000 + 0.5),
      empRange = emp.RANGE, empSeconds = emp.CHARGE_SECONDS,
      -- VIP Race Transit (vip.lua).
      vipKmh = require('earthFreight/vip').AVERAGE_KMH, vipStart = require('earthFreight/vip').START_SECONDS .. ' seconds',
      vipCircle = require('earthFreight/vip').ARRIVE_METRES,
      vipPerKm = dollars(require('earthFreight/vip').PAY_PER_KM), vipMaxKmh = require('earthFreight/vip').MAX_KMH,
      vipEarly = percent(1 - require('earthFreight/vip').EARLY_SHARE), vipBonus = percent(require('earthFreight/vip').BONUS_SHARE),
      vipLate = percent(require('earthFreight/vip').LATE_SHARE - 1),
      vipNextMinutes = math.floor(require('earthFreight/vip').REPLACE_SECONDS / 60 + 0.5),
      -- World Tour (worldTour.lua).
      tourBeamKm = require('earthFreight/worldTour').BEAM_METRES / 1000,
      -- Loot drops (lootDrops.lua).
      lootCone = require('earthFreight/lootDrops').CONE,
      lootEveryKm = math.floor(require('earthFreight/lootDrops').ROLL_KM / require('earthFreight/lootDrops').CHANCE + 0.5),
      lootBeamKm = require('earthFreight/lootDrops').BEAM_METRES / 1000,
      lootFitMetres = require('earthFreight/lootDrops').FIT_METRES,
      lootLeaveMetres = require('earthFreight/lootDrops').LEAVE_METRES,
      lootGoneKm = require('earthFreight/lootDrops').GONE_METRES / 1000,
      basePrice = dollars(home.PRICE), baseRepairOff = percent(home.REPAIR_SHARE),
      startSlots = fleet.START_SLOTS, baseSlots = fleet.BASE_SLOTS, boughtSlots = fleet.BOUGHT_SLOTS,
      slotPrice = dollars(fleet.SLOT_PRICE), driveFee = dollars(fleet.SWAP_FEE), sellShare = percent(pricing.CAR_TRADE_IN_SHARE),
      noPriceCar = dollars(pricing.DEFAULT_CAR_PRICE), noPricePart = dollars(pricing.DEFAULT_PART_PRICE),
      partTradeIn = percent(pricing.PART_TRADE_IN_SHARE),
      axleKg = require('earthFreight/measurements').tonnes(trailers.AXLE_KG),
      trailerStartSlots = trailers.START_SLOTS, trailerBaseSlots = trailers.BASE_SLOTS, trailerBoughtSlots = trailers.BOUGHT_SLOTS,
      trailerSlotPrice = dollars(trailers.SLOT_PRICE),
      towRange = workshop.TOW_RANGE, insuranceMin = dollars(workshop.INSURANCE_FEE), debtShare = percent(workshop.DEBT_SHARE),
      recoverSeconds = trailers.RECOVER_COOLDOWN_SECONDS,
      abandonFee = dollars(jobs.ABANDON_FEE), longHaulMinKm = jobs.LONG_HAUL[1], longHaulMaxKm = jobs.LONG_HAUL[2], longHauls = jobs.LONG_HAULS, jobRounds = jobs.ROUNDS,
      heliFee = dollars(heli.HIRE_FEE), heliCrash = dollars(heli.CRASH_FEE), runwayMetres = heli.RUNWAY_METRES, rocketClearMetres = heli.CLEAR_METRES,
      beaconPay = dollars(beacons.PAY), beaconInsurance = dollars(beacons.INSURANCE_FEE),
      crashShare = percent(crashCover.JOB_SHARE), crashMax = percent(crashCover.MAX_JOB_SHARE),
      crashNoJob = percent(crashCover.NO_JOB_SHARE), crashNoJobMin = dollars(crashCover.NO_JOB_MIN),
      contractFee = dollars(contracts.FEE), relocateLearner = dollars(shipping.classFee(1)),
      relocateRoadTrain = dollars(shipping.classFee(#shipping.CLASS_FEES)), relocateKmStep = shipping.KM_STEP,
      relocateKmShare = math.floor(shipping.KM_SHARE * 100 + 0.5) .. '%', relocateMaxTimes = shipping.MAX_TIMES,
      relocateBaseShare = math.floor(shipping.BASE_SHARE * 100 + 0.5) .. '%', offerKm = math.floor(shipping.OFFER_RADIUS_METRES / 1000),
      fuelRunMinKm = fuelruns.MIN_KM, fuelRunMaxKm = fuelruns.MAX_KM,
      powerRunMinKm = require('earthFreight/powerruns').MIN_KM, powerRunMaxKm = require('earthFreight/powerruns').MAX_KM, mineReachKm = require('earthFreight/powerruns').MINE_REACH_KM,
      plantMetres = business.RADII.power_plant, mineMetres = business.RADII.coal_mine, townFuelTimes = fuel.TOWN_PRICE_TIMES,
      toll = percent(magnate.TOLL),
      pickupMetres = pickupLogic.town.RADIUS, freightVehicleMetres = pickupLogic.freight.VEHICLE_RADIUS, freightMinMetres = jobs.FREIGHT_MIN_METRES,
      -- The Shed in the Desert (special.lua, desertRun.lua).
      desertKm = contracts.special.KM, desertPayTimes = contracts.special.PAY_TIMES, desertEmps = contracts.special.EMP_CHARGES,
      desertRuns = contracts.special.RUNS_PER_DAY, desertMaxCost = dollars(contracts.special.MAX_COST),
      desertMaxPay = dollars(contracts.special.MAX_COST * contracts.special.PAY_TIMES), raiderEmpKmh = contracts.desertRun.RAIDER_EMP_KMH,
      raiderEmpMetres = contracts.desertRun.RAIDER_EMP_METRES, raiderEmpCloseKm = contracts.desertRun.RAIDER_EMP_ANY_SPEED_KM,
      raiderStallSeconds = contracts.desertRun.STALL_SECONDS,
      desertPerKg = units.weight == 'lb' and (dollars(contracts.special.PRICE_PER_KG / 2.20462262) .. ' a lb')
        or (dollars(contracts.special.PRICE_PER_KG) .. ' a kg'),
      desertCrateKg = require('earthFreight/measurements').kilograms(goods.get('precursors').kg),
      desertCratePrice = dollars(contracts.special.unitPrice(goods.get('precursors'))),
      desertLitrePrice = string.format('$%.2f', contracts.special.unitPrice(goods.get('precursors_fluid')) / goods.get('precursors_fluid').litres
        * (units.volume == 'gal' and 3.785411784 or 1)) .. (units.volume == 'gal' and ' a gallon' or ' a litre'),
      longTanker = require('earthFreight/measurements').litres(34000),
      depotStarterFuel = require('earthFreight/measurements').litres(500),
      depotFuelStation = dollars(require('earthFreight/infrastructureConfig').fuelPrice),
    }
    -- Licence classes (licence.lua): the km of each, such as {licenceHC}, and the weights that split them.
    local licence, tonnes = require('earthFreight/licence'), require('earthFreight/measurements').tonnes
    local function km(id) return (tostring(licence.get(id).km):reverse():gsub('(%d%d%d)', '%1,'):reverse():gsub('^,', '')) end
    rules.licenceC = km('C'); rules.licenceLC = km('LC'); rules.licenceLR = km('LR'); rules.licenceMR = km('MR')
    rules.licenceHR = km('HR'); rules.licenceHC = km('HC'); rules.licenceMC = km('MC'); rules.licenceRT = km('RT')
    rules.licenceLearnerKg = tonnes(licence.LEARNER_KG); rules.licenceCarKg = tonnes(licence.CAR_KG)
    rules.licenceCommercialKg = tonnes(licence.LIGHT_COMMERCIAL_KG); rules.licenceRigidKg = tonnes(licence.LIGHT_RIGID_KG)
    rules.licenceTrailerKg = tonnes(licence.CAR_TRAILER_KG); rules.licenceHeavyTrailerKg = tonnes(licence.HEAVY_TRAILER_KG)
    rules.licenceRoadTrainKg = tonnes(licence.ROAD_TRAIN_KG)
    rules.licenceMaxTerrain = tostring(licence.MAX_TERRAIN)
    local function price(id) return dollars(licence.get(id).price) end
    rules.licencePriceC = price('C'); rules.licencePriceLC = price('LC'); rules.licencePriceLR = price('LR')
    rules.licencePriceMR = price('MR'); rules.licencePriceHR = price('HR'); rules.licencePriceHC = price('HC')
    rules.pilotPrice = dollars(licence.PILOT.price)
    rules.packhorsePrice = dollars(require('earthFreight/carYard').AIRCRAFT[1].price)
    rules.packhorseLoad = tonnes(require('earthFreight/carYard').AIRCRAFT[1].kg)
    rules.packhorseTank = require('earthFreight/measurements').litres(require('earthFreight/carYard').AIRCRAFT[1].tank)
    rules.licencePriceMC = price('MC'); rules.licencePriceRT = price('RT')
    -- Time Trials (trialRuns.lua).
    for k, v in pairs(self:trialRules()) do rules[k] = v end
    return rules
  end

  -- On a server, while it hasn't confirmed the last save: what to tell the player, in place of the save line.
  function c:serverSaveWarning()
    local late = self.mp and self.mp.state == 'server' and self.mp:unconfirmed(self.clock)
    if not late then return nil end
    return 'The server hasn\'t got your saves since ' .. (late.balance and pricing.dollars(late.balance) or 'you joined')
      .. '. They\'re kept on this PC: join the server again from this PC to send them.'
  end

  -- The recent deliveries Save keeps, as a list; nil when there are none.
  function c:savedNeeds()
    local list = {}
    for key, entry in pairs(self.needs or {}) do
      local place, good = key:match('^(.+):([^:]+)$')
      if place then list[#list + 1] = { place = place, good = good, drop = entry.drop, at = entry.at } end
    end
    table.sort(list, function(a, b) return a.at > b.at end)
    for i = #list, persistence.MAX_NEEDS + 1, -1 do list[i] = nil end
    return #list > 0 and list or nil
  end

  -- Writes a save of this profile and makes it the loaded one. Returns it, or nil and why.
  function c:record(candidate)
    if self.policyFault then return nil, 'insurance_unavailable' end
    candidate.schemaVersion, candidate.profileId = persistence.SCHEMA, 'default'
    local saved, why = self.store:save(candidate)
    if not saved then return nil, why end
    self.profile, self.unsavedBase = saved, nil
    self.savedName = saved.playerName
    self.savedDistanceKm = saved.progression.totalDistanceKm
    self.savedBalance = saved.progression.balance
    self.savedAt = self.clock
    return saved
  end

  function c:saveProblem()
    if self.survey.pending then return 'Wait for verified repair settlement.', 'repair_pending' end
    if self.policyFault then return self.policyFault, 'insurance_unavailable' end
    if self.refuelPending and self.refuelPending.stock then return "Wait for your tank to settle." end
    if self.insideDepotRigHold then return 'Wait for the saved rig to finish coupling.', 'depot_rig_restoring' end
    if self.state ~= 'READY' or not self.profile or self.error then return 'Check the career status before saving.', 'career_unavailable' end
    if self.stranded then return 'Pay for the relocation or return to where you left before saving.', 'stranded' end
    if self.booking then return 'Teleport to your relocation booking or cancel it before saving.', 'booking' end
    if self:awayFromJob() then return 'Press Back to your job before saving.', 'thief_chase' end
    if self.hire then
      return self.hire.sightseeing and 'Press Return to your job before saving.'
        or self.hire.trial and 'Press Back to my car on the Time Trials tab before saving.'
        or 'Press Back to my car on the ' .. self:heliTab() .. ' before saving.', 'temporary_vehicle'
    end
    if self.onFoot then return 'Get back in your car before saving.', 'on_foot' end
    if not self.arrived then return 'Reach the resume point and wait for your vehicle before saving.', 'not_arrived' end
    if self.depotVehicleSwitch and not self:carArrived() then return 'Wait for your selected vehicle to finish loading.', 'switching_vehicle' end
    if self.pendingCar then return 'Buy this vehicle or return to your owned vehicle before saving.', 'vehicle_purchase' end
    local trailerProblem, trailerCode = self:trailerSaveProblem()
    if trailerProblem then return trailerProblem, trailerCode or 'trailer_unhitched' end
  end

  function c:saveResult(manual, state, message, detail)
    self.feedback = message
    if manual then self.manualSaveStatus = { state = state, message = message, detail = detail, at = self.clock } end
    return state == 'saved'
  end

  function c:manualSave(source)
    local manual = not source
    if manual then self.manualSaveStatus = { state = 'saving', message = 'Saving career?', at = self.clock } end
    local reason, code = self:saveProblem()
    if reason then
      self.diag:event(manual and 'manual_save_rejected' or 'auto_save_rejected', code, 'W')
      return self:saveResult(manual, 'blocked', reason, code)
    end
    -- Read the vehicle position at click time so the saved location is current.
    local fresh = self.adapter:sample()
    if not fresh.valid or not location.valid(fresh) then
      self.lastSample = fresh
      self:interrupt(fresh.reason or 'position_invalid')
      self.diag:event(manual and 'manual_save_rejected' or 'auto_save_rejected', fresh.reason or 'position_invalid', 'W')
      return self:saveResult(manual, 'blocked', 'Save paused. Waiting for a valid vehicle position.', fresh.reason or 'position_invalid')
    end
    if self:policyActive() then self:policyObserve() end
    local paid, vehicle = self.ownedParts, fresh.vehicle
    if paid and vehicle and vehicle.id and vehicle.id ~= paid.id and (self.selectorVehicle or self.depotVehicleSwitch) then
      return self:saveResult(manual, 'blocked', 'Wait for the Garage to recognise your owned vehicle.', 'vehicle_identity')
    end
    local fuelLitres = self.fuel and self.ownedParts and self.fuel.vehicleId == self.ownedParts.id and self.fuel.litres or nil
    local progression = self.profile.progression
    local trailer,spares,train=self:saveRig()
    local saved, why = self:record({
      base = self.profile.base, resume = self:careerSavePose(fresh),
      progression = { balance = progression.balance, totalDistanceKm = progression.totalDistanceKm,
        jobsDone = progression.jobsDone, rolledAt = progression.rolledAt, contractsDone = copy(progression.contractsDone),
        policy = copy(progression.policy),
        towOwed = progression.towOwed, insuranceOwed = progression.insuranceOwed, damageRules = crashCover.ON and crashCover.DAMAGE_RULES or progression.damageRules, licence = copy(progression.licence),
        worldTour = copy(progression.worldTour),
        licenceRules = progression.licenceRules, pilot = progression.pilot or nil },
      vehicle = { model = fresh.vehicle and fresh.vehicle.model, config = self:savedVehicleConfig(),
        -- The car's name, for the start page before the car is back and for the car once it is.
        name = self:savedVehicleName(),
        damage = self:savedVehicleDamage(), fuelLitres = fuelLitres,
        value = (self:savedVehicleUsed() or (self.ownedParts and self.ownedParts.paid)) and self.ownedParts.value or nil, km = self:savedVehicleUsed() and self.ownedParts.km or nil,
        -- What the car is worth now with its parts (the Your truck card's value), for a server's
        -- leaderboard and the card before the car is back. Worked out again once it is.
        worth = self:carWorth(), assetId = self.depotActiveCarId, parking = copy(self.depotActiveCarBay) },
      load = copy(self.load), offer = copy(self.offer), playerName = self.playerName, needs = self:savedNeeds(),
      commissionId = self.profile.commissionId, rewardId = self.profile.rewardId, extraCarSlot = self.extraCarSlot or nil,
      robbersOff = self.robbersOffSaved or nil,
      thiefClock = self:savedThiefClock(), raiderCaught = copy(self.raiderCaught), desertDone = copy(self.desertDone),
      specialRuns = self.specialRuns and #self.specialRuns > 0 and copy(self.specialRuns) or nil,
      trailer = trailer, spareTrailers = spares, train = train,
      extraTrailerSlot = self.extraTrailerSlot or nil,
      property = copy(self.property), infrastructure = copy(self.infrastructure), corp = not self.property and copy(self.corp) or nil,
      storedCars = self.storedCars and #self.storedCars > 0 and copy(self.storedCars) or nil,
      beacon = self.beacon and { pickup = location.copy(self.beacon.pickup), drop = location.copy(self.beacon.drop),
        line = self.beacon.line, left = math.ceil(self.beacon.left) } or nil,
      -- The race car (with what it is worth, for a server's leaderboard) and the weekly times (trialRuns.lua).
      raceCar = self.profile.raceCar and { model = self.profile.raceCar.model, tyres = self.profile.raceCar.tyres,
        vars = copy(self.profile.raceCar.vars),
        paints = copy(self.profile.raceCar.paints) } or nil,
      trials = copy(self.profile.trials),
    })
    if not saved then
      -- Nothing is lost: the last save is untouched and the session carries on, so Save can be tried again.
      self.diag:clear('save_failed'); self.diag:event(manual and 'manual_save_failed' or 'auto_save_failed', why, 'E')
      return self:saveResult(manual, 'failed', 'Could not save just now. Press Save to try again.', why)
    end
    self.survey.dirty=nil
    self.lastSample = fresh
    self.mode = 'resume'
    if manual then self.autoSave = nil end
    self.diag:clear('save_succeeded')
    self.diag:event(manual and 'manual_save_succeeded' or 'save_succeeded', 'generation ' .. saved.generation)
    return self:saveResult(manual, 'saved', self:named('Saved') .. '.', saved.generation)
  end

  -- The server restarts for an update in about a minute: save now, as Save would, so nothing is lost. A save that
  -- can't happen right now says why, so the player can sort it and press Save themselves.
  function c:saveForRestart()
    self.diag:event('server_restart', 'saving', 'I')
    if self:manualSave('automatic') then
      self.feedback = 'Saved for the server update. The server restarts in about a minute.'
    else
      self.feedback = 'The server restarts for an update in about a minute. ' .. tostring(self.feedback or '')
    end
  end

  -- Asks for a save once things have settled: see watchAutoSave. A later ask replaces it.
  function c:autoSaveSoon(what)
    if self.profile then self.autoSave = { what = what, since = nil } end
  end

  -- Whether anything Save keeps has changed since the last save: distance driven, money or the name. A player
  -- parked and away from the keyboard is not saved over and over.
  function c:unsavedProgress()
    local p = self.profile and self.profile.progression
    if not p then return false end
    return self.survey.dirty==true or p.totalDistanceKm ~= self.savedDistanceKm or p.balance ~= self.savedBalance or self.playerName ~= self.savedName
  end

  -- Every TIMED_SAVE_SECONDS since the last save, asks for one, which watchAutoSave makes at the next stop. A save
  -- already asked for (after a delivery, say) is left as it is: it saves the same progress.
  function c:watchTimedSave()
    if self.autoSave or not self.profile or self.error then return end
    if self.clock - (self.savedAt or self.clock) < TIMED_SAVE_SECONDS then return end
    if not self:unsavedProgress() then return end
    self.autoSave = { timed = true, since = nil }
  end

  -- Whether an automatic save can happen now: in its own car, stopped, with no bill, booking, respawn or claim waiting.
  function c:autoSaveSettled()
    local sample = self.lastSample
    return (self.state == 'READY' and self.profile and not self.error and self.arrived
      and not self.stranded and not self.booking and not self.hire and not self.onFoot
      and not self.pendingParts and not self.pendingCar and not self.pendingTrailerParts and not self.pendingTrailer and not self.trailerPick and not self.insurancePending
      and not self.refuelPending and not self.respawned and not self.partsCheckDue
      and not self:trailerSaveProblem() and not self:awayFromJob()
      -- Not while BeamNG.Earth is still taking the car to a dangerous contract's start and loading its terrain.
      and not (self.contractTeleportAt and self.clock - self.contractTeleportAt < TELEPORT_WAIT_SECONDS)
      and sample and sample.valid and self.odometer:stopped()) and true or false
  end

  -- After a delivery or a new job: saves at once when it can (a job is only taken or delivered with the car stopped),
  -- so a player who quits, crashes or is sent off by a server update straight after keeps the pay or the job. When it
  -- can't, it waits for the next stop, as autoSaveSoon does.
  function c:saveNowOrSoon(what)
    if not self.profile then return false end
    if self:autoSaveSettled() then
      self.autoSave = nil
      if self:manualSave('automatic') then
        self.feedback = 'Saved automatically after ' .. what .. '.'
        self.diag:event('auto_save', what .. ' (at once)')
        return true
      end
    end
    self:autoSaveSoon(what)
    return false
  end

  -- Called every tick: saves the game the player asked for with autoSaveSoon once the car has been
  -- stopped for AUTOSAVE_SECONDS in its own car, with no bill, booking, respawn or claim waiting.
  -- Until then it keeps waiting, so a player who drives straight off is saved at their next stop.
  function c:watchAutoSave()
    local due = self.autoSave
    if not due then return end
    if not self:autoSaveSettled() then due.since = nil; return end
    due.since = due.since or self.clock
    if self.clock - due.since < AUTOSAVE_SECONDS then return end
    self.autoSave = nil
    -- A save that fails says so, as Save does; the last save is untouched.
    if self:manualSave('automatic') then
      self.feedback = due.timed and 'Saved automatically.' or ('Saved automatically after ' .. due.what .. '.')
      self.diag:event('auto_save', due.timed and 'timed' or due.what)
    elseif due.timed then
      -- A timed save that could not happen tries again in another five minutes, not every tick.
      self.savedAt = self.clock
    end
  end

  function c:newGameAllowed()
    return self.configuration ~= nil and not self.store.blocked
  end

  function c:newGame()
    if not self:newGameAllowed() then
      self.feedback = 'New game is unavailable right now. Check the status above.'
      return false
    end
    -- A new game starts where the last one did; Start here moves it anywhere else.
    local start = location.copy(self.profile and self.profile.base or self.creationBase)
    if not start then
      self.feedback = 'You have not started yet. Teleport anywhere in the BeamNG.Earth map and press Start here.'
      return false
    end
    local town = self:startTown() or 'your start'
    if not self.newGameArmed then
      self.newGameArmed, self.restoreArmed, self.restoreFeedback = true, nil, nil
      self.feedback = 'Press Yes, start over to start over in ' .. town .. ' in the starter car with '
        .. dollars(STARTING_MONEY) .. '. Your car, job and every dollar you have now are lost.'
      return false
    end
    -- The career now is kept as a backup first, so a new game can be undone on the start page.
    if self.store.current and self.store.keepBackup then self.store:keepBackup(self.store.current, 'new_game') end
    local saved, why = self:record({ base = start, resume = start,
      progression = { balance = STARTING_MONEY, totalDistanceKm = 0, licence = { class = 'L', km = 0 } }, vehicle = {}, atStart = true,
      playerName = self.playerName })
    if not saved then
      self.newGameArmed = false
      self.feedback = 'Could not start a new game just now. Your save is unchanged. Press New game to try again.'
      self.diag:event('new_game_failed', tostring(why), 'E')
      return false
    end
    self.diag:event('new_game', town)
    -- The new game starts in a stock starter, so an old photo of an upgraded one would be wrong.
    if self.garage and self.garage.removePhoto then
      self.garage:removePhoto(workshop.STARTER_MODEL)
      -- And the old game's car, so its photo can't turn up on a car of that model bought later.
      local old = self.ownedParts and self.ownedParts.model
      if old and old ~= workshop.STARTER_MODEL then self.garage:removePhoto(old) end
    end
    self.photoAt, self.photoStamp, self.photoModel = nil, nil, nil
    -- The old game's bills and damage readings go with it: nothing it owed carries over.
    self.pendingParts, self.pendingCar, self.secondHand, self.lastDamage = nil, nil, nil, nil
    if self.partsBill and self.trigger then pcall(self.trigger, 'EarthFreightPartsBill', { open = false }) end
    self.partsBill = nil
    self:reload()
    self.feedback = string.format('New game started. Teleport to %s at %.8f, %.8f (Copy is just below) to get your starter car,'
      .. ' or teleport anywhere in the BeamNG.Earth map and press Start here.', town, start.latitude, start.longitude)
    return true
  end

  -- Restore on the start page: backups are offered for a career kept on this PC, not one a trucking server keeps.
  function c:restoreAllowed()
    if not self.store.restore or not self.store.backups or #self.store.backups == 0 then return false end
    if self.mp and self.mp.state == 'server' then return false end
    return self.configuration ~= nil and not self.store.blocked
  end

  -- The first press on a backup asks; the second restores it, as New game does. The career now is backed up first
  -- (persistence.lua), so a restore can be undone.
  function c:restoreBackup(id)
    local chosen
    for _, b in ipairs(self:restoreAllowed() and self.store.backups or {}) do if b.id == id then chosen = b end end
    if not chosen then
      self.restoreArmed = nil
      self.restoreFeedback = 'That backup can\'t be restored right now.'
      return false
    end
    if self.restoreArmed ~= id then
      self.newGameArmed, self.restoreArmed = false, id
      self.restoreFeedback = 'Press Yes, restore to go back to this backup with ' .. dollars(chosen.balance)
        .. '. Your career now is kept as a backup, so you can come back to it.'
      return false
    end
    self.restoreArmed = nil
    local saved, why = self.store:restore(id)
    if not saved then
      self.restoreFeedback = 'Could not restore that backup. Your save is unchanged.'
      self.diag:event('restore_failed', tostring(why), 'E')
      return false
    end
    self.diag:event('restore', 'generation ' .. saved.generation)
    -- As for New game: the bills and readings of the career left behind don't carry over.
    self.pendingParts, self.pendingCar, self.secondHand, self.lastDamage = nil, nil, nil, nil
    if self.partsBill and self.trigger then pcall(self.trigger, 'EarthFreightPartsBill', { open = false }) end
    self.partsBill = nil
    if self.garage and self.garage.removePhoto and self.ownedParts and self.ownedParts.model then
      self.garage:removePhoto(self.ownedParts.model)
    end
    self.photoAt, self.photoStamp, self.photoModel = nil, nil, nil
    self:reload()
    self.feedback = 'Backup restored with ' .. dollars(saved.progression.balance)
      .. '. Press Teleport to last save to carry on from there.'
    self.restoreFeedback = self.feedback
    return true
  end

  function c:cancelRestore()
    if not self.restoreArmed then return false end
    self.restoreArmed, self.restoreFeedback = nil, nil
    return true
  end

  -- Keep my game: drops the request to start over, so the next press asks again.
  function c:cancelNewGame()
    if not self.newGameArmed then return false end
    self.newGameArmed, self.feedback = false, nil
    return true
  end

  function c:mount(on)
    if on then self.hudSeen = true end
    if self.ui:mount(on, self.clock) then
      self.diag:clear('ui_initialised'); self.diag:event('ui_initialised', 'Earth Freight HUD')
      -- The HUD is built again when the game's menus close, the parts menu among them.
      self:partsMenuClosed(false)
    end
  end

  -- The HUD pop-up shows once, ever (hintHud).
  if deps.io then
    local ok, saved = pcall(function() return deps.io.exists(M.HUD_HINT_FILE) and deps.io.read(M.HUD_HINT_FILE) end)
    c.hudHintDone = ok and type(saved) == 'table' and saved.shown == true or nil
  end
  c:reload()
  -- Street View carries on from last time, so a tab left open picks the truck up again.
  if c.streetView and deps.io then
    local ok, saved = pcall(function() return deps.io.exists(STREET_VIEW_FILE) and deps.io.read(STREET_VIEW_FILE) end)
    if ok and type(saved) == 'table' then
      c.streetView.cabFollow = saved.follow ~= false
      if location.finite(saved.volume) then c.streetView.cabVolume = math.max(0, math.min(100, math.floor(saved.volume))) end
      if saved.on == true and c.streetView:start() then c.streetView.cabEnabled = saved.cab == true end
    end
  end
  -- Licence classes (licence.lua): attached last, as it wraps the buy and take functions above.
  require('earthFreight/licence').attach(c)
  return c
end

local active
local function gameIO()
  return {
    read = function(path) return jsonReadFile(path) end,
    exists = function(path) return FS:fileExists(path) end,
    mkdir = function(path)
      if not FS:directoryExists(path) then FS:directoryCreate(path, true) end
      return FS:directoryExists(path)
    end,
    -- Compact JSON: the pretty writer may round coordinates.
    write = function(path, data) return jsonWriteFile(path, data, false) end,
    remove = function(path) if FS:fileExists(path) then FS:removeFile(path) end end,
  }
end
-- BeamMP's sending and events, set up below once safely is (multiplayer.lua).
local gameMultiplayer
-- Whether the game is paused.
local function gamePaused()
  for _, name in ipairs({ 'bullettime', 'simTimeAuthority' }) do
    local timing = rawget(_G, name)
    if type(timing) == 'table' and type(timing.getPause) == 'function' then return timing.getPause() == true end
  end
  return false
end
-- The game's camera. The parts menu, a respawn and Earth's teleports can leave the free camera on, or
-- the car on its default camera, so the player is put back on the one they had (camera.lua).
local function gameCamera()
  local function commands()
    local cmd = rawget(_G, 'commands')
    if type(cmd) ~= 'table' or type(cmd.isFreeCamera) ~= 'function' or type(cmd.setGameCamera) ~= 'function' then return nil end
    return cmd
  end
  local function cameras()
    local cam = rawget(_G, 'core_camera')
    return type(cam) == 'table' and cam or nil
  end
  local function name()
    local cam = cameras()
    if not cam or type(cam.getActiveCamName) ~= 'function' then return nil end
    local ok, value = pcall(cam.getActiveCamName, 0)
    return ok and type(value) == 'string' and value or nil
  end
  return {
    isFree = function()
      local cmd = commands()
      return cmd ~= nil and cmd.isFreeCamera() == true
    end,
    -- The car's camera the player is on: driver, chase, orbit...
    name = name,
    -- Off the free camera, then onto the named camera of the car when it has one.
    backToCar = function(wanted)
      local changed = false
      local cmd = commands()
      if cmd and cmd.isFreeCamera() then cmd.setGameCamera(); changed = true end
      local cam = cameras()
      if type(wanted) == 'string' and cam and type(cam.setByName) == 'function' and name() ~= wanted then
        local ok = pcall(cam.setByName, 0, wanted)
        changed = changed or ok
      end
      return changed
    end,
  }
end
-- Opens a page of this computer's own web server in the player's default browser (browser.lua),
-- and notes in the log which way worked. False when none did.
-- The game's multiplayer name tags (the mpNametagsEnabled setting): always off with this mod, so no car on a server
-- shows who drives it, not even a robber driven by a person. Returns true when they were on and were turned off.
-- The HUD layout the game has up now (core_gamestate's appLayout), or nil.
local function gameLayout()
  local gs = rawget(_G, 'core_gamestate')
  local state = type(gs) == 'table' and gs.state
  return type(state) == 'table' and type(state.appLayout) == 'string' and state.appLayout or nil
end
-- The game's HUD layouts (BeamNG's ui_appLayouts, 0.39): the one that's up, whether the HUD is on it, and adding the
-- HUD to it, which writes the player's own copy of that layout, as the HUD Apps menu does, and has the game show it.
local function gameLayouts()
  local function api()
    local l = rawget(_G, 'ui_appLayouts')
    if type(l) ~= 'table' and type(rawget(_G, 'extensions')) == 'table' then l = extensions.ui_appLayouts end
    if type(l) ~= 'table' then return nil end
    for _, name in ipairs({ 'getCurrentLayout', 'addApp', 'setCurrentLayout' }) do
      if type(l[name]) ~= 'function' then return nil end
    end
    return l
  end
  return {
    current = function()
      local l = api()
      local layout = l and l.getCurrentLayout()
      if type(layout) ~= 'table' or type(layout.filename) ~= 'string' then return nil end
      local has = false
      for _, app in ipairs(type(layout.apps) == 'table' and layout.apps or {}) do
        if type(app) == 'table' and app.appName == M.HUD_APP then has = true end
      end
      return { filename = layout.filename, title = layout.title, type = layout.type, has = has }
    end,
    add = function(filename, appName, placement)
      local l = api()
      if not l or not l.addApp(filename, appName, placement) then return false end
      -- The layout read again from its file, with the HUD on it, and the game's UI told to show it.
      l.setCurrentLayout(filename)
      return true
    end,
  }
end
local function gameNametagsOff()
  if not settings or type(settings.getValue) ~= 'function' or type(settings.setValue) ~= 'function' then return false end
  if settings.getValue('mpNametagsEnabled') == false then return false end
  settings.setValue('mpNametagsEnabled', false)
  return true
end

local function gameOpenUrl(url)
  local opened, how = browser.open(url)
  local logger = rawget(_G, 'log')
  if type(logger) == 'function' then logger(opened and 'I' or 'W', 'earthFreight', 'browser: ' .. tostring(how)) end
  return opened
end

local function ensure()
  if not active then
    local adapter = earthAdapter.new()
    active = M.new({ io = gameIO(), adapter = adapter, garage = garage.new(), trialWorld = trialWorld.new(adapter),
      cargo = cargo.new(), fuel = fuel.new(), aircraft = aircraft.new(), thiefCar = thiefCar.new(), raiderCar = raiderCar.new(), pickupWorld = pickupWorld.new(),
      freightScene = freightEntrance, freightCatalog = freightCatalog.new(),
      log = rawget(_G, 'log'), camera = gameCamera(),
      streetView = streetView.new(), openUrl = gameOpenUrl, multiplayer = gameMultiplayer(), nametagsOff = gameNametagsOff, layout = gameLayout,
      layouts = gameLayouts(),
      paused = gamePaused, trigger = function(event, payload) if guihooks then guihooks.trigger(event, payload) end end })
  end
  return active
end
-- The error with the calls that led to it, so the log names the line that failed and how it got there.
local function traced(e)
  return type(debug) == 'table' and type(debug.traceback) == 'function' and debug.traceback(tostring(e), 2) or tostring(e)
end
local function safely(f)
  local ok, result = xpcall(f, traced)
  if not ok then
    if active then
      if active.depot then pcall(function() active.depot:cancel() end) end
      active.error, active.feedback = 'internal_error', 'Anything since your last save is lost when you reload.'
      active:transition('ERROR', 'internal_error')
      active.diag:event('internal_error', tostring(result), 'E')
    elseif log then log('E', 'earthFreight', tostring(result)) end
    return false
  end
  return result
end
gameMultiplayer = function()
  local g = multiplayer.game()
  return {
    inSession = g.inSession, send = g.send, serverCarId = g.serverCarId, gameCarId = g.gameCarId, applyPlates = g.applyPlates,
    listen = function(handler) return g.listen(function(event, data) safely(function() handler(event, data) end) end) end,
    encode = function(t) return jsonEncode(t) end, decode = function(text) return jsonDecode(text) end,
  }
end
-- Ids the HUD may send: place and good ids are short lowercase words and digits.
local function id(value, maxLength)
  return type(value) == 'string' and value:match('^[a-z0-9_]+$') and #value <= (maxLength or 64) and value or nil
end

function M.onExtensionLoaded()
  -- The copy this code came from, so another copy mounted later (a BeamMP server's) takes over (modswap.lua).
  pcall(modswap.remember)
  pcall(modswap.rememberOwnMod)
  return safely(function() local c = ensure(); c.diag:event('extension_loaded', 'Earth Freight') end)
end
-- A mod turned on or off: BeamMP swapping the player's own copy for a server's, or back. The player's own copy turned
-- off in a session is turned back on when it ends, and the copy mounted now runs its own code (modswap.lua).
function M.onModActivated() pcall(modswap.check, 'a mod turned on', true) end
-- A mod turned off: checked again next frame too, when the game has surely taken its files away. The player turning
-- the trucking mod off outside a server leaves no copy mounted, and its code stops then (modswap.lua's offCheck).
local offCheckDue = false
function M.onModDeactivated(mod)
  pcall(modswap.onModDeactivated, mod)
  pcall(modswap.check, 'a mod turned off', true)
  offCheckDue = true
  local ok, stopped = pcall(modswap.offCheck, 'the trucking mod turned off')
  if ok and stopped then offCheckDue = false end
end
function M.onPreRender(dtReal)
  if offCheckDue then
    offCheckDue = false
    local ok, stopped = pcall(modswap.offCheck, 'the trucking mod turned off')
    if ok and stopped then return end
  end
  return safely(function() ensure():tick(dtReal) end)
end
-- Only for commands whose boolean result is final. Delayed transactions
-- (freight routing, refuelling and shipping) signal from their completion paths.
local function cabAction(cue, action)
  local result = safely(action)
  if active and result == true then active:cabCue(cue)
  elseif active and result == false and (cue == 'route' or cue == 'licence' or cue == 'workshop') then
    active:cabCue('declined')
  end
  return result
end

function M.save() return safely(function()
  local c = ensure()
  if c.trigger then pcall(c.trigger, 'EarthFreightManualSave', { state = 'saving', message = 'Saving career?' }) end
  local saved = c:manualSave()
  if c.trigger then pcall(c.trigger, 'EarthFreightManualSave', c.manualSaveStatus) end
  return saved
end) end
function M.requestRepairQuote() return safely(function() return ensure():requestRepairQuote() end) end
function M.repairVehicle() return cabAction('workshop', function() return ensure():repairVehicle() end) end
function M.buyParts() return safely(function() return ensure():buyParts() end) end
function M.tourTravel(op)
  return safely(function() return ensure():tourTravel(op) end)
end
function M.tourGps() return cabAction('route', function() return ensure():tourGps() end) end
-- Loot drops (lootDrops.lua): the card's GPS, Fit and ✕, and the note left once a drop ends.
function M.lootGps() return cabAction('route', function() return ensure():lootGps() end) end
function M.lootFit(n) return safely(function() return ensure():lootFit(tonumber(n)) end) end
function M.toggleLoot() return safely(function() return ensure():toggleLoot() end) end
function M.closeLoot() return safely(function() return ensure():closeLoot() end) end
function M.dismissLootNote() return safely(function() return ensure():dismissLootNote() end) end
function M.buyLicence() return cabAction('licence', function() return ensure():buyLicence() end) end
function M.closeLicenceCongrats() return safely(function() return ensure():closeLicenceCongrats() end) end
-- The HUD's Buy parts button is about to open the parts menu.
function M.partsMenuOpening() return safely(function() return ensure():partsMenuOpening(false) end) end
function M.openRepairCheckedParts()
  return safely(function()
    local c=ensure()
    if c.partsNeedRepair and c:partsNeedRepair(M.openRepairCheckedParts) then return false end
    c:partsMenuOpening(false)
    if core_vehicles and core_vehicles.openPartsSelectorUI then core_vehicles.openPartsSelectorUI()
    elseif guihooks then guihooks.trigger('ChangeState',{state='menu.vehicleconfig.parts'}) end
    return true
  end)
end
-- The HUD's Fit cargo boxes: the player goes into the hitched trailer and the game's parts menu opens for it.
function M.trailerPartsMenu()
  return safely(function()
    local c = ensure()
    if c.partsNeedRepair and c:partsNeedRepair(M.trailerPartsMenu) then return false end
    if not c:enterTrailerForParts() then return false end
    c:partsMenuOpening(false)
    local vehicles, hooks = rawget(_G, 'core_vehicles'), rawget(_G, 'guihooks')
    if vehicles and vehicles.openPartsSelectorUI then vehicles.openPartsSelectorUI()
    elseif hooks then hooks.trigger('ChangeState', { state = 'menu.vehicleconfig.parts' }) end
    return true
  end)
end
-- Pit prep's Tune the car is about to open the game's tuning screen: the panel over it (Back to grid) shows, and
-- leaving the tuning screen goes straight back to driving.
local tuningRaceCar = false
function M.tuneRaceCarOpening()
  tuningRaceCar = true
  return M.partsMenuOpening()
end
-- The vehicle menu's Spawn new runs Replace while the player is in their own truck (menuPick.lua).
local pickGate = menuPick.new({
  inOwnTruck = function()
    local owned = active and active.profile and not active.error and active.ownedParts
    local player = owned and getPlayerVehicle and getPlayerVehicle(0)
    return player and player.getID and player:getID() == owned.id or false
  end,
  notACar = function(model)
    local g = active and active.garage
    return trailers.pickKind(g and g.vehicleType and g:vehicleType(model), model) ~= nil
  end,
})
-- The HUD's Buy new truck or trailer button is about to open the vehicle menu: the camera is noted, as for Buy parts,
-- and the car picked there gets it.
function M.carMenuOpening()
  pcall(pickGate.open, pickGate)
  return safely(function() return ensure():partsMenuOpening(false, 'cars') end)
end
function M.onActionEvent(action, value)
  if not active or not active.cameraChecks or value == 0 or value == false then return end
  if camera.cameraAction(action, extensions and extensions.core_input_deprecatedActions) then active:cameraInput() end
end

-- The game's UI moved from one screen to another: entering the parts menu (Buy parts or Ctrl+W) or the vehicle menu
-- (Buy new truck or trailer or Ctrl+E) is it opening, and back to driving is it closing (camera.lua's menuRoute; the
-- game's newer pause menu names them pause.vehicle.configurationcombined and pause.vehicle.vehicleSelector). The
-- vehicle menu opening and closing turns the catch on and off.
function M.onUiChangedState(to, from)
  pcall(pickGate.uiState, pickGate, to)
  local kindTo, kindFrom = camera.menuRoute(to), camera.menuRoute(from)
  if active and active.guardParts and kindFrom=='parts' and kindTo~='parts' then active:guardParts(false) end
  if kindTo=='parts' and active and active.partsNeedRepair then
    if active:partsNeedRepair(M.openRepairCheckedParts) then
      if guihooks then guihooks.trigger('ChangeState',{state='play'}) end
      return
    end
    active:guardParts(true)
  end
  if kindTo then
    if kindTo ~= kindFrom then return safely(function() if active then active:partsMenuOpening(true, kindTo) end end) end
    return
  end
  -- Back to driving from any of the game's menus: an open one has closed (nothing to do when none was). Out of the
  -- old parts menu to anywhere is it closing too; out of the new one back into the pause menu is not yet.
  local inFrom = kindFrom == 'parts'
  local toPause = type(to) == 'string' and to:lower():find('pause', 1, true) == 1
  if active and (camera.playRoute(to) or (inFrom and not toPause)) then
    safely(function() active:partsMenuClosed(true) end)
  end
  if inFrom then
    -- Out of the race car's tuning: the panel over it goes, and Escape lands back in the car with pit prep open,
    -- not on the game's pause menu.
    if tuningRaceCar then
      tuningRaceCar = false
      if guihooks then
        pcall(guihooks.trigger, 'EarthFreightTunePanel', { open = false })
        if type(to) == 'string' and to ~= 'play' and to:sub(1, 4) == 'menu' then
          pcall(guihooks.trigger, 'ChangeState', { state = 'play' })
        end
      end
    end
    return safely(function() if active then active:trailerPartsMenuClosed() end end)
  end
end
function M.revertParts() return safely(function() return ensure():revertParts(false) end) end
function M.buyTrailerParts() return safely(function() return ensure():buyTrailerParts() end) end
function M.revertTrailerParts() return safely(function() return ensure():revertTrailerParts(false) end) end
function M.buyPickedTrailer() return cabAction('receipt', function() return ensure():buyPickedTrailer() end) end
function M.buyTrailerSlot() return cabAction('receipt', function() return ensure():buyTrailerSlot() end) end
-- index is the parked trailer's place on Your trailers, from 1.
function M.addToRig(index, delivery)
  if type(index) ~= 'number' or index ~= math.floor(index) or index < 1 or index > 99 then return false end
  return safely(function() return ensure():addToRig(index, delivery == true) end)
end
-- index is the trailer's place in the road train behind the lead, from 1.
function M.parkFromRig(index)
  if type(index) ~= 'number' or index ~= math.floor(index) or index < 1 or index > 9 then return false end
  return safely(function() return ensure():parkFromRig(index) end)
end
function M.undoPickedTrailer() return safely(function() return ensure():undoPickedTrailer(false) end) end
function M.buyCar(keep) return cabAction('receipt', function() return ensure():buyCar(keep == true) end) end
function M.revertCar() return safely(function() return ensure():revertCar(false) end) end
function M.openUsedCars(open) return safely(function() return ensure():openUsedCars(open == true) end) end
-- slot is the car's place in the Buy second hand list, from 1.
function M.buyUsedCar(slot)
  if type(slot) ~= 'number' or slot ~= math.floor(slot) or slot < 1 or slot > 9 then return false end
  return safely(function() return ensure():buyUsedCar(slot) end)
end
function M.openTrailerYard() return safely(function() return ensure():openTrailerYard() end) end
function M.openAircraftYard() return safely(function() return ensure():openAircraftYard() end) end
function M.buyPilotLicence() return cabAction('licence', function() return ensure():buyPilotLicence() end) end
-- index is the aircraft's place in the Aircraft yard's list, from 1.
function M.buyAircraft(index)
  if type(index) ~= 'number' or index ~= math.floor(index) or index < 1 or index > 99 then return false end
  return safely(function() return ensure():buyAircraft(index) end)
end
function M.reviewYardTrailer(index)
  if type(index) ~= 'number' or index < 1 or index ~= math.floor(index) then return false end
  return safely(function() return ensure():reviewYardTrailer(index) end)
end
function M.openCarYard(open) return safely(function() return ensure():openCarYard(open == true) end) end
-- index is the car's place in the Car yard's list, from 1.
function M.buyYardCar(index)
  if type(index) ~= 'number' or index ~= math.floor(index) or index < 1 or index > 999 then return false end
  return safely(function() return ensure():buyYardCar(index) end)
end
-- place is where the trailer goes: 'base' or 'depot'.
function M.storeTrailer(place)
  if place ~= 'base' and place ~= 'depot' then return false end
  return cabAction('latch', function() return ensure():storeTrailer(place) end)
end
function M.guideDepotSwitch() return safely(function() return ensure():guideDepotSwitch() end) end
function M.parkDepotTrailer() return cabAction('latch', function() return ensure():storeTrailer('physical') end) end
function M.parkDepotVehicle(index)
  if type(index) ~= "number" or index < 1 or index > 4 or index ~= math.floor(index) then return false end
  return cabAction('latch', function() return ensure():swapCars(index, true) end)
end
function M.cancelStoreTrailer() return safely(function() return ensure():cancelStoreTrailer() end) end
function M.bringOutTrailer(delivery) return cabAction('latch', function() return ensure():bringOutTrailer(delivery == true) end) end
-- index is the parked trailer's place on Your trailers, from 1.
local function spareIndex(index)
  return type(index) == 'number' and index == math.floor(index) and index >= 1 and index <= 9
end
function M.switchTrailer(index)
  if not spareIndex(index) then return false end
  return cabAction('latch', function() return ensure():switchTrailer(index) end)
end
function M.swapTrailers(index)
  if not spareIndex(index) then return false end
  return cabAction('latch', function() return ensure():swapTrailers(index) end)
end
function M.hitchSpareTrailer(index, delivery)
  if not spareIndex(index) then return false end
  return cabAction('latch', function() return ensure():hitchSpareTrailer(index, delivery == true) end)
end
function M.sellSpareTrailer(index)
  if not spareIndex(index) then return false end
  return safely(function() return ensure():sellSpareTrailer(index) end)
end
function M.sellTrailer() return safely(function() return ensure():sellTrailer() end) end
function M.claimHome() return cabAction('receipt', function() return ensure():claimHome() end) end
function M.facilityFuel(action,revision)
  if action=='fill' or action=='unload' then return false end
  return safely(function() return require('earthFreight/corporationFuel').action(ensure(),action,revision) end)
end
function M.depotCommand(action)
  if type(action) ~= 'string' or #action > 24 then return false end
  return safely(function() return ensure():depotCommand(action) end)
end
-- Your cars (fleet.lua): index is the parked car's place in the list, from 1.
local function parkedIndex(index)
  return type(index) == 'number' and index == math.floor(index) and index >= 1 and index <= fleet.SLOTS
end
function M.swapCars(index)
  if not parkedIndex(index) then return false end
  return cabAction('latch', function() return ensure():swapCars(index) end)
end
function M.buyCarSlot() return cabAction('receipt', function() return ensure():buyCarSlot() end) end
function M.sellParkedCar(index)
  if not parkedIndex(index) then return false end
  return safely(function() return ensure():sellParkedCar(index) end)
end
-- Corps (home.lua): base is a base's number, who a member's or request's.
function M.askToJoin(base) return safely(function() return ensure():askToJoin(tonumber(base)) end) end
function M.cancelJoin() return safely(function() return ensure():cancelJoin() end) end
function M.leaveCorp() return safely(function() return ensure():leaveCorp() end) end
function M.cancelLeaveCorp() return safely(function() return ensure():cancelLeaveCorp() end) end
function M.corpAccept(who) return safely(function() return ensure():corpAccept(tonumber(who)) end) end
function M.corpRefuse(who) return safely(function() return ensure():corpRefuse(tonumber(who)) end) end
function M.corpRemove(who) return safely(function() return ensure():corpRemove(tonumber(who)) end) end
function M.openBase() return safely(function() return ensure():openBase() end) end
function M.dismissAway() return safely(function() return ensure():dismissAway() end) end
function M.repairTrailer() return cabAction('workshop', function() return ensure():repairTrailer() end) end
-- The game calls these when two vehicles couple or uncouple, such as a car and its trailer.
function M.onVehicleDestroyed(id) if active then active:forgetDepotCouplers(id) end end
function M.onCouplerAttached(a, b) return safely(function() if active then active:couplerChanged(a, b, true) end end) end
function M.onCouplerDetached(a, b, nodeA, nodeB, breakForce)
  return safely(function()
    if active then
      if active:policyActive() then active:policyDetached(a, b, breakForce) end
      active:couplerChanged(a, b, false)
    end
  end)
end
function M.newGame() return safely(function() return ensure():newGame() end) end
function M.cancelNewGame() return safely(function() return ensure():cancelNewGame() end) end
function M.restoreBackup(id) return safely(function() return ensure():restoreBackup(id) end) end
function M.cancelRestore() return safely(function() return ensure():cancelRestore() end) end
function M.startHere() return safely(function() return ensure():startHere() end) end
function M.teleportToResume() return safely(function() return ensure():teleportToResume() end) end
function M.rescueAtBase() return safely(function() return ensure():rescueAtBase() end) end
function M.teleportToContract() return safely(function() return ensure():teleportToContract() end) end
function M.teleportToBooking() return safely(function() return ensure():teleportToBooking() end) end
-- count is how many slots to buy; anything but a whole number from 1 to 999 buys as many as fit and are affordable.
-- share is the slider's percentage of a full load: 10 to 100 in steps of 10; anything else takes it all.
function M.cancelHomeRig() return safely(function() return ensure():cancelHomeRig() end) end
function M.retryHomeRig() return safely(function() return ensure():retryHomeRig() end) end
function M.takeJob(job, share)
  local s = type(share) == 'number' and share >= jobs.SHARE_STEP and share <= 100 and share % jobs.SHARE_STEP == 0 and share or 100
  return safely(function() return ensure():takeJob(id(job, 112), s) end)
end
function M.freightBoardOpened(key)
  local boardId = id(key, 32)
  if not boardId then return end
  return safely(function()
    local c = ensure()
    if c.freight then c.diag:event('freight_board_open', (c.onFoot and 'foot ' or 'cab ') .. boardId) end
  end)
end
function M.setFreightPanel(panel) return safely(function() ensure():setFreightPanel(panel) end) end
function M.setJobDistance(distance, explicit)
  return safely(function() return ensure():setJobDistance(distance, explicit == true) end)
end
function M.rollJobs() return safely(function() return ensure():rollJobs() end) end
-- The HUD's km | mi switch: whether the game's messages give distances in kilometres or miles (distanceUnits.lua).
function M.takeFuelRun(job, share)
  local s = type(share) == 'number' and share >= jobs.SHARE_STEP and share <= 100 and share % jobs.SHARE_STEP == 0 and share or 100
  return cabAction('manifest', function() return ensure():takeFuelRun(id(job), s) end)
end
-- Power runs (powerruns.lua).
function M.takePowerRun(job, share)
  local s = type(share) == 'number' and share >= jobs.SHARE_STEP and share <= 100 and share % jobs.SHARE_STEP == 0 and share or 100
  return cabAction('manifest', function() return ensure():takePowerRun(id(job), s) end)
end
-- source is a power run source's id (powerruns.SOURCES); the coal mine when not given.
local function sourceId(value) return type(value) == 'string' and value:match('^[a-z]+$') and #value <= 20 and value or nil end
function M.teleportToMine(source) return safely(function() return ensure():teleportToMine(sourceId(source)) end) end
function M.gpsToMine(source) return cabAction('route', function() return ensure():gpsToMine(sourceId(source)) end) end
function M.gpsToPowerRun(job) return cabAction('route', function() return ensure():gpsToPowerRun(id(job)) end) end
function M.gpsToDepot() return cabAction('route', function() return ensure():gpsToDepot() end) end
function M.gpsToRun(job) return cabAction('route', function() return ensure():gpsToRun(id(job)) end) end
function M.teleportToDepot() return safely(function() return ensure():teleportToDepot() end) end
-- VIP Race Transit (vipRuns.lua): a job's id is a whole number.
local function jobNumber(value) return type(value) == 'number' and value == math.floor(value) and value >= 0 and value < 1e9 and value or nil end
function M.vipGps(job) return cabAction('route', function() return ensure():vipGps(jobNumber(job)) end) end
function M.vipTeleport(job) return safely(function() return ensure():vipTeleport(jobNumber(job)) end) end
function M.vipPickUp(job) return cabAction('manifest', function() return ensure():vipPickUp(jobNumber(job)) end) end
function M.vipGpsRoute(job) return cabAction('route', function() return ensure():vipGpsRoute(jobNumber(job)) end) end
function M.vipGpsDropOff() return cabAction('route', function() return ensure():vipGpsDropOff() end) end
function M.vipCancel() return safely(function() return ensure():vipCancel() end) end
function M.deliverJob() return safely(function() return ensure():deliver() end) end
function M.gpsToDelivery() return cabAction('route', function() return ensure():gpsToJob(true) end) end
-- The HUD's answer about a real business for the job's town (see business.lua). The key, kind and
-- coordinates are checked here; the name comes percent-encoded and is decoded and checked by the controller.
local function businessKey(key) return type(key) == 'string' and #key <= 200 and not key:find('[^%w_:%-]') end
function M.setBusiness(key, name, kind, latitude, longitude)
  if not businessKey(key) or type(name) ~= 'string' or type(kind) ~= 'string' or not business.KINDS[kind]
      or not location.finite(latitude) or not location.finite(longitude) then return false end
  return safely(function() return ensure():setBusiness(key, name, kind, latitude, longitude) end)
end
function M.noBusiness(key)
  if not businessKey(key) then return false end
  return safely(function() return ensure():noBusiness(key) end)
end
function M.abandonJob() return safely(function() return ensure():abandonJob() end) end
function M.recoverRig() return safely(function() return ensure():recoverRig() end) end
function M.claimInsurance() return safely(function() return ensure():claimInsurance() end) end
function M.towHere() return safely(function() return ensure():towHere() end) end
function M.payTow() return cabAction('receipt', function() return ensure():payTow() end) end
function M.payInsurance() return cabAction('receipt', function() return ensure():payInsurance() end) end
function M.getOut() return safely(function() return ensure():getOut() end) end
function M.refuel() return safely(function() return ensure():refuel() end) end
-- which = 'plane' for the Jahash, 'rocket' for the rocket, or nothing for the helicopter.
function M.hireHeli(which) return safely(function() return ensure():hireHeli(which) end) end
-- Called from inside the Hover Rhino when Thrust up or Thrust down is pressed or let go (earthFreightHover.lua).
function M.rhinoThrust(which, held) return safely(function() return ensure():rhinoThrust(which, held) end) end
function M.backToCar() return safely(function() return ensure():backToCar(false) end) end
function M.goSightseeing() return safely(function() return ensure():goSightseeing() end) end
-- Time Trials (trialRuns.lua).
function M.raceTrack(track) return safely(function() return ensure():raceTrack(id(track)) end) end
function M.setRaceTyres(kind)
  if kind ~= 'road' and kind ~= 'rally' then return false end
  return safely(function() return ensure():setRaceTyres(kind) end)
end
-- Player tracks (playerTracks.lua): a review run on one, and stars for one.
function M.reviewTrack(track) return safely(function() return ensure():reviewTrack(id(track)) end) end
function M.rateTrack(track, stars)
  if type(stars) ~= 'number' then return false end
  return safely(function() return ensure():rateTrack(id(track), stars) end)
end
-- The Time Trials admin card (trialAdmin.lua): add, drop, delete or auto, and next week's tracks by hand.
function M.trialPool(action, track)
  if type(action) ~= 'string' then return false end
  return safely(function() return ensure():trialPool(action, id(track)) end)
end
function M.trialNext(a, b, c)
  return safely(function() return ensure():trialNext({ id(a), id(b), id(c) }) end)
end
function M.trialStart() return safely(function() return ensure():trialStart() end) end
-- The ghost to race: 'off', 'mine' (your best) or 'week' (this week's fastest).
function M.trialGhost(choice)
  if choice ~= 'off' and choice ~= 'mine' and choice ~= 'week' then return false end
  return safely(function() return ensure():trialGhost(choice) end)
end
function M.trialAbort() return safely(function() return ensure():trialAbort() end) end
function M.trialAgain() return safely(function() return ensure():trialAgain() end) end
-- The pit prep screen: true opens it again at the start (Pit prep on the run card), false closes it (Go to the line).
function M.trialPits(open) return safely(function() return ensure():trialPits(open == true) end) end
-- The Start and Restart keys (their bindings in core/input/actions/earthFreight.json).
function M.trialStartKey() return safely(function() return ensure():trialStartKey() end) end
function M.trialRestartKey() return safely(function() return ensure():trialRestartKey() end) end
function M.trialRepair() return safely(function() return ensure():trialRepair() end) end
function M.trialBack() return safely(function() return ensure():trialBack() end) end
-- Make a track (trialBuilder.lua).
local function whole(v, low, high)
  return type(v) == 'number' and v == math.floor(v) and v >= low and v <= high and v or nil
end
function M.builderStart(kind)
  if kind ~= 'sprint' and kind ~= 'circuit' then kind = 'sprint' end
  return safely(function() return ensure():builderStart(kind) end)
end
function M.builderDrop() return safely(function() return ensure():builderDrop() end) end
function M.builderSelect(i)
  if i ~= nil and not whole(i, 1, 99) then return false end
  return safely(function() return ensure():builderSelect(i) end)
end
function M.builderMoveHere() return safely(function() return ensure():builderMoveHere() end) end
function M.builderDelete(i)
  if not whole(i, 1, 99) then return false end
  return safely(function() return ensure():builderDelete(i) end)
end
function M.builderReorder(i, by)
  if not whole(i, 1, 99) or (by ~= -1 and by ~= 1) then return false end
  return safely(function() return ensure():builderReorder(i, by) end)
end
function M.builderWidth(i, metres)
  if not whole(i, 1, 99) or type(metres) ~= 'number' then return false end
  return safely(function() return ensure():builderWidth(i, metres) end)
end
function M.builderType(kind)
  if kind ~= 'sprint' and kind ~= 'circuit' then return false end
  return safely(function() return ensure():builderType(kind) end)
end
function M.builderLaps(n)
  if type(n) ~= 'number' then return false end
  return safely(function() return ensure():builderLaps(n) end)
end
function M.builderName(text)
  if type(text) ~= 'string' or #text > 120 then return false end
  return safely(function() return ensure():builderName(text) end)
end
function M.builderUndo() return safely(function() return ensure():builderUndo() end) end
function M.builderTest() return safely(function() return ensure():builderTest() end) end
function M.builderBack() return safely(function() return ensure():builderBack() end) end
function M.builderSend() return safely(function() return ensure():builderSend() end) end
function M.builderQuit() return safely(function() return ensure():builderQuit() end) end
-- The Drop gate key (its binding in core/input/actions/earthFreight.json).
function M.builderDropKey()
  return safely(function()
    local c = ensure()
    if c.builder then return c:builderDrop() end
    return false
  end)
end
-- The time trial's timing runs on the simulation's time step, so pausing and slow motion don't change a time.
local packhorseDetail, rocketCamera
-- The rocket's key for its Earth view in the cockpit (efRocketFlight.lua).
function M.rocketEarthView(on)
  rocketCamera = rocketCamera or require('earthFreight/rocketCamera').new()
  rocketCamera.earthView = on ~= false
end
function M.onUpdate(dtReal, dtSim)
  return safely(function()
    packhorseDetail = packhorseDetail or require('earthFreight/packhorseDetail').new()
    packhorseDetail:update(dtReal)
    rocketCamera = rocketCamera or require('earthFreight/rocketCamera').new()
    rocketCamera:update()
    if core_input_actions then require('earthFreight/controlsOrder').install(core_input_actions) end
    if active and active.trial then active:trialUpdate(dtReal, dtSim)
    elseif active and active.builder then active:builderUpdate(dtReal, dtSim) end
  end)
end
function M.onBeamNGEarthRebased(info)
  return safely(function()
    if not active then return end
    active:trialRebased(info)
    if active:policyActive() then active:policyMove('Earth rebase') end
  end)
end
function M.onBeamNGEarthTeleported()
  return safely(function()
    if not active then return end
    if active.freight then active.freight:invalidate() end
    active.browsing, active.nearbySnapshot = nil, nil
    if active:policyActive() then active:policyMove('Earth teleport',true) end
    active:trialTeleported()
  end)
end
function M.returnToJob() return safely(function() return ensure():returnToJob() end) end
-- A heli load's answer: what it weighs once its mass is set.
function M.pickUpBeacon() return safely(function() return ensure():pickUpBeacon() end) end
function M.ignoreBeacon() return safely(function() return ensure():ignoreBeacon() end) end
function M.gpsToContract(contract) return cabAction('route', function() return ensure():gpsToContract(id(contract)) end) end
function M.gpsToTown(place) return cabAction('route', function() return ensure():gpsToTown(id(place)) end) end
function M.gpsToFreight(place, depot)
  if depot ~= nil and not id(depot) then return false end
  return cabAction('route', function() return ensure():gpsToFreight(id(place), id(depot)) end)
end
function M.gpsToFreightCatalog(key) return cabAction('route', function() return ensure():gpsToFreightCatalog(id(key)) end) end
function M.gpsToFreightJob(job) return cabAction('route', function() return ensure():gpsToFreightJob(id(job, 112)) end) end
function M.gpsToFreightDrop(job) return cabAction('route', function() return ensure():gpsToFreightDrop(id(job, 112)) end) end
function M.gpsToPickup() return cabAction('route', function() return ensure():gpsToPickup() end) end
function M.bookShipping(destination) return safely(function() return ensure():bookShipping(id(destination)) end) end
-- After a teleport by the big map: pay for the relocation there, or go back where you left, free.
function M.payRelocation() return cabAction('departure', function() return ensure():payRelocation() end) end
function M.goBackUnpaid() return safely(function() return ensure():goBackUnpaid() end) end
function M.goBackToCar() return safely(function() return ensure():goBackToCar() end) end
-- latitude and longitude are numbers.
function M.relocateTo(latitude, longitude)
  if type(latitude) ~= 'number' or type(longitude) ~= 'number' then return false end
  return safely(function() return ensure():relocateTo(latitude, longitude) end)
end
function M.bookOffer() return safely(function() return ensure():bookOffer() end) end
-- edge: 'n', 'e', 's' or 'w'.
-- The base thief: Chase, the EMP (MadMerick's EMP button can call earthFreight_core.empThief()), and a theft
-- straight away for testing: earthFreight_core.thiefTest() in the console (it needs a base). The Base tab's Get robbed
-- button and the Route tab's ROB ME button are gone (MadMerick, 23 Nov): players pressed them over and over to farm money.
function M.thiefChase(index)
  if index ~= nil and not parkedIndex(index) then return false end
  return safely(function() return ensure():thiefChase(index) end)
end
function M.empThief() return safely(function() return ensure():empThief() end) end
-- The special delivery: a Raider's driver reporting a problem from inside its car.
function M.closeRaiderCaught() return safely(function() return ensure():closeRaiderCaught() end) end
function M.closeDesertDone() return safely(function() return ensure():closeDesertDone() end) end
function M.raiderProblem(vehicleId, why) return safely(function() return ensure():raiderProblem(vehicleId, why) end) end
function M.empHotkey() return safely(function() return ensure():empHotkey() end) end
function M.thiefLetGo() return safely(function() return ensure():thiefLetGo() end) end
function M.thiefGoBack() return safely(function() return ensure():thiefGoBack() end) end
function M.thiefTest() return safely(function() return ensure():startTheft(true) end) end
-- The road robber's "Robbers and thieves" switch, single player only (true: on, false: off).
function M.setRobbersOn(on)
  if type(on) ~= 'boolean' then return false end
  return safely(function() return ensure():setRobbersOn(on) end)
end
-- The admin robber (the server's admins only): Rob a player from the Route tab's list, his EMP, and Stop.
function M.adminRob(id)
  if type(id) ~= 'number' or id < 0 or id ~= math.floor(id) then return false end
  return safely(function() return ensure():adminRob(id) end)
end
function M.adminStop() return safely(function() return ensure():adminStop() end) end
function M.adminEmp() return safely(function() return ensure():adminEmp() end) end
function M.maydayEdge(edge)
  if edge ~= 'n' and edge ~= 'e' and edge ~= 's' and edge ~= 'w' then return false end
  return safely(function() return ensure():maydayEdge(edge) end)
end
function M.findPlayer(player)
  if type(player) ~= 'number' then return false end
  return safely(function() return ensure():findPlayer(player) end)
end
function M.setFindable(on) return safely(function() return ensure():setFindable(on == true) end) end
function M.cancelShipping() return safely(function() return ensure():cancelShipping() end) end
function M.setPlayerName(name) return safely(function() return ensure():setPlayerName(name) end) end
-- The player car's answers to fuel.lua's commands.
function M.fuelReading(vehicleId, litres, capacity, fuelType)
  return safely(function() if active then active:fuelReading(vehicleId, litres, capacity, fuelType) end end)
end
function M.fuelSet(vehicleId, serial, before, after, capacity)
  return safely(function() if active then active:fuelSet(vehicleId, serial, before, after, capacity) end end)
end
function M.tanksRead(vehicleId, litres)
  return safely(function() if active then active:tanksRead(vehicleId, litres) end end)
end
function M.onVehicleSelectorSpawnNewRequested() if active then active:selectorVehicleAction('spawn_new') end end
function M.onVehicleSelectorSpawnNew(model, config)
  if active then active:selectorSpawnCompleted(model, config) end
end
function M.onVehicleSelectorReplaceCurrentRequested() if active then active:selectorVehicleAction('replace') end end
function M.onVehicleSwitched(oldId, newId, player)
  return safely(function() if active then active:vehicleSwitched(oldId, newId, player) end end)
end
function M.onVehicleSpawned(vehicleId) return safely(function() if active then active:vehicleSpawned(vehicleId) end end) end
function M.onVehicleResetted(vehicleId)
  return safely(function()
    if active then
      -- Before vehicleReset, whose settle time would hide it: a reset while moving is a crash (crashCover.lua).
      local tx = active.survey.pending
      if tx and (vehicleId==tx.vehicleId or active.ownedParts and vehicleId==active.ownedParts.id
          and require('earthFreight/rigSurvey').key(active)==tx.q.units[1]) then tx.reset=true end
      active:crashCoverReset(vehicleId)
      active:vehicleReset(vehicleId)
      active:trialVehicleReset(vehicleId)
    end
  end)
end
function M.reload() return safely(function() ensure():reload() end) end
-- The game's traffic police (gameplay_police) hook this when a pursuit starts, ends or catches someone.
function M.onPursuitAction(vehicleId, action, data)
  return safely(function()
    if not active then return end
    local player = getPlayerVehicle and getPlayerVehicle(0)
    if not player or player:getID() ~= vehicleId then return end
    active:policeAction(action, data)
  end)
end
function M.payPartsBill(serial) return safely(function() return ensure():payPartsBill(serial) end) end
function M.undoPartsBill(serial) return safely(function() return ensure():undoPartsBill(serial) end) end
function M.tooBigShown(serial) return safely(function() if active then active:tooBigShown(serial) end end) end
function M.tooBigBack() return safely(function() return ensure():tooBigBack() end) end
function M.partsBillShown(serial) return safely(function() if active then active:partsBillShown(serial) end end) end
function M.addHud(yes) return safely(function() return ensure():addHud(yes == true) end) end
function M.uiMounted(on) return safely(function() ensure():mount(on == true) end) end
function M.getState() return safely(function() return ensure():view() end) end
function M.policyAction(action)
  return safely(function() return ensure():policyAction(action) end)
end
function M.policyReading(serial, id, status)
  if active and active:policyActive() then
    require('earthFreight/rigSurvey').read(active.survey, serial, id, status)
  end
end
function M.depotDiagnostics() return safely(function() return ensure():depotDiagnostics() end) end
-- A level starting: the career loads again, and on BeamNG.Earth's level the loading curtain covers it (startLoadIn).
function M.onClientStartMission(levelPath)
  local loaded = M.reload()
  if type(levelPath) == 'string' and levelPath:lower():find('beamng_earth', 1, true) then
    safely(function() ensure():startLoadIn() end)
  end
  return loaded
end
function M.skipLoadIn() return safely(function() return ensure():skipLoadIn() end) end
function M.onClientEndMission()
  return safely(function() if active then active:endMission() end end)
end
function M.onFilesChanged(files)
  return safely(function()
    if not active then return end
    for _, f in pairs(type(files) == 'table' and files or {}) do
      if type(f) == 'table' and type(f.filename) == 'string' and f.filename:lower() == config.FILE:lower() then
        active:reload(); return
      end
    end
  end)
end
function M.openStreetView() return safely(function() return ensure():openStreetView() end) end
function M.stopStreetView() return safely(function() return ensure():stopStreetView() end) end
function M.openBaseMap() return safely(function() return ensure():openBaseMap() end) end
function M.openNavigation() return safely(function() return ensure():openNavigation() end) end
function M.controlCabRadio(action) return safely(function() return ensure():controlCabRadio(action) end) end
function M.openRadio() return safely(function() return ensure():openRadio() end) end
-- The jobs board's map asks for satellite tiles (earthAdapter.mapTiles). Never through safely: a tile is not worth
-- the career, so anything wrong only leaves the map dark.
function M.mapTiles(list)
  local ok, result = pcall(function() return active and active.adapter and active.adapter:mapTiles(list) end)
  return ok and result or nil
end
-- The jobs map asks for the GPS's road route to draw it (earthAdapter.gpsRoutePoints), the same way: nothing wrong
-- here is worth the career, so a failure only leaves the straight line.
function M.mapRoute()
  local ok, result = pcall(function() return active and active.adapter and active.adapter.gpsRoutePoints and active.adapter:gpsRoutePoints() end)
  return ok and result or nil
end
function M.openTrackMaker() return safely(function() return ensure():openTrackMaker() end) end
function M.onExtensionUnloaded()
  if active and active.saveRepairOnExit then pcall(active.saveRepairOnExit,active) end
  if active then active:policyRelease() end
  if active and active.freight then active.freight:clear() end
  if active and active.depot then active:clearDepotFleet(); active.depot:clear() end
  -- The web server lets go of its port, so the next load can open it again.
  if active and active.streetView then pcall(function() active.streetView:stop() end) end
  pcall(pickGate.remove, pickGate)
  active = nil
end

return M
