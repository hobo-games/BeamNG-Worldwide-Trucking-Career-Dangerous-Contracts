-- Time Trials' track builder (Make a track on the Time Trials tab), online. Written for Earth Freight from its own
-- spec. The player drives the route in the race car and drops gates as they go: each snaps to the road under the car
-- (trialWorld's snap). Every gate shows in the world as it's built. A gate can be picked, then moved to where the car
-- is now, deleted, or moved up or down the order; Undo takes back the last change. The builder also counts the metres
-- driven between gates (the road), which the server uses to check times. Before a track can be sent, its maker must
-- finish one clean test run on it, which plays exactly like a real run. Sending puts it on Player tracks.
-- While Time Trials are paused only the server's admins can build (to make the weekly tracks). Attached by trialRuns.
local trials = require('earthFreight/trials')
local trialTimer = require('earthFreight/trialTimer')
local M = {}

-- How many changes Undo remembers.
M.UNDO = 30
-- Driving further than this in one frame is a teleport: the road of that section is not known.
M.JUMP_METRES = 50
-- How long to wait for the server's answer to Send.
M.SEND_SECONDS = 20

local function copyGate(g) return { lat = g.lat, lon = g.lon, alt = g.alt, heading = g.heading, width = g.width } end
local function copyList(list)
  local out = {}
  for i, v in ipairs(list) do out[i] = v end
  return out
end

-- The track the builder has now, as the rules check it: { id = 'test', name, type, checkpoints, road }.
-- A section whose road isn't known (moved, teleported, a circuit's way back to the start) counts as its straight line.
function M.def(b)
  local cps = {}
  for i, g in ipairs(b.gates) do cps[i] = copyGate(g) end
  local d = { id = 'test', name = b.name, type = b.type, checkpoints = cps }
  local straight = #cps >= 2 and trials.sections(d) or {}
  if #straight > 0 then
    d.road = {}
    for i, m in ipairs(straight) do
      local r = type(b.road[i]) == 'number' and b.road[i] or m
      d.road[i] = math.floor(math.max(m, math.min(r, m * trials.ROAD_TIMES + 500)) + 0.5)
    end
  end
  return d
end

-- A short text that changes whenever the track does: a test run counts for the track as it was then.
function M.signature(b)
  local parts = { b.type or '' }
  for _, g in ipairs(b.gates) do
    parts[#parts + 1] = string.format('%.6f,%.6f,%.1f,%.1f', g.lat, g.lon, g.heading, g.width)
  end
  return table.concat(parts, ';')
end

function M.attach(c)
  -- Why Make a track is off, or nil.
  function c:builderProblem()
    if not self:trialsOnline() then return 'Making tracks is online only. Join the server.' end
    if trials.PAUSED and not (self.mp and self.mp.admin) then
      return 'Making tracks comes back with Time Trials. Until then only the server\'s admins can make them.'
    end
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived or not self.garage or not self.trialWorld then
      return 'Time Trials open once you are at your start or last save.'
    end
    if self.hire and not self.hire.trial then return self:awayText() end
    if self.trial and self.trial.run and (self.trial.run.state == 'staged' or self.trial.run.state == 'running') then
      return 'Finish or stop this run first.'
    end
    if not self.hire then return self:leaveCarProblem('race') end
    return nil
  end

  -- Make a track: the race car is brought out where the car is (or the one already out is used), and gates can be
  -- dropped.
  function c:builderStart(kind)
    if self.builder then return true end
    local problem = self:builderProblem()
    if problem then self.trialFeedback = problem; return false end
    self:clearTrial()
    self.builder = { name = nil, type = kind == 'circuit' and 'circuit' or 'sprint', gates = {}, road = {}, driven = 0,
      undo = {}, selected = nil, feedback = 'Drive to where the track starts, then press Drop gate.' }
    self.trialFeedback = nil
    if self.hire then return true end
    if not self:bringRaceCar() then
      self.builder = nil
      return false
    end
    self.diag:event('builder_started', self.builder.type)
    return true
  end

  local function ready(self)
    local b = self.builder
    return b and self.hire and self.hire.trial and self.hire.stage == 'flying' and not self.trial and b or nil
  end

  -- Remembers the builder as it is, for Undo.
  local function remember(b)
    local gates = {}
    for i, g in ipairs(b.gates) do gates[i] = copyGate(g) end
    b.undo[#b.undo + 1] = { gates = gates, road = copyList(b.road), type = b.type, selected = b.selected }
    while #b.undo > M.UNDO do table.remove(b.undo, 1) end
  end
  -- The roads of the sections either side of gate i aren't known any more (moved, deleted or reordered).
  local function forgetRoad(b, i)
    b.road[i - 1], b.road[i] = nil, nil
    if b.type == 'circuit' then
      local n = #b.gates
      if i == 1 then b.road[n] = nil end
      if i == n then b.road[n] = nil end
    end
  end
  -- A change: the test run counts only for the track as it was tested (tested is that track's signature), so Undo
  -- back to it counts again.
  local function changed(b, text)
    b.feedback = text
    if b.testResult and not b.testResult.ok then b.testResult = nil end
  end

  -- Drop gate: a new gate where the car is, on the road, after the last one. With a gate picked, Move here instead.
  function c:builderDrop()
    local b = ready(self)
    if not b then return false end
    if b.selected then return self:builderMoveHere() end
    if #b.gates >= trials.MAX_CHECKPOINTS then b.feedback = 'At most ' .. trials.MAX_CHECKPOINTS .. ' gates.'; return false end
    local g = self.trialWorld:snap()
    if not g then b.feedback = 'Get in the race car first.'; return false end
    local last = b.gates[#b.gates]
    if last then
      local e, n = trialTimer.offset(last, g.lat, g.lon)
      if math.sqrt(e * e + n * n) < 20 then b.feedback = 'Too close to the last gate: drive at least 20 m on.'; return false end
    end
    remember(b)
    b.gates[#b.gates + 1] = g
    if #b.gates > 1 then b.road[#b.gates - 1] = b.driven end
    b.driven = 0
    changed(b, (#b.gates == 1 and 'Start line dropped' or ('Gate ' .. #b.gates .. ' dropped'))
      .. (g.snapped and ', on the road.' or '. No road found here, so it is where the car is.'))
    return true
  end

  -- Pick a gate (or nil to pick none), to move or delete it.
  function c:builderSelect(i)
    local b = ready(self)
    if not b then return false end
    if i ~= nil and not b.gates[i] then return false end
    b.selected = i
    b.feedback = i and ('Gate ' .. i .. ' picked: drive to its new place and press Move here, or Delete it.') or nil
    return true
  end

  -- Move the picked gate to where the car is now.
  function c:builderMoveHere()
    local b = ready(self)
    local i = b and b.selected
    if not i or not b.gates[i] then return false end
    local g = self.trialWorld:snap()
    if not g then return false end
    remember(b)
    b.gates[i] = g
    forgetRoad(b, i)
    b.selected = nil
    changed(b, 'Gate ' .. i .. ' moved here.')
    return true
  end

  function c:builderDelete(i)
    local b = ready(self)
    i = i or (b and b.selected)
    if not b or not i or not b.gates[i] then return false end
    remember(b)
    local n, road = #b.gates, {}
    -- Sections before the gate stay; the two either side of it become one, not driven; the rest move up one.
    for k = 1, n do
      if k < i - 1 then road[k] = b.road[k] elseif k >= i then road[k] = b.road[k + 1] end
    end
    road[i - 1] = nil
    if b.type == 'circuit' then road[n - 1] = nil end
    table.remove(b.gates, i)
    b.road = road
    b.selected = nil
    changed(b, 'Gate ' .. i .. ' deleted.')
    return true
  end

  -- Moves gate i one place up (-1) or down (1) the order.
  function c:builderReorder(i, by)
    local b = ready(self)
    if not b or not b.gates[i] or (by ~= -1 and by ~= 1) or not b.gates[i + by] then return false end
    remember(b)
    forgetRoad(b, i); forgetRoad(b, i + by)
    b.gates[i], b.gates[i + by] = b.gates[i + by], b.gates[i]
    b.selected = b.selected and (b.selected == i and i + by or b.selected) or nil
    changed(b, 'Gate ' .. i .. ' is now gate ' .. (i + by) .. '.')
    return true
  end

  -- A gate's width in metres, within the rules.
  function c:builderWidth(i, metres)
    local b = ready(self)
    metres = tonumber(metres)
    if not b or not b.gates[i] or not metres then return false end
    metres = math.max(trials.MIN_WIDTH, math.min(trials.MAX_WIDTH, math.floor(metres + 0.5)))
    if metres == b.gates[i].width then return true end
    remember(b)
    b.gates[i].width = metres
    changed(b, 'Gate ' .. i .. ' is ' .. metres .. ' m wide.')
    return true
  end

  function c:builderType(kind)
    local b = self.builder
    if not b or (kind ~= 'sprint' and kind ~= 'circuit') or kind == b.type then return false end
    remember(b)
    b.type = kind
    -- The section back to the start: not driven yet.
    b.road[#b.gates] = nil
    changed(b, kind == 'circuit' and 'A circuit: one lap, back through the start.' or 'A sprint: start to finish.')
    return true
  end

  function c:builderName(text)
    local b = self.builder
    if not b then return false end
    b.name = trials.trackName(text)
    return b.name ~= nil
  end

  function c:builderUndo()
    local b = ready(self)
    local last = b and b.undo[#b.undo]
    if not last then return false end
    b.undo[#b.undo] = nil
    b.gates, b.road, b.type, b.selected = last.gates, last.road, last.type, last.selected
    changed(b, 'Undone.')
    return true
  end

  -- The rules' answer for the track as it is: the checked track, or nil and why.
  function c:builderCheck()
    local b = self.builder
    if not b then return nil, 'No track.' end
    local d = M.def(b)
    d.name = d.name or 'Test'
    return trials.checkTrack(d)
  end

  -- Test run: the track as it is, raced as a real run would be (from the start, a free teleport when it's far). No
  -- time goes to the server. A clean finish lets the track be sent.
  function c:builderTest()
    local b = ready(self)
    if not b then return false end
    local track, why = self:builderCheck()
    if not track then b.feedback = why; return false end
    self:clearTrial()
    b.selected = nil
    b.testing = M.signature(b)
    trials.BY_ID.test = track
    self.trial = { track = 'test', stage = 'going', at = self.clock, test = true, run = trialTimer.new(track) }
    b.feedback = nil
    return true
  end

  -- A test run finished (trialRuns' trialFinished): clean and believable, the track can be sent as it is.
  function c:builderTested(time, splits, resets)
    local b = self.builder
    if not b then return end
    local track = trials.BY_ID.test
    local ok, why = trials.believable(track, time, splits)
    if (resets or 0) > 0 then
      b.testResult = { time = time, ok = false, why = 'A test run with a reset does not count. Run it again.' }
    elseif not ok then
      b.testResult = { time = time, ok = false, why = why == 'too_fast' and 'That was faster than a car can go.' or 'The gates did not add up.' }
    else
      b.tested = b.testing
      b.testResult = { time = time, ok = true }
      -- Against the best clean test of the track as it is now, for the finish banner and its sound.
      local best = b.bestTest and b.bestTest.signature == b.testing and b.bestTest.time or nil
      if not best or time < best then b.bestTest = { signature = b.testing, time = time } end
      return best and time - best or nil, best == nil or nil
    end
  end

  -- Back to building after a test run: the run is cleared, the car stays where it is.
  function c:builderBack()
    local b = self.builder
    if not b or not self.trial or not self.trial.test then return false end
    if self.trial.run then self.trial.run:cancel('abort') end
    self:clearTrial()
    trials.BY_ID.test = nil
    b.testing = nil
    return true
  end

  -- Why Send is off, or nil.
  function c:builderSendProblem()
    local b = self.builder
    if not b then return 'No track.' end
    if trials.PAUSED and not (self.mp and self.mp.admin) then return self:builderProblem() end
    if not b.name then return 'Give the track a name.' end
    local _, why = self:builderCheck()
    if why then return why end
    if b.tested ~= M.signature(b) then return 'Finish a clean test run first.' end
    if b.sending then return 'Sending...' end
    return nil
  end

  -- Send to server: on Player tracks for everyone. Right after a test run too: the run is put away first.
  function c:builderSend()
    if self.builder and self.trial and self.trial.test then
      local state = self.trial.run and self.trial.run.state
      if state == 'staged' or state == 'running' then self.builder.feedback = 'Finish or stop the test run first.'; return false end
      if self:builderSendProblem() then self.builder.feedback = self:builderSendProblem(); return false end
      self:builderBack()
    end
    local b = ready(self)
    if not b then return false end
    local problem = self:builderSendProblem()
    if problem then b.feedback = problem; return false end
    local d = M.def(b)
    if not (self.mp and self.mp.trackAdd and self.mp:trackAdd({ name = d.name, type = d.type, checkpoints = d.checkpoints, road = d.road })) then
      b.feedback = 'Not connected to the server.'
      return false
    end
    b.sending, b.feedback = self.clock, 'Sending...'
    return true
  end

  -- The server's answer to Send: { ok, why, id, name }.
  function c:builderAnswered(d)
    local b = self.builder
    if not b or not b.sending or type(d) ~= 'table' then return end
    b.sending = nil
    if d.ok then
      self.builder = nil
      self.trialFeedback = (trials.trackName(d.name) or 'Your track') .. ' is on Player tracks for everyone to race.'
    else
      b.feedback = type(d.why) == 'string' and d.why:sub(1, 200) or 'The server did not take it.'
    end
  end

  -- Stop making the track: it's thrown away. The race car stays until Back to my car.
  function c:builderQuit()
    if not self.builder then return false end
    if self.trial and self.trial.test then self:builderBack() end
    self.builder = nil
    if self.trialWorld and self.trialWorld.clear then self.trialWorld:clear() end
    trials.BY_ID.test = nil
    return true
  end

  -- Every frame while building: the metres driven since the last gate, and the gates drawn.
  function c:builderUpdate(dtReal, dtSim)
    local b = ready(self)
    if not b then
      -- The race car went (back to the car some other way): so does the track.
      if self.builder and not (self.hire and self.hire.trial) then self:builderQuit() end
      return
    end
    local car = self.trialWorld:car()
    if car and b.at then
      local e, n = trialTimer.offset(b.at, car.lat, car.lon)
      local m = math.sqrt(e * e + n * n)
      if m > M.JUMP_METRES then
        -- A teleport: this section's road isn't known, and counts as its straight line.
        b.driven = nil
      elseif b.driven then
        b.driven = b.driven + m
      end
    end
    if car then b.at = { lat = car.lat, lon = car.lon } end
    if b.driven == nil and #b.gates == 0 then b.driven = 0 end
    self.trialWorld:drawGates(b.gates, b.type, b.selected, tonumber(dtReal) or 0, tonumber(dtSim) or 0)
  end

  -- For the Time Trials tab: the track being made, or whether Make a track is on.
  function c:builderView()
    local b = self.builder
    if not b then
      if not self:trialsOnline() then return nil end
      local problem = self:builderProblem()
      return { open = false, allowed = problem == nil, problem = problem }
    end
    if b.sending and self.clock - b.sending > M.SEND_SECONDS then
      b.sending, b.feedback = nil, 'No answer from the server. Try again.'
    end
    local track, why = self:builderCheck()
    local gates = {}
    for i, g in ipairs(b.gates) do
      gates[i] = { index = i, width = g.width, snapped = g.snapped or nil, picked = b.selected == i or nil,
        start = i == 1 or nil, finish = (i == #b.gates and b.type ~= 'circuit' and i > 1) or nil }
    end
    local sendProblem = self:builderSendProblem()
    return { open = true, name = b.name, type = b.type, gates = gates, count = #b.gates, max = trials.MAX_CHECKPOINTS,
      km = track and track.length / 1000 or nil, problem = why, picked = b.selected, feedback = b.feedback,
      inCar = ready(self) ~= nil or nil, testing = (self.trial and self.trial.test) and true or nil,
      tested = (b.tested == M.signature(b)) or nil, testResult = b.testResult, sendAllowed = sendProblem == nil,
      sendProblem = sendProblem, sending = b.sending ~= nil or nil, canUndo = #b.undo > 0 or nil }
  end
end

return M
