-- Trailers: bought in the game's vehicle menu, like cars (vehiclePicked); FOR_SALE keeps the limits and
-- hitches of the trailers we tuned, which older builds sold on the Garage tab. The
-- player owns as many trailers as their trailer slots allow (3, 4 with a base or corp, 5 with the
-- bought slot; a dolly takes none): the one in use (self.trailer) and the others parked (self.spareTrailers, Your
-- trailers). The one in use is either out (spawned behind the car, hitched or not) or stored; a
-- stored trailer is at the base (its yard keeps all of them) or at the depot.
-- At the base (within its radius) a trailer parks and comes out for free, and Swap parks the one
-- out and hitches a parked one. Away from the base a haulier takes it there or brings it
-- out for HAUL_FEE plus HAUL_PER_KM a km from the base; the depot, for players without a base or
-- with its spot taken, costs DEPOT_FEE each way. While it is hitched its cargo space adds to the
-- car's, and a job is split between the trailer and the car. Storing it with part of a job in it loses
-- the whole job and costs the abandon fee. A stored trailer keeps the damage it had, which Repair
-- trailer mends (at half price at the base, as for cars) and a sale takes off its price. Sell
-- (stored only) pays SELL_SHARE of what was paid.
-- The maths at the top needs no game; attach(c) adds the controller's side, which reaches the game
-- only through the garage (spawn, remove, read containers) and the cargo weight.
local pricing = require('earthFreight/pricing')
local cargo = require('earthFreight/cargo')
local jobs = require('earthFreight/jobs')
local goods = require('earthFreight/goods')
local location = require('earthFreight/location')
local M = {}
local depotFleet = require('earthFreight/depotFleet')
local depotLayout = require('earthFreight/depotLayout')

-- Persistence needs this module first, so it is looked up when a trailer's parts are bought.
local function persistence() return require('earthFreight/persistence') end

-- One-line settings. Tune these after testing in game.
-- Selling a trailer pays this share of what was paid for it, less the repair it needs.
M.SELL_SHARE = 0.75
-- A trailer's parcel space: BeamNG's parcel slots, each taking this many kg, as Cargo box XL does.
M.PARCEL_KG_PER_SLOT = 20
-- Trailer slots, kept apart from car slots: START_SLOTS to start, BASE_SLOTS with a base or corp,
-- and one more (BOUGHT_SLOTS) bought for SLOT_PRICE with a base or corp. A dolly takes none.
M.START_SLOTS, M.BASE_SLOTS, M.BOUGHT_SLOTS = 3, 4, 5
M.SLOT_PRICE = 100000
-- A road train: the lead trailer behind the truck, then at most this many vehicles behind it (a
-- dolly and a second trailer, or for a B-double a second trailer on the lead's own fifth wheel).
M.TRAIN_BEHIND = 2
M.PARKED_RECORD_LIMIT = 8
-- How often, in seconds, the controller checks the trailer is still in the world and reads its damage.
M.CHECK_SECONDS = 1
-- Recover rig (Route tab): how long after one press before the next works.
M.RECOVER_COOLDOWN_SECONDS = 30
-- After Recover rig moves the truck, for this long its jump back to the road is not a teleport.
M.RECOVER_GRACE_SECONDS = 15
-- How long a trailer has to spawn after Buy or Bring out before it counts as failed.
M.SPAWN_SECONDS = 5
-- After the mod respawns the trailer, for this long a player the game put in it is put back in their car.
M.RETURN_DRIVER_SECONDS = 10
-- Settling, as for the car (workshop.SETTLE_SECONDS): a trailer put in the world drops onto its
-- legs, and the hitch jolts it as it couples. Damage it picks up while it settles is not billed.
-- From coming out (or a respawn) until it first hitches, up to HITCH_GRACE_SECONDS, it is settling;
-- each time it hitches it settles for SETTLE_SECONDS more.
M.SETTLE_SECONDS = 4
M.HITCH_GRACE_SECONDS = 90
-- A trailer that is bent more than this while it settles (a hard drop, or bouncing on the hitch)
-- is mended where it stands, so a bent coupler cannot stop it hitching; at most MENDS times each
-- time it comes out.
M.MEND_DAMAGE = 500
M.MENDS = 2
-- A haulier taking the trailer to the base, or bringing it out from there, away from the base: a
-- flat fee plus a little per km between the player and the base (the same as Shipping).
M.HAUL_FEE, M.HAUL_PER_KM = 100, 0.02
-- Storing a trailer at the depot, or bringing it out from there, anywhere.
M.DEPOT_FEE = 250
-- Driving the car this many metres with a trailer parts bill open puts the paid parts back, as
-- for a car's parts (workshop.UNPAID_PARTS_DRIVE_LIMIT).
M.UNPAID_PARTS_DRIVE_LIMIT = 25
-- What a haulier charges for this many metres between the player and the base.
function M.haulFee(metres)
  return M.HAUL_FEE + math.floor(math.max(0, metres or 0) / 1000 * M.HAUL_PER_KM + 0.5)
end

local dollars = pricing.dollars

-- What a parts bill charges for, so the same bill priced again does not pop up twice.
function M.billKey(bill)
  local names = {}
  for _, part in ipairs(bill.added) do names[#names + 1] = '+' .. part.name end
  for _, part in ipairs(bill.removed) do names[#names + 1] = '-' .. part.name end
  return table.concat(names, '|') .. '=' .. bill.cost
end

-- The trailers for sale, cheapest first on the card. Each is a model/config key (our own empty
-- setups in the mod's vehicles folder, with a .pc, info json whose Value is the price, and picture,
-- or a vanilla tanker whose tank is already empty), the name the card shows, the cargo fitted
-- (fit: Boxes or Tanks, or nil when the tank is part of the trailer), the hitch it needs, what it
-- holds (room) and maxKg: the most a job puts on it, BeamNG's own payload for that trailer (its
-- heaviest loaded setup less the empty one), so 32 XL boxes don't take 80 t. The trailer fills
-- first, up to maxKg, and the rest goes in the car. Prices are the game's own for the empty trailer.
M.FOR_SALE = {
  { id = 'boxutility/earth_freight_trailer_boxes', name = 'Box utility trailer', fit = 'Boxes', hitch = 'ball', room = '2 XL boxes', maxKg = 600 },
  { id = 'boxutility/earth_freight_trailer_fluid', name = 'Box utility trailer', fit = 'Tanks', hitch = 'ball', room = '2 XL tanks', maxKg = 600 },
  { id = 'boxutility_large/earth_freight_large_boxes', name = 'Large box utility trailer', fit = 'Boxes', hitch = 'ball', room = '3 XL boxes', maxKg = 800 },
  { id = 'tiltdeck/earth_freight_22ft_boxes', name = 'Tilt deck 22 ft', fit = 'Boxes', hitch = 'ball', room = '4 XL boxes', maxKg = 2900 },
  { id = 'tiltdeck/earth_freight_30ft_boxes', name = 'Tilt deck 30 ft', fit = 'Boxes', hitch = 'ball', room = '7 XL boxes', maxKg = 3800 },
  { id = 'cargotrailer/earth_freight_enclosed_boxes', name = 'Enclosed cargo trailer', fit = 'Boxes', hitch = 'ball', room = '4 XL boxes', maxKg = 2100 },
  { id = 'tiltdeck/earth_freight_40ft_boxes', name = 'Tilt deck 40 ft', fit = 'Boxes', hitch = 'ball', room = '9 XL boxes', maxKg = 7000 },
  { id = 'tiltdeck/earth_freight_30ft_gooseneck_boxes', name = 'Tilt deck 30 ft gooseneck', fit = 'Boxes', hitch = 'gooseneck', room = '7 XL boxes', maxKg = 5600 },
  { id = 'tiltdeck/earth_freight_40ft_gooseneck_boxes', name = 'Tilt deck 40 ft gooseneck', fit = 'Boxes', hitch = 'gooseneck', room = '9 XL boxes', maxKg = 9600 },
  { id = 'tanker/empty_short', name = 'Short tanker', hitch = 'fifthwheel', tankLitres = 17700, maxKg = 17700 },
  { id = 'tanker/empty', name = 'Long tanker', hitch = 'fifthwheel', tankLitres = 34000, maxKg = 34000 },
  { id = 'flatbed/earth_freight_28ft_boxes', name = 'Flatbed 28 ft', fit = 'Boxes', hitch = 'fifthwheel', room = '10 XL boxes', maxKg = 8400 },
  { id = 'dryvan/earth_freight_28ft_boxes', name = 'Dry van 28 ft', fit = 'Boxes', hitch = 'fifthwheel', room = '8 XL boxes', maxKg = 9600 },
  { id = 'flatbed/earth_freight_53ft_boxes', name = 'Flatbed 53 ft', fit = 'Boxes', hitch = 'fifthwheel', room = '32 XL boxes', maxKg = 19700 },
  { id = 'dryvan/earth_freight_53ft_boxes', name = 'Dry van 53 ft', fit = 'Boxes', hitch = 'fifthwheel', room = '32 XL boxes', maxKg = 22400 },
  -- The game's EU tankers are drawbar trailers (a turntable front axle and an A-frame with a towing
  -- eye), not semi trailers: they hitch to a rigid truck's pintle hook or towing jaw, never a fifth wheel.
  { id = 'eu_trailers/tanker2a', name = 'EU tanker, 2 axle', hitch = 'pintle', tankLitres = 16800, maxKg = 16800 },
  { id = 'eu_trailers/tanker3a', name = 'EU tanker, 3 axle', hitch = 'pintle', tankLitres = 22500, maxKg = 22500 },
}
local forSale = {}
for _, entry in ipairs(M.FOR_SALE) do forSale[entry.id] = entry end

-- What each hitch is called on a card.
M.HITCHES = { ball = 'ball hitch', gooseneck = 'gooseneck hitch', fifthwheel = 'fifth wheel', pintle = 'drawbar hitch' }

-- Words in a part's name that mean a drawbar hitch: a pintle hook or a towing jaw on a rigid truck.
local DRAWBAR_WORDS = { 'pintle', 'drawbar', 'drawbeam', 'towing_jaw', 'tow_jaw', 'ringfeder' }

-- The hitches a car has, from its fitted parts (a parts snapshot): a set of ball, gooseneck,
-- fifthwheel, pintle (drawbar). Read from the part names, so a car with an oddly named hitch may show none.
function M.hitches(snapshot)
  local found = {}
  for _, part in pairs(type(snapshot) == 'table' and type(snapshot.parts) == 'table' and snapshot.parts or {}) do
    local text = type(part) == 'string' and part:lower() or ''
    local drawbar = false
    for _, word in ipairs(DRAWBAR_WORDS) do
      if text:find(word, 1, true) then drawbar = true; break end
    end
    if text:find('fifthwheel', 1, true) or text:find('fifth_wheel', 1, true) then found.fifthwheel = true
    elseif text:find('gooseneck', 1, true) then found.gooseneck = true
    elseif drawbar then found.pintle = true
    elseif text:find('hitch', 1, true) then found.ball = true end
  end
  return found
end

-- The most a job puts on a trailer, from the list, by its model and .pc path; nil when not listed.
function M.limitOf(model, config)
  -- An older save's trailer with parts fitted kept its whole config, which still names its .pc.
  if type(config) == 'table' then config = config.partConfigFilename end
  if type(model) ~= 'string' or type(config) ~= 'string' then return nil end
  local key = config:match('([^/\\]+)%.pc$')
  local entry = key and forSale[model .. '/' .. key]
  return entry and entry.maxKg or nil
end

-- Whether a config from the game's list is one of the trailers for sale, with a price.
function M.sellable(info)
  if type(info) ~= 'table' or type(info.model) ~= 'string' or type(info.key) ~= 'string' then return false end
  if not forSale[info.model .. '/' .. info.key] then return false end
  local value = tonumber(info.value)
  return value ~= nil and value == value and value > 0 and value ~= math.huge
end

-- What a trailer holds, for the HUD: its room, or a tanker's tank in the player's BeamNG volume unit.
local function roomText(offer)
  return offer.tankLitres and (require('earthFreight/measurements').litres(offer.tankLitres) .. ' tank') or offer.room
end

-- Every trailer for sale, cheapest first, then in list order:
-- { model, key, config, name, fit, hitch, room (or tankLitres, a tanker's), maxKg, preview, price }.
function M.catalogue(list)
  local out, order = {}, {}
  for i, entry in ipairs(M.FOR_SALE) do order[entry.id] = i end
  for _, info in ipairs(list or {}) do
    if M.sellable(info) then
      local entry = forSale[info.model .. '/' .. info.key]
      out[#out + 1] = { model = info.model, key = info.key, config = info.config, name = entry.name, fit = entry.fit,
        hitch = entry.hitch, room = entry.room, tankLitres = entry.tankLitres, maxKg = entry.maxKg, preview = info.preview,
        price = math.floor(tonumber(info.value) + 0.5), order = order[entry.id] }
    end
  end
  table.sort(out, function(a, b)
    if a.price ~= b.price then return a.price < b.price end
    return a.order < b.order
  end)
  return out
end

-- The name a bought trailer goes by: its card's name, with what is fitted.
function M.offerName(offer)
  return offer.fit and (offer.name .. ' with ' .. offer.fit:lower()) or offer.name
end

-- What a trailer sells for: SELL_SHARE of what was paid, less the repair it needs, never below $0.
function M.salePrice(paid, repair)
  return math.max(0, math.floor((paid or 0) * M.SELL_SHARE + 0.5) - (repair or 0))
end

-- A trailer's cargo space from its containers (garage:cargoStorage): { slots, kg, litres, tankKg }.
function M.space(storage)
  local slots, litres = 0, 0
  for _, c in ipairs(type(storage) == 'table' and storage or {}) do
    if c.kind == 'parcel' then slots = slots + math.floor(c.capacity)
    elseif c.kind == 'fluid' then litres = litres + math.floor(c.capacity) end
  end
  return { slots = slots, kg = slots * M.PARCEL_KG_PER_SLOT, litres = litres, tankKg = litres }
end

-- A trailer's space from its containers, or, when they give none, from the cargo boxes and fluid
-- tanks fitted to it, as for a car (a parts snapshot; a trailer has no boot). With maxKg, no job
-- puts more than that many kg on it, however much room its boxes or tank have. The game's own
-- tankers (Randolph tanker, EU tankers) have no container: their tank is the Load Volume setting
-- (loadVolume, from garage:loadVolume), which holds up to its max in litres. Such a tank carries
-- what it was built for, as the tankers once sold on the Garage tab did, so the axle limit in
-- maxKg does not cut it down.
function M.spaceWith(storage, snapshot, maxKg, loadVolume)
  local space = M.space(storage)
  if snapshot then
    local fitted = cargo.capacity(snapshot)
    if space.slots == 0 and not fitted.boot then space.slots, space.kg = fitted.slots, fitted.kg end
    if space.litres == 0 and fitted.litres > 0 then space.litres, space.tankKg = fitted.litres, fitted.tankKg end
  end
  local tankMax = type(loadVolume) == 'table' and tonumber(loadVolume.max) or nil
  local builtIn = space.litres == 0 and tankMax and tankMax == tankMax and tankMax > 0 and tankMax < 1e6
  if builtIn then space.litres, space.tankKg = math.floor(tankMax), math.floor(tankMax) end
  if type(maxKg) == 'number' and maxKg > 0 then
    space.kg, space.maxKg = math.min(space.kg, maxKg), maxKg
    if not builtIn then space.tankKg = math.min(space.tankKg, maxKg) end
  end
  return space
end

-- How much of a good fits a hitched trailer and the car, each filled to its own room: units,
-- slots and kg in all, and how many of the units fit the trailer (a full load).
function M.fits(carSpace, trailerSpace, good)
  local inTrailer = trailerSpace and cargo.fits(trailerSpace, good) or 0
  local inCar = cargo.fits(carSpace, good)
  local units = inTrailer + inCar
  return units, units * good.slots, units * good.kg, inTrailer
end

-- How a load of units is split between the car and the trailer, when a full load is fullUnits of
-- which fullTrailer go in the trailer: each gets the same share of its own room, so a part load
-- never leaves the trailer heavy behind an empty car, and the car never carries more than it does
-- on a full load. Returns the units in the trailer.
function M.split(units, fullUnits, fullTrailer)
  units, fullUnits, fullTrailer = units or 0, fullUnits or 0, fullTrailer or 0
  if units <= 0 or fullTrailer <= 0 or fullUnits <= 0 then return 0 end
  if units >= fullUnits then return math.min(fullTrailer, units) end
  local inCar = fullUnits - fullTrailer
  local trailer = math.floor(units * fullTrailer / fullUnits + 0.5)
  trailer = math.max(trailer, units - inCar)
  return math.max(0, math.min(trailer, fullTrailer, units))
end

-- The share of the trailer's load that rests on the hitch, by the hitch it uses: the load sits
-- just ahead of the axles, close to the 60/40 rule (60% ahead of the axles, 40% behind). Too
-- little weight on the hitch makes a trailer sway and jackknife; too much lifts the car's front.
-- A drawbar trailer has none: its own front axle carries its front, so its load is spread evenly.
M.HITCH_SHARE = { ball = 0.12, gooseneck = 0.2, fifthwheel = 0.2, pintle = nil }

-- The hitch a trailer for sale uses, by its model and .pc path; nil when not listed.
function M.hitchOf(model, config)
  if type(config) == 'table' then config = config.partConfigFilename end
  if type(model) ~= 'string' or type(config) ~= 'string' then return nil end
  local key = config:match('([^/\\]+)%.pc$')
  local entry = key and forSale[model .. '/' .. key]
  return entry and entry.hitch or nil
end

local function finite(n) return type(n) == 'number' and n == n and n ~= math.huge and n ~= -math.huge end

-- Buying a trailer from the game's vehicle menu. Picking one replaces the vehicle the player is
-- in, so the truck is put back where it stood and the trailer comes out behind it with a trailer
-- bill: Buy keeps it, Undo (or driving off) takes it away. Its price is its config's Value (a flat
-- DEFAULT_PRICE when it has none), less any load it was sold with, which comes off. No job puts
-- more on it than AXLE_KG for each axle, unless the list above sets its limit.
M.DEFAULT_PRICE = 5000
M.AXLE_KG = 8000
-- How long the parts check waits for the truck to come back before it tries again.
M.TRUCK_BACK_SECONDS = 10
-- A load a trailer config comes with (logs, steel coils, quarry blocks) sits in a slot whose path
-- says load or cargo, or is named for one of these. Cargo boxes and tanks are never a load.
M.LOAD_WORDS = { 'log', 'coil', 'quarry', 'block', 'boulder', 'rock', 'gravel', 'lumber', 'plank', 'pipe', 'brick',
  'pallet', 'crate', 'container', 'barrel' }

-- What the game's vehicle menu pick is, by the model's Type: 'trailer' for a trailer or a dolly,
-- 'prop' for something that is not a vehicle to buy, nil for a car or truck.
function M.pickKind(kind, model)
  local name = type(model) == 'string' and model:lower() or ''
  if kind == 'Trailer' or name:find('dolly', 1, true) then return 'trailer' end
  if kind == 'Prop' then return 'prop' end
  return nil
end

-- Whether a model is a converter dolly, which links a second trailer and takes no trailer slot.
function M.isDolly(model)
  return type(model) == 'string' and model:lower():find('dolly', 1, true) ~= nil
end

-- Whether the part in this slot of a trailer is a load it was sold with.
function M.isLoad(slot, part, name)
  if type(part) ~= 'string' or part == '' then return false end
  if cargo.box(part, name) or cargo.tank(part, name) then return false end
  local text = (part .. ' ' .. (type(name) == 'string' and name or '')):lower()
  local path = type(slot) == 'string' and slot:lower() or ''
  -- Only a part in a load or cargo slot: a coupler or a logo is never a load.
  if not (path:find('load', 1, true) or path:find('cargo', 1, true)) then return false end
  for _, word in ipairs(M.LOAD_WORDS) do
    if text:find(word, 1, true) then return true end
  end
  return false
end

-- A trailer's config with the load it was sold with taken off: the slots of loads emptied, in the
-- parts tree and the older parts list. Returns the new config (a copy) and the loads taken off, as
-- { slot, part }; the config is nil when there was none to take off.
function M.withoutLoads(snapshot)
  local loads = {}
  if type(snapshot) ~= 'table' or type(snapshot.parts) ~= 'table' then return nil, loads end
  local names = type(snapshot.names) == 'table' and snapshot.names or {}
  local paths = {}
  for slot, part in pairs(snapshot.parts) do
    if M.isLoad(slot, part, names[part]) then
      loads[#loads + 1] = { slot = slot, part = part }
      paths[slot] = true
    end
  end
  table.sort(loads, function(a, b) return a.slot < b.slot end)
  if #loads == 0 or type(snapshot.config) ~= 'table' then return nil, loads end
  local function copy(value, depth)
    if type(value) ~= 'table' or depth > 64 then return value end
    local out = {}
    for k, v in pairs(value) do out[k] = copy(v, depth + 1) end
    return out
  end
  local config = copy(snapshot.config, 1)
  local function empty(node, depth)
    if type(node) ~= 'table' or depth > 64 then return end
    local path = tostring(node.path or node.id or '')
    if paths[path] then node.chosenPartName, node.children = '', nil; return end
    if type(node.children) == 'table' then for _, child in pairs(node.children) do empty(child, depth + 1) end end
  end
  empty(config.partsTree, 1)
  if type(config.parts) == 'table' then
    local slots = type(snapshot.slots) == 'table' and snapshot.slots or {}
    for _, load in ipairs(loads) do
      local slot = slots[load.slot]
      if slot and config.parts[slot] ~= nil then config.parts[slot] = '' end
      for key, part in pairs(config.parts) do if part == load.part then config.parts[key] = '' end end
    end
  end
  return config, loads
end

-- What a picked trailer costs: its config's Value, or DEFAULT_PRICE when it has none (or $0), less
-- the price of the loads taken off it; never below a quarter of its Value.
function M.pickPrice(value, snapshot, loads)
  value = tonumber(value)
  if not value or value ~= value or value <= 0 or value == math.huge then return M.DEFAULT_PRICE end
  local off = 0
  local values = type(snapshot) == 'table' and type(snapshot.values) == 'table' and snapshot.values or {}
  for _, load in ipairs(loads or {}) do off = off + (tonumber(values[load.part]) or 0) end
  return math.floor(math.max(value - off, value * 0.25) + 0.5)
end

-- The most a job puts on a trailer: the list's own limit for one we tuned, else AXLE_KG an axle
-- (one axle when the count is not known).
function M.limitFor(model, config, axles)
  local listed = M.limitOf(model, config)
  if listed then return listed end
  axles = tonumber(axles)
  if not axles or axles ~= axles or axles < 1 then axles = 1 end
  return math.floor(axles) * M.AXLE_KG
end

-- Every trailer a controller owns: the one in use first, then the parked ones.
function M.allTrailers(self)
  local list = {}
  if self.trailer then list[1] = self.trailer end
  -- The road train behind it, out or coming back.
  for _, el in ipairs(self.train or {}) do list[#list + 1] = el.t end
  for _, t in ipairs(self.trainComing or {}) do list[#list + 1] = t end
  for _, t in ipairs(self.spareTrailers or {}) do list[#list + 1] = t end
  return list
end

function M.attach(c)
  -- The controller keeps:
  --   self.trailer: the trailer owned, as saved: { model, config, name, paid, damage, stored }
  --   self.trailerOut: { id, at, spawned, hitched, damage, space } while it is in the world, and
  --     while it settles: settleUntil, settleFrom, settleCarried, baseline, awaitingHitch, mends
  --   self.foreignTrailer: the id of a trailer the player towed that is not theirs
  --   self.trailerReturning: true while a trailer that fell out of the world (or came off for Recover
  --     rig) waits to come back behind the car, with its load, once the car stands still

  -- The trailers for sale, read once.
  function c:trailerCatalogue()
    if not self.trailerList and self.garage and self.garage.configs then
      local list = M.catalogue(self.garage:configs())
      if #list > 0 then self.trailerList = list end
      return list
    end
    return self.trailerList or {}
  end

  -- The most a job puts on the trailer owned, or nil for no limit (a trailer no longer for sale).
  function c:trailerLimit()
    local t = self.trailer
    if not t then return nil end
    return t.maxKg or M.limitOf(t.model, t.config)
  end

  -- What the trailers owned are worth for wealth: what was paid for them and their parts.
  function c:trailerWorth()
    local worth = 0
    for _, t in ipairs(M.allTrailers(self)) do worth = worth + (t.paid or 0) end
    return worth
  end

  local allTrailers = M.allTrailers

  -- Where a stored trailer goes when it is not the player's choice (a teleport, or lost): the
  -- base when there is one, else the depot.
  local function fallbackPlace(self)
    return self:trailerSpotFree() and 'base' or 'depot'
  end

  -- Whether a trailer can be parked at the base: there is one, and its yard keeps every trailer owned.
  function c:trailerSpotFree()
    return self:homeSpot() ~= nil
  end

  -- What moving a trailer to (or from) a place costs now: free at the base when the player is
  -- there, the haulier's fee by distance away from it, the depot's fee at the depot.
  function c:trailerMoveFee(place)
    if place == 'depot' then return M.DEPOT_FEE end
    if self:atHome() then return 0 end
    return M.haulFee(self:homeDistance())
  end

  -- How many trailers the player may own: their own trailer slots, not their car slots.
  function c:trailersAllowed()
    if not self:homeSpot() then return M.START_SLOTS end
    return self.extraTrailerSlot and M.BOUGHT_SLOTS or M.BASE_SLOTS
  end

  -- How many trailers the player owns; a dolly takes no slot.
  function c:trailerCount()
    local count = 0
    for _, t in ipairs(M.allTrailers(self)) do if not M.isDolly(t.model) then count = count + 1 end end
    return count
  end

  -- Why Buy a 5th trailer slot cannot be pressed now, or nil.
  function c:trailerSlotProblem()
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived then return 'Trailers are unavailable right now.' end
    if self.extraTrailerSlot then return 'You already bought it.' end
    if not self:homeSpot() then return 'Buy or join a base first.' end
    if not self:canAfford(M.SLOT_PRICE) then
      return 'Not enough money. You need ' .. dollars(M.SLOT_PRICE - self.profile.progression.balance) .. ' more.'
    end
    return nil
  end

  -- Buys the 5th trailer slot for SLOT_PRICE.
  function c:buyTrailerSlot()
    local problem = self:trailerSlotProblem()
    if problem then
      self.trailerFeedback = problem
      return false
    end
    if not self:spend(M.SLOT_PRICE, 'trailer_slot') then return false end
    self.extraTrailerSlot = true
    self.trailerFeedback = 'Bought a ' .. M.BOUGHT_SLOTS .. 'th trailer slot for ' .. dollars(M.SLOT_PRICE) .. '.'
    self.diag:event('trailer_slot_bought', tostring(M.SLOT_PRICE))
    self:autoSaveSoon('buying a trailer slot')
    return true
  end

  -- A trailer stored before trailers had a place (the garage that went everywhere) is at the base
  -- when it has room, else the depot. Called after loading.
  function c:placeStoredTrailers()
    for _, t in ipairs(allTrailers(self)) do
      if t.stored and t.at == nil then t.at = fallbackPlace(self) end
    end
  end

  -- The space of the trailers hitched one behind another, from the truck back: the lead trailer
  -- while it is out and hitched, plus each trailer of the road train behind it that is hitched all
  -- the way to it. Nil when the lead is not hitched.
  function c:trailerSpace()
    local out = self.trailerOut
    if not out or not out.hitched then return nil end
    local train = self.train or {}
    if #train == 0 then return out.space end
    local total = { slots = 0, kg = 0, litres = 0, tankKg = 0 }
    local function add(space)
      if not space then return end
      total.slots, total.kg = total.slots + (space.slots or 0), total.kg + (space.kg or 0)
      total.litres, total.tankKg = total.litres + (space.litres or 0), total.tankKg + (space.tankKg or 0)
      if space.maxKg then total.maxKg = (total.maxKg or 0) + space.maxKg end
    end
    add(out.space)
    for _, el in ipairs(train) do
      if not el.out.hitched then break end
      add(el.out.space)
    end
    return total
  end

  -- The repair the trailer needs: what it had when stored or saved, plus what it has now.
  function c:trailerDamage()
    local t = self.trailer
    if not t then return 0 end
    local now = self.trailerOut and self.trailerOut.damage or 0
    return (t.damage or 0) + now
  end

  function c:trailerRepairCost()
    local t = self.trailer
    if t and self.policyActive and self:policyActive() then return self:policyCost('tow:'..tostring(t.assetId),self:trailerDamage(),t.paid) end
    return t and pricing.repairCost(self:trailerDamage(), t.paid) or 0
  end

  -- Why Bring out or a trailer purchase cannot happen now, or nil.
  function c:trailerProblem(parking)
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived or not self.garage then
      return 'Trailers are unavailable right now.'
    end
    if self.hire then return self:awayText() end
    if self.onFoot and not (parking and self.ownedParts and self.footCarId == self.ownedParts.id) then return 'Get back in your car first.' end
    if self.stranded then return 'You teleported without paying for a relocation. Pay in the pop-up, or go back first.' end
    if self.booking then return 'Teleport to your relocation booking, or cancel it, first.' end
    if self.pendingCar or self.pendingParts or self.pendingTrailerParts or self.pendingTrailer then return 'Pay for or undo the bill above first.' end
    local vehicle = self.lastSample and self.lastSample.valid and self.lastSample.vehicle
    if not self.ownedParts or not vehicle or (vehicle.id ~= self.ownedParts.id and not (parking and self.onFoot)) then
      return 'Get in your own car first.'
    end
    if self.trailerOut and not self.trailerOut.spawned then return 'Bringing the trailer out...' end
    if not parking and not self.odometer:stopped() then return 'Stop the car first.' end
    return nil
  end

  function c:openTrailers(open)
    self.trailersOpen = open == true
    self.trailerFeedback, self.sellArmed, self.storeArmed, self.spareSellArmed = nil, false, false, nil
  end

  local function takeDepotTrailer(self, record)
    local id, why = self:depotRepresentation(record, true)
    if not id then return nil, why end
    local row = self:depotAssetByObject(id)
    if row and next(row.coupled) then return nil, 'This trailer is already physically connected. Check the depot action on the dash.' end
    if not self.garage:enableDepotAsset(id, true) then return nil, 'Could not activate the parked trailer.' end
    if self:dropDepotAsset(record, true) then
      self:guideDepotBay(record.parking.bay, record.parking.id)
      return id
    end
    self.garage:enableDepotAsset(id, false)
  end

  local function activateLead(self, t, id, attached)
    self.trailerOut = { id = id, at = self.clock, spawned = true, hitched = attached == true, damage = 0,
      awaitingHitch = not attached or nil }
    self:settleTrailer(self.trailerOut, attached and M.SETTLE_SECONDS or M.HITCH_GRACE_SECONDS)
    t.stored, t.at = false, nil
    self:readTrailerSpace()
    self.appliedWeight = nil
    self.diag:event('trailer_out', t.model .. ' #' .. tostring(id))
  end

  -- Puts the owned trailer behind the car. Returns true once the game spawned it.
  local function depotSpawnCheck(c)
    if c.insideDepotRigHold then
      return function(id) c:checkDepotSpawnHeight(id, true) end
    end
  end

  function c:spawnTrailer(delivery)
    local t = self.trailer
    if not t or not self.garage.spawnTrailer then return false end
    local inside = not delivery and t.stored and t.parking and self:insideFleetDepot()
    local id, why, detail
    if inside then
      id, why = takeDepotTrailer(self, t)
    elseif self:dropDepotAsset(t, false, nil, delivery) then
      self.trailerSpawning = true
      id, why, detail = self.garage:spawnTrailer(t.model, t.config, nil, depotSpawnCheck(self))
      self.trailerSpawning = nil
    end
    if not id then
      self.diag:event('trailer_spawn_failed', tostring(why) .. (detail and (': ' .. detail) or ''), 'E')
      return false, why
    end
    activateLead(self, t, id, false)
    return true
  end

  -- Reads the trailer's cargo space from its containers and fitted parts.
  function c:readTrailerSpace(snapshot)
    local out = self.trailerOut
    if not out then return end
    if not snapshot and self.garage.parts then snapshot = self.garage:parts(out.id) end
    out.space = M.spaceWith(self.garage.cargoStorage and self.garage:cargoStorage(out.id) or {}, snapshot, self:trailerLimit(),
      self.garage.loadVolume and self.garage:loadVolume(out.id) or nil)
    self.appliedWeight = nil
  end

  -- Starts (or extends) the trailer's settling for seconds (SETTLE_SECONDS by default). With keep
  -- (it hitched), the damage billed now stays as it is; without (it came out or respawned), it
  -- starts from none, as the game shows a new trailer.
  function c:settleTrailer(out, seconds, keep)
    local now = self.clock or 0
    local untilAt = now + (seconds or M.SETTLE_SECONDS)
    out.settleUntil = math.max(untilAt, out.settleUntil or untilAt)
    out.settleFrom = now
    out.settleCarried = keep and (out.damage or 0) or 0
  end

  -- Puts the game's damage reading of the trailer into out.damage. While it settles, the damage
  -- on top of what it carried in is taken as how it stands (out.baseline), not as damage.
  function c:readTrailerDamage(out, raw)
    if not finite(raw) then return end
    if out.settleUntil and (self.clock or 0) < out.settleUntil then
      out.baseline = math.max(0, raw - (out.settleCarried or 0))
    end
    out.damage = math.max(0, raw - (out.baseline or 0))
  end

  -- A trailer bent while settling (dropped hard, or bounced on the hitch) can have a bent coupler
  -- that will not hold, and it bounces on the hitch picking up more damage. Once it has settled
  -- (or, while waiting to hitch, once it has dropped onto its legs) and the car is standing still,
  -- it is mended where it stands, for free, and asked to hitch again. Returns true once mended.
  function c:mendTrailer(out)
    local t = self.trailer
    if not t or not out or (out.baseline or 0) <= M.MEND_DAMAGE or (out.mends or 0) >= M.MENDS then return false end
    local now = self.clock or 0
    local settled = out.settleUntil == nil or now >= out.settleUntil
    if not settled and not (out.awaitingHitch and now - (out.settleFrom or now) >= M.SETTLE_SECONDS) then return false end
    if self.hire or self.onFoot or not self.garage.repair then return false end
    if self.odometer and self.odometer.stopped and not self.odometer:stopped() then return false end
    out.mends = (out.mends or 0) + 1
    -- What it is billed for stays owed; the respawn keeps its parts and its load's setting.
    t.damage = self:trailerDamage()
    if t.damage <= 0 then t.damage = nil end
    out.damage = 0
    local ok, why, detail = self.garage:repair(nil, out.id)
    if not ok then
      self.diag:event('trailer_mend_failed', tostring(why) .. (detail and (': ' .. detail) or ''), 'W')
      return false
    end
    self.diag:event('trailer_mended', string.format('#%s %.0f damage', tostring(out.id), out.baseline or 0))
    out.baseline = nil
    self:settleTrailer(out, out.awaitingHitch and M.HITCH_GRACE_SECONDS or M.SETTLE_SECONDS)
    out.returnDriverUntil = now + M.RETURN_DRIVER_SECONDS
    if self.ownedParts and self.garage.enter then self.garage:enter(self.ownedParts.id) end
    if self.garage.hitch then self.garage:hitch(out.id) end
    return true
  end

  -- Trailer parts are changed in the game's own parts menu (the player switches into the trailer),
  -- which respawns it. After any respawn we did not ask for, its parts are compared with the ones
  -- paid for, and a change opens a trailer parts bill, priced like a car's (pricing.partsDiff):
  -- Pay keeps the parts, Undo (or driving off without paying) puts the paid ones back. However many
  -- boxes are fitted, no job puts more on it than its own weight limit (trailerLimit).
  local function sameParts(a, b)
    for slot, part in pairs(a) do if b[slot] ~= part then return false end end
    for slot, part in pairs(b) do if a[slot] ~= part then return false end end
    return true
  end

  -- After a respawn of the trailer: one the mod did not ask for to fill its Load Volume (the
  -- game's Vehicle Config, or a part change) can leave that setting at another amount, so
  -- it is asked for again, and the load's weight is put back on.
  -- A respawn leaves it as new: the damage it was billed for stays owed, and it settles again.
  local function trailerRespawned(self, out)
    if out.loadVolumeRespawn then out.loadVolumeRespawn = nil else out.loadVolumeAsked = nil end
    local t = self.trailer
    if t and (out.damage or 0) > 0 then
      t.damage = self:trailerDamage()
      if t.damage <= 0 then t.damage = nil end
    end
    out.damage, out.baseline = 0, nil
    self:settleTrailer(out)
    if self.load then self:applyWeight(true) end
  end

  -- What a bill's parts change the trailer's worth by: each part fitted at its price, less the
  -- price of each part taken off (not its trade-in), as a car's parts count toward its worth.
  local function worthChange(bill)
    local change = 0
    for _, part in ipairs(bill.added) do change = change + part.price end
    for _, part in ipairs(bill.removed) do change = change - part.price end
    return change
  end

  -- The trailer's position for the drive-off check: the car's, as it is the car that drives off.
  local function billPosition(self)
    return self.lastSample and self.lastSample.valid and location.copy(self.lastSample) or nil
  end

  -- Opens, updates or closes the trailer parts bill for the parts fitted now (a parts snapshot).
  local function quoteTrailerParts(self, out, snapshot)
    local diff = pricing.partsDiff(out.paid, snapshot)
    local previous = self.pendingTrailerParts
    if not diff then
      if previous then
        self.pendingTrailerParts = nil
        self.trailerFeedback = 'Trailer part changes undone. Nothing to pay.'
        if not out.undoing then self:toast('info', 'Trailer parts bill', 'Trailer part changes undone. Nothing to pay.') end
      end
      return
    end
    self.pendingTrailerParts = { id = out.id, added = diff.added, removed = diff.removed, cost = diff.cost,
      worth = worthChange(diff), position = previous and previous.position or billPosition(self) }
    self.trailerFeedback = nil
    self.diag:event('trailer_parts_quote', string.format('#%s %d', tostring(out.id), diff.cost))
    if self.showPartsBill and (not previous or M.billKey(previous) ~= M.billKey(self.pendingTrailerParts)) then
      self:showPartsBill(true)
    end
  end

  -- Fit cargo boxes on the HUD: puts the player in the hitched trailer, as pressing Tab to it would, so the game's
  -- parts menu opens for the trailer. trailerPartsMenuClosed puts them back in the truck.
  function c:enterTrailerForParts()
    local out = self.trailerOut
    if not out or out.id == nil or self.onFoot or not self.ownedParts or not self.garage.enter then return false end
    if not self.garage:enter(out.id) then return false end
    self.trailerPartsTruck = self.ownedParts.id
    return true
  end

  -- The parts menu closed after Fit cargo boxes: back in the truck.
  function c:trailerPartsMenuClosed()
    local truck = self.trailerPartsTruck
    if truck == nil then return false end
    self.trailerPartsTruck = nil
    return self.garage:enter(truck)
  end

  function c:watchTrailerParts()
    local out, t = self.trailerOut, self.trailer
    if not out or not t or not self.garage.parts then return end
    if out.parts and not out.respawned then return end
    local snapshot = self.garage:parts(out.id)
    if not snapshot or type(snapshot.parts) ~= 'table' then return end
    if not out.parts then
      -- The parts it came out with, read once it is in the world: the ones paid for.
      local respawned = out.respawned
      out.paid, out.parts, out.respawned = snapshot, snapshot.parts, false
      self:readTrailerSpace(snapshot)
      if respawned then trailerRespawned(self, out) end
      return
    end
    out.respawned = false
    self:readTrailerSpace(snapshot)
    trailerRespawned(self, out)
    if sameParts(out.parts, snapshot.parts) and not self.pendingTrailerParts then return end
    quoteTrailerParts(self, out, snapshot)
    out.undoing = nil
  end

  -- Why Pay on the trailer parts bill cannot be pressed now, or nil.
  function c:trailerPartsProblem()
    if self.bulkLoad then return 'Unload your bulk fuel first.' end
    local bill, out = self.pendingTrailerParts, self.trailerOut
    if not bill or not out then return 'No trailer part changes to pay for.' end
    if not self.profile or self.error then return 'Buying parts is unavailable right now. Check the status above.' end
    if self:towDebtProblem() then return self:towDebtProblem() end
    if self.hire then return self:awayText() end
    if not self:canAfford(bill.cost) then
      return 'Not enough money. You need ' .. dollars(bill.cost - self.profile.progression.balance) .. ' more.'
    end
    -- The part of the job in the trailer must still fit the room these parts give.
    local units = self.load and self.load.trailerUnits or 0
    if units > 0 then
      local good = goods.get(self.load.good)
      if good and out.space and cargo.fits(out.space, good) < units then
        return 'Your load would not fit the trailer with these parts. Deliver it first, or undo the changes.'
      end
    end
    return nil
  end

  function c:buyTrailerPartsAllowed()
    return self.pendingTrailerParts ~= nil and self:trailerPartsProblem() == nil
  end

  -- Back in the car, and the trailer asked to hitch again, after the player changed its parts.
  local function backToCar(self, out)
    out.returnDriverUntil = (self.clock or 0) + M.RETURN_DRIVER_SECONDS
    if self.ownedParts and self.garage.enter then self.garage:enter(self.ownedParts.id) end
    if not out.hitched and self.garage.hitch then self.garage:hitch(out.id) end
  end

  -- Pay on the trailer parts bill: the parts fitted now become the ones paid for, and what they
  -- add to (or take off) the trailer's worth goes on what it is worth. Save keeps them.
  function c:buyTrailerParts()
    local bill, out, t = self.pendingTrailerParts, self.trailerOut, self.trailer
    local problem = self:trailerPartsProblem()
    if problem then
      self.trailerFeedback = problem
      return false
    end
    local snapshot = self.garage:parts(out.id)
    if not snapshot or type(snapshot.parts) ~= 'table' then
      self.trailerFeedback = 'Could not read the trailer\'s parts. Try again in a moment.'
      return false
    end
    quoteTrailerParts(self, out, snapshot)
    if not self.pendingTrailerParts then return false end
    if self.pendingTrailerParts.cost ~= bill.cost then
      self.trailerFeedback = 'The parts changed, so the bill was updated. Check it and pay again.'
      return false
    end
    bill = self.pendingTrailerParts
    -- The setup Save keeps and the trailer comes out with from now on. It still names the .pc it
    -- was sold as, so its weight limit and hitch stay those of that trailer.
    local config = persistence().plainConfig(snapshot.config)
    if config and type(config.partConfigFilename) ~= 'string' then
      local sold = type(t.config) == 'table' and t.config.partConfigFilename or t.config
      if type(sold) == 'string' then config.partConfigFilename = sold end
    end
    if not config then
      self.trailerFeedback = 'Could not keep the trailer\'s parts. Undo the changes, or try again in a moment.'
      self.diag:event('trailer_parts_unsaved', tostring(snapshot.model), 'W')
      return false
    end
    if not self:spend(bill.cost, 'parts') then
      self.trailerFeedback = 'Not enough money.'
      return false
    end
    if bill.cost > 0 then self:cashSound() end
    t.config, t.paid = config, math.max(0, (t.paid or 0) + bill.worth)
    if not t.maxKg then t.maxKg = M.limitOf(t.model, config) end
    out.paid, out.parts = snapshot, snapshot.parts
    self.pendingTrailerParts = nil
    self.trailerFeedback = 'Trailer parts bought for ' .. dollars(bill.cost) .. '.'
    backToCar(self, out)
    self:autoSaveSoon('buying trailer parts')
    self.diag:event('trailer_parts_bought', string.format('#%s %d', tostring(out.id), bill.cost))
    return true
  end

  -- Undo on the trailer parts bill, or driving off without paying: the trailer respawns where it
  -- stands with the parts paid for. Nothing is charged.
  function c:revertTrailerParts(droveOff)
    local out, t = self.trailerOut, self.trailer
    if not self.pendingTrailerParts or not out or not t then
      self.trailerFeedback = 'No trailer part changes to undo.'
      return false
    end
    -- Its damage stays owed: the respawn leaves it as new.
    local inspected = self.garage.inspect and self.garage:inspect(out.id)
    if inspected then self:readTrailerDamage(out, inspected.damage) end
    t.damage = self:trailerDamage()
    if t.damage <= 0 then t.damage = nil end
    out.damage, out.baseline = 0, nil
    local ok, why = false, 'repair_unavailable'
    if self.garage.repair then ok, why = self.garage:repair(t.config, out.id) end
    if not ok then
      self.trailerFeedback = 'Could not put the paid parts back. Try again in a moment.'
      self.diag:event('trailer_parts_revert_failed', tostring(why), 'W')
      return false
    end
    -- The respawn this asks for is checked again (watchTrailerParts) and closes the bill.
    self.pendingTrailerParts, out.undoing = nil, true
    self:settleTrailer(out)
    backToCar(self, out)
    self.trailerFeedback = droveOff and 'You drove off without paying, so your trailer\'s paid parts were put back.'
      or 'Changes undone: your trailer\'s paid parts are back.'
    self.diag:event('trailer_parts_reverted', droveOff and 'drove off' or 'undo')
    return true
  end

  -- Called every tick: driving off with a trailer parts bill open puts the paid parts back, as
  -- for a car. A failed undo is retried after another stretch of driving.
  function c:watchTrailerBill()
    local pick = self.pendingTrailer
    if pick then
      -- A trailer on a bill that went (it fell out of the world): the bill goes with it.
      if not self.trailerOut or self.trailerOut.id ~= pick.id then self:undoPickedTrailer(false); return end
      local sample = self.lastSample
      local vehicle = sample and sample.valid and sample.vehicle
      if vehicle and self.ownedParts and vehicle.id == self.ownedParts.id then
        local moved = pick.position and location.distance(pick.position, sample)
        if not pick.position then pick.position = location.copy(sample)
        elseif moved and moved > M.UNPAID_PARTS_DRIVE_LIMIT then self:undoPickedTrailer(true) end
      end
      return
    end
    local bill = self.pendingTrailerParts
    if not bill then return end
    -- The trailer went (stored, lost, sold): it keeps the parts paid for, so the bill is dropped.
    if not self.trailerOut or self.trailerOut.id ~= bill.id then
      self.pendingTrailerParts = nil
      return
    end
    local sample = self.lastSample
    local vehicle = sample and sample.valid and sample.vehicle
    if not vehicle or not self.ownedParts or vehicle.id ~= self.ownedParts.id then return end
    if not bill.position then bill.position = location.copy(sample); return end
    local moved = location.distance(bill.position, sample)
    if moved and moved > M.UNPAID_PARTS_DRIVE_LIMIT and not self:revertTrailerParts(true) then
      bill.position = location.copy(sample)
    end
  end

  -- Why a trailer picked in the game's vehicle menu cannot be bought now, or nil.
  function c:trailerPickProblem()
    if not self.profile or self.error then return 'Buying trailers is unavailable right now.' end
    if self:towDebtProblem() then return self:towDebtProblem() end
    if self.pendingParts or self.pendingTrailerParts or self.pendingTrailer then return 'Pay for or undo the bill on the Garage tab first.' end
    if self.trailerOut then return 'Store your trailer first: the new one comes out behind your truck.' end
    return self:trailerBuyProblem()
  end

  -- Puts the player's truck back after the vehicle menu replaced it with something else (the
  -- vehicle in snapshot): back into the truck when it is still there, else the truck respawned
  -- where it stood with the parts paid for, still owing the repair it needed.
  local function bringTruckBack(self, snapshot)
    local owned = self.ownedParts
    if snapshot.id ~= owned.id and self.garage.exists and self.garage:exists(owned.id) and self.garage:enter(owned.id) then
      if self.garage.removeVehicle then self.garage:removeVehicle(snapshot.id) end
      self.pendingCar = nil
      return true
    end
    local damage = self:carDamageNow()
    self.arrivingModel, self.arrivingValue = owned.model, owned.value
    self.arrivingUsed = (owned.used or owned.paid) and { value = owned.value, km = owned.km, used = owned.used } or nil
    self.arrivingName, self.arrivingConfigFile = owned.name, owned.configFile
    self:beforeRespawn()
    local ok, why, detail = self.garage:spawnConfig(owned.model, owned.config)
    if not ok then
      self:respawnFailed()
      self.arrivingModel, self.arrivingValue, self.arrivingUsed, self.arrivingName, self.arrivingConfigFile = nil, nil, nil, nil, nil
      self.diag:event('truck_back_failed', tostring(why) .. (detail and (': ' .. detail) or ''), 'E')
      return false
    end
    self.owedDamage = damage
    return true
  end

  -- Called by the parts check when the vehicle menu put the player in a trailer (or a prop): the
  -- truck comes back and, when it can be bought, the trailer comes out behind it once the truck
  -- stands still (watchTrailerPick). Returns false: the parts check is done once the truck is back.
  function c:vehiclePicked(snapshot, kind)
    local name = snapshot.name or snapshot.model
    local problem = kind == 'prop' and (tostring(name) .. ' is not a vehicle you can buy.') or self:trailerPickProblem()
    local pick
    if not problem then
      local config, loads = M.withoutLoads(snapshot)
      local plain = config and persistence().plainConfig(config)
      local spawnAs = plain or snapshot.configFile
      if type(spawnAs) ~= 'string' and type(spawnAs) ~= 'table' then spawnAs = persistence().plainConfig(snapshot.config) end
      if not spawnAs then
        problem = 'That trailer could not be read. Try another one.'
      else
        local axles = self.garage.axles and self.garage:axles(snapshot.id) or nil
        pick = { model = snapshot.model, config = spawnAs, name = name, price = M.pickPrice(snapshot.value, snapshot, loads),
          maxKg = M.limitFor(snapshot.model, snapshot.configFile, axles), axles = axles, loads = #loads }
      end
    end
    -- Until the truck is back, the parts check waits (workshop's checkParts) rather than taking
    -- the picked vehicle again; a failed try is tried again after TRUCK_BACK_SECONDS.
    self.truckBack = { id = snapshot.id, model = snapshot.model, at = self.clock or 0 }
    if not bringTruckBack(self, snapshot) then
      self.trailerFeedback = 'Could not bring your truck back. Trying again in a moment.'
      return false
    end
    if problem then
      self.trailerFeedback = problem
      self:toast('warning', kind == 'prop' and 'Not for sale' or 'Trailer', problem .. ' Your truck is back.', 8)
      self.diag:event('vehicle_pick_refused', tostring(snapshot.model) .. ': ' .. problem, 'W')
      return false
    end
    self.trailerPick = pick
    self.trailerFeedback = 'Your ' .. pick.name .. ' comes out behind your truck once you stand still.'
    self.diag:event('trailer_picked', string.format('%s %d, %d kg', tostring(pick.model), pick.price, pick.maxKg))
    return false
  end

  -- Called every tick: brings a trailer picked in the vehicle menu out behind the truck once it is
  -- back, settled and standing still, and opens its trailer bill.
  function c:watchTrailerPick()
    local pick = self.trailerPick
    if not pick then return end
    if self.state ~= 'READY' or not self.arrived or not self.ownedParts or self.respawned or self.partsCheckDue
      or self.hire or self.onFoot then return end
    local vehicle = self.lastSample and self.lastSample.valid and self.lastSample.vehicle
    if not vehicle or vehicle.id ~= self.ownedParts.id then return end
    if self.settleUntil and (self.clock or 0) < self.settleUntil then return end
    if self.odometer and self.odometer.stopped and not self.odometer:stopped() then return end
    self.trailerPick = nil
    local problem = self:trailerPickProblem()
    if problem then
      self.trailerFeedback = problem
      return
    end
    local kept = self.trailer
    self.trailer = { model = pick.model, config = pick.config, name = pick.name, paid = pick.price, maxKg = pick.maxKg,
      stored = false, unpaid = true }
    if not self:spawnTrailer() then
      self.trailer = kept
      self.trailerFeedback = 'Could not bring that trailer out. Pick it again in the vehicle menu. You have not been charged.'
      return
    end
    if kept then
      self.spareTrailers = self.spareTrailers or {}
      table.insert(self.spareTrailers, kept)
    end
    self.pendingTrailer = { id = self.trailerOut.id, name = pick.name, price = pick.price, maxKg = pick.maxKg,
      loads = pick.loads, kept = kept ~= nil, position = location.copy(self.lastSample) }
    self.trailerFeedback = nil
    self:showFlash('delivered', 'TRAILER BILL', 'Your ' .. pick.name .. ' is behind your truck. Buy it for ' .. dollars(pick.price)
      .. ' on the Garage tab, or undo it. Back up to it slowly and it hitches itself.')
  end

  function c:buyPickedTrailerAllowed()
    local bill = self.pendingTrailer
    return bill ~= nil and self:canAfford(bill.price) and self:towDebtProblem() == nil
  end

  -- Buy on the trailer bill: pays for the trailer picked in the vehicle menu, which is now owned.
  function c:buyPickedTrailer()
    local bill, t = self.pendingTrailer, self.trailer
    if not bill or not t or not t.unpaid then
      self.trailerFeedback = 'No trailer to pay for.'
      return false
    end
    if self:towDebtProblem() then
      self.trailerFeedback = self:towDebtProblem()
      return false
    end
    if not self:spend(bill.price, 'trailer') then
      self.trailerFeedback = 'Not enough money. You need ' .. dollars(bill.price - self.profile.progression.balance) .. ' more.'
      return false
    end
    t.unpaid, self.pendingTrailer = nil, nil
    self.trailerFeedback = 'Bought the ' .. t.name .. ' for ' .. dollars(bill.price) .. '.'
    self:autoSaveSoon('buying your trailer')
    self.diag:event('trailer_bought', tostring(t.model) .. ' ' .. bill.price)
    return true
  end

  -- Undo on the trailer bill, or driving off without paying: the trailer goes, and the one in use
  -- before (if any) is the one in use again. Nothing is charged.
  function c:undoPickedTrailer(droveOff)
    local bill, t, out = self.pendingTrailer, self.trailer, self.trailerOut
    if not bill or not t or not t.unpaid then
      self.trailerFeedback = 'No trailer to undo.'
      return false
    end
    if out and self.garage.removeVehicle then self.garage:removeVehicle(out.id) end
    self.trailerOut, self.appliedWeight = nil, nil
    self.trailer = bill.kept and table.remove(self.spareTrailers or {}) or nil
    self.pendingTrailer = nil
    self.trailerFeedback = droveOff and 'You drove off without paying, so the trailer was taken away.'
      or 'The trailer was taken away. Nothing to pay.'
    self.diag:event('trailer_pick_undone', droveOff and 'drove off' or 'undo')
    return true
  end

  -- Why another trailer cannot be bought now, or nil: every trailer slot is taken, or the one in use must be stored first, as the new one comes out behind the car.
  function c:trailerBuyProblem()
    if self.bulkLoad then return 'Unload your bulk fuel first.' end
    if not self.trailer then return nil end
    local allowed = self:trailersAllowed()
    if self:trailerCount() >= allowed then
      local hint = not self:homeSpot() and (' Buy or join a base for a ' .. M.BASE_SLOTS .. 'th, or sell one first.')
        or (not self.extraTrailerSlot and (' Buy a ' .. M.BOUGHT_SLOTS .. 'th trailer slot on Your trailers for another, or sell one first.'))
        or ' Sell one first.'
      return 'You already own ' .. self:trailerCount() .. ' trailers, as many as your slots.' .. hint
    end
    if not self.trailer.stored then return 'Store your trailer first: the new one comes out behind your car.' end
    return nil
  end

  -- Buys trailer number index of the list (cheapest first) and puts it behind the car. A trailer
  -- already owned (stored) is kept as the second one.
  function c:buyTrailer(index)
    local list = self:trailerCatalogue()
    local offer = list[index]
    if not offer then
      self.trailerFeedback = 'That trailer is not for sale.'
      return false
    end
    local problem = self:trailerProblem() or self:trailerBuyProblem()
    if not problem and not self:canAfford(offer.price) then
      problem = 'Not enough money. You need ' .. dollars(offer.price - self.profile.progression.balance) .. ' more.'
    end
    if problem then
      self.trailerFeedback = problem
      return false
    end
    local kept = self.trailer
    self.trailer = { model = offer.model, config = offer.config, name = M.offerName(offer), paid = offer.price,
      maxKg = offer.maxKg, stored = false }
    if not self:spawnTrailer() then
      self.trailer = kept
      self.trailerFeedback = reason or 'Could not bring that trailer out. Try again in a moment. You have not been charged.'
      return false
    end
    self.spareTrailers = self.spareTrailers or {}
    if kept then table.insert(self.spareTrailers, kept) end
    self:spend(offer.price, 'trailer')
    self.trailersOpen = false
    local need = offer.hitch and not M.hitches(self.ownedParts)[offer.hitch]
    self.trailerFeedback = 'Bought the ' .. self.trailer.name .. ' for ' .. dollars(offer.price)
      .. '. It is behind your car: back up to it slowly and it hitches itself.'
      .. (need and (' It needs a ' .. M.HITCHES[offer.hitch] .. ': fit one with Buy parts if your car has none.') or '')
    self:autoSaveSoon('buying your trailer')
    self.diag:event('trailer_bought', offer.model .. '/' .. offer.key .. ' ' .. offer.price)
    return true
  end

  -- Road trains. Behind the lead trailer (self.trailer, self.trailerOut) the player can add a
  -- dolly and a second trailer, or for a B-double a second trailer on the lead's own fifth wheel.
  -- self.train lists them from the front: { t = the trailer as saved, out = { id, hitched, damage,
  -- space, ... } }. Each is hitched to the one ahead of it (the game's coupler hooks). A road train
  -- that has to come off the road (Recover rig, a trailer lost, a reload) waits in self.trainComing
  -- and comes back behind the lead once it is out, hitched and standing still.

  -- Whether a vehicle id is one of the road train behind the lead.
  function c:trainVehicle(id)
    if id == nil then return false end
    for _, el in ipairs(self.train or {}) do if el.out.id == id then return true end end
    return false
  end

  -- The id of the last vehicle of the rig: the lead trailer, or the end of the road train.
  local function rigEnd(self)
    local train = self.train or {}
    if #train > 0 then return train[#train].out.id end
    return self.trailerOut and self.trailerOut.id or nil
  end

  -- Takes the road train behind the lead out of the world, from element from (1 by default) back,
  -- keeping each trailer's damage. With place, they are stored there; without, they come back
  -- (trainComing) once the lead is out and hitched again.
  local function takeTrainOff(self, place, from)
    local train = self.train or {}
    from = from or 1
    -- Parked in their order from the front, after the ones already parked.
    self.spareTrailers = self.spareTrailers or {}
    local at = #self.spareTrailers + 1
    for i = #train, from, -1 do
      local el = table.remove(train, i)
      local damage = (el.t.damage or 0) + (el.out.damage or 0)
      el.t.damage = damage > 0 and damage or nil
      if self.garage.exists and self.garage:exists(el.out.id) and self.garage.removeVehicle then self.garage:removeVehicle(el.out.id) end
      if place then
        el.t.stored, el.t.at = true, place
        table.insert(self.spareTrailers, at, el.t)
      else
        el.t.stored = false
        self.trainComing = self.trainComing or {}
        table.insert(self.trainComing, 1, el.t)
      end
    end
    self.appliedWeight = nil
  end

  local function activateTrain(self, t, id, attached)
    local out = { id = id, at = self.clock, spawned = true, hitched = attached == true, damage = 0,
      awaitingHitch = not attached or nil }
    self:settleTrailer(out, attached and M.SETTLE_SECONDS or M.HITCH_GRACE_SECONDS)
    local snapshot = self.garage.parts and self.garage:parts(id) or nil
    out.space = M.spaceWith(self.garage.cargoStorage and self.garage:cargoStorage(id) or {}, snapshot,
      t.maxKg or M.limitOf(t.model, t.config), self.garage.loadVolume and self.garage:loadVolume(id) or nil)
    out.fifthWheel = snapshot and M.hitches(snapshot).fifthwheel or nil
    t.stored, t.at = false, nil
    self.train = self.train or {}
    table.insert(self.train, { t = t, out = out })
    self.appliedWeight = nil
    self.diag:event('train_out', tostring(t.model) .. ' #' .. tostring(id))
  end

  -- Puts one trailer (record t) out behind the end of the rig. Returns true once the game spawned it.
  local function spawnBehind(self, t, delivery)
    local behind = rigEnd(self)
    if not behind or not self.garage.spawnTrailer then return false end
    local bay = not delivery and t.stored and t.parking and self:insideFleetDepot() and t.parking.bay
    local id, why, detail
    if bay then
      id, why = takeDepotTrailer(self, t)
    elseif self:dropDepotAsset(t, false, nil, delivery) then
      self.trailerSpawning = true
      id, why, detail = self.garage:spawnTrailer(t.model, t.config, behind, depotSpawnCheck(self))
      self.trailerSpawning = nil
    end
    if not id then
      self.diag:event('train_spawn_failed', tostring(why) .. (detail and (': ' .. detail) or ''), 'E')
      return false, nil, why
    end
    activateTrain(self, t, id, false)
    return true, bay
  end

  -- Whether the lead trailer has a fifth wheel of its own (a B-double's lead trailer).
  local function leadFifthWheel(self)
    local out = self.trailerOut
    if not out then return false end
    if out.fifthWheel == nil and self.garage.parts then
      local snapshot = self.garage:parts(out.id)
      out.fifthWheel = snapshot and M.hitches(snapshot).fifthwheel or false
    end
    return out.fifthWheel == true
  end

  local function ownedAttachment(self, parent)
    local row
    for id in pairs(parent and (self.depotConnections or {})[parent] or {}) do
      local candidate = self:depotAssetByObject(id)
      if candidate and candidate.record.model and candidate.record.stored then
        if row then return nil, 'More than one owned trailer is attached at this position.' end
        row = candidate
      end
    end
    return row
  end

  local function depotTrainTail(self)
    if self.mp or not self.depotSite or not self.depotSite.depot then return end
    local graph = self.depotConnections or {}
    local truck, out = self.ownedParts and self.ownedParts.id, self.trailerOut
    if not out or not out.hitched or not (graph[truck] and graph[truck][out.id]) then return end
    local parent = out.id
    for _, unit in ipairs(self.train or {}) do
      if not unit.out.hitched or not (graph[parent] and graph[parent][unit.out.id]) then return end
      parent = unit.out.id
    end
    return parent
  end

  local function connectedSpare(self, index)
    local row = ownedAttachment(self, depotTrainTail(self))
    if row and row.record == (self.spareTrailers or {})[index] then return row end
  end

  -- Use the same commercial limits for a spawn and for a trailer already coupled to the rig.
  local function rigAddProblem(self, index, delivery, connected)
    local spare = (self.spareTrailers or {})[index]
    if not spare then return 'That trailer is not parked.' end
    local out = self.trailerOut
    if not out or not out.hitched then return 'Hitch a trailer to your truck first.' end
    if self.trainComing and #self.trainComing > 0 then return 'Wait for your road train to come back.' end
    local problem = self:trailerProblem(connected ~= nil)
    if problem then return problem end
    if self.pendingFreightTake then return 'Wait for freight acceptance to finish.' end
    if self.insideDepotRigHold or self.trailerReturning then return 'Wait for your road train to come back.' end
    if (self.load and self.load.trailerUnits or 0) > 0 then return 'Deliver your job first: the load is already split between your trailers.' end
    if not M.hitches(self.ownedParts).fifthwheel then return 'Road trains need a semi truck with a fifth wheel.' end
    local train = self.train or {}
    if #train >= M.TRAIN_BEHIND then return 'Your road train is as long as it can be.' end
    local dolly = M.isDolly(spare.model)
    if dolly then
      if #train > 0 then return 'A dolly goes straight behind your first trailer.' end
    elseif #train == 0 then
      if not leadFifthWheel(self) then return 'Add your dolly first: your ' .. tostring(self.trailer.name) .. ' has no fifth wheel for a second trailer.' end
    elseif not M.isDolly(train[#train].t.model) then
      return 'Your road train already has two trailers.'
    end
    if connected then return nil end
    local fee = not delivery and spare.parking and self:insideFleetDepot() and 0 or self:trailerMoveFee(spare.at or 'depot')
    if fee > 0 and not self:canAfford(fee) then
      return 'Not enough money. You need ' .. dollars(fee - self.profile.progression.balance) .. ' more.'
    end
    return nil
  end

  function c:rigAddProblem(index, delivery)
    if self.bulkLoad then return 'Unload your bulk fuel first.' end
    return rigAddProblem(self, index, delivery, connectedSpare(self, index))
  end

  local function releaseConnectedTrailer(self, row)
    if not self.garage:enableDepotAsset(row.id, true) then return false end
    local released, object = self:dropDepotAsset(row.record, true, row.id)
    if released and object == row.id then return true end
    self.garage:enableDepotAsset(row.id, false)
    return false
  end

  local function finishDepotRegistration(self, row, kind)
    self.depotBayGuide, self.depotLastCouplingRejection = nil, nil
    self.depotLastCoupling = { id = row.id, result = kind }
    self.trailerFeedback = row.record.name .. ' connected and registered for freight.'
    self:applyWeight()
    self:autoSaveSoon('registering the connected trailer')
    return true
  end

  local function registerDepotSpare(self, row, index)
    if not releaseConnectedTrailer(self, row) then return false end
    table.remove(self.spareTrailers, index)
    activateTrain(self, row.record, row.id, true)
    return finishDepotRegistration(self, row, 'commercial_train')
  end

  -- Add to rig on Your trailers: parked trailer (or dolly) index comes out behind the end of the
  -- rig, free at the base, for the haulier's or depot's fee elsewhere.
  function c:addToRig(index, delivery)
    local connected = connectedSpare(self, index)
    local problem = rigAddProblem(self, index, delivery, connected)
    if problem then
      self.trailerFeedback = problem
      return false
    end
    if connected then
      if registerDepotSpare(self, connected, index) then return true end
      self.trailerFeedback = 'Could not register the connected trailer. Try again in a moment.'
      return false
    end
    local spare = table.remove(self.spareTrailers, index)
    local fee = not delivery and spare.parking and self:insideFleetDepot() and 0 or self:trailerMoveFee(spare.at or 'depot')
    local spawned, bay, reason = spawnBehind(self, spare, delivery)
    if not spawned then
      spare.stored = true
      table.insert(self.spareTrailers, index, spare)
      self.trailerFeedback = reason or 'Could not bring that trailer out. Try again in a moment. You have not been charged.'
      return false
    end
    if fee > 0 then self:spend(fee, 'trailer_storage') end
    self.trailerFeedback = bay and ('Your ' .. spare.name .. ' is in bay ' .. bay .. '. Drive to it and hitch it.') or 'Your ' .. spare.name .. ' is behind your ' .. (#self.train > 1 and self.train[#self.train - 1].t.name or self.trailer.name)
      .. (fee > 0 and (', for ' .. dollars(fee)) or '') .. ': back up slowly and it hitches itself.'
    self:autoSaveSoon('building your road train')
    return true
  end

  -- Why element index of the road train cannot be taken off now, or nil.
  function c:rigParkProblem(index)
    if self.bulkLoad then return 'Unload your bulk fuel first.' end
    if not (self.train or {})[index] then return 'That trailer is not in your road train.' end
    if self.hire then return self:awayText() end
    if (self.load and self.load.trailerUnits or 0) > 0 then return 'Deliver your job first: part of the load is in your road train.' end
    local place = self:trailerSpotFree() and 'base' or 'depot'
    local fee = self:trailerMoveFee(place)
    if fee > 0 and not self:canAfford(fee) then
      return 'Not enough money. You need ' .. dollars(fee - self.profile.progression.balance) .. ' more.'
    end
    return nil
  end

  -- Park on a road train row: that trailer and everything behind it go to the base (free there,
  -- the haulier's fee away from it) or, with no base, the depot, for one fee.
  function c:parkFromRig(index)
    local problem = self:rigParkProblem(index)
    if problem then
      self.trailerFeedback = problem
      return false
    end
    local place = self:trailerSpotFree() and 'base' or 'depot'
    local fee = self:trailerMoveFee(place)
    if fee > 0 and not self:spend(fee, 'trailer_storage') then
      self.trailerFeedback = 'Not enough money.'
      return false
    end
    local name = self.train[index].t.name
    takeTrainOff(self, place, index)
    self:homeRigEquipmentChanged('stored train equipment')
    self.trailerFeedback = 'Your ' .. name .. ' is ' .. (place == 'base' and 'at your base' or 'at the depot')
      .. (fee > 0 and (', for ' .. dollars(fee)) or '') .. '.'
    self:autoSaveSoon('parking your trailer')
    return true
  end

  -- Called every tick: checks the road train is still in the world, reads each trailer's damage,
  -- and brings back a road train that had to come off once the lead is out, hitched and stopped.
  function c:watchTrain()
    local out = self.trailerOut
    local coming = self.trainComing
    if coming and #coming > 0 then
      if not self.trailer then
        -- No lead to come back behind: they go to the base (or depot), for free.
        for _, t in ipairs(coming) do
          t.stored, t.at = true, self:trailerSpotFree() and 'base' or 'depot'
          self.spareTrailers = self.spareTrailers or {}
          table.insert(self.spareTrailers, t)
        end
        self.trainComing = nil
        return
      end
      if not out or not out.hitched or self.trailerReturning then return end
      if out.settleUntil and (self.clock or 0) < out.settleUntil then return end
      if self.odometer and self.odometer.stopped and not self.odometer:stopped() then return end
      local last = self.train and #self.train > 0 and self.train[#self.train].out
      if last and not last.hitched then return end
      local restore = self.insideDepotRigHold
      if restore and ((restore.failures or 0) >= 4 or self.clock < (restore.retryAt or 0)) then return end
      local t = table.remove(coming, 1)
      if not spawnBehind(self, t) then
        if restore then
          table.insert(coming, 1, t)
          restore.retryAt, restore.failures = self.clock + 3, (restore.failures or 0) + 1
          restore.coupling = 'waiting for a safe trailer spawn'
          return
        end
        t.stored, t.at = true, self:trailerSpotFree() and 'base' or 'depot'
        self.spareTrailers = self.spareTrailers or {}
        table.insert(self.spareTrailers, t)
        for _, rest in ipairs(coming) do
          rest.stored, rest.at = true, t.at
          table.insert(self.spareTrailers, rest)
        end
        self.trainComing = nil
        self:showFlash('cancelled', 'ROAD TRAIN', 'Your road train could not come back behind you. Its trailers are '
          .. (t.at == 'base' and 'at your base' or 'at the depot') .. '.')
        return
      end
      if restore then restore.failures = 0 end
      if #coming == 0 then
        self.trainComing = nil
        if self.load then self:applyWeight(true) end
      end
      return
    end
    for i, el in ipairs(self.train or {}) do
      if self.clock - (el.out.checkedAt or -math.huge) >= M.CHECK_SECONDS then
        el.out.checkedAt = self.clock
        if self.garage.exists and not self.garage:exists(el.out.id) then
          -- Gone from the world: with part of the job on board it comes back with the rest of the
          -- road train once the lead stands still; empty, it goes to the base (or depot), for free.
          if (self.load and self.load.trailerUnits or 0) > 0 then takeTrainOff(self, nil, i)
          else takeTrainOff(self, self:trailerSpotFree() and 'base' or 'depot', i) end
          return
        end
        local inspected = self.garage.inspect and self.garage:inspect(el.out.id)
        if inspected then self:readTrailerDamage(el.out, inspected.damage) end
      end
    end
  end

  -- Called by the game's coupler hooks for the road train: the pair is a trailer and the vehicle
  -- ahead of it. Returns true when it was one of the road train's own couplings.
  local function trainCoupler(self, a, b, attached)
    local ahead = self.trailerOut and self.trailerOut.id
    for _, el in ipairs(self.train or {}) do
      local id = el.out.id
      if (a == id and b == ahead) or (b == id and a == ahead) then
        if el.out.hitched ~= attached then
          el.out.hitched = attached
          el.out.detachedAt = not attached and self.clock or nil
          self.appliedWeight = nil
          if attached then
            el.out.awaitingHitch, el.out.settleUntil = nil, nil
            self:settleTrailer(el.out, M.SETTLE_SECONDS, true)
          end
          self.diag:event(attached and 'train_hitched' or 'train_unhitched', tostring(id))
        end
        return true
      end
      ahead = id
    end
    return false
  end

  -- How a job's units in the trailers are shared between the lead and the road train, each by how
  -- much of the good it holds: a list of units, the lead first, then each road train element.
  function c:trainShares(units, good)
    local shares = { units }
    local train = self.train or {}
    if units <= 0 or not good or #train == 0 or not self.trailerOut then return shares end
    local fits, total = {}, 0
    fits[1] = self.trailerOut.space and cargo.fits(self.trailerOut.space, good) or 0
    total = fits[1]
    for i, el in ipairs(train) do
      fits[i + 1] = el.out.space and cargo.fits(el.out.space, good) or 0
      total = total + fits[i + 1]
    end
    if total <= 0 then return shares end
    local left = units
    for i = 2, #fits do
      shares[i] = math.min(fits[i], math.floor(units * fits[i] / total))
      left = left - shares[i]
    end
    shares[1] = left
    return shares
  end

  -- Takes the trailer out of the world to place ('base' or 'depot'), keeping its damage. why says what for.
  local function stow(self, why, place)
    local out, t = self.trailerOut, self.trailer
    if not t or not out then return end
    t.parkingSize = self:parkingSize(out.id) or t.parkingSize
    t.damage = self:trailerDamage()
    if t.damage <= 0 then t.damage = nil end
    if self.garage.removeVehicle then self.garage:removeVehicle(out.id) end
    -- The road train behind it goes with it, for free.
    takeTrainOff(self, place or 'depot')
    for _, coming in ipairs(self.trainComing or {}) do
      coming.stored, coming.at = true, place or 'depot'
      self.spareTrailers = self.spareTrailers or {}
      table.insert(self.spareTrailers, coming)
    end
    self.trainComing = nil
    self.trailerOut, t.stored, t.at, self.storeArmed = nil, true, place or 'depot', false
    self.appliedWeight = nil
    self.diag:event('trailer_stored', tostring(why) .. ' ' .. tostring(t.at))
  end

  -- What a place is called in the HUD's sentences.
  local function placeName(place)
    return place == 'base' and 'at your base' or 'at the depot'
  end

  -- How much of the job is in the trailer: 0 when none.
  local function inTrailer(self)
    return self.bulkLoad and self.bulkLoad.trailerUnits or self.load and self.load.trailerUnits or 0
  end

  function c:homeRigCancelProblem()
    if not self.insideDepotRigHold then return 'No rig restoration is pending.' end
    if inTrailer(self) > 0 then return 'The trailer carries freight. Finish coupling to deliver it, or abandon the job first.' end
    if not self.odometer:stopped() or self.onFoot then return 'Stop in your career truck to store the unloaded rig.' end
    if self.trailerReturning or self.pendingTrailerParts then return 'Wait for the equipment transition to finish.' end
    local lead = self.trailerOut
    local leadLinks = lead and self.depotConnections and self.depotConnections[lead.id]
    if lead and lead.hitched or leadLinks and next(leadLinks) or #self:connectedDepotRig().physical > 0 then
      return 'Disconnect attached equipment before storing the unloaded rig.'
    end
    for _, unit in ipairs(self.train or {}) do
      local links = self.depotConnections and self.depotConnections[unit.out.id]
      if unit.out.hitched or links and next(links) then return 'Disconnect the remaining train equipment first.' end
    end
    if #(self.spareTrailers or {}) + #(self.train or {}) + #(self.trainComing or {}) > M.PARKED_RECORD_LIMIT then
      return 'No spare trailer records are available. Free a slot before storing this rig.'
    end
  end

  function c:cancelHomeRig()
    local problem = self:homeRigCancelProblem()
    if problem then self.teleportFeedback = problem; return false end
    local function store(record, out)
      local size = out and self:parkingSize(out.id)
      if out and (not self.garage.exists or self.garage:exists(out.id)) and not self.garage:removeVehicle(out.id) then return false end
      local damage = (record.damage or 0) + (out and out.damage or 0)
      record.damage, record.parkingSize = damage > 0 and damage or nil, size or record.parkingSize
      record.stored, record.at = true, 'base'
      return true
    end
    self.spareTrailers = self.spareTrailers or {}
    local train = self.train or {}
    for i = #train, 1, -1 do
      local unit = train[i]
      if not store(unit.t, unit.out) then
        self:homeRigEquipmentChanged('partially stored')
        self.teleportFeedback = 'A trailer could not be moved. Try storing the remaining equipment again.'
        return false
      end
      table.remove(train, i)
      self.spareTrailers[#self.spareTrailers + 1] = unit.t
    end
    for _, record in ipairs(self.trainComing or {}) do
      store(record)
      self.spareTrailers[#self.spareTrailers + 1] = record
    end
    self.trainComing = nil
    if self.trailer and not self.trailer.stored and not store(self.trailer, self.trailerOut) then
      self:homeRigEquipmentChanged('partially stored')
      self.teleportFeedback = 'The lead trailer could not be moved. Try storing it again.'
      return false
    end
    self.trailerOut, self.trailerRestored, self.appliedWeight = nil, true, nil
    self:homeRigEquipmentChanged('cancelled and stored empty rig')
    self:allocateDepotBays()
    self:saveNowOrSoon('storing unfinished depot rig')
    return true
  end

  -- Takes the trailer out of the world without storing it: the damage it has stays owed, and it
  -- comes back behind the car (returnTrailer) once the car stands still.
  local function unhook(self, out)
    local t = self.trailer
    t.damage = self:trailerDamage()
    if t.damage <= 0 then t.damage = nil end
    if self.garage.exists and self.garage:exists(out.id) and self.garage.removeVehicle then self.garage:removeVehicle(out.id) end
    -- The road train behind it comes back after it.
    takeTrainOff(self, nil)
    self.trailerOut, self.appliedWeight, self.trailerReturning = nil, nil, true
  end

  -- Brings a trailer that is coming back (unhook) out behind the car, with its load, once the car
  -- is the player's own, settled and standing still. If it cannot come out, it goes to the base (or
  -- depot) and bringing it out from there is free.
  local function returnTrailer(self, t)
    if t.stored then self.trailerReturning = nil; return end
    if self.state ~= 'READY' or not self.arrived or not self.ownedParts or self.respawned or self.partsCheckDue
      or self.hire or self.onFoot then return end
    local vehicle = self.lastSample and self.lastSample.valid and self.lastSample.vehicle
    if not vehicle or vehicle.id ~= self.ownedParts.id then return end
    if self.settleUntil and (self.clock or 0) < self.settleUntil then return end
    if self.odometer and self.odometer.stopped and not self.odometer:stopped() then return end
    self.trailerReturning = nil
    if self:spawnTrailer() then
      self:applyWeight(true)
      self:showFlash('delivered', 'TRAILER BACK', 'Your trailer is behind you' .. (inTrailer(self) > 0 and ' with its load' or '')
        .. ': back up to it slowly and it hitches itself.')
      return
    end
    t.stored, t.at = true, fallbackPlace(self)
    self.trailerComesFree = true
    self:showFlash('cancelled', 'TRAILER', 'Your trailer could not come out behind you. Bring it out on the Garage tab: it is free this time.')
  end

  -- Why Recover rig cannot be used now, or nil.
  function c:recoverProblem()
    if self.insideDepotRigHold and not self.insideDepotRigHold.unfrozen then
      return 'Wait for automatic coupling or store the unloaded rig before recovery.'
    end
    local extended = self:depotExtraRigProblem()
    if extended then return extended end
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived or not self.garage or not self.garage.toRoad then
      return 'Recover rig is unavailable right now.'
    end
    if self.hire then return self:awayText() end
    if self.onFoot then return 'Get back in your truck first.' end
    if self.stranded or self.booking then return 'Finish your relocation first.' end
    if self.pendingCar or self.pendingParts or self.pendingTrailerParts or self.pendingTrailer then return 'Pay for or undo the bill on the Garage tab first.' end
    if self.insurancePending then return 'Your insurance claim is going through.' end
    if self.desertLoad and self:desertLoad() then return 'There are no roads out here to put you back on.' end
    if self.awayFromJob and self:awayFromJob() then return 'Go back to your job first.' end
    local vehicle = self.lastSample and self.lastSample.valid and self.lastSample.vehicle
    if not self.ownedParts or not vehicle or vehicle.id ~= self.ownedParts.id then return 'Get in your own truck first.' end
    local wait = self.recoveredAt and M.RECOVER_COOLDOWN_SECONDS - ((self.clock or 0) - self.recoveredAt)
    if wait and wait > 0 then return 'Wait ' .. math.ceil(wait) .. ' seconds before recovering again.' end
    return nil
  end

  -- Recover rig: for a truck that fell through the ground or got stuck. The truck goes back to the
  -- road it was last on (the game's own "teleport to last road"), for free, keeping its job, damage
  -- and fuel. A hitched trailer, or one with part of the job in it, comes off first and comes back
  -- behind the truck with its load once it stands still on the road.
  function c:recoverRig()
    if self.policyActive and self:policyActive() then
      local r = self.survey
      if r.pending or r.quote or not r.still or self.clock-r.still < require('earthFreight/policyConfig').dwell then
        self.recoverFeedback = 'Stop the whole rig first. Check Insurance for emergency rescue.'
        return false
      end
    end
    local problem = self:recoverProblem()
    if problem then
      self.recoverFeedback = problem
      return false
    end
    local ok, why, detail = self.garage:toRoad(self.policyActive and self:policyActive())
    if not ok then
      self.recoverFeedback = 'Could not find a road to put your truck on. Try again in a moment.'
      self.diag:event('recover_failed', tostring(why) .. (detail and (': ' .. detail) or ''), 'W')
      return false
    end
    if self.policyMove then self:policyMove('Recover rig') end
    self.recoveredAt = self.clock or 0
    self.recoverUntil = self.recoveredAt + M.RECOVER_GRACE_SECONDS
    -- Its drop onto the road is not damage (workshop.lua).
    if self.startSettle then self:startSettle(true, M.RECOVER_GRACE_SECONDS) end
    local out = self.trailerOut
    local trailer = out and (out.hitched or inTrailer(self) > 0 or self.insideDepotRigHold)
    if trailer then unhook(self, out) end
    local restore = self.insideDepotRigHold
    if restore then
      if self.trailer and not self.trailer.stored and not self.trailerOut then self.trailerReturning = true end
      restore.coupling = 'returned to native road recovery'
      self:finishHomeRig(restore, 'road_recovery', 'Recovering your equipment at the road.')
    end
    self.recoverFeedback = 'Your truck is back on the road.' .. (trailer
      and ' Stay stopped for a moment and your trailer comes back behind you.' or '')
    self.diag:event('recovered', trailer and 'with trailer' or 'truck')
    return true
  end

  -- Why the trailer out cannot go to place ('base' or 'depot') now, or nil.
  function c:trailerStoreProblem(place)
    if self.bulkLoad then return 'Unload your bulk fuel first.' end
    local extended = self:depotExtraRigProblem()
    if extended then return extended end
    if not self.trailer or not self.trailerOut or not self.profile or self.error then return 'Your trailer is not out.' end
    if self.hire then return self:awayText() end
    if place == 'base' and not self:homeSpot() then return 'You need a base of operations (or a corp\'s yard) for that.' end
    if place == 'base' and not self:trailerSpotFree() then return 'Your base already has a trailer in its spot.' end
    if place ~= 'base' and place ~= 'depot' then return 'Store it at your base or the depot.' end
    local fee = self:trailerMoveFee(place)
    if fee > 0 and not self:canAfford(fee) then
      return 'Not enough money. You need ' .. dollars(fee - self.profile.progression.balance) .. ' more.'
    end
    return nil
  end

  -- Park at base (free there), Send to base (the haulier's fee away from it) or Store at depot.
  -- With part of the job in the trailer it asks once first, then the whole job is lost and the
  -- abandon fee charged.
  function c:storeTrailer(place)
    if place == 'physical' then return self:storePhysicalTrailer(false) end
    local problem = self:trailerStoreProblem(place)
    if problem then
      self.trailerFeedback = problem
      return false
    end
    if inTrailer(self) > 0 and self.storeArmed ~= place then
      self.storeArmed = place
      self.trailerFeedback = 'Warning: your trailer has part of your job in it. Storing it loses the whole load and costs '
        .. dollars(jobs.ABANDON_FEE) .. '. Press Confirm to go ahead.'
      return false
    end
    local fee = self:trailerMoveFee(place)
    if fee > 0 and not self:spend(fee, 'trailer_storage') then
      self.trailerFeedback = 'Not enough money.'
      return false
    end
    local lost = ''
    if inTrailer(self) > 0 then
      local abandon = self:dropJob('trailer_stored')
      lost = ' Your load is lost' .. (abandon > 0 and (' and that cost ' .. dollars(abandon)) or '') .. '.'
    end
    stow(self, 'stored', place)
    self:homeRigEquipmentChanged('stored lead and pending train')
    if place == 'base' and self.depotSite and self.depotSite.depot and not self.mp then self:allocateDepotBays() end
    self.trailerFeedback = 'Your ' .. self.trailer.name .. ' is ' .. placeName(place)
      .. (fee > 0 and (', for ' .. dollars(fee)) or '') .. '.' .. lost
    self:autoSaveSoon('storing your trailer')
    return true
  end

  function c:cancelStoreTrailer()
    self.storeArmed = false
    self.trailerFeedback = nil
    return true
  end

  -- Hitch from base (free there), Have it delivered (the haulier's fee away from the base) or Bring
  -- out from the depot: puts the stored trailer behind the car. Paid once it is out.
  function c:bringOutTrailer(delivery)
    local t = self.trailer
    if not t or not t.stored then return false end
    local problem = self:trailerProblem()
    local place = t.at or 'depot'
    -- After a robber chase the trailer comes back free; if it couldn't, bringing it out here is free too (thief.lua).
    local bay = not delivery and t.parking and self:insideFleetDepot() and t.parking.bay
    local fee = (bay or self.trailerComesFree) and 0 or self:trailerMoveFee(place)
    if not problem and fee > 0 and not self:canAfford(fee) then
      problem = 'Not enough money. You need ' .. dollars(fee - self.profile.progression.balance) .. ' more.'
    end
    if problem then
      self.trailerFeedback = problem
      return false
    end
    local ready, spawnProblem = self:spawnTrailer(delivery)
    if not ready then
      self.trailerFeedback = spawnProblem or 'Could not bring your trailer out. Try again in a moment. You have not been charged.'
      return false
    end
    if fee > 0 then self:spend(fee, 'trailer_storage') end
    self.trailerComesFree = nil
    -- A job's cargo in it goes on with it.
    self:applyWeight()
    self.trailerFeedback = bay and ('Your ' .. t.name .. ' is in bay ' .. bay .. '. Drive to it and hitch it.')
      or 'Your ' .. t.name .. ' is behind your car' .. (fee > 0 and (', for ' .. dollars(fee)) or '')
      .. ': back up to it slowly and it hitches itself.'
    self:autoSaveSoon('bringing your trailer out')
    return true
  end

  -- A parked trailer by its place on Your trailers, from 1, or nil.
  local function spareAt(self, index)
    if type(index) ~= 'number' then return nil end
    return (self.spareTrailers or {})[index]
  end

  -- Use this trailer: parked trailer index becomes the one in use, while none is out. The one that
  -- was in use takes its place on the list.
  function c:switchTrailer(index)
    local spare = spareAt(self, index)
    if not spare or not self.trailer or self.trailerOut then return false end
    self.spareTrailers[index] = self.trailer
    self.trailer = spare
    self.sellArmed, self.storeArmed, self.spareSellArmed = false, false, nil
    self.trailerFeedback = 'Your ' .. spare.name .. ' is ready to bring out.'
    return true
  end

  -- Hitch on Your trailers: uses parked trailer index and brings it out (free at the base, the
  -- haulier's or depot's fee elsewhere), while none is out.
  function c:hitchSpareTrailer(index, delivery)
    if self.trailerOut or not spareAt(self, index) then return false end
    local problem = self:trailerProblem()
    if problem then
      self.trailerFeedback = problem
      return false
    end
    if not self:switchTrailer(index) then return false end
    if self:bringOutTrailer(delivery) then return true end
    self.trailer, self.spareTrailers[index] = self.spareTrailers[index], self.trailer
    return false
  end

  -- Why Swap cannot be pressed for parked trailer index now, or nil: at the base, the trailer out
  -- parks and that one comes out, both for free.
  function c:trailerSwapProblem(index)
    if self.bulkLoad then return 'Unload your bulk fuel first.' end
    local extended = self:depotExtraRigProblem()
    if extended then return extended end
    local spare = spareAt(self, index)
    if not spare or spare.at ~= 'base' then return 'That trailer is not at your base.' end
    if not self.trailerOut then return 'Your trailer is not out.' end
    if not self:atHome() then return 'Drive to your base to swap trailers.' end
    return self:trailerProblem()
  end

  function c:swapTrailers(index)
    local problem = self:trailerSwapProblem(index)
    if problem then
      self.trailerFeedback = problem
      return false
    end
    local armed = 'swap' .. index
    if inTrailer(self) > 0 and self.storeArmed ~= armed then
      self.storeArmed = armed
      self.trailerFeedback = 'Warning: your trailer has part of your job in it. Swapping it loses the whole load and costs '
        .. dollars(jobs.ABANDON_FEE) .. '. Press Confirm to go ahead.'
      return false
    end
    local lost = ''
    if inTrailer(self) > 0 then
      local abandon = self:dropJob('trailer_stored')
      lost = ' Your load is lost' .. (abandon > 0 and (' and that cost ' .. dollars(abandon)) or '') .. '.'
    end
    local parked = self.trailer
    stow(self, 'swap', 'base')
    self.trailer, self.spareTrailers[index] = self.spareTrailers[index], parked
    if not self:spawnTrailer() then
      self.trailerFeedback = 'Parked your ' .. parked.name .. ', but could not bring the other one out. Press Hitch from base to try again.' .. lost
      self.trailer.stored, self.trailer.at = true, 'base'
      return false
    end
    self.trailerFeedback = 'Parked your ' .. parked.name .. '. Your ' .. self.trailer.name
      .. ' is behind your car: back up to it slowly and it hitches itself.' .. lost
    self:autoSaveSoon('swapping trailers')
    return true
  end

  -- Sell: a stored trailer only, for SELL_SHARE of what was paid less its repair. Asks once first.
  -- The first parked trailer, if any, becomes the one in use.
  function c:sellTrailer()
    local t = self.trailer
    if not t or not t.stored or not self.profile or self.error then return false end
    local price = M.salePrice(t.paid, self:trailerRepairCost())
    if not self.sellArmed then
      self.sellArmed, self.spareSellArmed = true, nil
      self.trailerFeedback = 'Press Confirm sale to sell your ' .. t.name .. ' for ' .. dollars(price) .. '.'
      return false
    end
    if not self:dropDepotAsset(t) then return false end
    self:addMoney(price)
    self:cashSound()
    if self.retireBill then self:retireBill('tow:',t.assetId) end
    self.trailer, self.sellArmed = table.remove(self.spareTrailers or {}, 1), false
    self.trailerFeedback = 'Sold your ' .. t.name .. ' for ' .. dollars(price) .. '.'
    self:autoSaveSoon('selling your trailer')
    self.diag:event('trailer_sold', t.model .. ' ' .. price)
    return true
  end

  -- What a parked trailer sells for: SELL_SHARE of what was paid, less the repair it needs.
  local function spareSale(self,t)
    if self.policyActive and self:policyActive() then return M.salePrice(t.paid,self:policyCost('tow:'..tostring(t.assetId),t.damage,t.paid)) end
    return M.salePrice(t.paid, pricing.repairCost(t.damage or 0, t.paid))
  end

  -- Sell on Your trailers: parked trailer index, asking once first.
  function c:sellSpareTrailer(index)
    local t = spareAt(self, index)
    if not t or not self.profile or self.error then return false end
    local price = spareSale(self,t)
    if self.spareSellArmed ~= index then
      self.spareSellArmed, self.sellArmed = index, false
      self.trailerFeedback = 'Press Confirm sale to sell your ' .. t.name .. ' for ' .. dollars(price) .. '.'
      return false
    end
    if not self:dropDepotAsset(t) then return false end
    self:addMoney(price)
    self:cashSound()
    if self.retireBill then self:retireBill('tow:',t.assetId) end
    table.remove(self.spareTrailers, index)
    self.spareSellArmed = nil
    self.trailerFeedback = 'Sold your ' .. t.name .. ' for ' .. dollars(price) .. '.'
    self:autoSaveSoon('selling your trailer')
    self.diag:event('trailer_sold', t.model .. ' ' .. price)
    return true
  end

  -- What repairing the trailer's damage costs now: half at the base, as for cars.
  function c:trailerRepairPrice()
    local t = self.trailer
    if not t then return 0 end
    if self.policyActive and self:policyActive() then return self:trailerRepairCost() end
    return self.repairPrice and self:repairPrice(t.damage or 0, t.paid) or pricing.repairCost(t.damage or 0, t.paid)
  end

  -- Repair trailer: pays for the damage it had when stored or saved. Damage it picks up while out
  -- shows on it, and is added once it is stored.
  function c:repairTrailer()
    if self.policyActive and self:policyActive() then return self:policyAction('quote') end
    local t = self.trailer
    if not t or not self.profile or self.error then return false end
    local cost = self:trailerRepairPrice()
    if cost <= 0 then
      self.trailerFeedback = self.trailerOut and 'Store your trailer to have its damage repaired.' or 'Your trailer needs no repair.'
      return false
    end
    if not self:spend(cost, 'trailer_repair') then
      self.trailerFeedback = 'Not enough money. You need ' .. dollars(cost - self.profile.progression.balance) .. ' more.'
      return false
    end
    t.damage = nil
    self.trailerFeedback = 'Trailer repaired for ' .. dollars(cost) .. '.'
    self:autoSaveSoon('repairing your trailer')
    return true
  end

  function c:connectedDepotRig(describe)
    local truck = self.ownedParts and self.ownedParts.id
    local graph = self.depotConnections or {}
    local seen, queue, parts, extra, commercial, missing = {}, {}, {}, {}, {}, {}
    if truck then seen[truck], queue[1] = true, truck end
    for _, id in ipairs(queue) do
      for other in pairs(graph[id] or {}) do
        if not seen[other] then seen[other] = true; queue[#queue + 1] = other; parts[#parts + 1] = other end
      end
    end
    local chain = {}
    if self.trailerOut then chain[1] = self.trailerOut end
    for _, el in ipairs(self.train or {}) do chain[#chain + 1] = el.out end
    local prior = truck
    for _, out in ipairs(chain) do
      if out.hitched and prior then
        commercial[out.id] = true
        if graph[prior] and not graph[prior][out.id] then missing[#missing + 1] = out.id end
      else
        missing[#missing + 1] = out.id
      end
      prior = out.id
    end
    local pending = {}
    for _, id in ipairs(parts) do
      if not commercial[id] then
        local row = self:depotAssetByObject(id)
        local rejected = self.depotLastCouplingRejection
        local owned = row and row.record.model and row.record.stored
        if owned and not (rejected and rejected.id == id) then pending[#pending + 1] = id
        else extra[#extra + 1] = id end
      end
    end
    table.sort(parts); table.sort(extra); table.sort(pending)
    local rig = { truck = truck, physical = parts, commercial = commercial, extra = extra, pending = pending, missing = missing,
      last = self.depotLastCoupling, graph = graph }
    if describe then
      rig.capacityByObject = {}
      for _, out in ipairs(chain) do
        if commercial[out.id] then rig.capacityByObject[out.id] = out.space or {} end
      end
      rig.truckAsset = self.depotActiveCarId
      rig.complete = #missing == 0
      rig.lastRejected = self.depotLastCouplingRejection
    end
    return rig
  end

  function c:forgetDepotCouplers(id)
    local graph = self.depotConnections
    if not graph or not graph[id] then return end
    for port in pairs(graph[id]) do if graph[port] then graph[port][id] = nil end end
    graph[id] = nil
  end

  function c:depotExtraRigProblem()
    if self.mp or not self.depotSite or not self.depotSite.depot then return end
    local rig = self:connectedDepotRig()
    if #rig.extra > 0 then
      return 'Disconnect non-commercial equipment before using this action. It can be towed but carries no career freight.'
    end
    if #rig.pending > 0 then return 'Wait for the connected owned equipment to register for freight.' end
  end

  local function reconcileNextAttachment(self)
    local truck = self.ownedParts.id
    local lead, ambiguity = ownedAttachment(self, truck)
    local out, train = self.trailerOut, self.train or {}
    local row = lead
    if not row and not ambiguity then row, ambiguity = ownedAttachment(self, depotTrainTail(self)) end
    if not row then
      if ambiguity then self.depotLastCouplingRejection = { reason = ambiguity } end
      return false
    end
    local record, index = row.record
    for i, t in ipairs(self.spareTrailers or {}) do if t == record then index = i; break end end
    local function reject(why)
      self.depotLastCoupling = { id = row.id, reason = why }
      self.depotLastCouplingRejection = self.depotLastCoupling
      return false
    end
    if not lead then
      if not index then return reject('This trailer is not available in Your trailers.') end
      local problem = rigAddProblem(self, index, false, row)
      if problem then return reject(problem) end
      if registerDepotSpare(self, row, index) then return true end
      return reject('The parked trailer could not be activated.')
    end
    if not index and self.trailer ~= record then return reject('This trailer is not available in Your trailers.') end
    if inTrailer(self) > 0 then return reject('Deliver the loaded trailer before changing commercial equipment.') end
    local hitch = M.hitchOf(record.model, record.config)
    if M.isDolly(record.model) or hitch and not M.hitches(self.ownedParts)[hitch] then
      return reject('This is not a compatible lead trailer.')
    end
    if out then
      if out.hitched or #train > 0 or self.trainComing then return reject('Disconnect the previous commercial rig before swapping.') end
      local connected = (self.depotConnections or {})[out.id]
      if connected and next(connected) then return reject('Disconnect the previous trailer before swapping.') end
      if not self:storeTrailer('physical') then return reject(self.trailerFeedback or 'Park the old trailer in a bay first.') end
    end
    if not releaseConnectedTrailer(self, row) then return reject('The parked trailer could not be activated.') end
    if index then
      if self.trailer then self.spareTrailers[index] = self.trailer else table.remove(self.spareTrailers, index) end
    end
    self.trailer = record
    activateLead(self, record, row.id, true)
    self.foreignTrailer = nil
    return finishDepotRegistration(self, row, 'commercial_lead')
  end

  function c:reconcileDepotCoupling()
    if not self.arrived or not self:insideFleetDepot() or not self.depot.verified or self.onFoot
        or not self.ownedParts or self:trailerProblem(true) or self.trailerReturning or self.insideDepotRigHold
        or self.pendingFreightTake then return end
    local changed
    for _ = 1, M.TRAIN_BEHIND + 1 do
      if not reconcileNextAttachment(self) then break end
      changed = true
    end
    return changed
  end

  local function physicalStoreProblem(self, out, automatic)
    if not out or out.hitched then return 'Disconnect the trailer before parking.' end
    local links = self.depotConnections and self.depotConnections[out.id]
    if links and next(links) then return 'Disconnect the equipment around this trailer first.' end
    if inTrailer(self) > 0 then return 'This trailer is required for your active delivery.' end
    if self.pendingFreightTake or self.trainComing or self.trailerReturning or automatic and self.insideDepotRigHold then
      return 'Wait for the freight or equipment transition to finish.'
    end
    return self:trailerProblem(automatic)
  end

  local function parkPhysicalTrailer(self, record, out, parking)
    local prior = record.parking
    record.parking = parking
    if not self:adoptDepotAsset(record, out.id) then
      record.parking = prior
      return false
    end
    local damage = (record.damage or 0) + (out.damage or 0)
    record.damage, record.stored, record.at = damage > 0 and damage or nil, true, 'base'
    record.assetId, record.parkingSize = parking.id, self:parkingSize(out.id) or record.parkingSize
    return true
  end

  function c:storePhysicalTrailer(automatic, tailOnly)
    local train = self.train or {}
    local tail = train[#train]
    if tailOnly and not tail then return false end
    local out = tail and tail.out or self.trailerOut
    local record = tail and tail.t or self.trailer
    if not record then return false end
    local problem = physicalStoreProblem(self, out, automatic)
    if tail and #(self.spareTrailers or {}) >= M.PARKED_RECORD_LIMIT then problem = 'No spare trailer records are available.' end
    local parking
    if not problem then parking, problem = self:findDepotParking(out.id, 'trailer', record.assetId, automatic) end
    if problem then
      if not automatic then self.trailerFeedback = problem end
      return false
    end
    if not parkPhysicalTrailer(self, record, out, parking) then
      self.trailerFeedback = 'Could not secure the trailer in that bay.'
      return false
    end
    if tail then
      table.remove(train)
      self.spareTrailers = self.spareTrailers or {}
      table.insert(self.spareTrailers, record)
    else
      self.trailerOut = nil
    end
    self.storeArmed, self.appliedWeight, self.trailerFeedback = false, nil, nil
    self.depotParkingCandidate, self.depotBayGuide = nil, nil
    self:homeRigEquipmentChanged('parked equipment in ' .. parking.bay)
    self:applyWeight(true)
    self:showFlash('trailer_stored', 'Trailer stored', record.name .. '\nParking bay ' .. parking.bay)
    self:saveNowOrSoon('parking your trailer')
    return true
  end

  function c:watchDepotTrailerParking()
    local train = self.train or {}
    local tail = train[#train]
    local out = tail and tail.out or self.trailerOut
    local record = tail and tail.t or self.trailer
    local bay, unit
    if not self.mp and self.depotSite and self.depotSite.depot and out and record and not out.hitched
        and out.detachedAt and self.clock - out.detachedAt >= 2
        and (not self.garage.exists or self.garage:exists(out.id)) then
      local eligible, _, _, geometry = self:depotParkingEligibility(out.id, record.assetId, true)
      bay, unit = eligible, geometry
    end
    if not bay then self.depotParkingCandidate, self.depotParkingRestriction = nil, nil; return end
    local candidate = self.depotParkingCandidate
    if not candidate or candidate.id ~= out.id or candidate.bay ~= bay.id then
      candidate = { id = out.id, bay = bay.id, since = self.clock }
      self.depotParkingCandidate = candidate
    end
    if self.clock - candidate.since < 4 then return end
    local truck = self.ownedParts and self.garage:depotVehicleGeometry(self.ownedParts.id)
    if not truck then self.depotParkingRestriction = 'Waiting for the active truck position.'; return end
    local gap = math.sqrt((truck.cx - unit.cx)^2 + (truck.cy - unit.cy)^2)
    local clearance = math.max(10, truck.halfLength + unit.halfLength + 3)
    candidate.truckDistance, candidate.requiredDistance = gap, clearance
    if gap < clearance then return end
    local problem = physicalStoreProblem(self, out, true)
    if problem then
      self.depotParkingRestriction = problem
      if inTrailer(self) > 0 and not out.storageWarned then
        out.storageWarned = true
        self:showFlash('cancelled', 'Trailer cannot be stored', problem)
      end
      return
    end
    if self:storePhysicalTrailer(true) then self.depotParkingRestriction = nil end
  end

  -- Called by the game's coupler hooks: a and b are the two vehicles' ids.
  function c:couplerChanged(a, b, attached)
    if a and b and a ~= b and not self.mp then
      self.depotConnections = self.depotConnections or {}
      local graph = self.depotConnections
      graph[a], graph[b] = graph[a] or {}, graph[b] or {}
      graph[a][b], graph[b][a] = attached and true or nil, attached and true or nil
      if not next(graph[a]) then graph[a] = nil end
      if not next(graph[b]) then graph[b] = nil end
    end
    self:depotFleetCoupled(a, b, attached)
    if attached and self.trailerOut and (a == self.trailerOut.id or b == self.trailerOut.id) then self.depotBayGuide = nil end
    if a ~= b and trainCoupler(self, a, b, attached) then return end
    local carId = self.ownedParts and self.ownedParts.id
    if carId == nil or a == b or (a ~= carId and b ~= carId) then return end
    local other = a == carId and b or a
    local out = self.trailerOut
    if out and other == out.id then
      if out.hitched ~= attached then
        out.hitched = attached
        out.detachedAt, out.storageWarned = not attached and self.clock or nil, nil
        self.appliedWeight = nil
        -- The hitch jolts it as it couples: it settles from here, keeping the damage it has.
        if attached then
          if out.awaitingHitch then out.awaitingHitch, out.settleUntil = nil, nil end
          self:settleTrailer(out, M.SETTLE_SECONDS, true)
        end
        if attached then self.trailerFeedback = nil end
        self.diag:event(attached and 'trailer_hitched' or 'trailer_unhitched', tostring(other))
      end
      return
    end
    self.foreignTrailer = attached and other or (self.foreignTrailer ~= other and self.foreignTrailer or nil)
  end

  -- Called every tick: brings a saved trailer back out once the car is back, checks the trailer
  -- is still in the world and reads its damage.
  function c:watchDepotTrailerCleanup()
    local out, record = self.trailerOut, self.trailer
    if self.mp or not out or not record or out.hitched or self.insideDepotRigHold or self.trailerReturning or self.trainComing
        or (self.train and #self.train > 0) or (self.load and self.load.trailerUnits or 0) > 0 or self.pendingTrailerParts
        or not self.depot or not self.depot.distance or self.depot.distance < 380 or not self.depot.frame
        or not self.garage.depotVehicleGeometry or not self.depotSite or not self.depotSite.depot then return end
    local graph = self.depotConnections and self.depotConnections[out.id]
    local active = self.lastSample and self.lastSample.vehicle
    if graph and next(graph) or active and active.id == out.id or not out.detachedAt
        or self.clock - out.detachedAt < 10 or self.pendingFreightTake then return end
    local position = self.garage:depotVehicleGeometry(out.id)
    if not position or position.speed > 0.12 then return end
    local x, y = depotLayout.localPoint(self.depot.frame, position.cx, position.cy)
    local data = self.depotSite.depot
    if not depotLayout.contains(depotLayout.rectangles(data.bays, depotLayout.savedDesign(data)), x, y, 0) then return end
    local size, damage = self:parkingSize(out.id), self:trailerDamage()
    if not self.garage:removeVehicle(out.id) then return end
    self.trailerOut, self.appliedWeight = nil, nil
    record.stored, record.at, record.damage, record.parkingSize = true, 'base', damage > 0 and damage or nil, size or record.parkingSize
    self.depotLastCleanup = { id = out.id, asset = record.assetId, bay = record.parking and record.parking.bay }
    self:allocateDepotBays()
    self:autoSaveSoon('returning the inactive depot trailer')
  end

  function c:watchTrailer()
    local t = self.trailer
    if not t or not self.garage then return end
    self:watchTrailerParts()
    local out = self.trailerOut
    if not out and self.trailerReturning then
      returnTrailer(self, t)
      return
    end
    if not out then
      if t.stored or self.trailerRestored or self.state ~= 'READY' or not self.arrived or not self.ownedParts
        or self.respawned or self.partsCheckDue or self.hire or self.onFoot then return end
      local vehicle = self.lastSample and self.lastSample.valid and self.lastSample.vehicle
      if not vehicle or vehicle.id ~= self.ownedParts.id then return end
      -- Not while the car is still settling in (dropping onto its springs, or Earth putting it
      -- down as the terrain loads): the trailer comes out behind it once it stands where it stays.
      if self.settleUntil and (self.clock or 0) < self.settleUntil then return end
      -- A trailer saved out comes back behind the car, once; if it cannot, it is stored.
      local restore = self.insideDepotRigHold
      if restore and ((restore.failures or 0) >= 4 or self.clock < (restore.retryAt or 0)) then return end
      self.trailerRestored = true
      if self:spawnTrailer() then
        if restore then restore.failures = 0 end
        self:applyWeight()
      elseif restore then
        self.trailerRestored = false
        restore.retryAt, restore.failures = self.clock + 3, (restore.failures or 0) + 1
        restore.coupling = 'waiting for a safe trailer spawn'
      else t.stored, t.at = true, fallbackPlace(self) end
      return
    end
    if self.clock - (out.checkedAt or -math.huge) < M.CHECK_SECONDS then return end
    out.checkedAt = self.clock
    if self.garage.exists and not self.garage:exists(out.id) then
      -- Gone from the world (it fell through the ground as Earth streamed it, or the map let go of
      -- it). With part of the job in it, that is not the player's doing: the job is kept, and the
      -- trailer comes back behind the car with its load once the car stands still. Empty, it goes
      -- back to the garage, for free.
      if inTrailer(self) > 0 then
        unhook(self, out)
        self.diag:event('trailer_lost', 'returning #' .. tostring(out.id), 'W')
        self:showFlash('cancelled', 'TRAILER LOST', 'Your trailer fell out of the world, but your job is kept. Stop on the road'
          .. ' and it comes back behind you with its load. If your truck fell too, press Recover rig on the Route tab.')
        return
      end
      local place = fallbackPlace(self)
      stow(self, 'lost', place)
      self:showFlash('cancelled', 'TRAILER LOST', 'Your trailer was taken ' .. (place == 'base' and 'to your base' or 'to the depot')
        .. '. Bring it out on the Garage tab.')
      return
    end
    local inspected = self.garage:inspect(out.id)
    if inspected then self:readTrailerDamage(out, inspected.damage) end
    self:mendTrailer(out)
  end

  -- A teleport leaves the trailer behind, so it is taken to the base (or the depot), for free.
  -- Relocating drops the job anyway, and a dangerous contract only ever loads the car.
  function c:trailerTeleported()
    if not self.trailerOut and self.trailerReturning and self.trailer and not self.trailer.stored then
      self.trailerReturning = nil
      self.trailer.stored, self.trailer.at = true, fallbackPlace(self)
    end
    if not self.trailerOut then return '' end
    local place = fallbackPlace(self)
    stow(self, 'teleport', place)
    return ' Your trailer was taken ' .. (place == 'base' and 'to your base' or 'to the depot') .. ': bring it out on the Garage tab.'
  end

  -- Puts the job's share of the weight on the trailer. Returns the kg left for the car.
  function c:applyTrailerWeight(kg, good)
    local out, load = self.trailerOut, self.load or self.bulkLoad
    local units = load and load.trailerUnits or 0
    -- The road train behind the lead carries its share: the rest stays on the lead.
    local shares = self:trainShares(units, good)
    for i, el in ipairs(self.train or {}) do
      local share = shares[i + 1] or 0
      if self.cargo and self.cargo.setWeightOn then
        local fluid = { litres = 0, density = 1, tanks = {} }
        local trainKg = (good and share > 0) and share * good.kg or 0
        if good and good.kind == 'fluid' and share > 0 then
          fluid.litres, fluid.density, trainKg = share * good.litres, good.kg / good.litres, 0
        end
        local hitch = M.isDolly(el.t.model) and 'fifthwheel' or (M.hitchOf(el.t.model, el.t.config) or 'fifthwheel')
        local ok, why = self.cargo:setWeightOn(el.out.id, trainKg, {}, fluid, M.HITCH_SHARE[hitch])
        if not ok then self.bulkWeightFailed=true; self.diag:event('train_weight_failed', tostring(why), 'W') end
      end
      kg = kg - ((good and share > 0) and math.min(kg, share * good.kg) or 0)
      units = units - share
    end
    local trailerKg = (good and units > 0) and math.min(kg, units * good.kg) or 0
    -- The car may respawn before the trailer. Its reserved cargo must never fall back onto the car.
    if not out or not self.cargo or not self.cargo.setWeightOn then
      if self.bulkLoad and self.bulkLoad.trailerUnits>0 then self.bulkWeightFailed=true end
      return kg - trailerKg
    end
    local fluid = { litres = 0, density = 1, tanks = {} }
    if good and good.kind == 'fluid' and units > 0 then
      fluid.litres, fluid.density = units * good.litres, good.kg / good.litres
    end
    local t = self.trailer
    local hitch = t and M.hitchOf(t.model, t.config)
    -- A tanker with a Load Volume setting (the game's own tankers) carries its fluid by that
    -- setting, so the game weighs it and sloshes it; the mod adds nothing of its own on top.
    if (not good or good.kind == 'fluid') and self:trailerLoadVolume(out, fluid.litres) then
      trailerKg, fluid = 0, { litres = 0, density = 1, tanks = {} }
    end
    local ok, why = self.cargo:setWeightOn(out.id, trailerKg, {}, fluid, M.HITCH_SHARE[hitch or 'ball'])
    if not ok then self.bulkWeightFailed=true; self.diag:event('trailer_weight_failed', tostring(why), 'W') end
    return kg - ((good and units > 0) and math.min(kg, units * good.kg) or 0)
  end

  -- Sets the trailer's Load Volume to litres, when it has that setting: true when it does (the
  -- game then carries the fluid), false when it has none or it could not be set. Changing it
  -- respawns the trailer where it stands, which leaves it as new, so the damage it had is kept
  -- owed first; then it hitches again and the player stays in their car. Asked once for each
  -- amount, so a respawn the game did not take is not asked for over and over; any other respawn
  -- of the trailer lets it be asked again (watchTrailerParts), as that may have changed it.
  function c:trailerLoadVolume(out, litres)
    if not self.garage or not self.garage.loadVolume then return false end
    local setting = self.garage:loadVolume(out.id)
    if not setting then return false end
    litres = math.max(0, math.floor((litres or 0) + 0.5))
    if setting.max and setting.max > 0 then litres = math.min(litres, setting.max) end
    if math.abs(setting.value - litres) < 1 then out.loadVolumeAsked = nil; return true end
    if out.loadVolumeAsked == litres then return true end
    if not self.garage.setLoadVolume then return false end
    local t = self.trailer
    local inspected = self.garage.inspect and self.garage:inspect(out.id)
    if inspected then self:readTrailerDamage(out, inspected.damage) end
    local ok, why, detail = self.garage:setLoadVolume(out.id, setting.name, litres)
    if not ok then
      self.diag:event('trailer_load_volume_failed', tostring(why) .. (detail and (': ' .. detail) or ''), 'W')
      return false
    end
    if t then
      t.damage = self:trailerDamage()
      if t.damage <= 0 then t.damage = nil end
    end
    out.damage, out.baseline, out.loadVolumeAsked, out.loadVolumeRespawn = 0, nil, litres, true
    -- The respawned trailer, with its load, drops onto its legs and couples again: it settles.
    self:settleTrailer(out)
    out.returnDriverUntil = (self.clock or 0) + M.RETURN_DRIVER_SECONDS
    if self.ownedParts and self.garage.enter then self.garage:enter(self.ownedParts.id) end
    if self.garage.hitch then self.garage:hitch(out.id) end
    self.diag:event('trailer_load_volume', string.format('%s %d L', setting.name, litres))
    return true
  end

  -- Why the job cannot be delivered for the trailer, or nil.
  function c:trailerDeliveryProblem()
    if (self.load and self.load.trailerUnits or 0) > 0 and self.depotSite and self.depotSite.depot
        and #self:connectedDepotRig().missing > 0 then
      return 'Reconnect the registered trailer chain carrying this load before delivering.'
    end
    if inTrailer(self) > 0 and not (self.trailerOut and self.trailerOut.hitched) then
      return 'Hitch your trailer first: part of the load is in it.'
    end
    if inTrailer(self) > 0 and self.trainComing and #self.trainComing > 0 then
      return 'Wait for your road train to come back behind you: part of the load is in it.'
    end
    local shares = self:trainShares(inTrailer(self), self.bulkLoad and goods.get('fuel') or self.load and goods.get(self.load.good))
    for i, el in ipairs(self.train or {}) do
      if (shares[i + 1] or 0) > 0 and not el.out.hitched then
        return 'Hitch your ' .. el.t.name .. ' first: part of the load is in it.'
      end
    end
    return nil
  end

  -- Why Save cannot keep the trailer as it is, or nil.
  function c:trailerSaveProblem()
    local extended = self:depotExtraRigProblem()
    if extended then return extended, 'unregistered_rig' end
    if self.pendingTrailer then return 'Buy or undo the trailer on the Garage tab before saving.' end
    if self.pendingTrailerParts then return 'Pay for or undo your trailer parts on the Garage tab before saving.' end
    -- Only a synchronous insurance checkpoint can include loose owned equipment.
    -- Purchases, parts bills, foreign equipment and ordinary saves keep their guards.
    local repair=self.survey and self.survey.committing
    local function loose(out,t)
      return out and not out.hitched and not (repair and t and t.assetId and out.id)
    end
    if loose(self.trailerOut,self.trailer) then
      return 'Hitch your trailer, or store it on the Garage tab, before saving.'
    end
    for _, el in ipairs(self.train or {}) do
      if loose(el.out,el.t) then return 'Hitch your ' .. el.t.name .. ', or park it on the Garage tab, before saving.' end
    end
    return nil
  end

  -- The road train behind the lead as Save keeps it (out, or coming back), or nil when there is none.
  function c:savedTrain()
    local list = {}
    local function keep(t, damage)
      list[#list + 1] = { model = t.model, config = t.config, name = t.name, paid = t.paid, maxKg = t.maxKg,
        damage = damage and damage > 0 and math.min(9007199254740991, damage) or nil, stored = false, assetId = t.assetId, parking = t.parking, parkingSize = t.parkingSize }
    end
    for _, el in ipairs(self.train or {}) do keep(el.t, (el.t.damage or 0) + (el.out.damage or 0)) end
    for _, t in ipairs(self.trainComing or {}) do keep(t, t.damage) end
    return #list > 0 and list or nil
  end

  -- The trailer in use as Save keeps it, or nil.
  function c:savedTrailer()
    local t = self.trailer
    if not t then return nil end
    local damage = self:trailerDamage()
    return { model = t.model, config = t.config, name = t.name, paid = t.paid, maxKg = t.maxKg,
      damage = damage > 0 and math.min(9007199254740991, damage) or nil, stored = t.stored == true,
      at = t.stored and t.at or nil, assetId = t.assetId, parkingSize = t.parkingSize, parking = t.parking }
  end

  -- The parked trailers as Save keeps them, or nil when there are none.
  function c:savedSpareTrailers()
    local list = {}
    for _, t in ipairs(self.spareTrailers or {}) do
      list[#list + 1] = { model = t.model, config = t.config, name = t.name, paid = t.paid, maxKg = t.maxKg, damage = t.damage,
        stored = true, at = t.at or 'depot', assetId = t.assetId, parkingSize = t.parkingSize, parking = t.parking }
    end
    return #list > 0 and list or nil
  end

  -- Detached empty equipment is parked in the checkpoint only. Keep the live
  -- rig unchanged. Loaded or registered combinations retain their cargo layout.
  function c:saveRig()
    local lead,spares,train=self:savedTrailer(),self:savedSpareTrailers(),self:savedTrain()
    local units=self.survey and self.survey.committing
    -- A queued train needs its lead on reload, even when empty.
    if units and lead and inTrailer(self)==0 and not (self.trainComing and #self.trainComing>0) then
      local function park(t) t.stored,t.at=true,'depot' end
      if #units==1 and self.trailerOut and not self.trailerOut.hitched then park(lead) end
      local first=self.train and self.train[#units]
      if train and first and (lead.stored or not first.out.hitched) then
        spares=spares or {}
        for i=#units,#train do
          park(train[i])
          spares[#spares+1]=train[i]
          train[i]=nil
        end
        if #train==0 then train=nil end
      end
    end
    return lead,spares,train
  end

  -- The Trailer card on the Garage tab.
  function c:trailerView()
    local t, out = self.trailer, self.trailerOut
    local problem = self:trailerProblem()
    local balance = self.profile and self.profile.progression.balance or 0
    local rig = not self.mp and self.depotSite and self.depotSite.depot and self:connectedDepotRig()
    local extended
    if rig then
      if #rig.extra > 0 then
        local rejected = self.depotLastCouplingRejection
        if rejected then
          for _, id in ipairs(rig.extra) do if id == rejected.id then extended = rejected.reason; break end end
        end
        extended = extended or 'Extra connected equipment can be towed but adds no commercial cargo or pay.'
      elseif #rig.pending > 0 then
        extended = self.depotLastCouplingRejection and self.depotLastCouplingRejection.reason
          or 'Connected owned equipment is awaiting freight registration.'
      end
    end
    local view = { feedback = self.trailerFeedback, problem = problem, open = self.trailersOpen == true,
      extended = extended,
      foreign = self.foreignTrailer ~= nil and not (out and out.id == self.foreignTrailer),
      base = self:homeSpot() ~= nil, atBase = self:homeSpot() ~= nil and self:atHome() or false,
      spotFree = self:trailerSpotFree(), depotFee = M.DEPOT_FEE, allowed = self:trailersAllowed() }
    if self:homeSpot() and not view.atBase then view.haulFee = self:trailerMoveFee('base') end
    if t then
      local repair = self:trailerRepairCost()
      view.owned = {
        name = t.name, paid = t.paid, stored = t.stored == true, at = t.stored and (t.at or 'depot') or nil,
        out = out ~= nil, hitched = out and out.hitched or false,
        repair = repair > 0 and repair or nil, owed = self:trailerRepairPrice(),
        sale = M.salePrice(t.paid, repair), space = out and out.space or nil,
        loaded = inTrailer(self) > 0, returning = self.trailerReturning == true and not out,
      }
      local free = not self.hire
      view.bay = t.parking and t.parking.bay
      view.bayStatus = self:depotAssetIssue(t)
      view.bayAdvice = out and self:depotBayFeedback(out.id)
      view.physicalDepot = self:insideFleetDepot()
      if out then
        local train = self.train or {}
        local last = train[#train]
        view.physicalPark = view.physicalDepot and physicalStoreProblem(self, last and last.out or out, false) == nil
        view.parkAllowed = free and view.atBase and view.spotFree
        view.sendAllowed = free and view.base and not view.atBase and view.spotFree and self:trailerStoreProblem('base') == nil
        view.depotAllowed = free and self:trailerStoreProblem('depot') == nil
      else
        view.bringOutFee = (view.physicalDepot and view.bay or self.trailerComesFree) and 0 or self:trailerMoveFee(view.owned.at)
        view.bringOutAllowed = problem == nil and view.bringOutFee <= balance
        view.deliveryFee = self.trailerComesFree and 0 or self:trailerMoveFee(view.owned.at)
        view.deliveryAllowed = view.physicalDepot and view.bay and problem == nil and view.deliveryFee <= balance
      end
      view.storeArmed = self.storeArmed or nil
      view.sellAllowed = t.stored == true
      view.sellArmed = self.sellArmed == true
      view.repairAllowed = view.owned.owed > 0 and view.owned.owed <= balance
      -- Your trailers: the parked ones, each with Hitch (none out), Swap (one out, both at the
      -- base) and Sell.
      view.spares = {}
      for i, spare in ipairs(self.spareTrailers or {}) do
        local at = spare.at or 'depot'
        local row = { index = i, name = spare.name, paid = spare.paid, at = at, sale = spareSale(self,spare),
          sellArmed = self.spareSellArmed == i, bay = spare.parking and spare.parking.bay, bayStatus = self:depotAssetIssue(spare) }
        if out then
          row.swapShown = at == 'base' and view.atBase
          row.swapAllowed = row.swapShown and self:trailerSwapProblem(i) == nil
          row.swapArmed = self.storeArmed == 'swap' .. i
        else
          row.hitchFee = view.physicalDepot and row.bay and 0 or self:trailerMoveFee(at)
          row.hitchAllowed = problem == nil and row.hitchFee <= balance
          row.deliveryFee = self.trailerComesFree and 0 or self:trailerMoveFee(at)
          row.deliveryAllowed = view.physicalDepot and row.bay and problem == nil and row.deliveryFee <= balance
        end
        -- Add to rig: behind the lead trailer while it is out and hitched.
        row.dolly = M.isDolly(spare.model) or nil
        if out and out.hitched then
          row.rigShown = true
          local connected = connectedSpare(self, i)
          row.rigFee = (connected or view.physicalDepot and row.bay) and 0 or self:trailerMoveFee(at)
          row.rigProblem = rigAddProblem(self, i, false, connected)
          row.rigAllowed = row.rigProblem == nil
          row.rigDeliveryFee = self:trailerMoveFee(at)
          row.rigDeliveryAllowed = not connected and view.physicalDepot and row.bay and self:rigAddProblem(i, true) == nil
        end
        view.spares[i] = row
      end
      view.count, view.spareCount = self:trailerCount(), #view.spares
      -- The road train: the lead trailer, then each one behind it, with what each carries now.
      if out then
        local good = self.load and goods.get(self.load.good)
        local shares = self:trainShares(inTrailer(self), good)
        local function carried(units) return good and units and units > 0 and units * good.kg or nil end
        view.rig = { { name = t.name, hitched = out.hitched == true, kg = carried(shares[1]) } }
        view.train = {}
        for i, el in ipairs(self.train or {}) do
          view.rig[#view.rig + 1] = { name = el.t.name, hitched = el.out.hitched == true, dolly = M.isDolly(el.t.model) or nil,
            kg = carried(shares[i + 1]) }
          local problem = self:rigParkProblem(i)
          view.train[i] = { index = i, name = el.t.name, hitched = el.out.hitched == true, dolly = M.isDolly(el.t.model) or nil,
            parkFee = self:trailerMoveFee(self:trailerSpotFree() and 'base' or 'depot'), parkAllowed = problem == nil,
            parkProblem = problem }
        end
        if #view.train == 0 then view.train, view.rig = nil, nil end
      end
      view.trainComing = self.trainComing and #self.trainComing or nil
    end
    -- The trailer bill for a trailer picked in the vehicle menu.
    local pick = self.pendingTrailer
    if pick then
      view.bill = { name = pick.name, price = pick.price, maxKg = pick.maxKg, loads = pick.loads > 0 or nil,
        short = pick.price > balance and pick.price - balance or nil, payAllowed = self:buyPickedTrailerAllowed() }
    end
    view.picking = self.trailerPick and self.trailerPick.name or nil
    -- Trailer slots: how many, and the 5th to buy with a base or corp.
    view.slots = { allowed = self:trailersAllowed(), count = self:trailerCount() }
    if self:homeSpot() and not self.extraTrailerSlot then
      view.slots.buyPrice = M.SLOT_PRICE
      view.slots.buyNumber = M.BOUGHT_SLOTS
      view.slots.buyAllowed = self:trailerSlotProblem() == nil
    end
    view.buyProblem = self:trailerBuyProblem()
    view.buyAllowed = view.buyProblem == nil
    if self.trailersOpen then
      -- One card per trailer, cheapest first; a trailer sold with boxes or tanks has a button for each.
      view.offers = {}
      local cards, have = {}, M.hitches(self.ownedParts)
      local blocked = problem or view.buyProblem
      for i, offer in ipairs(self:trailerCatalogue()) do
        local card = cards[offer.name]
        if not card then
          card = { name = offer.name, preview = offer.preview, hitch = offer.hitch, hitchName = M.HITCHES[offer.hitch],
            hitchFound = offer.hitch == nil or have[offer.hitch] == true, maxKg = offer.maxKg, room = roomText(offer), buys = {} }
          cards[offer.name] = card
          view.offers[#view.offers + 1] = card
        end
        card.buys[#card.buys + 1] = { index = i, fit = offer.fit, room = roomText(offer), price = offer.price,
          short = offer.price > balance and offer.price - balance or nil,
          allowed = blocked == nil and offer.price <= balance }
      end
    end
    return view
  end
end

-- A saved trailer, cleaned: { model, config, name, paid, maxKg, damage, stored, at }, or nil when unusable.
function M.clean(t)
  if type(t) ~= 'table' or type(t.model) ~= 'string' or t.model == '' or #t.model > 128 or t.model:find('%c')
      or not ((type(t.config) == 'string' and t.config ~= '' and #t.config <= 512 and not t.config:find('%c'))
        or (type(t.config) == 'table' and type(t.config.model) == 'string'))
      or type(t.name) ~= 'string' or t.name == '' or #t.name > 256 or t.name:find('%c')
      or not finite(t.paid) or t.paid < 0 or t.paid ~= math.floor(t.paid) or t.paid > 9007199254740991
      or (t.damage ~= nil and (not finite(t.damage) or t.damage < 0))
      or (t.stored ~= nil and type(t.stored) ~= 'boolean')
      or (t.maxKg ~= nil and (not finite(t.maxKg) or t.maxKg <= 0))
      or (t.at ~= nil and t.at ~= 'base' and t.at ~= 'depot') then return nil end
  local stored = t.stored == true
  -- A trailer saved with parts changed (paid for on a trailer parts bill) keeps its whole config,
  -- which still names the .pc it was sold as; what was paid includes its parts.
  local config = t.config
  return { model = t.model, config = config, name = t.name, paid = t.paid, maxKg = t.maxKg, damage = t.damage,
    stored = stored, at = stored and t.at or nil, assetId = depotFleet.identity(t.assetId),
    parking = depotFleet.clean(t.parking), parkingSize = depotFleet.cleanSize(t.parkingSize) }
end

return M
