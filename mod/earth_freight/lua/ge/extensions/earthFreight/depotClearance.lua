-- Shared static and low-speed swept-envelope checks for fully occupied compounds.
local layout = require('earthFreight/depotLayout')
local M = {}
M.vehicles = {
  semi = { wheelbase = { 8.5 }, lengths = { 8, 16 }, widths = { 3.0, 3.0 }, fronts = { 5.5, 11.2 } },
  double = { wheelbase = { 8.5, 3.0, 8.5 }, lengths = { 8, 16, 3.5, 16 },
    widths = { 3.0, 3.0, 2.6, 3.0 }, fronts = { 5.5, 11.2, 2.4, 11.2 } },
  bDouble = { wheelbase = { 7.0, 8.5 }, lengths = { 8, 11, 16 },
    widths = { 3.0, 3.0, 3.0 }, fronts = { 5.5, 8.0, 11.2 }, hitches = { 2.5, 2.4 } },
}

local function rectangle(x, y, width, length, cos, sin, label)
  return { x = x, y = y, w = width / 2, l = length / 2, c = cos, s = sin, label = label }
end

function M.envelope(p, label)
  local angle = math.rad(p.heading or 0)
  return rectangle(p.x, p.y, p.width, p.length, math.cos(angle), math.sin(angle), label)
end

local function project(shape, x, y)
  return math.abs(x * shape.c - y * shape.s) * shape.w + math.abs(x * shape.s + y * shape.c) * shape.l
end

local function separated(a, b, x, y, pad)
  return math.abs((b.x - a.x) * x + (b.y - a.y) * y) >= project(a, x, y) + project(b, x, y) + (pad or 0)
end

function M.overlap(a, b, pad)
  return not (separated(a, b, a.c, -a.s, pad) or separated(a, b, a.s, a.c, pad)
    or separated(a, b, b.c, -b.s, pad) or separated(a, b, b.s, b.c, pad))
end

local function fromRect(r, label)
  return rectangle((r[1] + r[3]) / 2, (r[2] + r[4]) / 2, r[3] - r[1], r[4] - r[2], 1, 0, label)
end

function M.occupied(d, count)
  local objects = {}
  for _, bay in ipairs(layout.parking(count, d)) do objects[#objects + 1] = M.envelope(bay, bay.id) end
  for i, c in ipairs(d.containers or {}) do objects[#objects + 1] = M.envelope(c, 'container ' .. i) end
  if d.office then objects[#objects + 1] = M.envelope(d.office, 'office') end
  return objects
end

function M.validate(d, count)
  local errors, ids = {}, {}
  local function issue(msg) errors[#errors + 1] = msg end
  local bays = layout.parking(count, d)
  if #bays ~= count then issue('Incorrect parking capacity') end
  local warehouse = M.envelope(d.warehouse, 'warehouse')
  local assembly = M.envelope(d.assembly, 'assembly')
  local approaches = {}
  local w = d.warehouse
  local wf = layout.frame(w.x, w.y, 0, w.heading)
  for _, sign in ipairs({ -1, 1 }) do
    local x, y = layout.world(wf, 0, sign * (w.length / 2 + 15))
    approaches[#approaches + 1] = rectangle(x, y, w.width + 2, 30, wf.c, wf.s, 'warehouse approach')
  end
  local reserves = { warehouse, assembly, approaches[1], approaches[2] }
  for _, r in ipairs(d.circulation) do
    local corridor = fromRect(r, 'driveway corridor')
    reserves[#reserves + 1] = corridor
    if M.overlap(warehouse, corridor) then issue('Warehouse overlaps driveway corridor') end

  end
  if d.handling then reserves[#reserves + 1] = M.envelope(d.handling, 'handling pad') end

  local used = M.occupied(d, count)
  for i, object in ipairs(used) do
    if math.abs(object.x) + project(object, 1, 0) > d.width / 2
        or math.abs(object.y) + project(object, 0, 1) > d.length / 2 then issue(object.label .. ' outside slab') end
    for _, zone in ipairs(reserves) do
      if M.overlap(object, zone, 0.1) then issue(object.label .. ' overlaps ' .. zone.label) end
    end
    for j = i + 1, #used do
      if M.overlap(object, used[j], 0.1) then issue(object.label .. ' overlaps ' .. used[j].label) end
    end
  end
  for _, bay in ipairs(bays) do
    if ids[bay.id] or bay.width < 6 or bay.length < 30 or bay.heading < 0 or bay.heading >= 360
        or bay.vehicleClass ~= 'semi' then issue('Invalid parking transform ' .. bay.id) end
    ids[bay.id] = true
  end
  for _, name in ipairs({ 'north', 'south', 'east', 'west' }) do
    local found
    for _, ramp in ipairs(d.ramps) do if ramp.id == name and ramp.width >= 20 then found = true end end
    if not found then issue('Missing ramp ' .. name) end
  end
  if w.length < 36 or w.width < 24 or layout.DOOR_HEIGHT < 6 or layout.DOOR_WIDTH < 8 then issue('Warehouse clearance too small') end
  if d.assembly.width < 18 or d.assembly.length < 84 or #d.assembly.spawns ~= 4 then issue('Assembly space too small') end
  for _, zone in ipairs(reserves) do
    if zone ~= assembly and M.overlap(assembly, zone) then issue('Assembly overlaps ' .. zone.label) end
  end
  local spawnIds = {}
  for _, spawn in ipairs(d.assembly.spawns) do
    if spawnIds[spawn.id] or math.abs(spawn.x - d.assembly.x) >= d.assembly.width / 2
        or math.abs(spawn.y - d.assembly.y) >= d.assembly.length / 2 or spawn.heading ~= d.assembly.heading then
      issue('Invalid trailer assembly transform ' .. spawn.id)
    end
    spawnIds[spawn.id] = true
  end
  return errors
end

-- Follow the previous hitch at a fixed wheelbase. This is a geometric proxy for slow forward manoeuvres.
-- It measures the occupied sweep, including articulation, and does not model tyres, reverse or collision dynamics.
function M.sweep(path, vehicle, obstacles, report)
  local trailers = {}
  local px, py = path[1][1], path[1][2]
  for i = 2, #path do
    local dx, dy = path[i][1] - px, path[i][2] - py
    local distance = math.sqrt(dx*dx + dy*dy)
    if distance > 0.01 then
      local ux, uy = dx / distance, dy / distance
      local steps = math.ceil(distance)
      for j = 1, steps do
        local hx, hy = px + dx * j / steps, py + dy * j / steps
        for k, length in ipairs(vehicle.lengths) do
          local a, b = ux, uy
          if k > 1 then
            local wb = vehicle.wheelbase[k - 1]
            local prev = trailers[k] or { hx - a * wb, hy - b * wb }
            local vx, vy = hx - prev[1], hy - prev[2]
            local mag = math.sqrt(vx*vx + vy*vy)
            if mag > 0.001 then a, b = vx / mag, vy / mag end
            hx, hy = hx - a * wb, hy - b * wb
            trailers[k] = { hx, hy }
          end
          local offset = vehicle.fronts[k] - length / 2
          local envelope = rectangle(hx + a * offset, hy + b * offset, vehicle.widths[k], length, b, a, k)
          if report then report(envelope) end
          for _, o in ipairs(obstacles or {}) do
            if M.overlap(envelope, o, 0.2) then return false, o.label, envelope.x, envelope.y end
          end
          -- Move to the aft hitch before laying out the next axle.
          local hitch = vehicle.hitches and vehicle.hitches[k] or (k == 1 and 2.5 or k == 2 and 4.8 or 1.1)
          hx, hy = hx - a * hitch, hy - b * hitch
        end
      end
      px, py = path[i][1], path[i][2]
    end
  end
  return true
end

function M.paths(d)
  local routes = {}
  -- The assembly lane departs forward, crosses the open apron and turns onto the north spine.
  local a = d.assembly
  local sign = a.x > 0 and -1 or 1
  local radius = 27
  local y = a.y + a.length / 2 + 3
  local train = { { a.x, a.y - 12 }, { a.x, y } }
  local function turn(path, x, y0, x0, y1, direction)
    for i = 1, 18 do
      local t = i / 18
      path[#path+1] = { x + direction * x0 * (1 - math.cos(t * math.pi / 2)), y0 + y1 * math.sin(t * math.pi / 2) }
    end
  end
  -- S-curve between the assembly lane and the central exit spine.
  for i = 1, 28 do
    local t = i / 28
    train[#train+1] = { a.x + sign * math.abs(a.x) * (t*t*(3-2*t)), y + 63 * t }
  end
  train[#train+1] = { 0, d.length/2 + 45 }
  routes[#routes+1] = { name = 'Double from assembly to north', points = train, vehicle = M.vehicles.double }
  routes[#routes+1] = { name = 'B-double from assembly to north', points = train, vehicle = M.vehicles.bDouble }
  for _, side in ipairs({ -1, 1 }) do
    local ramp = d.ramps[side < 0 and 3 or 4]
    local x, ry = ramp.x, ramp.y
    local path = { { 0, ry - 53 }, { 0, ry - radius } }
    turn(path, 0, ry - radius, radius, radius, side)
    path[#path+1] = { x + side * 42, ry }
    routes[#routes+1] = { name = 'Semi to ' .. ramp.id, points = path, vehicle = M.vehicles.semi }
  end
  routes[#routes+1] = { name = 'Semi through north and south ramps',
    points = { { 0, -d.length/2 - 42 }, { 0, d.length/2 + 42 } }, vehicle = M.vehicles.semi }
  if d.id == 'truckstop' then
    local bays = layout.parking(20, d)
    for _, index in ipairs({ 4, 14 }) do
      local bay = bays[index]
      local f = layout.frame(bay.x, bay.y, 0, bay.heading)
      local x0, y0 = layout.world(f, 0, -28)
      local x1, y1 = layout.world(f, 0, 31)
      routes[#routes+1] = { name = 'Pull-through bay ' .. bay.id, points = { { x0, y0 }, { x1, y1 } },
        vehicle = M.vehicles.semi, bay = bay.id }
    end
  end
  local w = d.warehouse
  for _, signLane in ipairs({ -1, 1 }) do
    local x = w.x + signLane * w.width / 4
    routes[#routes+1] = { name = 'Warehouse lane ' .. signLane,
      points = { { x, w.y - w.length/2 - 28 }, { x, w.y + w.length/2 + 30 } }, vehicle = M.vehicles.semi,
      warehouse = true }
  end
  return routes
end

return M
