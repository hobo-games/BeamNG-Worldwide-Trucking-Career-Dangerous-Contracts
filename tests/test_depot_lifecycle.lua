local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
local location = require('earthFreight/location')
local layout = require('earthFreight/depotLayout')
local scene = require('earthFreight/depotScene')
local placement = require('earthFreight/depotPlacement')
local forestSite = require('earthFreight/depotSite')
local design = layout.design('classic')

local anchor = { latitude = -19.248, longitude = 146.773 }
local earth = { anchor = {}, anchorId = 41 }
local wakes = 0
local forest = { hiders = {}, refreshNear = function() end, refresh = function(group)
  if group == 'earthFreightDepotWake' then wakes = wakes + 1 end
end }
local function xy(p)
  local heading = math.rad(location.bearing(anchor, p) or 0)
  local distance = location.distance(anchor, p)
  return math.sin(heading) * distance, math.cos(heading) * distance
end
local adapter = { noTerrain = false, vegetation = true }
function adapter:depotSite() return forestSite.new(function() return forest, earth end) end
function adapter:depotFrame(p, altitude) local x,y=xy(p); return x,y,altitude or 17 end
function adapter:depotHeading(_, heading) return heading end
function adapter:depotTerrainReady() return not self.noTerrain end
function adapter:depotGround() return 15 end
function adapter:depotRoads() return self.roads or {} end
function adapter:entrancePoint(lat, lon) return xy({ latitude = lat, longitude = lon }) end
function adapter:depotSurface(x, y)
  if self.obstacle then return 15, 21 end
  if self.vegetation and not (forest.suppress and forest.suppress('palm', x, y)) then return 15, 21 end
  return 15, 15
end
function adapter:depotVehicles() return self.vehicles or {} end
function adapter:freightFootprints(_, cb)
  cb({ buildings = self.buildings or {} })
  return true
end
function adapter:depotAnchor(x, y, z)
  return location.destination(anchor, math.deg(math.atan2(x, y)), math.sqrt(x*x + y*y)), z
end
function adapter:depotSupport() return not self.noSupport end

local created, removed = 0, 0
scene.spawn = function()
  created = created + 1
  return { solid = {} }
end
scene.remove = function(mesh) if mesh then removed = removed + 1 end end
scene.ghost = function() return {} end
scene.draw = function() end
scene.drawMarkings = function() end

local d = placement.new(adapter)
anchor.valid = true
d:aim(anchor, 20, design)
T.check(d:adjust('fix', anchor), 'fix the site before confirming')
d:check(1, anchor, true)
T.eq(d.preview.state, 'clearance', 'a site with raw scenery collision is provisional')
T.eq(forest.suppress, nil, 'moving and fixed previews leave forest alone')
T.eq(d:build(1, anchor), nil, 'confirmation begins reversible clearance without exposing a purchase')
T.check(forest.suppress and wakes > 0, 'confirmation wakes the affected Earth forest pass')
d:cancel()
T.eq(forest.suppress, nil, 'cancelling an active clearance restores the world')
T.eq(created, 0, 'cancelling adds no scene collider')

d:aim(anchor, 20, design)
d:adjust('fix', anchor)
d:build(2, anchor)
adapter.obstacle = true
d:update(12, anchor)
T.check(d.preview.state == 'invalid' and forest.suppress == nil, 'persistent collision aborts clearance and restores scenery')
T.eq(created, 0, 'protected obstruction never receives a slab')
d:cancel()
adapter.obstacle = false

d:aim(anchor, 20, design)
d:adjust('fix', anchor)
local x, y = xy(d.preview.point)
adapter.roads = { a = { pos = {x=x-170,y=y,z=15}, radius=4, links={b={}} },
  b = { pos = {x=x+170,y=y,z=15}, radius=4, links={a={}} } }
d:check(13, anchor, true)
T.check(d.preview.status:find('obstruct an existing road'), 'road check runs before provisional clearance')
T.eq(forest.suppress, nil, 'road validation never suppresses infrastructure')
adapter.roads = nil
local building = {}
for _, p in ipairs({{-3,0},{3,0},{3,3},{-3,3}}) do
  local q = adapter:depotAnchor(x+p[1], y+p[2], 15)
  building[#building+1] = {q.latitude, q.longitude}
end
adapter.buildings = { { outline = building } }
d.preview.lookupDone = nil
d:check(13.2, anchor, true)
T.check(d.preview.status:find('mapped building'), 'unclassified Earth buildings remain protected')
T.eq(forest.suppress, nil, 'building validation never suppresses structures')
d:cancel()
adapter.buildings = nil

d:aim(anchor, 20, design)
d:adjust('fix', anchor)
d:build(15, anchor)
d:update(15.7, anchor)
T.eq(d.preview.state, 'valid', 'raw collision is rechecked after reversible clearing')
local point, data, mesh, frame = d:build(15.8, anchor)
T.check(mesh and not data.connection, 'constructs four terrain ramps after validation')
point.depot = data
d:use(point, mesh, frame)
T.eq(d:diagnostics(point).siteClearance, 'active', 'ownership retains the clearance region')
d:clear()
T.check(forest.suppress == nil, 'clearing a career restores the Earth callback')

for _, heading in ipairs({0, 90, 180, 270}) do
  local player = location.destination(point, heading, 470)
  player.valid = true
  local cold = placement.new(adapter)
  local count = created
  adapter.noTerrain = true
  cold:update(20, player, point)
  T.eq(cold.state, 'waiting_for_collision_terrain', 'missing terrain waits without constructing')
  adapter.noTerrain, adapter.noSupport = false, true
  cold:update(21, player, point)
  T.eq(created, count+1, 'cold reconstruction works from heading ' .. heading)
  T.eq(cold:diagnostics(point).state, 'checking_collision', 'new mesh is not treated as supported')
  cold:update(25, player, point)
  T.eq(cold.state, 'retrying_collision', 'unsupported unoccupied mesh enters retry')
  adapter.noSupport = false
  cold:update(28, player, point)
  cold:update(29, player, point)
  T.check(cold.verified and created == count+2, 'retry succeeds without duplicates')
  cold:clear()
end

T.done('Depot construction, clearance leases and directional reconstruction')
