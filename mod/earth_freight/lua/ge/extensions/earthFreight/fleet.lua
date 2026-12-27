-- Your cars: the car being driven takes slot 1 and the rest are parked. A career starts with START_SLOTS
-- slots; a base, or being in a corp, gives BASE_SLOTS; and with a base or corp one more slot can be bought
-- for SLOT_PRICE (kept in the save as extraCarSlot, and counted only while there is a base or corp). Cars
-- over the limit (an older save, or after leaving a corp) are kept: they can be driven and sold, but no
-- car can be kept until there is room again. A car bill can keep the old car in a free slot instead of trading it in. Drive
-- puts a parked car out in place of the one being driven, anywhere, for SWAP_FEE (a driver brings it to
-- you), and parks the one being driven in its slot. Sell gets the trade-in price for a parked car:
-- CAR_TRADE_IN_SHARE of its worth, less the repair it needs. Each car keeps its own parts, fuel, wear
-- and the repair it owes. The saved list is self.storedCars, cleaned by persistence.lua.
local pricing = require('earthFreight/pricing')
local persistence = require('earthFreight/persistence')
local M = {}

-- The most cars a save keeps parked besides the one being driven.
M.SLOTS = persistence.PARKED_SLOTS
-- Slots, counting the one being driven: at the start, with a base or corp, and with the bought slot too.
M.START_SLOTS, M.BASE_SLOTS, M.BOUGHT_SLOTS = 2, 3, 4
-- What the extra slot costs, with a base or corp.
M.SLOT_PRICE = 200000
-- What Drive costs: a driver brings the parked car to wherever the player is.
M.SWAP_FEE = 250

local dollars = pricing.dollars

-- What a parked car sells for: its trade-in price.
function M.sale(value, repair)
  return math.max(0, math.floor((value or 0) * pricing.CAR_TRADE_IN_SHARE - (repair or 0) + 0.5))
end

function M.attach(c)
  -- The controller keeps:
  --   self.storedCars: the parked cars, a list of at most SLOTS
  --   self.carCards: each parked car's card, worked out once per car
  --   self.fleetFeedback: the last line Drive or Sell left for Your cars

  function c:parkedCars() return self.storedCars or {} end

  -- How many slots the player has, counting the car being driven.
  function c:carSlots()
    if not self:homeSpot() then return M.START_SLOTS end
    return self.extraCarSlot and M.BOUGHT_SLOTS or M.BASE_SLOTS
  end

  -- Whether a car bill can keep the old car: a slot is free.
  function c:carSlotFree()
    return 1 + #self:parkedCars() < self:carSlots()
  end

  -- How to get another slot, when every slot is taken; nil when there is no other way.
  function c:slotHint()
    if not self:homeSpot() then return 'Buy or join a base to get a 3rd slot.' end
    if not self.extraCarSlot then return 'Buy a 4th slot on Your cars for ' .. dollars(M.SLOT_PRICE) .. '.' end
    return nil
  end

  -- Why Buy a 4th slot cannot be pressed now, or nil.
  function c:buySlotProblem()
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived then return 'Your cars are unavailable right now.' end
    if self.extraCarSlot then return 'You already bought it.' end
    if not self:homeSpot() then return 'Buy or join a base first.' end
    if not self:canAfford(M.SLOT_PRICE) then
      return 'Not enough money. You need ' .. dollars(M.SLOT_PRICE - self.profile.progression.balance) .. ' more.'
    end
    return nil
  end

  -- Buys the extra slot for SLOT_PRICE.
  function c:buyCarSlot()
    local problem = self:buySlotProblem()
    if problem then
      self.fleetFeedback = problem
      return false
    end
    if not self:spend(M.SLOT_PRICE, 'car_slot') then return false end
    self.extraCarSlot = true
    self.fleetFeedback = 'Bought a 4th car slot for ' .. dollars(M.SLOT_PRICE) .. '.'
    self.diag:event('car_slot_bought', tostring(M.SLOT_PRICE))
    self:autoSaveSoon('buying a car slot')
    return true
  end

  -- The car being driven as a parked car keeps it: what Save would keep of it.
  function c:activeCarRecord()
    local owned = self.ownedParts
    if not owned then return nil end
    local fuelLitres = self.fuel and self.fuel.vehicleId == owned.id and self.fuel.litres or nil
    local used = self:savedVehicleUsed()
    return persistence.storedCar({ config = self:savedVehicleConfig(), name = self:savedVehicleName(), damage = self:savedVehicleDamage(),
      assetId = self.depotActiveCarId, parking = self.depotActiveCarBay, parkingSize = self:parkingSize(owned.id), fuelLitres = fuelLitres, value = (used or owned.paid) and owned.value or nil, km = used and owned.km or nil, worth = self:carWorth() })
  end

  -- A parked car's card: its name, worth, picture and the repair it owes.
  function c:parkedCard(index)
    local car = self:parkedCars()[index]
    if not car then return nil end
    self.carCards = self.carCards or setmetatable({}, { __mode = 'k' })
    local known = self.carCards[car]
    if not known then
      local model, configFile = car.config.model, car.config.partConfigFilename
      local value, name, preview
      if self.garage and self.garage.carValue then
        local ok, v, n = pcall(self.garage.carValue, self.garage, model, configFile)
        if ok then value, name = v, n end
      end
      -- The game's own picture: our photo of a model is of the car being driven.
      if self.garage and self.garage.preview then
        local ok, found = pcall(self.garage.preview, self.garage, model, configFile)
        if ok and type(found) == 'string' then preview = found end
      end
      -- What it was worth with its parts when it was parked, else its price.
      value = car.worth or car.value or value
      known = { name = car.name or name or model, value = value, preview = preview, km = car.km, fuelLitres = car.fuelLitres,
        repair = self.policyActive and self:policyActive() and self:policyCost("truck:"..tostring(car.assetId),car.damage,value) or car.damage and value and pricing.repairCost(car.damage, value) or 0 }
      self.carCards[car] = known
    end
    return known
  end

  -- What the parked cars are worth together, for wealth.
  function c:parkedWorth()
    local sum = 0
    for i = 1, #self:parkedCars() do
      local card = self:parkedCard(i)
      sum = sum + math.max(0, card and card.value or 0)
    end
    return sum
  end

  -- Why no car can be changed now, or nil.
  local function busy(self)
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived or not self.garage then
      return 'Your cars are unavailable right now.'
    end
    if self.hire then return self:awayText() end
    if self.onFoot then return 'Get back in your car first.' end
    if self.stranded then return 'You teleported without paying for a relocation. Pay in the pop-up, or go back first.' end
    if self.booking then return 'Teleport to your relocation booking, or cancel it, first.' end
    if self.pendingCar or self.pendingParts or self.pendingTrailerParts or self.pendingTrailer then return 'Pay for or undo the bill above first.' end
    if self.depotVehicleSwitch and not self:carArrived() then return 'Wait for your selected vehicle to finish loading.' end
    if self.secondHand then return 'Bringing the car out...' end
    local vehicle = self.lastSample and self.lastSample.valid and self.lastSample.vehicle
    if not self.ownedParts or not vehicle or vehicle.id ~= self.ownedParts.id then return 'Get in your own car first.' end
    if not self.odometer:stopped() then return 'Stop the car first.' end
    return nil
  end

  -- Why Drive cannot be pressed now (for any parked car), or nil.
  function c:swapProblem()
    local problem = busy(self)
    if problem then return problem end
    if self.load or self.bulkLoad then return 'Deliver or abandon your job before changing cars.' end
    if self.pendingFreightTake then return 'Wait for freight acceptance to finish before changing cars.' end
    if self.insideDepotRigHold then return 'Finish restoring or store the unloaded rig before changing cars.' end
    if self:towDebtProblem() then return self:towDebtProblem() end
    if not self:insideFleetDepot() and not self:canAfford(M.SWAP_FEE) then
      return 'Not enough money. Bringing a car to you costs ' .. dollars(M.SWAP_FEE) .. '.'
    end
    return nil
  end

  -- Puts the parked car in this slot out where the one being driven stands, and parks the one being driven in its
  -- slot. The parked car comes back as a saved car does on loading: with its fuel, wear and the repair it owes.
  -- Returns the names of the car brought out and the one parked, or nil and the line to show. Charges nothing:
  -- Drive charges SWAP_FEE, and a robber chase (thief.lua) is free.
  function c:bringParkedCar(index, parking, atDepot, alreadyEntered)
    local stored = type(index) == 'number' and self:parkedCars()[index] or nil
    if not stored then return nil, 'That slot is empty.' end
    local outgoing = self:activeCarRecord()
    if not outgoing then
      self.diag:event('swap_failed', 'unsaved_config', 'W')
      return nil, 'Your car could not be parked. Try again in a moment.'
    end
    local config = stored.config
    local model, configFile = config.model, config.partConfigFilename
    local value, name
    if self.garage.carValue then
      local ok, v, n = pcall(self.garage.carValue, self.garage, model, configFile)
      if ok then value, name = v, n end
    end
    local oldFuel, oldModel = self.fuel, self.ownedParts.model
    self.arrivingModel, self.arrivingValue, self.arrivingConfigFile = model, value, configFile
    self.arrivingName = stored.name or name
    self.arrivingParts = type(config) == 'table' and type(config.parts) == 'table' and config.parts or nil
    self.arrivingUsed = stored.value and { value = stored.value, km = stored.km, used = stored.km ~= nil } or nil
    self.appliedWeight, self.tankReading = nil, nil
    self.ourRespawn = true
    self.fuel = stored.fuelLitres and { litres = stored.fuelLitres, restore = true } or nil
    local oldId = self.ownedParts.id
    local id, parkingProblem = alreadyEntered
    if not id and atDepot and stored.parking then
      id, parkingProblem = self:depotRepresentation(stored, true)
    end
    local ok, why, detail
    if alreadyEntered then
      outgoing.parking = parking
      ok = self.garage:enableDepotAsset(id, true) and self:adoptDepotAsset(outgoing, oldId)
      if ok then ok = self:dropDepotAsset(stored, true) end
      if not ok then
        self.garage:enableDepotAsset(oldId, true)
        self.garage:enableDepotAsset(id, false, true)
        self.garage:enter(oldId)
      end
    elseif id then
      local released = self:dropDepotAsset(stored, true)
      if released then
        ok = self.garage:enableDepotAsset(id, true) and self.garage:enter(id)
        if ok and parking then
          outgoing.parking = parking
          ok = self:adoptDepotAsset(outgoing, oldId)
        elseif ok then
          ok = self.garage:removeVehicle(oldId)
        end
        if not ok then
          self.garage:enableDepotAsset(oldId, true)
          self.garage:enter(oldId)
          self:adoptDepotAsset(stored, id)
        end
      end
    elseif self:dropDepotAsset(stored) then
      ok, why, detail = self.garage:spawnConfig(model, config)
    end
    if not ok then
      self.ourRespawn, self.fuel = nil, oldFuel
      self.arrivingModel, self.arrivingValue, self.arrivingUsed, self.arrivingName, self.arrivingConfigFile = nil, nil, nil, nil, nil
      self.arrivingParts = nil
      self:applyWeight()
      self.diag:event('swap_failed', tostring(why) .. (detail and (': ' .. detail) or ''), 'E')
      return nil, parkingProblem or 'Could not bring your parked car out. Try again in a moment.'
    end
    -- A Mayday Rescue run is one car, even one of the same model.
    self:endMaydayRun('car')
    self.depotBayGuide = nil
    self.depotVehicleSwitch = (atDepot or parking) and true or nil
    outgoing.parking = parking or outgoing.parking
    outgoing.assetId = outgoing.parking and outgoing.parking.id or outgoing.assetId
    self.depotActiveCarId, self.depotActiveCarBay = stored.assetId or stored.parking and stored.parking.id, stored.parking
    self.storedCars[index] = outgoing
    if self.survey then self.survey.live=nil end
    -- The parked car owes the repair it was parked with; nothing the other car needed carries over.
    self.owedDamage = stored.damage or 0
    self.lastDamage, self.rawDamage, self.quote, self.repairFeedback = nil, nil, nil, nil
    -- Each photo is of one car: both are taken again as the car stands still.
    if self.garage.removePhoto then
      self.garage:removePhoto(oldModel)
      if model ~= oldModel then self.garage:removePhoto(model) end
    end
    self.photoModel, self.photoStamp = nil, nil
    self:photoSoon()
    self.diag:event('cars_swapped', tostring(oldModel) .. ' -> ' .. tostring(model))
    return tostring(stored.name or name or model), tostring(outgoing.name or oldModel)
  end

  function c:enteredDepotTruck(id, fromWalker)
    local row = self:depotAssetByObject(id)
    if not row then return false end
    if row.record.model then return true end
    local old = self.ownedParts and self.ownedParts.id
    local fresh = self.adapter:sample()
    if fresh and fresh.valid and fresh.vehicle and fresh.vehicle.id == id then self.lastSample = fresh end
    local function reject(reason)
      self.depotLastSwitch = { id = id, reason = reason }
      self.fleetFeedback = reason
      if old and self.garage.enter then self.garage:enter(old) end
      return true
    end
    if not fromWalker then return reject('Exit on foot to switch to a parked depot vehicle.') end
    if not (old and self.arrived and self:insideFleetDepot() and self.depot.verified) or self.load or self.bulkLoad or self.hire
        or self.pendingCar or self.pendingParts or self.pendingTrailerParts or self.pendingTrailer or self.insideDepotRigHold
        or self.pendingFreightTake or self.booking or self.stranded or self:towDebtProblem()
        or self.trailerOut or self.foreignTrailer or self:depotExtraRigProblem() then
      return reject('Park your truck and settle active freight or equipment before switching.')
    end
    local parking, problem = self:findDepotParking(old, 'vehicle', self.depotActiveCarId)
    if not parking then return reject(problem) end
    for i, t in ipairs(self:parkedCars()) do
      if t == row.record then
        local name, why = self:bringParkedCar(i, parking, true, id)
        if not name then return reject(why) end
        self.depotLastSwitch = { id = id, bay = parking.bay, result = 'activated' }
        self.fleetFeedback = 'Now driving ' .. name .. '. Your previous truck is in bay ' .. parking.bay .. '.'
        self:autoSaveSoon('switching trucks at the depot')
        return true
      end
    end
    return reject('The selected depot truck is no longer available.')
  end

  -- Whether the car brought out by bringParkedCar is in and ready: the game has spawned it and its parts are read
  -- (workshop.lua clears ourRespawn then).
  function c:carArrived()
    local ready = not self.ourRespawn and not self.partsCheckDue and self.ownedParts ~= nil
    if ready then self.depotVehicleSwitch = nil end
    return ready
  end

  function c:depotSwitchProblem()
    if self.trailerOut or self.foreignTrailer or self:depotExtraRigProblem() then
      return 'Disconnect and store equipment before parking.'
    end
    local bay, issue, nearest = self:depotParkingEligibility(self.ownedParts and self.ownedParts.id, self.depotActiveCarId)
    return issue, nearest, bay
  end

  function c:guideDepotSwitch()
    local _, nearest = self:depotSwitchProblem()
    if not nearest then return false end
    self:guideDepotBay(nearest.id)
    return true
  end

  -- Drive: puts the parked car in this slot out where the one being driven stands, for SWAP_FEE, and parks the
  -- one being driven in its slot.
  function c:swapCars(index, parkHere)
    local stored = type(index) == 'number' and self:parkedCars()[index] or nil
    local problem = not stored and 'That slot is empty.' or self:swapProblem()
    if problem then
      self.fleetFeedback = problem
      return false
    end
    local parking, issue
    local localFleet = self:insideFleetDepot()
    if parkHere then
      local blocked = self:depotSwitchProblem()
      if blocked then self.fleetFeedback = blocked; self.depotLastSwitch = { reason = blocked }; return false end
      parking, issue = self:findDepotParking(self.ownedParts.id, 'vehicle', self.depotActiveCarId)
      if not parking then self.fleetFeedback = issue; return false end
    end
    if localFleet and stored.parking and (self.trailerOut or self.foreignTrailer or self:depotExtraRigProblem()) then
      self.fleetFeedback = 'Disconnect and store your trailer before switching bays.'
      return false
    end
    local name, parked = self:bringParkedCar(index, parking, localFleet)
    if not name then
      self.fleetFeedback = parked
      return false
    end
    if not localFleet then self:spend(M.SWAP_FEE, 'car_swap') end
    self.fleetFeedback = 'Now driving ' .. name .. (localFleet and '.' or (' for ' .. dollars(M.SWAP_FEE) .. '.'))
      .. ' ' .. parked .. (parking and (' is in bay ' .. parking.bay .. '.') or ' is in virtual storage.')
    self:autoSaveSoon('changing cars')
    return true
  end

  -- Why Sell cannot be pressed now, or nil.
  function c:sellCarProblem()
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived then return 'Your cars are unavailable right now.' end
    if self.pendingCar then return 'Pay for or undo the car bill first.' end
    -- A truck parked for a robber chase holds the job (thief.lua), and its slot must stay where it is.
    if self:jobCarParked() then return 'Not while your truck is parked with your job in it. Go back to your job first.' end
    return nil
  end

  -- Sells the parked car in this slot for its trade-in price.
  function c:sellParkedCar(index)
    local cars = self:parkedCars()
    local card = type(index) == 'number' and cars[index] and self:parkedCard(index) or nil
    local problem = not card and 'That slot is empty.' or self:sellCarProblem()
    if problem then
      self.fleetFeedback = problem
      return false
    end
    local pay = M.sale(card.value, card.repair)
    if not self:dropDepotAsset(cars[index]) then return false end
    if self.retireBill then self:retireBill('truck:',cars[index].assetId) end
    table.remove(self.storedCars, index)
    if pay > 0 then self:addMoney(pay); self:cashSound() end
    self.fleetFeedback = 'Sold your ' .. tostring(card.name) .. ' for ' .. dollars(pay) .. '.'
    self.diag:event('parked_car_sold', tostring(card.name) .. ':' .. tostring(pay))
    self:autoSaveSoon('selling a car')
    return true
  end

  -- Your cars on the Garage tab.
  function c:fleetView()
    if self.state ~= 'READY' or not self.arrived or not self.profile or self.error then return nil end
    local owned = self.ownedParts
    local swap = self:swapProblem()
    local sellProblem = self:sellCarProblem()
    local parked, worth = {}, 0
    for i = 1, #self:parkedCars() do
      local card = self:parkedCard(i)
      worth = worth + math.max(0, card.value or 0)
      local parking = self:parkedCars()[i].parking
      parked[i] = { index = i, slot = i + 1, name = card.name, bay = parking and parking.bay, bayStatus = self:depotAssetIssue(self:parkedCars()[i]), value = card.value, preview = card.preview, km = card.km,
        fuelLitres = card.fuelLitres and math.floor(card.fuelLitres + 0.5) or nil, repair = card.repair > 0 and card.repair or nil,
        sale = M.sale(card.value, card.repair), driveAllowed = swap == nil, sellAllowed = sellProblem == nil }
    end
    local driving = owned and { name = owned.name or owned.model, value = self:carWorth() } or nil
    if driving and type(driving.value) == 'number' then worth = worth + driving.value end
    local slots, used = self:carSlots(), (driving and 1 or 0) + #parked
    local buy = nil
    if self:homeSpot() and not self.extraCarSlot then
      local problem = self:buySlotProblem()
      buy = { price = M.SLOT_PRICE, allowed = problem == nil or nil, problem = problem }
    end
    local depot = self:insideFleetDepot()
    local parkProblem, nearest, bay
    if depot then parkProblem, nearest, bay = self:depotSwitchProblem() end
    return { slots = slots, used = used, over = used > slots and used - slots or nil, fee = depot and 0 or M.SWAP_FEE,
      depotParking = depot and self:depotFleetStatus() or nil,
      parkReady = depot and parkProblem == nil and swap == nil or false,
      bayAdvice = depot and (parkProblem or swap or (bay and ('Vehicle ready to park and switch in ' .. bay.id .. '.'))) or nil,
      guideBay = nearest and nearest.id,
      buySlot = buy, hint = not self:homeSpot() and 'Buy or join a base to get a 3rd slot.' or nil,
      baseSlots = M.BASE_SLOTS, boughtSlots = M.BOUGHT_SLOTS, slotPrice = M.SLOT_PRICE,
      sharePercent = math.floor(pricing.CAR_TRADE_IN_SHARE * 100 + 0.5), driving = driving, parked = parked, worth = worth,
      swapProblem = #parked > 0 and swap or nil, feedback = self.fleetFeedback }
  end
end

return M
