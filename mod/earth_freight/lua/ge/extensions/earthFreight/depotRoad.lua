-- Road graph links supply carriageway edges. A connector extends a ramp straight to a safe shoulder.
local layout = require('earthFreight/depotLayout')
local M = { MIN_GAP = 4, MAX_ANGLE = 30, SHOULDER_FLARE = 4, FLARE_LENGTH = 18, MIN_HALF_ROAD = 2.7, JUNCTION_CLEARANCE = 20,
  SAMPLE_STEP = 3.5, MAX_GRADE = 0.085, MAX_GRADE_CHANGE = 0.045, MAX_CROSS_GRADE = 0.06, MAX_LIP = 0.15 }

local function degree(node)
  local n = 0
  for _ in pairs(node.links or {}) do n = n + 1 end
  return n
end

function M.edges(frame, nodes, radius)
  local edges = {}
  for id, n in pairs(nodes) do
    if n.pos then
      local ax, ay = layout.localPoint(frame, n.pos.x, n.pos.y)
      for other, link in pairs(n.links or {}) do
        local b = nodes[other]
        if b and b.pos and tostring(id) < tostring(other) then
          local bx, by = layout.localPoint(frame, b.pos.x, b.pos.y)
          local padding = 20
          if math.min(ax, bx) <= radius + padding and math.max(ax, bx) >= -radius - padding
              and math.min(ay, by) <= radius + padding and math.max(ay, by) >= -radius - padding then
            local forward = link.inNode == nil or link.inNode == id
            local ar = tonumber(forward and link.inRadius or link.outRadius) or tonumber(n.radius) or 3.5
            local br = tonumber(forward and link.outRadius or link.inRadius) or tonumber(b.radius) or ar
            edges[#edges + 1] = { id = tostring(id) .. ':' .. tostring(other), ax = ax, ay = ay, bx = bx, by = by,
              az = n.pos.z, bz = b.pos.z, ar = ar, br = br, aj = degree(n) ~= 2, bj = degree(b) ~= 2,
              oneWay = link.oneWay, drive = link.drivability, speed = link.speedLimit }
          end
        end
      end
    end
  end
  return edges
end

function M.overlaps(rects, edges)
  for _, e in ipairs(edges) do
    if layout.segment({ rects[1] }, e.ax, e.ay, e.bx, e.by, math.max(e.ar, e.br) + 0.4) then
      return 'The foundation would obstruct an existing road.', e
    end
    for i = 2, #rects do
      if layout.segment({ rects[i] }, e.ax, e.ay, e.bx, e.by, math.max(e.ar, e.br)) then
        return 'A driveway would extend into an existing traffic lane.', e
      end
    end
  end
end

local function candidate(ramp, edge)
  -- Transform the road centreline into the ramp frame. A steady crossing angle leaves room to turn.
  local f = layout.rampFrame(ramp)
  local ax, ay = layout.localPoint(f, edge.ax, edge.ay)
  local bx, by = layout.localPoint(f, edge.bx, edge.by)
  local dx, dy = bx - ax, by - ay
  local length = math.sqrt(dx*dx + dy*dy)
  if length < 1 or math.abs(dx) / length < math.cos(math.rad(M.MAX_ANGLE))
      or edge.oneWay or edge.drive and edge.drive <= 0.2 or edge.speed and edge.speed > 29 then return end
  local side = dx > 0 and -1 or 1
  local ex, ey = -dy / length * side, dx / length * side
  local lX, lY = ax + ex * edge.ar, ay + ey * edge.ar
  local rX, rY = bx + ex * edge.br, by + ey * edge.br
  local span = rX - lX
  if math.abs(span) < 0.1 or math.min(edge.ar, edge.br) < M.MIN_HALF_ROAD then return end
  local function target(x)
    local u = (x - lX) / span
    return lY + u * (rY - lY), u
  end
  local half = ramp.width / 2 + M.SHOULDER_FLARE
  local left, lu = target(-half)
  local right, ru = target(half)
  local shortest, longest = math.min(left, right) - ramp.length, math.max(left, right) - ramp.length
  if shortest < M.MIN_GAP or longest > layout.MAX_CONNECTION or math.min(lu, ru) < 0 or math.max(lu, ru) > 1 then return end
  if edge.aj and math.min(lu, ru) * length < M.JUNCTION_CLEARANCE
      or edge.bj and (1 - math.max(lu, ru)) * length < M.JUNCTION_CLEARANCE then return end
  return { ramp = ramp, frame = f, target = target, edge = edge, longest = longest,
    score = (shortest + longest) / 2 + math.abs(dy) / length * 22 }
end

local function sectionFits(candidate, edges, buildings)
  local ramp, f = candidate.ramp, candidate.frame
  local half = ramp.width / 2 + M.SHOULDER_FLARE
  local area = { { -half, ramp.length, half, ramp.length + candidate.longest } }
  for _, edge in ipairs(edges) do
    if edge ~= candidate.edge then
      local ax, ay = layout.localPoint(f, edge.ax, edge.ay)
      local bx, by = layout.localPoint(f, edge.bx, edge.by)
      if layout.segment(area, ax, ay, bx, by, math.max(edge.ar, edge.br)) then return false end
    end
  end
  for _, outline in ipairs(buildings) do
    local localRing = {}
    for i, p in ipairs(outline) do
      local x, y = layout.localPoint(f, p.x, p.y)
      localRing[i] = { x = x, y = y }
    end
    if layout.overlaps(area, localRing) then return false end
  end
  return true
end

local function fit(c, slab, toe, sample)
  local road, ramp = c.edge, c.ramp
  local sections, lastGrade = {}, {}
  local count = math.ceil(c.longest / M.SAMPLE_STEP)
  local function fail(why) return nil, why end
  for j = 0, count do
    local row = {}
    for lane = 0, layout.RAMP_LANES do
      local t = j / count
      local flare = M.SHOULDER_FLARE * math.max(0, 1 - c.longest * (1 - t) / M.FLARE_LENGTH)
      if j == 0 then flare = 0 end
      local width = ramp.width + 2 * flare
      local across = (lane / layout.RAMP_LANES - 0.5) * width
      local endpoint, fraction = c.target(across)
      local y = ramp.length + (endpoint - ramp.length) * t
      local x, py = layout.world(c.frame, across, y)
      local ground, top = sample(x, py)
      if not ground or not top then return fail('Waiting for road connection collision.') end
      local z = ground + 0.06
      if j == 0 then z = slab + toe[lane + 1]
      elseif j == count then
        local expected = road.az + (road.bz - road.az) * fraction
        if math.abs(expected - top) > 1.0 then return fail('Road shoulder elevation disagrees with the road graph.') end
        z = top - 0.02
      end
      if j < count and top > ground + layout.OBSTRUCTION then return fail('A physical obstruction blocks the road connection.') end
      if lane > 0 and math.abs(z - slab - row[lane].z) > M.MAX_CROSS_GRADE * width / layout.RAMP_LANES then
        return fail('Road connection cross slope is too steep.')
      end
      if j > 0 then
        local v = sections[j][lane + 1]
        local step = math.sqrt((x - v.x)^2 + (py - v.y)^2)
        if step < 0.1 then return fail('The road connection has an abrupt transition.') end
        local grade = (z - slab - v.z) / step
        if math.abs(grade) > M.MAX_GRADE then return fail('The road connection is too steep.') end
        if math.abs(grade - (lastGrade[lane] or 0)) > M.MAX_GRADE_CHANGE
            or j == count and math.abs(grade) > M.MAX_GRADE_CHANGE then
          return fail('The road connection has a sharp grade change.')
        end
        lastGrade[lane] = grade
      end
      row[lane + 1] = { x = x, y = py, z = z - slab }
    end
    sections[j + 1] = row
  end
  -- Check midway between lanes and rows as well as at the mesh vertices.
  for i = 2, #sections do
    local a, b = sections[i - 1], sections[i]
    for lane = 1, #a - 1 do
      local p, q = a[lane], b[lane + 1]
      local ground, top = sample((p.x + q.x) / 2, (p.y + q.y) / 2)
      if not ground or not top then return fail('Waiting for road connection collision.') end
      local z = slab + (p.z + q.z) / 2
      if top > z + M.MAX_LIP or z - ground > layout.DEPTH - 0.15 then
        return fail('Uneven ground blocks the road connection.')
      end
    end
  end
  return { ramp = c.index, sections = sections }
end

function M.contains(connection, x, y, margin)
  local sections = connection.sections
  for i = 2, #sections do
    local a, b = sections[i - 1], sections[i]
    local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
    for _, p in ipairs({ a[1], a[#a], b[1], b[#b] }) do
      x0, y0, x1, y1 = math.min(x0, p.x), math.min(y0, p.y), math.max(x1, p.x), math.max(y1, p.y)
    end
    if layout.contains({ { x0, y0, x1, y1 } }, x, y, margin) then return true end
  end
  return false
end

function M.connect(ramps, edges, buildings, slab, toes, sample)
  local candidates = {}
  for index, ramp in ipairs(ramps) do
    for _, edge in ipairs(edges) do
      local c = candidate(ramp, edge)
      if c then c.index = index; candidates[#candidates + 1] = c end
    end
  end
  table.sort(candidates, function(a, b)
    if a.score ~= b.score then return a.score < b.score end
    if a.index ~= b.index then return a.index < b.index end
    return a.edge.id < b.edge.id
  end)
  local why
  for _, c in ipairs(candidates) do
    if sectionFits(c, edges, buildings) then
      local connection, failure = fit(c, slab, toes[c.index], sample)
      if connection then return connection end
      if not why then why = failure end
    elseif not why then
      why = 'A mapped building or another road blocks the connection.'
    end
  end
  return nil, why or 'No suitable road connection. Try rotating a ramp towards a nearby road.'
end

return M
