local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
local designs = require('earthFreight/depotDesigns')
local layout = require('earthFreight/depotLayout')
local clearance = require('earthFreight/depotClearance')
local scene = require('earthFreight/depotScene')
local fleet = require('earthFreight/fleet')
local home = require('earthFreight/home')
local count = fleet.BOUGHT_SLOTS * home.CORP_MAX
local function flat() return 14, 14 end

for _, id in ipairs(designs.ORDER) do
  local d = designs[id]
  local issues = clearance.validate(d, count)
  T.eq(#issues, 0, id .. ' dimensions and occupied parking clearances: ' .. table.concat(issues, ', '))
  local z, toes = layout.grade(count, flat, d)
  T.near(z, 14.20, 0.001, id .. ' fits a level pad')
  T.eq(#toes, 4, id .. ' fits all four ramps')
  local moving, fixed = 0, 0
  layout.grade(count, function() moving = moving + 1; return flat() end, d, true)
  layout.grade(count, function() fixed = fixed + 1; return flat() end, d)
  T.check(moving * 2 < fixed, id .. ' uses less than half the sampling while moving')

  local mesh = scene.geometry(count, toes, d)
  T.check(#mesh[1] > 230, id .. ' meshes all approaches')
  T.check(#mesh[4] >= count*2, id .. ' marks each bay')
  T.eq(#layout.fence(count, d), 8, id .. ' splits all four sides around their driveway')
  for _, ramp in ipairs(d.ramps) do
    local rf = layout.rampFrame(ramp)
    for _, run in ipairs(layout.fence(count, d)) do
      local endX, endY = layout.world(layout.frame(run.x, run.y, 0, run.heading), 0, run.length)
      local ax, ay = layout.localPoint(rf, run.x, run.y)
      local bx, by = layout.localPoint(rf, endX, endY)
      T.check(not layout.segment({ {-ramp.width / 2, -0.25, ramp.width / 2, ramp.length} }, ax, ay, bx, by, 0),
        id .. ' fence leaves the ' .. ramp.id .. ' ramp and transition open')
    end
  end
  for _, q in ipairs(mesh[4]) do
    local a, b, c = q[1], q[2], q[3]
    T.check((b.x-a.x)*(c.y-a.y) - (b.y-a.y)*(c.x-a.x) > 0, id .. ' marking has outward winding')
  end

  for _, path in ipairs(clearance.paths(d)) do
    local occupied = {}
    for _, o in ipairs(clearance.occupied(d, count)) do if o.label ~= path.bay then occupied[#occupied+1] = o end end
    if not path.warehouse then occupied[#occupied+1] = clearance.envelope(d.warehouse, 'warehouse') end
    local ok, hit = clearance.sweep(path.points, path.vehicle, occupied)
    T.check(ok, id .. ' ' .. path.name .. ': ' .. tostring(hit))
  end
end

local old = layout.clean({ version = 1, bays = count, heading = 90, height = 16,
  toes = { { -0.1, -0.2, -0.3, -0.4, -0.5 }, { -0.6, -0.7, -0.8, -0.9, -1 } } })
T.check(old and old.version == 1 and not old.layout, 'existing two-ramp depot keeps its original layout and toe profile')
T.eq(layout.clean({ version = 2, bays = count, heading = 0, height = 16, layout = 'unknown' }), nil, 'unknown layouts are not constructed')

for _, id in ipairs({ 'classic', 'industrial', 'fleet', 'logistics', 'truckstop' }) do
  local revised, original = layout.design(id, 3), layout.design(id, 2)
  T.check(revised.width * revised.length < original.width * original.length * 0.66, id .. ' has a materially smaller slab')
  T.eq(revised.warehouse.width, original.warehouse.width, id .. ' keeps warehouse width')
  T.eq(revised.warehouse.length, original.warehouse.length, id .. ' keeps warehouse length')
  local prior, parked = layout.parking(20, original), layout.parking(20, revised)
  for index, bay in ipairs(parked) do
    T.eq(bay.id, prior[index].id, id .. ' preserves bay identity')
    T.eq(bay.length, prior[index].length, id .. ' preserves bay length')
    T.eq(bay.width, prior[index].width, id .. ' preserves bay width')
  end
  T.eq(#clearance.validate(revised, 20), 0, id .. ' compact geometry passes static checks')
  for _, route in ipairs(clearance.paths(revised)) do
    local obstacles = {}
    for _, object in ipairs(clearance.occupied(revised, 20)) do
      if object.label ~= route.bay then obstacles[#obstacles + 1] = object end
    end
    if not route.warehouse then obstacles[#obstacles + 1] = clearance.envelope(revised.warehouse, 'warehouse') end
    for _, line in ipairs(layout.fence(20, revised)) do
      local x, y = layout.world(layout.frame(line.x, line.y, 0, line.heading), 0, line.length / 2)
      obstacles[#obstacles + 1] = clearance.envelope({ x = x, y = y, width = 0.3, length = line.length, heading = line.heading }, 'fence')
    end
    local ok, blocker = clearance.sweep(route.points, route.vehicle, obstacles)
    T.check(ok, id .. ' ' .. route.name .. ' clears occupied bays, buildings and fences ' .. tostring(blocker or ''))
  end
  local property = { latitude = -19.25, longitude = 146.77, depot = { heading = 44, version = 3, bays = 20, layout = id } }
  T.eq(#layout.homePads(property, 50, 3.2), 3, id .. ' provides deterministic assembly alternatives')
  T.eq(#layout.homePads(property, 100, 4), 0, id .. ' rejects an oversized rig')
end
T.done('Depot templates and occupied swept paths')
