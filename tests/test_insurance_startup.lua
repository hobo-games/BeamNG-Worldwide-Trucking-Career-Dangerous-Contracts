-- Exercise the real adapter and policy together. Only engine services and storage are fakes.
local T=dofile((arg[0]:match('^(.*)[/\\]') or '.')..'/testlib.lua')
local F=require('fixtures')
local C=require('earthFreight/policyConfig')
local Adapter=require('earthFreight/earthAdapter')
T.check(C.enabled,'active by default')
local state,earth={},nil
local truck={}
function truck:getID() return 1 end
function truck:getPath() return '/vehicles/pickup/' end
function truck:getJBeamFilename() return 'pickup' end
function truck:getPosition() return {x=10,y=20,z=30} end
function truck:getDirectionVectorUp() return {z=1} end
function truck:getVelocity() return {length=function() return 0 end,z=0} end
function truck:queueLuaCommand(cmd) assert(loadstring(cmd)) end
function getObjectByID(id) if id==1 then return truck end end
function getPlayerVehicle() return truck end
local adapter=Adapter.new({
  core=function() return {_state=function() return state end} end,
  api=function() return earth end,vehicle=getPlayerVehicle
})
T.check(not adapter:sample().valid,'Earth still starting')
local ready=false
earth={pose=function() return {lat=F.PENRITH.latitude,lon=F.PENRITH.longitude} end,
  ready=function() return ready end,collisionReady=function(x,y,r) return x==10 and y==20 and r==10 end}
T.eq(adapter:placement(),'loading','real readiness helper')
ready=true
T.eq(adapter:placement(),'ready','API available after construction')
state.pending={purpose='teleport'}
T.eq(adapter:placement(),'pending','pending placement')
state.pending=nil
T.check(adapter:colliders(1),'collision API resolves the same local helper')
T.check(not adapter:colliders(2),'vehicle absent')
local function run(c)
  for i=1,18 do c:mount(true) c:tick(.5) end
  T.check(c.state=='READY' and c.arrived and not c.error,'career reaches ready')
  T.check(c.ui.lastFull>=7,'HUD keeps publishing past watchdog')
end
local c,io=F.controller({adapter=adapter})
run(c)
T.check(c:policyActive() and c:view().policy.maximum==20,'policy running')
c:policyMove('Earth teleport',true)
run(c)
T.check(not c.survey.warp and not c.policyFault,'no extra teleport protection')
T.check(c:manualSave(true),'disposable save')
local resumed=F.controller({adapter=adapter,io=io})
run(resumed)
T.check(resumed:policyActive() and resumed:view().policy,'resumed with insurance')
local policy=require('earthFreight/policy')
local function inject(object,key)
  local original=object[key]
  object[key]=function() error('injected '..key) end
  local broken,_,_,_,_,_,logs=F.controller({adapter=adapter})
  run(broken)
  object[key]=original
  T.check(broken.policyFault and not broken:policyActive(),'isolated '..key)
  T.check(not broken:manualSave(true),'protect finances '..key)
  local count=0
  for _,message in ipairs(logs) do
    if message:find('policy_error') and message:find('injected '..key) then count=count+1 end
  end
  T.eq(count,1,'one diagnostic '..key)
end
local failed={diag={event=function() error('logger failure') end}}
local attach=policy.attach
policy.attach=function() error('startup failure') end
require('earthFreight/policyStartup').attach(failed)
T.check(failed.policyFault and not failed:policyActive(),'logger cannot abort startup')
policy.attach=attach
inject(policy,'attach')
inject(C,'configure')

inject(require('earthFreight/repairAssessment'),'observe')
local lookup=getObjectByID
getObjectByID=nil
local healthy=F.controller({adapter=adapter})
run(healthy)
T.check(not healthy.policyFault and healthy.survey.problem=='Waiting for vehicle services.','services pending')
getObjectByID=lookup
run(healthy)
T.check(healthy.survey.polled and healthy:policyActive() and not healthy.policyFault,'subsequent clean controller')
T.done('Insurance startup')
