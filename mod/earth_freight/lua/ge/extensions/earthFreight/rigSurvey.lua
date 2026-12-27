-- GE ↔ vehicle Lua bridge. One outstanding numbered survey per controller.
local C=require('earthFreight/policyConfig')
local M={}
local probe=[[
local status={}
local function damaged(name)
  return damageTracker and damageTracker.getDamage('engine',name)==true
end
status.hot=damaged('coolantOverheating') or damaged('oilOverheating')
for _,name in ipairs({'engineLockedUp','engineHydrolocked','headGasketDamaged','rodBearingsDamaged',
  'pistonRingsDamaged','cylinderWallsMelted','blockMelted','catastrophicOverrevDamage',
  'catastrophicOverTorqueDamage','mildOverrevDamage','mildOverTorqueDamage'}) do
  if damaged(name) then status.failure=name break end
end
if powertrain and powertrain.getDevices then
  for name,device in pairs(powertrain.getDevices() or {}) do
    if device.isBroken==true or (damageTracker and damageTracker.getDamage('powertrain',name)==true) then status.failure=tostring(name) break end
  end
end
local e=electrics.values
status.parking=e.parkingbrake
if beamstate then status.extra=beamstate.damageExt end
if obj.getDissipatedEnergy then status.energy=obj:getDissipatedEnergy() end
status.brake,status.throttle=e.brake,e.throttle
status.running,status.water,status.oil=e.engineRunning,e.watertemp,e.oiltemp
if controller and type(controller.isFrozen)=='boolean' then status.frozen=controller.isFrozen end
status.spin=(e.throttle or 0)>.5 and (e.brake or 0)<.05 and (e.parkingbrake or 0)<.05 and math.abs(e.wheelspeed or 0)>2
if status.hot and v.data.mainEngine and v.data.activeParts then
  status.noRadiator=(v.data.mainEngine.radiatorArea or 0)<=0
  for _,name in pairs(v.data.activeParts) do
    if tostring(name):find('radiator',1,true) then status.noRadiator=false end
  end
end
obj:queueGameEngineLua('if earthFreight_core then earthFreight_core.policyReading(SERIAL,'..obj:getId()..','..serialize(status)..') end')
]]
-- Reuse depot identity fields. A later parking assignment keeps an existing ID.
function M.trial(c)
  return c.trial and c.hire and c.hire.trial and c.hire.stage=='flying' and getPlayerVehicle and getPlayerVehicle(0)
end
function M.identify(c,s)
  if c.trial then return end
  local function allocate()
    s.assets=(s.assets or 0)+1
    return 'policy-'..s.assets
  end
  if not c.depotActiveCarId then c.depotActiveCarId=allocate() end
  if c.trailer and not c.trailer.assetId then c.trailer.assetId=allocate() end
  for _,el in ipairs(c.train or {}) do
    if not el.t.assetId then el.t.assetId=allocate() end
  end
end
function M.key(c)
  if M.trial(c) then return 'trial:'..M.trial(c):getJBeamFilename() end
  local o=c.ownedParts or {}
  return 'truck:'..tostring(c.depotActiveCarId or o.model or 'unknown')
end
function M.units(c,all)
  local v=M.trial(c)
  if v then return {{id=v:getID(),key=M.key(c),model=v:getJBeamFilename()}} end
  local list={{id=c.ownedParts.id,key=M.key(c),model=c.ownedParts.model,name=c.ownedParts.name}}
  local r=c.survey or {}
  local reg=not all and core_trailerRespawn and core_trailerRespawn.getTrailerData and core_trailerRespawn.getTrailerData()
  local ended=false
  local function add(out,t)
    if ended then return end
    if out and t then
      local parent=list[#list].id
      if not all then
        local linked=reg and reg[parent] and reg[parent].trailerId==out.id
        local broken=linked and r.breaks[out.id]==parent
        if not broken and (not out.hitched or reg and not linked) then ended=true return end
        if out.hitched and linked then r.breaks[out.id]=nil end
      end
      list[#list+1]={id=out.id,model=t.model,name=t.name,key='tow:'..tostring(t.assetId or (#list..':'..t.model)),
        hitched=out.hitched==true,worth=t.paid,out=out,asset=t}
    end
  end
  add(c.trailerOut,c.trailer)
  for _,el in ipairs(c.train or {}) do add(el.out,el.t) end
  return list
end
function M.signature(units)
  local ids={}
  for i,u in ipairs(units) do ids[i]=u.key..'@'..tostring(u.id) end
  return table.concat(ids,'|')
end
function M.motion(units)
  local speed,fall=0,0
  for _,u in ipairs(units) do
    local veh=getObjectByID(u.id)
    if not veh or veh:getJBeamFilename()~=u.model then return nil end
    local v=veh:getVelocity()
    speed=math.max(speed,v:length())
    fall=math.max(fall,-v.z)
  end
  return speed,fall
end
function M.poll(r,units,now)
  r.serial=(r.serial or 0)+1
  local cmd=probe:gsub('SERIAL',tostring(r.serial))
  r.waiting,r.polled={},now
  for _,u in ipairs(units) do
    local veh=getObjectByID(u.id)
    if veh then
      r.waiting[u.id]={id=u.id,key=u.key}
      veh:queueLuaCommand(cmd)
    end
  end
end
function M.read(r,serial,id,status)
  local u=r.waiting and r.waiting[id]
  if not u or serial~=r.serial or type(status)~='table' then return end
  r.waiting[id]=nil
  local entry=map and map.objects and map.objects[id]
  u.raw,u.at=entry and entry.damage,r.polled
  u.status=status
  r.samples[id]=u
end
-- trailerRespawn retains a link after positive break force. Never infer intent from speed alone.
function M.registered(units,breaks,looseId)
  local reg=core_trailerRespawn and core_trailerRespawn.getTrailerData and core_trailerRespawn.getTrailerData()
  if not reg then return #units==1 end
  for i,u in ipairs(units) do
    local link=reg[u.id]
    local child=units[i+1]
    local linked=link and link.trailerId
    if linked~=(child and child.id) and (child or linked~=looseId) then return false end
    if child and not child.hitched and not (breaks and breaks[child.id]==u.id) then return false end
  end
  return true
end
-- A detached owned trailer can still be listed by trailerRespawn. Require
-- independent physical confirmation before discounting that one stale link.
function M.matchesRepair(c,units)
  for _,u in ipairs(units) do
    if u.hitched==false then return M.registered(units,c.survey.breaks) end
  end
  local ok,current=pcall(M.capture,units[1].id)
  local count=ok and current.vehicles and #current.vehicles
  if count and count~=#units or not count and #units>1 then return false end
  local loose=#units==1 and count==1 and c.trailer and c.trailerOut
  local looseId=loose and not loose.hitched and not c.survey.breaks[loose.id] and loose.id or nil
  return M.registered(units,c.survey.breaks,looseId)
end

function M.manifest(c,units)
  if M.trial(c) then return {race=units[1].key} end
  local load=c:activeCargo()
  local good=load and require('earthFreight/goods').get(load.good)
  local shares=load and c:trainShares(load.trailerUnits or 0,good) or {}
  local list={}
  for i,u in ipairs(units) do
    local count=i==1 and (load and load.units-(load.trailerUnits or 0) or 0) or shares[i-1] or 0
    list[i]={key=u.key,model=u.model,units=count,kg=good and count*good.kg or 0}
  end
  return {good=load and load.good,units=list}
end
-- Read the pose for verification only. Vehicle Lua owns the recovery transform.
function M.pose(vehicle)
  local p,d=vehicle:getPosition(),vehicle:getDirectionVector()
  local len=math.sqrt(d.x*d.x+d.y*d.y)
  if not (len>.001) then return nil end
  return {x=p.x,y=p.y,z=p.z,dx=d.x/len,dy=d.y/len,up=vehicle:getDirectionVectorUp().z}
end
function M.reset(vehicle)
  return vehicle:queueLuaCommand('recovery.recoverInPlace()')
end
function M.landed(p,q)
  if not q then return false end
  local distance2=(p.x-q.x)^2+(p.y-q.y)^2+(p.z-q.z)^2
  return distance2<=C.maxShift^2 and q.up>=C.minUp and
    p.dx*q.dx+p.dy*q.dy>=math.cos(math.rad(C.maxHeading))
end
function M.capture(id)
  local tree=core_vehicles.generateAttachedVehiclesTree(id)
  return {format=4,vehicles=core_vehicle_partmgmt.compileVehicleCollection(tree)}
end
-- Mirror player zero's current action bindings in a temporary map. Never edit binding files.
local shortcuts={reset_physics=true,reset_all_physics=true,recover_vehicle=true,
  recover_vehicle_alt=true,recover_to_last_road=true,loadHome=true}
local function removeMap(r)
  local am=r.inputMap
  r.inputMap=nil
  if am then
    pcall(function() am:pop() end)
    pcall(function() am:delete() end)
  end
end
local function mirror(r,bindings)
  local am=ActionMap('earthFreightRecoveryActionMap')
  assert(am,'ActionMap unavailable')
  r.inputMap=am
  local ctx=ActionMapCommandContext()
  ctx.type=COMMAND_CONTEXT_TLUA
  local command="if earthFreight_core then earthFreight_core.policyAction('shortcut') end"
  for _,device in ipairs(bindings) do
    if (core_input_bindings.assignedPlayers[device.devname] or 0)==0 then
      for _,b in pairs(device.contents.bindings or {}) do
        if shortcuts[b.action] and b.control and not b.unused then
          assert(am:bind(device.devname,'earthFreightRecovery',b.control,false,b.deadzoneResting or 0,
            b.deadzoneEnd or 0,b.linearity or 1,0,3,b.isInverted or false,false,false,false,0,50,0,'{}',
            false,'',true,command,false,'',b.filterType or -1,false,0,ctx)~=false)
        end
      end
    end
  end
  assert(am:push()~=false)
end
function M.filter(r,block)
  if not core_input_actionFilter then return end
  local bindings=block and core_input_bindings and core_input_bindings.bindings or nil
  if r.blocked==block and bindings==r.bindings then return end
  removeMap(r)
  r.bindings,r.inputError=bindings,nil
  if bindings then
    local ok,why=pcall(mirror,r,bindings)
    if not ok then
      removeMap(r)
      r.inputError=tostring(why)
      if log then log('W','earthFreight','Recovery bindings: '..r.inputError) end
    end
  end
  local group='earthFreightPolicy'
  core_input_actionFilter.setGroup(group,{'reset_physics','reset_all_physics','recover_vehicle',
    'recover_vehicle_alt','recover_to_last_road','loadHome','reload_vehicle','reload_all_vehicles',
    'dropPlayerAtCamera','dropPlayerAtCameraNoReset'})
  core_input_actionFilter.addAction(0,group,block)
  r.blocked=block
end
return M
