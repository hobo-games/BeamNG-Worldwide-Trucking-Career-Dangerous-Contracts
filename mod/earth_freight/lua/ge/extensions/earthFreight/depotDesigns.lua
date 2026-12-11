-- Depot templates use metres, with the front towards local +Y.
local M = { DEFAULT = 'classic', ORDER = { 'classic', 'industrial', 'fleet', 'logistics', 'truckstop' } }

local function building(x, y, width, length, height, heading)
  return { x = x, y = y, width = width, length = length, height = height, heading = heading or 0 }
end

local function row(id, x, y, dx, dy, heading)
  return { id = id, x = x, y = y, dx = dx, dy = dy, heading = heading }
end

local function containers(x, y, count, heading)
  local objects = {}
  for i = 1, count do
    objects[i] = building(x + (i - 1) * 4, y, 2.6, 12.2, 2.9, heading)
  end
  return objects
end

M.classic = {
  name = 'Classic Compound', description = 'Perimeter bays, west warehouse, open yard and east assembly lane.',
  width = 232, length = 242, warehouse = building(-81, -18, 26, 42, 8), assembly = building(39, -5, 20, 88, 0),
  parking = { row('E', 96, -66.5, 0, 7, 270) }, containers = containers(-92, 45, 4),
  west = 78, east = 88,
}
M.industrial = {
  name = 'Industrial Depot', description = 'Warehouse and office form an L around a yard with separate container storage.',
  width = 238, length = 242, warehouse = building(-85, 14, 26, 42, 8), office = building(-65, 79, 30, 13, 4.2),
  assembly = building(40, -4, 20, 88, 0), parking = { row('E', 99, -66.5, 0, 7, 270) },
  containers = containers(-96, -64, 5), west = -84, east = 88,
}
M.fleet = {
  name = 'Fleet Operations Centre', description = 'Facing parking blocks share a wide fleet aisle beside the workshop.',
  width = 244, length = 254, warehouse = building(-91, -12, 26, 44, 8),
  assembly = building(-42, -4, 20, 90, 0),
  parking = { row('N', 36, 55, 7, 0, 180), row('S', 36, -55, 7, 0, 0) },
  west = 85, east = 0,
}
M.logistics = {
  name = 'Freight Logistics Terminal', description = 'Container stacks and handling pad sit apart from truck parking.',
  width = 252, length = 256, warehouse = building(-94, -43, 26, 42, 8),
  assembly = building(44, 0, 20, 90, 0), parking = { row('E', 105, -66.5, 0, 7, 270) },
  containers = containers(-109, 48, 8), handling = building(-77, 74, 62, 22, 0), west = 103, east = 90,
}
M.truckstop = {
  name = 'Truck Stop', description = 'Two blocks of angled pull-through bays between parallel aisles.',
  width = 254, length = 272, warehouse = building(-94, -34, 26, 42, 8),
  assembly = building(-42, -2, 20, 90, 0),
  parking = { row('N', 84, 29, 0, 9.5, 45), row('S', 84, -29, 0, -9.5, 135) },
  office = building(-84, 54, 24, 14, 4.2), west = 93, east = 0,
}

local function finish(d, id, version)
  d.id, d.front, d.version = id, 0, version
  d.ramps = {
    { id = 'south', x = 0, y = -d.length / 2, heading = 180 },
    { id = 'north', x = 0, y = d.length / 2, heading = 0 },
    { id = 'west', x = -d.width / 2, y = d.west, heading = 270 },
    { id = 'east', x = d.width / 2, y = d.east, heading = 90 },
  }
  for _, ramp in ipairs(d.ramps) do ramp.width, ramp.length = 24, 42 end
  d.circulation = {
    { -12, -d.length / 2, 12, d.length / 2 },
    { -d.width / 2, d.west - 12, -12, d.west + 12 },
    { 12, d.east - 12, d.width / 2, d.east + 12 },
  }
  d.assembly.configurations = {
    aDouble = { 'tractor', 'trailer-a', 'dolly', 'trailer-b' },
    bDouble = { 'tractor', 'trailer-a', 'trailer-b' },
  }
  d.assembly.spawns = {
    { id = 'tractor', x = d.assembly.x, y = d.assembly.y + 31, heading = 0 },
    { id = 'trailer-a', x = d.assembly.x, y = d.assembly.y + 14, heading = 0 },
    { id = 'dolly', x = d.assembly.x, y = d.assembly.y - 3, heading = 0 },
    { id = 'trailer-b', x = d.assembly.x, y = d.assembly.y - 23, heading = 0 },
  }
end

local compact = {
  classic = {
    width = 166, length = 190, warehouse = building(-53, -2, 26, 42, 8), assembly = building(28, -18, 20, 88, 0),
    parking = { row('E', 65, -66.5, 0, 7, 270) }, containers = containers(-77, -70, 4), west = 76, east = 82,
  },
  industrial = {
    width = 172, length = 194, warehouse = building(-55, 0, 26, 42, 8), assembly = building(28, -18, 20, 88, 0),
    parking = { row('E', 67, -66.5, 0, 7, 270) }, office = building(-56, 65, 30, 13, 4.2),
    containers = containers(-83, -69, 5), west = 84, east = 83,
  },
  fleet = {
    width = 184, length = 184, warehouse = building(-59, -8, 26, 44, 8), assembly = building(-25, -18, 20, 90, 0),
    parking = { row('N', 23, 56, 7, 0, 180), row('S', 23, -56, 7, 0, 0) }, west = 76, east = 0,
  },
  logistics = {
    width = 176, length = 200, warehouse = building(-55, -10, 26, 42, 8), assembly = building(28, -18, 20, 90, 0),
    parking = { row('E', 69, -66.5, 0, 7, 270) }, containers = containers(-76, -92, 8),
    handling = building(-49, 62, 62, 22, 0), west = 90, east = 83,
  },
  truckstop = {
    width = 182, length = 238, warehouse = building(-62, -20, 26, 42, 8), assembly = building(-26, -18, 20, 90, 0),
    parking = { row('N', 62, 27, 0, 8.8, 45), row('S', 62, -27, 0, -8.8, 135) },
    office = building(-65, 58, 24, 14, 4.2), west = 88, east = 0,
  },
}

for _, id in ipairs(M.ORDER) do
  finish(M[id], id, 2)
  local d = compact[id]
  d.name, d.description = M[id].name, M[id].description
  finish(d, id, 3)
end
M.compact = compact

return M
