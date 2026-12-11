local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
local F = require('fixtures')
local c, _, a, g = F.controller()
F.advance(c, 3)
local original = c.ownedParts.id
c:selectorVehicleAction('replace', g.model)
g:fit('intake', 'pickup_intake_race')
c:vehicleSpawned(original)
c:checkParts()
T.check(c.pendingParts and not c.pendingCar, 'same-ID configuration replacement remains a parts bill')
c.pendingParts = nil
c:selectorVehicleAction('spawn_new', g.model)
c:vehicleSpawned(original)
T.check(not c:checkParts(), 'same-ID Spawn New waits for the selector to complete')
c:selectorSpawnCompleted(g.model, 'test.pc')
T.check(c:checkParts() and c.pendingCar.selectorSameId, 'confirmed Spawn New with a reused ID opens the purchase bill')
T.check(c:checkParts() and c.pendingCar.selectorSameId, 'revalidating the bill cannot reclassify a confirmed purchase as parts')
c.profile.progression.balance = 2000000
T.check(c:buyCar(true), 'the existing Keep old purchase commits a reused-ID selection')
T.eq(#c.storedCars, 1, 'the previous owned vehicle becomes a separate Garage record')
c:selectorVehicleAction('spawn_new', g.model)
c:selectorSpawnCompleted(g.model, 'missing.pc')
c:checkParts()
T.check(not c.pendingCar, 'a selector callback without a vehicle spawn cannot create a purchase')
c.pendingParts = nil
c:selectorVehicleAction('spawn_new', g.model)
g.vehicleId = original + 15
a.vehicle.id = g.vehicleId
c:vehicleSwitched(original, g.vehicleId, 0)
c:checkParts()
T.check(c.pendingCar and not c.pendingParts, 'same-model selection with a new ID is a purchase')
T.eq(c.vehicleEvent.classification, 'purchase', 'purchase classification is observable')
T.check(not c:manualSave(), 'manual save cannot combine a new unpaid vehicle identity with owned parts')
T.eq(c.manualSaveStatus.detail, 'vehicle_purchase', 'HUD gets the specific save restriction')
c.depotSpawningAsset = true
c.partsCheckDue = false
c:vehicleSpawned(900)
T.eq(c.partsCheckDue, false, 'parked fleet spawn is outside the billing path')
T.done('Vehicle selector purchase identity and save guard')
