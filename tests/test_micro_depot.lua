local dir=arg[0]:match('^(.*)[/\\]') or '.'
local T=dofile(dir..'/testlib.lua')
local json=require('json')
local files={}
local ids={'micro','workshop','transport','warehouse','roadtrain','distribution','classic','industrial','fleet','logistics','truckstop'}
for _,id in ipairs(ids) do files[#files+1]=dir..'/../mod/earth_freight/gameplay/wwDepot/'..id..'.json' end
FS={findFiles=function() return files end}
function jsonReadFile(path)
  local f=assert(io.open(path))
  local s=f:read('*a')
  f:close()
  return json.decode(s)
end
local layout=require('earthFreight/depotLayout')
local clearance=require('earthFreight/depotClearance')
local scene=require('earthFreight/depotScene')
local placement=require('earthFreight/depotPlacement')
local objects=require('earthFreight/depotObjects')
local station=require('earthFreight/depotStation')
local camera=require('earthFreight/depotCamera')
local infra=require('earthFreight/infrastructure')
local geo=require('earthFreight/location')
local options=layout.options()
local function flat() return 10,10 end
local base={latitude=-27,longitude=153,radiusKm=2}
local buildings,roads={},{}
local adapter={planDepotAccess=true,depotSurface=flat,depotGround=flat,depotTerrainReady=function() return true end,
  depotVehicles=function() return {} end,depotRoads=function() return roads end,
  entrancePoint=function(_,x,y) return x,y end,
  freightFootprints=function(_,_,cb) cb({buildings=buildings}); return true end}
local function road(y)
  return {a={pos={x=-140,y=y,z=10},radius=4,links={b={}}},
          b={pos={x=140,y=y,z=10},radius=4,links={a={}}}}
end

local fleet=require('earthFreight/depotFleet')
T.eq(#options,6,'six layouts')
for i,opt in ipairs(options) do T.eq(opt.id,ids[i],'selection order') end
local d=assert(layout.design('micro',4))
local opt=options[1]
T.eq(opt.preview,'micro','matching preview')
T.eq(opt.price,300000,'two bays plus basic facilities')
T.eq(opt.capacity,2,'two slots')
T.check(opt.width*opt.length < options[2].width*options[2].length/4,'under one quarter of Compact')
local errors=clearance.validate(d,2)
T.eq(#errors,0,table.concat(errors,', '))
local bays=layout.parking(2,d)
local frame=layout.frame(135,-77,10.35,63)
for _,b in ipairs(bays) do
  local x,y=layout.world(frame,b.x,b.y)
  local u,v=layout.localPoint(frame,x,y)
  T.eq(fleet.findBay(bays,u,v,1.5,10,b.heading,{}).id,b.id,'rotated spawn matches bay')
  T.check(fleet.clean({id='tractor',bay=b.id,x=u,y=v,heading=b.heading}),'stored transform')
  T.eq(b.heading,180,'exit to south')
end
for _,o in ipairs(d.objects) do
  if o.z<6.5 then
    local w=o.heading%180==0 and o.width or o.length
    T.check(math.abs(o.x)-w/2>=5,'clear workshop aisle '..o.path)
  end
end
for _,p in pairs(d.freight) do
  local flag=clearance.envelope({x=p.x,y=p.y,width=1,length=1},'freight')
  for _,box in ipairs(clearance.occupied(d,2)) do T.check(not clearance.overlap(flag,box),'clear of '..box.label) end
end
local r=d.ramps[1]
local x,y,span=objects.panel(r,r.gate.travel)
local u,v=layout.world(layout.frame(x,y,0,r.heading),span,0)
T.check(math.max(math.abs(x),math.abs(u))<=d.width/2 and math.max(x,u)<=r.x-r.width/2-1,'gate retracts clear')
T.eq(#station.parts(d.fuelSocket),4,'pump, branding and two bollards')
local fuel=d.fuelSocket
local obstacles=clearance.occupied(d,2)
T.check(clearance.sweep({{0,-45},{0,8}},clearance.vehicles.semi,obstacles),'central access')
T.check(clearance.sweep({{fuel.approach.x,fuel.approach.y},{fuel.departure.x,fuel.departure.y}},clearance.vehicles.semi,obstacles),'fuel lane')
T.check(fuel.unload.x<fuel.unload.radius,'straight-in tanker in replenishment range')
local runtime=placement.new(adapter)
for _,connected in ipairs({true,false}) do
  roads=connected and road(-d.length/2-34) or {}
  local q={frame=layout.frame(0,0,10.35,0),design=d,bays=2,buildings={}}
  local f,toes=runtime:planReplacement(q,0)
  assert(f,toes)
  local plan=q.plan
  T.eq(#plan.ramps,1,'one driveway')
  T.eq(not plan.ramps[1].standard,connected,'automatic connection or off-road ramp')
  T.eq(#layout.fence(2,plan),5,'perimeter and single gate')
  local data=assert(layout.clean({version=4,layout=d.id,heading=63,height=f.z,bays=2,toes=toes,access=plan.access,depth=plan.depth,drivewayVersion=7}))
  local restored=layout.savedDesign(assert(layout.clean(data)))
  T.eq(restored.ramps[1].width,10,'saved driveway width')
  local g=scene.geometry(2,data.toes,restored,nil,q.shoulders)
  T.check(g.driveStart and #g[4]>6,'reconstructed scene and markings')
  T.near(layout.deckAt(frame,data,frame.x,frame.y,restored),10.35,0.001,'relocated foundation')
  local site={latitude=base.latitude,longitude=base.longitude,depot=data}
  T.check(require('earthFreight/depotFreight').stop(site).pickup,'freight stop resolves')
end
local target=geo.copy(base)
local cash,payments,saves=30000000,0,0
local c={adapter=adapter,clock=0,state='READY',arrived=true,property=base,storedCars={},
  diag={event=function() end},odometer={stopped=function() return true end},
  lastSample=geo.destination(base,180,250),baseCircle=function() return base end,
  canAfford=function(_,cost) return cash>=cost end,
  spend=function(_,cost) assert(cash>=cost); cash=cash-cost; payments=payments+1; return true end,
  saveNowOrSoon=function() saves=saves+1 end}
c.lastSample.valid=true
adapter.depotFrame=function(_,_,h) return 0,0,h or 10 end
adapter.depotHeading=function(_,_,h) return h end
adapter.depotAnchor=function(_,_,_,h) return target,h end
camera.close=function() end
camera.open=function(p) p.fixed=true; p.camera={}; return true end
scene.ghost=function() return {} end
scene.spawn=function(_,g) return {groups=g,yard=g} end
scene.exists=function() return true end
scene.remove=function(m) if m then m.removed=true end end
objects.pump=function(_,socket) return station.parts(socket) end
require('earthFreight/depotController').attach(c)
runtime=c.depot
local function command(s) return c:depotCommand(s) end
local function open(id)
  if c.depotSite then
    assert(command('replace:'..id))
    assert(command('approve:'..id),c.homeFeedback)
  else assert(command('start:'..id),c.homeFeedback) end
  local p=runtime.preview
  p.point=target
  runtime:check(c.clock,c.lastSample,true)
  return p
end
roads={}

local p=open('micro')
T.check(command('confirm') and cash==29700000 and payments==1,p.status)
T.eq(c.depotSite.depot.layout,'micro','purchased')
do
  local site = c.depotSite
  local saved = layout.geographicPoint(site, 1.6, -7.2)
  saved.heading, saved.rigLength, saved.rigWidth = (site.depot.heading-1.4)%360, 5.03, 2.3
  local test = {clock=0, mode='resume', state='READY', adapter=adapter, diag=c.diag,
    profile={resume=saved}, startupTarget=geo.copy(saved), depotSite=site}
  require('earthFreight/depotController').attach(test)
  test.depot.frame, test.depot.mesh = layout.frame(0,0,24,site.depot.heading), {}
  local originalHeight = site.depot.height
  site.depot.height = 24
  local requested
  function adapter:depotHomePad(f, pad) return f.z+0.8 end
  function adapter:depotRestoreVehicle(pose,z) requested={pose=pose,z=z}; return true end
  function adapter:depotSafeApproach() return false end
  test:prepareDepotResume()
  T.eq(test.depotResume.mode,'staging','measured solo Micro save can use the central aisle')
  T.check(not test:depotArrivalReady(test.startupTarget),'move only after local collision checks')
  T.near(requested.z,24.8,0.001,'driveway verification independent of elevated pad')
  T.near(geo.distance(saved,requested.pose),0,0.001,'original solo position')
  T.near(requested.pose.heading,saved.heading,0.001,'original solo heading')
  T.check(test:depotArrivalReady(requested.pose),'confirmed pose permits normal restoration')
  test.profile.trailer={stored=false}
  test.startupTarget=geo.copy(saved)
  test:prepareDepotResume()
  T.eq(test.depotResume.mode,'exterior','no Micro assembly lane for an attached rig')
  saved.rigLength=nil
  T.eq(#layout.microResumePads(site,saved),0,'unmeasured legacy solo stays outside')
  site.depot.height = originalHeight
  adapter.depotHomePad,adapter.depotRestoreVehicle,adapter.depotSafeApproach=nil,nil,nil
end
adapter.depotSupport=function() return true end
T.check(command('relocate') and runtime.preview.design.id=='micro','relocation retains the chosen layout')
command('cancel')
-- Move the target away from the previously streamed slab before enlarging.
target=geo.destination(base,0,500)
runtime.mesh,runtime.frame,runtime.spawned=nil,nil,nil
p=open('workshop')
T.check(command('confirm') and payments==2,p.status)
adapter.depotSurface=function() return 10,runtime.frame.z end
p=open('micro')
T.check(command('confirm') and payments==3 and cash==28800000,p.status)
T.eq(c.depotSite.depot.bays,2,'redeveloped')
runtime.verified=true
T.check(command('socket') and cash==28700000 and c.stock.socket,'standard $100,000 station upgrade')
local vehicles={}
local rig={depotSite=c.depotSite,adapter=adapter,depot={verified=true,frame=frame},garage={
  spawnDepotAsset=function(_,model,config,x,y,z,h)
    local id=#vehicles+1
    vehicles[id]={cx=x,cy=y,cz=z+2,heading=h,halfWidth=1.5,halfLength=10,halfHeight=2}
    return id
  end,
  exists=function(_,id) return vehicles[id]~=nil end,
  depotVehicleGeometry=function(_,id) return vehicles[id] end
}}
fleet.attach(rig)
for i,bay in ipairs(bays) do
  local unit={model='semi',config={},parking={id='truck'..i,bay=bay.id,x=bay.x,y=bay.y,heading=bay.heading}}
  T.eq(rig:depotRepresentation(unit,true),i,'spawn into '..bay.id)
  local v=vehicles[i]
  local x,y=layout.localPoint(frame,v.cx,v.cy)
  T.near(x,bay.x,0.001,'spawn x')
  T.near(y,bay.y,0.001,'spawn y')
  T.near(v.heading,243,0.001,'spawn heading')
  T.eq(rig:depotRepresentation(unit,true),i,'retrieve existing vehicle')
end
T.done('Micro Depot')
