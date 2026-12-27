-- The persistent bill lives under the depot identity. Live readings only describe
-- the current physical incarnation and are never added a second time on reload.
local pricing=require('earthFreight/pricing')
local R=require('earthFreight/rigSurvey')
local workshop=require('earthFreight/workshop')
local M={}
function M.cost(s,key)
  local a=s.damage[key]
  if type(a)=='table' then return a.cost or 0 end
  return a or 0
end
function M.event(c,line)
  local r=c.survey
  r.events=r.events or {}
  table.insert(r.events,1,string.format('%.1f  %s',c.clock or 0,line))
  if #r.events>14 then table.remove(r.events) end
  if c.diag then c.diag:event('rig',line) end
end
-- Read the same settle-adjusted sample used by workshop and trailer storage.
local function sample(c,u)
  local v=getObjectByID and getObjectByID(u.id)
  if getObjectByID and (not v or v:getJBeamFilename()~=u.model) then return end
  if not u.out and getPlayerVehicle and getPlayerVehicle(0)~=v then return end
  if u.out or c.trial then
    local a=c.garage:inspect(u.id)
    if not a or a.id~=u.id then return end
    if not u.out then return a.damage end
    c:readTrailerDamage(u.out,a.damage)
    return u.out.damage
  end
  local cached=c.survey.workshop
  if cached and cached.at==c.clock and cached.id==u.id then return cached.damage end
  local a=c:vehicleDamage()
  if a and a.id==u.id then return a.damage end
end

local function observe(c,s,u)
  local r,key=c.survey,u.key
  local a=s.damage[key]
  local live=r.live[key]
  if not live or live.id~=u.id or live.model~=u.model then
    live={id=u.id,model=u.model}
    r.live[key]=live
    -- Legacy Career readings without an invoice don't identify a dollar amount.
    if a and not a.paidId and (not a.cost or a.outdated) then
      s.unpriced=s.unpriced or {}
      table.insert(s.unpriced,{asset=key,model=a.model,raw=a.raw,failure=a.failure,
        plan=a.plan,job=a.job,request=a.request})
      a.outdated=nil
      if not a.cost then s.damage[key],a=nil,nil end
    end
    M.event(c,key..' @'..u.id..' assessment '..tostring(a and a.cost or 0))
  end
  if a and a.paidId then return end
  -- 2.1.0 wrote a rig class when it valued a sample. Undo only an exact
  -- historical half-price match, leaving native and ambiguous invoices intact.
  if a and a.class and not a.nativeCount and not a.legacy then
    local worth=u.worth or c:carValueOf(u.id)
    if worth then
      local original=pricing.repairCost(a.raw,worth)
      if original>0 and a.cost==require('earthFreight/home').repairTotal(original,true) then
        a.cost=original
      end
      a.class=nil
    end
  end
  if a and a.cost==0 then s.damage[key],a=nil,nil end
  local job=not c.trial and s.job and s.job.id or nil
  if a and a.job~=job then
    a.job,a.request,r.quote=job,nil,nil
  end
  local raw=sample(c,u)
  if not raw or raw<0 or raw~=raw or raw==math.huge then return end
  local carried=c.trial and 0 or u.asset and (u.asset.damage or 0) or (c.owedDamage or 0)
  local before=live.native
  if workshop.resetDrop(before,raw)>0 then
    carried=math.max(carried,(live.total or before)-raw)
    if u.asset then u.asset.damage=carried elseif not c.trial then c.owedDamage=carried end
  end
  live.native,live.total=raw,raw+carried
  if raw>(live.peak or 0) then
    live.previous=live.peak or 0
    live.peak,live.delta=raw,raw-live.previous
  end
  if a and raw<pricing.REPAIR_MIN_DAMAGE and (not before or live.reset or raw==0 and before>0) then
    -- A settle offset can hide damage. Confirm restoration against the physical reading.
    local physical=c.garage:inspect(u.id)
    live.restored=physical and physical.id==u.id and physical.damage<pricing.REPAIR_MIN_DAMAGE
  end
  -- Driving can resume with the old bill. Assess subsequent impacts normally.
  if live.restored and before and raw>before then live.restored=nil end
  live.reset=nil
  if live.restored or a and live.total<=a.raw then return end
  if live.total<pricing.REPAIR_MIN_DAMAGE then return end
  local worth=u.worth
  if not u.out and not c.trial then worth=c:carValueOf(u.id) end
  local cost=pricing.repairCost(live.total,worth)
  if cost==0 or a and a.cost and cost<a.cost then return end
  if not a then
    a={model=u.model,plan=s.plan,job=job}
    s.damage[key]=a
  end
  if a.cost~=cost then r.quote=nil end
  if raw==0 and carried>0 then
    local physical=c.garage:inspect(u.id)
    live.restored=physical and physical.id==u.id and physical.damage<pricing.REPAIR_MIN_DAMAGE
  end
  r.dirty=true
  a.cost,a.raw=cost,live.total
end

function M.observe(c,s,units)
  local r=c.survey
  r.live=r.live or {}
  local seen={}
  for _,u in ipairs(units) do
    seen[u.key]=true
    observe(c,s,u)
  end
  for key in pairs(r.live) do if not seen[key] then r.live[key]=nil end end
end
function M.attach(c)
  function c:policyMove(source)
    if not self:policyActive() or not self.ownedParts or self.hire or self:ownAircraft() then return end
    local r=self.survey
    if not r.pending then require('earthFreight/repairRequest').cancel(self) end
    M.event(self,source..' '..R.key(self))
    r.samples,r.waiting,r.polled,r.still,r.quote={}, {},nil,nil,nil
  end
  function c:policyObserve(units)
    if not units then self.survey.workshop=nil end
    local s=self:policyState()
    if s and R.trial(self) and not self.survey.committing and not self.survey.pending then return M.observe(self,s,R.units(self)) end
    if self.survey.committing or self.depotVehicleSwitch or not s or not self.ownedParts or not self.vehicleProvided or self.survey.pending
      or self.pendingCar or self.hire or self.onFoot or self:jobCarParked() then return end
    R.identify(self,s)
    M.observe(self,s,units or R.units(self))
    self.survey.workshop=nil
  end
  function c:saveRepairOnExit()
    if not self:policyActive() or self.state~='READY' or self:saveProblem() then return end
    self:policyObserve()
    if self.survey.dirty then self:manualSave('automatic') end
  end
  function c:retireBill(prefix,id)
    local s=self:policyState()
    if not s or not id then return end
    s.damage[prefix..id]=nil
    if self.survey.live then self.survey.live[prefix..id]=nil end
  end
  function c:policyCost(key,raw,worth)
    local s=self:policyState()
    key=key or R.key(self)
    if s and s.damage[key] then return s.damage[key].paidId and 0 or M.cost(s,key) end
    return pricing.repairCost(raw,worth)
  end
end
return M
