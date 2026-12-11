local layout = require('earthFreight/depotLayout')
local paintMesh = require('earthFreight/depotPaint')
local M = {}
local PAINT, FENCE = 4, 8
local nextId = 0
local surfaces = {
  { id = 'concrete', colour = '0.48 0.48 0.45 1', ground = 'CONCRETE',
    texture = '/assets/materials/tileable/concrete/concrete_plain/t_concrete_plain_b.color.dds' },
  { id = 'wall', colour = '0.28 0.36 0.40 1', ground = 'CONCRETE' },
  { id = 'roof', colour = '0.42 0.45 0.48 1', ground = 'METAL' },
  { id = 'paint', colour = '0.90 0.73 0.27 1', ground = 'CONCRETE' },
  { id = 'containerRed', colour = '0.53 0.24 0.18 1', ground = 'METAL' },
  { id = 'containerBlue', colour = '0.14 0.32 0.38 1', ground = 'METAL' },
  { id = 'access', colour = '0.31 0.33 0.34 1', ground = 'ASPHALT',
    texture = '/assets/materials/terrain/asphalt/asphalt/t_asphalt_b.png' },
  { id = 'fence', colour = '0.30 0.36 0.38 1', ground = 'METAL' },
}

local function point(x, y, z) return { x = x, y = y, z = z } end

function M.geometry(count, toes, d, connection)
  local groups = { paintKey = (d and d.id or 'legacy') .. '_' .. tostring(count) .. '_bayids6_' .. tostring(d and d.version or 1) }
  for i = 1, #surfaces do groups[i] = {} end
  local function quad(group, a, b, c, e)
    local t = groups[group]
    t[#t + 1] = { a, b, c, e }
  end
  local function transform(f, x, y, z)
    if f then return point(layout.world(f, x, y, z)) end
    return point(x, y, z)
  end
  local function box(group, x0, y0, z0, x1, y1, z1, f, skipTop)
    local a, b, c, e = transform(f, x0, y0, z0), transform(f, x1, y0, z0), transform(f, x1, y1, z0), transform(f, x0, y1, z0)
    local i, j, k, l = transform(f, x0, y0, z1), transform(f, x1, y0, z1), transform(f, x1, y1, z1), transform(f, x0, y1, z1)
    if not skipTop then quad(group, i, j, k, l) end
    quad(group, e, c, b, a)
    quad(group, a, b, j, i)
    quad(group, b, c, k, j)
    quad(group, c, e, l, k)
    quad(group, e, a, i, l)
  end

  local width, half = layout.dimensions(count, d)
  box(1, -width, -half, -layout.DEPTH, width, half, 0, nil, true)

  local w = d and d.warehouse or { x = 0, y = 0, width = 2 * layout.WAREHOUSE_HALF_WIDTH,
    length = 2 * layout.WAREHOUSE_HALF_LENGTH, height = layout.ROOF_HEIGHT, heading = 0 }
  local function deck(group, left, bottom, right, top)
    quad(group, point(left, bottom, 0), point(right, bottom, 0), point(right, top, 0), point(left, top, 0))
  end
  local left, right = w.x - w.width / 2 - 2, w.x + w.width / 2 + 2
  local bottom, top = w.y - w.length / 2 - 8, w.y + w.length / 2 + 8
  -- Adjacent regions share their edges exactly. There is no material overlay in collision.
  for _, x in ipairs({{-width, left}, {left, right}, {right, width}}) do
    for _, y in ipairs({{-half, bottom}, {bottom, top}, {top, half}}) do
      deck(x[1] == left and y[1] == bottom and 1 or 7, x[1], y[1], x[2], y[2])
    end
  end
  local wf = layout.frame(w.x, w.y, 0, w.heading)
  local wx, wy, roof = w.width / 2, w.length / 2, w.height
  local wall = 0.35
  box(2, -wx - wall, -wy, 0, -wx, wy, roof, wf)
  box(2, wx, -wy, 0, wx + wall, wy, roof, wf)
  for _, y in ipairs({ -wy, wy - wall }) do
    local a, b = wx / 2 - layout.DOOR_WIDTH / 2, wx / 2 + layout.DOOR_WIDTH / 2
    box(2, -wx, y, 0, -b, y + wall, roof, wf)
    box(2, -a, y, 0, a, y + wall, roof, wf)
    box(2, b, y, 0, wx, y + wall, roof, wf)
    box(2, -b, y, layout.DOOR_HEIGHT, -a, y + wall, roof, wf)
    box(2, a, y, layout.DOOR_HEIGHT, b, y + wall, roof, wf)
  end
  box(3, -wx - 0.6, -wy - 0.6, roof, wx + 0.6, wy + 0.6, roof + 0.3, wf)

  local function paint(x0, y0, x1, y1, f)
    local z = 0.012
    quad(4, transform(f, x0, y0, z), transform(f, x1, y0, z), transform(f, x1, y1, z), transform(f, x0, y1, z))
  end
  local function outline(x, y, h, f, pullThrough)
    paint(-x, -y, -x + h, y, f)
    paint(x - h, -y, x, y, f)
    if not pullThrough then paint(-x, -y, x, -y + h, f) end
  end
  local glyphs = {
    ['0']='abcdef', ['1']='bc', ['2']='abdeg', ['3']='abcdg', ['4']='bcfg',
    ['5']='acdfg', ['6']='acdefg', ['7']='abc', ['8']='abcdefg', ['9']='abcdfg',
    E='adefg', W='efbc', N='efbc', S='acdfg', ['-']='g',
  }
  local segments = {
    a={0, 1.1, 0.52, 1.24}, b={0.42, 0.6, 0.56, 1.24}, c={0.42, 0, 0.56, 0.65},
    d={0, 0, 0.52, 0.14}, e={0, 0, 0.14, 0.65}, f={0, 0.6, 0.14, 1.24}, g={0, 0.55, 0.52, 0.69},
  }
  for _, bay in ipairs(layout.parking(count, d)) do
    local bayFrame = layout.frame(bay.x, bay.y, 0, bay.heading)
    local label = bay.id
    local mouthX, mouthY = layout.world(bayFrame, 0, bay.length / 2 - 1)
    local labelFrame = layout.frame(mouthX, mouthY, 0, (bay.heading + 180) % 360)
    local mouth = 0
    for i = 1, #label do
      local x = (i - 1) * 0.72 - #label * 0.36
      for segment in (glyphs[label:sub(i, i)] or ''):gmatch('.') do
        local box = segments[segment]
        paint(x + box[1], mouth + box[2], x + box[3], mouth + box[4], labelFrame)
      end
      local letter = label:sub(i, i)
      if letter == 'W' or letter == 'N' then
        -- A distinct centre stroke for W, and a diagonal stroke for N.
        if letter == 'W' then
          paint(x + 0.22, mouth, x + 0.34, mouth + 0.85, labelFrame)
          paint(x, mouth, x + 0.56, mouth + 0.14, labelFrame)
        else
          local h = 0.12
          quad(PAINT, transform(labelFrame, x + 0.04, mouth + 1.03, 0.012),
            transform(labelFrame, x + 0.42, mouth + 0.10, 0.012),
            transform(labelFrame, x + 0.42 + h, mouth + 0.10, 0.012),
            transform(labelFrame, x + 0.04 + h, mouth + 1.03, 0.012))
        end
      end
    end
    outline(bay.width / 2, bay.length / 2, 0.14, layout.frame(bay.x, bay.y, 0, bay.heading), d and d.id == 'truckstop')
  end
  paint(-0.08, -wy, 0.08, wy, wf)

  if d then
    local function structure(o, colour)
      local f = layout.frame(o.x, o.y, 0, o.heading)
      box(colour, -o.width / 2, -o.length / 2, 0, o.width / 2, o.length / 2, o.height, f)
    end
    if d.office then structure(d.office, 2) end
    for i, o in ipairs(d.containers or {}) do structure(o, 5 + i % 2) end
    for _, yard in ipairs({ d.assembly, d.handling }) do
      outline(yard.width / 2, yard.length / 2, 0.18, layout.frame(yard.x, yard.y, 0, yard.heading))
    end
  end

  for side, ramp in ipairs(layout.ramps(count, d)) do
    local rf = layout.rampFrame(ramp)
    local function rampPoint(x, step)
      local t = step / 12
      local across = not d and side == 1 and -x or x
      return transform(rf, x, ramp.length * t, toes and layout.rampZ(toes[side], across, t, ramp.width) or 0)
    end
    for j = 0, 11 do
      for i = 0, layout.RAMP_LANES - 1 do
        local x0 = -ramp.width / 2 + ramp.width * i / layout.RAMP_LANES
        local x1 = x0 + ramp.width / layout.RAMP_LANES
        local a, b, c, e = rampPoint(x0, j), rampPoint(x1, j), rampPoint(x1, j + 1), rampPoint(x0, j + 1)
        quad(1, a, b, c, e)
        if i == 0 then quad(1, a, e, point(e.x, e.y, e.z - layout.DEPTH), point(a.x, a.y, a.z - layout.DEPTH)) end
        if i == layout.RAMP_LANES - 1 then quad(1, c, b, point(b.x, b.y, b.z - layout.DEPTH), point(c.x, c.y, c.z - layout.DEPTH)) end
      end
    end
    if d then
      paint(-0.12, -19, 0.12, -6, rf)
      quad(PAINT, transform(rf, 0, -7, 0.012), transform(rf, 0.9, -8, 0.012),
        transform(rf, 0, -5, 0.012), transform(rf, -0.9, -8, 0.012))
    end
  end
  for _, line in ipairs(layout.fence(count, d)) do
    local f = layout.frame(line.x, line.y, 0, line.heading)
    -- Thin steel security panels stay exactly at the slab edge, with a wider gap than the ramp.
    box(FENCE, -0.055, 0, 0.04, 0.055, line.length, 2.15, f)
    box(FENCE, -0.09, 0, 2.15, 0.09, line.length, 2.23, f)
  end
  if connection then
    for i = 2, #connection.sections do
      local a, b = connection.sections[i - 1], connection.sections[i]
      local lanes = #a
      for lane = 1, lanes - 1 do
        quad(7, a[lane], a[lane + 1], b[lane + 1], b[lane])
      end
      quad(7, a[1], b[1], point(b[1].x, b[1].y, b[1].z - layout.DEPTH), point(a[1].x, a[1].y, a[1].z - layout.DEPTH))
      local u, v = a[lanes], b[lanes]
      quad(7, v, u, point(u.x, u.y, u.z - layout.DEPTH), point(v.x, v.y, v.z - layout.DEPTH))
    end
  end
  return groups
end

function M.ghost(f, groups, reuse)
  local result = reuse or {}
  for i, quads in ipairs(groups) do
    result[i] = result[i] or {}
    for j, q in ipairs(quads) do
      local existing = result[i][j]
      if not existing then existing = {}; result[i][j] = existing end
      for k, v in ipairs(q) do
        local x, y, z = layout.world(f, v.x, v.y, v.z)
        if existing[k] then existing[k]:set(x, y, z) else existing[k] = vec3(x, y, z) end
      end
    end
  end
  return result
end

function M.draw(ghost, state, frame, obstruction)
  if not debugDrawer or not debugDrawer.drawTriSolid then return end
  local r, g, b = 250, 186, 68
  if state == 'valid' then r, g, b = 72, 214, 144 elseif state == 'invalid' then r, g, b = 244, 82, 73 end
  if frame and obstruction and debugDrawer.drawText then
    local x, y = obstruction.x, obstruction.y
    if not x and obstruction.bounds then
      local b = obstruction.bounds
      x, y = (b[1] + b[3]) / 2, (b[2] + b[4]) / 2
    end
    if x then
      local wx, wy, wz = layout.world(frame, x, y)
      debugDrawer:drawText(vec3(wx, wy, (obstruction.surface or wz) + 1.5), obstruction.category, ColorF(1, 0.36, 0.2, 1))
    end
  end
  local tint, stripe = color(r, g, b, 48), color(r, g, b, 170)
  for i, quads in ipairs(ghost) do
    local shade = i == 4 and stripe or tint
    for _, q in ipairs(quads) do
      debugDrawer:drawTriSolid(q[1], q[2], q[3], shade)
      debugDrawer:drawTriSolid(q[1], q[3], q[4], shade)
      debugDrawer:drawTriSolid(q[1], q[3], q[2], shade)
      debugDrawer:drawTriSolid(q[1], q[4], q[3], shade)
    end
  end
end

local function material(surface)
  local name = 'earthFreightDepot_' .. surface.id
  if not scenetree.findObject(name) then
    local mat = createObject('Material')
    mat.canSave = false
    mat:setField('mapTo', 0, name)
    mat:setField('diffuseColor', 0, surface.colour)
    if surface.texture and FS and FS:fileExists(surface.texture) then mat:setField('diffuseMap', 0, surface.texture) end
    mat:setField('groundType', 0, surface.ground)
    assert(mat:registerObject(name) ~= false, 'could not register depot material')
  end
  return name
end

function M.spawn(f, groups)
  local mesh, result
  local ok, err = pcall(function()
    local parts = {}
    for i, quads in ipairs(groups) do
      if i ~= PAINT and #quads > 0 then
        local part = { verts = {}, normals = {}, uvs = {}, faces = {}, material = material(surfaces[i]) }
        for _, q in ipairs(quads) do
          local first = #part.verts
          for _, v in ipairs(q) do
            local x, y, z = layout.world(f, v.x, v.y, v.z)
            part.verts[#part.verts + 1] = point(x - f.x, y - f.y, z - f.z)
            part.uvs[#part.uvs + 1] = { u = v.x / 4, v = v.y / 4 }
          end
          -- BeamNG's ProceduralMesh uses clockwise triangles and one-sided static collision.
          for _, face in ipairs({ { 0, 2, 1 }, { 0, 3, 2 } }) do
            local a, b, c = part.verts[first + 1], part.verts[first + face[3] + 1], part.verts[first + face[2] + 1]
            local u, v = vec3(b.x - a.x, b.y - a.y, b.z - a.z), vec3(c.x - a.x, c.y - a.y, c.z - a.z)
            local n = u:cross(v):normalized()
            local ni = #part.normals
            part.normals[ni + 1] = point(n.x, n.y, n.z)
            for _, j in ipairs(face) do part.faces[#part.faces + 1] = { v = first + j, u = first + j, n = ni } end
          end
        end
        parts[#parts + 1] = part
      end
    end
    mesh = createObject('ProceduralMesh')
    mesh.canSave = false
    nextId = nextId + 1
    local paint = paintMesh.place(f, groups[PAINT], groups.paintKey, 'earthFreightDepotMarkings_' .. nextId,
      function() material(surfaces[PAINT]) end)
    local visual = paint or { decals = groups[PAINT] }
    result = { solid = mesh, paint = paint, visual = visual }
    assert(mesh:registerObject('earthFreightDepotSolid_' .. nextId) ~= false, 'could not register depot mesh')
    scenetree.MissionGroup:add(mesh.obj)
    mesh:createMesh({ parts })
    mesh:setPosition(vec3(f.x, f.y, f.z))
    be:reloadCollision()
  end)
  if ok then return result end
  if mesh then M.remove(result or { solid = mesh }) end
  return nil, tostring(err)
end

function M.drawMarkings(mesh, frame)
  if not mesh or mesh.paint or not (mesh.visual and debugDrawer and debugDrawer.drawTriSolid) then return end
  local visual = mesh.visual
  if visual.frame ~= frame then
    visual.ghost = M.ghost(frame, { visual.decals }, visual.ghost)
    visual.frame = frame
  end
  local shade = color(230, 188, 65, 255)
  for _, q in ipairs(visual.ghost[1]) do
    debugDrawer:drawTriSolid(q[1], q[2], q[3], shade)
    debugDrawer:drawTriSolid(q[1], q[3], q[4], shade)
    debugDrawer:drawTriSolid(q[1], q[3], q[2], shade)
    debugDrawer:drawTriSolid(q[1], q[4], q[3], shade)
  end
end

function M.exists(mesh)
  if not mesh or not mesh.solid then return false end
  if not scenetree or not scenetree.findObjectById then return true end
  local ok, id = pcall(function() return mesh.solid:getId() end)
  return ok and type(id) == 'number' and scenetree.findObjectById(id) ~= nil
end

function M.describe(mesh)
  local objects = {}
  if mesh then
    for _, obj in ipairs({ mesh.solid, mesh.paint }) do
      local registered, name = pcall(function() return obj:getName() end)
      local _, id = pcall(function() return obj:getId() end)
      local _, class = pcall(function() return obj:getClassName() end)
      objects[#objects + 1] = { name = registered and name or nil, id = type(id) == 'number' and id or nil,
        class = type(class) == 'string' and class or nil }
    end
  end
  return objects
end

function M.remove(mesh)
  if mesh then
    if mesh.paint then pcall(function() mesh.paint:delete() end) end
    pcall(function() mesh.solid:delete() end)
    pcall(function() be:reloadCollision() end)
  end
end

return M
