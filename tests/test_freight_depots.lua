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
local signs, signsMade, signsMoved, signsRemoved = {}, 0, 0, 0
local scene = {}
local freightDestination = location.destination(atDepot, 0, 900)
local destinationId, neighbourId = string.rep("c", 32), string.rep("b", 32)
local neighbourPoint = location.destination(freightDestination, 90, 100)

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
  if point.x == 200 then return neighbourPoint end
  if point.x == 101 then return location.destination(freightDestination, 0, 18) end
  return point.x == 100 and location.destination(freightDestination, 0, 8) or location.destination(atDepot, 0, 12)
end
function a:watchEntranceFrame(callback)
  reset = callback
  return function() detached = detached + 1 end
end
function scene.resolve(adapter, point, rows)
  return rows[1] and { pos = { x = point.id == destinationId and 100 or point.id == neighbourId and 200 or 0, y = 0, z = 0 } } or nil
end
function scene.spawn()
  placed = placed + 1
  return { delete = function() removed = removed + 1 end }
end

function scene.signSite(_, stop, hit)
  return { id = stop.id, access = { x = stop.id == destinationId and 101 or stop.id == neighbourId and 200 or 1 }, hit = hit }
end
function scene.showSign(site, existing)
  if existing then signsMoved = signsMoved + 1; return existing end
  signsMade = signsMade + 1
  local object = { delete = function() signsRemoved = signsRemoved + 1; signs[site.id] = nil end }
  signs[site.id] = object
  return object
end

local c, _, _, garage, cargo = F.controller({ adapter = a, freightScene = scene })
garage.fitted.box = 'pickup_cargo_load_box_m'
local function freightOffer()
  for _, job in ipairs(c:view().town.jobs) do if job.depot and job.to == 'Destination Freight' and not job.fluid then return job end end
end
F.advance(c, 3)
T.check(queried, 'discovery starts after career arrival')
T.check(signs[town.id], 'the legacy pickup point uses the same sign lifecycle')
T.eq(requests, 0, 'town signage does not ask for a door')
queried({ pending = true, places = { depot } })
T.eq(freightOffer(), nil, 'partial discoveries leave the board alone')
local closed = F.copy(depot)
closed.id, closed.open = string.rep('a', 32), 'permanently_closed'
local other = { id = destinationId, name = 'Destination Freight', category = 'warehouse',
  lat = freightDestination.latitude, lon = freightDestination.longitude }
local neighbour = { id = neighbourId, name = 'Nearby Shop', category = 'hotel',
  lat = neighbourPoint.latitude, lon = neighbourPoint.longitude }
queried({ complete = true, places = { depot, depot, closed, other, neighbour } })
F.advance(c, 1)
T.check(c:gpsToFreightCatalog(c:view().nearbyRows[1].id), 'Nearby opens an independent board')
local job = freightOffer()
T.eq(#c.freight.towns[town.id], 3, 'closed and duplicate businesses rejected')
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

F.advance(c, 1.2)
local stale = footprints
reset()
stale({ complete = true, buildings = { {} } })
T.eq(placed, 0, 'a stale footprint cannot spawn after a rebase')
F.drive(c, a, location.destination(atDepot, 0, 63))
T.check(not c:takeJob(job.id), 'vehicle pickup is blocked beyond 50 metres')
F.drive(c, a, location.destination(atDepot, 0, 61))
T.check(freightOffer().allowed, 'vehicle pickup within 50 metres is available even while checking for a door')
footprints({ complete = true, buildings = {} })
T.check(freightOffer().allowed, 'a missing facade falls back to the business pickup')
local firstSign = signs[depot.id:gsub('-', '')]
T.check(firstSign, 'signage exists while the facade is unavailable')
T.check(c:view().town.pickup.inZone and not c:view().town.pickup.door, 'a vehicle pickup opens the same freight screen')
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
T.eq(signs[depot.id:gsub('-', '')], firstSign, 'the existing sign is repositioned when the door appears')
T.check(signsMoved > 0, 'resolved door updates the sign placement')
pos.x = 10
T.check(c:view().town.pickup.inZone, 'driver can open the shared jobs board')
T.check(freightOffer().allowed, 'the same offer is collectable from the cab with a door present')
garage.walking = true
F.advance(c, 0.2)
T.check(not c:takeJob(job.id), 'walker has to approach the door more closely')
pos.x = 2
T.check(c:view().town.pickup.inZone, 'door proximity exposes the terminal')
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
T.check(c:view().town.pickup.inZone, 'the physical stop remains available for browsing after collection')
T.check(not freightOffer().allowed, 'an active job locks out replacement acceptance')
T.eq(removed, 0, 'door stays after collection and return to the truck')
F.drive(c, a, location.destination(freightDestination, 180, 300))
T.eq(footprintStop, destinationId, 'approaching an active destination requests its door before delivery')
T.eq(removed, 1, 'the pickup door is cleaned up after leaving the area')
pos.x = 125
footprints({ complete = true, buildings = { {} } })
F.advance(c, 1)
T.eq(placed, 2, 'the destination door appeared while the load was active')
local accessPoint = location.destination(freightDestination, 0, 18)
T.near(location.distance(a.gps[#a.gps], accessPoint), 0, 0.1, 'active GPS follows the resolved roadside point')
T.near(location.distance(c:view().load.destination, accessPoint), 0, 0.1, 'driving guidance uses the roadside coordinates')
F.drive(c, a, neighbourPoint)
T.eq(footprintStop, neighbourId, 'a nearby business requests a door while carrying a delivery')
T.check(signs[neighbourId] and signs[destinationId], 'both active and nearby businesses have signs')
footprints({ complete = true, buildings = { {} } })
pos.x = 202
garage.walking = true
F.advance(c, 1)
T.eq(c:view().town.id, neighbourId, 'walking targets the nearby door rather than the active delivery')
T.eq(c:view().town.name, 'Nearby Shop', 'the shared board browses the specific business')
T.eq(c:view().town.problem, nil, 'business boards omit the town-only instruction')
local another = c:view().town.jobs[1]
T.check(not another.allowed and not c:takeJob(another.id), 'the active job must be delivered or abandoned first')
T.check(not c:deliver(), 'a different nearby entrance cannot complete the active job')
garage.walking = false
F.advance(c, 1)
T.near(location.distance(c.load.destination, freightDestination), 0, 0.1, 'the saved endpoint is still the original pin')
local triedDelivery = requests
F.drive(c, a, freightDestination)
pos.x = 102
T.check(c:view().load.business.door, 'the drop-off shows the door interaction')
T.check(c:view().load.business.delivery.allowed, 'the cab can deliver with a usable destination door')
garage.walking = true
pos.x = 104
F.advance(c, 0.2)
T.check(not c:deliver(), 'the walk-up interaction keeps the three-metre radius')
pos.x = 102
T.check(c:view().load.business.delivery.allowed, 'the drop-off enables delivery on foot by the door')
local parkedDestination = c.footCar
c.footCar = location.destination(freightDestination, 90, 51)
T.check(not c:deliver(), 'walking to the door does not bypass the parked truck radius')
c.footCar = parkedDestination
T.check(c:deliver(), 'the existing delivery action completes the delivery at the door')
F.advance(c, 6)
T.eq(placed, 3, 'successfully placed doors are reused after delivery')
T.eq(removed, 1, 'the destination door stays after unloading')
T.eq(requests, triedDelivery, 'successful placement stops making requests')
garage.walking = false
F.advance(c, 3)
T.eq(cargo.weights[#cargo.weights].kg, 0, 'reentering clears the delivered cargo weight')
F.drive(c, a, location.destination(freightDestination, 90, 600))
T.eq(removed, 3, 'leaving the area clears both local doors')
T.eq(next(signs), nil, 'leaving the area clears all local signs')
T.eq(signsRemoved, signsMade, 'each created sign is removed once')
c:endMission()
T.eq(detached, 1, 'Earth listeners detached at mission end')

-- Two identities on one facade share only the physical entrance. If both
-- qualify, the active consignment wins even when the other pin is closer.
do
  local nearby = location.destination(atDepot, 90, 19)
  local id1, id2 = string.rep('1', 32), string.rep('2', 32)
  local cat = F.freightCatalog({ s35e150 = string.format(
    '%s\t%.8f\t%.8f\t1\tCustoms\n%s\t%.8f\t%.8f\t1\tContainers\n',
    id1, atDepot.latitude, atDepot.longitude, id2, nearby.latitude, nearby.longitude) })
  local adapter = F.adapter(nearby)
  function adapter:watchEntranceFrame() return function() end end
  function adapter:freightFootprints(_, done) done({ complete = true, buildings = { {} } }); return true end
  function adapter:entranceFrame() return 0, 0, { x = 0, y = 0, z = 0 } end
  local made, cleaned, mountedSigns, removedSigns = 0, 0, 0, 0
  local shared = {
    resolve = function(_, stop) return { buildingId = 'facade', outward = {x = 1, y = 0},
      pos = { x = stop.id == id1 and 0 or 1, y = 0, z = 0 } } end,
    spawn = function() made = made + 1; return { delete = function() cleaned = cleaned + 1 end } end,
    signSite = function(_, _, hit) if hit then return {} end end,
    showSign = function(_, before)
      if before then return before end
      mountedSigns = mountedSigns + 1
      return { delete = function() removedSigns = removedSigns + 1 end }
    end,
  }
  local ctrl, _, _, truck = F.controller({ base = nearby, adapter = adapter, freightScene = shared, freightCatalog = cat })
  F.advance(ctrl, 4)
  local stops = cat:within(nearby, 0, 1)
  local destination = stops[2].place
  T.eq(destination.id, id1, 'the other business is the closer pin')
  T.eq(made, 1, 'the shared facade has one physical door')
  T.eq(mountedSigns, 1, 'the shared facade has one mounted sign')
  truck.walking = true
  F.advance(ctrl, 1)
  local focussed = ctrl:view().town.id
  local target = focussed == id1 and stops[1].place or destination
  ctrl.load = { from = town.id, to = target.id, destination = target, freight = true, good = 'parts', units = 1,
    slots = 1, kg = 10, pay = 100, drivenKm = 5 }
  local view = ctrl:view()
  T.eq(view.town.id, target.id, 'the active recipient wins when both doors share an access point')
  T.check(view.load.business.delivery.allowed and ctrl:deliver(), 'shared door completes only the active delivery')
  ctrl:endMission()
  T.eq(cleaned, 1, 'shared door is cleaned up once')
  T.eq(removedSigns, 1, 'shared sign is cleaned up once')
end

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
T.check(view.town.pickup.inZone, 'an unmarked hotel offers the freight screen')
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
-- Exercise the real TSStatic setup against a world that can report new collision.
local entrance = require('earthFreight/freightEntrance')
local axisX, face, poleAxis = entrance.flagBasis({ x = 1, y = 0 })
T.near(face.y, 1, 0.001, 'the fabric normal is parallel to the street')
T.near(face.x, 0, 0.001, 'the plane is perpendicular to a facade with outward +X')
T.check(axisX.x > 0 and poleAxis.x > 0 and poleAxis.z > 0, 'cloth and pole project outwards and stay upright')
T.near(axisX.x * poleAxis.x + axisX.z * poleAxis.z, 0, 0.001, 'the tilted frame stays orthogonal')
local mounted, unwantedCollision, deleted
FS = { fileExists = function() return true end }
scenetree = { findObject = function() return nil end }
vec3 = function(x, y, z) return { x = x, y = y, z = z } end
MatrixF = function() return { setColumn = function() end, setPosition = function() end } end
castRayStatic = function(_, _, metres) return mounted and unwantedCollision and 0.9 or metres end
createObject = function(class)
  T.eq(class, 'TSStatic', 'the flag and pole are one static object')
  return {
    setField = function(self, field, _, value) self[field] = value end,
    getField = function(self, field) return self[field] end,
    setPosition = function() end, setTransform = function() end,
    registerObject = function() mounted = true; return true end,
    delete = function() mounted, deleted = false, true end,
  }
end
local adapter = { entranceFrame = function() return 6, 0, { x = 0, y = 0, z = 0 } end,
  roadSearchRadius = function() return 120 end, entranceGeo = function(_, p) return p end }
map = {
  findClosestRoad = function() return 'south', 'north', 6 end,
  getMap = function()
    return { nodes = {
      south = { pos = vec3(0, -20, 0), radius = 3 },
      north = { pos = vec3(0, 20, 0), radius = 3 },
    } }
  end,
}
castRayStatic = function(_, dir, length) return dir.z == -1 and 2 or length end
local stand = entrance.signSite(adapter, {})
T.near(stand.pos.x, 4.8, 0.001, 'native road node pair puts the ground pole on the shoulder')
T.near(stand.outward.x, 1, 0.001, 'ground flag projects away from the road')
T.near(stand.pos.z, 0, 0.001, 'standalone pole starts at ground height')
local wall = entrance.signSite(adapter, {}, { pos = vec3(6, 0, 0), outward = { x = -1, y = 0 } })
T.near(wall.pos.x, 5.82, 0.001, 'mounted flag starts next to the facade')
T.near(wall.pos.z, 2.2, 0.001, 'mounted pole starts above the door')
T.near(wall.access.x, 0, 0.001, 'driving GPS keeps the road and ignores the elevated flag')
T.near(entrance.townSite(adapter, {}).x, 4.8, 0.001, 'a town uses the clear shoulder as its access point')
adapter.roadSearchRadius = function() return 4 end
T.eq(entrance.townSite(adapter, {}), nil, 'a road outside known coverage is deferred')
T.check(entrance.townSite(adapter, {}, {}), 'a matching route terminus can resolve access independently of the town radius')
castRayStatic = function(origin, dir, length)
  if dir.z == -1 then return 2 end
  return origin.x > 0 and 0.1 or length
end
T.near(entrance.signSite(adapter, {}).pos.x, -4.8, 0.001, 'new collision can send a standalone flag to the opposite shoulder')
castRayStatic = function(_, _, metres) return mounted and unwantedCollision and 0.9 or metres end
local signSite = { pos = vec3(0, 0, 0), outward = vec3(0, 1, 0) }
local testedSign = entrance.showSign(signSite)
T.eq(testedSign.collisionType, 'None', 'the live object reports collision disabled')
T.eq(entrance.showSign(signSite, testedSign), testedSign, 'repositioning keeps the same object')
testedSign:delete()
unwantedCollision, deleted = true, false
T.eq(entrance.showSign(signSite), nil, 'a changed world ray rejects a collidable prop')
T.check(deleted, 'a prop that fails the collision check is removed')

-- A stand can be placed beside a road away from the supplier's catalog pin.
local access = location.destination(atDepot, 90, 70)
local roadsideStop = places.business(string.rep('d', 32), 'Roadside receiver', atDepot.latitude, atDepot.longitude, 'warehouse')
local roadAdapter = F.adapter()
function roadAdapter:watchEntranceFrame() return function() end end
function roadAdapter:entranceFrame() return 0, 0, { x = 0, y = 0, z = 0 } end
function roadAdapter:entranceGeo() return access end
local roadsideScene = {
  signSite = function() return { access = { x = 1 } } end,
  showSign = function() return { delete = function() end } end,
}
local depots = require('earthFreight/freightDepots').new(roadAdapter, roadsideScene, function() end)
depots:update(atDepot, nil, 1, nil, roadsideStop)
T.near(location.distance(access, depots:accessPoint(roadsideStop)), 0, 0.01, 'GPS uses resolved shoulder')
T.check(depots:proximity(roadsideStop, access, false), 'cab can collect at the shoulder')
T.check(not depots:proximity(roadsideStop, atDepot, false), 'new pickups follow the resolved shoulder')
T.check(depots:proximity(roadsideStop, atDepot, false, nil, true), 'accepted deliveries retain the saved pin')
local withoutCatalog = F.controller({ freightScene = {} })
local board = withoutCatalog:board(roadsideStop)
T.check(#board > 0, 'a saved business can use ordinary fallback before catalog discovery')
for _, offer in ipairs(board) do
  T.check(offer.origin == roadsideStop and offer.destination ~= nil, 'business board never emits native town-only rows')
end

T.done('Freight depots')
