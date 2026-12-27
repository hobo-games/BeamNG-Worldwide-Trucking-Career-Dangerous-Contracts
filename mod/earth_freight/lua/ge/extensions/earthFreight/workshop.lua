-- The garage side of the controller, lifted from Enduro's core: repair quotes, parts bills, buying
-- cars and giving the player their car on arrival. attach(c) adds these methods to a controller
-- made by core.new; they share its state (profile, garage, ownedParts, owedDamage and so on).
-- Like Enduro, repairs are priced by the car's game Value, and BeamNG's own parts menu and vehicle
-- selector change the car for free, with the bill shown on the HUD.
local location = require('earthFreight/location')
local persistence = require('earthFreight/persistence')
local pricing = require('earthFreight/pricing')
local cargo = require('earthFreight/cargo')
local goods = require('earthFreight/goods')
local beacons = require('earthFreight/beacons')
local places = require('earthFreight/places')
local usedCars = require('earthFreight/usedCars')
local mayday = require('earthFreight/mayday')
local camera = require('earthFreight/camera')
local trailers = require('earthFreight/trailers')
local M = {}

-- Driving this far from where the parts were changed, without paying, puts the paid parts back.
M.UNPAID_PARTS_DRIVE_LIMIT = 25
-- Whether two part lists (slot -> part) fit the same parts, an empty slot counting as none.
function M.sameParts(a, b)
  if type(a) ~= 'table' or type(b) ~= 'table' then return false end
  local function fitted(v) return v ~= nil and v ~= '' and v ~= false end
  for slot, part in pairs(a) do if fitted(part) and b[slot] ~= part then return false end end
  for slot, part in pairs(b) do if fitted(part) and a[slot] ~= part then return false end end
  return true
end
-- Seconds after a car is swapped in (Drive, Park here & switch) during which the same model loading again is still
-- that car, never a purchase or a parts bill.
M.ARRIVAL_GRACE = 15
-- A fresh start puts the player in this car; they upgrade it from there.
M.STARTER_MODEL = 'burnside'
M.STARTER_CONFIG = 'vehicles/burnside/earth_freight_starter.pc'
-- Insurance: from this much damage (half of what BeamNG calls major) a crash is serious, and the
-- player can claim instead of paying for the repair. Cover shrinks as the player gets richer: a
-- claim costs a share of the real repair that grows with their wealth (cash, truck, trailers and
-- base), from nothing up to TOP_SHARE at TOP_WEALTH or more (25% from $300,000, MadMerick,
-- 12 Nov). It never costs less than INSURANCE_FEE (more for a beacon's package) and never more
-- than the repair. What the player's money doesn't cover is owed: DEBT_SHARE of every delivery's
-- pay goes to it until it is paid, it can be paid off on the Garage tab, and parts and cars can't
-- be bought meanwhile. The car is first sent back to the road, then fixed ROAD_SECONDS later where
-- it landed; jumps in the GRACE_SECONDS after a claim are not teleports.
M.SERIOUS_DAMAGE = 15000
M.INSURANCE_FEE = 1000
M.TOP_WEALTH, M.TOP_SHARE = 300000, 0.25
M.DEBT_SHARE = 0.5
M.ROAD_SECONDS, M.GRACE_SECONDS = 1.5, 10
-- Tow: on foot, within TOW_RANGE metres of the car, the player pays TOW_FEE to have it brought to
-- them. Short of the fee, it is owed instead, and parts and cars cannot be bought until it is paid.
-- Towing is free for now: with no fee, nothing is charged or owed.
M.TOW_FEE = 0
M.TOW_RANGE = 50
-- A drop in the car's damage bigger than this, with no repair or respawn, is the game resetting it.
M.RESET_DAMAGE_DROP = 1
-- After the car is spawned or reset, or its load's weight goes on, it drops onto its springs and
-- bounces; a heavy part or load can bend a little on the way down. For SETTLE_SECONDS whatever
-- damage it shows is taken as how it stands, not as damage: only damage on top of that is billed.
M.SETTLE_SECONDS = 4
-- After a teleport, such as a relocation, BeamNG.Earth puts the car down while the terrain is still
-- loading and may move it again as it does; it settles for this long instead.
M.LANDING_SETTLE_SECONDS = 15
-- How long the HUD app has to show the parts bill box before a corner pop-up shows it instead.
M.BILL_FALLBACK_SECONDS = 1.5
-- A car picked in the game's vehicle menu: how long its licence class may take to read before the menu closes anyway.
M.MENU_PICK_WAIT = 3
-- How long a second-hand car has to spawn before its sale is dropped.
M.USED_SPAWN_SECONDS = 5
-- The Rust Bucket to Rig line on the start page: a car worth RUST_VALUE (the starter Burnside)
-- sits at the start, one worth RIG_VALUE or more at the end, and the rest in between by value,
-- on a log scale so each upgrade moves the marker along. Tune after testing in game.
M.RUST_VALUE, M.RIG_VALUE = 3500, 100000
-- After parts or a car are paid for, a photo of the car is taken this many seconds later, once it
-- is standing still, for the start page. The game's menus close and the car settles first.
M.PHOTO_DELAY = 3

-- What an insurance claim costs before the player's money caps it: the share of the repair that
-- grows with wealth up to TOP_SHARE at TOP_WEALTH, at least minimum, but never more than the repair (0: unknown).
function M.claimFee(repair, wealth, minimum)
  repair = math.max(0, tonumber(repair) or 0)
  wealth = math.max(0, tonumber(wealth) or 0)
  local share = M.TOP_SHARE * math.min(1, wealth / M.TOP_WEALTH)
  local fee = math.max(minimum or M.INSURANCE_FEE, math.floor(repair * share + 0.5))
  if repair > 0 then fee = math.min(fee, repair) end
  return fee
end

-- How far along the Rust Bucket to Rig line a car worth this much is, from 0 to 1; nil unknown.
function M.climb(value)
  if type(value) ~= 'number' or value ~= value or value <= 0 or value == math.huge then return nil end
  local share = math.log(value / M.RUST_VALUE) / math.log(M.RIG_VALUE / M.RUST_VALUE)
  return math.max(0, math.min(1, share))
end

-- The parts fitted in a saved car config, by slot: its parts list, else read from its parts tree.
function M.configParts(config)
  local out = {}
  if type(config) ~= 'table' then return out end
  if type(config.parts) == 'table' then
    for slot, part in pairs(config.parts) do if type(part) == 'string' and part ~= '' then out[tostring(slot)] = part end end
    if next(out) then return out end
  end
  local function walk(node, depth)
    if type(node) ~= 'table' or depth > 64 then return end
    if type(node.chosenPartName) == 'string' and node.chosenPartName ~= '' then
      out[tostring(node.path or node.id or (#out + 1))] = node.chosenPartName
    end
    if type(node.children) == 'table' then for _, child in pairs(node.children) do walk(child, depth + 1) end end
  end
  walk(config.partsTree, 1)
  return out
end

local dollars = pricing.dollars

-- What a parts bill charges for, so the same bill priced again does not pop up twice.
local function billKey(bill)
  local names = {}
  for _, part in ipairs(bill.added) do names[#names + 1] = '+' .. part.name end
  for _, part in ipairs(bill.removed) do names[#names + 1] = '-' .. part.name end
  return table.concat(names, '|') .. '=' .. bill.cost
end

-- PR 359 ignores fluctuations of one damage point or less.
function M.resetDrop(before,raw)
  local drop=before and before-raw or 0
  return drop>M.RESET_DAMAGE_DROP and drop or 0
end

function M.attach(c)
  function c:inspectDamage()
    local vehicle, why = self:vehicleDamage()
    if not vehicle then return nil, why end
    return { id = vehicle.id, damage = vehicle.damage + self.owedDamage }
  end

  -- Starts (or extends) the settle time: SETTLE_SECONDS, or seconds. A spawned or reset car starts
  -- with no damage; with keep (a change of load, a teleport), the damage it has now stays as it was.
  function c:startSettle(keep, seconds)
    if self.settleOff then return end
    local carried = 0
    if keep and self.garage then
      local now = self:vehicleDamage()
      carried = now and now.damage or 0
    end
    local untilAt = (self.clock or 0) + (seconds or M.SETTLE_SECONDS)
    self.settleUntil = math.max(untilAt, self.settleUntil or untilAt)
    self.settleCarried = carried
  end

  -- The player vehicle's damage as the game reads it, less what it picked up settling after its
  -- last spawn, reset or change of load. While it settles, it keeps the damage it had before.
  function c:vehicleDamage()
    local vehicle, why = self.garage:inspect()
    if not vehicle then return nil, why end
    if self.settleUntil and (self.clock or 0) < self.settleUntil then
      self.settleBaseline = { id = vehicle.id, damage = math.max(0, vehicle.damage - (self.settleCarried or 0)) }
    end
    local base = self.settleBaseline
    local offset = base and base.id == vehicle.id and base.damage or 0
    return { id = vehicle.id, damage = math.max(0, vehicle.damage - offset) }
  end

  -- What the player's own car is worth, when vehicleId is that car: its price plus the parts
  -- fitted since (pricing.carWorth). Repairs and trade-ins are priced from it.
  function c:carValueOf(vehicleId)
    local owned = self.ownedParts
    if owned and vehicleId ~= nil and owned.id == vehicleId then return pricing.carWorth(owned) end
  end

  -- What the player's own car is worth now, or nil.
  function c:carWorth()
    return self.ownedParts and pricing.carWorth(self.ownedParts) or nil
  end

  -- The player's car for the start page's Your truck card, like a character sheet: its name,
  -- picture, what it is worth, the repair it needs now and how far it is from a rig. Nil until
  -- the player is in their own car at their start or last save.
  -- Before the player is back at their last save, it is the saved car's card instead, so they see
  -- the car they have been building the moment the game loads. Returns the card and, for the saved
  -- car, its cargo space as well.
  function c:carCard()
    local owned = self.ownedParts
    if self.error then return nil end
    if not owned or not self.arrived then return self:savedCarCard() end
    local d, worth = self.lastDamage, pricing.carWorth(owned)
    return { name = owned.name or owned.model, value = worth,
      preview = self:carPicture(owned.model, owned.configFile),
      repair = d and d.id == owned.id and self:carRepairPrice(d.damage, worth, owned.id) or 0,
      climb = M.climb(worth) }
  end

  -- The picture of the player's car: our photo of it with the parts paid for, once one has been
  -- taken, else the game's picture of its config. The stamp makes the HUD load a new photo afresh
  -- rather than show the last one again.
  function c:carPicture(model, configFile)
    if self.garage and self.garage.photo then
      local ok, photo = pcall(self.garage.photo, self.garage, model)
      if ok and type(photo) == 'string' then
        self.photoStamp = self.photoStamp or self.now()
        return photo .. '?v=' .. tostring(self.photoStamp)
      end
    end
    if self.garage and self.garage.preview then
      local ok, found = pcall(self.garage.preview, self.garage, model, configFile)
      return ok and type(found) == 'string' and found or nil
    end
  end

  -- The car of the last save, for the card while the player is on their way back to it: its name,
  -- worth, picture, the repair it was saved with and its cargo space. Nil on a new game, or when
  -- the save has no car. The name, worth and space are worked out once per save.
  function c:savedCarCard()
    if self.mode ~= 'resume' or not self.profile then return nil end
    local saved = self.profile.vehicle
    local config = type(saved) == 'table' and saved.config or nil
    if type(config) ~= 'table' or type(config.model) ~= 'string' or config.model == '' then return nil end
    local known = self.savedCar
    if not known or known.from ~= saved then
      local model, configFile = config.model, config.partConfigFilename
      local value, name
      if self.garage and self.garage.carValue then
        local ok, v, n = pcall(self.garage.carValue, self.garage, model, configFile)
        if ok then value, name = v, n end
      end
      -- A second-hand car is worth what was paid for it; the worth saved with it counts its parts.
      value = saved.worth or saved.value or value
      known = { from = saved, model = model, configFile = configFile, name = saved.name or name or model, value = value,
        repair = self.policyActive and self:policyActive() and self:policyCost() or saved.damage and pricing.repairCost(saved.damage, value) or 0,
        space = cargo.capacity({ parts = M.configParts(config) }) }
      self.savedCar = known
    end
    return { name = known.name, value = known.value, preview = self:carPicture(known.model, known.configFile),
      repair = known.repair, climb = M.climb(known.value) }, known.space
  end

  -- The photo of the player's car: asked for after a purchase, taken once the car stands still.
  function c:photoSoon()
    if self.garage and self.garage.takePhoto then self.photoAt = self.clock + M.PHOTO_DELAY end
  end

  function c:watchPhoto()
    local owned = self.ownedParts
    -- The Garage's service bay always shows the player's own truck (MadMerick, 19 Dec: "as soon as possible at all
    -- times"): with no photo of the car they are in yet this session (a new game, a loaded save, a car brought out
    -- of a slot), one is taken as soon as it stands still, not only after a bill. Once per car, so a failed photo
    -- is not retried every frame.
    if owned and self.arrived and not self.photoAt and self.photoModel ~= owned.model and self.photoAsked ~= owned.id
      and self.garage and self.garage.takePhoto then
      self.photoAsked = owned.id
      self:photoSoon()
    end
    if not self.photoAt or self.clock < self.photoAt or not owned then return end
    local vehicleId = self.lastSample and self.lastSample.valid and self.lastSample.vehicle and self.lastSample.vehicle.id
    if vehicleId ~= owned.id or self.pendingParts or self.pendingCar or self.insurancePending or self.ourRespawn then return end
    if self.odometer and not self.odometer:stopped() then return end
    -- The HUD is back, so the parts menu and car selector are closed.
    if self.ui and type(self.ui.mountedUntil) == 'number' and self.clock > self.ui.mountedUntil then return end
    self.photoAt = nil
    local ok, why, detail = self.garage:takePhoto()
    if not ok then
      self.diag:event('photo_failed', tostring(why) .. (detail and (': ' .. detail) or ''), 'W')
      return
    end
    -- Only the car the player owns keeps a photo config.
    if self.photoModel and self.photoModel ~= owned.model and self.garage.removePhoto then self.garage:removePhoto(self.photoModel) end
    self.photoModel, self.photoStamp = owned.model, self.now()
    self.diag:event('photo', tostring(owned.model))
  end

  -- The desert's dangerous contract (desertRun.lua), once started: no repairs and no insurance (MadMerick, 27 Nov).
  local function inDesert(self) return self.desertLoad ~= nil and self:desertLoad() ~= nil end
  M.DESERT_NO_REPAIRS = 'No repairs or insurance on this dangerous contract. Make the drop or give up.'

  -- Reads the player vehicle's damage now and prices it. Returns the inspection and cost, or nil and a reason.
  function c:priceRepair()
    if not self.profile or self.error then return nil, 'unavailable' end
    if not self.garage then return nil, 'repair_unavailable' end
    if self.hire then return nil, 'heli' end
    if self.onFoot then return nil, 'on_foot' end
    if inDesert(self) then return nil, 'desert' end
    local vehicle, why = self:inspectDamage()
    if not vehicle then return nil, why end
    -- Half price at home; free under crash cover (crashCover.lua).
    local cost = self:carRepairPrice(vehicle.damage, self:carValueOf(vehicle.id), vehicle.id)
    -- A part can fail with next to no damage showing, such as a burnt-out clutch: the repair still puts it right, for
    -- the call-out fee (MadMerick, 25 Dec). Free only when what is left is a crash's insured damage.
    if cost == 0 and self:insuredFor(vehicle.id) < pricing.REPAIR_MIN_DAMAGE then
      cost = pricing.REPAIR_CALLOUT_FEE
      if self.atHome and self:atHome() then cost = math.floor(cost * require('earthFreight/home').REPAIR_SHARE + 0.5) end
    end
    return vehicle, cost
  end

  local repairMessages = {
    unavailable = 'Repairs are unavailable right now. Check the status above.',
    heli = 'Repairs are for your own car. Press Back to my car first.',
    vehicle_required = 'Enter a vehicle to get a repair quote.',
    on_foot = 'Get back in your car to get a repair quote.',
    desert = M.DESERT_NO_REPAIRS,
  }
  local function repairProblem(why)
    return repairMessages[why] or 'Could not read the vehicle damage. Try again in a moment.'
  end

  function c:requestRepairQuote()
    if self.policyActive and self:policyActive() then return self:policyAction('quote') end
    local vehicle, cost = self:priceRepair()
    if not vehicle then
      self.quote, self.repairFeedback = nil, repairProblem(cost)
      self.diag:event('repair_quote_failed', tostring(cost), 'W')
      return false
    end
    self.diag:event('repair_quote', string.format('%.1f damage, %d', vehicle.damage, cost))
    -- Always a quote, even with no damage showing: a failed part such as a clutch is put right by the repair too.
    if cost == 0 then
      self.quote = { vehicleId = vehicle.id, cost = 0 }
      self.repairFeedback = 'Crash damage: your insurance covers it. Press Repair to fix it for free, or stop and reset the car.'
      return true
    end
    self.quote = { vehicleId = vehicle.id, cost = cost }
    local insured = self:insuredFor(vehicle.id) >= pricing.REPAIR_MIN_DAMAGE and ' Your crash damage is free: this is the rest.' or ''
    self.repairFeedback = self:canAfford(cost) and ('Press Repair to fix every damaged part'
      .. (vehicle.damage < pricing.REPAIR_MIN_DAMAGE and ', and any part that has failed, such as the clutch.' or '.'))
      or ('Not enough money yet. You need ' .. dollars(cost - self.profile.progression.balance) .. ' more.')
    self.repairFeedback = self.repairFeedback .. insured
    return true
  end

  -- Charges the quoted price and repairs. A changed vehicle or new damage needs a fresh quote first,
  -- and the player is only charged once the game has accepted the repair.
  function c:repairVehicle()
    if self.policyActive and self:policyActive() then return self:policyAction('quote') end
    if inDesert(self) then
      self.quote, self.repairFeedback = nil, M.DESERT_NO_REPAIRS
      return false
    end
    if self.onFoot then
      self.repairFeedback = 'Get back in your car to repair it.'
      return false
    end
    if self.pendingCar then
      self.repairFeedback = 'Pay for the new car or get your own back first.'
      return false
    end
    if self.pendingParts then
      self.repairFeedback = 'Pay for your part changes or undo them first. Their bill includes the repair.'
      return false
    end
    if not self.quote then
      self.repairFeedback = 'Get a repair quote first.'
      return false
    end
    local vehicle, cost = self:priceRepair()
    if not vehicle then
      self.quote, self.repairFeedback = nil, repairProblem(cost)
      self.diag:event('repair_rejected', tostring(cost), 'W')
      return false
    end
    if vehicle.id ~= self.quote.vehicleId or cost ~= self.quote.cost then
      self.quote = nil
      self:requestRepairQuote()
      if self.quote then
        self.repairFeedback = 'The damage changed, so the quote was updated. Press Repair again to accept it.'
      end
      return false
    end
    if not self:canAfford(cost) then
      self.repairFeedback = 'Not enough money. You need ' .. dollars(cost - self.profile.progression.balance) .. ' more.'
      self.diag:event('repair_rejected', 'insufficient_funds', 'W')
      return false
    end
    -- The repair respawns the car, which would fill its tank and drop the load's weight; both are
    -- put back once it has spawned.
    self:beforeRespawn()
    local ok, why, detail = self.garage:repair()
    if not ok then
      self:respawnFailed()
      self.repairFeedback = 'Repair failed. You have not been charged.'
      self.diag:event('repair_failed', tostring(why) .. (detail and (': ' .. detail) or ''), 'E')
      return false
    end
    if cost > 0 then self:spend(cost, 'repair') end
    self.quote, self.owedDamage, self.insured = nil, 0, nil
    self.repairFeedback = cost > 0 and ('Repaired for ' .. dollars(cost) .. '.') or 'Repaired, covered by your insurance.'
    self:autoSaveSoon('your repair')
    -- The bay's photo showed the dents: take it again of the mended truck.
    self:photoSoon()
    return true
  end

  -- Insurance. After a serious crash the player can claim instead of paying for the repair: the car
  -- is put back on the nearest road and fixed for a flat fee, but the job and its cargo are lost.
  -- The normal repair stays on offer and keeps the job.
  function c:seriousCrash()
    local d, owned = self.lastDamage, self.ownedParts
    return d ~= nil and owned ~= nil and d.id == owned.id and d.damage >= M.SERIOUS_DAMAGE
  end

  -- What the claim costs now: see M.TOP_WEALTH. A beacon's package has a higher minimum.
  -- Wealth here is less what is already owed for insurance.
  function c:insuranceFee()
    local minimum = self.load and self.load.beacon and beacons.INSURANCE_FEE or M.INSURANCE_FEE
    local d = self.lastDamage
    local repair = self.policyActive and self:policyActive() and self:policyCost() or d and self:repairPrice(d.damage, self:carValueOf(d.id)) or 0
    return M.claimFee(repair, self:insuranceWealth(), minimum)
  end

  function c:insuranceWealth()
    return math.max(0, math.floor((self.wealth and self:wealth() or 0) - self:insuranceOwed()))
  end

  -- What is owed for insurance claims the player's money did not cover.
  function c:insuranceOwed()
    return self.profile and self.profile.progression.insuranceOwed or 0
  end

  -- Everything owed (tows and insurance): parts and cars can't be bought until it is paid.
  function c:debtOwed()
    return self:towOwed() + self:insuranceOwed()
  end

  -- Takes DEBT_SHARE of a delivery's pay (already added to the money) for the insurance owed.
  -- Returns a line for the delivery message, or ''.
  function c:payDebtFrom(pay)
    local owed = self:insuranceOwed()
    if owed <= 0 or type(pay) ~= 'number' or pay <= 0 then return '' end
    local take = math.min(owed, math.floor(pay * M.DEBT_SHARE), self.profile.progression.balance)
    if take <= 0 or not self:spend(take, 'insurance_debt') then return '' end
    local left = owed - take
    self.profile.progression.insuranceOwed = left > 0 and left or nil
    return ' ' .. dollars(take) .. ' went to your insurance debt' .. (left > 0 and (', ' .. dollars(left) .. ' left.') or ', which is now paid off.')
  end

  function c:payInsuranceAllowed()
    return self:insuranceOwed() > 0 and self:canAfford(self:insuranceOwed())
  end

  -- Pays off the insurance owed in one go.
  function c:payInsurance()
    local owed = self:insuranceOwed()
    if owed == 0 then return false end
    if not self:spend(owed, 'insurance_debt') then
      self.repairFeedback = 'Not enough money. You need ' .. dollars(owed - self.profile.progression.balance) .. ' more.'
      return false
    end
    self.profile.progression.insuranceOwed = nil
    self.repairFeedback = 'Insurance debt paid off. Save to keep it.'
    self:autoSaveSoon('your payment')
    return true
  end

  function c:insuranceAllowed()
    -- Under crash cover the job is kept and repairs are free, so there is nothing to claim (crashCover.lua).
    if self:repairCovered() then return false end
    return self.profile ~= nil and not self.error and self.garage ~= nil and self.arrived and self:seriousCrash()
      and not self.hire and not self.onFoot and not self.pendingParts and not self.pendingCar and not self.insurancePending
      and not inDesert(self)
  end

  -- Claims: the first press asks to confirm. The car goes back to the road (BeamNG's own "teleport
  -- to last road", where the game has one), then is fixed where it lands; without it, in place.
  function c:claimInsurance()
    if not self:insuranceAllowed() then
      self.insuranceArmed = false
      self.repairFeedback = self.insurancePending and 'Your claim is going through.'
        or (inDesert(self) and M.DESERT_NO_REPAIRS) or 'Insurance is only for a serious crash.'
      return false
    end
    if not self.insuranceArmed then
      self.insuranceArmed = true
      local fee = self:insuranceFee()
      local short = fee - math.min(fee, self.profile.progression.balance)
      self.repairFeedback = 'Press Confirm claim: your car is fixed and put back on the road for ' .. dollars(fee)
        .. ((self.load and not self:jobCarParked()) and ', but your job and its cargo are lost.' or '.')
        .. (short > 0 and (' You are ' .. dollars(short) .. ' short, so that is owed and comes out of your next deliveries.') or '')
      return false
    end
    self.insuranceArmed = false
    self.insuredUntil = self.clock + M.GRACE_SECONDS
    local moved, why = false, 'road_unavailable'
    if self.garage.toRoad then moved, why = self.garage:toRoad() end
    if moved then
      self.insurancePending = { at = self.clock }
      self.repairFeedback = 'Towing your car back to the road...'
      self.diag:event('insurance_claimed', 'to road')
      return true
    end
    self.diag:event('insurance_road', tostring(why), 'W')
    return self:finishInsurance()
  end

  -- Fixes the car after a claim and charges for it; the job is lost.
  function c:finishInsurance()
    self.insurancePending = nil
    self:beforeRespawn()
    local ok, why, detail = self.garage:repair()
    if not ok then
      self:respawnFailed()
      self.repairFeedback = 'The insurance repair did not go through. You have not been charged.'
      self.diag:event('insurance_failed', tostring(why) .. (detail and (': ' .. detail) or ''), 'E')
      return false
    end
    local fee = self:insuranceFee()
    local paid = math.min(fee, self.profile.progression.balance)
    if paid > 0 then self:spend(paid, 'insurance') end
    local short = fee - paid
    if short > 0 then self.profile.progression.insuranceOwed = self:insuranceOwed() + short end
    local lost = ''
    -- A job held in the truck parked for a robber chase isn't in this car, so it isn't lost (thief.lua).
    if self.load and not self:jobCarParked() then
      lost = ' Your job and its cargo are lost.'
      self.diag:event('job_lost', 'insurance:' .. self.load.good)
      self:finishJob()
    end
    self.quote, self.owedDamage, self.lastDamage = nil, 0, nil
    self.insuredUntil = self.clock + M.GRACE_SECONDS
    self.repairFeedback = nil
    local owes = short > 0 and (' You were ' .. dollars(short) .. ' short: half of each delivery\'s pay goes to it until it is paid.') or ''
    self:showFlash('delivered', 'INSURANCE CLAIMED', 'Your car is fixed and back on the road for ' .. dollars(fee) .. '.' .. lost .. owes .. ' Save to keep it.')
    return true
  end

  -- Called every tick: fixes the car once the move to the road has had time to happen.
  function c:watchInsurance()
    if self.insurancePending and self.clock - self.insurancePending.at >= M.ROAD_SECONDS then self:finishInsurance() end
    if self.insuranceArmed and not self:insuranceAllowed() then self.insuranceArmed = false end
  end

  -- The insurance card on the HUD, after a serious crash.
  function c:insuranceView()
    if not self.insurancePending and not (self.garage and self.arrived and self:seriousCrash()) then return nil end
    if not self.insurancePending and (inDesert(self) or self:repairCovered()) then return nil end
    local d = self.lastDamage
    return { fee = self:insuranceFee(), armed = self.insuranceArmed, pending = self.insurancePending ~= nil,
      allowed = self:insuranceAllowed(), loseJob = self.load ~= nil and not self:jobCarParked(),
      wealth = self:insuranceWealth(), topWealth = M.TOP_WEALTH,
      topPercent = math.floor(M.TOP_SHARE * 100 + 0.5), sharePercent = math.floor(M.TOP_SHARE * 100 * math.min(1, self:insuranceWealth() / M.TOP_WEALTH) + 0.5),
      short = math.max(0, self:insuranceFee() - (self.profile and self.profile.progression.balance or 0)),
      repair = self.policyActive and self:policyActive() and self:policyCost() or d and self:repairPrice(d.damage, self:carValueOf(d.id)) or nil }
  end

  -- Tow, on the Garage tab's Repair card: the player gets out, walks to a clear spot within
  -- M.TOW_RANGE of the car, and has it brought to them for M.TOW_FEE. Towing fixes nothing: if
  -- the game resets the car on the way, watchResets keeps the damage owed, as after Insert. It
  -- keeps the job, on a dangerous contract too.
  function c:towOwed()
    if not self.profile then return 0 end
    -- While towing is free, a fee owed from before is let off.
    if M.TOW_FEE == 0 then self.profile.progression.towOwed = nil end
    return self.profile.progression.towOwed or 0
  end

  -- How far the player on foot is from their car, or nil when not on foot or unreadable.
  function c:carDistance()
    if not self.onFoot or not self.ownedParts or not self.garage.carDistance then return nil end
    return self.garage:carDistance(self.ownedParts.id)
  end

  -- Why the car cannot be towed now, or nil when it can.
  function c:towProblem()
    if not self.profile or self.error or not self.garage or not self.arrived or not self.ownedParts or self.hire then
      return 'Towing is unavailable right now.'
    end
    if self.pendingParts or self.pendingCar or self.pendingTrailerParts or self.pendingTrailer then return 'Pay for your changes or undo them first.' end
    if self.insurancePending then return 'Your insurance claim is going through.' end
    if not self.onFoot then return 'Get out of your car first.' end
    local away = self:carDistance()
    if not away then return 'Could not find your car. Walk back to it and try again.' end
    if away > M.TOW_RANGE then
      return string.format('Your car is %d m away. Walk back to within %d m of it.', math.floor(away + 0.5), M.TOW_RANGE)
    end
    return nil
  end

  -- Gets the player out of the car, into the game's walking mode.
  function c:getOut()
    if not self.garage or not self.garage.getOut or self.onFoot or self.hire then return false end
    local vehicle = self.lastSample and self.lastSample.valid and self.lastSample.vehicle
    if not self.ownedParts or not vehicle or vehicle.id ~= self.ownedParts.id then return false end
    if not self.odometer:stopped() then
      self.repairFeedback = 'Stop the car to get out.'
      return false
    end
    local ok, why, detail = self.garage:getOut()
    if not ok then
      self.repairFeedback = 'The game did not let you get out. Use its own walking mode key instead.'
      self.diag:event('get_out_failed', tostring(why) .. (detail and (': ' .. detail) or ''), 'W')
      return false
    end
    self.repairFeedback = nil
    return true
  end

  -- The first press asks to confirm. The fee is paid now, or owed when the player is short.
  function c:towHere()
    if self.policyActive and self:policyActive() and (self.survey.pending or self.survey.quote) then return false end
    local problem = self:towProblem()
    if problem then
      self.towArmed, self.repairFeedback = false, problem
      return false
    end
    local fee, short = M.TOW_FEE, not self:canAfford(M.TOW_FEE)
    if not self.towArmed then
      self.towArmed = true
      self.repairFeedback = 'Press Confirm tow: your car is brought to you' .. (fee > 0 and (' for ' .. dollars(fee)) or ', free')
        .. (short and ', which you owe until you pay it' or '') .. '. Towing does not fix any damage.'
      return false
    end
    self.towArmed = false
    local away = self:carDistance()
    local ok, why, detail = self.garage:towHere(self.ownedParts.id,self.policyActive and self:policyActive())
    if not ok then
      self.repairFeedback = 'The tow did not go through. You have not been charged.'
      self.diag:event('tow_failed', tostring(why) .. (detail and (': ' .. detail) or ''), 'W')
      return false
    end
    if self.policyMove then self:policyMove('Tow') end
    local paid = fee == 0 or (not short and self:spend(fee, 'tow'))
    if not paid then self.profile.progression.towOwed = self:towOwed() + fee end
    self.towedAt, self.repairFeedback = self.clock, nil
    -- The car only comes the few metres (TOW_RANGE) to the player, which is no shortcut on a Mayday Rescue run. A
    -- longer move would be, so that still ends one.
    if self.endMaydayRun and (away or math.huge) > mayday.HOP_METRES then self:endMaydayRun('tow') end
    self.diag:event('towed', fee == 0 and 'free' or (paid and 'paid' or 'owed'))
    local cost = fee == 0 and ', free' or (paid and (' for ' .. dollars(fee))
      or (': you owe ' .. dollars(self:towOwed()) .. '. Pay it on the Garage tab before buying parts or cars'))
    self:showFlash('delivered', 'TOWED', 'Your car is here' .. cost .. '. Towing does not fix damage.'
      .. (fee > 0 and ' Save to keep it.' or ''))
    return true
  end

  function c:payTowAllowed()
    return self:towOwed() > 0 and self:canAfford(self:towOwed())
  end

  -- Pays back what is owed for tows.
  function c:payTow()
    local owed = self:towOwed()
    if owed == 0 then return false end
    if not self:spend(owed, 'tow') then
      self.repairFeedback = 'Not enough money. You need ' .. dollars(owed - self.profile.progression.balance) .. ' more.'
      return false
    end
    self.profile.progression.towOwed = nil
    self.repairFeedback = 'Tow fee paid. Save to keep it.'
    return true
  end

  -- Called every tick: a confirm waiting on a tow that is no longer possible is dropped.
  function c:watchTow()
    if self.towArmed and self:towProblem() then self.towArmed = false end
  end

  -- Why buying parts or cars is not possible while a tow is owed, or nil.
  function c:towDebtProblem()
    local owed = self:towOwed()
    if owed > 0 then return 'Pay the ' .. dollars(owed) .. ' tow fee on the Repair card first.' end
    owed = self:insuranceOwed()
    return owed > 0 and ('Pay off your ' .. dollars(owed) .. ' insurance debt on the Garage tab first.') or nil
  end

  -- The Tow card on the Garage tab.
  function c:towView()
    if not self.garage or not self.arrived or not self.ownedParts then return nil end
    local away = self:carDistance()
    local owed = self:towOwed()
    return { fee = M.TOW_FEE, range = M.TOW_RANGE, onFoot = self.onFoot == true, armed = self.towArmed,
      distance = away and math.floor(away + 0.5) or nil, allowed = self:towProblem() == nil,
      problem = self.onFoot and self:towProblem() or nil, short = not self:canAfford(M.TOW_FEE),
      owed = owed > 0 and owed or nil, payAllowed = self:payTowAllowed(),
      getOutAllowed = not self.onFoot and not self.hire and self.garage.getOut ~= nil }
  end

  -- Parts. The parts menu is BeamNG's own and changes parts for free; every change respawns the
  -- vehicle, so the HUD compares the fitted parts with the ones paid for after each spawn. The
  -- difference is billed on Pay, or the paid parts are put back on Undo. The respawn also mends
  -- all damage, so the bill includes the repair the car needed just before its first change.
  function c:selectorVehicleAction(action, model)
    if self.state ~= 'READY' or not self.arrived or not self.ownedParts then return end
    self.selectorVehicle = { action = action, model = model, at = self.clock, fromId = self.ownedParts.id }
    self.vehicleEvent = { source = action, model = model, fromId = self.ownedParts.id }
  end

  function c:selectorSpawnCompleted(model, config)
    local event = self.selectorVehicle
    if not event or event.action ~= 'spawn_new' then return end
    event.model, event.config, event.completed = model, config, true
    self.partsCheckDue = true
  end

  function c:vehicleSwitched(oldId, id, player)
    if player and player ~= 0 or not id or id == oldId then return end
    local fromWalker = self.onFoot or (oldId and self.garage and self.garage.isWalker and self.garage:isWalker(oldId))
    if self:enteredDepotTruck(id, fromWalker) then return end
    self.partsCheckDue = true
    local event = self.selectorVehicle
    if event and self.clock - event.at < 15 then event.switchedTo = id end
  end

  function c:vehicleSpawned(vehicleId)
    if self:depotParkedVehicle(vehicleId) then return end
    if self.policyActive and self:policyActive() and vehicleId then
      -- The parts menu can respawn a different configuration with the same ID.
      local r=self.survey
      for key,live in pairs(r.live or {}) do
        if live.id==vehicleId then
          r.live[key],r.samples[vehicleId],r.quote,r.resumeParts=nil,nil,nil,nil
        end
      end
    end
    local event = self.selectorVehicle
    if event and self.clock - event.at < 15 and vehicleId then
      event.spawned = vehicleId
    end
    -- Getting out spawns the walking mode's unicycle: the car is left as it was.
    if vehicleId ~= nil and self.garage and self.garage.isWalker and self.garage:isWalker(vehicleId) then return end
    -- The player's trailer coming out is not a change to their car.
    if self.trailerSpawning or (vehicleId ~= nil and self.trailerOut and vehicleId == self.trailerOut.id)
      or (self.trainVehicle and self:trainVehicle(vehicleId)) then
      -- Not one we spawned: the game's parts menu (or a reload) respawned it. Its parts are checked
      -- next tick, and a change opens a trailer parts bill (watchTrailerParts).
      if not self.trailerSpawning and self.trailerOut then self.trailerOut.respawned = true end
      return
    end
    self.partsCheckDue, self.respawned, self.wearDue = true, true, true
    -- The respawn mends the truck: its insured damage is kept for the bill it may open (crashCover.lua's insuredFor).
    if self.insured then self.insuredStash, self.insured = self.insured, nil end
    -- A respawn can put the camera back to the car's default, or on the free camera (camera.lua).
    if self.cameraSettle and self:playerCar(vehicleId) then self:cameraSettle() end
    -- The new car drops onto its springs: see SETTLE_SECONDS.
    self:startSettle()
    -- Seen by a hire waiting for its vehicle, or for the car coming back: when the sightseeing car
    -- and the player's own car are both Moonhawks, the model alone does not tell them apart.
    if self.hire and (self.hire.stage == 'spawning' or self.hire.stage == 'swapping') then self.hire.respawned = true end
    if self.secondHand then self.secondHand.spawned = true end
  end

  -- Insert, and the game's own recovery, put the car back as new without a respawn: the tank is
  -- filled and the load's weight drops off, so both are put back as after a respawn. The damage it
  -- had stays owed (see watchResets).
  function c:vehicleReset(vehicleId)
    local owned = self.ownedParts
    if not owned or vehicleId ~= owned.id then return end
    if self.fuel and self.fuel.vehicleId == owned.id then self.fuel.restore = true end
    if self.policyActive and self:policyActive() then
      local r=self.survey
      local key=require('earthFreight/rigSurvey').key(self)
      local live=r.live and r.live[key]
      if live and self:policyState().damage[key] then live.reset=true end
      require('earthFreight/repairAssessment').event(self,key..' reset '..(r.pending and 'authorised' or 'external'))
    end
    self.appliedWeight, self.respawned = nil, true
    self:startSettle()
    -- Earth's teleport puts the car down with a reset, and can leave the free camera on (camera.lua).
    if self.cameraSettle then self:cameraSettle(camera.LONG_CHECKS, true) end
  end

  -- Called every tick: when the car's damage drops with no repair or respawn of ours going on, the
  -- game has reset it. The car looks new, but, as after a reload, the repair it needed is still
  -- owed, so the repair bill and the insurance offer stay as they were. Relocating resets it too
  -- (Earth's teleport places the car with a reset); its damage can be unreadable while Earth loads
  -- the terrain, so the last reading is kept until it can be read again.
  function c:watchResets()
    if self.policyActive and self:policyActive() then return end
    -- Before the car of this game is given (the starter, or the car of the last save), the player
    -- is in a car that is about to be replaced, such as the old game's car after New game: a reset
    -- on the way to the start, as Earth's teleport does, owes nothing.
    if not self.vehicleProvided then
      self.rawDamage = nil
      return
    end
    local raw, owned = self:vehicleDamage(), self.ownedParts
    if not raw and owned and not self.ourRespawn and not self.insurancePending then return end
    if not raw or not owned or raw.id ~= owned.id or self.ourRespawn or self.insurancePending then
      self.rawDamage = nil
      return
    end
    local before = self.rawDamage
    self.rawDamage = raw
    if not before or before.id ~= raw.id or M.resetDrop(before.damage,raw.damage)==0 then return end
    -- Under crash cover a reset fixes a crash's damage for free; the rest is a repair, charged or owed (crashCover.lua).
    if self:repairCovered() then
      local uninsured = self:uninsuredDamage(before.damage - raw.damage, raw.id)
      self.insured = nil
      self:chargeReset(uninsured, raw.id)
      return
    end
    self.owedDamage = self.owedDamage + before.damage - raw.damage
    self.quote = nil
    self.diag:event('reset_owed', string.format('%.1f damage', before.damage - raw.damage))
    local owed = pricing.repairCost(self.owedDamage, pricing.carWorth(owned))
    if owed > 0 then
      local towed = self.towedAt and self.clock - self.towedAt <= M.GRACE_SECONDS
      self:showFlash('cancelled', 'REPAIR STILL OWED', (towed and 'Towing does not fix the car. ' or 'Resetting the car does not fix it for free. ')
        .. dollars(owed) .. ' is still owed on the Garage tab.')
    end
  end

  -- Adopts the fitted parts as paid for, when there is nothing to charge against. Lines them up
  -- with the parts the car's config comes with, so the parts fitted since count in its worth.
  function c:adoptParts(snapshot)
    if snapshot.stock == nil and self.garage and self.garage.stockParts then
      local ok, stock = pcall(self.garage.stockParts, self.garage, snapshot)
      snapshot.stock = ok and stock or nil
    end
    self.ownedParts, self.pendingParts, self.pendingCar, self.truckBack = snapshot, nil, nil, nil
    self.diag:event('parts_owned', tostring(snapshot.model) .. ' #' .. tostring(snapshot.id))
  end

  function c:checkParts()
    local snapshot = self.garage:parts()
    if not snapshot then return false end
    -- A second-hand car is priced once it has spawned (watchParts drops one that never does).
    -- Another car picked since is billed at its own price.
    local used = self.secondHand
    if used and not used.spawned then return false
    elseif used and snapshot.model ~= used.model then
      self.secondHand, used = nil, nil
    end
    self.fittedParts = snapshot
    local owned = self.ownedParts
    self:applyWear(snapshot)
    -- The starter or saved car comes as paid for, even when it replaced a car of the same model.
    if self.arrivingModel and snapshot.model == self.arrivingModel then
      -- A respawned car may not know its .pc file, or say our photo config: it keeps the name and
      -- config it was saved with.
      if not snapshot.configFile or snapshot.photo then
        snapshot.configFile, snapshot.photo = self.arrivingConfigFile, nil
        -- A config the player made is priced from its parts, not the Value they gave it.
        if self.garage.reprice then pcall(self.garage.reprice, self.garage, snapshot) end
      end
      snapshot.name = self.arrivingName or snapshot.name
      snapshot.value = snapshot.value or self.arrivingValue
      -- A second-hand car is worth what was paid for it, not the price of a new one.
      local arriving = self.arrivingUsed
      -- A Car yard car (paid) keeps its yard price too; only a second-hand car (with kilometres) is used.
      if arriving then snapshot.value, snapshot.paid, snapshot.used, snapshot.km = arriving.value, true, arriving.used or nil, arriving.km end
      -- Kept for ARRIVAL_GRACE: when the car swapped in is the same model as the one swapped out, this snapshot can be
      -- the old car read a moment early, and the real one comes after it (issue 391: Park here & switch billed parts).
      -- Only a later reading with exactly the parts the swapped-in car was parked with counts as it (arrivingParts).
      self.recentArrival = self.arrivingParts and { model = snapshot.model, at = self.clock or 0, name = snapshot.name,
        configFile = snapshot.configFile, value = snapshot.value, paid = snapshot.paid, used = snapshot.used, km = snapshot.km,
        parts = self.arrivingParts } or nil
      self.arrivingModel, self.arrivingValue, self.arrivingUsed, self.arrivingParts = nil, nil, nil, nil
      self.arrivingName, self.arrivingConfigFile = nil, nil
      self:adoptParts(snapshot)
      return true
    end
    if not self.profile or self.error or not owned then
      self:adoptParts(snapshot)
      return true
    end
    -- The truck coming back after a trailer was picked in the vehicle menu: wait for it.
    local back = self.truckBack
    if back then
      if snapshot.id == back.id and snapshot.model == back.model and (self.clock or 0) - back.at < trailers.TRUCK_BACK_SECONDS then
        return false
      end
      self.truckBack = nil
    end
    -- The car just swapped in, of the same model, finishing loading after an early reading: still the car that came,
    -- not a purchase or a parts bill. Never for a car picked in the game's vehicle menu.
    local recent = self.recentArrival
    if recent and (self.clock or 0) - recent.at > M.ARRIVAL_GRACE then self.recentArrival, recent = nil, nil end
    if recent and not used and not self.selectorVehicle and snapshot.model == recent.model
        and M.sameParts(recent.parts, snapshot.parts) then
      self.recentArrival = nil
      if not snapshot.configFile or snapshot.photo then snapshot.configFile, snapshot.photo = recent.configFile, nil end
      snapshot.name = recent.name or snapshot.name
      snapshot.value = recent.value or snapshot.value
      snapshot.paid, snapshot.used, snapshot.km = recent.paid, recent.used, recent.km
      self.diag:event('arrival_settled', tostring(snapshot.model) .. ' #' .. tostring(snapshot.id))
      self:adoptParts(snapshot)
      return true
    end
    -- A trailer (or a prop) picked in the game's vehicle menu is not a car: see trailers.lua.
    if not used and (owned.id ~= snapshot.id or owned.model ~= snapshot.model) and self.vehiclePicked then
      local kind = trailers.pickKind(self.garage.vehicleType and self.garage:vehicleType(snapshot.model), snapshot.model)
      if kind then return self:vehiclePicked(snapshot, kind) end
    end
    -- A different vehicle, or a different model in place of this one, is a car the player is buying.
    local event = self.selectorVehicle
    local spawnedFromMenu = event and event.action == 'spawn_new' and self.clock - event.at < 8
      and event.spawned == snapshot.id and (not event.model or event.model == snapshot.model)
    -- BeamNG may reuse the same object ID for Spawn New. The request alone is also
    -- emitted for failed spawns, so wait for both selector completion and a vehicle callback.
    if spawnedFromMenu and not event.completed and snapshot.id == owned.id then return false end
    local sameIdPurchase = spawnedFromMenu and event.completed and snapshot.id == owned.id
    local pending = self.pendingCar
    local continuingPurchase = pending and pending.selectorSameId and pending.id == snapshot.id and pending.model == snapshot.model
    if used or sameIdPurchase or continuingPurchase or owned.id ~= snapshot.id or owned.model ~= snapshot.model then
      self.vehicleEvent = { source = event and event.action or continuingPurchase and 'spawn_new' or 'vehicle_change',
        classification = 'purchase', id = snapshot.id, model = snapshot.model, fromId = owned.id }
      self.selectorVehicle = nil
      local quoted = self:quoteCar(snapshot)
      if quoted then self.pendingCar.selectorSameId = sameIdPurchase or continuingPurchase or nil end
      return quoted
    end
    -- The same car, saying our photo config since its photo was taken, is still the car it was.
    if snapshot.photo then
      snapshot.configFile, snapshot.name, snapshot.photo = owned.configFile, owned.name, nil
      snapshot.value = snapshot.value or owned.value
      -- A car from a config the player made keeps being priced from its parts.
      if owned.homemade and self.garage.reprice then pcall(self.garage.reprice, self.garage, snapshot) end
    end
    -- Part changes keep a second-hand car's value and kilometres, and a Car yard car's price.
    if owned.used then snapshot.value, snapshot.used, snapshot.km = owned.value, true, owned.km end
    if owned.paid then snapshot.value, snapshot.paid = owned.value, true end
    -- A free part fitted at a loot drop (lootDrops.lua): taken in as paid for, with no bill, once the truck has it.
    if self.lootFitting and self.lootFitted and pricing.partsDiff(owned, snapshot) then return self:lootFitted(snapshot) end
    if self.pendingCar then
      self.pendingCar = nil
      self.carFeedback = 'Back in your own car. Nothing to pay.'
    end
    local diff = pricing.partsDiff(owned, snapshot)
    if not diff then
      if self.pendingParts then
        self.partsFeedback = 'Part changes undone. Nothing to pay.'
        -- Undone in the parts menu, where the HUD is hidden; Undo on the HUD says so itself.
        if not self.ourRespawn then self:toast('info', 'Parts bill', 'Part changes undone. Nothing to pay.') end
        -- Undoing them in the parts menu respawned the car again: the bill's repair is still owed.
        local pending = self.pendingParts
        if not self.ourRespawn then
          self.owedDamage = (pending.damage or 0) + math.max(0, self.owedDamage - (pending.owedBefore or self.owedDamage))
        end
      elseif self.respawned and not self.ourRespawn then
        -- The game reloaded the car with the same parts, which mends it: its repair is still owed.
        local d = self.lastDamage
        if d and d.id == snapshot.id then self.owedDamage = d.damage end
      end
      self.pendingParts = nil
      return true
    end
    self.vehicleEvent = { source = event and event.action or 'configuration_change', classification = 'parts',
      id = snapshot.id, model = snapshot.model, fromId = owned.id }
    self.selectorVehicle = nil
    local previous = self.pendingParts
    local damage = previous and previous.damage
      or (self.lastDamage and self.lastDamage.id == snapshot.id and self:uninsuredDamage(self.lastDamage.damage, snapshot.id))
      or self.owedDamage
    -- The physical parts swap restores the car. The service invoice owns its repair.
    local repair = self.policyActive and self:policyActive() and 0 or self:repairPrice(damage, self:carValueOf(snapshot.id))
    local position = previous and previous.position
      or (self.lastSample and self.lastSample.valid and location.copy(self.lastSample)) or nil
    self.pendingParts = {
      id = snapshot.id, added = diff.added, removed = diff.removed, partsCost = diff.cost,
      repair = repair, damage = damage, cost = diff.cost + repair, position = position,
      -- What was owed when the bill opened, which its repair covers; a reset since adds to it.
      owedBefore = previous and previous.owedBefore or self.owedDamage,
    }
    self.quote = nil
    -- The bill on the HUD shows the total, what the player is short and what to press.
    self.partsFeedback = nil
    self.diag:event('parts_quote', string.format('%d parts, %d repair', diff.cost, repair))
    if not previous or billKey(previous) ~= billKey(self.pendingParts) then self:showPartsBill() end
    return true
  end

  -- The HUD is hidden while the game's parts menu is open, so each change to the bill also opens a
  -- box over the menu: the total so far, how it splits, the player's money and what they are short. It stays until
  -- the player closes it, the bill is paid or undone, or the menu closes and the HUD is back. The
  -- HUD app shows the box and says so; if it has not within BILL_FALLBACK_SECONDS, a corner pop-up
  -- shows the bill instead.
  function c:showPartsBill(trailer)
    local bill = trailer and self.pendingTrailerParts or self.pendingParts
    if not bill then return end
    local balance = self.profile and self.profile.progression.balance
    local short = balance and bill.cost - balance
    short = short and short > 0 and short or nil
    self.partsBillSerial = (self.partsBillSerial or 0) + 1
    local partsCost = bill.partsCost or bill.cost
    local repair = bill.repair or 0
    local popup = {
      open = true, serial = self.partsBillSerial, trailer = trailer or nil,
      total = (trailer and 'Trailer parts bill so far: ' or 'Parts bill so far: ') .. dollars(bill.cost),
      detail = trailer and ('Trailer parts ' .. dollars(partsCost) .. '.')
        or ((partsCost < 0 and ('Parts refund ' .. dollars(-partsCost)) or ('Parts ' .. dollars(partsCost)))
          .. ', repair ' .. dollars(repair) .. '.'),
      money = balance and ('You have ' .. dollars(balance) .. '.') or nil,
      short = short and ('You are ' .. dollars(short) .. ' short.') or nil,
      hint = 'Paying or undoing takes you back to your car. You can also pay or undo on the Garage tab.',
      lines = {}, cost = bill.cost,
      payAllowed = (trailer and self:buyTrailerPartsAllowed() or (not trailer and self:buyPartsAllowed())) and true or false,
    }
    -- The same lines as the bill on the Garage tab.
    for _, part in ipairs(bill.added) do popup.lines[#popup.lines + 1] = { label = '+ ' .. part.name, amount = dollars(part.price) } end
    for _, part in ipairs(bill.removed) do
      popup.lines[#popup.lines + 1] = { label = '- ' .. part.name .. ' (sold back)', amount = '-' .. dollars(part.refund) }
    end
    if repair > 0 then popup.lines[#popup.lines + 1] = { label = 'Repair (damage before the change)', amount = dollars(repair) } end
    -- The licence class the car is with these parts, and the licence held (licence.lua).
    local licenceLine, overLicence
    if not trailer and self.partsLicenceLine then licenceLine, overLicence = self:partsLicenceLine() end
    popup.licence, popup.licenceOver = licenceLine, overLicence or nil
    if not popup.payAllowed and not short and not overLicence then
      popup.payWhy = trailer and (self:trailerPartsProblem() or 'You cannot pay for these parts right now.')
        or 'Your job would not fit with these parts. Deliver it first, or undo the changes.'
    end
    self.partsBill = { serial = popup.serial, at = self.clock, popup = popup, trailer = trailer or nil }
    if self.trigger then pcall(self.trigger, 'EarthFreightPartsBill', popup) end
  end

  -- Pay on the parts bill box. Only pays the bill the box showed; says how it went in a corner pop-up.
  -- Paid, the parts menu closes and the player is back in the car (the camera goes back as for any menu close).
  -- Not paid, the menu stays open so they can change the parts.
  function c:payPartsBill(serial)
    if not self.partsBill or self.partsBill.serial ~= serial then
      self:toast('warning', 'Parts bill', 'The bill changed. Check the new one and pay again.')
      return false
    end
    local ok
    if self.partsBill.trailer then
      ok = self:buyTrailerParts()
      self:toast(ok and 'success' or 'warning', 'Trailer parts bill', self.trailerFeedback or 'Could not pay. Try again on the Garage tab.')
    else
      ok = self:buyParts()
      self:toast(ok and 'success' or 'warning', 'Parts bill', self.partsFeedback or 'Could not pay. Try again on the Garage tab.')
    end
    if ok and self.trigger then pcall(self.trigger, 'ChangeState', { state = 'play' }) end
    return ok
  end

  -- Undo and leave on the parts bill box: puts the paid parts back and closes the parts menu, in one click.
  -- If the undo fails the menu stays open, with a corner pop-up saying why.
  function c:undoPartsBill(serial)
    if not self.partsBill or self.partsBill.serial ~= serial then
      self:toast('warning', 'Parts bill', 'The bill changed. Check the new one first.')
      return false
    end
    local ok
    if self.partsBill.trailer then
      ok = self:revertTrailerParts(false)
      self:toast(ok and 'info' or 'warning', 'Trailer parts bill', self.trailerFeedback or 'Could not undo. Try again on the Garage tab.')
    else
      ok = self:revertParts(false)
      self:toast(ok and 'info' or 'warning', 'Parts bill', self.partsFeedback or 'Could not undo. Try again on the Garage tab.')
    end
    if ok and self.trigger then pcall(self.trigger, 'ChangeState', { state = 'play' }) end
    return ok
  end

  -- The HUD app showed the parts bill box.
  function c:partsBillShown(serial)
    if self.partsBill and self.partsBill.serial == serial then self.partsBill.shown = true end
  end

  -- Called every tick: closes the parts bill box once the bill is paid or undone, and falls back to
  -- a corner pop-up when the box did not show.
  function c:watchPartsBill()
    local open = self.partsBill
    if not open then return end
    if not (open.trailer and self.pendingTrailerParts or (not open.trailer and self.pendingParts)) then
      self.partsBill = nil
      if self.trigger then pcall(self.trigger, 'EarthFreightPartsBill', { open = false }) end
    elseif not open.shown and not open.fellBack and self.clock - open.at >= M.BILL_FALLBACK_SECONDS then
      open.fellBack = true
      local p = open.popup
      self:toast(p.short and 'warning' or 'info', open.trailer and 'Trailer parts bill' or 'Parts bill',
        p.total .. ' (' .. p.detail:gsub('%.$', ''):lower() .. ').' .. (p.money and (' ' .. p.money) or '')
          .. (p.short and (' ' .. p.short) or '') .. ' ' .. p.hint)
    end
  end

  -- Cars. Picking a car in the game's vehicle selector, or getting into any car that is not the
  -- player's, opens a bill: the car's price, plus parts changed on it since, less the trade-in of
  -- the player's car. The swap mends the old car, so its damage is frozen into the bill.
  -- What the player's car trades in for, less the repair its damage needs: the trade-in and repair.
  -- Both go by what the car is worth with its parts.
  function c:tradeIn(oldDamage)
    local worth = pricing.carWorth(self.ownedParts)
    local repair = self.policyActive and self:policyActive() and self:policyCost() or pricing.repairCost(oldDamage, worth)
    return math.max(0, math.floor((worth or pricing.DEFAULT_CAR_PRICE) * pricing.CAR_TRADE_IN_SHARE + 0.5) - repair), repair
  end

  -- The damage the player's car has now, frozen into a car bill when it opens.
  function c:carDamageNow()
    local owned = self.ownedParts
    return (self.pendingParts and self.pendingParts.damage)
      or (self.lastDamage and self.lastDamage.id == owned.id and self:uninsuredDamage(self.lastDamage.damage, owned.id))
      or self.owedDamage
  end

  function c:quoteCar(snapshot)
    local owned, previous = self.ownedParts, self.pendingCar
    local sameCar = previous and previous.id == snapshot.id and previous.model == snapshot.model
    local oldDamage = previous and previous.oldDamage or self:carDamageNow()
    local base = sameCar and previous.base or snapshot
    -- A second-hand car's price is the one it was offered at.
    local used = self.secondHand
    if used and not sameCar then base.value, base.name, base.yardPrice = used.price, used.name, used.new or nil end
    local extras = pricing.partsDiff(base, snapshot)
    local price = math.floor((base.value or pricing.DEFAULT_CAR_PRICE) + 0.5)
    local tradeIn, repair = self:tradeIn(oldDamage)
    local extrasCost = extras and extras.cost or 0
    self.pendingParts, self.quote = nil, nil
    -- The fuel the old car had, which it keeps if it is sent home.
    local oldFuel
    if previous then oldFuel = previous.oldFuel
    elseif self.fuel and self.fuel.vehicleId == owned.id then oldFuel = self.fuel.litres end
    self.pendingCar = {
      -- A car from the Car yard (carYard.lua) comes the second-hand car's way, but new: its bill is a new car's.
      id = snapshot.id, model = snapshot.model, name = base.name or snapshot.model, base = base, used = used and not used.new and used or nil,
      price = price, extras = extrasCost, tradeIn = tradeIn, repair = repair, oldDamage = oldDamage, oldFuel = oldFuel,
      cost = math.max(0, price + extrasCost - tradeIn), fromId = owned.id,
      -- Keeping the old car and sending it home: no trade-in.
      keepCost = price + extrasCost,
      position = previous and previous.position
        or (self.lastSample and self.lastSample.valid and location.copy(self.lastSample)) or nil,
    }
    -- The bill on the HUD shows the total, what the player is short and any load in the way.
    self.carFeedback = nil
    -- Picked in the game's vehicle menu, which is still open over the HUD: see watchMenuPick.
    local menu = self.partsCamera
    if menu and menu.cars and not used then self.menuPick = { id = snapshot.id, at = self.clock } end
    self.diag:event('car_quote', string.format('%s %d, trade-in %d', tostring(snapshot.model), self.pendingCar.cost, tradeIn))
    return true
  end

  -- The box over the vehicle menu for a car above the player's licence: what the car is, the licence it needs and the
  -- one they hold, with Pick another (the menu stays open) and Get my car back. The HUD is hidden while the menu is open,
  -- so the HUD app puts the box on the page itself and says so; if it has not within BILL_FALLBACK_SECONDS, a corner
  -- pop-up says the same.
  function c:showTooBig(problem)
    local pending = self.pendingCar
    self.tooBigSerial = (self.tooBigSerial or 0) + 1
    local held = self.licence and self:licence()
    local need = self.billClass and self:billClass('car')
    local licence = require('earthFreight/licence')
    local needClass, heldClass = need and licence.CLASSES[need], held and licence.get(held.class)
    if licence.isAircraft(pending.model) then needClass = licence.PILOT end
    -- How to get there: the licence ready to buy now, or the km still to drive for the one needed.
    local hint
    local ready = held and licence.ready(held)
    if ready and ready.id == (needClass and needClass.id) then
      hint = 'Your ' .. ready.name .. ' licence is ready: get it for ' .. dollars(ready.price) .. ' on the Licence card on the Garage page.'
    elseif needClass == licence.PILOT then
      hint = 'Get the Pilot licence for ' .. dollars(licence.PILOT.price) .. ' at the Aircraft yard on the Garage page.'
    elseif needClass and held then
      local left = math.max(0, needClass.km - (held.km or 0))
      hint = left > 0 and ('A ' .. needClass.name .. ' licence takes ' .. math.ceil(left) .. ' km more of driving in your highest class, then each licence on the way.')
        or ('Get each licence up to ' .. needClass.name .. ' on the Licence card on the Garage page.')
    end
    local box = { open = true, serial = self.tooBigSerial, name = tostring(pending.name or pending.model),
      need = needClass and { id = needClass.id, name = needClass.name } or nil,
      held = heldClass and { id = heldClass.id, name = heldClass.name } or nil, hint = hint, text = problem }
    self.tooBig = { serial = box.serial, bill = pending, at = self.clock, problem = problem }
    if self.trigger then pcall(self.trigger, 'EarthFreightTooBig', box) end
  end

  -- The HUD app showed the box.
  function c:tooBigShown(serial)
    if self.tooBig and self.tooBig.serial == serial then self.tooBig.shown = true end
  end

  -- Get my car back on the box: the player's own car back, and the menu closed.
  function c:tooBigBack()
    local ok = self.pendingCar ~= nil and self:revertCar(false)
    if self.trigger then pcall(self.trigger, 'ChangeState', { state = 'play' }) end
    return ok
  end

  -- Called every tick: closes the box once its car is paid for, given back or swapped for another, or the menu has
  -- closed, and falls back to a corner pop-up when the box did not show.
  local function watchTooBig(self)
    local open = self.tooBig
    if not open then return end
    if self.pendingCar ~= open.bill or not self.partsCamera then
      self.tooBig = nil
      if self.trigger then pcall(self.trigger, 'EarthFreightTooBig', { open = false }) end
    elseif not open.shown and not open.fellBack and self.clock - open.at >= M.BILL_FALLBACK_SECONDS then
      open.fellBack = true
      self:toast('warning', 'Above your licence', open.problem .. ' Pick another one, or leave this menu and press Get my car back.', 15)
    end
  end

  -- Called every tick. A car picked in the game's vehicle menu that the player's licence covers closes the menu, so
  -- they are back in the car with its bill open on the Garage tab (carBillShown in the view). A car above their
  -- licence leaves the menu open, with a box over it saying why (showTooBig), so they can pick another.
  function c:watchMenuPick()
    watchTooBig(self)
    local pick = self.menuPick
    if not pick then return end
    local pending = self.pendingCar
    -- Paid for, undone, swapped for another car, or the menu closed already.
    if not pending or pending.id ~= pick.id or not self.partsCamera then
      self.menuPick = nil
      return
    end
    local class = self.billClass and self:billClass('car') or nil
    if class == nil and self.clock - pick.at < M.MENU_PICK_WAIT then return end
    self.menuPick = nil
    local problem = self.billLicenceProblem and self:billLicenceProblem('car') or nil
    if problem then
      self:showTooBig(problem)
      self.diag:event('menu_pick_over_licence', tostring(pending.model), 'W')
      return
    end
    if self.trigger then pcall(self.trigger, 'ChangeState', { state = 'play' }) end
    self.carBillShown = (self.carBillShown or 0) + 1
    self.diag:event('menu_pick_closed', tostring(pending.model))
  end

  function c:buyCarAllowed()
    return self.pendingCar ~= nil and not self.load and not self.bulkLoad and self:canAfford(self.pendingCar.cost) and self:debtOwed() == 0
  end

  -- Keep the old car: allowed with a free slot in Your cars.
  function c:keepCarAllowed()
    return self.pendingCar ~= nil and self:carSlotFree() and not self.load and not self.bulkLoad and self:canAfford(self.pendingCar.keepCost)
      and self:debtOwed() == 0
  end

  -- The player's car as Your cars keeps it parked, from the parts paid for, after another car has taken its place.
  function c:oldCarRecord(pending)
    local owned = self.ownedParts
    if not owned or type(owned.config) ~= 'table' then return nil end
    local source = owned.config
    local config = persistence.plainConfig({ model = source.model or owned.model, parts = source.parts, partsTree = source.partsTree,
      partConfigFilename = owned.configFile or source.partConfigFilename, vars = source.vars, paints = source.paints,
      licenseName = source.licenseName })
    local name = self:savedVehicleName()
    return persistence.storedCar({ config = config, name = name, assetId = self.depotActiveCarId, parking = self.depotActiveCarBay,
      damage = pending.oldDamage and pending.oldDamage > 0 and math.min(9007199254740991, pending.oldDamage) or nil,
      fuelLitres = pending.oldFuel, value = (owned.used or owned.paid) and owned.value or nil, km = owned.used and owned.km or nil,
      worth = pricing.carWorth(owned) })
  end

  -- Pays the car bill. With keep, the old car is parked in a free slot of Your cars instead of traded in.
  function c:buyCar(keep)
    if self.bulkLoad then return false end
    if not self.profile or self.error then
      self.carFeedback = 'Buying cars is unavailable right now. Check the status above.'
      return false
    end
    local pending = self.pendingCar
    if not pending then
      self.carFeedback = 'No car to pay for.'
      return false
    end
    if self.load then
      self.carFeedback = 'Deliver or abandon your job before changing cars.'
      return false
    end
    if self:towDebtProblem() then
      self.carFeedback = self:towDebtProblem()
      return false
    end
    if not self:checkParts() then
      self.carFeedback = 'Could not read the car. Try again in a moment.'
      return false
    end
    if not self.pendingCar then return false end
    if self.pendingCar.cost ~= pending.cost or self.pendingCar.keepCost ~= pending.keepCost or self.pendingCar.id ~= pending.id then
      self.carFeedback = 'The car changed, so the bill was updated. Check it and buy again.'
      return false
    end
    local cost, kept = pending.cost, nil
    if keep then
      if not self:carSlotFree() then
        self.carFeedback = 'Every slot in Your cars is taken. Sell a parked car first, or trade this one in.'
        return false
      end
      kept = self:oldCarRecord(pending)
      if not kept then
        self.carFeedback = 'Your old car could not be stored. Trade it in instead.'
        self.diag:event('keep_car_failed', 'unsaved_config', 'W')
        return false
      end
      cost = pending.keepCost
    end
    if not self:spend(cost, 'car') then
      self.carFeedback = 'Not enough money. You need ' .. dollars(cost - self.profile.progression.balance) .. ' more.'
      return false
    end
    if not kept and self.policyActive and self:policyActive() then self:retireBill('truck:',self.depotActiveCarId) end
    self.depotActiveCarId, self.depotActiveCarBay = nil, nil
    if kept then
      self.storedCars = self.storedCars or {}
      self.storedCars[#self.storedCars + 1] = kept
    end
    -- Later part changes are priced against what was paid for, so the car keeps its own Value. A
    -- second-hand car's value is its price, and it keeps the kilometres it came with.
    local snapshot = self.fittedParts
    snapshot.value = pending.base.value
    -- A Car yard car keeps its yard price too, not the game's price for its config.
    if pending.base.yardPrice then snapshot.paid = true end
    if pending.used then
      snapshot.used, snapshot.km = true, pending.used.km
      self.soldUsed[pending.used.id] = true
    end
    self.secondHand = nil
    local previous = self.ownedParts and self.ownedParts.model
    self:adoptParts(snapshot)
    -- The last car's photo is not this one's, even of the same model: the card shows the new car's
    -- own picture until its photo is taken.
    if self.garage and self.garage.removePhoto then
      if previous then self.garage:removePhoto(previous) end
      if snapshot.model ~= previous then self.garage:removePhoto(snapshot.model) end
    end
    self.photoModel, self.photoStamp = nil, nil
    self.owedDamage, self.fuel = 0, nil
    self.carFeedback = 'Bought ' .. tostring(pending.name) .. ' for ' .. dollars(cost) .. '.'
      .. (kept and (' Your ' .. tostring(kept.name or kept.config.model) .. ' is parked in slot ' .. tostring(#self.storedCars + 1) .. ' of Your cars.') or '')
    self:autoSaveSoon('buying your car')
    self:photoSoon()
    return true
  end

  -- Second-hand cars. Buy second hand on the Garage tab lists the cars for sale in the town the
  -- player is in, or the nearest one; each town always has the same ones. Buying one spawns it in
  -- place of the player's car, looking worn, and opens the usual car bill at its second-hand price.
  c.soldUsed = c.soldUsed or {}

  -- The town whose cars are for sale: the one the player is in, or else the nearest.
  function c:usedCarTown()
    local sample = self.lastSample
    if not sample or not sample.valid then return nil end
    return self:here() or (places.nearest(sample, 1)[1] or {}).place
  end

  -- The cars for sale in that town, worked out once per town.
  function c:usedOffers()
    local town = self:usedCarTown()
    if not town or not self.garage or not self.garage.configs then return nil end
    if not self.usedCache or self.usedCache.town ~= town.id then
      self.usedCache = { town = town.id, offers = usedCars.offers(town.id, usedCars.candidates(self.garage:configs())) }
    end
    return town, self.usedCache.offers
  end

  -- Why a second-hand car cannot be bought now, or nil when it can.
  function c:usedCarProblem()
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived or not self.ownedParts then
      return 'Second-hand cars are unavailable right now.'
    end
    if self.hire then return self:awayText() end
    if self.onFoot then return 'Get back in your car first.' end
    if self:towDebtProblem() then return self:towDebtProblem() end
    if self.load or self.bulkLoad then return 'Deliver or abandon your job before changing cars.' end
    if self.pendingCar or self.pendingParts or self.pendingTrailerParts or self.pendingTrailer then return 'Pay for or undo the bill above first.' end
    if self.secondHand then return 'Bringing the car out...' end
    if not self.odometer:stopped() then return 'Stop the car to look at second-hand cars.' end
  end

  function c:openUsedCars(open)
    self.usedCarsOpen = open
    self.carFeedback = nil
  end

  -- The Buy second hand list for the Garage tab, while it is open.
  function c:usedCarsView()
    if not self.usedCarsOpen then return nil end
    local town, offers = self:usedOffers()
    if not town then return { problem = 'Second-hand cars are unavailable right now.', offers = {} } end
    local problem = self:usedCarProblem()
    local tradeIn = self.ownedParts and self:tradeIn(self:carDamageNow()) or 0
    local balance = self.profile and self.profile.progression.balance or 0
    local list = {}
    for slot, offer in ipairs(offers) do
      local cost = math.max(0, offer.price - tradeIn)
      local sold = self.soldUsed[offer.id] == true
      -- With a free slot in Your cars, the old car can be kept instead: the full price.
      local keepCost = self:carSlotFree() and offer.price or nil
      list[slot] = { slot = slot, name = offer.name, preview = offer.preview, price = offer.price, newPrice = offer.newPrice,
        share = offer.share, km = offer.km, cost = cost, keepCost = keepCost, sold = sold, short = cost > balance and cost - balance or nil,
        allowed = problem == nil and not sold and self:canAfford(cost) }
    end
    return { town = town.name, tradeIn = tradeIn, oldName = self.ownedParts and self.ownedParts.name or nil,
      offers = list, problem = problem }
  end

  -- Spawns the second-hand car in this slot of the list in place of the player's car. The bill
  -- for it then shows up as for any other car: Buy keeps it, Get my car back undoes it.
  function c:buyUsedCar(slot)
    local town, offers = self:usedOffers()
    local offer = town and offers[slot]
    if not offer then
      self.carFeedback = 'That car is no longer for sale here.'
      return false
    end
    local problem = self:usedCarProblem()
    if problem then
      self.carFeedback = problem
      return false
    end
    if self.soldUsed[offer.id] then
      self.carFeedback = 'You already bought that car.'
      return false
    end
    local cost = math.max(0, offer.price - self:tradeIn(self:carDamageNow()))
    if not self:canAfford(cost) then
      self.carFeedback = 'Not enough money. You need ' .. dollars(cost - self.profile.progression.balance) .. ' more.'
      return false
    end
    -- The car keeps the camera the player has now (camera.lua).
    if self.carryCamera then self:carryCamera() end
    -- Set before the spawn: the game may report it before spawnConfig returns.
    self.secondHand = { id = offer.id, model = offer.model, name = offer.name, price = offer.price, newPrice = offer.newPrice,
      km = offer.km, at = self.clock }
    self.ourRespawn = true
    local ok, why, detail = self.garage:spawnConfig(offer.model, offer.config)
    if not ok then
      self.secondHand, self.ourRespawn = nil, nil
      self.cameraCarry = nil
      self.carFeedback = 'Could not bring that car out. Try again in a moment.'
      self.diag:event('used_car_failed', tostring(why) .. (detail and (': ' .. detail) or ''), 'E')
      return false
    end
    self.usedCarsOpen, self.carFeedback = false, nil
    self.diag:event('used_car', offer.model .. '/' .. offer.key .. ' ' .. offer.price)
    return true
  end

  -- Second-hand cars look worn. A spawn makes a car look new, so after each one the player's
  -- second-hand car, or the one being bought, gets the wear of its kilometres back.
  function c:applyWear(snapshot)
    if not self.wearDue then return end
    self.wearDue = nil
    local used, owned, arriving = self.secondHand, self.ownedParts, self.arrivingUsed
    local km
    if used and used.spawned and snapshot.model == used.model then km = used.km
    elseif arriving and self.arrivingModel == snapshot.model then km = arriving.km
    elseif owned and owned.used and owned.id == snapshot.id and owned.model == snapshot.model then km = owned.km end
    if not km or not self.garage.wear then return end
    local ok, why = self.garage:wear(km, usedCars.look(km))
    if not ok then self.diag:event('wear_failed', tostring(why), 'W') end
  end

  -- Whether Save should keep the car's second-hand value and kilometres.
  function c:savedVehicleUsed()
    return self.ownedParts ~= nil and self.ownedParts.used == true
  end

  -- Puts the player back in their own car: the one they left, if it is still there, or else their
  -- car respawned in place. A respawned car looks new, but the repair it needed is still owed.
  function c:revertCar(droveOff)
    local pending, owned = self.pendingCar, self.ownedParts
    if not pending or not owned then
      self.carFeedback = 'No car to revert.'
      return false
    end
    local ok, why, detail
    local respawned = pending.id == pending.fromId
    if not respawned then
      ok = self.garage:enter(pending.fromId)
      respawned = not ok
    end
    self.secondHand = nil
    if respawned then
      self.arrivingModel, self.arrivingValue = owned.model, owned.value
      self.arrivingUsed = (owned.used or owned.paid) and { value = owned.value, km = owned.km, used = owned.used } or nil
      self:beforeRespawn()
      ok, why, detail = self.garage:spawnConfig(owned.model, owned.config)
      if not ok then
        self:respawnFailed()
        self.arrivingModel, self.arrivingValue, self.arrivingUsed = nil, nil, nil
        self.carFeedback = 'Could not bring your car back. Try again in a moment.'
        self.diag:event('car_revert_failed', tostring(why) .. (detail and (': ' .. detail) or ''), 'E')
        return false
      end
      self.owedDamage = pending.oldDamage
    end
    self.pendingCar = nil
    self.carFeedback = droveOff and 'You drove off without paying, so your own car is back.' or 'Your own car is back.'
    return true
  end

  -- Called every tick: checks parts after a spawn or vehicle switch, notes the damage the vehicle has
  -- before a change, and puts the paid parts back if the player drives off without paying.
  function c:watchParts()
    -- A hired helicopter, or the player on foot, is not a car the player is buying: the garage
    -- waits for them to be back in their car. Its last damage reading is kept, so a reset while
    -- they are out (as a tow can do) is still owed once they are back in.
    if not self.garage or self.hire or self.onFoot then return end
    local used = self.secondHand
    if used and not used.spawned and self.clock - used.at >= M.USED_SPAWN_SECONDS then
      self.secondHand, self.ourRespawn = nil, nil
      self.cameraCarry = nil
      self.carFeedback = 'That car did not turn up. Try again in a moment.'
    end
    local vehicleId = self.lastSample and self.lastSample.valid and self.lastSample.vehicle and self.lastSample.vehicle.id
    -- The player in their own trailer is not buying a car. When the mod has just respawned it (to fill its Load
    -- Volume or undo a trailer parts bill), the game may have put them in it: they go back to their car.
    local out = self.trailerOut
    -- In a trailer of their road train: not a car either.
    if vehicleId ~= nil and self.trainVehicle and self:trainVehicle(vehicleId) then return end
    if vehicleId ~= nil and out and vehicleId == out.id then
      if out.returnDriverUntil and self.clock <= out.returnDriverUntil and self.ownedParts and self.garage.enter
        and self.ownedParts.id ~= out.id and self.garage:enter(self.ownedParts.id) then
        out.returnDriverUntil = nil
        self.diag:event('back_from_trailer', tostring(out.id))
      end
      return
    end
    local expected = self.pendingCar and self.pendingCar.id or (self.ownedParts and self.ownedParts.id)
    if vehicleId ~= nil and expected ~= nil and vehicleId ~= expected then self.partsCheckDue = true end
    if not self.ownedParts then self.partsCheckDue = true end
    if self.partsCheckDue then
      -- Damage is frozen until the check: the respawn has already reset it.
      if self:checkParts() then self.partsCheckDue, self.ourRespawn, self.rawDamage, self.insuredStash = false, nil, nil, nil end
      return
    end
    self:watchResets()
    self:watchCrashes(self.rawDamage)
    self:watchPhoto()
    local inspected = self:inspectDamage()
    if inspected then
      self.lastDamage = inspected
      if self.policyActive and self:policyActive() then
        self.survey.workshop={at=self.clock,id=inspected.id,damage=inspected.damage-self.owedDamage}
      end
    end
    local pending = self.pendingCar or self.pendingParts
    if pending and self.lastSample and self.lastSample.valid then
      if not pending.position then pending.position = location.copy(self.lastSample)
      else
        local moved = location.distance(pending.position, self.lastSample)
        local revert = self.pendingCar and self.revertCar or self.revertParts
        -- A failed revert is retried after another stretch of driving, not every frame.
        -- A rocket is not taken away in the air: its test flight ends when it has landed.
        if moved and moved > M.UNPAID_PARTS_DRIVE_LIMIT and not (self.unhiredRocketUp and self:unhiredRocketUp()) and not revert(self, true) then
          pending.position = location.copy(self.lastSample)
        end
      end
    end
  end

  -- Confirms the bill still matches what is fitted. Returns the pending change, or nil after re-quoting.
  local function currentBill(self)
    local pending = self.pendingParts
    if not pending then
      self.partsFeedback = 'No part changes to pay for.'
      return nil
    end
    local before = pending.cost
    if not self:checkParts() then
      self.partsFeedback = 'Could not read the fitted parts. Try again in a moment.'
      return nil
    end
    if not self.pendingParts then return nil end
    if self.pendingParts.cost ~= before then
      self.partsFeedback = 'The parts changed, so the bill was updated. Check it and pay again.'
      return nil
    end
    return self.pendingParts
  end

  -- Whether the load on board still fits the space these parts give.
  function c:loadFits(snapshot)
    -- The job's truck parked for a robber chase keeps the load (thief.lua): the chase car carries none of it.
    if not self.load or self:jobCarParked() then return true end
    local space = cargo.capacity(snapshot)
    local good = goods.get(self.load.good)
    -- The load went into the boxes (or tanks) the car has now. If those are still fitted, other parts (a turbo,
    -- wheels) do not change its room: a tanker's built-in tank and a tank's real size come only from the car,
    -- whose answer a part change's respawn clears, so the guess from part names would wrongly say no.
    local owned = self.ownedParts and cargo.capacity(self.ownedParts)
    local key = good and good.kind == 'fluid' and 'tankParts' or 'parts'
    if owned and table.concat(owned[key], '\n') == table.concat(space[key], '\n') then return true end
    -- What is in the trailer does not need room in the car.
    local inTrailer = good and (self.load.trailerUnits or 0) or 0
    local slots = self.load.slots - inTrailer * (good and good.slots or 0)
    local kg = self.load.kg - inTrailer * (good and good.kg or 0)
    if good and good.kind == 'fluid' then return slots <= space.litres and kg <= space.tankKg end
    return slots <= space.slots and kg <= space.kg
  end

  function c:buyPartsAllowed()
    return self.pendingParts ~= nil and self:canAfford(self.pendingParts.cost) and self:debtOwed() == 0
      and (not self.fittedParts or self:loadFits(self.fittedParts))
  end

  function c:buyParts()
    if not self.profile or self.error then
      self.partsFeedback = 'Buying parts is unavailable right now. Check the status above.'
      return false
    end
    if self:towDebtProblem() then
      self.partsFeedback = self:towDebtProblem()
      return false
    end
    local pending = currentBill(self)
    if not pending then return false end
    if not self:loadFits(self.fittedParts) then
      self.partsFeedback = 'Your job would not fit with these parts. Deliver it first, or undo the changes.'
      return false
    end
    if not self:spend(pending.cost, 'parts') then
      self.partsFeedback = 'Not enough money. You need ' .. dollars(pending.cost - self.profile.progression.balance) .. ' more.'
      return false
    end
    -- Money spent on the bill plays the cha-ching; a change that costs nothing stays quiet.
    if pending.cost > 0 then self:cashSound() end
    self:adoptParts(self.fittedParts)
    -- The bill paid the repair owed when it opened; a reset since then is still owed.
    self.owedDamage = math.max(0, self.owedDamage - (pending.owedBefore or self.owedDamage))
    self.partsFeedback = 'Bought for ' .. dollars(pending.cost) .. '.'
    self:autoSaveSoon('buying parts')
    self:photoSoon()
    return true
  end

  -- Respawns the vehicle with the paid parts. Nothing is charged: the change already mended the
  -- damage, so, as with a reverted car, the car looks new but its repair is still owed.
  function c:revertParts(droveOff)
    local pending = self.pendingParts
    if not pending or not self.ownedParts then
      self.partsFeedback = 'No part changes to revert.'
      return false
    end
    self:beforeRespawn()
    local ok, why, detail = self.garage:repair(self.ownedParts.config)
    if not ok then
      self:respawnFailed()
      self.partsFeedback = 'Could not put the paid parts back. Try again in a moment.'
      self.diag:event('parts_revert_failed', tostring(why) .. (detail and (': ' .. detail) or ''), 'E')
      return false
    end
    -- The bill's damage already includes what was owed before the change.
    self.pendingParts = nil
    self.owedDamage = (pending.damage or 0) + math.max(0, self.owedDamage - (pending.owedBefore or self.owedDamage))
    self.partsFeedback = (droveOff and 'You drove off without paying, so the paid parts were put back.'
      or 'Changes undone: your paid parts are back.') .. (pending.repair > 0 and ' Its repair is still owed.' or '')
    return true
  end

  -- Once per load, when the player reaches the resume point, their vehicle is swapped, where it
  -- stands, for the car of the last save, or the starter car on a fresh start. Like money, part
  -- changes since the last Save are undone by a reload. A save without a car config leaves the vehicle alone.
  function c:provideVehicle()
    if self.vehicleProvided or not self.garage or self.state ~= 'READY' or not self.arrived then return end
    self:noteStartCamera()
    self.vehicleProvided = true
    local model, config, label, configFile
    local saved = self.profile and self.profile.vehicle
    if self.mode == 'start' or not (saved and saved.config) then
      if self.mode ~= 'start' then return end
      model, config, label, configFile = M.STARTER_MODEL, M.STARTER_CONFIG, 'starter_car', M.STARTER_CONFIG
    else
      config = saved.config
      model, label, configFile = config.model, 'saved_car', config.partConfigFilename
      -- The saved car comes back with the fuel it was saved with.
      if saved.fuelLitres then self.fuel = { litres = saved.fuelLitres, restore = true } end
      -- A second-hand car comes back at what was paid for it, looking as worn as it was.
      -- A Car yard car comes back at its yard price too: only a second-hand car has kilometres.
      if saved.value then self.arrivingUsed = { value = saved.value, km = saved.km, used = saved.km ~= nil } end
    end
    self:startingVehicle(model)
    self.arrivingModel = model
    -- A car respawned from a saved config may not know its .pc file, so its price and name are looked up here.
    local value, name
    if self.garage.carValue then value, name = self.garage:carValue(model, configFile) end
    self.arrivingValue, self.arrivingConfigFile = value, configFile
    self.arrivingName = self.mode ~= 'start' and saved and saved.name or name
    self.ourRespawn = true
    -- Online, the car put down for a player who joined with none was already the saved one (core.lua's spawnFirstCar):
    -- it is kept, not spawned again, and taken in as if it had just spawned. Not inside a depot, which needs its respawn.
    local first, here = self.firstCarSaved, self.lastSample and self.lastSample.vehicle
    self.firstCarSaved = nil
    local ok, why, detail
    if first and self.mode ~= 'start' and first == model and here and here.model == model
      and not self.insideDepotRigHold and not self.depotResume then
      ok = true
      self.partsCheckDue, self.respawned, self.wearDue = true, true, true
    else
      ok, why, detail = self.garage:spawnConfig(model, config)
    end
    if not ok then
      self.startModel, self.startCamera = nil, nil
      self.arrivingModel, self.arrivingUsed, self.ourRespawn = nil, nil, nil
      self.arrivingName, self.arrivingConfigFile = nil, nil
      -- The stand-in can be the same model. It must never satisfy the depot save guard.
      if self.insideDepotRigHold then self.insideDepotRigHold.spawnFailed = true end
      self.diag:event(label .. '_failed', tostring(why) .. (detail and (': ' .. detail) or ''), 'E')
      return
    end
    -- The car given is all that is owed for: the starter is new, and the saved car owes what it was
    -- saved with. Nothing the car it replaced needed carries over.
    self.owedDamage = self.mode == 'start' and 0 or (saved and saved.damage or 0)
    self.lastDamage, self.rawDamage, self.quote = nil, nil, nil
    self.diag:event(label, 'spawned')
  end

  -- The car Save keeps: the paid-for parts, with the paint and tuning fitted now. Only the fields
  -- a respawn needs are kept; nil when the game's config cannot be stored as plain data.
  function c:savedVehicleConfig()
    local owned = self.ownedParts
    if not owned or type(owned.config) ~= 'table' then return nil end
    local source, look = owned.config, owned.config
    local fitted = self.fittedParts
    if fitted and fitted.id == owned.id and type(fitted.config) == 'table' then look = fitted.config end
    local config = persistence.plainConfig({ model = source.model or owned.model, parts = source.parts,
      partsTree = source.partsTree, partConfigFilename = owned.configFile or source.partConfigFilename, vars = look.vars, paints = look.paints, licenseName = look.licenseName })
    if not config then self.diag:event('vehicle_config_unsaved', tostring(owned.model), 'W') end
    return config
  end

  -- The name Save keeps with the car, so the start page and the car after a reload say it again.
  function c:savedVehicleName()
    local owned = self.ownedParts
    local name = owned and owned.name
    if type(name) ~= 'string' or name == '' or #name > 512 or name:find('%c') then return nil end
    return name
  end

  -- The damage Save keeps with the car: what it has now plus what is still owed, or, with a parts
  -- bill open, what it had before the change mended it. A restored car owes its repair.
  function c:savedVehicleDamage()
    if self.policyActive and self:policyActive() then
      local a=self:policyState().damage[require('earthFreight/rigSurvey').key(self)]
      if a then return a.raw end
      if self.survey.committing then return nil end
    end
    local damage = self.owedDamage
    if self.pendingCar then damage = self.pendingCar.oldDamage
    elseif self.pendingParts then damage = self.pendingParts.damage
    elseif self.garage and self.ownedParts then
      local inspected = self:inspectDamage()
      -- A crash's insured damage is not owed (crashCover.lua).
      if inspected and inspected.id == self.ownedParts.id then damage = self:uninsuredDamage(inspected.damage, inspected.id) end
    end
    return damage > 0 and math.min(9007199254740991, damage) or nil
  end
end

return M
