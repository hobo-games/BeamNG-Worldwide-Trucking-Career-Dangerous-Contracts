local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
local F = require('fixtures')
local location = require('earthFreight/location')

local origin = F.PENRITH
local nearby = location.destination(origin, 90, 700)
local medium = location.destination(origin, 0, 8000)
local far = location.destination(origin, 0, 18000)
local function row(id, point, name)
  return string.format('%s\t%.7f\t%.7f\t1\t%s\n', id, point.latitude, point.longitude, name)
end
local nearId, midId, farId = string.rep('a', 32), string.rep('b', 32), string.rep('c', 32)
local directory, reads = F.freightCatalog({ s35e150 = row(farId, far, 'Long Freight')
  .. row(nearId, nearby, 'Short Freight') .. row(midId, medium, 'Medium Freight') })
T.eq(#reads, 0, 'opening the catalog reads no business tile')
T.eq(directory:within(origin, 0, 8, 3)[1].place.id, nearId, 'short discovery reaches the freight pickup')
T.eq(directory:within(origin, 8, 13, 3)[1].place.id, midId, 'medium uses the same ranges as the town board')
T.eq(directory:within(origin, 13, 300, 3)[1].place.id, farId, 'long discovers businesses beyond local Earth queries')
T.eq(#reads, 1, 'warm searches reuse the loaded tile')
T.eq(directory:within(origin, 0, 300, 3, nearId)[1].place.id, midId, 'a pickup can exclude itself from its deliveries')
local duplicate = F.freightCatalog({ s35e150 = row(nearId, nearby, 'Short Freight')
  .. row(midId, location.destination(nearby, 90, 195), 'Short Freight') })
T.eq(#duplicate:within(origin, 0, 8, 3), 1, 'nearby duplicate pins for the same business appear once')
local dateline, tileReads = F.freightCatalog({
  n0w180 = row(nearId, { latitude = 1, longitude = -179.999 }, 'Across the seam'),
  n0e175 = row(nearId, { latitude = 1, longitude = 179.9999 }, 'Same ID'),
  n10e10 = row(farId, { latitude = 10.5, longitude = 10.5 }, 'Other region'),
}, 2)
local seam = dateline:within({ latitude = 1, longitude = 179.999 }, 0, 8, 6)
T.eq(seam[1].place.id, nearId, 'lookups cross the date line')
T.eq(#seam, 1, 'identical GERS IDs are deduplicated across adjacent tiles')
T.eq(#tileReads, 2, 'the search reads both adjacent tiles')
dateline:within({ latitude = 10.5, longitude = 10.5 }, 0, 8, 6)
T.eq(dateline:cacheStats().tiles, 2, 'the tile cache stays bounded while travelling')
T.eq(dateline:cacheStats().evictions, 1, 'the least recently used tile was evicted')

local remote = { latitude = 1, longitude = -140 }
local places = require('earthFreight/places')
local function remotePoint(km)
  return location.destination(remote, 90, km * 1000 / places.ROAD_FACTOR)
end
local remoteStops = F.freightCatalog({ n0w140 = row(nearId, remotePoint(7.999), 'Short edge')
  .. row(midId, remotePoint(8.001), 'Medium edge')
  .. row(string.rep('d', 32), remotePoint(12.999), 'Medium upper edge')
  .. row(string.rep('e', 32), remotePoint(13.001), 'Long edge')
  .. row(farId, remotePoint(299.999), 'Distant warehouse')
  .. row(string.rep('f', 32), remotePoint(300.001), 'Outside range') })
T.eq(#remoteStops:within(remote, 0, 8, 6), 1, 'Short ends at 8 km')
T.eq(#remoteStops:within(remote, 8, 13, 6), 2, 'Medium contains only over 8 through 13 km')
T.eq(#remoteStops:within(remote, 13, 300, 6), 2, 'Long contains only over 13 through 300 km')
local offshore = F.adapter(remote)
function offshore:findFreightDepots() error('catalog browsing must not ask Earth for business records') end
local offshoreCareer = F.controller({ adapter = offshore, base = remote, freightScene = {}, freightCatalog = remoteStops })
F.advance(offshoreCareer, 3)
offshoreCareer:setJobDistance('long')
local offshoreView = offshoreCareer:view()
T.eq(#offshoreView.nearbyRows, 2, 'remote Nearby works with zero nearby towns')
T.eq(offshoreView.nearbyRows[2].id, farId, 'a business hundreds of km away is discoverable')
T.check(offshoreCareer:gpsToFreightCatalog(farId), 'remote business can be routed before scenery loads')
T.near(location.distance(offshore.gps[#offshore.gps], remotePoint(299.999)), 0, 1, 'GPS gets the remote pin')
F.drive(offshoreCareer, offshore, remotePoint(6))
local moved = offshoreCareer:view().nearbyRows
T.eq(#moved, 2, 'Long refreshes by distance after moving')
T.check(moved[1].distanceMetres < 300000 and moved[1].id ~= string.rep('e', 32), 'the old Long edge leaves the range')

local a = F.adapter()
local c, _, _, garage = F.controller({ adapter = a, freightScene = {}, freightCatalog = directory })
garage.fitted.box = 'pickup_cargo_load_box_m'
F.advance(c, 3)
local rows = c:view().nearbyRows
T.eq(rows[1].id, nearId, 'business and town pickup locations share one ordered list')
T.eq(rows[1].type, 'business', 'shared location model identifies businesses')
T.eq(rows[1].source, 'overture', 'shared location model retains the source')
T.eq(rows[1].category, 'warehouse', 'shared location model retains the category')
T.eq(#rows[1].dots, 4, 'businesses share the four economic columns')
for _, dot in ipairs(rows[1].dots) do T.eq(dot.level, nil, 'business demand is unavailable') end
local town
for _, item in ipairs(rows) do if item.type == 'town' then town = item; break end end
T.check(town and #town.dots == 4 and town.dots[1].level, 'towns retain their four economic values')
for i = 2, #rows do T.check(rows[i-1].distanceMetres <= rows[i].distanceMetres, 'interleaved by distance') end
T.check(c:gpsToFreightCatalog(nearId), 'farther pickups route before being discovered by the local API')
T.eq(a.gps[#a.gps].name, 'Short Freight', 'GPS follows the indexed business')
c:setJobDistance('medium')
rows = c:view().nearbyRows
local found
for _, stop in ipairs(rows) do
  T.check(stop.distanceMetres > 8000 and stop.distanceMetres <= 13000, 'all Nearby rows respect Medium')
  if stop.id == midId then found = true end
end
T.check(found, 'Medium includes the indexed business')
T.check(c:gpsToFreightCatalog(nearId), 'a pending click after a list refresh still selects the original GERS ID')
T.near(location.distance(a.gps[#a.gps], nearby), 0, 1, 'navigation retains the selected business coordinates')
F.drive(c, a, nearby)
F.advance(c, 1.2)
local accepted
for _, job in ipairs(c:view().town.jobs) do
  if job.depot and job.depot.destination == 'Medium Freight' and job.allowed then accepted = job; break end
end
T.check(accepted, 'an indexed pickup offers business-to-business jobs even without the Earth search')
if accepted then
  T.check(c:takeJob(accepted.id), 'accepts the direct business route')
  T.eq(c.load.business.name, 'Medium Freight', 'the accepted route keeps the pinned delivery business')
  T.near(location.distance(c.load.pickup, nearby), 0, 1, 'distance checks use the real origin business')
end

local localEarth = F.adapter()
local freightReply, called = nil, {}
function localEarth:findFreightDepots(point, done, delivery)
  if not delivery then freightReply = done end
  return true
end
function localEarth:findCommercialFreight(point, done, radius)
  called[#called + 1] = radius
  local rows = {}
  if radius >= 10000 then
    rows[1] = { id = nearId, name = 'Himalayan Kailash Hotel', category = 'hotel', lat = nearby.latitude, lon = nearby.longitude }
  end
  done({ complete = radius == 3000, places = rows })
  return true
end
local localCareer = F.controller({ adapter = localEarth, freightScene = {} })
F.advance(localCareer, 3)
T.eq(#called, 0, 'commercial fallback waits until the freight search finishes')
freightReply({ complete = true, places = {} })
T.eq(called[1], 3000, 'try local commercial places first')
T.eq(called[2], 10000, 'then look farther in the cached map')
local localRows = localCareer:view().nearbyRows
T.eq(localRows[1].name, 'Himalayan Kailash Hotel', 'qualifying hotel appears in the mixed distance list')
T.eq(#called, 2, 'stop widening once a usable business is found')
T.done('Freight catalog')
