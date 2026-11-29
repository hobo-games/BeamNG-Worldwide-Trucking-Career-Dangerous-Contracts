-- Trailers: bought new with Buy new trailer on the Garage tab from the trailers in FOR_SALE. The
-- player owns as many trailers as they have car slots (Your cars: 2, 3 with a base or corp, 4 with
-- the bought slot): the one in use (self.trailer) and the others parked (self.spareTrailers, Your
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
local M = {}

-- One-line settings. Tune these after testing in game.
-- Selling a trailer pays this share of what was paid for it, less the repair it needs.
M.SELL_SHARE = 0.75
-- A trailer's parcel space: BeamNG's parcel slots, each taking this many kg, as Cargo box XL does.
M.PARCEL_KG_PER_SLOT = 20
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
-- What a haulier charges for this many metres between the player and the base.
function M.haulFee(metres)
  return M.HAUL_FEE + math.floor(math.max(0, metres or 0) / 1000 * M.HAUL_PER_KM + 0.5)
end

local dollars = pricing.dollars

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
  { id = 'tanker/empty_short', name = 'Short tanker', hitch = 'fifthwheel', room = '17,700 L tank', maxKg = 17700 },
  { id = 'tanker/empty', name = 'Long tanker', hitch = 'fifthwheel', room = '34,000 L tank', maxKg = 34000 },
  { id = 'flatbed/earth_freight_28ft_boxes', name = 'Flatbed 28 ft', fit = 'Boxes', hitch = 'fifthwheel', room = '10 XL boxes', maxKg = 8400 },
  { id = 'dryvan/earth_freight_28ft_boxes', name = 'Dry van 28 ft', fit = 'Boxes', hitch = 'fifthwheel', room = '8 XL boxes', maxKg = 9600 },
  { id = 'flatbed/earth_freight_53ft_boxes', name = 'Flatbed 53 ft', fit = 'Boxes', hitch = 'fifthwheel', room = '32 XL boxes', maxKg = 19700 },
  { id = 'dryvan/earth_freight_53ft_boxes', name = 'Dry van 53 ft', fit = 'Boxes', hitch = 'fifthwheel', room = '32 XL boxes', maxKg = 22400 },
  -- The game's EU tankers are drawbar trailers (a turntable front axle and an A-frame with a towing
  -- eye), not semi trailers: they hitch to a rigid truck's pintle hook or towing jaw, never a fifth wheel.
  { id = 'eu_trailers/tanker2a', name = 'EU tanker, 2 axle', hitch = 'pintle', room = '16,800 L tank', maxKg = 16800 },
  { id = 'eu_trailers/tanker3a', name = 'EU tanker, 3 axle', hitch = 'pintle', room = '22,500 L tank', maxKg = 22500 },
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

-- Every trailer for sale, cheapest first, then in list order:
-- { model, key, config, name, fit, hitch, room, maxKg, preview, price }.
function M.catalogue(list)
  local out, order = {}, {}
  for i, entry in ipairs(M.FOR_SALE) do order[entry.id] = i end
  for _, info in ipairs(list or {}) do
    if M.sellable(info) then
      local entry = forSale[info.model .. '/' .. info.key]
      out[#out + 1] = { model = info.model, key = info.key, config = info.config, name = entry.name, fit = entry.fit,
        hitch = entry.hitch, room = entry.room, maxKg = entry.maxKg, preview = info.preview,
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
-- puts more than that many kg on it, however much room its boxes or tank have.
function M.spaceWith(storage, snapshot, maxKg)
  local space = M.space(storage)
  if snapshot then
    local fitted = cargo.capacity(snapshot)
    if space.slots == 0 and not fitted.boot then space.slots, space.kg = fitted.slots, fitted.kg end
    if space.litres == 0 and fitted.litres > 0 then space.litres, space.tankKg = fitted.litres, fitted.tankKg end
  end
  if type(maxKg) == 'number' and maxKg > 0 then
    space.kg, space.tankKg, space.maxKg = math.min(space.kg, maxKg), math.min(space.tankKg, maxKg), maxKg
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

-- Every trailer a controller owns: the one in use first, then the parked ones.
function M.allTrailers(self)
  local list = {}
  if self.trailer then list[1] = self.trailer end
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
    local worth = self.trailer and self.trailer.paid or 0
    for _, t in ipairs(self.spareTrailers or {}) do worth = worth + (t.paid or 0) end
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

  -- How many trailers the player may own: as many as their car slots.
  function c:trailersAllowed()
    if self.carSlots then return self:carSlots() end
    return self:homeSpot() and 3 or 2
  end

  -- How many trailers the player owns.
  function c:trailerCount()
    return (self.trailer and 1 or 0) + #(self.spareTrailers or {})
  end

  -- A trailer stored before trailers had a place (the garage that went everywhere) is at the base
  -- when it has room, else the depot. Called after loading.
  function c:placeStoredTrailers()
    for _, t in ipairs(allTrailers(self)) do
      if t.stored and t.at == nil then t.at = fallbackPlace(self) end
    end
  end

  -- The trailer's space while it is out and hitched, or nil.
  function c:trailerSpace()
    local out = self.trailerOut
    if not out or not out.hitched then return nil end
    return out.space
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
    return t and pricing.repairCost(self:trailerDamage(), t.paid) or 0
  end

  -- Why Buy new trailer, Bring out or a trailer purchase cannot happen now, or nil.
  function c:trailerProblem()
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived or not self.garage then
      return 'Trailers are unavailable right now.'
    end
    if self.hire then return self:awayText() end
    if self.onFoot then return 'Get back in your car first.' end
    if self.stranded then return 'You teleported without paying for a relocation. Pay in the pop-up, or go back first.' end
    if self.booking then return 'Teleport to your relocation booking, or cancel it, first.' end
    if self.pendingCar or self.pendingParts then return 'Pay for or undo the bill above first.' end
    local vehicle = self.lastSample and self.lastSample.valid and self.lastSample.vehicle
    if not self.ownedParts or not vehicle or vehicle.id ~= self.ownedParts.id then return 'Get in your own car first.' end
    if self.trailerOut and not self.trailerOut.spawned then return 'Bringing the trailer out...' end
    if not self.odometer:stopped() then return 'Stop the car first.' end
    return nil
  end

  function c:openTrailers(open)
    self.trailersOpen = open == true
    self.trailerFeedback, self.sellArmed, self.storeArmed, self.spareSellArmed = nil, false, false, nil
  end

  -- Puts the owned trailer behind the car. Returns true once the game spawned it.
  function c:spawnTrailer()
    local t = self.trailer
    if not t or not self.garage.spawnTrailer then return false end
    self.trailerSpawning = true
    local id, why, detail = self.garage:spawnTrailer(t.model, t.config)
    self.trailerSpawning = nil
    if not id then
      self.diag:event('trailer_spawn_failed', tostring(why) .. (detail and (': ' .. detail) or ''), 'E')
      return false
    end
    self.trailerOut = { id = id, at = self.clock, spawned = true, hitched = false, damage = 0 }
    -- It drops onto its legs, then the player backs up and it couples: settling until it hitches.
    self.trailerOut.awaitingHitch = true
    self:settleTrailer(self.trailerOut, M.HITCH_GRACE_SECONDS)
    self:readTrailerSpace()
    t.stored, t.at = false, nil
    self.appliedWeight = nil
    self.diag:event('trailer_out', t.model .. ' #' .. tostring(id))
    return true
  end

  -- Reads the trailer's cargo space from its containers and fitted parts.
  function c:readTrailerSpace(snapshot)
    local out = self.trailerOut
    if not out then return end
    if not snapshot and self.garage.parts then snapshot = self.garage:parts(out.id) end
    out.space = M.spaceWith(self.garage.cargoStorage and self.garage:cargoStorage(out.id) or {}, snapshot, self:trailerLimit())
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

  -- Trailer parts cannot be changed: a trailer is sold with its cargo boxes or tanks fitted, and
  -- other parts make it handle and load wrongly. The game's own parts menu can still respawn it
  -- with other parts (the player can switch into it), so after any respawn we did not ask for, its
  -- parts are compared with the ones it came out with, and changed ones are put back.
  local function sameParts(a, b)
    for slot, part in pairs(a) do if b[slot] ~= part then return false end end
    for slot, part in pairs(b) do if a[slot] ~= part then return false end end
    return true
  end

  -- After a respawn of the trailer: one the mod did not ask for to fill its Load Volume (the
  -- game's Vehicle Config, the parts put back below) can leave that setting at another amount, so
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

  function c:watchTrailerParts()
    local out, t = self.trailerOut, self.trailer
    if not out or not t or not self.garage.parts then return end
    if out.parts and not out.respawned then return end
    local snapshot = self.garage:parts(out.id)
    if not snapshot or type(snapshot.parts) ~= 'table' then return end
    if not out.parts then
      -- The parts it came out with, read once it is in the world.
      local respawned = out.respawned
      out.parts, out.respawned = snapshot.parts, false
      self:readTrailerSpace(snapshot)
      if respawned then trailerRespawned(self, out) end
      return
    end
    out.respawned = false
    if sameParts(out.parts, snapshot.parts) then
      out.restores = nil
      self:readTrailerSpace(snapshot)
      trailerRespawned(self, out)
      return
    end
    -- Tried twice already: leave it, rather than respawn it over and over.
    out.restores = (out.restores or 0) + 1
    if out.restores > 2 or not self.garage.repair then
      self.diag:event('trailer_parts_kept', tostring(out.id), 'W')
      self:readTrailerSpace(snapshot)
      return
    end
    local ok, why = self.garage:repair(t.config, out.id)
    if not ok then
      self.diag:event('trailer_parts_restore_failed', tostring(why), 'W')
      return
    end
    -- The respawn this asks for is checked again; the player goes back to their car and hitches.
    out.returnDriverUntil = (self.clock or 0) + M.RETURN_DRIVER_SECONDS
    if self.ownedParts and self.garage.enter then self.garage:enter(self.ownedParts.id) end
    if self.garage.hitch then self.garage:hitch(out.id) end
    self.diag:event('trailer_parts_restored', tostring(out.id))
    self:toast('warning', 'Trailer parts are fixed',
      'Your trailer was put back as you bought it. For more room, buy a bigger trailer on the Garage tab.', 8)
  end

  -- Why another trailer cannot be bought now, or nil: every trailer slot is taken (as many as the
  -- car slots), or the one in use must be stored first, as the new one comes out behind the car.
  function c:trailerBuyProblem()
    if not self.trailer then return nil end
    local allowed = self:trailersAllowed()
    if self:trailerCount() >= allowed then
      local hint = not self:homeSpot() and ' Buy or join a base for a 3rd, or sell one first.'
        or (not self.extraCarSlot and ' Buy a 4th slot on Your cars for another, or sell one first.') or ' Sell one first.'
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
      self.trailerFeedback = 'Could not bring that trailer out. Try again in a moment. You have not been charged.'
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

  -- Takes the trailer out of the world to place ('base' or 'depot'), keeping its damage. why says what for.
  local function stow(self, why, place)
    local out, t = self.trailerOut, self.trailer
    if not t or not out then return end
    t.damage = self:trailerDamage()
    if t.damage <= 0 then t.damage = nil end
    if self.garage.removeVehicle then self.garage:removeVehicle(out.id) end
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
    return self.load and self.load.trailerUnits or 0
  end

  -- Takes the trailer out of the world without storing it: the damage it has stays owed, and it
  -- comes back behind the car (returnTrailer) once the car stands still.
  local function unhook(self, out)
    local t = self.trailer
    t.damage = self:trailerDamage()
    if t.damage <= 0 then t.damage = nil end
    if self.garage.exists and self.garage:exists(out.id) and self.garage.removeVehicle then self.garage:removeVehicle(out.id) end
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
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived or not self.garage or not self.garage.toRoad then
      return 'Recover rig is unavailable right now.'
    end
    if self.hire then return self:awayText() end
    if self.onFoot then return 'Get back in your truck first.' end
    if self.stranded or self.booking then return 'Finish your relocation first.' end
    if self.pendingCar or self.pendingParts then return 'Pay for or undo the bill on the Garage tab first.' end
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
    local problem = self:recoverProblem()
    if problem then
      self.recoverFeedback = problem
      return false
    end
    local ok, why, detail = self.garage:toRoad()
    if not ok then
      self.recoverFeedback = 'Could not find a road to put your truck on. Try again in a moment.'
      self.diag:event('recover_failed', tostring(why) .. (detail and (': ' .. detail) or ''), 'W')
      return false
    end
    self.recoveredAt = self.clock or 0
    self.recoverUntil = self.recoveredAt + M.RECOVER_GRACE_SECONDS
    -- Its drop onto the road is not damage (workshop.lua).
    if self.startSettle then self:startSettle(true, M.RECOVER_GRACE_SECONDS) end
    local out = self.trailerOut
    local trailer = out and (out.hitched or inTrailer(self) > 0)
    if trailer then unhook(self, out) end
    self.recoverFeedback = 'Your truck is back on the road.' .. (trailer
      and ' Stay stopped for a moment and your trailer comes back behind you.' or '')
    self.diag:event('recovered', trailer and 'with trailer' or 'truck')
    return true
  end

  -- Why the trailer out cannot go to place ('base' or 'depot') now, or nil.
  function c:trailerStoreProblem(place)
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
  function c:bringOutTrailer()
    local t = self.trailer
    if not t or not t.stored then return false end
    local problem = self:trailerProblem()
    local place = t.at or 'depot'
    -- After a robber chase the trailer comes back free; if it couldn't, bringing it out here is free too (thief.lua).
    local fee = self.trailerComesFree and 0 or self:trailerMoveFee(place)
    if not problem and fee > 0 and not self:canAfford(fee) then
      problem = 'Not enough money. You need ' .. dollars(fee - self.profile.progression.balance) .. ' more.'
    end
    if problem then
      self.trailerFeedback = problem
      return false
    end
    if not self:spawnTrailer() then
      self.trailerFeedback = 'Could not bring your trailer out. Try again in a moment. You have not been charged.'
      return false
    end
    if fee > 0 then self:spend(fee, 'trailer_storage') end
    self.trailerComesFree = nil
    -- A job's cargo in it goes on with it.
    self:applyWeight()
    self.trailerFeedback = 'Your ' .. t.name .. ' is behind your car' .. (fee > 0 and (', for ' .. dollars(fee)) or '')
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
  function c:hitchSpareTrailer(index)
    if self.trailerOut or not spareAt(self, index) then return false end
    local problem = self:trailerProblem()
    if problem then
      self.trailerFeedback = problem
      return false
    end
    if not self:switchTrailer(index) then return false end
    return self:bringOutTrailer()
  end

  -- Why Swap cannot be pressed for parked trailer index now, or nil: at the base, the trailer out
  -- parks and that one comes out, both for free.
  function c:trailerSwapProblem(index)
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
    self:addMoney(price)
    self:cashSound()
    self.trailer, self.sellArmed = table.remove(self.spareTrailers or {}, 1), false
    self.trailerFeedback = 'Sold your ' .. t.name .. ' for ' .. dollars(price) .. '.'
    self:autoSaveSoon('selling your trailer')
    self.diag:event('trailer_sold', t.model .. ' ' .. price)
    return true
  end

  -- What a parked trailer sells for: SELL_SHARE of what was paid, less the repair it needs.
  local function spareSale(t)
    return M.salePrice(t.paid, pricing.repairCost(t.damage or 0, t.paid))
  end

  -- Sell on Your trailers: parked trailer index, asking once first.
  function c:sellSpareTrailer(index)
    local t = spareAt(self, index)
    if not t or not self.profile or self.error then return false end
    local price = spareSale(t)
    if self.spareSellArmed ~= index then
      self.spareSellArmed, self.sellArmed = index, false
      self.trailerFeedback = 'Press Confirm sale to sell your ' .. t.name .. ' for ' .. dollars(price) .. '.'
      return false
    end
    self:addMoney(price)
    self:cashSound()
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
    return self.repairPrice and self:repairPrice(t.damage or 0, t.paid) or pricing.repairCost(t.damage or 0, t.paid)
  end

  -- Repair trailer: pays for the damage it had when stored or saved. Damage it picks up while out
  -- shows on it, and is added once it is stored.
  function c:repairTrailer()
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

  -- Called by the game's coupler hooks: a and b are the two vehicles' ids.
  function c:couplerChanged(a, b, attached)
    local carId = self.ownedParts and self.ownedParts.id
    if carId == nil or a == b or (a ~= carId and b ~= carId) then return end
    local other = a == carId and b or a
    local out = self.trailerOut
    if out and other == out.id then
      if out.hitched ~= attached then
        out.hitched = attached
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
      self.trailerRestored = true
      if self:spawnTrailer() then self:applyWeight()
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
    local out, load = self.trailerOut, self.load
    local units = load and load.trailerUnits or 0
    local trailerKg = (good and units > 0) and math.min(kg, units * good.kg) or 0
    -- The car may respawn before the trailer. Its reserved cargo must never fall back onto the car.
    if not out or not self.cargo or not self.cargo.setWeightOn then return kg - trailerKg end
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
    if not ok then self.diag:event('trailer_weight_failed', tostring(why), 'W') end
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
    if inTrailer(self) > 0 and not (self.trailerOut and self.trailerOut.hitched) then
      return 'Hitch your trailer first: part of the load is in it.'
    end
    return nil
  end

  -- Why Save cannot keep the trailer as it is, or nil.
  function c:trailerSaveProblem()
    if self.trailerOut and not self.trailerOut.hitched then
      return 'Hitch your trailer, or store it on the Garage tab, before saving.'
    end
    return nil
  end

  -- The trailer in use as Save keeps it, or nil.
  function c:savedTrailer()
    local t = self.trailer
    if not t then return nil end
    local damage = self:trailerDamage()
    return { model = t.model, config = t.config, name = t.name, paid = t.paid, maxKg = t.maxKg,
      damage = damage > 0 and math.min(9007199254740991, damage) or nil, stored = t.stored == true,
      at = t.stored and t.at or nil }
  end

  -- The parked trailers as Save keeps them, or nil when there are none.
  function c:savedSpareTrailers()
    local list = {}
    for _, t in ipairs(self.spareTrailers or {}) do
      list[#list + 1] = { model = t.model, config = t.config, name = t.name, paid = t.paid, maxKg = t.maxKg, damage = t.damage,
        stored = true, at = t.at or 'depot' }
    end
    return #list > 0 and list or nil
  end

  -- The Trailer card on the Garage tab.
  function c:trailerView()
    local t, out = self.trailer, self.trailerOut
    local problem = self:trailerProblem()
    local balance = self.profile and self.profile.progression.balance or 0
    local view = { feedback = self.trailerFeedback, problem = problem, open = self.trailersOpen == true,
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
      if out then
        view.parkAllowed = free and view.atBase and view.spotFree
        view.sendAllowed = free and view.base and not view.atBase and view.spotFree and self:trailerStoreProblem('base') == nil
        view.depotAllowed = free and self:trailerStoreProblem('depot') == nil
      else
        view.bringOutFee = self.trailerComesFree and 0 or self:trailerMoveFee(view.owned.at)
        view.bringOutAllowed = problem == nil and view.bringOutFee <= balance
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
        local row = { index = i, name = spare.name, paid = spare.paid, at = at, sale = spareSale(spare),
          sellArmed = self.spareSellArmed == i }
        if out then
          row.swapShown = at == 'base' and view.atBase
          row.swapAllowed = row.swapShown and self:trailerSwapProblem(i) == nil
          row.swapArmed = self.storeArmed == 'swap' .. i
        else
          row.hitchFee = self:trailerMoveFee(at)
          row.hitchAllowed = problem == nil and row.hitchFee <= balance
        end
        view.spares[i] = row
      end
      view.count, view.spareCount = self:trailerCount(), #view.spares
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
            hitchFound = offer.hitch == nil or have[offer.hitch] == true, maxKg = offer.maxKg, room = offer.room, buys = {} }
          cards[offer.name] = card
          view.offers[#view.offers + 1] = card
        end
        card.buys[#card.buys + 1] = { index = i, fit = offer.fit, room = offer.room, price = offer.price,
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
  -- A trailer saved with parts changed (Buy trailer parts, in older builds) goes back to the setup
  -- it was sold with: its .pc file, which its saved config still names. What was paid stays, so
  -- selling it still gives back the parts' worth.
  local config = t.config
  if type(config) == 'table' then
    local key = type(config.partConfigFilename) == 'string' and config.partConfigFilename:match('([^/\\]+)%.pc$')
    if key and not key:find('%c') then config = 'vehicles/' .. t.model .. '/' .. key .. '.pc' end
  end
  return { model = t.model, config = config, name = t.name, paid = t.paid, maxKg = t.maxKg, damage = t.damage,
    stored = stored, at = stored and t.at or nil }
end

return M
