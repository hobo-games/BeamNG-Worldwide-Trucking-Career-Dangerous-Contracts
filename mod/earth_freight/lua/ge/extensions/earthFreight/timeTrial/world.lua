-- The game side of a time trial run: the car's position, speed and footprint for the run's timing, setting it down on
-- the start line, holding it still for the countdown and drawing the checkpoints. Adapted from Time Trials for
-- BeamNG.Earth by logicbox (WillTheConker), MIT licence, included with the author's permission
-- (https://github.com/logicbox/time-trials-for-beamng-earth, earthTimeTrial.lua). Its licence is LICENSE-time-trials.txt
-- at the top of the mod. Game globals only here: trialRuns.lua gets this from core.lua, and the tests a fake.
local geo = require('earthFreight/timeTrial/geo')
local checkpointDetector = require('earthFreight/timeTrial/checkpointDetector')
local renderer = require('earthFreight/timeTrial/renderer')
local M = {}

local function playerVehicle()
  local f = rawget(_G, 'getPlayerVehicle')
  if f then return f(0) end
  local be_ = rawget(_G, 'be')
  return be_ and be_:getPlayerVehicle(0)
end

local function vehicleById(id)
  local be_ = rawget(_G, 'be')
  local ok, veh = pcall(function() return be_ and be_:getObjectByID(id) end)
  return ok and veh or nil
end

-- The car's footprint for checkpointDetector.crossing: its bounding box seen from above, relative to its position.
local function carShape(veh, pos)
  local ok, shape = pcall(function()
    local d = veh:getDirectionVector()
    local fl = math.sqrt(d.x * d.x + d.y * d.y)
    if fl < 1e-6 then return nil end
    local fx, fy = d.x / fl, d.y / fl
    local rx, ry = fy, -fx
    local box = veh:getSpawnWorldOOBB()
    local c, h = box:getCenter(), box:getHalfExtents()
    local hl, hw = 0, 0
    for i, half in ipairs({ h.x, h.y, h.z }) do
      local a = box:getAxis(i - 1)
      hl = hl + math.abs((a.x * fx + a.y * fy) * half)
      hw = hw + math.abs((a.x * rx + a.y * ry) * half)
    end
    return { dx = c.x - pos.x, dy = c.y - pos.y, fwd = { x = fx, y = fy }, halfLength = hl, halfWidth = hw }
  end)
  if ok then return shape end
end

local function setFreeze(veh, on)
  pcall(function() veh:queueLuaCommand('controller.setFreeze(' .. (on and 1 or 0) .. ')') end)
end

function M.new()
  local w = { geo = geo, frozen = nil }

  -- Whether BeamNG.Earth's modding API is there (1.7 or later).
  function w:available() return (geo.isAvailable()) end

  -- The player's car now: { id, pos = {x, y, z}, speed (m/s), shape, dir = {x, y} }, or nil.
  function w:car()
    local veh = playerVehicle()
    if not veh then return nil end
    local ok, out = pcall(function()
      local p, v = veh:getPosition(), veh:getVelocity()
      local pos = { x = p.x, y = p.y, z = p.z }
      local d = veh:getDirectionVector()
      return { id = veh:getID(), pos = pos, speed = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z), shape = carShape(veh, pos),
        dir = d and { x = d.x, y = d.y } or nil }
    end)
    return ok and out or nil
  end

  -- Sets the car down behind the start line, along its heading, as Time Trials does after its Teleport to start. The
  -- game resets the car to do it. Returns true once asked.
  function w:placeAtStart(session)
    local line = session and session:startLine()
    local veh = playerVehicle()
    local shape = line and veh and carShape(veh, veh:getPosition())
    local spawn_, vec3_, quatFromDir_ = rawget(_G, 'spawn'), rawget(_G, 'vec3'), rawget(_G, 'quatFromDir')
    if not shape or not spawn_ or not vec3_ or not quatFromDir_ then return false end
    local at = checkpointDetector.startPlacement(line, shape)
    local ok = pcall(function()
      local p = veh:getPosition()
      spawn_.safeTeleport(veh, vec3_(at.x, at.y, p.z), quatFromDir_(vec3_(line.dir.x, line.dir.y, 0), vec3_(0, 0, 1)),
        nil, nil, false, nil, true)
    end)
    return ok
  end

  -- Holds the player's car still (the countdown), or lets it go.
  function w:freeze(on)
    local veh = playerVehicle()
    local id = on and veh and veh:getID() or nil
    if self.frozen and self.frozen ~= id then
      local old = vehicleById(self.frozen)
      if old then setFreeze(old, false) end
      self.frozen = nil
    end
    if id and self.frozen ~= id then
      setFreeze(veh, true)
      self.frozen = id
    end
  end
  -- The game's reset undoes a freeze: holds it again.
  function w:refreeze()
    local id = self.frozen
    self.frozen = nil
    if id then self:freeze(true) end
  end

  -- The run's checkpoints, every frame.
  function w:draw(session, car)
    if not session or not car or not geo.ready() then return end
    pcall(renderer.drawSession, session, car.pos, true, car.dir, false)
  end

  -- The GPS to a checkpoint (lat, lon), with its name.
  function w:gps(point, name)
    if point then pcall(geo.gpsSet, point.lat, point.lon, name) else pcall(geo.gpsClear) end
  end

  return w
end

return M
