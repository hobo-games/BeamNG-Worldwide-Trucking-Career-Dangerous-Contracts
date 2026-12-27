-- Controller with deterministic game objects. No assertion here verifies native physics.
local T=dofile((arg[0]:match('^(.*)[/\\]') or '.')..'/testlib.lua')
local F=require('fixtures')
local C=require('earthFreight/policyConfig')
local R=require('earthFreight/rigSurvey')
local L=require('earthFreight/policyLedger')
C.enabled=true
local c,io,adapter,g=F.controller()
local speed,cost,requests=0,0,0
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
  local parts=cost>0 and {frame={total=10,broken=4,bent=0,value=cost/.6}} or {}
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
local seeds=0
core_vehicleBridge={executeAction=function(v,action)
  assert(v==truck and action=='ensurePartConditionsInit')
  seeds=seeds+1
end}
tick(8)
T.eq(seeds,0,'no part tracker')
T.check(c:policyActive(),'offline controller')
-- Execute the generated vehicle command with native services stubbed.
local flags,observed={coolantOverheating=true}
local env=setmetatable({
  v={data={beams={},mainEngine={},activeParts={engine='burnside_engine_i6'}}},
  damageTracker={getDamage=function(_,key) return flags[key] end},
  electrics={values={}}, powertrain={getDevices=function() return {shaft={}} end},
  obj={getId=function() return 1 end,queueGameEngineLua=function() end},
  serialize=function(value) observed=value return '{}' end
},{__index=_G})
local read=setfenv(assert(loadstring(probe)),env)
read()
T.check(observed.hot and observed.noRadiator and not observed.failure,'missing radiator heat only')
env.v.data.activeParts.rad='burnside_radiator'
flags.pistonRingsDamaged=true
read()
T.check(not observed.noRadiator and observed.failure=='pistonRingsDamaged','fitted radiator and permanent damage')
flags.pistonRingsDamaged=nil
flags.shaft=true
read()
T.eq(observed.failure,'shaft','failed powertrain component')
T.check(c:policyState().confirmed and not c:policyAction('Standard'),'automatic cover')
T.check(c:policyState().billing,'billing starts enabled')
local p=c.profile.progression
local money=p.balance
local function state() return c:policyState() end

local function price(raw) return require('earthFreight/pricing').repairCost(raw,c:carValueOf(1)) end
local screen
core_gamestate={requestEnterLoadingScreen=function() screen=true end,requestExitLoadingScreen=function() screen=true end}
g.damage=49
tick(4)
T.check(not next(state().damage),'minor wear')
g.damage=500
tick(4)
g.damage=30000
tick(5)
T.eq(#state().history,0,'multiple impacts no claim')
T.check(c:policyAction('quote'),'request')
local key=R.key(c)
local id=c.survey.quote.id
T.eq(c.survey.quote.cost,price(30000),'immediate')
local original=c.manualSave
local blocked
core_input_actionFilter={setGroup=function() end,addAction=function(_,group,on)
  if group=='earthFreightRepair' then blocked=on end
end}
local reset=R.reset
R.reset=function() return false end
T.check(not c:policyAction('claim'),'native command rejected')
T.check(not blocked and not c.survey.pending and state().score==20 and #state().history==0,'rejection releases controls without posting')
R.reset=reset
c:policyAction('quote')
tick(2)
T.check(c:policyAction('claim'),'authorised')
T.check(blocked and c:policyView().repairing,'brief input filter during reset')
T.eq(state().score,20,'no point before verification')
T.eq(requests,1,'vanilla reset')
T.check(not c:policyAction('claim'),'duplicate')
tick(42)
T.check(not blocked and not state().damage[key].paidId and not screen and #state().history==0,'timeout never charges or loads fullscreen')
local saved=assert(require('earthFreight/persistence').validate(c.store.current))
c:policyRelease()
c.profile=saved
tick(6)
T.check(not held and state().damage[key].request==id,'reload keeps unpaid quote')
T.check(c:policyAction('quote'),'retry')
tick(2)
T.check(c:policyAction('claim'),'authorise again')
function c:manualSave() return false end
g.damage=0
c.survey.pending.reset=true
tick(9)
T.check(state().score==20 and #state().history==0 and state().damage[key].cost==price(30000),'failed settlement preserves unpaid cost')
c.manualSave=original
T.check(c:policyAction('quote'),'restored verification')
tick(2)
T.check(c:policyAction('claim'),'settle verified repair')
g.damage=0
c.survey.pending.reset=true
tick(10)
T.eq(#state().history,1,'one transaction')
T.eq(state().score,19,'retry no point')
T.check(not state().damage[key] and not screen,'verified')
-- Leave an unpaid quote, relocate and change active depot identity.
g.damage=2200
c.profile.progression.balance=0
tick(6)
T.check(c:policyAction('quote'),'second request')
tick(2)
local nextId=c.survey.quote.id
T.check(nextId>id,'fresh id after verified repair')
c:policyAction('cancel')
c:policyMove('Recover rig')
T.eq(state().damage[key].cost,price(2200),'recovery retains valuation')
local car=c.depotActiveCarId
c.depotActiveCarId='another'
g.damage=0
tick(7)
T.check(not c:policyView().current.units and #c:policyView().outstanding==1,'switch leaves original bill')
c.depotActiveCarId=car
tick(7)
T.check(not held and c:policyAction('quote'),'restored vehicle free')
tick(2)
T.eq(c.survey.quote.id,nextId,'same restored invoice')
T.eq(c.survey.quote.cost,price(2200),'clean body does not reprice invoice')
local resets=requests
T.check(c:policyAction('claim'),'approve restored invoice')
tick(6)
T.eq(requests,resets,'already clean needs no reset')
T.eq(#state().history,2,'two distinct repairs')
T.eq(state().score,18,'one point each')
-- Save a snapshot without requesting or paying for repairs.
local function reloadClean()
  local restored=assert(require('earthFreight/persistence').validate(c.store.current))
  local before=seeds
  c:policyRelease()
  c.profile=restored
  g.damage=0
  tick(6)
  T.eq(seeds,before,'no native requests')
end
local beforeCash=c.profile.progression.balance
local seq=state().seq
g.damage=6200
T.check(c:manualSave(),'save outstanding damage')
T.eq(state().damage[key].cost,price(6200),'save keeps historical price')
T.check(not state().damage[key].request and state().seq==seq and #state().history==2,'save allocates nothing')
T.check(state().score==18 and c.profile.progression.balance==beforeCash,'save has no financial effects')
reloadClean()
c.profile.progression.balance=10000
T.check(c:policyAction('quote'),'restored')
T.eq(c.survey.quote.cost,price(6200),'preserved price')
T.check(c:policyAction('full'),'full payment')
T.check(not c:policyAction('claim'),'no second payment')
g.damage=0
c.survey.pending.reset=true
tick(10)
T.check(state().score==18 and c.profile.progression.balance==10000-price(6200),'full charge once without points')
g.damage=4200
T.check(c:manualSave(),'save latest')
g.damage=5300
T.check(c:manualSave(),'save increase')
reloadClean()
T.eq(state().damage[key].cost,price(5300),'later save retains estimate')
T.check(c:policyAction('quote'),'saved cost available')
tick(2)
T.check(c:policyAction('full'),'pay saved estimate')
tick(8)
T.check(not state().damage[key] and state().score==18,'restored invoice settled once')
-- A missing historical price stays visible but cannot contaminate the next assessment.
local unresolved=nil
c.store.current.progression.policy.damage[key]={raw=17000,plan=state().plan}
reloadClean()
T.check(not state().damage[key] and c:policyView().current.historical,'isolate old evidence')
T.check(not c:policyAction('claim'),'historical damage cannot be paid as zero')
T.check(c:manualSave(),'save historical evidence')
reloadClean()
T.eq(#state().unpriced,1,'no duplicated history')
g.damage=200
c.profile.progression.balance=0
tick(6)
T.check(c:policyAction('quote'),'new damage is repairable')
tick(2)
T.eq(c.survey.quote.cost,price(200),'independent price')
T.check(c.survey.quote.id~=unresolved and c:policyAction('claim'),'independent request')
g.damage=0
c.survey.pending.reset=true
tick(10)
T.check(state().score==17 and #state().history==5 and not state().damage[key],'one new insured repair')
T.check(#state().unpriced==1 and state().unpriced[1].request==unresolved,'old request remains visible')
-- Trial-car requests use the parked career and leave the career vehicle intact.
local parked=c.store.current.vehicle.assetId
c.hire,c.trial={trial=true,stage='flying'},{run={state='finished'}}
g.damage=2400
local function survey(n)
  for i=1,n do c.clock=c.clock+.5 c:policyTick() end
end
survey(6)
T.check(c:trialRepair(),'trial repair routes to policy')
survey(2)
T.check(c.survey.quote and not c.survey.quote.job,'trial free roam')
T.check(c:policyAction('claim'),'trial approved')
g.damage=0
c.survey.pending.reset=true
survey(10)
T.eq(c.store.current.vehicle.assetId,parked,'preserve parked asset')
T.eq(#state().history,6,'trial claim recorded')
T.check(not state().damage[R.key(c)],'trial cleared')
c.hire,c.trial=nil,nil
g.damage=5000
tick(7)
local installs,removals=0,0
core_vehicle_partmgmt={setPartsTreeConfig=function() installs=installs+1 end,setConfig=function() removals=removals+1 end}
local api=core_vehicle_partmgmt
local native=api.setConfig
c:guardParts(true)
api.setPartsTreeConfig({},true)
api.setConfig({parts={}},true)
T.check(installs==0 and removals==0 and c.survey.partsPrompt,'block installation and removal')
T.check(c:policyAction('quote'),'parts gate uses normal quote')
tick(2)
T.check(c:policyAction('claim'),'repair before parts')
g.damage=0
c.survey.pending.reset=true
tick(10)
local paid=#state().history
api.setPartsTreeConfig({},true)
api.setPartsTreeConfig({},true)
api.setConfig({parts={}},true)
T.check(installs==3 and removals==1 and #state().history==paid,'multiple changes after settlement')
c:guardParts(false)
T.eq(api.setConfig,native,'restore native menu')
-- Reproduce the closed-job association seen in the December log.
local s=state()
local p=c.profile.progression
L.start(s,p,3950)
local old=s.job.id
L.close(s,p,old,false,3950)
c.load={freight=true,pay=450,good='bricks',units=1,from='a',to='b'}
c:policyStart()
local active=s.job.id
s.damage[key]={job=old,raw=900,plan=s.plan,cost=1500}
g.damage=900
p.balance=5000
survey(6)
T.eq(s.damage[key].job,active,'outstanding damage uses active contract')
c.manualSave=function() return true end
survey(6)
T.check(c:policyAction('quote'),'new request with active freight')
survey(2)
T.eq(c.survey.quote.job,active,'new request uses current contract')
T.eq(c.survey.quote.charge,225,'cap applied before confirmation')
local cash=p.balance
T.check(c:policyAction('claim'),'commercial approval')
T.eq(s.job.cut,0,'no allocation before reset')
g.damage=0
c.survey.pending.reset=true
survey(9)
T.eq(s.job.cut,225,'verified contract repair allocated')
T.eq(p.balance,cash,'no free roam charge')
T.eq(c:policyClose(true),225,'abandon settles once')
T.eq(p.balance,cash-225,'retains contribution')
T.eq(c:policyClose(true),0,'duplicate abandonment ignored')
c.load=nil
c.manualSave=original
T.done('Insurance controller')
