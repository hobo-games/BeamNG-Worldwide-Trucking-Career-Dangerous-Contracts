-- Runtime placement uses geographic anchors, never the transient Earth world coordinates.
local location = require('earthFreight/location')
local layout = require('earthFreight/depotLayout')
local scene = require('earthFreight/depotScene')
local roads = require('earthFreight/depotRoad')
local entrance = require('earthFreight/freightEntrance')
local M = {}

local function roadOverlaps(frame, rects, nodes)
  for id, n in pairs(nodes) do
    if n.pos then
      local ax, ay = layout.localPoint(frame, n.pos.x, n.pos.y)
      for nextId in pairs(n.links or {}) do
        local b = nodes[nextId]
        if b and b.pos and tostring(id) < tostring(nextId) then
          local bx, by = layout.localPoint(frame, b.pos.x, b.pos.y)
          -- BeamNG nodes carry a road radius where the graph knows the width.
          local pad = math.max(5, tonumber(n.radius) or 0, tonumber(b.radius) or 0) + 2
          if layout.segment(rects, ax, ay, bx, by, pad) then return true end
        end
      end
    end
  end
  return false
end

local function render(p, frame, toes)
  local last = p.renderFrame
  if last and p.renderToes == toes and last.c == frame.c and last.s == frame.s
      and last.x == frame.x and last.y == frame.y and last.z == frame.z then return end
  if not p.geometry or p.renderToes ~= toes then
    p.geometry, p.ghost = scene.geometry(p.bays, toes, p.design), nil
  end
  p.ghost = scene.ghost(frame, p.geometry, p.ghost)
  p.renderFrame, p.renderToes = frame, toes
end

local function terrainReady(adapter, x, y, count, design)
  -- Actual footprint bounds, without the old graph search padding.
  local radius = layout.radius(count, design)
  if adapter.depotTerrainReady then return adapter:depotTerrainReady(x, y, radius) end
  local coverage = adapter:roadSearchRadius(x, y)
  return coverage and coverage >= radius
end

local function validate(adapter, p, frame, rects, clearanceAvailable)
  p.obstruction = nil
  local nodes = adapter:depotRoads()
  if not nodes then return nil, 'Waiting for the Earth road graph.', true end
  local edges
  if p.design then
    edges = roads.edges(frame, nodes, layout.radius(p.bays, p.design))
    local problem, edge = roads.overlaps(rects, edges)
    if problem then
      p.obstruction = { category = 'mapped road', id = edge.id, bounds = {edge.ax, edge.ay, edge.bx, edge.by} }
      return nil, problem
    end
  elseif roadOverlaps(frame, rects, nodes) then
    return nil, 'The slab or a driveway would obstruct a road.'
  end
  for _, building in ipairs(p.buildings or {}) do
    local ring = entrance.outlineRing(building.outline, function(lat, lon)
      local x, y = adapter:entrancePoint(lat, lon)
      if x and y then return layout.localPoint(frame, x, y) end
    end)
    if ring then
      if layout.overlaps(rects, ring) then
        p.obstruction = { category = 'mapped building', id = building.id, bounds = ring, x = ring[1].x, y = ring[1].y }
        return nil, 'The footprint overlaps a mapped building.'
      end
    end
  end
  for _, pos in ipairs(adapter:depotVehicles()) do
    local x, y = layout.localPoint(frame, pos.x, pos.y)
    if layout.contains(rects, x, y, 12) then
      p.obstruction = { category = 'vehicle', id = pos.id, x = x, y = y, worldX = pos.x, worldY = pos.y, surface = pos.z }
      return nil, 'Move the marked vehicle clear of the slab and driveways.', true
    end
  end
  local function sample(x, y)
    return adapter:depotSurface(layout.world(frame, x, y))
  end
  local z, toes, terrain, obstruction = layout.grade(p.bays, sample, p.design)
  p.obstruction = obstruction
  local provisional = not z and obstruction and clearanceAvailable and not p.clearing and not p.clearFailed
  if provisional then
    z, toes, terrain = layout.grade(p.bays, function(x, y)
      local ground, top = sample(x, y)
      return ground, top and ground
    end, p.design)
  end
  if not z then return nil, toes, toes == 'Waiting for collision terrain.' end
  p.terrain = terrain
  return { x = frame.x, y = frame.y, z = z, c = frame.c, s = frame.s }, toes, nil, provisional
end

function M.new(adapter)
  local depot = { state = 'no_depot' }
  local site = adapter.depotSite and adapter:depotSite()

  function depot:cancel()
    if self.staged then scene.remove(self.staged.mesh); self.staged = nil end
    if site then site:remove('preview') end
    self.preview = nil
  end

  function depot:clear()
    self:cancel()
    if site then site:remove('owned') end
    scene.remove(self.mesh)
    self.mesh, self.spawned, self.preview = nil, nil, nil
    self.frame, self.restoreAt, self.verified, self.lastAttempt = nil, nil, nil, nil
    self.state, self.terrain, self.distance, self.target = 'no_depot', nil, nil, nil
  end

  local function aimPoint(sample, distance)
    return location.destination(sample, sample.cameraHeading or sample.heading or 0, distance)
  end

  function depot:aim(sample, count, design)
    self:cancel()
    local heading = sample.cameraHeading or sample.heading or 0
    local x, y = layout.dimensions(count, design)
    local distance = math.max(x, y) + layout.RAMP_LENGTH + 20
    self.preview = { point = aimPoint(sample, distance), heading = heading % 360,
      distance = distance, bays = count, design = design, state = 'pending', status = 'Checking the depot footprint...' }
  end

  function depot:adjust(action, sample)
    local p = self.preview
    if not p or p.clearing or self.staged then return false end
    p.clearFailed, p.clearanceProblem, p.scenery = nil, nil, nil
    local layoutId = action:match('^layout:(%w+)$')
    if layoutId then
      local design = layout.design(layoutId, layout.VERSION)
      if not design then return false end
      p.design, p.geometry, p.renderFrame = design, nil, nil
      p.visualLift, p.visualToes = nil, nil
      p.buildings, p.lookup, p.lookupDone, p.lookupPoint = nil, nil, nil, nil
      p.state, p.status, p.checkAt = 'pending', 'Checking the new layout...', nil
      return true
    end
    local turns = { turnLeft = -1, turnRight = 1, turnLeftLarge = -15, turnRightLarge = 15 }
    local moves = { forward = 0, right = 90, back = 180, left = 270 }
    if action == 'fix' and not p.fixed then
      p.fixed = true
    elseif action == 'resume' and p.fixed then
      p.point, p.fixed = aimPoint(sample, p.distance), false
    elseif action == 'nearer' or action == 'farther' then
      if p.fixed then return false end
      p.distance = math.max(70, math.min(245, p.distance + (action == 'nearer' and -10 or 10)))
      p.point = aimPoint(sample, p.distance)
    elseif turns[action] then
      p.heading = (p.heading + turns[action]) % 360
    elseif p.fixed and moves[action] then
      p.point = location.destination(p.point, p.heading + moves[action], 1)
    else
      return false
    end
    p.state, p.status, p.checkAt = 'pending', 'Checking the depot footprint...', nil
    return true
  end

  function depot:check(now, sample, force)
    local p = self.preview
    if not p then return end
    local x, y, reference = adapter:depotFrame(p.point)
    if not x or not reference then
      p.state, p.status, p.ghost, p.renderFrame = 'pending', 'Waiting for the Earth world frame.', nil, nil
      return
    end
    local frame = layout.frame(x, y, reference, adapter:depotHeading(p.point, p.heading))
    if not terrainReady(adapter, x, y, p.bays, p.design) then
      local ground = adapter:depotGround(x, y)
      frame.z = ground and ground + layout.SLAB_CLEARANCE or reference
      p.state, p.status = 'pending', 'Waiting for terrain across the depot footprint.'
      render(p, frame)
      return
    end
    if not location.valid(sample) or location.distance(sample, p.point) > 260 then
      p.state, p.status, p.ghost, p.renderFrame = 'invalid', 'Move closer to the depot or place it ahead of you.', nil, nil
      return
    end
    local ref = adapter:depotGround(x, y)
    frame.z = ref and ref + (p.visualLift or layout.SLAB_CLEARANCE) or reference
    if not force and p.checkAt and now < p.checkAt then
      render(p, frame, p.visualToes)
      return
    end
    if p.lookupPoint and location.distance(p.lookupPoint, p.point) > 20 then
      p.buildings, p.lookup, p.lookupDone = nil, nil, nil
    end
    if not p.lookup and not p.lookupDone then
      local token = {}
      p.lookup, p.lookupUntil, p.lookupPoint = token, now + 5, location.copy(p.point)
      local sent = adapter:freightFootprints(p.point, function(reply)
        if self.preview ~= p or p.lookup ~= token or type(reply) ~= 'table' then return end
        p.buildings = reply.buildings or p.buildings
        if not reply.pending then p.lookupDone, p.lookup, p.checkAt = true, nil, nil end
      end, p.design and 320 or 220)
      if not sent then p.lookupDone, p.lookup = true, nil end
    end
    if p.lookup and now >= p.lookupUntil then p.lookupDone, p.lookup = true, nil end
    p.checkedPoint = location.copy(p.point)
    local plan, data, retry, provisional = validate(adapter, p, frame, layout.rectangles(p.bays, p.design),
      site and site:supported())
    if p.clearing and site then
      local _, vegetation, protected = site:remaining('preview', now)
      local scan = site:diagnostics('preview')
      p.scenery = scan and scan.obstructions
      if protected and protected > 0 then
        for _, item in ipairs(p.scenery or {}) do
          if not item.clearable then p.obstruction = item; break end
        end
        self:reject('Protected scenery remains in the footprint. Move clear of the marked object.', now)
        return
      end
      if vegetation and vegetation > 0 then
        plan = nil
        data = type(data) == 'string' and data or 'Waiting for vegetation collision to clear.'
      end
    end
    if p.clearing and not plan then
      p.clearanceProblem = data
      p.state, p.status, p.checkAt = 'pending', data or 'Checking ground collision after clearing foliage.', now + 0.5
      return
    end
    if not plan then
      p.state, p.status, p.checkAt = retry and 'pending' or 'invalid', data, now + (p.fixed and (retry and 1 or 2) or 0.55)
      p.visualLift, p.visualToes = nil, nil
      render(p, frame)
      return
    end
    p.visualLift, p.visualToes = ref and plan.z - ref or nil, data
    render(p, plan, data)
    if p.lookup then
      p.state, p.status, p.checkAt = 'pending', 'Waiting for Earth building footprints...', now + 1
      return
    end
    local checked = p.clearing and now < p.clearing + 0.5
    p.state = checked and 'pending' or (provisional and 'clearance' or 'valid')
    p.status = checked and 'Waiting for the scenery collision update.'
      or provisional and 'Scenery needs inspection. Confirm to try reversible clearance and recheck collision.'
      or 'Site is ready to develop.'
    p.checkAt = now + (p.clearing and 0.5 or (p.fixed and 2 or 0.55))
    if not checked then return plan, data end
  end

  function depot:reject(reason, now)
    if self.staged then scene.remove(self.staged.mesh); self.staged = nil end
    local p = self.preview
    if not p then return end
    if p.clearing and site then site:remove('preview') end
    p.clearFailed = p.clearing and true or p.clearFailed
    p.clearing, p.state, p.status, p.checkAt = nil, 'invalid', reason, now and now + 2
    self.lastRejection = { reason = reason, obstruction = p.obstruction, scenery = p.scenery, at = now }
  end

  function depot:build(now, sample)
    local p = self.preview
    if not p or not p.fixed then return end
    if p.clearing and now < p.clearing + 0.5 then return end
    local frame, toes = self:check(now, sample, true)
    if not frame then
      self.lastRejection = { reason = p.status, obstruction = p.obstruction, at = now }
      return
    end
    if not p.clearing and site and site:set('preview', frame, p.bays, p.design) then
      p.clearing, p.state, p.status, p.checkAt = now, 'pending', 'Clearing the site and checking collision...', now + 0.5
      return
    end
    if p.state == 'clearance' then return end
    local spot, height = adapter:depotAnchor(frame.x, frame.y, frame.z)
    local data = spot and layout.clean({ version = p.design and p.design.version or 1, layout = p.design and p.design.id, heading = p.heading,
      height = height, bays = p.bays, toes = toes })
    if not data then
      self:reject('Earth could not anchor the depot here. Adjust the position and retry.', now)
      return
    end
    local mesh, err = scene.spawn(frame, scene.geometry(data.bays, data.toes, layout.savedDesign(data)))
    if not mesh then
      self:reject('The depot mesh could not be registered. Adjust the position or retry. See the game log for details.', now)
      return nil, nil, err
    end
    self.staged = { point = spot, data = data, mesh = mesh, frame = frame, deadline = now + 7 }
    return spot, data, mesh, frame
  end

  function depot:constructionReady(now)
    local s = self.staged
    if not s then return end
    local x, y, z = adapter:depotFrame(s.point, s.data.height)
    if not x or not z or math.abs(s.frame.x - x) + math.abs(s.frame.y - y) + math.abs(s.frame.z - z) > 0.5 then
      self:reject('Earth moved the world frame during construction. Confirm the site again.', now)
      return false
    end
    local ready = scene.exists(s.mesh) and self:supports(s.frame, s.data, layout.savedDesign(s.data))
    if not ready then
      if now >= s.deadline then
        self:reject('The new foundation did not register supporting collision. Adjust the site and retry.', now)
      else
        self.preview.state, self.preview.status = 'pending', 'Verifying the new foundation collision.'
      end
    end
    return ready
  end

  function depot:use(property, mesh, frame)
    scene.remove(self.mesh)
    if site then
      site:set('owned', frame, property.depot.bays, layout.savedDesign(property.depot))
      site:remove('preview')
    end
    self.staged = nil
    self.lastGrading = self.preview and self.preview.terrain
    self.preview, self.spawned, self.mesh, self.frame = nil, property, mesh, frame
    self.verified, self.state, self.probeAt, self.probeSince = nil, 'checking_collision', nil, nil
  end

  function depot:update(now, sample, property)
    if site then site:sync() end
    local p = self.preview
    if p and sample and sample.valid then
      if not p.fixed then
        p.point = aimPoint(sample, p.distance)
        if p.checkedPoint and location.distance(p.checkedPoint, p.point) > 0.5 then
          p.state, p.status = 'pending', 'Checking the moving footprint...'
        end
      end
      if not self.staged then self:check(now, sample) end
      if not self.staged and p.clearing and p.state ~= 'valid' and now >= p.clearing + 9 then
        self:reject((p.clearanceProblem or 'The clearance check did not finish.') ..
          ' Move clear of the marked area, or unlock and retry.', now)
      end
      if p.ghost then scene.draw(p.ghost, p.state, p.renderFrame, p.obstruction) end
    end
    local data = property and property.depot
    local distance = data and sample and sample.valid and layout.distanceToFootprint(property, sample)
    self.distance = distance or nil
    if not data or self.spawned and self.spawned ~= property
        or self.mesh and (not scene.exists(self.mesh) or not self.keepForFleet and distance and distance > layout.UNLOAD_RADIUS) then
      scene.remove(self.mesh)
      if site then site:remove('owned') end
      self.mesh, self.spawned, self.frame, self.verified, self.probeAt, self.restoreAt, self.probeSince = nil, nil, nil, nil, nil, nil, nil
    end
    if not data then self.state = 'no_depot'; return end
    if not distance then self.state = 'waiting_for_player'; return end
    if distance > layout.LOAD_RADIUS and not self.mesh then self.state = 'out_of_range'; return end
    local design = layout.savedDesign(data)
    local x, y, z = adapter:depotFrame(property, data.height)
    if not x or not z then
      self.state, self.terrain, self.verified = 'waiting_for_earth_frame', nil, nil
      return
    end
    local nextFrame = layout.frame(x, y, z, adapter:depotHeading(property, data.heading))
    self.target, self.terrain = nextFrame, terrainReady(adapter, x, y, data.bays, design)
    local f = self.frame
    local same = f and math.abs(f.x - x) + math.abs(f.y - y) + math.abs(f.z - z) < 0.06
      and math.abs(f.s - nextFrame.s) + math.abs(f.c - nextFrame.c) < 0.0004
    local rects = layout.rectangles(data.bays, design)
    local function occupied()
      for _, pos in ipairs(adapter:depotVehicles()) do
        local px, py = layout.localPoint(nextFrame, pos.x, pos.y)
        if layout.contains(rects, px, py, 6) then return true end
      end
      return false
    end
    if self.mesh and same then
      if site then
        site:set('owned', f, data.bays, design)
        if not self.siteCheckAt or now >= self.siteCheckAt then
          site:remaining('owned', now)
          self.siteCheckAt = now + 15
        end
      end
      self:checkSupport(now, data, design)
      if self.verified or not self.probeSince or now < self.probeSince + 3 or occupied() then return end
      scene.remove(self.mesh)
      self.mesh, self.frame, self.probeSince, self.probeAt = nil, nil, nil, nil
      self.restoreAt, self.state = now + 2, 'retrying_collision'
      return
    end
    if not self.terrain and not self.mesh then
      self.state, self.verified = 'waiting_for_collision_terrain', nil
      return
    end
    if self.restoreAt and now < self.restoreAt then return end
    if not self.mesh then
      -- Never introduce a plane through a vehicle waiting on bare Earth. Resume stages the rig outside.
      if occupied() then self.state = 'vehicle_in_unbuilt_footprint'; return end
      local nodes = adapter:depotRoads()
      if not nodes then self.state = 'waiting_for_road_safety_check'; return end
      if roads.overlaps(rects, roads.edges(nextFrame, nodes, layout.radius(data.bays, design))) then
        self.state = 'protected_road_in_saved_footprint'
        return
      end
    end
    local mesh, err = scene.spawn(nextFrame, scene.geometry(data.bays, data.toes, design))
    if not mesh then
      self.restoreAt, self.state, self.verified = now + 3, 'construction_failed', nil
      self.lastAttempt = { at = now, result = tostring(err) }
      return
    end
    scene.remove(self.mesh)
    self.spawned, self.mesh, self.frame, self.restoreAt = property, mesh, nextFrame, nil
    if site then site:set('owned', nextFrame, data.bays, design) end
    self.lastAttempt, self.verified, self.probeAt, self.probeSince = { at = now, result = 'registered' }, nil, nil, nil
    self:checkSupport(now, data, design)
  end

  function depot:supports(frame, data, design)
    if not adapter.depotSupport then return true end
    local w, h = layout.dimensions(data.bays, design)
    for _, p in ipairs({ {-w/2, -h + 15}, {w/2, h - 15}, {0, h - 20} }) do
      if not adapter:depotSupport(layout.world(frame, p[1], p[2])) then return false end
    end
    return true
  end

  function depot:checkSupport(now, data, design)
    if not self.verified and (not self.probeAt or now >= self.probeAt) then
      local ready = self:supports(self.frame, data, design)
      self.verified, self.probeAt = ready or nil, now + 0.5
      if ready then
        self.probeSince = nil
      else
        self.probeSince = self.probeSince or now
        self.lastAttempt = { at = now, result = 'slab support ray not ready' }
      end
    end
    self.state = self.verified and 'ready' or 'checking_collision'
    scene.drawMarkings(self.mesh, self.frame)
  end

  function depot:diagnostics(property)
    local objects = scene.describe(self.mesh)
    local frame = self.target or self.frame
    local p, preview = property and property.depot, self.preview
    return { placement = preview and { layout = preview.design and preview.design.id, width = preview.design and preview.design.width,
        length = preview.design and preview.design.length, stage = preview.fixed and 'locked' or 'aiming',
        state = preview.state, status = preview.status, point = preview.point, heading = preview.heading,
        obstruction = preview.obstruction, scenery = preview.scenery, clearing = preview.clearing ~= nil,
        terrain = preview.terrain, buildingLookupPending = preview.lookup ~= nil },
      lastPlacementRejection = self.lastRejection, owned = p ~= nil, latitude = p and property.latitude, longitude = p and property.longitude,
      layout = p and (p.layout or 'legacy'), heading = p and p.heading,
      world = frame and { x = frame.x, y = frame.y, z = frame.z }, distanceToFootprintMetres = self.distance,
      terrainReady = self.terrain == true, state = self.state, lastAttempt = self.lastAttempt,
      foundationHeight = p and p.height, placementTerrain = self.preview and self.preview.terrain or self.lastGrading,
      expectedObjects = p and 2 or 0, instantiatedObjects = #objects, objects = objects,
      foundationCollisionReady = self.verified == true,
      siteClearance = site and site:active('owned') and 'active' or 'inactive',
      remainingForestGroups = site and site:remaining('owned') or nil,
      clearance = site and site.diagnostics and (site:diagnostics('owned') or site:diagnostics('preview')) or nil,
      previewClearance = site and site:active('preview') or false }
  end

  return depot
end

return M
