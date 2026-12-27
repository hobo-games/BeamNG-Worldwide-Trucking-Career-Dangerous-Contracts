local T=dofile((arg[0]:match('^(.*)[/\\]') or '.')..'/testlib.lua')
local F=require('fixtures')
local C=require('earthFreight/policyConfig')
local R=require('earthFreight/rigSurvey')
local pricing=require('earthFreight/pricing')
C.enabled=true
local c,io,adapter,g
local links,objects={},{}
local resets=0
local function vehicle(id,model)
  local v={}
  objects[id]=v
  function v:getID() return id end
  function v:getJBeamFilename() return model end
  function v:getPosition() return {x=0,y=0,z=0} end
  function v:getDirectionVector() return {x=0,y=1} end
  function v:getDirectionVectorUp() return {z=1} end
  function v:getVelocity() return {length=function() return 0 end,z=0} end
  function v:queueLuaCommand(cmd)
    if cmd=='recovery.recoverInPlace()' then resets=resets+1 return end
    R.read(c.survey,c.survey.serial,id,{})
  end
end
function getPlayerVehicle() return objects[1] end
function getObjectByID(id) return objects[id] end
core_trailerRespawn={getTrailerData=function() return links end}
core_vehicles={generateAttachedVehiclesTree=function() return {} end}
core_vehicle_partmgmt={compileVehicleCollection=function() return c.trailerOut and c.trailerOut.hitched and {{},{}} or {{}} end}
local function survey(n)
  for i=1,n do c.clock=c.clock+.5 c:policyTick() end
end
local function start()
  links,objects={},{}
  c,io,adapter,g=F.controller()
  vehicle(1,g.model)
  function g:holdDepotTruck(id,on) self.held=on return true end
  F.advance(c,4)
  c.profile.progression.balance=1700000
  c.profile.progression.licence={class='HR',km=1260}
end
local function trailer(hitched)
  vehicle(2,'dryvan')
  g.trailers[2]={damage=0}
  c.trailer={assetId='test-van',model='dryvan',name='Dry Van',config='vehicles/dryvan/boxes.pc',paid=43000,maxKg=9600}
  c.trailerOut={id=2,hitched=hitched,damage=0}
  if hitched then links[1]={trailerId=2} end
end
local function job()
  for _,p in ipairs(require('earthFreight/places').list) do
    if p.name=='St Clair' then return F.offer(c,p,'food') end
  end
end
start()
g.damage=6000
survey(4)
local key=R.key(c)
local bill=c:policyState().damage[key]
assert(bill and not g.held and c:partsNeedRepair())
local offer=job()
T.check(c:takeJob(offer),'damaged truck may accept ordinary freight')
local commercial=c:policyState().job
assert(commercial and c:policyAction('quote'))
T.eq(c.survey.quote.job,commercial.id,'existing damage joins freight')
T.eq(c.survey.quote.charge,math.min(bill.cost,math.floor(commercial.gross/2)),'existing damage receives ceiling')
start()
g.damage=30000
survey(4)
key=R.key(c)
local p=c.profile.progression
local a=c:policyState().damage[key]
local raw=pricing.repairCost(g.damage,c:carValueOf(1))
T.eq(a.cost,raw,'outside assessment')
a.class,a.cost=6,math.floor(raw*.5+.5)
survey(1)
T.eq(a.cost,raw,'2.1.0 stored discount normalized once')
c.property={latitude=c.lastSample.latitude,longitude=c.lastSample.longitude}
T.eq(c:policyView().current.cost,math.floor(raw*.5+.5),'existing base eligibility')
c.property=nil
T.eq(c:policyView().current.cost,raw,'leaving base restores price')
p.licence.class='L'
assert(c:policyAction('quote'))
T.eq(c.survey.quote.charge,500,'held learner')
p.licence.class='MC'
T.check(not c:policyAction('claim'),'promotion invalidates quote')
T.eq(c:policyView().current.charge,math.min(raw,50000),'held MC')
p.licence.class='C'
T.eq(c:policyView().current.charge,math.min(raw,1000),'downgrade reprices')
trailer(false)
survey(5)
T.check(not g.held,'purchase alone cannot freeze damaged truck')
T.eq(c:policyView().current.charge,math.min(raw,1000),'disconnected same excess')
g.damage=0
survey(4)
T.check(not g.held and not c:policyView().restriction,'restored bill does not hold truck')
T.check(not c:takeJob(job()),'restoration still blocks freight')
T.check(not c:manualSave(),'ordinary save requires hitch')
links[1]={trailerId=999}
assert(c:policyAction('quote'))
T.check(not c:policyAction('full'),'unrelated registry mismatch blocks settlement')
links[1]={trailerId=2} -- registered but physically disconnected
local save=c.store.save
c.store.save=function() return nil,'write_failure' end
assert(c:policyAction('quote'))
T.check(not c:policyAction('full') and not c.survey.quote and not c.survey.pending,'failed write clears submission')
c.store.save=save
assert(c:policyAction('quote') and c:policyAction('full'))
T.check(c.store.current.trailer.stored and c.store.current.trailer.at=='depot' and not c.trailer.stored,'only checkpoint parks loose trailer')
T.eq(c.store.current.trailer.assetId,'test-van','loose ownership')
survey(8)
T.eq(c.profile.progression.balance,1700000-raw,'detached truck settlement')
T.check(not g.held and resets==0 and #c:policyState().history==1 and not c:manualSave(),'no second reset or general save exemption')
start()
trailer(true)
g.damage,g.trailers[2].damage=8000,1200
survey(6)
local total=pricing.repairCost(g.damage,c:carValueOf(1))+pricing.repairCost(1200,c.trailer.paid)
c.profile.progression.licence.class='L'
c:policyState().score=1
assert(c:policyAction('quote'))
T.eq(c.survey.quote.cost,total,'two unit sum')
T.eq(c.survey.quote.charge,500,'rig independent excess')
T.check(c:policyAction('claim'),'connected approval')
assert(c.survey.pending)
c.survey.pending.reset=true
g.damage=0
links[1]=nil
c.trailerOut.hitched=false
survey(3)
T.eq(#c:policyState().history,0,'no charge with missing member')
vehicle(3,'dryvan')
g.trailers[3]={damage=0}
c.trailerOut.id,c.trailerOut.hitched=3,true
links[1]={trailerId=3}
survey(10)
T.eq(#c:policyState().history,1,'new runtime ID same registered asset verified once')
T.eq(c.profile.progression.balance,1699500,'one payment')
T.eq(c.profile.progression.licence.class,'L','Learner retained')
T.eq(c:policyState().score,C.afterLoss,'configured review points')
T.check(not c:policyAction('claim') and not next(c:policyState().damage),'no duplicate')
-- Reload the saved train with a loose lead and two queued units.
for _,action in ipairs({'claim','full'}) do
  start()
  trailer(true)
  assert(c:takeJob(job()))
  c.load.trailerUnits=action=='claim' and 1 or nil
  c.trainComing={}
  for i=1,2 do
    local t=F.copy(c.trailer)
    t.assetId='queued-'..i
    c.trainComing[i]=t
  end
  g.damage=30000
  survey(4)
  assert(c:manualSave())
  local saved=c.store.current
  local id=saved.progression.policy.job.id
  local cash=saved.progression.balance
  local due=saved.progression.policy.damage[R.key(c)].cost
  g.damage=0
  c:reload()
  F.advance(c,4)
  links={}
  c.trailerOut={id=2,hitched=false,damage=0}
  survey(5)
  c:watchTrain()
  T.eq(#c.trainComing,2,'manual hitch pauses train')
  T.check(not g.held and not c:manualSave(),'free to drive, ordinary save still gated')
  T.eq(c:policyState().job.id,id,'contract retained')
  T.eq(c:policyView().current.cost,due,'one assessment')
  T.eq(c.profile.progression.balance,cash,'no automatic charge')
  T.eq(c:policyView().problem,nil,'idle queue allows repair')
  for _,flag in ipairs({'pendingCar','pendingTrailer','pendingParts','pendingTrailerParts','booking','stranded','insideDepotRigHold','trailerReturning'}) do
    c[flag]={}
    survey(1)
    T.check(c:policyView().problem,flag)
    c[flag]=nil
  end
  c.trailerOut.hitched=true
  links[1]={trailerId=2}
  survey(5)
  T.check(c:policyView().problem,'active assembly blocked')
  c.trailerOut.hitched=false
  links={}
  survey(5)
  assert(c:policyAction('quote'))
  local quote=c.survey.quote
  assert(c:policyAction(action),c.survey.message)
  assert(not c:policyAction(action))
  survey(8)
  local posted=c.store.current
  T.eq(#posted.progression.policy.history,1,'one settlement')
  T.eq(posted.load.trailerUnits or 0,action=='claim' and 1 or 0,'freight retained')
  T.eq(posted.progression.policy.job.id,id,'same contract')
  T.eq(posted.train[2].assetId,'queued-2','train retained')
  T.check(not posted.trailer.stored and not c.trailer.stored,'lead retained')
  T.eq(posted.progression.balance,cash-(action=='full' and quote.cost or 0),'cash posted only for full payment')
  T.eq(posted.progression.policy.job.cut,action=='claim' and quote.charge or 0,'claim allocated only once')
end
start()
survey(4)
assert(c:manualSave())
c:reload()
F.advance(c,4)
survey(4)
T.check(not g.held and not next(c:policyState().damage),'clean reload')
g.damage=500
survey(3)
local old=c:policyCost()
g.damage=0
survey(3)
T.check(not g.held and old>0 and c:policyCost()==old,'bill survives reset')
g.damage=600
survey(3)
T.check(c:policyCost()>old,'new damage still assessed')
function c:rigClass() return 9 end
survey(2)
T.check(g.held and c:policyView().restriction=='Licence insufficient','licence hold retained')
T.done('Insurance stability')
