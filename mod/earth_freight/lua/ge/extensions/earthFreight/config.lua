local location = require('earthFreight/location')
local M = { FILE = '/settings/earthFreight/config.json' }
-- Penrith, NSW: on the edge of Sydney, with the Blue Mountains next door. The place list is built
-- around it. Players choose their own start with Start here; a base in config.json fixes one.
M.START_PLACE = 'gn2153471'
M.START_TOWN = 'Penrith'
M.START = { latitude = -33.75, longitude = 150.7 }

M.points={licenceMaxPoints=20,licenceClaimDeduction=1,licenceCleanRecoveryPoints=1,
  licenceCleanRecoveryKm=100,licenceDailyRecoveryPoints=1,licenceStartingPoints=20,
  licenceRestorationPercent=50,licencePromotionPercent=20,
  excessL=500,excessC=1000,excessLC=2000,excessLR=4000,excessMR=7500,excessHR=15000,
  excessHC=30000,excessMC=50000,excessRT=50000}
function M.defaults()
  -- Each caller receives a fresh table. There is no base: the player picks their start with Start
  -- here. A base in config.json makes every new game start there, which is handy for testing.
  -- autoGps sets BeamNG.Earth's GPS to the drop-off when a load is bought.
  local result={
    resumeRadiusMetres = 50,
    autoGps = true,
  }
  for key,n in pairs(M.points) do result[key]=n end
  return result
end

function M.validate(data)
  if type(data) ~= 'table' or (data.base ~= nil and not location.valid(data.base)) then return nil, 'base_coordinates' end
  local radius = data.resumeRadiusMetres == nil and 50 or data.resumeRadiusMetres
  if not location.finite(radius) or radius < 1 or radius > 1000 then return nil, 'verification_radius' end
  if data.autoGps ~= nil and type(data.autoGps) ~= 'boolean' then return nil, 'auto_gps' end
  if data.specialDelivery ~= nil and type(data.specialDelivery) ~= 'boolean' then return nil, 'special_delivery' end
  -- specialDelivery: true shows the special delivery (special.lua) in single player while it is hidden.
  local result={ base = data.base and location.copy(data.base), resumeRadiusMetres = radius, autoGps = data.autoGps ~= false,
    specialDelivery = data.specialDelivery == true or nil }
  for key,n in pairs(M.points) do
    local v=data[key]
    if v==nil then v=n end
    if not location.finite(v) or v<1 or v~=math.floor(v) or v>1000000 then return nil,key end
    result[key]=v
  end
  if data.licenceStartingPoints==nil then result.licenceStartingPoints=result.licenceMaxPoints end
  if result.licenceRestorationPercent>100 or result.licencePromotionPercent>100 or
      result.licenceStartingPoints>result.licenceMaxPoints then return nil,'licence_points' end
  return result
end

function M.load(io)
  local existsOK, exists = pcall(io.exists, M.FILE)
  if not existsOK or type(exists) ~= 'boolean' then return nil, 'configuration_unreadable' end
  if not exists then return M.defaults() end
  -- A present but invalid/unreadable override must never be ignored or replaced.
  local ok, data = pcall(io.read, M.FILE)
  if not ok or data == nil then return nil, 'configuration_unreadable' end
  return M.validate(data)
end

return M
