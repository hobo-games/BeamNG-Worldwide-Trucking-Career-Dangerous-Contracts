-- Road-facing freight entrances. Placement geometry adapted from the freight entrance prototype.
local pickupWorld = require('earthFreight/pickupWorld')
local freightFlagShape = require('earthFreight/freightFlagShape')
local M = {}
local roadside = pickupWorld.new()
local signShape = '/art/shapes/earthFreight/delivery_flag.dae'
local signMaterials = '/art/shapes/earthFreight/main.materials.json'
local stockLogged
local asset = {
  path = '/art/shapes/common/building_architect_modules/doors/R_HS_B_DR_03_90x220.dae',
  forward = '-Y', halfWidth = 0.52, height = 2.31, frontDepth = 0.11,
  rearDepth = 0.12, setback = 0.16, originLift = 0.015,
}

local backRoad = { service = true, track = true, path = true, footway = true, cycleway = true,
  pedestrian = true, steps = true, alley = true }

local function number(v)
  return type(v) == 'number' and v == v and math.abs(v) < math.huge
end

local function point(x, y, z) return { x = x, y = y, z = z } end
local function dot(a, b) return a.x * b.x + a.y * b.y end
local function delta(a, b) return point(a.x - b.x, a.y - b.y) end
local function shift(p, u, s) return point(p.x + u.x * s, p.y + u.y * s, p.z) end
local function norm(v) return math.sqrt(dot(v, v)) end

local function project(p, a, b)
  local e = delta(b, a)
  local l2 = dot(e, e)
  local t = l2 > 1e-8 and math.max(0, math.min(1, dot(delta(p, a), e) / l2)) or 0
  return shift(a, e, t), t
end

local function ring(outline, convert)
  if type(outline) ~= 'table' then return end
  local v = {}
  for _, geo in ipairs(outline) do
    if type(geo) ~= 'table' or not number(geo[1]) or not number(geo[2]) then return end
    local x, y = convert(geo[1], geo[2])
    if not number(x) or not number(y) then return end
    local p = point(x, y)
    if #v == 0 or norm(delta(p, v[#v])) > 0.01 then v[#v + 1] = p end
  end
  if #v > 1 and norm(delta(v[1], v[#v])) <= 0.01 then v[#v] = nil end
  if #v < 3 then return end
  local area = 0
  for i = 2, #v - 1 do
    local a, b = delta(v[i], v[1]), delta(v[i + 1], v[1])
    area = area + a.x * b.y - a.y * b.x
  end
  if math.abs(area) < 0.1 then return end
  return v, area * 0.5
end

local function polygon(p, v)
  local inside, nearest = false, math.huge
  for i, a in ipairs(v) do
    local b = v[i % #v + 1]
    nearest = math.min(nearest, norm(delta(p, project(p, a, b))))
    if (a.y > p.y) ~= (b.y > p.y) and p.x < a.x + (b.x - a.x) * (p.y - a.y) / (b.y - a.y) then
      inside = not inside
    end
  end
  return inside or nearest <= 0.05, nearest
end

-- The endpoint reports the first outer ring, and orders results by footprint centre distance.
function M.associate(p, rows, convert)
  local candidates = {}
  for _, row in ipairs(rows or {}) do
    local v, area = ring(row.outline, convert)
    if v then
      local inside, distance = polygon(p, v)
      candidates[#candidates + 1] = { row = row, v = v, area = area, inside = inside, distance = distance }
    end
  end
  table.sort(candidates, function(a, b)
    if a.inside ~= b.inside then return a.inside end
    if a.inside and math.abs(a.area) ~= math.abs(b.area) then return math.abs(a.area) < math.abs(b.area) end
    if a.distance ~= b.distance then return a.distance < b.distance end
    return tostring(a.row.id) < tostring(b.row.id)
  end)
  local first, second = candidates[1], candidates[2]
  if not first then return nil, 'no usable building outlines' end
  if first.inside then
    if second and second.inside and (math.abs(second.area) < math.abs(first.area) * 1.2
        or first.distance <= 0.05) then return nil, 'ambiguous overlapping footprints' end
    return first, 'contains POI', candidates
  end
  if first.distance > 20 then return nil, string.format('nearest footprint is %.1f m from POI', first.distance) end
  if second and second.distance - first.distance < 2 then return nil, 'ambiguous nearest footprints' end
  return first, 'nearest outline', candidates
end

function M.frontages(building, roads, halfWidth, referenceZ)
  local result = {}
  for i, a in ipairs(building.v) do
    local b = building.v[i % #building.v + 1]
    local e = delta(b, a)
    local length = norm(e)
    if length >= math.max(2.5, 2 * halfWidth + 0.7) then
      local tangent = point(e.x / length, e.y / length)
      local sign = building.area > 0 and 1 or -1
      local outward = point(sign * tangent.y, -sign * tangent.x)
      local mid = shift(a, e, 0.5)
      local best
      for _, road in ipairs(roads) do
        local q, t = project(mid, road.a, road.b)
        local v = delta(q, mid)
        local d = norm(v)
        local z = road.a.z + (road.b.z - road.a.z) * t
        if d <= 30 and (not best or d < best.distance or
            (d == best.distance and math.abs(z - referenceZ) < math.abs(best.z - referenceZ))) then
          best = { distance = d, v = v, z = z, class = road.class }
        end
      end
      if best and dot(best.v, outward) > 0.05 then
        best.i, best.mid, best.tangent, best.out = i, mid, tangent, outward
        result[#result + 1] = best
      end
    end
  end
  table.sort(result, function(a, b)
    local am, bm = backRoad[a.class] == true, backRoad[b.class] == true
    if am ~= bm then return not am end
    if a.distance ~= b.distance then return a.distance < b.distance end
    return a.i < b.i
  end)
  return result
end

-- Model local forward (+X/-X/+Y/-Y) maps onto outward. X cross Y is +Z.
local frontAxes = { ['+X'] = point(1, 0), ['-X'] = point(-1, 0), ['+Y'] = point(0, 1), ['-Y'] = point(0, -1) }
function M.basis(outward, axis)
  local front = frontAxes[axis]
  local x = point(outward.x * front.x + outward.y * front.y, outward.y * front.x - outward.x * front.y)
  return x, point(-x.y, x.x)
end

function M.wallPlane(left, centre, right, expectedOut)
  local e = delta(right, left)
  local l = norm(e)
  if l < 0.5 then return nil, 'wall hits too close' end
  local n = point(e.y / l, -e.x / l)
  if dot(n, expectedOut) < 0 then n = point(-n.x, -n.y) end
  if dot(n, expectedOut) < math.cos(math.rad(15)) then return nil, 'wall angle differs from outline' end
  if math.abs(dot(delta(centre, left), n)) > 0.1 then return nil, 'wall hits are not coplanar' end
  return n
end

local function graphRoads(building, graph, classify)
  local minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge
  for _, p in ipairs(building.v) do
    minX, minY, maxX, maxY = math.min(minX, p.x), math.min(minY, p.y), math.max(maxX, p.x), math.max(maxY, p.y)
  end
  local roads = {}
  for id, node in pairs(graph.nodes) do
    local a = node.pos
    for otherId, edge in pairs(node.links or {}) do
      local other = graph.nodes[otherId]
      local b = other and other.pos
      if a and b and tostring(id) < tostring(otherId)
          and math.max(a.x, b.x) >= minX - 30 and math.min(a.x, b.x) <= maxX + 30
          and math.max(a.y, b.y) >= minY - 30 and math.min(a.y, b.y) <= maxY + 30
          and (a.x ~= b.x or a.y ~= b.y) then
        local class = classify and classify(id, otherId, edge)
        -- Earth 1.10.1 exports drivability but drops the Overture class. Its
        -- unmodified service-road value is 0.4. Track and busway both use 0.2.
        if not class and edge and number(edge.drivability) and math.abs(edge.drivability - 0.4) < 0.001 then
          class = 'service'
        end
        roads[#roads + 1] = { a = a, b = b, class = class, id = tostring(id), otherId = tostring(otherId) }
      end
    end
  end
  table.sort(roads, function(a, b)
    if a.id ~= b.id then return a.id < b.id end
    return a.otherId < b.otherId
  end)
  return roads
end

local function ray(p, direction, length)
  local d = castRayStatic(vec3(p.x, p.y, p.z), vec3(direction.x, direction.y, direction.z), length)
  if number(d) and d >= 0 and d < length then return d end
end

local function ground(p, z, up, down)
  local start = point(p.x, p.y, z + up)
  local d = ray(start, point(0, 0, -1), up + down)
  if d then return start.z - d end
end

local function wallHit(w, along, z)
  local start = shift(shift(w.mid, w.tangent, along), w.out, 3)
  start.z = z
  local d = ray(start, point(-w.out.x, -w.out.y, 0), 4.25)
  if not d then return nil, 'wall collision unavailable near outline' end
  if d < 1.75 then return nil, 'obstacle ahead of expected wall' end
  return shift(start, w.out, -d)
end

local function physicalWall(w, building, neighbours, asset)
  local z = ground(shift(w.mid, w.out, 3), w.z, 10, 35)
  if not z then return nil, 'approach ground unavailable near road elevation' end
  local span = asset.halfWidth + 0.15
  local left, reason = wallHit(w, -span, z + 1.1)
  if not left then return nil, reason end
  local centre, reasonCentre = wallHit(w, 0, z + 1.1)
  if not centre then return nil, reasonCentre end
  local right, reasonRight = wallHit(w, span, z + 1.1)
  if not right then return nil, reasonRight end
  local outward, planeReason = M.wallPlane(left, centre, right, w.out)
  if not outward then return nil, planeReason end
  local tangent = point(-outward.y, outward.x)
  local base = -math.huge
  local low = math.huge
  for _, along in ipairs({ -asset.halfWidth, 0, asset.halfWidth }) do
    local wallPoint = shift(centre, tangent, along)
    local approach = shift(wallPoint, outward, asset.setback + asset.frontDepth + 0.05)
    local gz = ground(approach, z, 1.5, 2.5)
    if not gz then return nil, 'ground unavailable at threshold' end
    base, low = math.max(base, gz), math.min(low, gz)
    for _, extent in ipairs({ asset.setback, asset.setback + asset.frontDepth + 0.25, 1.5, 3 }) do
      local p = shift(wallPoint, outward, extent)
      for _, other in ipairs(neighbours) do
        if other ~= building and polygon(p, other.v) then return nil, 'neighbouring footprint obstructs entrance' end
      end
    end
  end
  if base - low > 0.25 then return nil, 'threshold slopes across the marker' end
  -- Repeat the inward ray at two heights across the asset. A miss, early hit, or
  -- change in plane rejects street furniture and recessed or interrupted walls.
  local protrusion = 0
  for _, along in ipairs({ -asset.halfWidth, 0, asset.halfWidth }) do
    for _, height in ipairs({ 0.25, asset.height - 0.1 }) do
      local p = shift(centre, tangent, along)
      p.z = base + height
      local origin = shift(p, outward, 3)
      local d = ray(origin, point(-outward.x, -outward.y, 0), 3.15)
      if not d or math.abs(d - 3) > 0.12 then return nil, 'wall or clearance inconsistent at threshold' end
      protrusion = math.max(protrusion, 3 - d)
    end
  end
  local pos = shift(centre, outward, asset.setback + protrusion)
  -- Check the ground under both depth edges of the mesh after adjusting clearance.
  for _, along in ipairs({ -asset.halfWidth, 0, asset.halfWidth }) do
    local edge = shift(pos, tangent, along)
    for _, depth in ipairs({ -asset.rearDepth, asset.frontDepth }) do
      local gz = ground(shift(edge, outward, depth), base, 0.75, 1)
      if not gz or math.abs(gz - base) > 0.25 then return nil, 'ground uneven under the asset' end
      base, low = math.max(base, gz), math.min(low, gz)
    end
  end
  if base - low > 0.25 then return nil, 'threshold slopes across the marker' end
  pos.z = base + asset.originLift
  return { pos = pos, outward = outward }
end


-- Resolve the facade in Earth's current coordinate frame. The caller owns the resulting door.
function M.resolve(adapter, depot, rows)
  local x, y, pose = adapter:entranceFrame(depot)
  if not number(x) or not number(y) or not pose or not number(pose.z) then return nil, 'Earth coordinates unavailable' end
  local p = point(x, y)
  if norm(delta(p, pose)) > 500 then return nil, 'pickup is outside the local scene' end
  local function convert(lat, lon)
    return adapter:entrancePoint(lat, lon)
  end
  local building, association, neighbours = M.associate(p, rows, convert)
  if not building then return nil, association end
  local graph = map and map.getMap()
  if not (graph and graph.nodes) then return nil, 'local road graph unavailable' end
  local reason = 'no eligible road-facing wall'
  for _, wall in ipairs(M.frontages(building, graphRoads(building, graph), asset.halfWidth, pose.z)) do
    local hit, rejected = physicalWall(wall, building, neighbours, asset)
    if hit then
      -- Keep the resolved geometry. Reject a door with no clear walking approach from its road.
      local road = shift(wall.mid, wall.v, 1)
      local approach = shift(hit.pos, hit.outward, asset.frontDepth + 0.35)
      local blocked
      for _, height in ipairs({ 0.5, 1.3 }) do
        road.z, approach.z = wall.z + height, hit.pos.z - asset.originLift + height
        local walk = delta(approach, road)
        local length = norm(walk)
        if length > 0 and ray(road, shift(point(0, 0, 0), walk, 1 / length), length) then blocked = true; break end
      end
      if not blocked then
        hit.buildingId = building.row.id
        return hit
      end
      rejected = 'walking approach from the road is blocked'
    end
    reason = rejected or reason
  end
  return nil, reason
end

function M.spawn(hit)
  if not FS or not FS:fileExists(asset.path) then return nil end
  local x, y = M.basis(hit.outward, asset.forward)
  local transform = MatrixF(true)
  transform:setColumn(0, vec3(x.x, x.y, 0))
  transform:setColumn(1, vec3(y.x, y.y, 0))
  transform:setColumn(2, vec3(0, 0, 1))
  transform:setPosition(vec3(hit.pos.x, hit.pos.y, hit.pos.z))
  local door = createObject('TSStatic')
  if not door then return nil end
  local ok = pcall(function()
    door.shapeName = asset.path
    door.canSave = false
    door:setField('collisionType', 0, 'None')
    door:setPosition(vec3(hit.pos.x, hit.pos.y, hit.pos.z))
    assert(door:registerObject('') ~= false)
    local cleanup = scenetree.findObject('MissionCleanup')
    if cleanup then cleanup:addObject(door) end
    door:setTransform(transform)
    local actual = door:getTransform()
    assert(dot(actual:getColumn(0), x) > 0.9999 and dot(actual:getColumn(1), y) > 0.9999)
  end)
  if not ok then door:delete(); return nil end
  return door
end

-- The stock cloth lies in local X-Z, with faces along +/-Y and the pole along +Z.
-- Aim +X away from the wall or road, then lean the pole 18 degrees around local Y.
function M.flagBasis(projectOut)
  local horizontal, y = M.basis(projectOut, '+X')
  local tilt = math.rad(18)
  local cos, sin = math.cos(tilt), math.sin(tilt)
  return point(horizontal.x * cos, horizontal.y * cos, -sin), y,
    point(horizontal.x * sin, horizontal.y * sin, cos)
end

local function clearSignGround(pos, z)
  if not castRayStatic then return nil end
  local height = ground(pos, z, 2, 24)
  if not height or height > z + 1.25 then return nil end
  -- The sign is non-colliding. Rays can still find walls and low geometry that
  -- would surround the cloth or appear after the terrain first streamed in.
  if ray(point(pos.x, pos.y, height + 0.12), point(0, 0, 1), 4.65) then return nil end
  for _, h in ipairs({ 0.55, 2.5 }) do
    local center = point(pos.x, pos.y, height + h)
    for _, dir in ipairs({ point(1, 0, 0), point(-1, 0, 0), point(0, 1, 0), point(0, -1, 0) }) do
      if ray(center, dir, h > 1 and 1.8 or 0.55) then return nil end
    end
  end
  pos.z = height
  return pos
end

local function besideRoad(pin, road)
  local outward = point(-road.dy, road.dx)
  if dot(delta(pin, road), outward) < 0 then outward = shift(point(0, 0), outward, -1) end
  local tangent = point(road.dx, road.dy)
  for _, along in ipairs({ 0, 5, -5 }) do
    local roadsidePoint = shift(road, tangent, along)
    for _, sign in ipairs({ 1, -1 }) do
      local side = shift(point(0, 0), outward, sign)
      local pos = clearSignGround(shift(roadsidePoint, side, road.radius + 1.8), road.z)
      if pos then return { pos = pos, outward = side, access = road } end
    end
  end
end

function M.townSite(adapter, town, routed)
  local x, y, pose = adapter:entranceFrame(routed or town)
  if not (number(x) and number(y) and pose and number(pose.z)) then return nil end
  local pin = point(x, y, pose.z)
  -- The local search can prove a nearest result only inside the streamed road
  -- coverage. A matched GPS terminus can lead to a drivable road much farther away.
  local range = routed and 40 or adapter.roadSearchRadius and adapter:roadSearchRadius(x, y)
  if not range or range <= 0 then return nil end
  local road = roadside:road(x, y, pose.z, range, true)
  if not road or road.metres > range or math.sqrt((road.x - pose.x)^2 + (road.y - pose.y)^2) > 180 then return nil end
  local site = besideRoad(pin, road)
  local spot = site and adapter:entranceGeo(site.pos)
  if spot then spot.roadside = true end
  return spot
end

function M.signSite(adapter, stop, hit)
  local x, y, pose = adapter:entranceFrame(stop)
  if not (number(x) and number(y) and pose and number(pose.z)) then return nil end
  local pin = point(x, y, pose.z)
  local road = roadside:road(x, y, pin.z, 75)
  local access = road and road.metres <= 75 and road or nil
  if hit then
    local mount = shift(hit.pos, hit.outward, 0.18)
    mount.z = hit.pos.z + 2.2
    return { pos = mount, outward = hit.outward, access = access }
  end
  if stop.roadside and access then
    local outward = point(-road.dy, road.dx)
    if dot(delta(pin, road), outward) < 0 then outward = shift(point(0, 0), outward, -1) end
    local pos = clearSignGround(pin, road.z)
    if pos then return { pos = pos, outward = outward, access = access } end
  end
  if access then
    local site = besideRoad(pin, access)
    if site then return site end
  end
  for _, direction in ipairs({ point(1, 0), point(0, 1), point(-1, 0), point(0, -1) }) do
    local candidate = shift(pin, direction, 4)
    local offLane = not access or math.abs(dot(delta(candidate, access), point(-access.dy, access.dx))) >= access.radius + 0.7
    if offLane then
      local pos = clearSignGround(candidate, pin.z)
      if pos then return { pos = pos, outward = direction, access = access } end
    end
  end
end

local function offset(p, axis, metres)
  return point(p.x + axis.x * metres, p.y + axis.y * metres, p.z + (axis.z or 0) * metres)
end

function M.showSign(site, existing)
  local x, y, z = M.flagBasis(site.outward)
  local stock = freightFlagShape.stockShape()
  local poleX = stock and 0 or -0.75
  local p = offset(site.pos, x, -poleX)
  local transform = MatrixF(true)
  transform:setColumn(0, vec3(x.x, x.y, x.z))
  transform:setColumn(1, vec3(y.x, y.y, 0))
  transform:setColumn(2, vec3(z.x, z.y, z.z))
  transform:setPosition(vec3(p.x, p.y, p.z))
  if existing then existing:setTransform(transform); return existing end
  local shape = stock or signShape
  if not FS or not FS:fileExists(shape) then return nil end
  if loadJsonMaterialsFile and not scenetree.findObject('earthFreight_delivery_flag') then
    loadJsonMaterialsFile(signMaterials)
  end
  local function probe(along, height)
    local from = offset(offset(offset(p, x, along), z, height), y, 1)
    return ray(from, point(-y.x, -y.y, 0), 2)
  end
  local fabricX = stock and 0.8 or 0
  local fabric, pole = probe(fabricX, 2.25), probe(poleX, 0.45)
  local sign = createObject('TSStatic')
  if not sign then return nil end
  local ok, why = pcall(function()
    sign.shapeName, sign.canSave = shape, false
    if stock then sign:setScale(vec3(1.4, 1, 0.78)) end
    sign:setField('collisionType', 0, 'None')
    sign:setPosition(vec3(p.x, p.y, p.z))
    assert(sign:registerObject('') ~= false)
    local cleanup = scenetree.findObject('MissionCleanup')
    if cleanup then cleanup:addObject(sign) end
    sign:setTransform(transform)
    -- Check the actual object and compare world rays through the fabric and the pole.
    assert(sign:getField('collisionType', 0) == 'None')
    if stock and sign.getWorldBox then assert(sign:getWorldBox():getExtents().z > 2.5, 'stock flag shape did not load') end
    assert(probe(fabricX, 2.25) == fabric and probe(poleX, 0.45) == pole)
  end)
  if not ok then
    sign:delete()
    if stock then
      freightFlagShape.stockFailed(why)
      return M.showSign(site)
    end
    return nil
  end
  if stock and not stockLogged then
    stockLogged = true
    if log then log('I', 'earthFreight', 'freight_flag: Johnson Valley mesh placed with isolated materials and collision disabled') end
  end
  return sign
end

return M
