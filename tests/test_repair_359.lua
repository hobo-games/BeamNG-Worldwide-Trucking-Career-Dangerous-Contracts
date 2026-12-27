-- Controller with deterministic game objects. No assertion here verifies native physics.
local T=dofile((arg[0]:match('^(.*)[/\\]') or '.')..'/testlib.lua')
local F=require('fixtures')
local C=require('earthFreight/policyConfig')
local R=require('earthFreight/rigSurvey')
local L=require('earthFreight/policyLedger')
C.enabled=true
local c,io,adapter,g=F.controller()
local speed,requests=0,0
local status,up={},1
local held
function g:holdDepotTruck(id,on) held=on return true end
local probe
local truck={}
function truck:getID() return 1 end
function truck:getJBeamFilename() return g.model end
function truck:getVelocity() return {length=function() return speed end,z=0} end
function truck:queueLuaCommand(cmd)
  assert(loadstring(cmd))
  if cmd=='recovery.recoverInPlace()' then requests=requests+1 return end
  probe=cmd
  R.read(c.survey,c.survey.serial,1,status)
end
function getObjectByID(id) if id==1 then return truck end end
function getPlayerVehicle() return truck end
local pos={x=205,y=-10,z=42}
function truck:getPosition() return pos end
function truck:getDirectionVector() return {x=3,y=4,z=.1} end
function truck:getDirectionVectorUp() return {z=up} end
local pose=R.pose(truck)
T.check(not R.landed(pose,{x=0,y=0,z=0,dx=.6,dy=.8,up=1}),'home rejected')
T.check(not R.landed(pose,{x=205,y=-10,z=42,dx=.6,dy=.8,up=-1}),'inverted rejected')
T.check(not R.landed(pose,{x=205,y=-10,z=42,dx=-.6,dy=-.8,up=1}),'wrong heading rejected')
local function tick(n)
  for i=1,n do c:tick(.5) end
end

local P=require('earthFreight/pricing')
-- Expected values from fbb189278e24e6c54bcfa6a6eb2cb4f4253a3c0c
for _,v in ipairs({{0,25000,0},{49.99,25000,0},{50,25000,125},{51,25000,126},
  {1000,25000,600},{1000,25000,600},{1e12,25000,18850},{1e12,0,7600}}) do
  T.eq(P.repairCost(v[1],v[2]),v[3],'359 price')
end
local persistence=require('earthFreight/persistence')
tick(8)
local key=R.key(c)
local function reload()
  local saved=assert(persistence.validate(c.store.current))
  c:policyRelease()
  c.profile=saved
  c.owedDamage=saved.vehicle.damage or 0
  g.damage=0
  tick(6)
end
for i=1,2 do
  local cash=c.profile.progression.balance
  local points=c:policyState().score
  g.damage=i==1 and 30000 or 55
  local due=P.repairCost(g.damage,c:carValueOf(1))
  if i==1 then assert(c:manualSave()) else c:autoSaveSoon('fixture') tick(20) end
  for n=1,2 do
    T.eq(c.store.current.progression.policy.damage[key].cost,due,'saved before quote')
    c.store.current.progression.policy.restored=true -- ignored legacy marker
    reload()
    T.eq(c:policyView().current.cost,due,'restored')
    assert(not held and c:policyAction('quote'))
    T.eq(c.survey.quote.cost,due,'synchronous')
    assert(c:policyAction('cancel'))
    T.eq(c.profile.progression.balance,cash,'no charge')
    T.eq(c:policyState().score,points,'no points')
    assert(c:manualSave())
  end
  assert(c:policyAction('quote') and c:policyAction('claim'))
  tick(8)
  reload()
  assert(not held and not c:policyState().damage[key] and requests==0)
  T.eq(#c:policyState().history,i,'once')
end
-- A parked impact alone makes a timed save necessary.
g.damage=500
tick(1)
assert(c:unsavedProgress() and not held)
local amount=c:policyCost()
g.unreadable=true
c:policyMove('Earth rebase')
tick(4)
assert(not held and c:policyCost()==amount)
g.unreadable=nil
c:saveRepairOnExit()
T.eq(c.store.current.progression.policy.damage[key].cost,amount,'shutdown')
T.eq(c.store.current.vehicle.damage,500,'historical raw')
g.damage=499
tick(1)
T.eq(c.owedDamage,0,'one point tolerance')
g.damage=450
tick(1)
T.eq(c.owedDamage,49,'dropped damage retained')
assert(not held)
g.damage=0
tick(2)
assert(not held)
-- A real legacy invoice remains authoritative despite an unrelated unpriced record.
local old=c:policyState()
old.seq=49
old.job={id=49,gross=260,plan=old.plan,cut=0,count=0}
old.damage[key]={nativeCount=3,carried=3480,cost=6720,raw=12381,plan=old.plan,job=49}
old.unpriced={{asset=key,raw=29028,request=47,job=46,plan=old.plan}}
assert(L.valid(old))
local Q=require('earthFreight/repairRequest')
local q=Q.summary(old,R.units(c),246446,1)
T.check(q.cost==6720 and q.charge==130 and q.insurer==6590 and q.job==49,'Burnside #49')
L.close(old,c.profile.progression,49,false)
assert(not old.damage[key].job and old.damage[key].cost==6720)
-- Registered A-double, including a crash-detached trailer. No traffic.
local objects={[1]=truck}
local links={}
core_trailerRespawn={getTrailerData=function() return links end}
local function trailer(id,model)
  local v=setmetatable({},{__index=truck})
  objects[id]=v
  function v:getID() return id end
  function v:getJBeamFilename() return model end
  function v:queueLuaCommand(cmd)
    if cmd=='recovery.recoverInPlace()' then requests=requests+1 return end
    R.read(c.survey,c.survey.serial,id,{})
  end
  links[id-1]={trailerId=id}
  g.trailers[id]={damage=0}
  return {t={model=model,assetId='a'..id,paid=40000},out={id=id,hitched=true,damage=0}}
end
function getObjectByID(id) return objects[id] end
local lead=trailer(2,'flatbed')
c.trailer,c.trailerOut=lead.t,lead.out
c.train={trailer(3,'dolly'),trailer(4,'flatbed')}
c.train[2].out.hitched=false
c:policyDetached(3,4,10)
c.clock=c.clock+60
local units=R.units(c)
assert(#units==4 and R.registered(units,c.survey.breaks))
for i,price in ipairs({12000,8000,2000,15000}) do
  old.damage[units[i].key]={cost=price,raw=30000,plan=old.plan,class=9}
end
old.damage['truck:elsewhere']={cost=500,raw=100,plan=old.plan}
local rig=Q.summary(old,units,50000,9)
assert(rig.cost==37000 and rig.charge==37000 and not rig.assisted and rig.points==0)
c.profile.progression.balance=50000
function c:rigClass() return 9 end
c.profile.progression.licence={class='RT',km=4500}
function c:manualSave() return true end -- isolate physical controller from depot placement
local function survey(n)
  for i=1,n do c.clock=c.clock+.5 c:policyTick() end
end
g.damage,g.trailers[4].damage=1000,1000
survey(7)
assert(c:policyAction('quote') and c:policyAction('full'))
c.survey.pending.reset=true
g.damage=0
survey(42)
assert(not c.survey.pending and c.profile.progression.balance==50000 and #old.history==2)
T.check(c.survey.message:find('Trailer verification incomplete'),'specific failure')
assert(c:policyAction('quote') and c:policyAction('full'))
g.trailers[4].damage=0
c.survey.pending.reset=true
survey(10)
T.eq(#old.history,3,'one combined settlement after partial failure')
T.eq(c.profile.progression.balance,13000,'one full payment')
assert(old.damage['truck:elsewhere'] and not old.damage[key] and not old.damage['tow:a4'])
T.done('359 save and reload')
