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
local placed, removed, detached = 0, 0, 0
local scene = {}

function a:findFreightDepots(point, done) queried = done; return true end
function a:freightFootprints(point, done) footprints = done; return true end
function a:entranceFrame(point) return 0, 0, pos end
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

local c, _, _, garage = F.controller({ adapter = a, freightScene = scene })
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
reset()
F.advance(c, 1)
footprints({ complete = true, buildings = { {} } })
T.check(freightOffer().depot.door, 'resolved door changes the offer interaction')
T.check(not c:takeJob(job.id), 'outside the door radius the job cannot be collected')
pos.x = 10
T.check(c:takeJob(job.id), 'collecting from beside the door starts a job')
T.eq(c.load.from, town.id, 'settlement remains the job origin')
T.check(c:manualSave(), 'ordinary save schema accepts the active business job')
F.advance(c, 1)
T.eq(removed, 1, 'door cleaned up when the offer is collected')
c:endMission()
T.eq(detached, 1, 'Earth listeners detached at mission end')
T.done('Freight depots')
