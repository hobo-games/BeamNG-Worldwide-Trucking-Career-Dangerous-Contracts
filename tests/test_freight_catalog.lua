local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
local F = require('fixtures')
local location = require('earthFreight/location')
local catalog = require('earthFreight/freightCatalog')

local origin = F.PENRITH
local nearby = location.destination(origin, 90, 700)
local medium = location.destination(origin, 0, 8000)
local far = location.destination(origin, 0, 18000)
local function row(id, point, name)
  return string.format('%s\t%.7f\t%.7f\t%s\n', id, point.latitude, point.longitude, name)
end
local nearId, midId, farId = string.rep('a', 32), string.rep('b', 32), string.rep('c', 32)
local directory = catalog.new({ ['-35,150'] = row(farId, far, 'Long Freight')
  .. row(nearId, nearby, 'Short Freight') .. row(midId, medium, 'Medium Freight') })
T.eq(directory:within(origin, 0, 8, 3)[1].depot.key, nearId, 'short discovery reaches the freight pickup')
T.eq(directory:within(origin, 8, 13, 3)[1].depot.key, midId, 'medium uses the same ranges as the town board')
T.eq(directory:within(origin, 13, 300, 3)[1].depot.key, farId, 'long discovers businesses beyond local Earth queries')
T.eq(directory:within(origin, 0, 300, 3, nearId)[1].depot.key, midId, 'a pickup can exclude itself from its deliveries')
local duplicate = catalog.new({ ['-35,150'] = row(nearId, nearby, 'Short Freight')
  .. row(midId, location.destination(nearby, 90, 195), 'Short Freight') })
T.eq(#duplicate:within(origin, 0, 8, 3), 1, 'nearby duplicate pins for the same business appear once')
local dateline = catalog.new({ ['0,-180'] = row(nearId, { latitude = 1, longitude = -179.999 }, 'Across the seam') })
T.eq(dateline:within({ latitude = 1, longitude = 179.999 }, 0, 8, 3)[1].depot.key, nearId, 'lookups cross the date line')

local a = F.adapter()
function a:findFreightDepots() return false end
local c, _, _, garage = F.controller({ adapter = a, freightScene = {}, freightCatalog = directory })
garage.fitted.box = 'pickup_cargo_load_box_m'
F.advance(c, 3)
local rows = c:view().nearbyRows
T.eq(rows[1].id, nearId, 'business and town pickup locations share one ordered list')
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
