-- From Time Trials for BeamNG.Earth by logicbox (WillTheConker), MIT licence, included with the author's
-- permission: https://github.com/logicbox/time-trials-for-beamng-earth (commit 2991a93). Only the require paths are
-- changed, so it does not clash with the original mod. Its licence is LICENSE-time-trials.txt at the top of the mod.
--
-- session: the run state machine and timing. Pure Lua, no game APIs: the
-- coordinate conversions come in through a `geo`-shaped adapter, so tests can
-- pass a flat fake.
--
--            load route
--   IDLE ───────────────▶ APPROACH ──(Start pressed: in start cylinder, slow)──▶ STAGED
--                                                                                  │
--                                                                                  │ countdown done
--                                                                                  ▼
--   IDLE ◀──(close)──── FINISHED ◀──────(last checkpoint)────────────────────── RUNNING
--                                                                                  │
--   APPROACH ◀──(after a moment)── CANCELLED ◀──(teleport, switch, abort, reset while staged)
--
-- Nothing starts on its own: the player presses Start (`start()`), which only
-- works while the car is stopped inside the start cylinder (`canStart`, so
-- the UI can enable the button); the game side then sets the car down just
-- behind the start line (`startLine`, across the front edge of the start) and
-- holds it still until GO, so there's no false start. After a cancel or
-- restart the player presses Start again.
--
-- Feed it one `update` per frame with the car's position and the simulation
-- time step. Read what happened from `popEvents()` and `snapshot()`. During
-- the countdown a 'count' event ({ n }) comes as each whole second is shown
-- (3, 2, 1), then 'go'.

local checkpointDetector = require('earthFreight/timeTrial/checkpointDetector')
local turnHintMod = require('earthFreight/timeTrial/turnHint')

local M = {}

local S = {
  IDLE = 'idle',
  APPROACH = 'approach',
  STAGED = 'staged',
  RUNNING = 'running',
  FINISHED = 'finished',
  CANCELLED = 'cancelled',
}
M.states = S

M.defaults = {
  countdown = 3,     -- s; 0 starts the clock as soon as the countdown would begin
  startDelay = 1,    -- s between pressing Start and the countdown's 3 (the car settles)
  stageSpeed = 1.0,  -- m/s, below this the car counts as stopped
  cancelHold = 2.5,  -- s (real time) to show why a run was cancelled
  jumpMin = 50,      -- m, backstop: a bigger jump in one frame cancels...
  jumpGrace = 0.5,   -- s (real time) ...unless the game reports a reset within this
  resetPenalty = 5,  -- s added to the clock per vehicle reset during a run, at once
}

local Session = {}
Session.__index = Session

local function copy(p) return { x = p.x, y = p.y, z = p.z } end

-- The order checkpoints are passed in after GO, as 1-based checkpoint indices.
-- Sprint: 2..N. Circuit: one lap, 2..N then 1, repeated until Stop (hot
-- lapping: there is no lap count).
function M.sequence(route)
  local n = #route.checkpoints
  local seq = {}
  for i = 2, n do seq[#seq + 1] = i end
  if route.type == 'circuit' then seq[#seq + 1] = 1 end
  return seq
end

-- route: a route table (see routeStore). geo: the geo adapter, or a fake with
-- toGame, toGeo, originEpoch, ready, rebasing.
-- opts: overrides for M.defaults, plus `best` (a times entry with `splits`)
-- to compute deltas against.
function M.new(route, geo, opts)
  local self = setmetatable({}, Session)
  self.route = route
  self.geo = geo
  self.opts = {}
  for k, v in pairs(M.defaults) do self.opts[k] = v end
  for k, v in pairs(opts or {}) do self.opts[k] = v end
  self.fastestRun = self.opts.fastestRun
  self.circuit = route.type == 'circuit'
  self.seq = M.sequence(route)
  self.perLap = #self.seq
  self.events = {}
  self.cache, self.cacheEpoch = {}, nil
  self:_toApproach()
  return self
end

function Session:_emit(name, data)
  data = data or {}
  data.event = name
  self.events[#self.events + 1] = data
end

function Session:popEvents()
  local e = self.events
  self.events = {}
  return e
end

function Session:_resetRun()
  self.clock = 0
  self.step = 1
  self.splits = {}
  self.lastSplit, self.lastDelta = nil, nil
  self.countdownLeft, self.delayLeft = nil, nil
  self.result = nil
  self.cancelReason = nil
  self.canStart = false
  self.inStart = false     -- approaching: the car's position is inside the start
  -- hot lapping (circuits)
  self.lapStart = 0       -- clock when the current lap began
  self.lapTimes = {}      -- completed laps this run
  self.curLap = {}        -- this lap's time so far at each sector (1..perLap)
  self.bestAt = {}        -- best lap time so far at each sector, over completed laps
  self.rows = {}          -- the HUD's rows, made as each checkpoint is passed
  self.resets = 0         -- vehicle resets this run
  self.penaltyNow = 0     -- reset penalties (s) since the last checkpoint: its row's, once passed
  self.penalties = {}     -- a sprint's penalties at each checkpoint (step k), where there were any
  self.jumpPending = nil  -- s left to wait for a reset after a jump
end

-- The checkpoint index to pass at step k (circuits go round and round).
function Session:target(k)
  if self.circuit then return self.seq[(k - 1) % self.perLap + 1] end
  return self.seq[k]
end

function Session:_toApproach()
  self:_resetRun()
  self.state = S.APPROACH
  self.p0, self.p0Geo, self.p0Time = nil, nil, nil
end

-- Game-space frame of checkpoint i ({pos, width, heightTol, needsAlt}), cached per
-- origin epoch. nil while the world isn't there.
function Session:checkpointFrame(i)
  local epoch = self.geo.originEpoch()
  if epoch ~= self.cacheEpoch then
    self.cache, self.cacheEpoch = {}, epoch
  end
  local f = self.cache[i]
  if f then return f end
  local g = self.route.checkpoints[i]
  if not g then return nil end
  local pos = self.geo.toGame(g.lat, g.lon, g.alt or 0)
  if not pos then return nil end
  f = {
    pos = pos,
    width = g.width or checkpointDetector.DEFAULT_WIDTH,
    -- a checkpoint still waiting for its altitude matches any height
    heightTol = g.needsAlt and math.huge or nil,
    needsAlt = g.needsAlt or nil,
  }
  self.cache[i] = f
  return f
end

-- Forget cached game positions (a checkpoint's altitude was filled in, say).
function Session:invalidate() self.cache = {} end

-- The start line in game space (checkpointDetector.startLine), cached with
-- the checkpoint frames. nil while the world isn't there.
function Session:startLine()
  local start = self:checkpointFrame(1)
  if not start then return nil end
  if self.cache.startLine then return self.cache.startLine end
  local c = self.route.checkpoints[1]
  local dir = self.geo.headingToGame(c.lat, c.lon, c.alt or 0, c.heading or 0)
  if not dir then return nil end
  self.cache.startLine = checkpointDetector.startLine(start, dir)
  return self.cache.startLine
end

-- Index of the next checkpoint the car must pass: the start while
-- approaching it; once Start is pressed, the first checkpoint after it.
function Session:nextCheckpointIndex()
  if self.state == S.RUNNING then return self:target(self.step) end
  if self.state == S.STAGED then return self:target(1) end
  if self.state == S.APPROACH then return 1 end
end

-- The next `n` checkpoint indices ahead, for drawing.
function Session:upcoming(n)
  local out = {}
  if self.state == S.APPROACH then
    out[1] = 1
    if n > 1 and self.seq[1] then out[2] = self.seq[1] end
  elseif self.state == S.STAGED then
    -- the start is hidden once Start is pressed: checkpoint 1 is next
    for k = 1, n do if self:target(k) then out[#out + 1] = self:target(k) end end
  elseif self.state == S.RUNNING then
    local last = self.circuit and (self.step + n - 1) or math.min(#self.seq, self.step + n - 1)
    for k = self.step, last do out[#out + 1] = self:target(k) end
  end
  return out
end

function Session:lap()
  if not self.circuit then return 1 end
  return math.floor((self.step - 1) / self.perLap) + 1
end

-- input: { pos = {x,y,z}, speed = m/s, dt = sim step s, dtReal = real step s,
--          shape = the car's footprint (checkpointDetector.crossing), or nil }
function Session:update(input)
  local st = self.state
  if st == S.IDLE or st == S.FINISHED then return end

  if st == S.CANCELLED then
    self.cancelHold = self.cancelHold - (input.dtReal or input.dt or 0)
    if self.cancelHold <= 0 then self:_toApproach() end
    return
  end

  local speed, dt = input.speed or 0, input.dt or 0

  -- The clock runs on through rebases and streaming hiccups; crossings are
  -- timed from the time of p0 (p0Time), so a skipped frame costs nothing.
  if st == S.RUNNING then self.clock = self.clock + dt end

  -- A jump with no reset reported in time (a reset's hook can come before or
  -- after the frame that sees the car move) cancels the run.
  if self.jumpPending then
    self.jumpPending = self.jumpPending - (input.dtReal or dt)
    if self.jumpPending <= 0 then
      self:cancel('jump')
      return
    end
  end

  -- Between a rebase's two frames the car is in the new frame but the
  -- conversions are still in the old one: remember p0 in route coordinates
  -- now and bring it back in onRebased.
  if self.geo.rebasing() then
    self.canStart = false
    if self.p0 and not self.p0Geo then
      local lat, lon, alt = self.geo.toGeo(self.p0)
      if lat then self.p0Geo = { lat, lon, alt } end
    end
    return
  end
  if not self.geo.ready() then
    self.canStart = false
    -- While running, keep p0: the segment from it is tested once the world
    -- is back, so a checkpoint passed during a streaming hiccup still counts (the
    -- jump backstop catches a real teleport). Elsewhere just start afresh.
    if st ~= S.RUNNING then self.p0 = nil end
    return
  end

  local p1 = copy(input.pos)
  local p0, t0 = self.p0, self.p0Time
  self.p0, self.p0Time = p1, self.clock

  if st == S.APPROACH then
    local start = self:checkpointFrame(1)
    self.inStart = start ~= nil and checkpointDetector.inside(start, p1)
    -- the car is set down behind the start line when Start is pressed, so
    -- where its nose is doesn't matter here
    self.canStart = self.inStart and self:startLine() ~= nil and speed < self.opts.stageSpeed
    return
  end
  if not p0 then return end

  if st == S.STAGED or st == S.RUNNING then
    local span = (st == S.RUNNING and t0) and (self.clock - t0) or dt
    local limit = math.max(self.opts.jumpMin, speed * math.max(dt, span) * 3)
    if checkpointDetector.distance(p0, p1) > limit then
      -- while running, wait a moment for the reset hook; nothing is tested
      -- across the move (p0 is already the new position)
      if st == S.RUNNING then
        self.jumpPending = self.opts.jumpGrace
      else
        self:cancel('jump')
      end
      return
    end
  end

  if st == S.STAGED then
    -- the car is held still until GO: nothing to test. First the pause
    -- after Start, then the countdown (any time left over goes on to it).
    if self.delayLeft then
      self.delayLeft = self.delayLeft - dt
      if self.delayLeft > 0 then return end
      dt = -self.delayLeft
      self.delayLeft = nil
      if not self:_beginCount() then return end
    end
    local shown = math.ceil(self.countdownLeft)
    self.countdownLeft = self.countdownLeft - dt
    if self.countdownLeft <= 0 then
      self:_go(-self.countdownLeft)
    elseif math.ceil(self.countdownLeft) ~= shown then
      self:_emit('count', { n = math.ceil(self.countdownLeft) })
    end

  elseif st == S.RUNNING then
    local ci = self:target(self.step)
    local checkpoint = self:checkpointFrame(ci)
    if checkpoint then
      -- any part of the car counts (the start, while staging, needs its
      -- centre)
      local f = checkpointDetector.crossing(checkpoint, p0, p1, input.shape)
      if f then
        t0 = t0 or (self.clock - dt)
        self:_passCheckpoint(t0 + f * (self.clock - t0))
      end
    end
  end
end

function Session:_go(leftover)
  self.state = S.RUNNING
  self.countdownLeft, self.delayLeft = nil, nil
  self.clock = leftover or 0
  self.p0Time = self.clock
  self:_emit('go')
end

function Session:_passCheckpoint(t)
  local k = self.step
  self.splits[k] = t
  self.lastSplit = t
  local penalty = self.penaltyNow > 0 and self.penaltyNow or nil
  self.penaltyNow = 0
  if self.circuit then return self:_passSector(k, t, penalty) end
  self.penalties[k] = penalty
  local b = self.fastestRun and self.fastestRun.splits and self.fastestRun.splits[k]
  self.lastDelta = b and (t - b) or nil
  self.step = k + 1
  self:_emit('split', { index = k, time = t, delta = self.lastDelta, checkpoint = self.seq[k] })
  if self.step > #self.seq then self:_finish(t) end
end

-- A circuit's checkpoint k passed at clock t. Its row: the sector's own time,
-- the lap time so far, and the delta of that against the best lap time at the
-- same point in any earlier lap this run, and the reset penalties in the
-- sector (penalty, s; nil if none). Crossing the line ends the lap.
function Session:_passSector(k, t, penalty)
  local n = (k - 1) % self.perLap + 1
  local lapTime = t - self.lapStart
  local best = self.bestAt[n]
  local row = {
    lap = math.floor((k - 1) / self.perLap) + 1,
    n = n,
    total = self.perLap,
    time = t - (self.splits[k - 1] or 0),
    lapTime = lapTime,
    delta = best and (lapTime - best) or nil,
    penalty = penalty,
  }
  self.rows[#self.rows + 1] = row
  self.curLap[n] = lapTime
  self.lastDelta = row.delta
  self.step = k + 1
  self:_emit('split', { index = k, time = t, delta = row.delta, checkpoint = self:target(k) })
  if n == self.perLap then
    self.lapTimes[#self.lapTimes + 1] = lapTime
    for i, v in pairs(self.curLap) do
      if not self.bestAt[i] or v < self.bestAt[i] then self.bestAt[i] = v end
    end
    self.curLap = {}
    self.lapStart = t
    self:_emit('lap', { lap = #self.lapTimes, time = lapTime })
  end
end

-- The Stop button (circuits): end the run, keeping the laps completed (each
-- was already reported with a 'lap' event); a lap in progress is dropped.
function Session:stop()
  if not self.circuit or self.state ~= S.RUNNING then return false end
  local laps, rows, fastestLap = {}, {}, nil
  for i, v in ipairs(self.lapTimes) do
    laps[i] = v
    if not fastestLap or v < fastestLap then fastestLap = v end
  end
  for i, r in ipairs(self.rows) do rows[i] = r end
  self.state = S.FINISHED
  self.result = { lapTimes = laps, fastestLap = fastestLap, rows = rows }
  self:_emit('finished', { circuit = true, laps = #laps, fastestLap = fastestLap })
  return true
end

function Session:_finish(total)
  self.clock = total
  self.state = S.FINISHED
  local splits = {}
  for k = 1, #self.splits do splits[k] = self.splits[k] end
  -- rows are frozen now: a new best replaces self.fastestRun straight after, and
  -- the finished display must still compare against the one it raced
  self.result = { total = total, splits = splits, rows = self:passedRows() }
  self:_emit('finished', { total = total })
end

-- Cancel a staged or running run. Reasons: 'reset', 'vehicle', 'teleport',
-- 'abort', 'jump'. Elsewhere it does nothing.
-- Aborting (the player's own choice) goes straight back to approaching the
-- start; the others hold the cancelled state for a moment to say why.
function Session:cancel(reason)
  if self.state ~= S.STAGED and self.state ~= S.RUNNING then return false end
  self.countdownLeft, self.delayLeft = nil, nil
  self.jumpPending = nil
  if reason == 'abort' then
    self:_toApproach()
  else
    self.state = S.CANCELLED
    self.cancelReason = reason
    self.cancelHold = self.opts.cancelHold
    self.p0, self.p0Geo = nil, nil
  end
  self:_emit('cancelled', { reason = reason })
  return true
end

-- The car was reset (recovered). During a run the reset is allowed: the run carries on with
-- resetPenalty added to the clock, and nothing is tested across the move.
-- During the countdown the car may no longer be at the start, so it cancels.
function Session:onReset()
  if self.state == S.STAGED then return self:cancel('reset') end
  if self.state ~= S.RUNNING then return end
  self.jumpPending = nil
  self.p0, self.p0Geo, self.p0Time = nil, nil, nil
  self.resets = self.resets + 1
  local penalty = self.opts.resetPenalty or 0
  self.clock = self.clock + penalty
  self.penaltyNow = self.penaltyNow + penalty
  self:_emit('reset', { count = self.resets, penalty = penalty })
end

-- The Start button: begin the countdown. Only works while the car is
-- stopped inside the start cylinder (as of the last update). Returns ok.
function Session:start()
  if self.state ~= S.APPROACH or not self.canStart then return false end
  self.canStart, self.inStart = false, false
  self.state = S.STAGED
  self.countdownLeft = self.opts.countdown
  self:_emit('staged', { countdown = self.countdownLeft })
  local delay = self.opts.startDelay or 0
  if delay > 0 then self.delayLeft = delay else self:_beginCount() end
  return true
end

-- The countdown proper begins (after startDelay): its first number, or GO
-- straight away without a countdown. Returns whether it's still counting.
function Session:_beginCount()
  if self.countdownLeft <= 0 then
    self:_go(0)
    return false
  end
  self:_emit('count', { n = math.ceil(self.countdownLeft) })
  return true
end

-- Which way to go after the next checkpoint (turnHint.lua), while it's
-- coming up: the car within SHOW_WITHIN m of it. Before Start the next
-- checkpoint is the start itself, and the hint is for the way out of it. { angle, kind, distance }, { kind = 'finish', distance } before a
-- sprint's finish, or nil. carPos, carDir: the car's position and forward
-- direction in game coordinates.
function Session:turnHint(carPos, carDir)
  if self.state ~= S.APPROACH and self.state ~= S.STAGED and self.state ~= S.RUNNING then return nil end
  local idx = self:upcoming(2)
  local nextFrame = idx[1] and self:checkpointFrame(idx[1])
  if not nextFrame or not carPos then return nil end
  local dx, dy = nextFrame.pos.x - carPos.x, nextFrame.pos.y - carPos.y
  local distance = math.sqrt(dx * dx + dy * dy)
  if distance > turnHintMod.SHOW_WITHIN then return nil end
  if not idx[2] then return { kind = 'finish', distance = distance } end
  local afterFrame = self:checkpointFrame(idx[2])
  if not afterFrame then return nil end
  local h = turnHintMod.hint(carPos, carDir, nextFrame.pos, afterFrame.pos)
  if h then h.distance = distance end
  return h
end

-- Back to the start of the same route (restart key, result screen).
function Session:restart()
  self:_toApproach()
  self:_emit('restart')
end

-- onBeamNGEarthRebased. purpose 'rebase' = driving on: the run carries on.
function Session:onRebased(purpose)
  self.cache = {}
  if purpose == 'rebase' then
    if self.p0Geo then
      self.p0 = self.geo.toGame(self.p0Geo[1], self.p0Geo[2], self.p0Geo[3])
      self.p0Geo = nil
    end
  else
    self.p0, self.p0Geo = nil, nil
    self:cancel('teleport')
  end
end

function Session:onTeleported()
  self.p0, self.p0Geo = nil, nil
  self:cancel('teleport')
end

-- What the HUD shows as "Checkpoint n / N" (sprint) or "Sector n / N"
-- (circuit): the number of the checkpoint being driven towards. A sprint with
-- a start, one checkpoint and a finish shows 1/2 from GO, then 2/2 on the way
-- to the finish. A circuit numbers each lap's stretches, the run back to the
-- line being the last: start/finish, 1, 2 shows 1/3, 2/3, 3/3, then 1/3 again.
function Session:progress()
  local total = self.perLap
  if self.circuit then return ((self.step - 1) % self.perLap) + 1, total end
  local done = math.min(self.step - 1, #self.seq)
  if self.state == S.FINISHED then return total, total end
  return math.min(done + 1, total), total
end

-- One row per checkpoint passed so far, for the HUD's list. n / total
-- numbers it like progress(). Either kind has penalty: the reset penalties
-- (s) added in its split or sector, if any (shown on the row only).
-- Sprint: { lap = 1, n, total, time = the split (since GO), delta against
--   the best run's split at the same checkpoint }.
-- Circuit: { lap, n, total, time = the sector's own time, lapTime = the lap
--   time so far, delta = lapTime against the best at that point in any
--   earlier lap this run (none until a lap is done) }.
function Session:passedRows()
  if self.circuit then
    local rows = {}
    for i, r in ipairs(self.rows) do rows[i] = r end
    return rows
  end
  local rows = {}
  local fastest = self.fastestRun and self.fastestRun.splits
  for k = 1, #self.splits do
    local t = self.splits[k]
    local row = { lap = 1, n = k, total = self.perLap, time = t }
    if fastest and fastest[k] then row.delta = t - fastest[k] end
    row.penalty = self.penalties[k]
    rows[k] = row
  end
  return rows
end

function Session:snapshot()
  local next, total = self:progress()
  -- the big timer: hot lapping shows the current lap (the best lap once
  -- stopped); a sprint, the time since GO
  local time = self.clock
  if self.circuit then
    if self.state == S.FINISHED then time = self.result and self.result.fastestLap
    else time = self.clock - self.lapStart end
  end
  return {
    state = self.state,
    time = time,
    countdown = self.countdownLeft,
    ready = self.delayLeft ~= nil or nil,   -- Start pressed, the countdown not begun yet
    canStart = self.canStart,
    step = self.step,
    steps = #self.seq,
    next = next,     -- the HUD's "Checkpoint/Sector next / total"
    total = total,
    rows = (self.state == S.FINISHED and self.result) and self.result.rows or self:passedRows(),
    lap = self:lap(),
    lapsDone = #self.lapTimes,
    lastSplit = self.lastSplit,
    lastDelta = self.lastDelta,
    cancelReason = self.cancelReason,
    result = self.result,
  }
end

return M
