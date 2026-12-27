local C=require('earthFreight/policyConfig')
local L=require('earthFreight/policyLedger')
local R=require('earthFreight/rigSurvey')
local licence=require('earthFreight/licence')
local modswap=require('earthFreight/modswap')
local A=require('earthFreight/repairAssessment')
local M={}
local function fresh() return {samples={},breaks={}} end
local function notify(c,line)
  c.survey.message=line
  c:toast('info','Insurance',line,4)
  c.survey.untilAt=c.clock+4
  c.diag:event('policy',line)
end
local function save(c)
  c:saveNowOrSoon('insurance')
end
local function hint(c,s,key,text)
  s.hints=s.hints or {}
  if s.hints[key] then return end
  s.hints[key]=true
  c:toast('info','Insurance',text,7)
  c:autoSaveSoon('insurance hint')
end
local function unavailable(c,line)
  local r=c.survey
  if not r.notice or c.clock-r.notice>=3 then
    r.notice=c.clock
    notify(c,line)
  end
  return false
end
local function driving(c)
  if R.trial(c) then return c:policyActive() and not c.onFoot end
  return c:policyActive() and c.state=='READY' and c.arrived and c.vehicleProvided and c.ownedParts
    and not (c.onFoot or c.trial or c.hire or c:ownAircraft() or c.error)
end
local function vehicleServices()
  return type(getObjectByID)=='function' and type(getPlayerVehicle)=='function'
end
local function check(c,units)
  if not vehicleServices() then return 'Waiting for vehicle services.' end
  if c.trial and c.trial.run and (c.trial.run.state=='staged' or c.trial.run.state=='running') then return 'Finish the timed run first.' end
  if c.survey.carHeld then return 'Earth is holding the vehicle.' end
  if c.foreignTrailer then return 'Register the attached trailer before repair.' end
  if not driving(c) then return 'Return to your own vehicle.' end
  -- watchTrain cannot start until the lead is hitched. Only the truck
  -- participates in a repair while the entire tail is still queued.
  local out=c.trailerOut
  local waiting=#units==1 and out and out.id and not out.hitched and c.trailer and c.trailer.assetId
    and not c.trailer.stored and not (c.train and #c.train>0)
  if c.stranded or c.booking or c.pendingParts or c.pendingCar or c.pendingTrailer or c.pendingTrailerParts
    or c.insideDepotRigHold or c.trailerReturning or (c.trainComing and #c.trainComing>0 and not waiting) then
    return 'Finish the move, assembly or Garage bill first.'
  end
  local v=getPlayerVehicle(0)
  if not v or v:getID()~=units[1].id then return 'Return to the insured truck.' end
  local speed=R.motion(units)
  if not speed then return 'Waiting for every registered unit.' end
  local r=c.survey
  if speed>C.speed or not r.still or c.clock-r.still<C.dwell or R.signature(units)~=r.signature then
    if speed>C.speed then return 'Stop your vehicle before resetting.' end
    return string.format('Stopping · %.1f s',math.max(0,C.dwell-(r.still and c.clock-r.still or 0)))
  end
  for _,u in ipairs(units) do
    local a=r.samples[u.id]
    if not a or a.key~=u.key or a.at<r.still or c.clock-a.at>C.stale then return 'Reading components…' end
    if u.hitched==false and not r.breaks[u.id] then return 'Rehitch or store loose units before repair.' end
  end
end
local Q=require('earthFreight/repairRequest')
local function estimate(c,s,units)
  local p=c.profile.progression
  local held=(p.licence or {}).class or 'L'
  local q=Q.summary(s,units,p.balance,licence.index(held),c:atHome())
  q.licence=held
  if not q.units and not q.reason then q.reason='No outstanding damage. Use roadside recovery to move a stuck vehicle.' end
  return q
end
local function verificationProblem(c,units,tx)
  local r=c.survey
  -- Recovery can replace a runtime ID. The manifest contains durable asset
  -- keys, models and cargo. New instances still need fresh samples and links.
  if #units~=#tx.q.units then
    return 'Trailer verification incomplete. Check the hitch and retry.'
  end
  if not require('earthFreight/persistence').equal(tx.manifest,R.manifest(c,units)) then
    return 'Rig changed. Check the trailer and load, then retry.'
  end
  if not tx.restored and not tx.reset then return 'Repair did not complete. Stop and retry.' end
  if not tx.restored and c.clock-tx.at<C.verify then return 'Vehicle still settling. Stop and retry.' end
  local problem=check(c,units)
  if problem then
    if #units>1 and (problem:find('Reading') or problem:find('registered')) then
      return 'Trailer verification incomplete. Check the hitch and retry.',problem
    end
    return 'Vehicle still settling. Stop the whole rig and retry.',problem
  end
  for _,u in ipairs(units) do
    local sample=r.samples[u.id]
    local physical=c.garage:inspect(u.id)
    local reason
    if sample.at<=tx.at or not physical or physical.id~=u.id then reason='missing fresh reading'
    elseif physical.damage>=require('earthFreight/pricing').REPAIR_MIN_DAMAGE then reason='damage '..physical.damage
    elseif sample.status.failure then reason='fault '..tostring(sample.status.failure)
    elseif getObjectByID(u.id):getDirectionVectorUp().z<C.minUp then reason='orientation' end
    if reason then
      return u.out and 'Trailer verification incomplete. Inspect the trailer and retry.'
        or 'Repair unsuccessful. Check the vehicle and retry.',u.key..' @'..u.id..' '..reason
    end
  end
  if not R.landed(tx.pose,R.pose(getObjectByID(units[1].id))) then
    return 'Vehicle moved during repair. Stop on clear ground and retry.'
  end
  if not R.matchesRepair(c,units) then
    return 'Trailer verification incomplete. Check the hitch and retry.'
  end
end

local function verify(c,s,units)
  local r=c.survey
  local tx=r.pending
  local problem,detail=verificationProblem(c,units,tx)
  if problem or c.clock-tx.at>C.timeout then
    if c.clock-tx.at<=C.timeout then return end
    r.pending,r.resumeParts=nil,nil
    Q.cancel(c)
    A.event(c,'Verification #'..tx.q.id..' expected '..tx.q.signature..' observed '..R.signature(units)
      ..' '..(detail or problem or 'timeout'))
    notify(c,(problem or 'Repair timed out. Stop and retry.')..' No new charge.')
    return
  end
  r.pending,r.quote,r.still=nil,nil,nil
  Q.cancel(c)
  if not c.trial then c:applyWeight(true) end
  r.waiting,r.samples,r.polled={}, {},nil
  if Q.complete(c,units,tx) then
    local resume=r.resumeParts
    r.resumeParts=nil
    if resume and not c:policyIllegal() then
      local ok,why=pcall(resume)
      if not ok then c.diag:event('resume_parts',tostring(why),'W') end
    end
    notify(c,'Repair verified #'..tx.q.id..' · Licence Points '..s.score..'/'..C.maximum)
  else
    notify(c,'Settlement could not be saved. Your balance is retained. Select Repair to retry.')
  end
end
function M.attach(c)
  A.attach(c)
  c.survey=fresh()
  function c:policyActive()
    return C.enabled and not self.mp and not modswap.sessionOn() and self.profile~=nil
  end
  function c:policyState()
    if not self:policyActive() then return end
    local p=self.profile.progression
    if not p.policy then p.policy=L.new(self.now()) end
    if p.policy.modeVersion~=2 then
      p.policy.billing,p.policy.enforcement,p.policy.modeVersion=C.billing,C.enforcement,2
    end
    p.policy.confirmed=true
    return L.migrate(p.policy)
  end
  function c:policyIllegal()
    local s=self:policyState()
    local l=s and self.profile.progression.licence
    return not self.trial and s and s.enforcement and l and (self:rigClass() or 0)>(licence.index(l.class) or 1)
  end
  function c:policyStart()
    local s=self:policyState()
    if self.trial or self.hire or self:jobCarParked() then return end
    if s and s.job and not L.freight(self.load) then
      L.close(s,self.profile.progression,s.job.id,true)
    end
    if s and L.freight(self.load) and not s.job then
      L.start(s,self.profile.progression,self.load.pay)
      self:policyObserve()
    end
  end
  function c:policyClose(cancel)
    local s=self:policyState()
    if not s or not s.job or not L.freight(self.load) then return 0 end
    local n=L.close(s,self.profile.progression,s.job.id,cancel,self.load.pay)
    if cancel then notify(self,'Freight cancelled · contract repairs $'..n) end
    return n
  end
  function c:policyDrive(km)
    if not driving(self) or self.survey.pending or self:policyIllegal() or self:ownMove() or self:jobCarParked() then return end
    local s=self:policyState()
    local before=s.score
    R.identify(self,s)
    L.drive(s,self.profile.progression,km)
    if s.score~=before then notify(self,'Clean driving · Licence Points '..s.score) end
  end
  function c:policyDetached(a,b,force)
    if not self.ownedParts then return end
    local list=R.units(self,true)
    for i=2,#list do
      local parent,child=list[i-1].id,list[i].id
      if (a==parent and b==child) or (a==child and b==parent) then
        self.survey.breaks[child]=type(force)=='number' and force>0 and parent or nil
        self.licenceRig=nil
        self.survey.lastDetach={parent=parent,child=child,force=force,at=self.clock}
      end
    end
  end
  function c:policyLock(id)
    local r=self.survey
    if not self.garage or not self.garage.holdDepotTruck then return end
    local reason=id and 'Licence insufficient' or nil
    if r.reason~=reason then A.event(self,reason or 'Insurance hold released') r.reason=reason end
    if id==r.lock then
      if id and self.clock>=(r.checkHold or 0) then
        self.garage:holdDepotTruck(id,true)
        r.checkHold=self.clock+1
      end
      return
    end
    if r.lock then self.garage:holdDepotTruck(r.lock,false) r.lock=nil end
    if id and self.garage:holdDepotTruck(id,true) then r.lock,r.checkHold=id,self.clock+1 end
  end
  function c:rigNeedsRepair(restoredOnly)
    if not self:policyActive() or self.trial or self.hire or not self.ownedParts or not self.vehicleProvided then return false end
    local r=self.survey
    if r.pending then return true end
    self:policyObserve()
    local s=self:policyState()
    if not s then return false end
    for _,u in ipairs(R.units(self)) do
      local live=r.live and r.live[u.key]
      if s.damage[u.key] and (not restoredOnly or live and live.restored) then return true end
    end
    return false
  end
  function c:partsNeedRepair(resume)
    if not self:rigNeedsRepair() then return false end
    local r=self.survey
    if not r.pending then
      r.partsPrompt=(r.partsPrompt or 0)+1
      r.resumeParts=r.resumeParts or resume
    end
    return true
  end

  -- The game hook runs inside setPartsTreeConfig and cannot veto respawn.
  -- Guard the exported menu calls, then restore only our own wrappers.
  function c:guardParts(enable)
    local r=self.survey
    if not enable then
      for _,entry in ipairs(r.guards or {}) do
        if entry.api[entry.name]==entry.wrapper then entry.api[entry.name]=entry.original end
      end
      r.guards=nil
      return
    end
    local api=extensions and extensions.core_vehicle_partmgmt or core_vehicle_partmgmt
    if not api or r.guards or not self:policyActive() then return end
    r.guards={}
    for _,name in ipairs({'setPartsTreeConfig','setConfig','setConfigVars','loadLocal','resetConfig','resetPartsToLoadedConfig','resetAllToLoadedConfig'}) do
      local original=api[name]
      if type(original)=='function' then
        local function wrapper(data,respawn,...)
          local args,n={...},select('#',...)
          local function resume() return original(data,respawn,unpack(args,1,n)) end
          if (name=='loadLocal' or respawn~=false) and self:partsNeedRepair(resume) then
            if guihooks then guihooks.trigger('ChangeState',{state='play'}) end
            return false
          end
          return original(data,respawn,...)
        end
        table.insert(r.guards,{api=api,name=name,wrapper=wrapper,original=original})
        api[name]=wrapper
      end
    end
  end
  function c:policyRelease()
    self:guardParts(false)
    Q.cancel(self)
    self:policyLock(nil)
    if self.survey.blocked then R.filter(self.survey,false) end
    self.survey=fresh()
  end
  function c:policyTick()
    local r=self.survey
    if not driving(self) or self:jobCarParked() then
      Q.cancel(self)
      r.pending,r.resumeParts=nil,nil
      self:policyLock(nil)
      if r.blocked then R.filter(r,false) end
      r.still,r.quote,r.spinAt,r.stuckUntil=nil,nil,nil,nil
      return
    end
    if not vehicleServices() then
      Q.cancel(self)
      r.pending,r.quote=nil,nil
      r.problem,r.still='Waiting for vehicle services.',nil
      return
    end
    local s=self:policyState()
    if not (self.pendingCar or self.pendingTrailer or self:jobCarParked()) then R.identify(self,s) end
    self:policyStart()
    local before=s.score
    L.elapsed(s,self.now())
    if s.score~=before then notify(self,'Daily recovery · Licence Points '..s.score) end
    local units=R.units(self)
    if not r.pending then self:policyObserve(units) end
    if self.policyFault then return end
    if r.lock and r.lock~=units[1].id then self:policyLock(nil) end
    self:policyLock(self:policyIllegal() and not self.insideDepotRigHold and units[1].id or nil)
    local now=self.clock
    local sig=R.signature(units)
    if sig~=r.signature then
      r.message=nil
      r.samples,r.still,r.signature,r.polled,r.quote,r.spinAt,r.stuckUntil,r.resumeParts={},nil,sig,nil,nil,nil,nil,nil
    end
    local speed,fall=R.motion(units)
    r.speed,r.fall=speed,fall
    if speed and speed<=C.speed then r.still=r.still or now else r.still=nil end
    if not r.polled or now-r.polled>=C.poll then
      local hold=package.loaded['beamngEarth/simhold']
      r.paused=hold and hold.paused and hold.paused() or false
      r.carHeld=hold and hold.carHeld and hold.carHeld() or false
      R.poll(r,units,now)
      local v=getObjectByID(units[1].id)
      local ok,dist=pcall(function() return castRayStatic(v:getPosition(),vec3(0,0,-1),C.ray) end)
      r.ground=ok and dist or nil
      r.emergency=fall and fall>C.falling and r.ground and r.ground>=C.ray or false
    end
    if r.untilAt and now>=r.untilAt then r.message,r.untilAt=nil,nil end
    if speed and speed>C.speed then r.quote,r.spinAt,r.stuckUntil=nil,nil,nil end
    if not r.pending then
      local lead=r.samples[units[1].id]
      local status=lead and lead.status or {}
      if status.hot and status.noRadiator and units[1].model=='burnside' then
        hint(self,s,'heat','Engine overheating! Stop and allow the engine to cool. Installing a radiator will help prevent overheating.')
      end
      if r.still and status.spin and now-lead.at<=C.stale and not status.hot and not r.carHeld then
        r.spinAt=r.spinAt or now
        if now-r.spinAt>=5 then r.stuckUntil=now+15 end
      else r.spinAt=nil end
      for _,u in ipairs(units) do
        local a=r.samples[u.id]
        if a and a.status.failure then
          hint(self,s,'failure','Your vehicle requires repairs. Stop and select Repair on the HUD to review your options.')
        end

      end
    else verify(self,s,units) end
    r.problem=check(self,units)
    R.filter(r,C.filter and getPlayerVehicle(0)==getObjectByID(units[1].id))
  end
  function c:policyAction(action)
    local s=self:policyState()
    local r=self.survey
    if s and action=='dismiss' and s.notice then s.notice=nil save(self) return true end
    if not s or not driving(self) or r.pending or self:jobCarParked() then return false end
    if not vehicleServices() and action~='quote' and action~='cancel' then return false end
    if action=='shortcut' then
      if not r.blocked then return false end
      action='assess'
    end
    if action=='cancel' then Q.cancel(self) r.quote,r.message,r.resumeParts=nil,nil,nil return true end
    local units=R.units(self)
    if action=='rescue' then
      if r.quote then return false end
      local speed,fall=R.motion(units)
      if #units~=1 or not speed or not r.emergency or fall<=C.falling or self:recoverProblem()
        or self.foreignTrailer or not R.registered(units) then return false end
      spawn.teleportToLastRoad(getObjectByID(units[1].id),{resetVehicle=false})
      self.recoveredAt,self.recoverUntil=self.clock,self.clock+C.timeout
      self.odometer:reset()
      notify(self,'Requested position-only rescue. Assessment retained.')
      return true
    end
    self:policyStart()
    r.workshop=nil
    if vehicleServices() then self:policyObserve(units) end
    local q=estimate(self,s,units)
    if q.reason then r.quote=nil return unavailable(self,q.reason) end
    if action=='assess' or action=='quote' then
      r.message=nil
      local ok,why=Q.begin(self,s,units,q)
      if not ok then return unavailable(self,why) end
      return true
    end
    local problem=check(self,units)
    if problem then r.quote=nil return unavailable(self,problem) end
    if (action~='full' and action~='claim') or not r.quote or q.waiting or not q.id
      or q.job~=r.quote.job or q.signature~=r.quote.signature or q.retry~=r.quote.retry or q.plan~=r.quote.plan
      or q.licence~=r.quote.licence or q.original~=r.quote.original or q.score~=r.quote.score or q.assisted~=r.quote.assisted or q.cost~=r.quote.cost or q.charge~=r.quote.charge or q.id~=r.quote.id then
      r.quote=nil
      return unavailable(self,'Request a fresh quote.')
    end
    r.quote=nil
    if action=='full' and (q.retry or self.profile.progression.balance<q.cost) then return false end
    local at=self.lastSample
    if at and at.latitude and at.longitude then q.location=string.format('%.5f, %.5f',at.latitude,at.longitude) end
    if not R.matchesRepair(self,units) then
      notify(self,'Physical and registered rig differ. Check the couplings.')
      return false
    end
    local vehicle=getObjectByID(units[1].id)
    local pose=R.pose(vehicle)
    if not pose then notify(self,'Cannot determine current heading. No reset requested.') return false end
    local manifest=R.manifest(self,units)
    if not q.retry and (not s.billing or q.cost<=0) then
      return unavailable(self,'This payment is unavailable.')
    end
    local clean=true
    for _,u in ipairs(units) do
      local native=self.garage:inspect(u.id)
      if not native or native.id~=u.id then
        return unavailable(self,'Vehicle reading unavailable. Your balance is saved.')
      end
      if native.damage>=require('earthFreight/pricing').REPAIR_MIN_DAMAGE or r.samples[u.id].status.failure
        or getObjectByID(u.id):getDirectionVectorUp().z<C.minUp then clean=false end
    end
    if not Q.save(self,units) then
      r.quote=nil
      return unavailable(self,'Repair could not be saved. Check your Garage and retry. No payment taken.')
    end
    r.pending={at=self.clock,vehicleId=units[1].id,pose=pose,q=q,manifest=manifest,full=action=='full'}
    if clean then
      r.pending.restored=true
      return true
    end
    self.odometer:reset()
    if self.trial then self.trial.ownResetUntil=self.clock+C.timeout end
    Q.holdInput(self)
    local okMove,result=pcall(R.reset,vehicle)
    local moved=okMove and result~=false
    -- A broken coupling separates recovery groups. Reset each group root once.
    for _,u in ipairs(units) do
      if moved and u.hitched==false then
        local ok,value=pcall(R.reset,getObjectByID(u.id))
        moved=ok and value~=false
      end
    end
    if moved then
      r.still=nil
    else
      r.pending=nil
      Q.cancel(self)
      notify(self,'Reset failed. No new charge.')
    end
    return moved
  end
  function c:policyView()
    local s=self:policyState()
    if not s then return end
    local r=self.survey
    local j=s.job
    local abandon=(j and j.cut-(j.prepaid or 0) or 0)+require('earthFreight/jobs').ABANDON_FEE
    local cash=self.profile.progression.balance
    local totals={full=0,paid=0,covered=0,points=0}
    for _,v in ipairs(s.history) do
      if v.cost and v.charge then
        totals.full,totals.paid=totals.full+v.cost,totals.paid+v.charge
        totals.covered=totals.covered+(v.insurer or v.cost-v.charge)
        totals.points=totals.points+(v.points or 0)
      end
    end
    local driver=self.profile.progression.licence or {}
    local level=licence.index(driver.class) or 1
    local nextLevel=math.max(1,level-1)
    local back=s.notice and licence.get(s.notice.previous)
    local details={}
    local units=(self.ownedParts or R.trial(self)) and R.units(self)
    local current=units and estimate(self,s,units)
    local class=self:rigClass()
    local outstanding={}
    for _,a in ipairs(s.unpriced or {}) do
      table.insert(outstanding,{asset=a.asset,model=a.model,id=a.request,job=a.job,historical=true})
    end
    for key,a in pairs(s.damage) do
      table.insert(outstanding,{asset=key,model=a.model,cost=not a.outdated and a.cost or nil,id=a.request,approved=a.paidId,job=a.job})
    end
    if self.ownedParts or R.trial(self) then
      for i,u in ipairs(units) do
        for _,old in ipairs(s.unpriced or {}) do
          if old.asset==u.key then current.historical=true break end
        end
        local a=r.samples[u.id] or {}
        local live=r.live and r.live[u.key] or {}
        local bill=s.damage[u.key]
        details[i]={id=u.id,key=u.key,model=u.model,raw=live.native,peak=live.peak,previous=live.previous,delta=live.delta,
          cost=bill and bill.cost,held=bill and bill.cost,hitched=u.hitched,status=a.status or {},
          retained=type(bill)=='table' and bill.raw or nil,invoice=live.restored,checking=live.since~=nil}
      end
    end
    local wait=r.still and math.max(0,C.dwell-(self.clock-r.still))
    local mode=r.pending and 'Checking' or not r.speed and 'Waiting' or r.speed>C.speed and 'Moving'
      or wait and wait>0 and 'Stopping' or current and current.reason and 'Insurance' or r.problem and 'Waiting'
      or current and current.units and 'Repair' or 'Insurance'
    return {mode=mode,wait=wait and math.ceil(wait*10)/10,plan=s.plan,confirmed=s.confirmed,billing=s.billing,diagnostics=C.diagnostics,
      maximum=C.maximum,claimPoints=C.deduction,deduction=math.min(C.deduction,s.score),daily=C.daily,reward=C.reward,promotion=C.promotion,
      after=current and current.points==0 and s.score or s.billing and (s.score>0 and s.score<=C.deduction and s.enforcement and C.afterLoss or math.max(0,s.score-C.deduction)) or s.score,
      notice=s.notice,history=s.history,account=s.account,totals=totals,
      events=r.events,restriction=r.reason or r.carHeld and 'Earth terrain hold' or self.insideDepotRigHold and 'Depot assembly',
      nextClass=licence.CLASSES[nextLevel].id,willBlock=class and class>nextLevel,
      qualify=back and {km=math.max(0,back.km-(driver.km or 0)),price=back.price},outstanding=outstanding,
      startExcess=C.excess[level],restoration=C.afterLoss,baseDiscount=math.floor(100*(1-require('earthFreight/home').REPAIR_SHARE)+.5),jobPercent=C.jobCap*100,jobLimit=j and math.floor(j.gross*C.jobCap),
      heldClass=(self.profile.progression.licence or {}).class or 'L',
      review=current and current.assisted and s.billing and s.score>0 and s.score<=C.deduction and s.enforcement,inputError=r.inputError,
      class=class and licence.CLASSES[class].id,score=s.score,
      critical=s.score<=C.critical,red=s.score<=C.red,amber=s.score<=C.amber,
      clean=s.clean,cleanTarget=C.clean,accrued=s.accrued,owed=s.debt+s.repairs,
      job=j,net=j and math.max(0,(self.load and self.load.pay or j.gross)-j.cut+(j.prepaid or 0)),
      current=current,
      refund=self.load and self.load.contract and not self.load.started and self.load.fee or nil,
      abandonCost=math.min(cash,abandon),abandonWaiver=math.max(0,abandon-cash),
      jobDue=j and j.cut-(j.prepaid or 0) or 0,partsPrompt=r.partsPrompt,quote=r.quote,problem=r.problem,repairing=r.pending~=nil,pending=r.pending~=nil,message=r.message,units=details,
      speed=r.speed,ground=r.ground,emergency=r.emergency,illegal=self:policyIllegal(),cash=self.profile.progression.balance}
  end
end
return M
