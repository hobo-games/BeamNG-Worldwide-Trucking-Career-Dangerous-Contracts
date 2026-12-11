local layout = require('earthFreight/depotLayout')
local M = {}
local PREFIX = '5369707269766174'

function M.isStop(stop)
  return stop and stop.type == 'business' and type(stop.id) == 'string' and stop.id:sub(1, #PREFIX) == PREFIX
end

function M.stop(property, owner)
  local data = property and property.depot
  if not data then return end
  local design = layout.savedDesign(data)
  local w = design and design.warehouse or { x = 0, y = 0, heading = 0, width = 26, length = 42 }
  local warehouse = layout.frame(w.x, w.y, 0, w.heading)
  local function point(x, y)
    local px, py = layout.world(warehouse, x, y)
    return layout.geographicPoint(property, px, py)
  end
  local pickup, delivery = point(-w.width / 4, 0), point(w.width / 4, 0)
  -- A new career can build elsewhere while the global route cache still holds earlier measurements.
  local id = PREFIX .. string.format('%08x%08x', math.floor((pickup.latitude + 90) * 1e6),
    math.floor((pickup.longitude + 180) * 1e6))
  return { id = id, type = 'business', name = owner and owner .. ' Freight Depot' or 'Private Freight Depot',
    latitude = pickup.latitude, longitude = pickup.longitude, source = 'private_depot', category = 'warehouse',
    pickup = pickup, delivery = delivery, boost = 1, foundation = data.height,
    flagHeading = (data.heading + w.heading) % 360,
    pickupFlag = point(-w.width / 2 - 1.4, -w.length / 2 - 2),
    deliveryFlag = point(w.width / 2 + 1.4, -w.length / 2 - 2) }
end

return M
