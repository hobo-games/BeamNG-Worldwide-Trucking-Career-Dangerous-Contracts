-- Time Trials' track builder (Make a track on the Time Trials tab), online. Written for Earth Freight from its own
-- spec. The player drives the route in the race car and drops gates as they go: each snaps to the road under the car
-- (trialWorld's snap). Every gate shows in the world as it's built. A gate can be picked, then moved to where the car
-- is now, deleted, or moved up or down the order; Undo takes back the last change. The builder also counts the metres
-- driven between gates (the road), which the server uses to check times. Before a track can be sent, its maker must
-- finish one clean test run on it, which plays exactly like a real run. Sending puts it on Player tracks.
-- While Time Trials are paused only the server's admins can build (to make the weekly tracks). Attached by trialRuns.
-- The Track maker page (trackMakerPage.lua, in the player's web browser) shows the same track on a map: its gates can
-- be dragged, added between others, turned, widened or deleted there, which changes the track here just like the
-- buttons on the tab do. So a track changed on the map needs a new test run too.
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
  local d = { id = 'test', name = b.name, type = b.type, checkpoints = cps,
    laps = b.type == 'circuit' and (b.laps or 1) > 1 and b.laps or nil }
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

  -- The way a gate at (lat, lon) between gates `before` and `after` faces: along the route from one to the other.
  local function along(before, after, lat, lon, fallback)
    local x, y = 0, 0
    if before then
      local e, n = trialTimer.offset(before, lat, lon)
      local l = math.sqrt(e * e + n * n)
      if l > 0.5 then x, y = x + e / l, y + n / l end
    end
    if after then
      local e, n = trialTimer.offset({ lat = lat, lon = lon }, after.lat, after.lon)
      local l = math.sqrt(e * e + n * n)
      if l > 0.5 then x, y = x + e / l, y + n / l end
    end
    if x * x + y * y < 0.01 then return fallback or 0 end
    return (math.deg(math.atan2(x, y)) + 360) % 360
  end
  local function metres(a, lat, lon)
    local e, n = trialTimer.offset(a, lat, lon)
    return math.sqrt(e * e + n * n)
  end
  local function onEarth(lat, lon)
    return type(lat) == 'number' and type(lon) == 'number' and lat == lat and lon == lon
      and lat >= -85 and lat <= 85 and lon >= -180 and lon <= 180
  end
  -- The gates either side of place k: of a new gate there, or (skip) of the gate there now, which is left out.
  local function neighbours(b, k, skip)
    local list = {}
    for j, g in ipairs(b.gates) do if not (skip and j == k) then list[#list + 1] = g end end
    local before, after = list[k - 1], list[k]
    if b.type == 'circuit' and #list > 0 then before, after = before or list[#list], after or list[1] end
    return before, after
  end
  local function tooClose(b, lat, lon, before, after)
    for _, g in ipairs({ before, after }) do
      if g and metres(g, lat, lon) < 20 then
        for i, h in ipairs(b.gates) do if h == g then return i end end
      end
    end
    return nil
  end

  -- The Track maker page moved gate i to (lat, lon) on the map: on the road there if the game has it loaded.
  function c:builderPlace(i, lat, lon)
    local b = ready(self)
    if not b or not b.gates[i] or not onEarth(lat, lon) then return false end
    local old = b.gates[i]
    local before, after = neighbours(b, i, true)
    local near = tooClose(b, lat, lon, before, after)
    if near then b.feedback = 'Too close to gate ' .. near .. ': keep gates at least 20 m apart.'; return false end
    local g = self.trialWorld:snapAt(lat, lon, along(before, after, lat, lon, old.heading), old.width, old.alt)
    if not g then return false end
    remember(b)
    b.gates[i] = g
    forgetRoad(b, i)
    changed(b, 'Gate ' .. i .. ' moved on the map' .. (g.snapped and ', onto the road.' or '.'))
    return true
  end

  -- The Track maker page added a gate on the map at (lat, lon), to be gate k (the ones from k on move down one).
  function c:builderInsert(k, lat, lon)
    local b = ready(self)
    local n = b and #b.gates
    if not b or type(k) ~= 'number' or k ~= math.floor(k) or k < 1 or k > n + 1 or not onEarth(lat, lon) then return false end
    if n >= trials.MAX_CHECKPOINTS then b.feedback = 'At most ' .. trials.MAX_CHECKPOINTS .. ' gates.'; return false end
    local before, after = neighbours(b, k, false)
    local near = tooClose(b, lat, lon, before, after)
    if near then b.feedback = 'Too close to gate ' .. near .. ': keep gates at least 20 m apart.'; return false end
    local g = self.trialWorld:snapAt(lat, lon, along(before, after, lat, lon, 0), nil, (before or after or {}).alt)
    if not g then return false end
    remember(b)
    local road = {}
    for j = 1, n do road[j < k and j or j + 1] = b.road[j] end
    table.insert(b.gates, k, g)
    b.road = road
    forgetRoad(b, k)
    b.selected = nil
    changed(b, (k == 1 and 'New start line' or ('Gate ' .. k)) .. ' added on the map' .. (g.snapped and ', on the road.' or '.'))
    return true
  end

  -- Turns gate i by `by` degrees (clockwise), for a gate on the map that faces the wrong way.
  function c:builderTurn(i, by)
    local b = ready(self)
    by = tonumber(by)
    if not b or not b.gates[i] or not by or by ~= by or math.abs(by) > 180 or by == 0 then return false end
    remember(b)
    b.gates[i].heading = math.floor(((b.gates[i].heading + by) % 360) * 10 + 0.5) / 10 % 360
    changed(b, 'Gate ' .. i .. ' turned.')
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
    changed(b, kind == 'circuit' and 'A circuit: laps back through the start. Pick how many.' or 'A sprint: start to finish.')
    return true
  end

  -- A circuit's laps, 1 to MAX_LAPS. The test run is one lap, so changing them needs no new test.
  function c:builderLaps(n)
    local b = self.builder
    n = tonumber(n)
    if not b or b.type ~= 'circuit' or not n or n ~= math.floor(n) or n < 1 or n > trials.MAX_LAPS then return false end
    b.laps = n
    b.feedback = n == 1 and 'One lap.' or (n .. ' laps.')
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
    -- A test is one lap, however many the track has: it checks the gates.
    track.laps = nil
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
    if not (self.mp and self.mp.trackAdd and self.mp:trackAdd({ name = d.name, type = d.type, laps = d.laps, checkpoints = d.checkpoints, road = d.road })) then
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

  -- For the Track maker page (/trackmaker): the track being made, with every gate's place, and the car.
  function c:trackMakerView()
    local car = self.trialWorld and self.hire and self.hire.trial and self.trialWorld:car() or nil
    local out = { ok = true, car = car and { lat = car.lat, lon = car.lon } or nil, minWidth = trials.MIN_WIDTH,
      maxWidth = trials.MAX_WIDTH, maxGates = trials.MAX_CHECKPOINTS, maxLaps = trials.MAX_LAPS }
    local b = self.builder
    if not b then
      out.open = false
      out.problem = self:builderProblem() or 'Press Make a sprint or Make a circuit on the Time Trials tab in the game.'
      return out
    end
    local track, why = self:builderCheck()
    local gates = {}
    for i, g in ipairs(b.gates) do
      gates[i] = { lat = g.lat, lon = g.lon, alt = g.alt, heading = g.heading, width = g.width, snapped = g.snapped or false }
    end
    out.open, out.name, out.type, out.laps = true, b.name, b.type, b.type == 'circuit' and (b.laps or 1) or nil
    out.gates, out.selected, out.feedback, out.problem = gates, b.selected, b.feedback, why
    out.km = track and track.length / 1000 or nil
    out.inCar = ready(self) ~= nil
    out.testing = (self.trial and self.trial.test) and true or false
    out.tested = b.tested == M.signature(b)
    out.canUndo = #b.undo > 0
    return out
  end

  -- A change from the Track maker page (/trackmaker/edit?a=...): { ok, feedback }.
  function c:trackMakerEdit(q)
    local b = self.builder
    if not b then return { ok = false, feedback = 'Open Make a track on the Time Trials tab in the game first.' } end
    if self.trial and self.trial.test then return { ok = false, feedback = 'Finish or stop the test run first.' } end
    if not ready(self) then return { ok = false, feedback = 'Get back in the race car to change the track.' } end
    q = type(q) == 'table' and q or {}
    local a, i = q.a, tonumber(q.i)
    local done = false
    if a == 'move' then done = self:builderPlace(i, tonumber(q.lat), tonumber(q.lon))
    elseif a == 'add' then done = self:builderInsert(i, tonumber(q.lat), tonumber(q.lon))
    elseif a == 'delete' then done = self:builderDelete(i)
    elseif a == 'width' then done = self:builderWidth(i, tonumber(q.w))
    elseif a == 'turn' then done = self:builderTurn(i, tonumber(q.by))
    elseif a == 'select' then done = self:builderSelect(i and i > 0 and i or nil)
    elseif a == 'laps' then done = self:builderLaps(tonumber(q.n))
    elseif a == 'type' then done = self:builderType(q.kind)
    elseif a == 'name' then done = self:builderName(q.name)
    elseif a == 'undo' then done = self:builderUndo()
    end
    return { ok = done == true, feedback = b.feedback }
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
    return { open = true, name = b.name, type = b.type, laps = b.type == 'circuit' and (b.laps or 1) or nil,
      maxLaps = trials.MAX_LAPS, gates = gates, count = #b.gates, max = trials.MAX_CHECKPOINTS,
      km = track and track.length / 1000 or nil, problem = why, picked = b.selected, feedback = b.feedback,
      inCar = ready(self) ~= nil or nil, testing = (self.trial and self.trial.test) and true or nil,
      tested = (b.tested == M.signature(b)) or nil, testResult = b.testResult, sendAllowed = sendProblem == nil,
      sendProblem = sendProblem, sending = b.sending ~= nil or nil, canUndo = #b.undo > 0 or nil,
      mapUrl = self.streetView and self.streetView.on and self.streetView:windowUrl('track-maker') or nil }
  end
end

return M
