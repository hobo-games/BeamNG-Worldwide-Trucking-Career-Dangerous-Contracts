-- The game side of a Time Trials run (trialRuns.lua's world): where the race car is, setting it down on the start
-- line, holding it still for the countdown, the GPS, and drawing the gates with BeamNG's own race markers. Written for
-- Earth Freight from its own spec; base-game calls only, every one guarded.
--
-- Gates are kept in latitude and longitude. BeamNG.Earth's world is a flat east-north-up frame (+x east, +y north)
-- around its anchor, which it moves as you drive. So a gate's place in the game is worked out fresh every frame from
-- where the car is now: the car's game position plus the gate's metres east and north of the car. Nothing is kept in
-- game positions, so an origin shift can't leave a gate behind.
--
-- The markers are BeamNG's scenario/race_marker loader's: createRaceMarker(true, 'sideColumnMarker') makes one that is
-- ours alone (the game's own races never clear it). Each takes setToCheckpoint({ pos, radius, normal }), setMode(mode)
-- and update(dt, dtSim) every frame, and clearMarkers() at the end. Modes: start and lap (green), default (red), next,
-- final (blue), hidden.
local trialTimer = require('earthFreight/trialTimer')
local trials = require('earthFreight/trials')
local M = {}

-- Which of BeamNG's race markers the gates use (scenario/raceMarkers/<name>.lua).
M.MARKER = 'sideColumnMarker'
-- The car is set down this far behind the start line, facing the first gate.
M.BEHIND_START = 2
-- Start spots, when another car is already on the start (online, two players starting the same track): { right,
-- back } in metres from the line's middle, the usual spot first. All within trialTimer.START_METRES of the middle,
-- so every one can start. A side spot is left out when the gate isn't wide enough for a car there.
M.SLOTS = { { 0, 2 }, { -3, 2 }, { 3, 2 }, { 0, 7.2 }, { -3, 7.2 }, { 3, 7.2 } }
-- A spot is taken when another car's middle is closer than this to it, across and along the road (a car is about
-- 2 m wide and 5 m long, plus room).
M.SLOT_ACROSS, M.SLOT_ALONG = 2.6, 5
-- A side spot needs this much road between the car's middle and the gate's edge.
M.SLOT_EDGE = 1.2
-- A new gate snaps to a road whose middle is within this many metres of the car (or its own half width, if wider).
M.SNAP_METRES = 8
-- A snapped gate is the road's width plus this much, kept within the track rules' widths.
M.SNAP_MARGIN = 2
-- A marker is moved when its gate's place in the game changes by more than this (an origin shift, or the car moving
-- the frame it's worked from).
M.MOVE_METRES = 0.05
-- The ghost ball: how big, how high above the road, and its colours: light blue on the start line, green while the
-- player is gaining on it, red while losing time to it (see-through).
M.GHOST_RADIUS = 0.2
M.GHOST_HEIGHT = 1.0
M.GHOST_COLOR = { 0.35, 0.8, 1, 0.6 }
M.GHOST_GAIN_COLOR = { 0.2, 0.95, 0.35, 0.6 }
M.GHOST_LOSE_COLOR = { 1, 0.25, 0.2, 0.6 }
-- It fades as the car gets close, so it never blocks the view: fully there from FADE_FAR metres, gone by FADE_NEAR.
M.GHOST_FADE_FAR, M.GHOST_FADE_NEAR = 30, 5

local function defaults()
  return {
    vehicle = function() return getPlayerVehicle(0) end,
    point = function(x, y, z) return vec3(x, y, z) end,
    upright = function(dir) return quatFromDir(dir, vec3(0, 0, 1)) end,
    spawn = function() return rawget(_G, 'spawn') or (package.loaded and package.loaded.spawn) end,
    -- Every car in the game but this one (another player's online, traffic): a list of { x, y }.
    others = function(ownId)
      local out, list = {}, {}
      local all = rawget(_G, 'getAllVehicles')
      if type(all) == 'function' then
        local ok, v = pcall(all)
        if ok and type(v) == 'table' then list = v end
      elseif be and type(be.getObjectCount) == 'function' then
        local ok, n = pcall(be.getObjectCount, be)
        for i = 0, (ok and tonumber(n) or 0) - 1 do
          local okObj, v = pcall(be.getObject, be, i)
          if okObj and v then list[#list + 1] = v end
        end
      end
      for _, v in ipairs(list) do
        local ok, id, pos = pcall(function() return v:getID(), v:getPosition() end)
        if ok and id ~= ownId and pos then out[#out + 1] = { x = pos.x, y = pos.y } end
      end
      return out
    end,
    -- Online: this player's number on the server, so two players starting at once take different spots. nil offline.
    playerNumber = function()
      local mp = rawget(_G, 'MPConfig')
      if type(mp) ~= 'table' or type(mp.getPlayerServerID) ~= 'function' then return nil end
      local ok, id = pcall(mp.getPlayerServerID)
      return ok and tonumber(id) or nil
    end,
    -- The height of the ground under a point, or nil where Earth hasn't loaded any yet.
    groundBelow = function(x, y, z)
      if not be or type(be.getSurfaceHeightBelow) ~= 'function' then return nil end
      local h = be:getSurfaceHeightBelow(vec3(x, y, z + 50))
      if type(h) ~= 'number' or h ~= h or h < -1e5 then return nil end
      return h
    end,
    -- The road map, to snap a new gate to the road under the car.
    map = function() return rawget(_G, 'map') end,
    -- The ghost ball: a sphere drawn for this frame.
    sphere = function(pos, radius, r, g, b, a)
      if not debugDrawer or type(debugDrawer.drawSphere) ~= 'function' then return false end
      debugDrawer:drawSphere(pos, radius, ColorF(r, g, b, a))
      return true
    end,
    -- BeamNG's race marker loader.
    markers = function()
      local ok, m = pcall(require, 'scenario/race_marker')
      return ok and type(m) == 'table' and type(m.createRaceMarker) == 'function' and m or nil
    end,
  }
end

local function finite(v) return type(v) == 'number' and v == v and v > -math.huge and v < math.huge end

-- What each marker shows for a run now: { gate, mode } for the next and the one after.
function M.plan(run)
  local track, state = run.track, run.state
  local cps = track.checkpoints
  local function modeOf(index)
    if index > #run.gates then return nil end
    if index == #run.gates then return track.type == 'circuit' and 'lap' or 'final' end
    return 'default'
  end
  if state == 'approach' or state == 'staged' then
    return { { gate = cps[1], mode = 'start' }, { gate = run.gates[1], mode = modeOf(1) } }
  end
  if state == 'running' then
    local after = run.next + 1
    return { { gate = run.gates[run.next], mode = modeOf(run.next) },
      { gate = run.gates[after], mode = run.gates[after] and 'next' or nil } }
  end
  return {}
end

-- adapter: the Earth adapter (its sample() gives the car's latitude and longitude, its setDestination the GPS).
function M.new(adapter, environment)
  local env = environment or defaults()
  local w = { adapter = adapter, frozen = false, shown = {} }

  local function call(object, name, ...)
    if object == nil then return nil end
    local ok, value = pcall(function(...) return object[name](object, ...) end, ...)
    if ok then return value end
    return nil
  end

  -- The race car now, in both frames: { lat, lon, alt, speed, pos = { x, y, z } }, or nil.
  local function here()
    local car = env.vehicle()
    if not car then return nil end
    local pos = call(car, 'getPosition')
    if not pos or not finite(pos.x) or not finite(pos.y) or not finite(pos.z) then return nil end
    local sample = adapter and adapter:sample()
    if type(sample) ~= 'table' or not sample.valid or not finite(sample.latitude) or not finite(sample.longitude) then return nil end
    local vel = call(car, 'getVelocity')
    local speed = vel and finite(vel.x) and math.sqrt(vel.x * vel.x + vel.y * vel.y + vel.z * vel.z) or 0
    -- Height above sea level only when Earth gives it: a game z is not one, and the timer then leaves heights out.
    local alt = finite(sample.altitude) and sample.altitude or nil
    return { lat = sample.latitude, lon = sample.longitude, alt = alt, speed = speed, pos = { x = pos.x, y = pos.y, z = pos.z },
      object = car }
  end

  -- The race car's vehicle id, or nil.
  function w:carId()
    local car = env.vehicle()
    return car and call(car, 'getID') or nil
  end

  function w:car()
    local c = here()
    self.last = c
    if not c then return nil end
    return { lat = c.lat, lon = c.lon, alt = c.alt, speed = c.speed }
  end

  -- A gate's place in the game now, from where the car is: { x, y, z }. On the ground under it when Earth has the
  -- ground there (the top one, near the car's height), else level with the car.
  function w:gatePos(gate, c)
    c = c or here()
    if not c or not gate then return nil end
    local east, north = trialTimer.offset({ lat = c.lat, lon = c.lon }, gate.lat, gate.lon)
    local x, y = c.pos.x + east, c.pos.y + north
    local z = c.pos.z
    if finite(gate.alt) and finite(c.alt) then z = c.pos.z + (gate.alt - c.alt) end
    local ground = env.groundBelow(x, y, z)
    if ground and math.abs(ground - z) < 30 then z = ground end
    return { x = x, y = y, z = z }
  end

  -- The gate on the road nearest game point (x, y, z), facing (hx, hy) or the other way along the road, whichever is
  -- closer. c is the car (here()), the frame it's worked out in. With fit, a snapped gate is as wide as the road.
  local function snapNear(c, x, y, z, hx, hy, width, fit)
    local px0, py0, snapped = x, y, false
    local map = env.map()
    if type(map) == 'table' and type(map.findClosestRoad) == 'function' and type(map.getMap) == 'function' then
      local ok, _, a, b, dist = pcall(map.findClosestRoad, env.point(x, y, z))
      local okMap, data = pcall(map.getMap)
      local nodes = ok and okMap and type(data) == 'table' and data.nodes or nil
      local na, nb = nodes and a and nodes[a], nodes and b and nodes[b]
      if na and nb and na.pos and nb.pos then
        local ax, ay, bx, by = na.pos.x, na.pos.y, nb.pos.x, nb.pos.y
        local half = ((tonumber(na.radius) or 0) + (tonumber(nb.radius) or 0)) / 2
        local sx, sy = bx - ax, by - ay
        local len2 = sx * sx + sy * sy
        if len2 > 0.01 then
          local t = math.max(0, math.min(1, ((px0 - ax) * sx + (py0 - ay) * sy) / len2))
          local px, py = ax + sx * t, ay + sy * t
          local off = math.sqrt((px0 - px) ^ 2 + (py0 - py) ^ 2)
          if off <= math.max(M.SNAP_METRES, half) and (not finite(dist) or dist <= math.max(M.SNAP_METRES, half) * 2) then
            local len = math.sqrt(len2)
            local ux, uy = sx / len, sy / len
            -- Along the road, the way the car points.
            if ux * hx + uy * hy < 0 then ux, uy = -ux, -uy end
            x, y, hx, hy, snapped = px, py, ux, uy, true
            if fit and half > 0 then width = math.max(trials.MIN_WIDTH, math.min(trials.MAX_WIDTH, half * 2 + M.SNAP_MARGIN)) end
          end
        end
      end
    end
    local lat, lon = trialTimer.shift({ lat = c.lat, lon = c.lon }, x - c.pos.x, y - c.pos.y)
    local heading = (math.deg(math.atan2(hx, hy)) + 360) % 360
    return { lat = lat, lon = lon, heading = math.floor(heading * 10 + 0.5) / 10 % 360,
      width = math.floor(width * 10 + 0.5) / 10, snapped = snapped, x = x, y = y }
  end

  -- A new gate where the car is (the track builder's Drop gate): { lat, lon, alt, heading, width, snapped }. On the
  -- road under the car when the game's road map has one there: centred on it, facing along it the way the car points,
  -- as wide as it plus a margin. Else where the car is, facing the way it points, the default width. nil with no car.
  function w:snap()
    local c = here()
    if not c then return nil end
    local dir = call(c.object, 'getDirectionVector')
    local hx, hy = 0, 1
    if dir and finite(dir.x) and finite(dir.y) and (dir.x ~= 0 or dir.y ~= 0) then
      local len = math.sqrt(dir.x * dir.x + dir.y * dir.y)
      hx, hy = dir.x / len, dir.y / len
    end
    local g = snapNear(c, c.pos.x, c.pos.y, c.pos.z, hx, hy, trials.DEFAULT_WIDTH, true)
    g.x, g.y, g.alt = nil, nil, c.alt or 0
    return g
  end

  -- A gate placed on the map in the Track maker page: at (lat, lon), on the road there if the game has that road
  -- loaded, facing heading (degrees) or the other way along the road. Its height is the ground's there when the game
  -- has it, else alt. Without a width it's as wide as the road. nil with no car.
  function w:snapAt(lat, lon, heading, width, alt)
    local c = here()
    if not c or not finite(lat) or not finite(lon) then return nil end
    local east, north = trialTimer.offset({ lat = c.lat, lon = c.lon }, lat, lon)
    local x, y = c.pos.x + east, c.pos.y + north
    local z = c.pos.z
    if finite(alt) and finite(c.alt) then z = c.pos.z + (alt - c.alt) end
    local h = math.rad(finite(heading) and heading or 0)
    local g = snapNear(c, x, y, z, math.sin(h), math.cos(h), finite(width) and width or trials.DEFAULT_WIDTH, not finite(width))
    if not g.snapped then g.lat, g.lon = lat, lon end
    local ground = env.groundBelow(g.x, g.y, z)
    if ground and finite(c.alt) and math.abs(ground - z) < 200 then
      g.alt = math.floor((c.alt + ground - c.pos.z) * 10 + 0.5) / 10
    else
      g.alt = finite(alt) and alt or (c.alt or 0)
    end
    g.x, g.y = nil, nil
    return g
  end

  -- Whether Earth has loaded the world around the car: there is ground under it.
  function w:ready()
    local c = here()
    return c ~= nil and env.groundBelow(c.pos.x, c.pos.y, c.pos.z) ~= nil
  end

  -- Which start spot to use: right and back, in metres. The usual one (the middle, a little behind the line) when no
  -- other car is near the start. Else one of the free spots, picked by this player's number on the server, so two
  -- players starting at the same moment (who see the same free spots) don't both take the same one.
  function w:startSlot(start, at, c, fx, fy)
    local ownId = call(c.object, 'getID')
    local others = env.others and env.others(ownId) or {}
    local near = {}
    for _, o in ipairs(type(others) == 'table' and others or {}) do
      if finite(o.x) and finite(o.y) then
        local dx, dy = o.x - at.x, o.y - at.y
        -- Along: ahead of the line is positive. Across: right is positive.
        local along, across = dx * fx + dy * fy, dx * fy - dy * fx
        if math.abs(along) < 20 and math.abs(across) < 20 then near[#near + 1] = { along = along, across = across } end
      end
    end
    if #near == 0 then return 0, M.BEHIND_START end
    local room = (finite(start.width) and start.width or trials.DEFAULT_WIDTH) / 2 - M.SLOT_EDGE
    local slots = {}
    for _, s in ipairs(M.SLOTS) do
      if math.abs(s[1]) <= room then slots[#slots + 1] = s end
    end
    local function free(s)
      for _, o in ipairs(near) do
        if math.abs(o.across - s[1]) < M.SLOT_ACROSS and math.abs(o.along + s[2]) < M.SLOT_ALONG then return false end
      end
      return true
    end
    if not self.slotTurn then
      local n = env.playerNumber and env.playerNumber()
      self.slotTurn = n and math.floor(n) or math.random(0, 99)
    end
    local open = {}
    for _, s in ipairs(slots) do if free(s) then open[#open + 1] = s end end
    if #open > 0 then
      local s = open[self.slotTurn % #open + 1]
      return s[1], s[2]
    end
    -- Every spot taken: the usual one (BeamNG moves the car clear of the others).
    return 0, M.BEHIND_START
  end

  -- Sets the car down on the start line, a little behind it, facing the way the start gate faces. A reset to the game.
  function w:placeAtStart(track)
    local c = here()
    local start = track and track.checkpoints and track.checkpoints[1]
    if not c or not start then return false end
    local h = math.rad(start.heading or 0)
    local fx, fy = math.sin(h), math.cos(h)
    local at = self:gatePos(start, c)
    if not at then return false end
    local right, back = self:startSlot(start, at, c, fx, fy)
    -- Right of the way the gate faces (fx, fy) is (fy, -fx).
    local x, y = at.x - fx * back + fy * right, at.y - fy * back - fx * right
    local z = env.groundBelow(x, y, at.z) or at.z
    local s = env.spawn()
    local ok = pcall(function()
      local pos, rot = env.point(x, y, z), env.upright(env.point(fx, fy, 0))
      if type(s) == 'table' and type(s.safeTeleport) == 'function' then
        s.safeTeleport(c.object, pos, rot)
      else
        c.object:setPositionRotation(x, y, z + 0.5, rot.x, rot.y, rot.z, rot.w)
      end
    end)
    if ok and self.frozen then self:refreeze() end
    return ok
  end

  -- Holds the car still (the countdown) or lets it go: only told to the car when it changes.
  function w:freeze(on)
    on = on and true or false
    if on == self.frozen then return end
    self.frozen = on
    local car = env.vehicle()
    if car then call(car, 'queueLuaCommand', 'controller.setFreeze(' .. (on and 1 or 0) .. ')') end
  end
  -- A reset lets the car go: held again when it should be.
  function w:refreeze()
    if not self.frozen then return end
    local car = env.vehicle()
    if car then call(car, 'queueLuaCommand', 'controller.setFreeze(1)') end
  end

  -- The GPS to a checkpoint. nil leaves Earth's GPS as it is (the job's comes back with the player's own car).
  function w:gps(cp, name)
    if not cp or not adapter or not adapter.setDestination then return false end
    return adapter:setDestination({ latitude = cp.lat, longitude = cp.lon }, name) == true
  end

  -- ----- The markers -----
  -- Two of ours, reused: the next gate and the one after (before GO: the start and the first gate).
  local function marker(i)
    w.markers = w.markers or {}
    if w.markers[i] ~= nil then return w.markers[i] or nil end
    local loader = env.markers()
    local ok, m = false, nil
    if loader then ok, m = pcall(loader.createRaceMarker, true, M.MARKER) end
    w.markers[i] = ok and type(m) == 'table' and m or false
    return w.markers[i] or nil
  end

  -- Puts marker i on gate (or hides it) in mode.
  local function show(i, gate, mode, c, dt, dtSim)
    local m = marker(i)
    if not m then return end
    local was = w.shown[i] or {}
    if not gate then
      if was.mode ~= 'hidden' then pcall(m.setMode, m, 'hidden') end
      w.shown[i] = { mode = 'hidden' }
      pcall(m.update, m, dt, dtSim)
      return
    end
    local at = w:gatePos(gate, c)
    if not at then return end
    local moved = was.gate ~= gate or not was.at or w.rebasedSince
      or math.abs(was.at.x - at.x) + math.abs(was.at.y - at.y) + math.abs(was.at.z - at.z) > M.MOVE_METRES
    if moved then
      local h = math.rad(gate.heading or 0)
      pcall(m.setToCheckpoint, m, { pos = env.point(at.x, at.y, at.z), radius = (gate.width or 12) / 2,
        normal = env.point(math.sin(h), math.cos(h), 0) })
    end
    if moved or was.mode ~= mode then pcall(m.setMode, m, mode) end
    w.shown[i] = { gate = gate, at = at, mode = mode }
    pcall(m.update, m, dt, dtSim)
  end

  -- Every frame: the markers where the run's gates are now. dt and dtSim for the markers' own fading.
  function w:draw(run, dt, dtSim)
    local c = self.last or here()
    local plan = run and M.plan(run) or {}
    for i = 1, math.max(2, #(self.markers or {})) do
      local p = plan[i]
      show(i, p and p.mode and p.gate or nil, p and p.mode, c, dt or 0, dtSim or 0)
    end
    self.rebasedSince = nil
  end

  -- The track builder: every gate at once, numbered by place. The start green, the finish blue (a circuit's is the
  -- start), the gate picked to move or delete yellow, the rest red.
  function w:drawGates(gates, kind, selected, dt, dtSim)
    local c = self.last or here()
    local n = #(gates or {})
    for i = 1, math.max(n, #(self.markers or {})) do
      local g = gates and gates[i]
      local mode
      if g then
        if i == selected then mode = 'recovery'
        elseif i == 1 then mode = 'start'
        elseif i == n and kind ~= 'circuit' then mode = 'final'
        else mode = 'default' end
      end
      show(i, g, mode, c, dt or 0, dtSim or 0)
    end
    self.rebasedSince = nil
  end

  -- The ghost ball at lat, lon this frame, a little above the road under it. Drawn every frame while it shows.
  -- trend: 'gain' (green), 'lose' (red) or nil (blue). Returns true when drawn (not when faded out, close to the car).
  function w:drawGhost(lat, lon, trend)
    local c = self.last or here()
    if not c or not finite(lat) or not finite(lon) or not env.sphere then return false end
    local east, north = trialTimer.offset({ lat = c.lat, lon = c.lon }, lat, lon)
    local x, y = c.pos.x + east, c.pos.y + north
    local ground = env.groundBelow(x, y, c.pos.z)
    local z = (ground and math.abs(ground - c.pos.z) < 60 and ground or c.pos.z) + M.GHOST_HEIGHT
    local col = trend == 'gain' and M.GHOST_GAIN_COLOR or trend == 'lose' and M.GHOST_LOSE_COLOR or M.GHOST_COLOR
    local dz = z - c.pos.z
    local d = math.sqrt(east * east + north * north + dz * dz)
    local fade = (d - M.GHOST_FADE_NEAR) / (M.GHOST_FADE_FAR - M.GHOST_FADE_NEAR)
    if fade > 1 then fade = 1 end
    if fade <= 0.02 then return false end
    local ok, drawn = pcall(env.sphere, env.point(x, y, z), M.GHOST_RADIUS, col[1], col[2], col[3], col[4] * fade)
    return ok and drawn == true
  end

  -- BeamNG.Earth moved its world: every marker is put back on its gate next frame.
  function w:rebased() self.rebasedSince = true end

  -- The run is over: the markers go, and the car is let go.
  function w:clear()
    for _, m in pairs(self.markers or {}) do
      if m then pcall(m.clearMarkers, m) end
    end
    self.markers, self.shown = nil, {}
    self:freeze(false)
  end

  return w
end

return M
