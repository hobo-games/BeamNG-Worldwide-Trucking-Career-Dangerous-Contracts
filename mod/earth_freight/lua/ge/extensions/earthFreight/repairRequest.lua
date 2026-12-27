-- Save a valid quote before reset. Post payment and points only after verification.
local L=require('earthFreight/policyLedger')
local R=require('earthFreight/rigSurvey')
local M={}
local function copy(x)
  if type(x)~='table' then return x end
  local y={}
  for k,v in pairs(x) do y[k]=copy(v) end
  return y
end

-- The race vehicle is temporary. Persist against the parked career, never its pose.
function M.save(c,units)
  local r=c.survey
  r.committing=units
  local ok,result=pcall(function()
    if c.trial then
      local saved=copy(assert(c.store.current))
      saved.progression=copy(c.profile.progression)
      return c:record(saved)
    end
    return c:manualSave(true)
  end)
  r.committing=nil
  if not ok then c.diag:event('repair_save',result,'E') end
  return ok and result
end

function M.summary(s,units,cash,class,atHome)
  local first,paid,total,waiting=nil,nil,0,false
  local ids,names,components={},{},{}
  for i,u in ipairs(units) do
    local a=s.damage[u.key]
    ids[i]=u.key
    names[i]=u.name or (u.model or 'Vehicle'):gsub('_',' '):gsub('^%l',string.upper)
    if a then
      if first and (first.job~=a.job or first.paidId~=a.paidId) then
        return {reason='Separate the units with different outstanding repair terms.',waiting=true}
      end
      first=first or a
      paid=a.paidId
      if a.cost==nil or a.outdated then waiting=true else total=total+a.cost end
      components[#components+1]={asset=u.key,raw=a.raw,cost=a.cost}
    end
  end
  if not first then return {} end
  local q
  if paid then
    q={id=paid,retry=true,cost=total,plan=first.plan,job=first.job}
  elseif not waiting then
    q=L.quote(s,first.request,first.plan,total,first.job,cash,class,atHome)
    if not q then return {waiting=true,reason='Original contract unavailable. Invoice retained.'} end
  else
    q={waiting=true,id=first.request,plan=first.plan,job=first.job}
  end
  q.signature,q.units,q.components=R.signature(units),ids,components
  q.vehicle=table.concat(names,' + ')
  return q
end

function M.holdInput(c)
  local filter=core_input_actionFilter
  if not filter or not filter.setGroup or not filter.addAction then return end
  local group='earthFreightRepair'
  filter.setGroup(group,{'accelerate','throttle','steering','steer_left','steer_right','toggleWalkingMode','switch_next_vehicle','switch_previous_vehicle'})
  c.survey.inputGroup=group
  filter.addAction(0,group,true)
end

function M.cancel(c)
  if c.survey.inputGroup and core_input_actionFilter then
    core_input_actionFilter.addAction(0,c.survey.inputGroup,false)
    c.survey.inputGroup=nil
  end
end

function M.begin(c,s,units,q)
  if q.waiting or not q.units then return false,q.reason or 'No outstanding repair damage.' end
  if not q.retry then q.id=L.request(s,units) end
  c.survey.quote=q
  return true
end

-- Only a verified reset (or an already restored body) can settle the
-- saved quote. Old builds may already have paid for an unverified reset.
function M.complete(c,units,tx)
  local s,p=c:policyState(),c.profile.progression
  local q=tx.q
  local previous=copy(p)
  if not q.retry then
    local before=p.licence and p.licence.class or 'L'
    q.at=c.now()
    if q.licence~=before then return false end
    q.licence=nil
    local posted,created=L.post(s,p,q,tx.full,c:atHome())
    if not created then return false end
    if posted.downgraded then
      s.notice={id=q.id,previous=before,current=p.licence and p.licence.class or 'L',points=s.score}
    end
  end
  for _,u in ipairs(units) do
    local a=s.damage[u.key]
    if a and a.paidId==q.id then
      s.damage[u.key]=nil
      if u.out then u.out.damage,u.asset.damage,u.out.baseline,u.out.settleCarried=0,nil,nil,0 end
    end
  end
  if not c.trial then
    c.owedDamage,c.rawDamage,c.quote,c.lastDamage=0,nil,nil,nil
    c.settleBaseline,c.settleCarried=nil,0
  end
  if not M.save(c,units) then
    c.profile.progression=previous
    return false
  end
  c.survey.live={}
  return true
end
return M
