-- Metres in a depot-local frame. +Y is the heading that was saved with the base.
local location = require('earthFreight/location')
local designs = require('earthFreight/depotDesigns')
local M = {
  VERSION = 3, MAX_CONNECTION = 75, HALF_WIDTH = 74, HALF_LENGTH = 75, DEPTH = 5, RAMP_HALF = 12, RAMP_LENGTH = 42,
  SAMPLE_SPACING = 6, MAX_RELIEF = 4, SLAB_CLEARANCE = 0.20, OBSTRUCTION = 0.25,
  MAX_GRADE = 0.10, MAX_CROSS_GRADE = 0.06, EDGE_TOLERANCE = 0.12, LOAD_RADIUS = 700, UNLOAD_RADIUS = 900,
  BAY_LENGTH = 28, BAY_WIDTH = 6, WAREHOUSE_HALF_WIDTH = 14, WAREHOUSE_HALF_LENGTH = 18,
  DOOR_WIDTH = 10, DOOR_HEIGHT = 6.5, ROOF_HEIGHT = 8, RAMP_LANES = 4,
}

function M.halfLength(count)
  return math.max(M.HALF_LENGTH, math.ceil(count / 2) * M.BAY_WIDTH / 2 + 38)
end

function M.design(id, version)
  local choices = version == M.VERSION and designs.compact or designs
  return type(id) == 'string' and choices[id] and choices[id].id == id and choices[id] or nil
end

function M.savedDesign(data)
  return data and data.version ~= 1 and M.design(data.layout, data.version) or nil
end

function M.options()
  local choices = {}
  for _, id in ipairs(designs.ORDER) do
    local d = M.design(id, M.VERSION)
    choices[#choices + 1] = { id = id, name = d.name, description = d.description, width = d.width, length = d.length }
  end
  return choices
end

M.DEFAULT = designs.DEFAULT

function M.clean(p)
  if type(p) ~= 'table' or (p.version ~= 1 and p.version ~= 2 and p.version ~= M.VERSION) or not location.finite(p.heading)
      or p.heading < 0 or p.heading >= 360 or not location.finite(p.height) or math.abs(p.height) > 12000
      or not location.finite(p.bays) or p.bays < 1 or p.bays > 60 or p.bays % 1 ~= 0 then return nil end
  local d = M.savedDesign(p)
  if p.version ~= 1 and not d then return nil end
  local ramps = M.ramps(p.bays, d or nil)
  local result = { version = p.version, layout = d and d.id or nil, heading = p.heading, height = p.height, bays = p.bays, toes = {} }
  for side, ramp in ipairs(ramps) do
    local row = type(p.toes) == 'table' and p.toes[side]
    if type(row) ~= 'table' then return nil end
    result.toes[side] = {}
    for i = 1, M.RAMP_LANES + 1 do
      local z = row[i]
      if not location.finite(z) or math.abs(z) > ramp.length * M.MAX_GRADE then return nil end
      result.toes[side][i] = z
    end
  end
  if d and p.connection ~= nil then
    local road = p.connection
    if type(road) ~= 'table' or type(road.ramp) ~= 'number' or not ramps[road.ramp]
        or type(road.sections) ~= 'table' or #road.sections < 2 or #road.sections > 28 then return nil end
    result.connection = { ramp = road.ramp, sections = {} }
    local function cleanPoint(v)
      local limit = math.max(d.width, d.length) / 2 + M.RAMP_LENGTH + M.MAX_CONNECTION + 15
      if type(v) ~= 'table' or not location.finite(v.x) or not location.finite(v.y) or not location.finite(v.z)
          or math.abs(v.x) > limit or math.abs(v.y) > limit or math.abs(v.z) > 16 then return end
      return { x = v.x, y = v.y, z = v.z }
    end
    for i, section in ipairs(road.sections) do
      if type(section) ~= 'table' then return nil end
      local row = {}
      for lane = 1, M.RAMP_LANES + 1 do
        row[lane] = cleanPoint(section[lane])
        if not row[lane] then return nil end
      end
      result.connection.sections[i] = row
    end
  end
  return result
end

function M.frame(x, y, z, heading)
  local angle = math.rad(heading)
  return { x = x, y = y, z = z, c = math.cos(angle), s = math.sin(angle) }
end

function M.world(f, x, y, z)
  return f.x + f.c * x + f.s * y, f.y - f.s * x + f.c * y, f.z + (z or 0)
end

function M.localPoint(f, x, y)
  local dx, dy = x - f.x, y - f.y
  return f.c * dx - f.s * dy, f.s * dx + f.c * dy
end

function M.geographicLocal(property, p)
  local metres = location.distance(property, p)
  if not metres then return end
  local azimuth = location.bearing(property, p) or property.depot.heading
  local heading = math.rad(azimuth - property.depot.heading)
  return math.sin(heading) * metres, math.cos(heading) * metres
end

function M.geographicPoint(property, x, y)
  return location.destination(property, property.depot.heading + math.deg(math.atan2(x, y)), math.sqrt(x*x + y*y))
end

function M.distanceToFootprint(property, p)
  local x, y = M.geographicLocal(property, p)
  if not x then return end
  local b = property.depot
  local closest = math.huge
  for _, r in ipairs(M.rectangles(b.bays, M.savedDesign(b))) do
    local dx, dy = math.max(r[1] - x, 0, x - r[3]), math.max(r[2] - y, 0, y - r[4])
    closest = math.min(closest, math.sqrt(dx*dx + dy*dy))
  end
  return closest
end

-- A staging point beyond a ramp leaves room for the stock trailer restore to run behind the tractor.
function M.resumeApproaches(property, saved)
  local b, candidates = property.depot, {}
  for _, ramp in ipairs(M.ramps(b.bays, M.savedDesign(b))) do
    local f = M.rampFrame(ramp)
    for _, across in ipairs({ 0, -18, 18 }) do
      local x, y = M.world(f, across, ramp.length + 52)
      local p = M.geographicPoint(property, x, y)
      candidates[#candidates + 1] = { point = p, ramp = ramp.id, distance = location.distance(saved, p) }
    end
  end
  table.sort(candidates, function(a, b)
    if a.distance ~= b.distance then return a.distance < b.distance end
    return a.ramp < b.ramp
  end)
  return candidates
end

function M.dimensions(count, d)
  if d then return d.width / 2, d.length / 2 end
  return M.HALF_WIDTH, M.halfLength(count)
end

function M.ramps(count, d)
  if d then return d.ramps end
  local y = M.halfLength(count)
  return {
    { id = 'south', x = 0, y = -y, heading = 180, width = 2 * M.RAMP_HALF, length = M.RAMP_LENGTH },
    { id = 'north', x = 0, y = y, heading = 0, width = 2 * M.RAMP_HALF, length = M.RAMP_LENGTH },
  }
end

function M.rampFrame(ramp)
  return M.frame(ramp.x, ramp.y, 0, ramp.heading)
end

-- Edge runs leave each ramp its full width and an extra metre on both sides.
function M.fence(count, d)
  local w, h = M.dimensions(count, d)
  local edges = {
    { x = -w, y = -h, heading = 90, length = 2*w, id = 'south' },
    { x = w, y = h, heading = 270, length = 2*w, id = 'north' },
    { x = -w, y = h, heading = 180, length = 2*h, id = 'west' },
    { x = w, y = -h, heading = 0, length = 2*h, id = 'east' },
  }
  local lines = {}
  for _, e in ipairs(edges) do
    local f = M.frame(e.x, e.y, 0, e.heading)
    local start = 0
    for _, ramp in ipairs(M.ramps(count, d)) do
      if e.id == ramp.id then
        local _, m = M.localPoint(f, ramp.x, ramp.y)
        local before = math.max(0, m - ramp.width/2 - 1)
        if before > 0 then
          lines[#lines + 1] = { x = e.x, y = e.y, heading = e.heading, length = before }
        end
        start = math.min(e.length, m + ramp.width/2 + 1)
        break
      end
    end
    if start < e.length then
      local x, y = M.world(f, 0, start)
      lines[#lines + 1] = { x = x, y = y, heading = e.heading, length = e.length - start }
    end
  end
  return lines
end

function M.rectangles(count, d)
  local x, y = M.dimensions(count, d)
  local rects = { { -x, -y, x, y } }
  for _, ramp in ipairs(M.ramps(count, d)) do
    local f, half = M.rampFrame(ramp), ramp.width / 2
    local a, b = M.world(f, -half, 0)
    local c, e = M.world(f, half, ramp.length)
    rects[#rects + 1] = { math.min(a, c), math.min(b, e), math.max(a, c), math.max(b, e) }
  end
  return rects
end

function M.radius(count, d, connection)
  local radius = 0
  for _, r in ipairs(M.rectangles(count, d)) do
    radius = math.max(radius, math.sqrt(math.max(r[1]^2, r[3]^2) + math.max(r[2]^2, r[4]^2)))
  end
  return radius + (connection and M.MAX_CONNECTION + 15 or 0)
end

local function within(r, x, y, pad)
  return x >= r[1] - pad and x <= r[3] + pad and y >= r[2] - pad and y <= r[4] + pad
end

function M.contains(rects, x, y, pad)
  for _, r in ipairs(rects) do
    if within(r, x, y, pad or 0) then return true end
  end
  return false
end

-- Clip a segment against an axis-aligned rectangle, including boundary touch.
local function clip(low, high, start, delta, first, last)
  if math.abs(delta) < 1e-8 then
    if start < low or start > high then return end
    return first, last
  end
  local a, b = (low - start) / delta, (high - start) / delta
  first, last = math.max(first, math.min(a, b)), math.min(last, math.max(a, b))
  if first <= last then return first, last end
end

function M.segment(rects, ax, ay, bx, by, pad)
  for _, r in ipairs(rects) do
    local first, last = clip(r[1] - pad, r[3] + pad, ax, bx - ax, 0, 1)
    if first and clip(r[2] - pad, r[4] + pad, ay, by - ay, first, last) then return true end
  end
  return false
end

function M.overlaps(rects, ring)
  for i, a in ipairs(ring) do
    local b = ring[i % #ring + 1]
    if M.segment(rects, a.x, a.y, b.x, b.y, 1) then return true end
  end
  -- A large building may contain an entire rectangle without touching its perimeter.
  for _, r in ipairs(rects) do
    local x, y = (r[1] + r[3]) / 2, (r[2] + r[4]) / 2
    local inside = false
    for i, a in ipairs(ring) do
      local b = ring[i % #ring + 1]
      if (a.y > y) ~= (b.y > y) and x < a.x + (b.x - a.x) * (y - a.y) / (b.y - a.y) then inside = not inside end
    end
    if inside then return true end
  end
  return false
end

function M.parking(count, d)
  local result = {}
  if d then
    for block, row in ipairs(d.parking) do
      local n = math.floor(count / #d.parking) + (block <= count % #d.parking and 1 or 0)
      for i = 1, n do
        result[#result + 1] = { id = string.format('%s-%02d', row.id, i), x = row.x + row.dx * (i - 1),
          y = row.y + row.dy * (i - 1), heading = row.heading, width = 6, length = 30, vehicleClass = 'semi' }
      end
    end
    return result
  end
  for i = 1, count do
    local side = i % 2 == 1 and -1 or 1
    local row = math.floor((i + 1) / 2)
    result[i] = { id = string.format('%s-%02d', side < 0 and 'W' or 'E', row),
      x = side * (M.HALF_WIDTH - 2 - M.BAY_LENGTH / 2),
      y = (row - 0.5 - math.ceil(count / 2) / 2) * M.BAY_WIDTH,
      heading = side < 0 and 90 or 270, length = M.BAY_LENGTH, width = M.BAY_WIDTH }
  end
  return result
end

function M.homeIdentity(property)
  if not property or not property.depot then return nil end
  return string.format('%.7f/%.7f/%s/%d', property.latitude, property.longitude,
    property.depot.layout or 'legacy', property.depot.version or 2)
end

function M.homePads(property, length, width)
  local d = M.savedDesign(property and property.depot)
  if not d then return {} end
  local a = d.assembly
  length, width = length or a.length - 14, width or a.width / 2
  if width > a.width - 6 or length > a.length - 14 then return {} end
  local front = M.frame(a.x, a.y, 0, a.heading)
  local pads = {}
  for _, offset in ipairs({ 0, -4, 4 }) do
    local x, y = M.world(front, offset, a.length / 2 - 9)
    pads[#pads + 1] = { x = x, y = y, heading = a.heading, point = M.geographicPoint(property, x, y), length = length, width = width }
  end
  return pads
end

function M.deckAt(f, data, x, y)
  local d = M.savedDesign(data)
  local x0, y0 = M.localPoint(f, x, y)
  local w, h = M.dimensions(data.bays, d)
  if math.abs(x0) <= w and math.abs(y0) <= h then return f.z end
  for side, ramp in ipairs(M.ramps(data.bays, d)) do
    local across, along = M.localPoint(M.rampFrame(ramp), x0, y0)
    if math.abs(across) <= ramp.width / 2 and along >= 0 and along <= ramp.length then
      if not d and side == 1 then across = -across end
      return f.z + M.rampZ(data.toes[side], across, along / ramp.length, ramp.width)
    end
  end
end

local function travel(t)
  -- Feather the first and last sixth of the ramp so both transitions flatten out.
  local edge = 1 / 6
  local scale = 1 - edge
  if t < edge then return t * t / (2 * edge * scale) end
  if t > 1 - edge then return 1 - (1 - t) ^ 2 / (2 * edge * scale) end
  return (t - edge / 2) / scale
end

function M.rampZ(toes, x, t, width)
  width = width or 2 * M.RAMP_HALF
  local u = math.max(0, math.min(M.RAMP_LANES, (x + width / 2) * M.RAMP_LANES / width))
  local i = math.min(math.floor(u), M.RAMP_LANES - 1)
  return (toes[i + 1] + (toes[i + 2] - toes[i + 1]) * (u - i)) * travel(t)
end

-- The separate terrain and static-collision readings catch obstructions even when no footprint is mapped.
function M.grade(count, sample, d, preview)
  local width, half = M.dimensions(count, d)
  local minZ, maxZ = math.huge, -math.huge
  local obstruction
  local function inspect(x, y)
    local ground, surface = sample(x, y)
    if not ground or not surface or surface < ground - M.OBSTRUCTION then return nil, 'Waiting for collision terrain.' end
    if surface - ground > M.OBSTRUCTION then
      obstruction = { category = 'unclassified static collision', x = x, y = y, ground = ground, surface = surface }
      return nil, 'Static collision above the ground in the depot footprint.'
    end
    return ground
  end
  local spacing = M.SAMPLE_SPACING * (preview and 2 or 1)
  local nx, ny = math.ceil(2 * width / spacing), math.ceil(2 * half / spacing)
  for i = 0, nx do
    for j = 0, ny do
      local z, why = inspect(-width + i * 2 * width / nx, -half + j * 2 * half / ny)
      if not z then return nil, why, nil, obstruction end
      minZ, maxZ = math.min(minZ, z), math.max(maxZ, z)
    end
  end
  if maxZ - minZ > M.MAX_RELIEF then return nil, 'The slab footprint is too uneven.' end
  local slab = maxZ + M.SLAB_CLEARANCE
  local toes = {}
  for side, ramp in ipairs(M.ramps(count, d)) do
    local rf, halfRamp = M.rampFrame(ramp), ramp.width / 2
    local dx, toe = ramp.width / M.RAMP_LANES, {}
    local function rampGround(x, along)
      local across = not d and side == 1 and -x or x
      local px, py = M.world(rf, across, along)
      return inspect(px, py)
    end
    for i = 0, M.RAMP_LANES do
      local z, why = rampGround(-halfRamp + i * dx, ramp.length)
      if not z then return nil, why, nil, obstruction end
      toe[i + 1] = z - slab - 0.025
      if math.abs(toe[i + 1]) > M.MAX_GRADE * ramp.length * (5 / 6)
          or i > 0 and math.abs(toe[i + 1] - toe[i]) > dx * M.MAX_CROSS_GRADE then
        return nil, 'A driveway would be too steep.'
      end
    end
    local rows, intervals = preview and 6 or 12, preview and M.RAMP_LANES or 2 * M.RAMP_LANES
    for j = 0, rows do
      local t = j / rows
      for i = 0, intervals do
        local x = -halfRamp + i * ramp.width / intervals
        local z, why = rampGround(x, ramp.length * t)
        if not z then return nil, why, nil, obstruction end
        local deck = slab + M.rampZ(toe, x, t, ramp.width)
        local allowance = t >= 0.75 and M.EDGE_TOLERANCE or 0.035
        if z > deck + allowance then return nil, 'Terrain would stick through a driveway.' end
        if deck - z > M.DEPTH - 0.15 then return nil, 'A driveway would hang over a drop.' end
        if t == 1 and math.abs(deck - z) > M.EDGE_TOLERANCE then return nil, 'The driveway edge would leave a lip.' end
      end
    end
    toes[side] = toe
  end
  return slab, toes, { groundMin = minZ, groundMax = maxZ, spacing = spacing, clearance = M.SLAB_CLEARANCE }
end

return M
