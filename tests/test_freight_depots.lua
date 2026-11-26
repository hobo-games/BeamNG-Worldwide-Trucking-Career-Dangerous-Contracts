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
local destinations = {}
local placed, removed, detached = 0, 0, 0
local scene = {}

function a:findFreightDepots(point, done, delivery)
  if delivery then destinations[point.id] = done else queried = done end
  return true
end
function a:freightFootprints(point, done) footprints = done; return true end
function a:entranceFrame(point) return 0, 0, pos end
function a:entranceGeo()
  return location.destination(atDepot, 0, 12)
end
function a:watchEntranceFrame(callback)
  reset = callback
  return function() detached = detached + 1 end
end
function scene.resolve(adapter, point, rows)
  return rows[1] and { pos = { x = 0, y = 0, z = 0 } } or nil
end
function scene.spawn()
  placed = placed + 1
  return { delete = function() removed = removed + 1 end }
end

local c, _, _, garage, cargo = F.controller({ adapter = a, freightScene = scene })
garage.fitted.box = 'pickup_cargo_load_box_m'
local function freightOffer()
  for _, job in ipairs(c:view().town.jobs) do if job.depot then return job end end
end
F.advance(c, 3)
T.check(queried, 'discovery starts after career arrival')
queried({ pending = true, places = { depot } })
T.eq(freightOffer(), nil, 'partial discoveries leave the board alone')
local closed = F.copy(depot)
closed.id, closed.open = string.rep('a', 32), 'permanently_closed'
queried({ complete = true, places = { depot, depot, closed } })
F.advance(c, 1)
local job = freightOffer()
T.eq(#c.freight.towns[town.id], 1, 'closed and duplicate businesses rejected')
T.eq(job.depot.name, depot.name, 'named pickup on the town board')
c.lastSample.heading = 0
local compass = c:view().freightCompass
T.eq(compass.name, depot.name, 'compass guides to the closest discovered freight pickup')
T.near(compass.distanceMetres, 200, 1, 'initial distance is to the business pin')
T.near(compass.arrow, 90, 1, 'needle points east with the truck facing north')
T.check(not compass.door, 'the initial compass indicates the business pin')
T.eq(job.depot.destinationStatus, 'pending', 'terminal previews name the pending search')
T.check(not c:gpsToFreightDrop(job.id), 'does not route to a town during a pending lookup')
for id, done in pairs(destinations) do
  local to = places.get(id)
  if id == job.toId then
    done({ complete = true, places = {
      { id = string.rep('b', 32), name = 'Closer Hardware', category = 'building_supply_store', lat = to.latitude, lon = to.longitude },
      { id = string.rep('c', 32), name = 'Destination Freight', category = 'freight_and_cargo_service',
        lat = to.latitude + 0.005, lon = to.longitude },
    } })
  else
    done({ complete = true, places = {} })
  end
end
T.eq(freightOffer().depot.destination, 'Destination Freight', 'prefer freight over nearby general businesses')
T.check(c:gpsToFreightDrop(job.id), 'offer can route to the delivery business')
T.eq(a.gps[#a.gps].name, 'Destination Freight', 'delivery GPS uses the named business')
for _, offer in ipairs(c:view().town.jobs) do
  if offer.depot and offer.toId ~= job.toId then
    T.eq(offer.depot.destinationStatus, 'town', 'empty business search falls back to the town pickup point')
  end
end
T.eq(c:view().freightNearby[1].name, depot.name, 'discovered pickup appears under Nearby')
T.check(c:gpsToFreight(town.id, c:view().freightNearby[1].id), 'Nearby GPS routes to the selected business')
T.check(not c:takeJob(job.id), 'town pickup does not authorize a business job')
T.check(c:gpsToFreightJob(job.id), 'offer has GPS to its pickup')
T.eq(a.gps[#a.gps].name, depot.name, 'GPS uses the business name')

local stale = footprints
reset()
stale({ complete = true, buildings = { {} } })
T.eq(placed, 0, 'a stale footprint cannot spawn after a rebase')
F.drive(c, a, atDepot)
T.check(not c:takeJob(job.id), 'pickup waits while the entrance is being checked')
footprints({ complete = true, buildings = {} })
T.check(freightOffer().allowed, 'a missing facade falls back to the business pickup')
T.check(c:view().freightTerminal.near and not c:view().freightTerminal.door, 'a vehicle pickup opens the same freight screen')
garage.walking = true
F.advance(c, 0.2)
T.check(not c:takeJob(job.id), 'walking does not unlock the fallback pickup')
garage.walking = false
F.advance(c, 0.2)
reset()
F.advance(c, 1)
footprints({ complete = true, buildings = { {} } })
T.check(freightOffer().depot.door, 'resolved door changes the offer interaction')
T.check(not c:takeJob(job.id), 'outside the door radius the job cannot be collected')
pos.x = 10
T.check(freightOffer().allowed, 'driver can collect while stopped beside the door')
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
T.eq(#c:view().freightTerminal.jobs, 1, 'a named delivery takes precedence over fallback town offers')
local parked = c.footCar
c.footCar = location.destination(atDepot, 0, 100)
T.check(not c:takeJob(job.id), 'truck has to be parked nearby')
c.footCar = parked
local weights, gps = #cargo.weights, #a.gps
T.check(c:takeJob(job.id), 'walk up to the door and collect with the truck nearby')
T.eq(#cargo.weights, weights, 'the load is not put on the walking character')
T.eq(#a.gps, gps, 'delivery GPS waits for the player to reenter')
T.eq(c.load.from, town.id, 'settlement remains the job origin')
T.eq(c:view().freightCompass, nil, 'pickup guidance makes way for the active delivery')
T.eq(c.load.business.name, 'Destination Freight', 'accepted job locks in the business')
T.eq(c:businessWanted(), nil, 'freight uses Earth discovery independently of browser lookup')
garage.walking = false
F.advance(c, 3)
T.check(#cargo.weights > weights, 'weight applied to the truck after reentry')
T.check(#a.gps > gps, 'delivery GPS set after reentry')
T.check(c:manualSave(), 'ordinary save schema accepts the active business job')
local saved = c.store:load()
T.check(saved.load.freight and saved.load.business.name == 'Destination Freight', 'business delivery survives save and reload')
F.advance(c, 1)
T.eq(c:view().freightTerminal, nil, 'the freight terminal closes after collection')
T.eq(removed, 0, 'door stays after collection and return to the truck')
F.drive(c, a, location.destination(atDepot, 90, 600))
T.eq(removed, 1, 'door cleaned up after leaving the pickup area')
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
T.eq(view.town.jobs[1].depot.id, hotelId, 'the jobs list orders pickups by distance even when the lookup returned them in reverse order')
for _, offer in ipairs(view.town.jobs) do
  T.check(offer.depot or offer.drop or offer.contract, 'the local freight board replaces ordinary town pickup away from the businesses')
end
F.drive(c2, a2, hotel)
view = c2:view()
T.eq(view.town.freightPickup, 'Hotel', 'the board focuses on the pickup the truck has reached')
T.check(view.freightTerminal.near, 'an unmarked hotel offers the freight screen')
local localJob = view.freightTerminal.jobs[1]
T.eq(localJob.depot.destination, 'Temple', 'a short freight job can deliver to another named place in the same town')
T.eq(localJob.toId, town.id, 'both freight stops can use the same town record')
T.near(localJob.distanceMetres, places.roadEstimate(hotel, temple), 1, 'the estimate runs from business to business')
T.check(c2:takeJob(localJob.id), 'a same-town business delivery can be accepted')
T.eq(c2.load.business.name, 'Temple', 'the accepted load targets the named stop')
T.check(not c2:deliver(), 'the pickup cannot complete the delivery')
F.drive(c2, a2, temple)
T.check(c2:deliver(), 'the short run can be completed at the other business')
T.done('Freight depots')
