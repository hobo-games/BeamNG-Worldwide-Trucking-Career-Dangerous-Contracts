-- Keep the optional survey outside the career's fatal error boundary. A failed
-- session may still display the career, but must never write degraded finances.
local M={}
local function unavailable() return false end
local function inactive() end
local function fail(c,stage,why)
  if c.policyFault then return end
  c.policyFault='Insurance unavailable. Saving paused. Check beamng.log and reload the extension.'
  pcall(function() c.diag:event('policy_error',stage..': '..tostring(why),'E') end)
  if c.policyRelease then
    local ok,err=pcall(c.policyRelease,c)
    if not ok then pcall(function() c.diag:event('policy_release_error',err,'E') end) end
  end
  c.survey={}
  c.policyActive,c.policyAction=unavailable,unavailable
  c.policyDrive,c.policyStart,c.policyRelease,c.policyMove=inactive,inactive,inactive,inactive
  c.policyState,c.policyView,c.policyIllegal=inactive,inactive,inactive
  c.policyObserve,c.retireBill,c.configurePolicy=inactive,inactive,inactive
  if c.toast then pcall(c.toast,c,'warning','Insurance',c.policyFault,10) end
end

local function guard(c,name)
  local action=assert(c[name],name)
  c[name]=function(self,...)
    local ok,result=pcall(action,self,...)
    if ok then return result end
    fail(self,name,result)
  end
end

function M.attach(c)
  local ok,why=pcall(function()
    local config=require('earthFreight/policyConfig')
    require('earthFreight/policy').attach(c)
    function c:configurePolicy()
      if config.enabled then config.configure(self.configuration) end
    end
    -- Observation also runs from parts checks and save preparation,
    -- outside policyTick. HUD rendering and Earth events have separate callers.
    for _,name in ipairs({'configurePolicy','policyObserve','policyTick','policyView','policyMove','policyDrive','policyAction'}) do
      guard(c,name)
    end
  end)
  if not ok then fail(c,'attach',why) end
end
return M
