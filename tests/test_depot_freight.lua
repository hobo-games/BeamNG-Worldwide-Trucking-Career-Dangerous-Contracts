local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
local F = require('fixtures')
local location = require('earthFreight/location')
local places = require('earthFreight/places')
local layout = require('earthFreight/depotLayout')

local originPoint = location.destination(F.PENRITH, 45, 1300)
local destinationPoint = location.destination(originPoint, 90, 1700)
local origin = places.business('00000000000000000000000000000022', 'Freight Market',
  originPoint.latitude, originPoint.longitude, 'warehouse')
local destination = places.business('00000000000000000000000000000023', 'Receiving Market',
  destinationPoint.latitude, destinationPoint.longitude, 'warehouse')
local tile = places.tileKey(origin.latitude, origin.longitude)
local function line(stop)
  return string.format('%s\t%.8f\t%.8f\t1\t%s\n', stop.id, stop.latitude, stop.longitude, stop.name)
end

local a = F.adapter()
local c = F.controller({ adapter = a, freightScene = {}, freightCatalog = F.freightCatalog({
  [tile] = line(origin) .. line(destination)
}) })
F.advance(c, 3)
local design = layout.design('classic', layout.VERSION)
local _, toes = layout.grade(20, function() return 25, 25 end, design)
c.property = F.copy(originPoint)
c.property.paid = 200000
c.property.depot = { version = layout.VERSION, layout = 'classic', heading = 0, height = 25, bays = 20, toes = toes }
c.garage.fitted.box = 'pickup_cargo_load_box_m'

F.drive(c, a, origin)
c.freightOrigin, c.freightOriginSelected = origin, true
local offer
for _, job in ipairs(c:board(origin)) do
  if job.to == destination.id then offer = job; break end
end
T.check(offer, 'a nearby ordinary business offer is available at an owned physical depot')
if not offer then T.done('Native freight at a physical depot'); return end
F.drive(c, a, location.destination(origin, 0, 51))
T.check(not c:takeJob(offer.id, 50, true), 'the original radius rejects a truck 51 m from the business even inside the yard')
T.eq(c.load, nil, 'an out-of-range attempt creates no cargo')
F.drive(c, a, location.destination(origin, 0, 49))
T.check(c:takeJob(offer.id, 50, true), 'the original acceptance works within 50 m of the business')
T.check(c.load and c.load.from == origin.id and c.load.to == destination.id, 'acceptance immediately loads the ordinary job')
if c.load then
  local count = c.profile.progression.jobsDone or 0
  T.check(c:manualSave(), 'native loaded cargo can be saved at a physical depot')
  T.eq(c.profile.load.id, c.load.id, 'save contains the accepted contract and cargo')
  T.check(not c:deliver(), 'the depot footprint does not allow delivery at the wrong stop')
  F.drive(c, a, destination)
  c.load.drivenKm = 50
  T.check(c:deliver(), 'delivery uses the ordinary destination interaction')
  T.eq(c.profile.progression.jobsDone, count + 1, 'ordinary delivery credits the job once')
  T.check(not c:deliver(), 'a completed delivery cannot be credited again')
end
local rural = { latitude = -19.57, longitude = 147.42 }
local ruralDestination = location.destination(rural, 40, 2000)
local depotFreight = require('earthFreight/depotFreight')
local customer = places.business('00000000000000000000000000000024', 'Rural Receiving Market',
  ruralDestination.latitude, ruralDestination.longitude, 'warehouse')
local ruralAdapter = F.adapter(rural)
local signs = {}
function ruralAdapter:watchEntranceFrame() return function() end end
function ruralAdapter:depotFrame(point, height) return point.latitude, point.longitude, height end
function ruralAdapter:depotHeading(_, heading) return heading end
function ruralAdapter:depotTerrainReady() return false end
local ruralCareer = F.controller({ adapter = ruralAdapter, base = rural, freightScene = {
  signSite = function() end,
  showSign = function(site)
    signs[#signs + 1] = site
    return { delete = function() end }
  end,
}, freightCatalog = F.freightCatalog({ [places.tileKey(customer.latitude, customer.longitude)] = line(customer) }) })
F.advance(ruralCareer, 3)
T.eq(ruralCareer:here(), nil, 'the rural fixture has no town pickup')
ruralCareer.property = F.copy(rural)
ruralCareer.property.paid = 200000
ruralCareer.property.depot = F.copy(c.property.depot)
ruralCareer.trailer = { model = 'dryvan', config = '/vehicles/dryvan/base.pc', name = 'Dry van', paid = 8000, stored = true }
T.check(ruralCareer:spawnTrailer(), 'the freight rig has an owned cargo trailer')
ruralCareer:couplerChanged(ruralCareer.ownedParts.id, ruralCareer.trailerOut.id, true)
local stop = depotFreight.stop(ruralCareer.property)
F.drive(ruralCareer, ruralAdapter, location.destination(stop, 180, 51))
local approach = ruralCareer:view()
T.eq(approach.freightCompass.id, stop.id, 'the rural owned pickup is automatically discovered')
T.eq(approach.freightCompass.radiusMetres, 50, 'compass sends the acceptance radius')
T.check(not approach.freightCompass.inZone, 'the compass remains outside at 51 m')
T.check(#signs > 0 and signs[1].pos.z == ruralCareer.property.depot.height, 'the physical pickup flag uses the depot deck')
local depotOffer
for _, fellow in ipairs(ruralCareer.freight:origins()) do if fellow.id == stop.id then stop = fellow end end
for _, job in ipairs(ruralCareer:board(stop)) do if job.to == customer.id then depotOffer = job; break end end
T.check(depotOffer and not ruralCareer:takeJob(depotOffer.id, 50, true), 'there is no yard-wide acceptance')
F.drive(ruralCareer, ruralAdapter, location.destination(stop, 180, 49))
local board = ruralCareer:view()
T.eq(board.town.id, stop.id, 'the marked pickup becomes the actual Dispatch board without a town')
T.check(board.town.pickup.inZone and board.freightCompass.inZone, 'compass and board agree on arrival')
local loaded = depotOffer and ruralCareer:takeJob(depotOffer.id, 50)
T.check(loaded, 'the regular action accepts from the owned depot: ' .. tostring(ruralCareer.tradeFeedback))
T.check(ruralCareer.load and ruralCareer.load.from == stop.id, 'normal acceptance loads cargo immediately')
if ruralCareer.load then
  F.drive(ruralCareer, ruralAdapter, customer)
  ruralCareer.load.drivenKm = 50
  T.check(ruralCareer:deliver(), 'the restored depot offer uses the ordinary delivery flow')
end
T.eq(places.economicTown(stop), nil, 'the private point does not create a new town economy')
T.done('Native freight at a physical depot')
