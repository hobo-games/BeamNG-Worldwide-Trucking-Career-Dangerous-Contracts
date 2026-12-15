local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
local F = require('fixtures')
local layout = require('earthFreight/depotLayout')
local scene = require('earthFreight/depotScene')
local location = require('earthFreight/location')
local home = require('earthFreight/home')
local fleet = require('earthFreight/fleet')

local count = fleet.BOUGHT_SLOTS * home.CORP_MAX
local bays = layout.parking(count)
T.eq(#bays, 20, 'one marked bay for each possible team vehicle')
T.eq(bays[1].id, 'W-01', 'stable west bay ID')
T.eq(bays[20].id, 'E-10', 'stable east bay ID')
T.eq(bays[1].length, 28, 'full-length bay')
T.eq(bays[2].heading, 270, 'east row faces the centre')
T.check(bays[1].x + bays[1].length / 2 < -layout.WAREHOUSE_HALF_WIDTH - 28, 'both rows leave room to manoeuvre')
local f = layout.frame(200, 300, 10, 90)
local x, y = layout.world(f, 0, 10)
T.near(x, 210, 0.001, 'north axis rotates to east')
T.near(y, 300, 0.001, 'rotation preserves origin')
local px, py = layout.localPoint(f, x, y)
T.near(px, 0, 0.001, 'frame round trips x')
T.near(py, 10, 0.001, 'frame round trips y')

local function flat() return 15, 15 end
local z, toes = layout.grade(count, flat)
T.near(z, 15.20, 0.001, 'level slab clears terrain')
T.near(z + layout.rampZ(toes[1], 0, 1), 14.975, 0.001, 'the driveway toe enters the ground')
T.near(layout.rampZ(toes[2], 0, 0), 0, 0.001, 'driveway meets slab without a step')
local grade, ends = layout.grade(count, function(_, y)
  local h = 15 + 0.012 * y
  return h, h
end)
T.check(grade and ends and ends[1][3] < ends[2][3], 'sloping site gets two independently fitted ramps')
local _, steep = layout.grade(count, function(_, y) return y / 9, y / 9 end)
T.check(steep:find('uneven'), 'steep slab terrain is rejected')
local _, missing = layout.grade(count, function() return 15 end)
T.check(missing:find('collision terrain'), 'a terrain-height answer without collision cannot pass')
local _, block = layout.grade(count, function(x, y) return 15, x < -70 and y < -70 and 22 or 15 end)
T.check(block:find('Static collision above the ground'), 'obstruction in a far slab corner is checked')
local _, lip = layout.grade(count, function(x, y)
  local h = math.abs(y) > 80 and y < 0 and math.abs(x - 3) < 0.1 and 16 or 15
  return h, h
end)
T.check(lip:find('through'), 'a ridge between driveway sections rejects placement')
local quads = scene.geometry(count, toes)
T.check(#quads[4] > count * 3 + 1, 'bay outlines, identifiers and the warehouse divider are built')
T.check(#quads[1] > 100, 'two segmented ramps share the solid concrete mesh')

local _, gap = layout.grade(count, function(_, y)
  local h = y > 90 and y < 100 and -5 or 15
  return h, h
end)
T.check(gap:find('drop'), 'a hollow beyond the slab cannot leave a driveway suspended')

-- Run the actual mesh assembly with the engine boundary stubbed. The engine still has to cook the result live.
local methods = {}
function vec3(x, y, z) return setmetatable({ x = x, y = y, z = z }, { __index = methods }) end
function methods:cross(v) return vec3(self.y * v.z - self.z * v.y, self.z * v.x - self.x * v.z, self.x * v.y - self.y * v.x) end
function methods:normalized()
  local n = math.sqrt(self.x ^ 2 + self.y ^ 2 + self.z ^ 2)
  return vec3(self.x / n, self.y / n, self.z / n)
end
local objects, collisionReloads, dae = 0, 0
scenetree = { findObject = function() end, MissionGroup = { add = function() end } }
be = { reloadCollision = function() collisionReloads = collisionReloads + 1 end }
local stone='/assets/materials/tileable/brick/stone_brick_irregular/t_stone_brick_irregular_b.color.dds'
FS = { fileExists = function(_,path) return path==stone or dae ~= nil end }
function writeFile(_, doc) dae = doc; return true end
function quatFromDir() return { x = 0, y = 0, z = 0, w = 1 } end
local function mockObject(class)
  local fields = {}
  return { obj = {}, setField = function(_, key, _, value) fields[key] = value end, setPosRot = function() end,
    setScale=function(self,v) self.scale=v end, getField = function(_, key) return fields[key] end, getClassName = function() return class end,
    registerObject = function(self, name) self.name = name; objects = objects + 1 end,
    getName = function(self) return self.name end,
    createMesh = function(self, lods) self.lods = lods end,
    setPosition = function(self, position) self.position = position end, delete = function(self) self.deleted = true end }
end
createObject = mockObject
local assembled = scene.spawn(f, quads)
T.check(assembled and #assembled.solid.lods == 1 and #assembled.solid.lods[1] == 6, 'asphalt, concrete, walls, stone, roof and fence share one collider')
T.eq(assembled.paint:getField('collisionType'), 'None', 'paint object disables collision')
T.eq(assembled.paint:getField('decalType'), 'None', 'paint cannot receive physical decal contacts')
T.check(dae and not dae:find('Collision', 1, true), 'paint source has no collision mesh')
T.eq(objects, 9, 'seven materials and two scene objects registered')
local retaining=assembled.solid.lods[1][6]
T.eq(retaining.material,'earthFreightDepot_retaining','native stone wall available')
T.near(retaining.uvs[2].u-retaining.uvs[1].u,2*layout.HALF_WIDTH/4,0.001,'wall repeats every four metres')
T.near(retaining.uvs[2].v-retaining.uvs[3].v,layout.DEPTH/4,0.001,'wall height independent of length')
T.eq(collisionReloads, 1, 'collision is rebuilt after placing the scene mesh')
local floor = assembled.solid.lods[1][4]
T.eq(floor.faces[1].v, 0, 'indices are zero-based')
T.eq(floor.faces[2].v, 2, 'floor triangles are clockwise in the engine')
T.eq(floor.normals[1].z, 1, 'floor normal points up')
T.eq(assembled.solid.position.z, f.z, 'mesh uses the saved slab elevation')
T.eq(scene.describe(assembled)[2].class, 'TSStatic', 'diagnostics identify the paint object')
scene.remove(assembled)
T.check(assembled.solid.deleted and assembled.paint.deleted and collisionReloads == 2, 'mesh removal refreshes collision')
do
  local obj=require('earthFreight/depotObjects')
  local list=obj.pump(f,{x=0,y=0,heading=90})
  T.check(list and #list==11,'complete covered pair')
  T.check(list[1]:getField('collisionType')=='Collision Mesh' and list[2]:getField('collisionType')=='None','solid pump and overlay')
  obj.removeStation({station=list})
  for _,o in ipairs(list) do T.check(o.deleted,'station cleanup') end
end
be, scenetree, vec3, createObject, FS, writeFile, quatFromDir = nil, nil, nil, nil, nil, nil, nil

local a = F.adapter()
local reference = F.copy(a.pose)
local latScale, lonScale = 111195, 92350
a.shift = 0
function a:entrancePoint(lat, lon)
  return (lon - reference.longitude) * lonScale + self.shift, (lat - reference.latitude) * latScale
end
function a:depotFrame(p, height)
  local x, y = self:entrancePoint(p.latitude, p.longitude)
  return x, y, height or 15
end
function a:depotHeading(_, heading) return heading end
function a:depotAnchor(x, y, h)
  return { latitude = reference.latitude + y / latScale, longitude = reference.longitude + (x - self.shift) / lonScale }, h
end
function a:roadSearchRadius() return self.unloaded and 20 or 3500 end
function a:depotGround() return 15 end
function a:depotSurface(x, y) return flat(x, y) end
function a:depotVehicles() return self.vehicles or {} end
function a:depotSupport() return not self.noSupport end
function a:depotSafeApproach() return self.noApproach ~= true end
function a:depotRoads() return self.roads or { far = { pos = { x = 1000, y = 0 } } } end
function a:freightFootprints(point, cb) self.answer = cb; return self.lookupEnabled end

local built, removed, drawn = 0, 0, 0
scene.ghost = function(frame, groups) return { frame = frame, groups = groups } end
scene.draw = function() drawn = drawn + 1 end
scene.spawn = function(frame, groups)
  if a.buildFails then return nil, 'engine failure' end
  if not (groups.design and groups.design.socketOnly) then built = built + 1 end
  return { frame = frame, groups = groups, id = built, solid = mockObject('ProceduralMesh') }
end
scene.remove = function(mesh) if mesh then removed = removed + 1 end end

do
  local p=F.controller({adapter=a})
  p:tick(0.1); p:tick(0.6); p:tick(0.6)
  p.profile.progression.balance=home.PRICE+110000
  T.check(p:claimHome(),'base before standalone facility')
  T.check(not p:depotCommand('pump') and not p:depotCommand('socket'),'standalone purchase disabled')
  T.eq(p.profile.progression.balance,110000,'no charge without depot')
  p:endMission()
end

built,removed,drawn=0,0,0
local c, io, _, garage = F.controller({ adapter = a })
function garage:onFoot() return self.walking end
c:tick(0.1); c:tick(0.6); c:tick(0.6)
c.profile.progression.balance = 2800000
c.profile.progression.balance = 2800000 + home.PRICE
T.check(c:claimHome(), 'original base purchase')
T.check(c.property and not c.property.depot and not c.depot.preview,'base is independent')
T.check(c:depotCommand('start'),'begin separate placement')
T.eq(c.profile.progression.balance, 2800000, 'nothing charged when preview opens')
T.eq(c.depotSite,nil,'no depot before confirmation')
T.eq(c.depot.preview.design.id, 'classic', 'Classic Compound is the default')
T.check(c:depotCommand('layout:truckstop'), 'a live preview can switch layouts')
T.eq(c:view().home.physical.preview.layout, 'truckstop', 'HUD reports the selected layout')
T.check(c:depotCommand('layout:classic'), 'switching back invalidates the preview again')
T.check(not c:depotCommand('confirm'), 'free placement cannot buy a depot')
local initial = c.depot.preview.point
c.depot:update(c.clock, { valid = true, latitude = reference.latitude, longitude = reference.longitude, cameraHeading = 90 })
T.check(location.distance(initial, c.depot.preview.point) > 100, 'the ghost follows the camera in free placement')
T.eq(c.depot.preview.heading, 0, 'camera heading does not rotate the depot')
local displayed = c.depot.preview.point
T.check(c:depotCommand('fix'), 'the site can be fixed')
T.eq(c.depot.preview.point, displayed, 'lock retains the displayed position despite the controller sample')
local fixed = c.depot.preview.point
c.depot:update(c.clock, { valid = true, latitude = reference.latitude, longitude = reference.longitude, cameraHeading = 90 })
T.eq(c.depot.preview.point, fixed, 'the site stays fixed as the camera turns')
T.check(c:depotCommand('resume') and not c.depot.preview.fixed, 'free placement can resume')
T.check(c:depotCommand('fix'), 'fix again for the site checks')
c.depot.preview.lookupDone = nil
a.unloaded = true
c:tick(0.5)
T.check(c:view().home.physical.preview.statusDetail:find('terrain'), 'partial collision tile is detected')
a.unloaded = false
a.lookupEnabled = true
c.depot.preview.lookupDone = nil
c.depot:check(c.clock, c.lastSample, true)
c:tick(1)
T.eq(c:view().home.physical.preview.state, 'pending', 'waiting for streamed footprint response')
local outline = {}
local siteX, siteY = a:depotFrame(c.depot.preview.point)
for _, v in ipairs({ {-1, -2}, {1, -2}, {1, 2}, {-1, 2} }) do
  local p = a:depotAnchor(siteX + v[1], siteY + v[2], 15)
  outline[#outline + 1] = { p.latitude, p.longitude }
end
a.answer({ buildings = { { outline = outline } }, complete = true })
c:tick(1)
T.check(c:view().home.physical.preview.statusDetail:find('mapped building'), 'small mapped building is caught between samples')
T.check(not c:depotCommand('confirm'), 'confirm rejects building overlap')
T.eq(built, 0, 'ghost and failed confirmation add no solid collision')

a.lookupEnabled = false
T.check(c:depotCommand('resume'), 'reposition in front of the player')
T.check(c:depotCommand('turnRightLarge'), 'rotate from the HUD')
T.eq(c.depot.preview.heading, 15, 'rotation is in 15 degree steps')
T.check(c:depotCommand('fix'), 'fine movement requires a fixed site')
local old = c.depot.preview.point
T.check(c:depotCommand('right'), 'fine movement is available')
T.near(location.distance(old, c.depot.preview.point), 1, 0.01, 'fine movement travels one metre')
a.roads = { a = { pos = { x = -200, y = 120 }, links = { b = {} } },
  b = { pos = { x = 200, y = 120 }, links = { a = {} } } }
c:tick(2.1)
T.check(c:view().home.physical.preview.statusDetail:find('obstruct an existing road'), 'crossing segment detected even when both nodes are outside')
T.check(c:depotCommand('cancel'), 'preview can be cancelled')
T.eq(c.depot.preview, nil, 'cancel clears the ghost')
T.eq(c.profile.progression.balance, 2800000, 'cancel does not charge')

a.roads = nil
garage.walking = true
c:tick(0.1)
T.check(c:depotCommand('start'), 'can place while on foot near the owned vehicle')
T.check(c:depotCommand('fix'), 'fix a site while on foot')
local _, centreY = a:entrancePoint(c.depot.preview.point.latitude, c.depot.preview.point.longitude)
local roadY = centreY + c.depot.preview.design.length / 2 + layout.RAMP_LENGTH + 41
a.roads = {
  r1 = { pos = { x = -100, y = roadY, z = 15 }, radius = 4, links = { r2 = {} } },
  r2 = { pos = { x = 100, y = roadY, z = 15 }, radius = 4, links = { r1 = {} } },
}
c:tick(0.1)
T.check(c:view().home.physical.preview.canConfirm and drawn > 0, 'valid preview is drawn and enables confirmation')
a.buildFails = true
T.check(not c:depotCommand('confirm'), 'failed engine spawn leaves purchase uncommitted')
T.eq(c.profile.progression.balance, 2800000, 'failed spawn does not charge')
a.buildFails = nil
a.noSupport = true
T.check(not c:depotCommand('confirm'), 'registered construction waits for foundation collision')
T.eq(c.profile.progression.balance, 2800000, 'a staged foundation has not charged the buyer')
a.noSupport = false
T.check(c:depotCommand('confirm'), 'confirmation creates solid depot')
T.eq(c.profile.progression.balance, 2800000 - count * require("earthFreight/infrastructureConfig").bayValue, 'separate price spent once')
T.eq(c.depotSite.depot.bays, count, 'independent facility')
T.eq(c.depotSite.depot.layout, 'classic', 'placement saves the selected layout')
T.eq(c.depotSite.depot.connection, nil, 'nearby roads have no new generated connection')
T.check(not c:depotCommand('roadMode'), 'the removed road mode has no action')
T.eq(c.depot.preview, nil, 'solid depot replaces ghost')
T.check(not c:depotCommand('confirm'), 'duplicate confirmation cannot spawn again')
T.eq(built, 1, 'only one mesh was created')
T.check(c:homeDestination().latitude == c.property.latitude, 'original yard retained')
do
  local before=c.profile.progression.balance
  c:tick(0.6)
  T.check(not c.depot.mesh.station,'no unpurchased station')
  local socket=layout.savedDesign(c.depotSite.depot).fuelSocket
  local px,py=layout.world(c.depot.frame,socket.x,socket.y)
  a.vehicles={{x=px,y=py}}
  T.check(not c:depotCommand('socket'),'occupied site')
  a.vehicles={}
  T.check(not c:depotCommand('socket') and c.profile.progression.balance==before,'missing assets no debit')
  local obj=require('earthFreight/depotObjects')
  local pump=obj.pump
  obj.pump=function(_,s) return require('earthFreight/depotStation').parts(s) end
  T.check(c:depotCommand('socket'),'install on owned depot')
  obj.pump=pump
  T.eq(c.stock.diesel,500000,'paid upgrade includes 500 L diesel')
  T.eq(c.stock.gasoline,500000,'paid upgrade includes 500 L gasoline')
  c.stock.gasoline=101
  T.check(not c:depotCommand('socket'),'one upgrade only')
  T.eq(c.profile.progression.balance,before-100000,'upgrade price')
  T.eq(c.stock.gasoline,101,'second request grants nothing')
  c.stock.diesel=17700000
  T.check(c:depotCommand('navigate'),'approach navigation')
  T.check(location.distance(c:navigationJob().job.dropoff,c.depotSite)>100,'approach differs from centre')
end

garage.walking = false
c:tick(0.1); c:tick(0.6); c:tick(0.6)
a.pose = F.copy(c.depotSite)
c:tick(0.1)
T.check(c:manualSave(), 'native save accepts an inside-depot location')
a.noSupport = true
local restored = F.controller({ io = io, adapter = a })
do
  local x, y = a:entrancePoint(a.pose.latitude, a.pose.longitude)
  a.vehicles = { { x = x, y = y, z = 15 } }
end
restored:tick(0.1); restored:tick(0.6)
T.check(restored.depotResume and not restored.arrived and not restored.vehicleProvided, 'resume never releases the truck on bare terrain')
T.eq(restored.stock.gasoline,101,'no refill on reload')
T.eq(restored.stock.diesel,17700000,'socket inventory survives reload')
T.eq(built, 1, 'no slab inserted through the parked rig')
T.eq(restored:depotDiagnostics().state, 'vehicle_in_unbuilt_footprint', 'diagnostics identify the occupancy gate')
T.check(#a.teleports > 0 and location.distance(a.teleports[#a.teleports], restored.depotSite) > 175,
  'a manual drop on the old inside position requests the depot approach')
a.vehicles = nil
a.pose = F.copy(restored.startupTarget)
a.unloaded = true
restored:tick(0.6)
T.eq(restored:depotDiagnostics().state, 'waiting_for_collision_terrain', 'delayed terrain defers reconstruction')
T.check(not restored.arrived, 'waiting terrain holds the career load at the exterior approach')
a.unloaded, a.buildFails = false, true
restored:tick(0.6)
T.eq(restored:depotDiagnostics().state, 'construction_failed', 'failed reconstruction explains the retry')
a.buildFails = false
restored:tick(3.1)
T.check(not restored.arrived and not restored.vehicleProvided, 'registered mesh still waits for supporting collision')
a.noSupport = false
restored:tick(0.6); restored:tick(0.1)
T.check(restored.arrived and restored.vehicleProvided, 'resume releases the saved truck only after exterior and slab checks')
local depotDiagnostic = restored:depotDiagnostics()
T.check(depotDiagnostic.foundationCollisionReady, 'diagnostics report verified slab collision')
T.check(depotDiagnostic.layoutVersion == 3 and depotDiagnostic.footprint.width == 166
  and depotDiagnostic.footprint.original.width == 232 and #depotDiagnostic.footprint.localRectangles == 5,
  'live diagnostics distinguish the compact footprint, legacy size and ramp interaction zone')
T.check(restored.property and restored.depotSite.depot and restored.depotSite.depot.toes[1][1] ~= nil, 'slab and ramps survive disk save/reload')
T.eq(restored.depotSite.depot.layout, 'classic', 'layout survives career reload')
T.eq(built, 2, 'nearby saved depot spawns once')
restored:tick(1)
T.eq(built, 2, 'unchanged frame does not duplicate a depot')
a.shift = 500
restored:tick(0.1)
T.eq(built, 3, 'world rebase restores mesh at converted coordinates')
T.eq(removed, 1, 'rebase removes the old mesh')
a.noSupport=true
restored:tick(2.1)
T.check(not restored.depot.verified,'same frame support loss revokes readiness')
a.noSupport=false
restored:tick(0.6)
T.check(restored.depot.verified,'support recovers without duplicate')
local yard, oldBase = restored.property, restored.depotSite
restored:tick(0.6); restored:tick(0.6)
restored.lastSample.cameraHeading = location.bearing(oldBase, a.pose)
local cash = restored.profile.progression.balance
local oldCircle = restored:baseCircle()
T.check(not restored:depotCommand('start'), 'an established base cannot start a new placement')
T.check(not restored:depotCommand('confirm'), 'an established base cannot confirm a replacement')
T.eq(restored.property, yard, 'placement leaves the same property record')
local circle = restored:baseCircle()
T.eq(circle.latitude, oldCircle.latitude, 'territory latitude is fixed')
T.eq(circle.longitude, oldCircle.longitude, 'territory longitude is fixed')
T.eq(circle.radiusKm, oldCircle.radiusKm, 'terrain placement cannot change territory radius')
T.eq(restored.profile.progression.balance, cash, 'rejected placement leaves balance unchanged')
T.check(not restored:newGame(), 'starting over first asks for confirmation')
T.eq(removed, 1, 'arming New game keeps the old scene')
T.check(restored:newGame(), 'confirm New game with a depot placed')
T.eq(removed, 2, 'starting a new game clears the complete facility')
T.eq(restored.property, nil, 'the new career has no old depot record')
c:endMission()
T.eq(removed, 3, 'mission end removes the last mesh')
do
  local runtime=require('earthFreight/depotPlacement').new(a)
  local function step(time,m)
    local sample=location.destination(oldBase,0,m)
    sample.valid=true
    runtime:update(time,sample,oldBase)
  end
  local distant=scene.distant
  scene.distant=function() return {delete=function() end} end
  for i=1,2 do
    a.unloaded=true
    step(i*10,950)
    T.check(runtime.far and not runtime.verified and runtime.stream.visual>600,'visual ahead of terrain')
    a.unloaded=false
    step(i*10+1,400)
    T.check(not runtime.far and runtime.verified,'collision replaces proxy')
    runtime.mesh.solid=nil
    step(i*10+2,350)
    T.check(runtime.verified and runtime.mesh.solid,'lost reference recovered')
    step(i*10+3,2200)
    T.check(not runtime.mesh and not runtime.far,'stream out')
  end
  scene.distant=distant
end

-- A server can keep retrying collision forever. A loaded hillside can also
-- fail the wide approach survey even after Earth has landed the vehicle.
do
  for _, failure in ipairs({'slab', 'slope', 'terrain'}) do
    local adapter = F.adapter()
    adapter.depotFrame = a.depotFrame
    function adapter:depotSafeApproach()
      if failure ~= 'terrain' then return failure == 'slab' end
    end
    local reload = F.controller({adapter = adapter})
    reload.mode, reload.state, reload.depotSite = 'resume', 'READY', F.copy(oldBase)
    reload.depotSite.depot.height = failure == 'slab' and 15.2 or 24
    reload.startupTarget = F.copy(oldBase)
    reload.profile = { resume = F.copy(oldBase), vehicle = {config = {model = 'pickup', parts = {}}} }
    reload:prepareDepotResume()
    reload.depot.verified = failure ~= 'slab'
    local point = adapter:sample()
    point.latitude, point.longitude = reload.startupTarget.latitude, reload.startupTarget.longitude
    point.speed = 0
    reload:checkArrival(point)
    T.check(not reload.arrived and reload:saveProblem(), 'never save the stand-in during ' .. failure)
    reload.clock = reload.clock + 15
    reload:checkArrival(reload.profile.resume)
    T.check(not reload.arrived, 'timeout cannot release a truck in the footprint')
    point.speed = 4
    reload:checkArrival(point)
    T.check(not reload.arrived, 'do not replace a moving vehicle after timeout')
    point.speed = 0
    reload:checkArrival(point)
    reload:provideVehicle()
    T.check(reload.arrived and #reload.garage.spawns == 1, 'bounded exterior spawn after ' .. failure)
    T.check(reload:saveProblem(), 'save blocked until the saved vehicle is recognised')
    T.eq(#adapter.teleports, 0, 'no teleport loop')
    reload:vehicleSpawned(1)
    reload:watchParts()
    reload:watchHomeRig()
    T.check(not reload.insideDepotRigHold and reload:carArrived(), 'owned vehicle recognised')
  end

  local adapter = F.adapter()
  adapter.depotFrame = a.depotFrame
  local retry = F.controller({adapter = adapter})
  retry.mode, retry.state, retry.depotSite = 'resume', 'READY', oldBase
  retry.profile = {resume = F.copy(oldBase), vehicle = {config = {model = 'pickup', parts = {}}}}
  retry.startupTarget = F.copy(oldBase)
  local approaches = layout.resumeApproaches
  layout.resumeApproaches = function() return {{point = {}}, {point = oldBase}} end
  retry:prepareDepotResume()
  layout.resumeApproaches = approaches
  T.check(layout.distanceToFootprint(oldBase, retry.startupTarget) >= 42, 'invalid choices use an exterior target')
  retry.depot.verified = true
  retry.garage.accepts = false
  retry:checkArrival(retry.startupTarget)
  retry:provideVehicle()
  retry.ownedParts = { id = 1, model = 'pickup' }
  retry:watchHomeRig()
  T.check(retry.insideDepotRigHold and retry:saveProblem(), 'failed spawn cannot save a matching stand-in')
  for _, site in ipairs({false, oldBase}) do
    retry.depotSite = site
    retry.startupTarget = location.destination(oldBase, 0, 500)
    retry:prepareDepotResume()
    T.check(not retry.depotResume, 'normal resume for outside or no depot')
  end
end

local exact = F.controller({ adapter = a })
exact.mode, exact.property, exact.depotSite = 'resume', yard, oldBase
exact.startupTarget = F.copy(oldBase)
exact.profile = { resume = F.copy(oldBase) }
exact.profile.resume.heading, exact.profile.resume.rigLength, exact.profile.resume.rigWidth = 35, 47, 3.2
local sx, sy, sz = a:depotFrame(oldBase, oldBase.depot.height)
exact.depot.frame = layout.frame(sx, sy, sz, oldBase.depot.heading)
exact.depot.verified = true
function a:depotHomePad(frame, pad)
  self.checkedLength = pad.length
  return frame.z + 0.8
end
function a:depotRestoreVehicle(point, z)
  self.exactRequest = { point = point, z = z }
  return true
end
exact:prepareDepotResume()
T.eq(exact.depotResume.mode, 'staging', 'inside save stages outside until assembly collision is ready')
T.check(not exact:depotArrivalReady(exact.startupTarget), 'arrival waits for the approved assembly transform to settle')
T.near(a.exactRequest.z, sz + 0.8, 0.001, 'spawn uses the verified assembly deck height')
T.eq(a.checkedLength, 47, 'assembly validation uses the measured saved rig length')
T.check(location.distance(a.exactRequest.point, oldBase) > 15, 'the spawn uses assembly rather than the arbitrary saved coordinates')
T.check(exact:depotArrivalReady(a.exactRequest.point), 'verified assembly pose starts rig restoration')
T.eq(exact:depotDiagnostics().resume.mode, 'restoring_rig', 'diagnostics show the coupling stage')
exact.ownedParts, exact.vehicleProvided = { id = 1 }, true
function exact:applyWeight(force) self.restoredWeight = force end
exact:watchHomeRig()
T.eq(exact:depotDiagnostics().resume.mode, 'home_ready', 'solo vehicle releases after the assembly check')
exact.profile.trailer = { stored = false }
exact.profile.train = { { model = 'dolly' }, { model = 'dryvan' } }
exact.startupTarget = F.copy(oldBase)
exact:prepareDepotResume()
exact:depotArrivalReady(exact.startupTarget)
T.check(exact:depotArrivalReady(a.exactRequest.point), 'known double rig also starts inside')
exact.trailerOut = { id = 5, hitched = true }
exact.train = { { t = { model = 'dolly' }, out = { id = 6, hitched = true } }, { t = { model = 'dryvan' }, out = { id = 7, hitched = false } } }
exact:watchHomeRig()
T.check(exact.insideDepotRigHold, 'last uncoupled trailer keeps the rig on hold')
exact.train[2].out.hitched = true
exact:watchHomeRig()
T.eq(exact:depotDiagnostics().resume.coupling, 'verified', 'all couplings release the active rig')
exact.trailer = { model = 'tanker', config = 'vehicles/tanker/empty.pc', stored = false }
exact.trailerOut = { id = 45, hitched = false }
exact.train, exact.trainComing, exact.profile.train = {}, nil, nil
exact.insideDepotRigHold = { held = 1, expectedLead = true, expectedTrain = 0 }
exact.load = { trailerUnits = 4 }
T.check(not exact:cancelHomeRig(), 'cancellation protects cargo assigned to a trailer')
T.check(exact.insideDepotRigHold and exact.trailerOut.id == 45, 'blocked cancellation preserves rig and ownership')
exact.load = nil
exact.trailerOut, exact.trailer.stored = nil, true
exact:homeRigEquipmentChanged('stored the disconnected trailer')
T.check(not exact.insideDepotRigHold, 'successful storage reconciles the saved rig hold')
local _, saveBlock = exact:saveProblem()
T.check(saveBlock ~= 'depot_rig_restoring', 'the obsolete restoration no longer blocks save')
exact.insideDepotRigHold = { expectedLead = true, expectedTrain = 0 }
exact.odometer.stopped = function() return true end
exact.onFoot = false
exact.trailer.stored = false
T.check(exact:cancelHomeRig(), 'unspawned empty equipment can be stored explicitly')
T.check(exact.trailer.stored and not exact.insideDepotRigHold, 'explicit cancellation keeps ownership and releases the hold')

exact.profile.resume.rigLength = nil
exact.startupTarget = F.copy(oldBase)
exact:prepareDepotResume()
T.eq(exact.depotResume.mode, 'exterior', 'old unmeasured coupled rigs use a safe exterior approach')
exact.profile.train = nil
exact.profile.trailer.parkingSize = { halfLength = 6.425, halfWidth = 1.4 }
exact.startupTarget = F.copy(oldBase)
exact:prepareDepotResume()
T.eq(exact.depotResume.mode, 'exterior',
  'a trailer measurement alone cannot establish an assembly envelope for the whole rig')

exact.profile.trailer, exact.profile.train = nil, nil
exact.startupTarget = F.copy(oldBase)
exact:prepareDepotResume()
T.eq(exact.depotResume.mode, 'staging', 'an older solo save can still stage at the assembly area')

local noWrite = restored
noWrite.state, noWrite.arrived, noWrite.onFoot = 'READY', true, false
local diskSave = noWrite.store.save
noWrite.store.save = function() return nil, 'write_failed' end
T.check(not noWrite:manualSave(), 'a write failure returns failure instead of reporting success')
T.eq(noWrite.manualSaveStatus.state, 'failed', 'manual save acknowledgement reports disk failure')
noWrite.store.save = diskSave
T.done('Physical depot placement and persistence')
