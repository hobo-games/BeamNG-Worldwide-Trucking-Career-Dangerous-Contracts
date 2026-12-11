local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
local design = require('earthFreight/depotDesigns').classic
local layout = require('earthFreight/depotLayout')
local roads = require('earthFreight/depotRoad')
local scene = require('earthFreight/depotScene')
local count = 20
local function flat() return 15, 15 end
local z, toes = layout.grade(count, flat, design)

local function edge(id, ramp, distance, angle)
  local f = layout.rampFrame(ramp)
  local y = ramp.length + distance
  local ax, ay = layout.world(f, -80, y - (angle or 0))
  local bx, by = layout.world(f, 80, y + (angle or 0))
  return { id = id, ax = ax, ay = ay, bx = bx, by = by, az = 15, bz = 15, ar = 4, br = 4, aj = true, bj = true }
end

for index, ramp in ipairs(design.ramps) do
  local localRoad = edge(ramp.id, ramp, 39, 4)
  T.eq(roads.overlaps(layout.rectangles(count, design), { localRoad }), nil, 'site can sit near ' .. ramp.id .. ' road')
  local path, why = roads.connect(design.ramps, { localRoad }, {}, z, toes, flat)
  T.check(path and path.ramp == index, 'find connector at ' .. ramp.id .. ': ' .. tostring(why))
  if path then
    local first, final = path.sections[1], path.sections[#path.sections]
    T.near(first[1].z, toes[index][1], 0.001, 'connection shares ramp toe elevation')
    T.near(z + final[3].z, 14.98, 0.001, 'ends just below measured road shoulder')
    T.check(roads.contains(path, first[3].x, first[3].y, 0.1), 'connection participates in vehicle clearance')
    local record = layout.clean({ version = 2, layout = design.id, heading = 180, height = 21,
      bays = count, toes = toes, connection = path })
    T.check(record and #record.connection.sections[2] == 5, 'preserve all connection lanes in save')
    T.check(#scene.geometry(count, toes, design, record.connection)[7] > 12, 'connection belongs to the physical mesh')
  end
end

local north = design.ramps[2]
local road = edge('road', north, 35)
local obstructing = edge('through-slab', north, -80)
T.check(roads.overlaps(layout.rectangles(count, design), { obstructing }):find('foundation'), 'slab rejects crossing road')
local skewed = edge('skewed', north, 45, 87)
local bad = roads.connect(design.ramps, { skewed }, {}, z, toes, flat)
T.eq(bad, nil, 'parallel or excessively skewed approaches are not emitted')
road.oneWay = true
T.eq(roads.connect(design.ramps, { road }, {}, z, toes, flat), nil, 'reject single-direction carriageway')
road.oneWay = false
local r = layout.rampFrame(north)
local function near(x, y)
  local ax, ay = layout.world(r, x, north.length + y)
  return { x = ax, y = ay }
end
local footprint = { near(-2, 10), near(2, 10), near(2, 14), near(-2, 14) }
local blocked, why = roads.connect(design.ramps, {road}, {footprint}, z, toes, flat)
T.check(not blocked and why:find('building'), 'connector does not cross mapped building')
local _, unloaded = roads.connect(design.ramps, {road}, {}, z, toes, function() end)
T.check(unloaded:find('Waiting'), 'missing collision is distinct from an invalid grade')
local _, steep = roads.connect(design.ramps, {road}, {}, z, toes, function(_, y)
  local h = 15 + math.max(0, y - north.y - north.length) * 0.11
  return h, h
end)
T.check(steep and steep:find('steep'), 'steep approaches fail')
local fallback = roads.connect(design.ramps, {edge('secondary', design.ramps[4], 58),road}, {footprint}, z, toes, flat)
T.check(fallback and fallback.ramp == 4, 'another side can win when the closest connection is obstructed')

T.done('Terrain-fitted depot road connections')
