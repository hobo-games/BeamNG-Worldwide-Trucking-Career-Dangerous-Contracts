-- Licence classes, after Australia's heavy vehicle licences (C, LR, MR, HR, HC, MC) with three of
-- our own: Learner and Light Commercial split up the light vehicles, and Road Train Master tops
-- the ladder. Every career starts on Learner. A licence lets the player buy, and take jobs in, a
-- rig of its class or any class below it.
--
-- KM are career totals: the km driven in earlier classes carry over. A player's km only grow
-- while they drive their highest class (for Heavy Combination, Medium Rigid counts as well as
-- Heavy Rigid, as in the real rule), so nobody can drive a car up to the road train number.
-- Each step from one licence to the next is about 1.47 times the one before: 100 km from Learner to Car,
-- and 4,500 km in all for Road Train Master (MadMerick, 24 Dec; before that the top was 1,850 km).
--
-- Driving the km makes the player eligible; they buy the licence for its price (MadMerick, 18 Dec), and
-- a card congratulates them and says what they can now drive. Until they buy it their km stop at its
-- number, so nobody skips driving a class by saving up km in the one below.
-- Pure maths; no game globals.
local M = {}
local location = require('earthFreight/location')

M.CLASSES = {
  { id = 'L', name = 'Learner', km = 0, price = 0 },
  { id = 'C', name = 'Car', km = 100, price = 1000 },
  { id = 'LC', name = 'Light Commercial', km = 247, price = 2500 },
  { id = 'LR', name = 'Light Rigid', km = 465, price = 5000 },
  { id = 'MR', name = 'Medium Rigid', km = 786, price = 10000 },
  { id = 'HR', name = 'Heavy Rigid', km = 1258, price = 20000 },
  { id = 'HC', name = 'Heavy Combination', km = 1956, price = 40000 },
  { id = 'MC', name = 'Multi Combination', km = 2984, price = 75000 },
  { id = 'RT', name = 'Road Train Master', km = 4500, price = 150000 },
}

local BY_ID = {}
for i, c in ipairs(M.CLASSES) do BY_ID[c.id] = i end

-- The least licence each of the game's own models needs, whatever it weighs (MadMerick, 20 Dec): Learner is light cars
-- only, Car every other car, Light Commercial the D-Series and H-Series. Weight, axles, cargo boxes and trailers can
-- still move a rig higher. The Car yard (carYard.lua) sorts its cars by these.
M.MODEL_CLASS = {
  autobello = 'L', wigeon = 'L', covet = 'L', coupe = 'L', miramar = 'L', pessima = 'L', midsize = 'L', sunburst = 'L', sunburst2 = 'L', vivace = 'L',
  bx = 'L', etki = 'L', sbr = 'L', bolide = 'L',
  -- The Burnside is a Learner's: every career starts in one.
  burnside = 'L',
  nine = 'C', midtruck = 'C', moonhawk = 'C', legran = 'C', bastion = 'C', bluebuck = 'C', fullsize = 'C', barstow = 'C',
  etk800 = 'C', etkc = 'C', scintilla = 'C', roamer = 'C', hopper = 'C', lansdale = 'C', wendover = 'C', pigeon = 'C',
  pickup = 'LC', van = 'LC', starlander = 'LC',
  md_series = 'LR', citybus = 'MR', percheron = 'MR',
  -- A T-Series with two axles is a Medium Rigid; three axles, or a prime mover, make it a Heavy Rigid.
  us_semi = 'MR',
}
-- Aircraft (MadMerick, 25 Dec) are apart from the classes: they need the Pilot licence instead, bought once at the
-- Aircraft yard whatever truck licence the player holds, and their km count toward no truck licence.
M.AIRCRAFT = { ef_packhorse = true }
M.PILOT = { id = 'PL', name = 'Pilot', price = 50000 }
function M.isAircraft(model) return type(model) == 'string' and M.AIRCRAFT[model] == true end

-- The least class index a model needs, or nil.
function M.modelFloor(model)
  if type(model) ~= 'string' or not M.MODEL_CLASS[model] then return nil end
  return BY_ID[M.MODEL_CLASS[model]]
end

-- Weights that split the classes, in kg. A rig's weight is what it weighs empty plus what its
-- cargo boxes or tank can carry: like a real GVM, fitting more boxes can move it up a class.
-- Learner is for light cars only: up to this weight, and not an SUV or people mover (BIG_BODIES, MadMerick, 20 Dec).
-- The weight leaves room for the starter Burnside's cargo boxes.
M.LEARNER_KG = 2500
M.CAR_KG = 3500
M.LIGHT_COMMERCIAL_KG = 4500
M.LIGHT_RIGID_KG = 8000
-- A trailer this heavy loaded makes a Car trailer a Light Commercial one, and one over the heavy
-- limit makes the rig a Heavy Combination.
M.CAR_TRAILER_KG = 3500
M.HEAVY_TRAILER_KG = 9000
-- Any rig this heavy, trailers and all, is a Road Train Master's.
M.ROAD_TRAIN_KG = 100000
-- A vehicle the game calls one of these body styles (any word of it) is a work vehicle and needs at
-- least a Light Commercial licence, however light it is: vans and utes such as the D-Series and
-- H-Series are Light Commercial (MadMerick, 20 Dec; before that they needed a Car licence, and on
-- 18 Dec an H-Series van could still be bought on L plates).
M.WORK_BODIES = { van = true, pickup = true, ute = true, utility = true, truck = true, bus = true,
  flatbed = true, cabover = true, chassis = true, tow = true, wrecker = true }
-- Cars of these body styles are big cars, not light ones: they need a Car licence, however light.
M.BIG_BODIES = { suv = true, crossover = true, minivan = true, mpv = true, offroad = true, ['off-road'] = true }

-- Whether a Body Style names a work vehicle (van, ute, truck...).
local function bodyIn(words, style)
  if type(style) ~= 'string' then return false end
  local lower = style:lower()
  if words[lower] then return true end
  for word in lower:gmatch('%a+') do
    if words[word] then return true end
  end
  return false
end
function M.workBody(style) return bodyIn(M.WORK_BODIES, style) end

-- Whether a Body Style names a big car (SUV, minivan...), which is never a Learner's.
function M.bigBody(style) return bodyIn(M.BIG_BODIES, style) end

function M.index(id) return BY_ID[id] end
function M.get(id) return M.CLASSES[BY_ID[id] or 0] end

local function num(n) return type(n) == 'number' and n == n and n ~= math.huge and n ~= -math.huge end

-- The class index of a rig: { kg, axles, fifthWheel, body, trailers = { { kg, hitch, dolly } } }. body is
-- the game's Body Style; a work vehicle (workBody) is at least Light Commercial, and a big car (bigBody) at least
-- Car. kg is
-- the truck's loaded weight; nil when unknown, which reads as light. hitch is ball, gooseneck,
-- fifthwheel or pintle; a dolly carries the trailer behind it and is not counted as a trailer.
function M.classify(rig)
  rig = type(rig) == 'table' and rig or {}
  if M.isAircraft(rig.model) then return BY_ID.L end
  local kg = num(rig.kg) and rig.kg or 0
  local axles = num(rig.axles) and rig.axles or 2
  local count, total, heavyTrailer, semi, gooseneck, carTrailer = 0, kg, false, false, false, false
  for _, t in ipairs(type(rig.trailers) == 'table' and rig.trailers or {}) do
    local tkg = num(t.kg) and t.kg or 0
    total = total + tkg
    if not t.dolly then
      count = count + 1
      if t.hitch == 'fifthwheel' then semi = true end
      if t.hitch == 'gooseneck' then gooseneck = true end
      if tkg > M.HEAVY_TRAILER_KG then heavyTrailer = true
      elseif tkg > M.CAR_TRAILER_KG then carTrailer = true end
    end
  end
  if count >= 3 or total > M.ROAD_TRAIN_KG then return BY_ID.RT end
  if count == 2 then return BY_ID.MC end
  if semi or heavyTrailer then return BY_ID.HC end
  local truck
  if kg > M.LIGHT_RIGID_KG or (rig.fifthWheel and kg > M.LIGHT_COMMERCIAL_KG) then
    -- A prime mover running without a trailer counts as a Heavy Rigid.
    truck = (axles >= 3 or rig.fifthWheel) and BY_ID.HR or BY_ID.MR
  elseif kg > M.LIGHT_COMMERCIAL_KG then truck = BY_ID.LR
  elseif kg > M.CAR_KG or M.workBody(rig.body) then truck = BY_ID.LC
  elseif kg > M.LEARNER_KG or M.bigBody(rig.body) then truck = BY_ID.C
  else truck = BY_ID.L end
  local floor = M.modelFloor(rig.model)
  if floor then truck = math.max(truck, floor) end
  if count == 1 then
    if gooseneck or carTrailer then truck = math.max(truck, BY_ID.LC) else truck = math.max(truck, BY_ID.C) end
  end
  return truck
end

-- The next class up from this one, or nil at the top.
function M.nextOf(held)
  return M.CLASSES[(BY_ID[held] or 1) + 1]
end

-- Whether driving a rig of class index rig counts toward the next licence for a player who holds held.
function M.counts(held, rig)
  local h = BY_ID[held] or 1
  if rig == h then return true end
  -- Heavy Combination opens from Medium or Heavy Rigid.
  return h == BY_ID.HR and rig == BY_ID.MR
end

-- How far an upfit may go: a vehicle more than this short of a class's weight is a long way off, so the hint
-- names the vehicle the class needs instead of a cargo box nobody makes.
M.LIFT_KG = 2000

-- What would move a rig (as in classify) up to where its km count for a player who holds held: the ways to get
-- there in a sentence, such as fitting cargo boxes or hitching a trailer. Nil when it counts already, is above
-- the licence or there is no next licence. tonnes formats a weight in kg (a plain '1.2 t' when not given).
function M.lift(rig, held, tonnes)
  local h = BY_ID[held]
  if not h or not M.CLASSES[h + 1] or type(rig) ~= 'table' then return nil end
  local class = M.classify(rig)
  if class >= h or M.counts(held, class) then return nil end
  tonnes = tonnes or function(kg) return (string.format('%.1f t', kg / 1000):gsub('%.0 t$', ' t')) end
  local kg = num(rig.kg) and rig.kg or 0
  -- Cargo boxes or a tank to carry the rest, or the vehicle this class needs when that is too much to fit.
  local function weigh(limit, vehicle)
    local short = math.ceil((limit - kg + 1) / 100) * 100
    if short <= M.LIFT_KG then
      return 'fit cargo boxes or a tank that carry about ' .. tonnes(short) .. ' more (over ' .. tonnes(limit) .. ' loaded)'
    end
    return 'drive ' .. vehicle .. ' over ' .. tonnes(limit) .. ' loaded'
  end
  local ways
  local id = M.CLASSES[h].id
  if id == 'C' then ways = { weigh(M.LEARNER_KG, 'a car'), 'hitch any trailer' }
  elseif id == 'LC' then ways = { weigh(M.CAR_KG, 'a vehicle'), 'hitch a trailer over ' .. tonnes(M.CAR_TRAILER_KG) .. ' loaded or a gooseneck' }
  elseif id == 'LR' then ways = { weigh(M.LIGHT_COMMERCIAL_KG, 'a truck') }
  elseif id == 'MR' then ways = { 'drive a 2-axle truck over ' .. tonnes(M.LIGHT_RIGID_KG) .. ' loaded' }
  elseif id == 'HR' then ways = { 'drive a truck over ' .. tonnes(M.LIGHT_RIGID_KG) .. ' loaded (2 axles count too)', 'a prime mover with no trailer' }
  elseif id == 'HC' then ways = { 'hitch a semi trailer', 'any trailer over ' .. tonnes(M.HEAVY_TRAILER_KG) .. ' loaded' }
  elseif id == 'MC' then ways = { 'hitch a second trailer (a dolly does not count)' }
  elseif id == 'RT' then ways = { 'hitch a third trailer', 'go over ' .. tonnes(M.ROAD_TRAIN_KG) .. ' in all' } end
  if not ways then return nil end
  local text = ways[1]
  for i = 2, #ways do text = text .. (i == #ways and ', or ' or ', ') .. ways[i] end
  return 'To make its km count, ' .. text .. '. Loading cargo on a job does not change the class.'
end

-- Adds km driven in a rig of class index rig to a licence { class, km }. Returns the next class
-- when these km make the player eligible for it, or nil. The km only grow while the player drives
-- their highest class, and stop at the next licence's number until they buy it.
function M.drive(state, rig, km)
  if type(state) ~= 'table' or not num(km) or km <= 0 then return nil end
  local nextClass = M.nextOf(state.class)
  if not M.counts(state.class, rig) then return nil end
  local before = num(state.km) and state.km or 0
  state.km = before + km
  if nextClass and state.km >= nextClass.km then
    state.km = math.max(before, nextClass.km)
    if before < nextClass.km then return nextClass end
  end
  return nil
end

-- The next class when the player has driven enough for it and can buy it, or nil.
function M.ready(state)
  if type(state) ~= 'table' then return nil end
  local nextClass = M.nextOf(state.class)
  if nextClass and num(state.km) and state.km >= nextClass.km then return nextClass end
  return nil
end

-- Moves a licence up to the class that is ready. Returns that class, or nil when none is ready.
-- The caller takes the money.
function M.buy(state)
  local nextClass = M.ready(state)
  if nextClass then state.class = nextClass.id end
  return nextClass
end

-- The licence for a career that had none: the class of the biggest rig the player owns, and the
-- km they had driven, up to the next licence's number. km a career drove beyond it wait for the
-- player's highest class, as they would have.
function M.existing(totalKm, ownedIndex)
  local i = math.max(1, math.min(#M.CLASSES, tonumber(ownedIndex) or 1))
  local held = M.CLASSES[i]
  local km = num(totalKm) and math.max(0, totalKm) or 0
  local nextClass = M.CLASSES[i + 1]
  if nextClass then km = math.min(km, nextClass.km) end
  return { class = held.id, km = math.max(km, held.km) }
end

-- A clean copy of a saved licence, or nil. Its km are at least its class's number: the numbers went up on 24 Dec, and
-- a licence saved before then starts its bar to the next class from the new number, not below it.
function M.clean(saved)
  if type(saved) ~= 'table' or not BY_ID[saved.class] or not num(saved.km) or saved.km < 0 or saved.km > 1e9 then return nil end
  return { class = saved.class, km = math.max(saved.km, M.get(saved.class).km) }
end

-- Which split of the classes a save's licence was checked against (its progression's licenceRules). The split changed on 20 Dec: Learner became light
-- cars only, and vans and utes moved up to Light Commercial. A licence saved before that is raised, once, to cover the
-- biggest rig the player owns, so nobody is locked out of their own truck (keep).
M.RULES = 2

-- Raises a licence { class, km } to cover a rig of class index owned, keeping its km and adding any it lacks for the
-- class. Returns the class it was raised to, or nil when it already covered it.
function M.keep(state, owned)
  if type(state) ~= 'table' then return nil end
  local held, need = BY_ID[state.class] or 1, math.max(1, math.min(#M.CLASSES, tonumber(owned) or 1))
  if need <= held then return nil end
  local class, nextClass = M.CLASSES[need], M.CLASSES[need + 1]
  local km = math.max(num(state.km) and state.km or 0, class.km)
  if nextClass then km = math.min(km, nextClass.km) end
  state.class, state.km = class.id, km
  return class
end

-- Why a licence does not cover a rig of class index rig, or nil when it does.
function M.problem(held, rig, doing)
  local h = BY_ID[held] or 1
  if not rig or rig <= h then return nil end
  local need = M.CLASSES[rig]
  return 'You need a ' .. need.name .. ' (' .. need.id .. ') licence ' .. (doing or 'for this') .. '. Yours is '
    .. M.CLASSES[h].name .. ' (' .. M.CLASSES[h].id .. '). See Licence on the Garage page.'
end

-- What the HUD shows: the class held, the km, the next class and how far to it, and every badge.
function M.view(state, rig)
  local h = BY_ID[state and state.class] or 1
  local held, nextClass = M.CLASSES[h], M.CLASSES[h + 1]
  local km = state and num(state.km) and state.km or 0
  local badges = {}
  for i, c in ipairs(M.CLASSES) do badges[i] = { id = c.id, name = c.name, km = c.km, held = i <= h } end
  local out = { id = held.id, name = held.name, km = math.floor(km), badges = badges }
  if nextClass then
    out.next = { id = nextClass.id, name = nextClass.name, km = nextClass.km, price = nextClass.price }
    if km >= nextClass.km then out.ready = true end
    local from = held.km
    out.share = math.max(0, math.min(1, (km - from) / math.max(1, nextClass.km - from)))
  end
  if rig then
    local r = M.CLASSES[rig]
    out.rig = { id = r.id, name = r.name, allowed = rig <= h, counts = M.counts(held.id, rig) }
  end
  return out
end

-- How often the class of the rig being driven is worked out again, in seconds.
M.RECHECK_SECONDS = 3
-- A move this far makes the terrain multiplier be looked up again before RECHECK_SECONDS are up.
M.TERRAIN_RECHECK_METRES = 1000
-- Licence km count up to this many times over on the roughest roads.
M.MAX_TERRAIN = 3

-- The terrain multiplier for a rough roads × (1 when missing), to one decimal, from 1 to MAX_TERRAIN.
function M.terrainFactor(boost)
  local b = num(boost) and boost or 1
  b = math.floor(b * 10 + 0.5) / 10
  return math.max(1, math.min(M.MAX_TERRAIN, b))
end

-- The controller's side: measuring rigs, counting km, the locks on buying and on jobs, and the
-- Licence card. Attached last, so it can wrap the buy and take functions the other modules add.
function M.attach(c)
  local dollars = require('earthFreight/pricing').dollars
  local cargo = require('earthFreight/cargo')
  local trailers = require('earthFreight/trailers')

  local function garage(self) return self.garage end

  -- A trailer of the rig: its loaded weight (empty plus what a job may put on it) and its hitch. A dolly carries no
  -- load of its own (the trailer behind it does), so it weighs only what it weighs empty: counted as loaded to its
  -- axles, it pushed an A-double of two long tankers over the road train weight (#420).
  local function trailerUnit(self, record, out, car)
    if type(record) ~= 'table' then return nil end
    local g = garage(self)
    local empty = out and out.id and g and g.mass and g:mass(out.id) or 0
    local dolly = trailers.isDolly(record.model)
    local limit = dolly and 0 or record.maxKg
      or trailers.limitFor(record.model, record.config, out and out.id and g and g.axles and g:axles(out.id) or nil) or 0
    local hitch = trailers.hitchOf(record.model, record.config)
    if not hitch then
      local has = car and trailers.hitches(car) or {}
      hitch = has.fifthwheel and 'fifthwheel' or has.gooseneck and 'gooseneck' or has.pintle and 'pintle' or 'ball'
    end
    return { kg = empty + limit, hitch = hitch, dolly = dolly or nil }
  end

  -- The rig of a car (a parts snapshot with the id of the car in the world): its loaded weight,
  -- axles and fifth wheel, and the trailers given.
  local function rigOf(self, snapshot, units)
    if type(snapshot) ~= 'table' then return nil end
    local g = garage(self)
    local empty = snapshot.id and g and g.mass and g:mass(snapshot.id)
      or (g and g.configMass and g:configMass(snapshot.model, snapshot.configFile)) or nil
    if not empty then return nil end
    local space = cargo.capacity(snapshot)
    local carry = (space.kg or 0) + (space.tankKg or 0)
    if snapshot == self.ownedParts and self.tankReading and self.tankReading.vehicleId == snapshot.id then
      carry = math.max(carry, (space.kg or 0) + (self.tankReading.litres or 0))
    end
    return { kg = empty + carry, axles = snapshot.id and g and g.axles and g:axles(snapshot.id) or nil,
      fifthWheel = trailers.hitches(snapshot).fifthwheel or nil, trailers = units or {},
      model = snapshot.model,
      body = g and g.bodyStyle and g:bodyStyle(snapshot.model, snapshot.configFile) or nil }
  end

  -- The trailers behind the player's car: the lead trailer and the road train behind it, hitched
  -- ones only unless all is set (a trailer bill, while the new trailer waits to be hitched).
  local function hitched(self, all)
    local units, car = {}, self.ownedParts
    local out = self.trailerOut
    if self.trailer and out and (out.hitched or all) then units[#units + 1] = trailerUnit(self, self.trailer, out, car) end
    for _, el in ipairs(self.train or {}) do
      if el.out and (el.out.hitched or all) then units[#units + 1] = trailerUnit(self, el.t, el.out, car) end
    end
    return units
  end

  -- The class index of the rig the player drives now, or nil when it cannot be read. Worked out
  -- again every RECHECK_SECONDS, and at once when the car or its parts change.
  function c:rigClass()
    local owned = self.ownedParts
    if not owned or not owned.id then return nil end
    local now, cache = self.clock or 0, self.licenceRig
    if cache and cache.parts == owned and now - cache.at < M.RECHECK_SECONDS then return cache.class end
    local rig = rigOf(self, owned, hitched(self, false))
    local class = rig and M.classify(rig) or nil
    self.licenceRig = { parts = owned, at = now, class = class, rig = rig }
    return class
  end

  -- Whether the player's own vehicle is an aircraft.
  function c:ownAircraft() return self.ownedParts ~= nil and M.isAircraft(self.ownedParts.model) end

  function c:pilotHeld()
    local progression = self.profile and self.profile.progression
    return progression ~= nil and progression.pilot == true
  end

  -- Why the player can't buy or fly for money in this model without the Pilot licence, or nil.
  function c:pilotProblem(model, doing)
    if not M.isAircraft(model) or self:pilotHeld() then return nil end
    return 'You need a ' .. M.PILOT.name .. ' licence ' .. doing .. '. Get it for ' .. dollars(M.PILOT.price) .. ' at the Aircraft yard on the Garage page.'
  end

  -- The Aircraft yard's Pilot licence card.
  function c:pilotView()
    return { id = M.PILOT.id, name = M.PILOT.name, price = M.PILOT.price, held = self:pilotHeld(),
      canBuy = not self:pilotHeld() and self:canAfford(M.PILOT.price) }
  end

  function c:buyPilotLicence()
    if not self.profile or self:pilotHeld() then return false end
    if not self:spend(M.PILOT.price, 'licence ' .. M.PILOT.id) then
      self.carFeedback = 'You need ' .. dollars(M.PILOT.price) .. ' for the ' .. M.PILOT.name .. ' licence.'
      return false
    end
    self.profile.progression.pilot = true
    self.carFeedback = 'You hold a Pilot licence. You can buy an aircraft and fly jobs in it.'
    if self.diag then self.diag:event('licence_bought', M.PILOT.id .. ' ' .. M.PILOT.price) end
    if self.autoSaveSoon then self:autoSaveSoon('your new licence') end
    return true
  end

  -- What would make the rig the player drives count toward their next licence (lift), or nil.
  function c:licenceLift()
    local state = self:licence()
    if not state or not self:rigClass() or self:ownAircraft() then return nil end
    return M.lift(self.licenceRig.rig, state.class, require('earthFreight/measurements').tonnes)
  end

  -- The class of a car config that is not out in the world, by the game's own weight and Body Style.
  -- A truck over the Light Rigid weight counts as axles (2 when not given), and as a prime mover with fifthWheel.
  -- Nil when the game has no weight.
  function c:configClass(model, configFile, axles, fifthWheel)
    local g = garage(self)
    local kg = g and g.configMass and g:configMass(model, configFile) or nil
    if not kg then return nil end
    local body = g.bodyStyle and g:bodyStyle(model, configFile) or nil
    return M.classify({ kg = kg, axles = axles or 2, body = body, fifthWheel = fifthWheel or nil, model = model })
  end

  -- The class of the biggest rig the player owns, for a career saved before licences: the car they
  -- drive with its trailers, the cars they keep in Your cars by their game weight, and the
  -- trailers they own.
  local function ownedClass(self)
    local best = self:rigClass() or 1
    local g = garage(self)
    for _, car in ipairs(self.storedCars or {}) do
      local config = type(car) == 'table' and car.config or nil
      local kg = config and g and g.configMass and g:configMass(config.model, config.partConfigFilename) or nil
      local class = kg and self:configClass(config.model, config.partConfigFilename, kg > M.LIGHT_RIGID_KG and 3 or 2)
      if class then best = math.max(best, class) end
    end
    local owned = {}
    if self.trailer then owned[#owned + 1] = self.trailer end
    for _, t in ipairs(self.spareTrailers or {}) do owned[#owned + 1] = t end
    for _, el in ipairs(self.train or {}) do owned[#owned + 1] = el.t end
    for _, t in ipairs(owned) do
      local unit = trailerUnit(self, t, nil, self.ownedParts)
      if unit then best = math.max(best, M.classify({ trailers = { unit } })) end
    end
    if #(self.train or {}) > 0 then best = math.max(best, M.index('MC')) end
    return best
  end

  -- The player's licence { class, km }, kept in the save's progression. A career saved before
  -- licences gets one once its car can be measured; until then there is none and nothing is locked.
  function c:licence()
    local progression = self.profile and self.profile.progression
    if not progression then return nil end
    local held = progression.licence
    if held then
      -- Saved before the classes were split again (RULES): raised once to cover what the player owns.
      if progression.licenceRules ~= M.RULES and self.arrived and self.ownedParts and self:rigClass() ~= nil then
        progression.licenceRules = M.RULES
        local raised = M.keep(held, ownedClass(self))
        if raised then
          if self.diag then self.diag:event('licence_kept', raised.id .. ' ' .. math.floor(held.km)) end
          if self.toast then
            self:toast('info', 'Licences changed', 'Vans and utes now need a Light Commercial licence, and big cars a Car licence. '
              .. 'You get the ' .. raised.name .. ' (' .. raised.id .. ') licence free, so you can keep driving what you own.', 15)
          end
          if self.autoSaveSoon then self:autoSaveSoon('your licence') end
        end
      end
      return held
    end
    if not self.arrived or not self.ownedParts or self:rigClass() == nil then return nil end
    progression.licence = M.existing(progression.totalDistanceKm, ownedClass(self))
    progression.licenceRules = M.RULES
    if self.diag then self.diag:event('licence_existing', progression.licence.class .. ' ' .. math.floor(progression.licence.km)) end
    if self.autoSaveSoon then self:autoSaveSoon('your licence') end
    return progression.licence
  end

  -- The terrain multiplier where the player is: the rough roads × of the town they're in or nearest
  -- to, the same number the HUD and the jobs board show, to one decimal. Rough roads and hills count
  -- more toward a licence, so flat ground isn't the quickest way up (MadMerick, 18 Dec). Looked up
  -- again every RECHECK_SECONDS, or straight away after a move of more than TERRAIN_RECHECK_METRES.
  function c:licenceTerrain(sample)
    local cache = self.licenceTerrainCache
    if not sample then return cache and cache.factor or 1 end
    local now = self.clock or 0
    if cache and now - cache.at < M.RECHECK_SECONDS
        and (location.distance(cache.point, sample) or math.huge) < M.TERRAIN_RECHECK_METRES then
      return cache.factor
    end
    local places, jobs = require('earthFreight/places'), require('earthFreight/jobs')
    local place = places.at(sample) or (places.nearest(sample, 1)[1] or {}).place
    local factor = M.terrainFactor(place and jobs.roadBonusFor(places.boost(place)) or 1)
    self.licenceTerrainCache = { at = now, point = location.copy(sample), factor = factor }
    return factor
  end

  -- Counts km driven toward the next licence, times the terrain multiplier where they were driven.
  -- Called with each stretch the odometer counts, and where the car is.
  function c:licenceDrive(km, sample)
    local state = self:licence()
    if not state or self.onFoot or self.hire or self:ownAircraft() then return end
    local ready = M.drive(state, self:rigClass(), km * self:licenceTerrain(sample))
    if ready then
      self:showFlash('delivered', 'LICENCE READY: ' .. ready.id, 'You have driven enough for a ' .. ready.name
        .. ' licence. Get it for ' .. dollars(ready.price) .. ' on the Garage page.')
      if self.diag then self.diag:event('licence_ready', ready.id) end
      if self.autoSaveSoon then self:autoSaveSoon('your licence') end
    end
  end

  -- What a class lets the player drive, for the congratulations card.
  local function unlocks(id)
    local t = require('earthFreight/measurements').tonnes
    if id == 'L' then return 'light cars up to ' .. t(M.LEARNER_KG) .. ' loaded, but no SUVs, people movers, vans or utes, and no trailer.' end
    if id == 'C' then return 'every car up to ' .. t(M.CAR_KG) .. ', SUVs and people movers too, with a trailer up to ' .. t(M.CAR_TRAILER_KG) .. '.' end
    if id == 'LC' then return 'vans and utes, vehicles up to ' .. t(M.LIGHT_COMMERCIAL_KG) .. ', goosenecks, and trailers up to ' .. t(M.HEAVY_TRAILER_KG) .. '.' end
    if id == 'LR' then return 'trucks up to ' .. t(M.LIGHT_RIGID_KG) .. '.' end
    if id == 'MR' then return 'two-axle trucks over ' .. t(M.LIGHT_RIGID_KG) .. '.' end
    if id == 'HR' then return 'trucks with three or more axles, and prime movers with no trailer.' end
    if id == 'HC' then return 'semi trailers, and any trailer over ' .. t(M.HEAVY_TRAILER_KG) .. '.' end
    if id == 'MC' then return 'two trailers at once: B-doubles and A-doubles.' end
    if id == 'RT' then return 'three trailers or more, and rigs over ' .. t(M.ROAD_TRAIN_KG) .. ': every rig in the game.' end
    return ''
  end

  -- The HUD's Get licence button: pays for the licence that is ready and opens the congratulations card.
  function c:buyLicence()
    local state = self:licence()
    local ready = state and M.ready(state)
    if not ready then return false end
    if not self:spend(ready.price, 'licence ' .. ready.id) then
      self.licenceFeedback = 'You need ' .. dollars(ready.price) .. ' for the ' .. ready.name .. ' licence.'
      return false
    end
    local earned=M.buy(state)
    local policy=self.policyState and self:policyState()
    if earned and policy then require('earthFreight/policyLedger').promoted(policy) end
    self.licenceFeedback = nil
    local nextClass = M.nextOf(ready.id)
    self.licenceCongrats = { id = ready.id, name = ready.name, price = ready.price, unlocks = unlocks(ready.id),
      next = nextClass and { id = nextClass.id, name = nextClass.name, km = nextClass.km, price = nextClass.price } or nil }
    -- The rig they drive stays theirs for jobs, but its km stop counting when it is below the new class: say so,
    -- and what would make it count, so nobody drives on wondering why the bar stands still.
    local rig = self:rigClass()
    if nextClass and rig and not self:ownAircraft() and not M.counts(ready.id, rig) and rig < M.index(ready.id) then
      local r = M.CLASSES[rig]
      self.licenceCongrats.oldRig = { id = r.id, name = r.name, lift = self:licenceLift() }
    end
    if self.diag then self.diag:event('licence_bought', ready.id .. ' ' .. ready.price) end
    if self.autoSaveSoon then self:autoSaveSoon('your new licence') end
    return true
  end

  function c:closeLicenceCongrats()
    self.licenceCongrats = nil
  end

  -- Why the licence does not cover a rig of class index rig, or nil.
  function c:licenceProblem(rig, doing)
    local state = self:licence()
    if not state or not rig then return nil end
    return M.problem(state.class, rig, doing)
  end

  -- The class of what a bill buys: the car on the car bill, the car with its new parts on the parts
  -- bill, the car and its trailers on the trailer bill. Nil when there is no such bill.
  function c:billClass(kind)
    if kind == 'car' and self.pendingCar then
      -- Until its parts are read, the car's own config gives its weight if the game cannot weigh it yet.
      local base = self.pendingCar.base
      local snapshot = self.fittedParts and self.fittedParts.id == self.pendingCar.id and self.fittedParts
        or { id = self.pendingCar.id, model = self.pendingCar.model, configFile = type(base) == 'table' and base.configFile or nil }
      local rig = rigOf(self, snapshot, {})
      return rig and M.classify(rig) or nil
    elseif kind == 'parts' and self.pendingParts and self.fittedParts then
      local rig = rigOf(self, self.fittedParts, hitched(self, false))
      return rig and M.classify(rig) or nil
    elseif kind == 'trailer' and self.pendingTrailer then
      local rig = rigOf(self, self.ownedParts, hitched(self, true))
      return rig and M.classify(rig) or nil
    end
    return nil
  end

  -- Worked out at most once a second for each bill, as the HUD asks many times a second.
  function c:billLicenceProblem(kind)
    local bill = kind == 'car' and self.pendingCar or kind == 'parts' and self.pendingParts or kind == 'trailer' and self.pendingTrailer or nil
    if not bill then return nil end
    if kind == 'car' and M.isAircraft(bill.model) then return self:pilotProblem(bill.model, 'to buy this') end
    if kind == 'parts' and self:ownAircraft() then return nil end
    self.licenceBills = self.licenceBills or {}
    local now, cache = self.clock or 0, self.licenceBills[kind]
    if not (cache and cache.bill == bill and cache.parts == self.fittedParts and now - cache.at < 1) then
      cache = { bill = bill, parts = self.fittedParts, at = now, class = self:billClass(kind) }
      self.licenceBills[kind] = cache
    end
    return self:licenceProblem(cache.class, 'to buy this')
  end

  -- Why the rig the player drives cannot take a job, or nil.
  function c:jobLicenceProblem()
    if self:ownAircraft() then return self:pilotProblem(self.ownedParts.model, 'to take jobs in this aircraft') end
    return self:licenceProblem(self:rigClass(), 'to take jobs in this rig')
  end

  -- Whether a rig of class index rig counts toward the next licence, said on a bill: ' Its km count toward your
  -- Light Rigid licence.' or why not. Returns the text and whether it counts; '' at the top of the ladder.
  local function countLine(state, rig)
    local nextClass = M.nextOf(state.class)
    if not nextClass then return '', nil end
    if M.counts(state.class, rig) then return ' Its km count toward your ' .. nextClass.name .. ' licence.', true end
    return ' Its km won\'t count toward your ' .. nextClass.name .. ' licence: only a ' .. M.get(state.class).name
      .. ' rig does.', false
  end

  -- The line on the parts bill: the class the car is with the new parts, the licence held, and whether its km count.
  -- Returns the text, whether the parts take the car above the licence and whether its km count; nil without a parts
  -- bill or a licence.
  function c:partsLicenceLine()
    if self:ownAircraft() then return nil end
    local state = self:licence()
    local rig = state and self.pendingParts and self:billClass('parts') or nil
    if not rig then return nil end
    local r, h = M.CLASSES[rig], M.get(state.class)
    local over = rig > M.index(state.class)
    local more, counts = '', nil
    if not over then more, counts = countLine(state, rig) end
    return 'With these parts your car is ' .. r.name .. ' (' .. r.id .. '). Your licence: ' .. h.name .. ' (' .. h.id .. ').'
      .. (over and ' You need a ' .. r.name .. ' licence to pay for them.' or more), over, counts
  end

  -- The line on the car bill: the class of the car, the licence held, and whether its km count. Returns the text,
  -- whether the car is above the licence and whether its km count; nil without a car bill, a licence or a class.
  function c:carLicenceLine()
    if self.pendingCar and M.isAircraft(self.pendingCar.model) then
      if self:pilotHeld() then return 'This is an aircraft. You hold the Pilot licence it needs.', false end
      return self:pilotProblem(self.pendingCar.model, 'to buy it') .. ' Press Get my car back.', true
    end
    local state = self:licence()
    local rig = state and self.pendingCar and self:billClass('car') or nil
    if not rig then return nil end
    local r, h = M.CLASSES[rig], M.get(state.class)
    local over = rig > M.index(state.class)
    local more, counts = '', nil
    if not over then more, counts = countLine(state, rig) end
    return 'This is a ' .. r.name .. ' (' .. r.id .. '). Your licence: ' .. h.name .. ' (' .. h.id .. ').'
      .. (over and ' You need a ' .. r.name .. ' licence to buy it. Press Get my car back.' or more), over, counts
  end

  -- The line on the trailer bill: the class of the rig with the new trailer hitched, and whether its km count. Nil
  -- without a trailer bill or a licence, and when the trailer takes the rig above the licence (the bill says why).
  function c:trailerLicenceLine()
    local state = self:licence()
    local rig = state and self.pendingTrailer and self:billClass('trailer') or nil
    if not rig or rig > M.index(state.class) then return nil end
    local r = M.CLASSES[rig]
    local more, counts = countLine(state, rig)
    return 'With this trailer your rig is ' .. r.name .. ' (' .. r.id .. ').' .. more, counts
  end

  -- Second-hand cars: the class of each car for sale, from the game's weight for its config. Cargo boxes
  -- are not counted, so a car can only turn out bigger on its bill, which checks again. Kept per car.
  function c:usedOfferClass(offer)
    if type(offer) ~= 'table' or not offer.id then return nil end
    self.usedClasses = self.usedClasses or {}
    local known = self.usedClasses[offer.id]
    if known == nil then
      known = self:configClass(offer.model, offer.config) or false
      self.usedClasses[offer.id] = known
    end
    return known or nil
  end

  local function usedProblem(self, offer)
    return self:licenceProblem(self:usedOfferClass(offer), 'to buy this car')
  end

  local usedCarsView = c.usedCarsView
  if usedCarsView then
    c.usedCarsView = function(self)
      local view = usedCarsView(self)
      local state = self:licence()
      if type(view) ~= 'table' or not state or not self.usedOffers then return view end
      local _, offers = self:usedOffers()
      for slot, o in ipairs(view.offers or {}) do
        local offer = offers and offers[slot]
        local class = offer and self:usedOfferClass(offer)
        if class then
          local r = M.CLASSES[class]
          o.licence = { id = r.id, name = r.name, over = class > M.index(state.class) or nil }
          if o.licence.over then o.allowed = false end
        end
      end
      local h = M.get(state.class)
      view.licence = { id = h.id, name = h.name }
      return view
    end
  end
  local buyUsedCar = c.buyUsedCar
  if buyUsedCar then
    c.buyUsedCar = function(self, slot)
      local _, offers
      if self.usedOffers then _, offers = self:usedOffers() end
      local problem = offers and offers[slot] and usedProblem(self, offers[slot])
      if problem then
        self.carFeedback = problem
        return false
      end
      return buyUsedCar(self, slot)
    end
  end

  function c:licenceView()
    local state = self:licence()
    if not state then return nil end
    -- An aircraft has no truck class, so the card says nothing about the rig.
    local view = M.view(state, not self:ownAircraft() and self:rigClass() or nil)
    view.pilot = self:pilotHeld() or nil
    if view.ready then
      view.canBuy = self:canAfford(view.next.price)
      view.feedback = self.licenceFeedback
    end
    view.congrats = self.licenceCongrats
    -- Licence rules in the Car yard: every licence in order, its km and price, and what it lets the player drive.
    local h = M.index(state.class) or 1
    view.rules = {}
    for i, k in ipairs(M.CLASSES) do
      view.rules[i] = { id = k.id, name = k.name, km = k.km, price = k.price, covers = unlocks(k.id),
        held = i <= h or nil, mine = i == h or nil, next = i == h + 1 or nil }
    end
    local terrain = self:licenceTerrain(nil)
    if terrain > 1 then view.terrain = terrain end
    view.car, view.parts, view.trailer = self:billLicenceProblem('car'), self:billLicenceProblem('parts'), self:billLicenceProblem('trailer')
    local _
    view.partsLine, _, view.partsCounts = self:partsLicenceLine()
    view.carLine, _, view.carCounts = self:carLicenceLine()
    view.trailerLine, view.trailerCounts = self:trailerLicenceLine()
    if view.rig and view.rig.allowed and not view.rig.counts then view.lift = self:licenceLift() end
    if self.playerName then view.holder = self.playerName end
    return view
  end

  -- The locks. Each wraps the function another module added, so its own checks still run first.
  local function guard(name, kind, field)
    local original = c[name]
    if not original then return end
    c[name] = function(self, ...)
      local problem = self:billLicenceProblem(kind)
      if problem then
        self[field] = problem
        return false
      end
      return original(self, ...)
    end
  end
  local function allowed(name, kind)
    local original = c[name]
    if not original then return end
    c[name] = function(self, ...)
      return original(self, ...) and self:billLicenceProblem(kind) == nil
    end
  end
  guard('buyCar', 'car', 'carFeedback')
  allowed('buyCarAllowed', 'car')
  allowed('keepCarAllowed', 'car')
  guard('buyParts', 'parts', 'partsFeedback')
  allowed('buyPartsAllowed', 'parts')
  guard('buyPickedTrailer', 'trailer', 'trailerFeedback')
  allowed('buyPickedTrailerAllowed', 'trailer')

  -- Jobs: the board says why, and taking one is refused, in a rig above the licence.
  local takeProblem = c.takeProblem
  c.takeProblem = function(self, place)
    return takeProblem(self, place) or self:jobLicenceProblem()
  end
  for _, name in ipairs({ 'takeJob', 'takeFuelRun', 'takePowerRun' }) do
    local original = c[name]
    if original then
      c[name] = function(self, ...)
        local problem = self:jobLicenceProblem()
        if problem then
          self.tradeFeedback = problem
          return false
        end
        return original(self, ...)
      end
    end
  end

  -- Road trains: a second trailer needs Multi Combination, a third Road Train Master.
  local rigAddProblem = c.rigAddProblem
  if rigAddProblem then
    local function addProblem(self, index)
      local t = self.spareTrailers and self.spareTrailers[index]
      if not t or trailers.isDolly(t.model) then return nil end
      local units = hitched(self, true)
      units[#units + 1] = trailerUnit(self, t, nil, self.ownedParts)
      local rig = rigOf(self, self.ownedParts, units)
      return rig and self:licenceProblem(M.classify(rig), 'to tow this many trailers') or nil
    end
    c.rigAddProblem = function(self, index, delivery)
      return rigAddProblem(self, index, delivery) or addProblem(self, index)
    end
    local addToRig = c.addToRig
    c.addToRig = function(self, index, delivery)
      local problem = addProblem(self, index)
      if problem then
        self.trailerFeedback = problem
        return false
      end
      return addToRig(self, index, delivery)
    end
  end
end

return M
