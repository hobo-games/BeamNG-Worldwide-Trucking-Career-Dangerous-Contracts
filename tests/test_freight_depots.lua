local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
local F = require('fixtures')
local location = require('earthFreight/location')
local places = require('earthFreight/places')
local town = places.at(F.PENRITH)
local atDepot = location.destination(town, 90, 200)
local depot = { id = 'c1571340-7526-489b-8968-d1243c0af6b7', name = 'Test Freight',
  lat = atDepot.latitude, lon = atDepot.longitude, open = 'open' }
local a, pos = F.adapter(), { x = 35, y = 0, z = 0 }
local queried, footprints, reset
local placed, removed, detached, requests = 0, 0, 0, 0
local footprintStop
local scene = {}
local freightDestination = location.destination(atDepot, 0, 900)
local destinationId = string.rep("c", 32)

function a:findFreightDepots(point, done)
  queried = done
  return true
end
function a:freightFootprints(point, done)
  requests, footprintStop, footprints = requests + 1, point.id, done
  return true
end
function a:entranceFrame(point) return 0, 0, pos end
function a:entranceGeo(point)
  return point.x == 100 and location.destination(freightDestination, 0, 8) or location.destination(atDepot, 0, 12)
end
function a:watchEntranceFrame(callback)
  reset = callback
  return function() detached = detached + 1 end
end
function scene.resolve(adapter, point, rows)
  return rows[1] and { pos = { x = point.id == destinationId and 100 or 0, y = 0, z = 0 } } or nil
end
function scene.spawn()
  placed = placed + 1
  return { delete = function() removed = removed + 1 end }
end

local c, _, _, garage, cargo = F.controller({ adapter = a, freightScene = scene })
garage.fitted.box = 'pickup_cargo_load_box_m'
local function freightOffer()
  for _, job in ipairs(c:view().town.jobs) do if job.depot and job.to == 'Destination Freight' and not job.fluid then return job end end
end
F.advance(c, 3)
T.check(queried, 'discovery starts after career arrival')
queried({ pending = true, places = { depot } })
T.eq(freightOffer(), nil, 'partial discoveries leave the board alone')
local closed = F.copy(depot)
closed.id, closed.open = string.rep('a', 32), 'permanently_closed'
local other = { id = destinationId, name = 'Destination Freight', category = 'warehouse',
  lat = freightDestination.latitude, lon = freightDestination.longitude }
queried({ complete = true, places = { depot, depot, closed, other } })
F.advance(c, 1)
T.check(c:gpsToFreightCatalog(c:view().nearbyRows[1].id), 'Nearby opens an independent board')
local job = freightOffer()
T.eq(#c.freight.towns[town.id], 2, 'closed and duplicate businesses rejected')
T.eq(job.depot.name, depot.name, 'named pickup on the town board')
c.lastSample.heading = 0
local compass = c:view().freightCompass
T.eq(compass.name, depot.name, 'compass guides to the closest discovered freight pickup')
T.near(compass.distanceMetres, 200, 1, 'initial distance is to the business pin')
T.near(compass.arrow, 90, 1, 'needle points east with the truck facing north')
T.check(not compass.door, 'the initial compass indicates the business pin')
T.eq(job.toId, other.id, 'preview includes the business endpoint ID')
T.check(c:gpsToFreightDrop(job.id), 'offer can route to the delivery business')
T.eq(a.gps[#a.gps].name, 'Destination Freight', 'delivery GPS uses the named business')
T.eq(c:view().nearbyRows[1].name, depot.name, 'discovered pickup appears under Nearby')
T.check(c:gpsToFreightCatalog(c:view().nearbyRows[1].id), 'Nearby GPS routes to the selected business')
T.check(not c:takeJob(job.id), 'town pickup does not authorize a business job')
T.check(c:gpsToFreightJob(job.id), 'offer has GPS to its pickup')
T.eq(a.gps[#a.gps].name, depot.name, 'GPS uses the business name')

local stale = footprints
reset()
stale({ complete = true, buildings = { {} } })
T.eq(placed, 0, 'a stale footprint cannot spawn after a rebase')
F.drive(c, a, location.destination(atDepot, 0, 51))
T.check(not c:takeJob(job.id), 'vehicle pickup is blocked beyond 50 metres')
F.drive(c, a, location.destination(atDepot, 0, 49))
T.check(freightOffer().allowed, 'vehicle pickup within 50 metres is available even while checking for a door')
footprints({ complete = true, buildings = {} })
T.check(freightOffer().allowed, 'a missing facade falls back to the business pickup')
T.check(c:view().freightTerminal.near and not c:view().freightTerminal.door, 'a vehicle pickup opens the same freight screen')
garage.walking = true
F.advance(c, 0.2)
T.check(not c:takeJob(job.id), 'walking does not unlock the fallback pickup')
garage.walking = false
F.advance(c, 0.2)
local tried = requests
F.advance(c, 2)
T.eq(requests, tried, 'failed placement is throttled')
F.advance(c, 4)
T.eq(requests, tried + 1, 'failed placement is retried as scenery loads')
footprints({ complete = true, buildings = { {} } })
F.drive(c, a, atDepot)
T.check(freightOffer().depot.door, 'resolved door changes the offer interaction')
T.check(not c:takeJob(job.id), 'outside the door radius the job cannot be collected')
pos.x = 10
T.check(c:view().freightTerminal.near, 'driver can open the shared jobs board')
T.check(not freightOffer().allowed and not c:takeJob(job.id), 'driver cannot collect beside a usable door')
garage.walking = true
F.advance(c, 0.2)
T.check(not c:takeJob(job.id), 'walker has to approach the door more closely')
pos.x = 2
T.check(c:view().freightTerminal.near, 'door proximity exposes the terminal')
c.lastSample.cameraHeading = 90
compass = c:view().freightCompass
T.check(compass.door, 'compass switches to the placed door')
T.near(compass.distanceMetres, 12, 1, 'door coordinates replace the business pin')
T.near(compass.arrow, 270, 1, 'on foot the needle follows the camera heading')
T.eq(c:view().town.jobs[1].to, 'Destination Freight', 'a freight destination precedes fallback towns')
local parked = c.footCar
c.footCar = location.destination(atDepot, 0, 100)
T.check(not c:takeJob(job.id), 'truck has to be parked nearby')
c.footCar = parked
local weights, gps = #cargo.weights, #a.gps
T.check(c:takeJob(job.id), 'walk up to the door and collect with the truck nearby')
T.eq(#cargo.weights, weights, 'the load is not put on the walking character')
T.eq(#a.gps, gps, 'delivery GPS waits for the player to reenter')
T.eq(c.load.from, depot.id:gsub('-', ''), 'the job originates at the business ID')
T.eq(c:view().freightCompass, nil, 'pickup guidance makes way for the active delivery')
T.eq(c.load.destination.name, 'Destination Freight', 'accepted job locks in the business')
T.eq(c:businessWanted(), nil, 'freight uses Earth discovery independently of browser lookup')
garage.walking = false
F.advance(c, 3)
T.check(#cargo.weights > weights, 'weight applied to the truck after reentry')
T.check(#a.gps > gps, 'delivery GPS set after reentry')
T.check(c:manualSave(), 'ordinary save schema accepts the active business job')
local saved = c.store:load()
T.check(saved.load.freight and saved.load.destination.name == 'Destination Freight', 'business delivery survives save and reload')
F.advance(c, 1)
T.eq(c:view().freightTerminal, nil, 'the freight terminal closes after collection')
T.eq(removed, 0, 'door stays after collection and return to the truck')
F.drive(c, a, location.destination(freightDestination, 180, 300))
T.eq(footprintStop, destinationId, 'approaching an active destination requests its door before delivery')
T.eq(removed, 1, 'the destination replaces the old pickup door')
pos.x = 125
footprints({ complete = true, buildings = { {} } })
F.advance(c, 1)
T.eq(placed, 2, 'the destination door appeared while the load was active')
local doorPoint = location.destination(freightDestination, 0, 8)
T.near(location.distance(a.gps[#a.gps], doorPoint), 0, 0.1, 'active GPS follows the resolved destination door')
T.near(location.distance(c:view().load.destination, doorPoint), 0, 0.1, 'HUD guidance uses the door coordinates')
T.near(location.distance(c.load.destination, freightDestination), 0, 0.1, 'the saved endpoint is still the original pin')
local triedDelivery = requests
F.drive(c, a, freightDestination)
pos.x = 102
T.check(c:view().load.business.door, 'the drop-off shows the door interaction')
T.check(not c:deliver(), 'the cab cannot bypass a usable destination door')
garage.walking = true
pos.x = 104
F.advance(c, 0.2)
T.check(not c:deliver(), 'the walk-up interaction keeps the three-metre radius')
pos.x = 102
T.check(c:view().load.business.delivery.allowed, 'the drop-off enables delivery on foot by the door')
T.check(c:deliver(), 'the existing delivery action completes the delivery at the door')
F.advance(c, 6)
T.eq(placed, 2, 'a successfully placed destination door is reused after delivery')
T.eq(removed, 1, 'the destination door stays after unloading')
T.eq(requests, triedDelivery, 'successful placement stops making requests')
garage.walking = false
F.advance(c, 3)
T.eq(cargo.weights[#cargo.weights].kg, 0, 'reentering clears the delivered cargo weight')
F.drive(c, a, location.destination(freightDestination, 90, 600))
T.eq(removed, 2, 'leaving the area clears the destination door')
c:endMission()
T.eq(detached, 1, 'Earth listeners detached at mission end')

local hotel = location.destination(town, 90, 250)
local temple = location.destination(town, 90, 650)
local a2, finishCommercial = F.adapter()
function a2:findFreightDepots(_, done)
  done({ complete = true, places = {} })
  return true
end
function a2:findCommercialFreight(_, done)
  finishCommercial = done
  return true
end
local c2, _, _, garage2 = F.controller({ adapter = a2, freightScene = scene })
garage2.fitted.box = 'pickup_cargo_load_box_m'
F.advance(c2, 3)
local hotelId, templeId = string.rep('d', 32), string.rep('e', 32)
finishCommercial({ complete = true, places = {
  { id = templeId, name = 'Temple', category = 'buddhist_place_of_worship', lat = temple.latitude, lon = temple.longitude },
  { id = hotelId, name = 'Hotel', category = 'hotel', lat = hotel.latitude, lon = hotel.longitude },
} })
c2:setJobDistance('short')
local view = c2:view()
T.eq(view.nearbyRows[1].id, hotelId, 'the nearest business comes before farther locations in Nearby')
T.eq(view.town.id, town.id, 'town pickup remains usable away from the businesses')
F.drive(c2, a2, hotel)
view = c2:view()
T.eq(view.town.name, 'Hotel', 'the board focuses on the pickup the truck has reached')
T.check(view.freightTerminal.near, 'an unmarked hotel offers the freight screen')
local localJob
for _, row in ipairs(view.town.jobs) do if row.to == 'Temple' and row.allowed then localJob = row; break end end
assert(localJob)
T.eq(localJob.to, 'Temple', 'a short freight job can deliver to another named place in the same town')
T.eq(localJob.toId, templeId, 'both freight stops have independent IDs')
T.near(localJob.distanceMetres, places.roadEstimate(hotel, temple), 1, 'the estimate runs from business to business')
T.check(c2:takeJob(localJob.id), 'a same-town business delivery can be accepted')
T.eq(c2.load.destination.name, 'Temple', 'the accepted load targets the named stop')
T.check(not c2:deliver(), 'the pickup cannot complete the delivery')
F.drive(c2, a2, location.destination(temple, 0, 51))
T.check(not c2:deliver(), 'vehicle delivery is blocked beyond 50 metres')
F.drive(c2, a2, location.destination(temple, 0, 49))
T.check(c2:view().load.business.delivery.allowed, 'the HUD offers vehicle delivery within 50 metres')
T.check(c2:deliver(), 'the short run can be completed from the truck when there is no door')
T.done('Freight depots')
