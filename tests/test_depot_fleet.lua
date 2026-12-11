local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
local fleet = require('earthFreight/depotFleet')
local layout = require('earthFreight/depotLayout')
local persistence = require('earthFreight/persistence')
local design = layout.design('classic')
local bays = layout.parking(20, design)
local centre = { latitude = -19.24, longitude = 146.77, depot = { layout = 'classic', bays = 20, heading = 0 } }
local frame = layout.frame(0, 0, 20, 0)
for _, b in ipairs(bays) do
  local chosen = fleet.findBay(bays, b.x, b.y, 1.5, 12, b.heading, {})
  T.eq(chosen and chosen.id, b.id, b.id .. ' accepts a correctly aligned semitrailer')
  T.eq(fleet.findBay(bays, b.x, b.y, 1.5, 12, b.heading + 90, {}), nil, b.id .. ' rejects a transverse rig')
  T.eq(fleet.findBay(bays, b.x, b.y, 1.5, 12, b.heading, { [b.id] = true }), nil, b.id .. ' rejects a second asset')
end
T.eq(fleet.findBay(bays, bays[1].x, bays[1].y, 1.5, 15, bays[1].heading, {}), nil, 'reject oversized combination')
local known, loaded, removed, gate = {}, 0, 0, false
local c = { property = centre, depot = { frame = frame, verified = true, distance = 200 },
  arrived = true, profile = { generation = 4 }, lastSample = centre, storedCars = {},
  adapter = { depotVehicles = function() return gate and { { x = bays[1].x, y = bays[1].y } } or {} end },
  garage = {
    spawnDepotAsset = function() loaded = loaded + 1; known[loaded] = true; return loaded end,
    removeVehicle = function(_, id) known[id] = nil; removed = removed + 1; return true end,
    exists = function(_, id) return known[id] end,
    enableDepotAsset = function() return true end,
  } }
fleet.attach(c)
for i, b in ipairs(bays) do
  local car = { config = { model = 'semi' }, assetId = 'owned-' .. i,
    parking = { id = 'owned-' .. i, bay = b.id, x = b.x, y = b.y, heading = b.heading }, fuelLitres = 125, damage = 385 }
  c.storedCars[i] = car
end
local copy = persistence.storedCar(c.storedCars[1])
T.eq(copy.assetId, 'owned-1', 'save keeps the original identity')
T.eq(copy.parking.bay, bays[1].id, 'save round trips the assignment')
T.eq(copy.damage, 385, 'save keeps damage liability')
T.eq(copy.fuelLitres, 125, 'save keeps actual fuel')
c.depot.verified = false
c:watchDepotFleet(1)
T.eq(loaded, 0, 'nothing streams until the slab is verified')
c.depot.verified, gate = true, true
c:watchDepotFleet(2)
T.eq(c.depotFleetObjects['owned-1'], nil, 'a vehicle near a bay prevents materialisation')
gate = false
for n = 3, 22 do c:watchDepotFleet(n) end
T.eq(loaded, 8, 'full occupancy does not simulate all twenty vehicles')
T.eq(c:depotFleetStatus().occupied, 20, 'virtual assignments survive the streaming budget')
T.eq(c:depotFleetStatus().duplicates, 0, 'no duplicate assets or occupied bays')
local first = c.depotFleetObjects['owned-1'].id
c:depotFleetCoupled(first, 44, true)
c.depot.distance = 500
c:watchDepotFleet(23)
T.eq(removed, 7, 'stream-out removes inactive representations only')
T.check(c.depotFleetObjects['owned-1'] ~= nil, 'coupled vehicle remains')
c:depotFleetCoupled(first, 44, false)
c:watchDepotFleet(24)
T.eq(removed, 8, 'detached representation can now unload')
T.eq(c:depotFleetStatus().occupied, 20, 'leaving does not change ownership')
local F = require('fixtures')
local a = F.adapter()
local controller, io, _, garage = F.controller({ adapter = a })
F.advance(controller, 3)
local home = F.copy(F.PENRITH)
home.paid, home.peak, home.depot = 200000, 0, { version = 2, heading = 0, height = 20, layout = 'classic', bays = 20 }
local _, toes = layout.grade(20, function() return 20, 20 end, design)
home.depot.toes = toes
controller.property = home
controller.depot = { frame = frame, verified = true }
function a:depotVehicles() return {} end
function garage:enableDepotAsset(id, enabled) return self:exists(id) end
function garage:depotVehicleGeometry()
  local b = bays[1]
  return { x = b.x, y = b.y, cx = b.x, cy = b.y, speed = 0, heading = b.heading, halfWidth = 1.4, halfLength = 8 }
end
local record = { model = 'boxutility', config = '/vehicles/boxutility/base.pc', name = 'Utility', paid = 8000, stored = true, at = 'base' }
controller.trailer = record
T.check(controller:spawnTrailer(), 'existing trailer path starts with an owned trailer')
local id = controller.trailerOut.id
controller:couplerChanged(1, id, true)
T.check(not controller:storeTrailer('physical'), 'attached trailer cannot be stored')
controller:couplerChanged(1, id, false)
T.check(controller:storeTrailer('physical'), 'empty disconnected trailer is assigned intentionally')
T.check(garage:exists(id), 'the already present trailer stays in the bay')
controller.partsCheckDue, controller.respawned = false, false
controller:vehicleSpawned(id)
T.check(not controller.partsCheckDue and not controller.respawned, 'parking stream events do not reset the active truck')
T.check(controller:manualSave(), 'manual save works while the trailer is physically stored')
T.eq(controller.profile.trailer.parking.bay, bays[1].id, 'trailer bay survived the verified write')
local cash = controller.profile.progression.balance
T.check(controller:bringOutTrailer(), 'Garage retrieves it from the bay')
T.eq(controller.trailerOut.id, id, 'retrieval uses the same physical instance')
T.eq(controller.profile.progression.balance, cash, 'retrieval inside the depot is free')
T.check(controller:storeTrailer('physical'), 'return detached trailer again')
a.pose = { latitude = home.latitude - 0.015, longitude = home.longitude }
controller.lastSample = a:sample()
controller.profile.progression.balance = 60000
local expectedFee = controller:trailerMoveFee('base')
T.check(expectedFee > 0 and controller:bringOutTrailer(), 'the outside delivery still works')
T.eq(controller.profile.progression.balance, 60000 - expectedFee, 'outside delivery retains the usual fee')
T.check(controller.trailerOut.id ~= id and not garage:exists(id), 'the outside delivery removes the prior parked instance')
a.pose = home
controller.lastSample = a:sample()
local physical = controller.trailerOut.id
T.check(controller:storeTrailer('physical'), 'detached trailer returns to a reserved bay')
local slot = controller.trailer.parking.bay
controller:couplerChanged(controller.ownedParts.id, physical, true)
T.check(controller:reconcileDepotCoupling(), 'physical hitch registers the already coupled trailer')
T.eq(controller.trailerOut.id, physical, 'native coupling does not spawn or move the trailer')
T.eq(controller.trailer.parking.bay, slot, 'deployed trailer keeps its home reservation')
T.check(controller.trailerOut.hitched, 'registered equipment is commercially hitched')
controller:couplerChanged(physical, 17000, true)
T.eq(#controller:connectedDepotRig().extra, 1, 'additional physical equipment stays outside commercial assignments')
T.check(controller:recoverProblem():find('non-commercial', 1, true), 'Recover Rig refuses unsafe additional equipment')
T.check(controller:trailerSaveProblem():find('non-commercial', 1, true), 'Save does not silently discard extra connected equipment')
controller:couplerChanged(physical, 17000, false)
T.check(not controller:trailerSaveProblem(), 'commercially configured physical rig may save')

local driver, _, _, cars = F.controller()
F.advance(driver, 3)
driver.property = home
driver.depot = { frame = frame, verified = true }
cars.depotVehicleGeometry = garage.depotVehicleGeometry
driver.storedCars = { { config = { model = 'pickup', parts = { engine = 'pickup_engine_v8' } },
  name = 'Reserve truck', fuelLitres = 28, damage = 325, assetId = 'reserve-asset' } }
local former = driver.profile.progression.balance
T.check(driver:swapCars(1, true), 'Garage intentionally parks the outgoing truck when switching')
local parked = driver.storedCars[1]
T.eq(parked.parking.bay, bays[1].id, 'the former truck retains its actual bay')
T.eq(driver.depotActiveCarId, 'reserve-asset', 'the selected owned identity is active')
T.eq(driver.profile.progression.balance, former, 'the depot switch is free')
T.eq(driver.fuel.litres, 28, 'the incoming truck retains its fuel')
T.eq(driver.owedDamage, 325, 'the incoming truck retains damage liability')
local walkingTruck, person, footAdapter, footGarage = F.controller()
F.advance(walkingTruck, 3)
walkingTruck.property = home
walkingTruck.depot = { frame = frame, verified = true }
local oldId, targetId = walkingTruck.ownedParts.id, 955
local seated = { config = { model = 'pickup', parts = { engine = 'pickup_engine_v8' } }, name = 'Bay truck',
  fuelLitres = 33, damage = 210, assetId = 'seated-truck',
  parking = { id = 'seated-truck', bay = bays[2].id, x = bays[2].x, y = bays[2].y, heading = bays[2].heading } }
walkingTruck.storedCars = { seated }
walkingTruck.depotFleetObjects = { ['seated-truck'] = { id = targetId, record = seated, coupled = {}, verified = true, frame = frame } }
function footGarage:enableDepotAsset() return true end
footGarage.depotVehicleGeometry = garage.depotVehicleGeometry
footAdapter.vehicle.id = targetId
walkingTruck:vehicleSwitched(oldId, targetId, 0)
T.check(walkingTruck.depotLastSwitch.reason:find('on foot'), 'vehicle cycling cannot switch the career vehicle')
footGarage.walkerId = 1000
walkingTruck:vehicleSwitched(1000, targetId, 0)
T.eq(walkingTruck.depotLastSwitch and walkingTruck.depotLastSwitch.result, 'activated', 'walking entry adopts a parked truck')
T.eq(walkingTruck.storedCars[1].parking.bay, bays[1].id, 'the outgoing truck stays in its physically parked bay')
T.eq(walkingTruck.depotActiveCarId, 'seated-truck', 'new active identity comes from ownership')
T.eq(walkingTruck.fuel.litres, 33, 'walking entry preserves fuel')
T.eq(walkingTruck.owedDamage, 210, 'walking entry keeps the incoming damage liability')
T.eq(walkingTruck.pendingCar, nil, 'walking entry does not become a purchase')
T.check(walkingTruck:depotAssetByObject(oldId) ~= nil, 'walking entry reuses the parked outgoing engine object')
local previousParked = c.storedCars
c.storedCars = { previousParked[1], previousParked[2] }
c.depot.distance = 100
c:watchDepotFleet(25)
local neighbour = assert(c.depotFleetObjects['owned-1']).id
function c.garage:depotVehicleGeometry(id)
  local b = id == neighbour and bays[1] or bays[2]
  return { cx = b.x, cy = b.y, heading = b.heading, halfWidth = 1.3, halfLength = 8 }
end
function c.adapter:depotVehicles() return { { id = neighbour, x = bays[1].x, y = bays[1].y } } end
c:watchDepotFleet(26)
T.check(c.depotFleetObjects['owned-2'] ~= nil, 'a vehicle inside the adjacent bay does not suppress the next parked asset')
c.garage:removeVehicle(c.depotFleetObjects['owned-2'].id)
local recovered = c:depotRepresentation(c.storedCars[2], true)
T.check(recovered and garage:exists(id) == false, 'explicit retrieval re-spawns a missing representation without modifying other owners')
local virtual = { config = { model = 'pickup' }, parkingSize = { halfWidth = 1.2, halfLength = 3, offsetX = 0, offsetY = 0, height = 0.4 } }
function c:autoSaveSoon() self.assignmentSave = true end
c.storedCars[3] = virtual
T.eq(c:depotAssetIssue(virtual), 'Virtual storage', 'Garage can explain an owned record without a physical bay')
c:allocateDepotBays()
T.eq(virtual.parking.bay, bays[3].id, 'virtual vehicle of measured size is assigned the next deterministic bay')
T.check(c.assignmentSave, 'automatic allocation queues persistence')
local originalId = c.depotFleetObjects['owned-2'].id
c.garage:removeVehicle(originalId)
local physicalPose = {}
function c.garage:spawnDepotAsset(model, config, x, y, z, heading)
  loaded = loaded + 1
  known[loaded] = true
  physicalPose[loaded] = { x = x + 4, y = y + 6, z = z, cx = x + 0.55, cy = y, cz = z + 1,
    speed = 2, heading = heading, halfWidth = 1, halfLength = 2, halfHeight = 1 }
  return loaded
end
local previousGeometry = c.garage.depotVehicleGeometry
function c.garage:depotVehicleGeometry(id) return physicalPose[id] or previousGeometry(self, id) end
for i, model in ipairs({ 'dryvan', 'dolly' }) do
  local record = c.storedCars[i + 1]
  record.model = model
  local _, message = c:depotRepresentation(record, true)
  T.check(message and message:find('Checking'), model .. ' waits for the spawn to settle')
  local object = assert(c.depotFleetObjects[record.parking.id]).id
  local stats = c:depotFleetStatus(true)
  T.check(stats.assets[i + 1].expected and stats.assets[i + 1].measured, 'diagnostics preserve expected and measured transforms')
  physicalPose[object].speed = 0
  T.eq(c:depotRepresentation(record, true), object, model .. ' accepts safe body bounds despite reference-node and cosmetic offsets')
end

controller:couplerChanged(controller.ownedParts.id, physical, false)
T.check(controller:storeTrailer('physical'), 'prepare the stored trailer for a missing-object fallback')
garage:removeVehicle(physical)
local balance = controller.profile.progression.balance
T.check(not controller:bringOutTrailer(), 'failed bay retrieval reports its error')
T.eq(controller.depotBayGuide, nil, 'failed bay retrieval never marks an empty bay')
local fallbackFee = controller:trailerMoveFee('base')
T.check(controller:bringOutTrailer(true), 'native delivery can reconstruct a missing bay asset')
T.eq(controller.profile.progression.balance, balance - fallbackFee, 'fallback charges only the original delivery fee')
T.check(controller.trailerOut.id ~= physical and not garage:exists(physical), 'fallback creates exactly one usable trailer')

local currentTrailer = controller.trailerOut.id
local truck = controller.ownedParts.id
local geo = garage:depotVehicleGeometry(currentTrailer)
local driverAway = false
local trailerGeometry = garage.depotVehicleGeometry
function garage:depotVehicleGeometry(id)
  if id == truck then return { cx = geo.cx + (driverAway and 26 or 1), cy = geo.cy, halfLength = 4 } end
  return trailerGeometry(self, id)
end
controller:couplerChanged(truck, currentTrailer, true)
controller:couplerChanged(truck, currentTrailer, false)
controller.clock = controller.clock + 3
controller:watchDepotTrailerParking()
controller.clock = controller.clock + 6
controller:watchDepotTrailerParking()
T.eq(controller.trailerOut.id, currentTrailer, 'lingering next to a detached trailer keeps it active for assembly')
controller:couplerChanged(truck, currentTrailer, true)
controller:watchDepotTrailerParking()
T.eq(controller.depotParkingCandidate, nil, 'recoupling clears the automatic storage candidate')
controller:couplerChanged(truck, currentTrailer, false)
driverAway = true
a.pose = { latitude = home.latitude - 0.0025, longitude = home.longitude }
controller.lastSample = a:sample()
T.check(not controller:insideFleetDepot(), 'the truck crosses the depot boundary before the dwell completes')
T.check(controller:trailerSaveProblem():find('Hitch your trailer'), 'save still blocks the unresolved trailer')
controller.clock = controller.clock + 3
controller:watchDepotTrailerParking()
controller.clock = controller.clock + 5
controller.load = { id = 'active', trailerUnits = 3 }
controller:watchDepotTrailerParking()
T.eq(controller.trailerOut.id, currentTrailer, 'automatic storage cannot remove assigned cargo')
T.check(controller.depotParkingRestriction:find('active delivery'), 'protected storage explains the active delivery')
controller.load = nil
controller:watchDepotTrailerParking()
T.eq(controller.trailerOut, nil, 'leaving a settled, detached trailer in a bay stores it automatically')
T.check(garage:exists(currentTrailer), 'automatic storage keeps the same physical object parked')
T.eq(controller.flash.title, 'Trailer stored', 'one centre-screen status confirms completed storage')
T.eq(controller.flash.text, controller.trailer.name .. '\nParking bay ' .. slot, 'the confirmation names the trailer and bay')
T.eq(controller:trailerSaveProblem(), nil, 'commercial storage clears the detached trailer save restriction')
T.eq(controller:trailerSpace(), nil, 'the stored trailer contributes no commercial capacity')
local flash = controller.flash
controller:watchDepotTrailerParking()
T.eq(controller.flash, flash, 'the next tick does not repeat the notification')

local limited = { property = centre, depot = { frame = frame, verified = true, distance = 100 },
  arrived = true, profile = { generation = 4 }, lastSample = centre, storedCars = previousParked,
  adapter = { depotVehicles = function() return {} end } }
local scene, serial = {}, 0
limited.garage = {
  spawnDepotAsset = function() serial = serial + 1; scene[serial] = true; return serial end,
  removeVehicle = function(_, object) scene[object] = nil; return true end,
  exists = function(_, object) return scene[object] end
}
fleet.attach(limited)
for n = 1, 8 do limited:watchDepotFleet(n) end
T.eq(limited:depotFleetStatus().streamed, 8, 'the parked fleet uses the entire streaming budget')
local protected = assert(limited.depotFleetObjects['owned-1']).id
limited:depotFleetCoupled(protected, 500, true)
local target = limited.storedCars[20]
T.eq(limited.depotFleetObjects[target.parking.id], nil, 'the requested asset starts outside the physical allocation')
local recalled = limited:depotRepresentation(target, true)
T.check(recalled and scene[recalled], 'explicit retrieval streams the requested asset at the cap')
T.check(scene[protected], 'explicit retrieval keeps connected equipment in the world')
T.eq(limited:depotFleetStatus().streamed, 8, 'retrieval replaces one inactive representation within the cap')

T.done('Physical fleet bay fit, persistence and streaming')
