-- The Time Trials tab's side of the controller: buying the race car, taking it to this week's tracks, the runs and
-- what a time wins. attach(c) adds these methods to a controller made by core.new; they share its state.
-- Time Trials are online only: the server keeps the boards and pays the prizes. The run itself (its gates and clock)
-- is our own trialTimer.lua; while Time Trials are being rebuilt (trials.PAUSED) no run starts.
-- The race car takes the player's car's place as the sightseeing car does (flights.lua): a hire with trial = true, so
-- teleports cost nothing, the car's job waits and nothing is saved until the player is back in their own car.
-- The game side of a run is the world given to core.new (trialWorld), none while Time Trials are being rebuilt:
--   world:car()               the race car now: { lat, lon, alt, speed } (speed in m/s), or nil
--   world:ready()             whether Earth has loaded the world around the car
--   world:placeAtStart(track) sets the car down on the start line, facing the first gate (a reset); true when it did
--   world:freeze(on)          holds the car still (the countdown), or lets it go; world:refreeze() again after a reset
--   world:draw(run, dt, dtSim) draws the gates each frame; world:rebased() when Earth moved its world
--   world:clear()             the run is over: the gates go and the car is let go
--   world:gps(cp, name)       the GPS to a checkpoint, or the player's own again with nil
-- The server's messages: wwtcTrials, wwtcTrialGo, wwtcTrialDone, wwtcTrialResult.
local location = require('earthFreight/location')
local pricing = require('earthFreight/pricing')
local trials = require('earthFreight/trials')
local trialTimer = require('earthFreight/trialTimer')
local trialGhost = require('earthFreight/trialGhost')
local distanceUnits = require('earthFreight/distanceUnits')
local M = {}
-- Ghosts: how many tracks' best paths this PC keeps, and how often to ask the server for the week's fastest again.
M.GHOSTS_KEPT = 12
M.GHOST_ASK_SECONDS = 10
-- The ghost ball turns green or red by how the gap changed over this many seconds (by more than TREND_MIN seconds).
M.TREND_SECONDS, M.TREND_MIN = 0.5, 0.01

local dollars = pricing.dollars
-- What the tab says in single player.
M.ONLINE_ONLY = 'Time Trials are online only. Join the server to race.'
-- After asking Earth to teleport to a start: how long until the run is ready anyway, and how long the car must be
-- near the start, with the world loaded, before it's set down on the line.
M.TELEPORT_SECONDS, M.SETTLE_SECONDS = 30, 2
-- Setting the car down resets it: a reset within this long after is ours, not the player's.
M.OWN_RESET_SECONDS = 1.5
-- What the HUD says when a run is cancelled.
local CANCELLED = {
  reset = 'Run cancelled: the car was reset during the countdown.', vehicle = 'Run cancelled: you changed cars.',
  teleport = 'Run cancelled: you teleported.', abort = 'Run stopped.', jump = 'Run cancelled: the car jumped.',
}

-- The career's weekly times, kept in the save: { week, best = { [track] = s }, records = { [track] = s }, splits }. A new
-- week starts best again; records are every week's best. (medals is from when single player had Time Trials: older
-- saves keep it, and it is no longer used.)
local function weekly(profile, index)
  local t = profile.trials
  if type(t) ~= 'table' then
    t = { records = {} }
    profile.trials = t
  end
  t.records = t.records or {}
  t.splits = t.splits or {}
  if t.week ~= index then t.week, t.best, t.medals = index, {}, {} end
  t.best, t.medals = t.best or {}, t.medals or {}
  return t
end
M.weekly = weekly

-- The server's wwtcTrials, checked: { index, ends (on this PC's clock, from now and the seconds left), tracks = { ids },
-- prizes, boards = { [track] = { { name, time, you } } }, mine = { [track] = place }, lastWeek = { { track, name,
-- winners = { { name, time, prize } } } } }. nil when it doesn't add up.
local function text(value, max)
  if type(value) ~= 'string' then return nil end
  value = value:gsub('%c', ' '):gsub('^%s+', ''):gsub('%s+$', '')
  return value ~= '' and value:sub(1, max) or nil
end
local function seconds(v) return type(v) == 'number' and v == v and v > 0 and v < 86400 and v or nil end
local function board(list)
  local out = {}
  if type(list) ~= 'table' then return out end
  for i = 1, math.min(#list, 10) do
    local e = list[i]
    if type(e) == 'table' and seconds(e.time) then
      out[#out + 1] = { place = #out + 1, name = text(e.name, 32) or 'A trucker', time = e.time, you = e.you == true or nil,
        lap = seconds(e.lap) }
    end
  end
  return out
end
function M.clean(d, now)
  if type(d) ~= 'table' or type(d.week) ~= 'number' or type(d.tracks) ~= 'table' then return nil end
  -- Tracks the admins made: the server sends this week's with it, and the names of last week's.
  trials.register(d.defs)
  local names = type(d.names) == 'table' and d.names or {}
  local out = { index = math.floor(d.week), tracks = {}, boards = {}, mine = {}, prizes = {} }
  local left = tonumber(d.left)
  out.ends = left and left >= 0 and left < 8 * 86400 and (now or 0) + left or nil
  for i = 1, math.min(#d.tracks, 6) do
    local id = d.tracks[i]
    if type(id) == 'string' and trials.BY_ID[id] then out.tracks[#out.tracks + 1] = id end
  end
  for i = 1, 3 do
    local p = type(d.prizes) == 'table' and tonumber(d.prizes[i])
    out.prizes[i] = p and p >= 0 and p < 1e9 and math.floor(p) or trials.PRIZES[i]
  end
  -- Who made each of this week's tracks and its stars: { by, stars, votes, rated (yours), canRate, yours }.
  out.meta = {}
  for _, def in ipairs(type(d.defs) == 'table' and d.defs or {}) do
    local id = type(def) == 'table' and type(def.id) == 'string' and trials.BY_ID[def.id] and def.id
    if id then
      local stars, votes, rated = tonumber(def.stars), tonumber(def.votes), tonumber(def.rated)
      out.meta[id] = { by = text(def.by, 32),
        stars = stars and stars >= 1 and stars <= 5 and math.floor(stars * 10 + 0.5) / 10 or nil,
        votes = votes and votes >= 0 and votes < 1e6 and math.floor(votes) or 0,
        rated = rated and rated >= 1 and rated <= 5 and math.floor(rated) or nil,
        canRate = def.canRate == true or nil, yours = def.yours == true or nil }
    end
  end
  for _, id in ipairs(out.tracks) do
    out.boards[id] = board(type(d.boards) == 'table' and d.boards[id])
    local place = type(d.mine) == 'table' and tonumber(d.mine[id])
    out.mine[id] = place and place >= 1 and place == math.floor(place) and place or nil
  end
  if type(d.lastWeek) == 'table' then
    out.lastWeek = {}
    for i = 1, math.min(#d.lastWeek, 6) do
      local w = d.lastWeek[i]
      local id = type(w) == 'table' and type(w.track) == 'string' and w.track:match('^[a-z0-9_]+$') and w.track
      local track = id and (trials.BY_ID[id] or (trials.trackName(names[id]) and { name = trials.trackName(names[id]) }))
      if track then
        local winners = {}
        for j, e in ipairs(board(w.winners)) do
          local prize = type(w.winners[j]) == 'table' and tonumber(w.winners[j].prize)
          e.prize = prize and prize >= 0 and math.floor(prize) or nil
          winners[#winners + 1] = e
        end
        out.lastWeek[#out.lastWeek + 1] = { track = w.track, name = track.name, winners = winners }
      end
    end
    if #out.lastWeek == 0 then out.lastWeek = nil end
  end
  return out
end

function M.attach(c)
  require('earthFreight/playerTracks').attach(c)
  require('earthFreight/trialAdmin').attach(c)
  require('earthFreight/trialBuilder').attach(c)
  -- This week: { index, starts, ends, tracks = { ids } }, the server's online, else worked out here.
  function c:trialWeek()
    local online = self.mp and self.mp.state == 'server' and self.mp.trials
    if online then return online end
    local w = trials.week(self.now())
    w.tracks = trials.pick(w.index)
    return w
  end
  function c:trialsOnline() return self.mp ~= nil and self.mp.state == 'server' end

  -- The race car is free: every career has it, with what the player keeps on it (tyres, tuning, paint) in raceCar.
  function c:ownsRaceCar() return self.profile ~= nil end
  function c:raceCarKept()
    if type(self.profile.raceCar) ~= 'table' then self.profile.raceCar = { model = trials.RACE_CAR.model } end
    return self.profile.raceCar
  end

  -- The tyres picked for the race car: 'road' or 'rally', kept with it (Road until the player picks).
  function c:raceTyres()
    local kept = self.profile and self.profile.raceCar
    return kept and trials.TYRES[kept.tyres] and kept.tyres or 'road'
  end
  -- The race car's config file for those tyres.
  function c:raceCarFile() return trials.raceConfig(self:raceTyres()) end

  -- The race car's config: its .pc file's parts (for the tyres picked), with the tuning and paint the player last gave
  -- it. Tuning and paint kept from another car (the Moonhawk the race car once was) are left out.
  function c:raceCarConfig()
    local car, file = trials.RACE_CAR, self:raceCarFile()
    local pc = self.garage.readConfig and self.garage:readConfig(file)
    if type(pc) ~= 'table' then return file end
    local kept = self.profile and self.profile.raceCar or {}
    pc.model = pc.model or car.model
    pc.partConfigFilename = file
    if kept.model == car.model then
      if type(kept.vars) == 'table' then pc.vars = kept.vars end
      if type(kept.paints) == 'table' then pc.paints = kept.paints end
    end
    return pc
  end

  -- Road or Rally tyres. Picked on the tab before Race, or in the race car between runs, where the car is set up again
  -- with them straight away (free, with its tuning and paint). Not during a run. The pit prep screen stays open: Go to
  -- the line closes it.
  function c:setRaceTyres(kind)
    if not trials.TYRES[kind] or not self:ownsRaceCar() then return false end
    local t = self.trial
    local run = t and t.run
    if run and (run.state == 'staged' or run.state == 'running') then
      t.feedback = 'Stop the run to change tyres.'
      return false
    end
    if kind == self:raceTyres() then return true end
    local inCar = t and self.hire and self.hire.trial and self.hire.stage == 'flying'
    if self.hire and self.hire.trial and not inCar then
      self.trialFeedback = 'Wait for the race car.'
      return false
    end
    local kept = self:raceCarKept()
    local was = kept.tyres
    kept.tyres = kind
    if inCar then
      self:keepRaceCarSetup()
      if not self.garage:repair(self:raceCarConfig()) then
        kept.tyres = was
        t.feedback = 'Could not change the tyres. Try again.'
        return false
      end
      t.ownResetUntil = self.clock + M.OWN_RESET_SECONDS
      t.feedback = trials.TYRES[kind].name .. ' tyres on.'
    else
      self.trialFeedback = trials.TYRES[kind].name .. ' tyres picked for your next run.'
    end
    self.diag:event('race_tyres', kind)
    self:autoSaveSoon('your race car\'s tyres')
    return true
  end

  -- Why Race on a track is off, or nil. A review run (a Player track) is not on this week's.
  function c:raceProblem(id, review)
    if trials.PAUSED then return trials.PAUSED end
    if not self:trialsOnline() then return M.ONLINE_ONLY end
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived or not self.garage or not self.trialWorld then
      return 'Time Trials open once you are at your start or last save.'
    end
    local week, on = self:trialWeek(), false
    for _, t in ipairs(week.tracks or {}) do on = on or t == id end
    if not review and (not on or not trials.BY_ID[id]) then return 'That track is not on this week.' end
    if self.hire and not self.hire.trial then return self:awayText() end
    if self.hire and self.hire.stage ~= 'flying' then return 'Wait for the race car.' end
    local run = self.trial and self.trial.run
    if run and (run.state == 'staged' or run.state == 'running') then return 'Finish or stop this run first.' end
    if not self.hire then return self:leaveCarProblem('race') end
    return nil
  end

  -- Saves the game and brings out the race car in the car's place (a hire with trial = true). The car, its job and its
  -- fuel wait for Back to my car. False, with trialFeedback saying why, when it can't.
  function c:bringRaceCar()
    if not self:manualSave() then
      self.trialFeedback = 'Could not save your game, so you have not left. ' .. tostring(self.feedback or '')
      return false
    end
    if self.endMaydayRun then self:endMaydayRun('heli') end
    local car, owned = trials.RACE_CAR, self.ownedParts
    self.hire = { sightseeing = true, trial = true, stage = 'spawning', at = self.clock, model = car.model, name = car.name,
      carModel = owned.model, spot = location.copy(self.lastSample), carDamage = self:carDamageNow(),
      fuel = self.fuel and self.fuel.vehicleId == owned.id and self.fuel.litres or nil, airborne = 0, rolls = 0 }
    self.appliedWeight, self.tankReading, self.ourRespawn = nil, nil, true
    local ok, why, detail = self.garage:spawnConfig(car.model, self:raceCarConfig())
    if not ok then
      self.hire, self.ourRespawn = nil, nil
      self:applyWeight(true)
      self.trialFeedback = 'Could not bring out the race car. Your game is saved; try again.'
      self.diag:event('race_car_failed', tostring(why) .. (detail and (': ' .. detail) or ''), 'E')
      return false
    end
    self.quote, self.lastDamage = nil, nil
    return true
  end

  -- Race: in the race car already, Earth teleports it to the track's start. Otherwise the game is saved first and the
  -- race car takes the car's place, then goes there. The car, its job and its fuel wait for Back to my car.
  function c:raceTrack(id, review)
    local problem = self:raceProblem(id, review)
    local track = trials.BY_ID[id]
    if not problem and not track then problem = 'That track is not on this week.' end
    if problem then self.trialFeedback = problem; return false end
    self:clearTrial()
    -- Every way to the start opens the pit prep screen (pick) for the tyres, the ghost and the tune.
    self.trial = { track = id, stage = 'going', at = self.clock, review = review or nil, pick = true,
      run = trialTimer.new(track) }
    self.trialFeedback = nil
    if self.hire then return true end
    if not self:bringRaceCar() then
      self.trial = nil
      return false
    end
    self.diag:event('trial_started', id)
    return true
  end

  -- The tuning and paint on the race car now, kept with it for next time.
  function c:keepRaceCarSetup()
    if not self:ownsRaceCar() or not self.garage or not self.garage.parts then return end
    local ok, snap = pcall(self.garage.parts, self.garage)
    local config = ok and type(snap) == 'table' and snap.model == trials.RACE_CAR.model and snap.config or nil
    if type(config) ~= 'table' then return end
    local kept = self:raceCarKept()
    kept.model = trials.RACE_CAR.model
    if type(config.vars) == 'table' then kept.vars = config.vars end
    if type(config.paints) == 'table' then kept.paints = config.paints end
  end

  -- Lets go of the run: the car is no longer held, and the GPS is the player's own again.
  function c:clearTrial()
    if not self.trial then return end
    if self.trialWorld then
      self.trialWorld:freeze(false)
      if self.trialWorld.clear then self.trialWorld:clear() end
      if self.trial.gpsSet then self.trialWorld:gps(nil) end
    end
    self.trial = nil
  end

  -- Back to my car, from the Time Trials tab: the tuning and paint are kept, then the car comes back as from
  -- sightseeing (an Earth teleport back to it first when it is far away).
  function c:trialBack()
    if not self.hire or not self.hire.trial then return false end
    local run = self.trial and self.trial.run
    if run then run:cancel('abort') end
    self:keepRaceCarSetup()
    self:clearTrial()
    if self.builder then self:builderQuit() end
    self:autoSaveSoon('the time trials')
    return self:backToCar(false)
  end

  -- Whether the race car's parts are still its config's. nil when they can't be read.
  function c:raceCarPartsOk()
    if not self.garage or not self.garage.parts or not self.garage.stockParts then return nil end
    local ok, snap = pcall(self.garage.parts, self.garage)
    if not ok or type(snap) ~= 'table' or snap.model ~= trials.RACE_CAR.model then return false end
    snap.configFile = self:raceCarFile()
    local stock = self.garage:stockParts(snap)
    if type(stock) ~= 'table' then return nil end
    for path, part in pairs(stock) do
      if path:sub(1, 1) == '#' then
        if part ~= '' then return false end
      elseif (snap.parts[path] or '') ~= part then return false end
    end
    return true
  end

  -- How damaged the race car is now, or 0.
  function c:raceCarDamage()
    local d = self.garage and self.garage:inspect()
    return d and d.damage or 0
  end

  -- Repair for free: the race car as its config comes, with its tuning and paint. Not during a run.
  function c:trialRepair()
    local t = self.trial
    if not t or not self.hire or not self.hire.trial or self.hire.stage ~= 'flying' then return false end
    local run = t.run
    if run.state == 'staged' or run.state == 'running' then return false end
    local file = self:raceCarFile()
    if self.policyActive and self:policyActive() then return self:policyAction('assess') end
    local pc = self.garage.readConfig and self.garage:readConfig(file) or file
    local ok = self.garage:repair(pc)
    t.feedback = ok and 'Repaired, for free.' or 'Could not repair the race car. Try again.'
    t.ownResetUntil = self.clock + M.OWN_RESET_SECONDS
    return ok and true or false
  end

  -- Why Start is off, or nil: stopped inside the start, the car undamaged and as its config comes.
  function c:trialStartProblem()
    local t = self.trial
    if not t or not self.hire or not self.hire.trial or self.hire.stage ~= 'flying' then return 'Pick a track first.' end
    local run = t.run
    if run.state ~= 'approach' then return nil end
    if t.stage == 'teleporting' then return 'Teleporting to the start...' end
    if self:raceCarDamage() > trials.DAMAGE_OK then return 'The race car is damaged. Press Repair for free first.' end
    if self:raceCarPartsOk() == false then return 'The race car\'s parts were changed. Press Repair for free to put them back.' end
    if not run.canStart then return 'Stop on the green start line to begin.' end
    return nil
  end

  -- Start: holds the car where it stopped on the green start line and counts down from 3. The car isn't moved or reset,
  -- so the engine, ignition and anything else the player set up stay as they are.
  function c:trialStart()
    local t = self.trial
    if self:trialStartProblem() or not t or t.run.state ~= 'approach' then return false end
    if not t.run:start() then return false end
    t.result, t.feedback, t.pick = nil, nil, nil
    self.trialWorld:freeze(true)
    return true
  end

  -- Back to the start (a free teleport when it is far), stopping a run first. pits: with the pit prep screen open
  -- there, for Stop run; without, straight to the line on the same tyres, for Restart and Run again.
  local function toStart(self, pits)
    local t = self.trial
    if not t or not self.hire or not self.hire.trial or self.hire.stage ~= 'flying' then return false end
    if t.run:cancel('abort') then
      self:trialNews(t.run:take())
      t = self.trial
      if not t then return false end
    end
    t.run:again()
    t.stage, t.at, t.result, t.pick = 'going', self.clock, nil, pits or nil
    return true
  end

  -- Stop run: ends the run and goes back to the start, where the pit prep screen opens to change the tyres or tune.
  function c:trialAbort()
    local t = self.trial
    if not t then return false end
    local run = t.run:snapshot()
    if run.state ~= 'staged' and run.state ~= 'running' then return false end
    return toStart(self, true)
  end

  -- Run again, or Restart during a run (which stops it first): straight back to the line on the same tyres, for another
  -- go. The run card's Pit prep button opens the pit prep screen there.
  function c:trialAgain() return toStart(self, false) end

  -- The pit prep screen at the start: Go to the line closes it, and Pit prep on the run card opens it again.
  function c:trialPits(open)
    local t = self.trial
    if not t or not self.hire or not self.hire.trial or self.hire.stage ~= 'flying' then return false end
    if open then
      if t.stage ~= 'ready' or t.run:snapshot().state ~= 'approach' then return false end
      t.pick = true
    else
      t.pick = nil
    end
    return true
  end

  -- The Start key: Start at the line (closing the pit prep screen too). The Restart key: Restart during a run, or Run
  -- again after one. Each says why not on screen when it can't.
  function c:trialStartKey()
    local t = self.trial
    if not t or not self.hire or not self.hire.trial then return false end
    if t.run:snapshot().state ~= 'approach' then return false end
    local problem = self:trialStartProblem()
    if problem then
      if self.toast then self:toast('warning', 'CAN\'T START YET', problem, 4) end
      return false
    end
    return self:trialStart()
  end
  function c:trialRestartKey()
    local t = self.trial
    if not t or not self.hire or not self.hire.trial or self.hire.stage ~= 'flying' then return false end
    if t.stage == 'going' or t.stage == 'teleporting' then return false end
    return self:trialAgain()
  end

  -- The track's start, as a place.
  local function startOf(id)
    local cp = trials.BY_ID[id].checkpoints[1]
    return { latitude = cp.lat, longitude = cp.lon }
  end

  -- Called every tick: takes the race car to the start once it has turned up, and sets it down there.
  function c:watchTrial()
    -- The race car went (back to the car some other way): so does a track being made.
    if self.builder and not (self.hire and self.hire.trial) then self:builderQuit() end
    local t = self.trial
    if t and not (self.hire and self.hire.trial) then
      -- The race car went (back to the car some other way): the run goes with it.
      self:clearTrial()
      return
    end
    if not t or self.hire.stage ~= 'flying' then return end
    local track = trials.BY_ID[t.track]
    local sample = self.lastSample
    local away = sample and sample.valid and location.distance(sample, startOf(t.track))
    if t.stage == 'going' then
      if away and away <= trials.START_METRES then
        t.stage, t.at, t.nearAt = 'teleporting', self.clock, nil
      elseif self.adapter.teleport and self.adapter:teleport(startOf(t.track), 'Time trial: ' .. track.name) then
        t.stage, t.at, t.nearAt = 'teleporting', self.clock, nil
        self.diag:event('trial_teleport', t.track)
      else
        t.stage = 'ready'
        t.feedback = 'BeamNG.Earth could not teleport you. Drive to the start: ' .. (away and distanceUnits.metres(away) or 'far') .. ' away.'
      end
      return
    end
    if t.stage == 'teleporting' then
      if away and away <= trials.START_METRES and self.trialWorld:ready() then
        t.nearAt = t.nearAt or self.clock
        if self.clock - t.nearAt >= M.SETTLE_SECONDS then
          if self.trialWorld:placeAtStart(track) then t.ownResetUntil = self.clock + M.OWN_RESET_SECONDS end
          t.stage = 'ready'
        end
      elseif self.clock - t.at >= M.TELEPORT_SECONDS then
        t.stage = 'ready'
        t.feedback = 'Not at the start yet? Press Run again, or drive there.'
      end
    end
  end

  -- ----- Ghosts: a ball racing your best run or the week's fastest, and the live gap to it -----
  -- The ghosts file: { choice = 'off' | 'mine' | 'week', tracks = { [track] = path } }, read once.
  local function ghosts(self)
    if not self.ghosts then
      local saved = self.ghostFile and self:ghostFile() or nil
      local g = { choice = 'mine', tracks = {} }
      if type(saved) == 'table' then
        if saved.choice == 'off' or saved.choice == 'mine' or saved.choice == 'week' then g.choice = saved.choice end
        local n = 0
        for id, path in pairs(type(saved.tracks) == 'table' and saved.tracks or {}) do
          local clean = type(id) == 'string' and id:match('^[a-z0-9_]+$') and #id <= 24 and trialGhost.clean(path)
          if clean and n < M.GHOSTS_KEPT then
            clean.at = tonumber(path.at) or 0
            g.tracks[id], n = clean, n + 1
          end
        end
      end
      self.ghosts = g
    end
    return self.ghosts
  end
  local function saveGhosts(self)
    if self.ghostFile then self:ghostFile({ choice = self.ghosts.choice, tracks = self.ghosts.tracks }) end
  end

  -- The ghost to race from now on: 'off', 'mine' or 'week'. Not during a run.
  function c:trialGhost(choice)
    if choice ~= 'off' and choice ~= 'mine' and choice ~= 'week' then return false end
    local t = self.trial
    if t and t.run and (t.run.state == 'staged' or t.run.state == 'running') then return false end
    local g = ghosts(self)
    if g.choice ~= choice then
      g.choice = choice
      saveGhosts(self)
    end
    if t then t.ghost, t.ghostFrom = nil, nil end
    return true
  end

  -- The week's fastest on track as the board shows it ({ name, time }), or nil.
  local function leader(self, id)
    local server = self.mp and self.mp.trials
    local list = server and server.boards and server.boards[id]
    return list and list[1] or nil
  end

  -- The path the run races now, or nil: { path, kind = 'mine' | 'week', name }.
  local function ghostSource(self, t)
    if t.test or t.review then return nil end
    local g = ghosts(self)
    local start = trials.BY_ID[t.track] and trials.BY_ID[t.track].checkpoints[1]
    if g.choice == 'mine' then
      local path = g.tracks[t.track]
      if path and start and trialGhost.clean(path, start) then return { path = path, kind = 'mine' } end
    elseif g.choice == 'week' then
      local week = self.weekGhosts and self.weekGhosts[t.track]
      local top = leader(self, t.track)
      if week and top and math.abs(week.time - top.time) < 0.001 then return { path = week.path, kind = 'week', name = week.name } end
    end
    return nil
  end

  -- Asks the server for the week's fastest path on the run's track, when the board has a time newer than the one here.
  local function askWeekGhost(self, t)
    if ghosts(self).choice ~= 'week' or t.test or t.review or not (self.mp and self.mp.trialGhostGet) then return end
    local top = leader(self, t.track)
    local have = self.weekGhosts and self.weekGhosts[t.track]
    if not top or (have and math.abs(have.time - top.time) < 0.001) then return end
    if t.ghostAsked and self.clock - t.ghostAsked < M.GHOST_ASK_SECONDS then return end
    t.ghostAsked = self.clock
    self.mp:trialGhostGet({ week = self:trialWeek().index, track = t.track })
  end

  -- The server's answer: { track, week, name, time, path }, kept for this session.
  function c:trialGhostReceived(d)
    if type(d) ~= 'table' or type(d.track) ~= 'string' or not trials.BY_ID[d.track] then return end
    local start = trials.BY_ID[d.track].checkpoints[1]
    local path = trialGhost.clean(d.path, start)
    local time = tonumber(d.time)
    if not path or not time or math.abs(path.time - time) > 0.01 then return end
    self.weekGhosts = self.weekGhosts or {}
    self.weekGhosts[d.track] = { path = path, time = time, name = type(d.name) == 'string' and d.name:sub(1, 32) or nil }
    if self.trial and self.trial.track == d.track then self.trial.ghostFrom = nil end
  end

  -- Keeps a finished run's path as this PC's best on its track when it's faster than the one kept (and clean).
  local function keepPath(self, id, path)
    if not path then return end
    local g = ghosts(self)
    local had = g.tracks[id]
    if had and had.time <= path.time then return end
    path.at = self.now()
    g.tracks[id] = path
    local n, oldest = 0, nil
    for k, p in pairs(g.tracks) do
      n = n + 1
      if not oldest or (p.at or 0) < (g.tracks[oldest].at or 0) then oldest = k end
    end
    if n > M.GHOSTS_KEPT and oldest then g.tracks[oldest] = nil end
    saveGhosts(self)
  end

  -- Every frame of a run: the path recorded, the ghost drawn, and the live gap to it.
  local function ghostFrame(self, t, car)
    local run = t.run
    if run.state == 'approach' then askWeekGhost(self, t) end
    if run.state == 'approach' or run.state == 'staged' then
      local source = ghostSource(self, t)
      local from = source and source.path or false
      if from ~= t.ghostFrom then
        t.ghostFrom = from
        t.ghost = source and trialGhost.load(source.path) or nil
        t.ghostKind, t.ghostName = source and source.kind or nil, source and source.name or nil
      end
    end
    if run.state == 'running' and t.rec then t.rec:add(run.clock, car.lat, car.lon) end
    if t.ghost and (run.state == 'staged' or run.state == 'running') then
      local lat, lon = trialGhost.latLon(t.ghost, run.state == 'running' and run.clock or 0)
      if run.state == 'running' then
        t.liveGap = trialGhost.gap(t.ghost, car.lat, car.lon, run.clock)
        -- Gaining or losing: the gap now against TREND_SECONDS ago, so the colour holds steady instead of flickering.
        if not t.liveGap then
          t.trend, t.trendGap = nil, nil
        elseif not t.trendGap then
          t.trendGap, t.trendAt = t.liveGap, run.clock
        elseif run.clock - t.trendAt >= M.TREND_SECONDS then
          local change = t.liveGap - t.trendGap
          if change < -M.TREND_MIN then t.trend = 'gain' elseif change > M.TREND_MIN then t.trend = 'lose' end
          t.trendGap, t.trendAt = t.liveGap, run.clock
        end
      else
        t.trend, t.trendGap = nil, nil
      end
      if self.trialWorld.drawGhost then self.trialWorld:drawGhost(lat, lon, t.trend) end
    end
  end

  -- Called every frame from the game's update, with the simulation's time step: the run's timing.
  function c:trialUpdate(dtReal, dtSim)
    local t = self.trial
    if not t or not self.hire or not self.hire.trial or self.hire.stage ~= 'flying' or not self.trialWorld then return end
    local car = self.trialWorld:car()
    if not car then return end
    local news = t.run:update({ lat = car.lat, lon = car.lon, alt = car.alt, speed = car.speed,
      dt = math.max(0, tonumber(dtSim) or 0) })
    self:trialNews(news)
    t = self.trial
    if not t then return end
    self.trialWorld:freeze(t.run.state == 'staged')
    ghostFrame(self, t, car)
    self.trialWorld:draw(t.run, tonumber(dtReal) or 0, tonumber(dtSim) or 0)
  end

  -- The GPS to the run's next checkpoint.
  local function gpsNext(self)
    local t = self.trial
    local i = t.run:nextCheckpoint()
    local cp = i and trials.BY_ID[t.track].checkpoints[i]
    if cp then
      self.trialWorld:gps(cp, trials.BY_ID[t.track].name)
      t.gpsSet = true
    end
  end

  -- What the run says happened (trialTimer's update and take), oldest first.
  function c:trialNews(list)
    local t = self.trial
    if not t then return end
    for _, n in ipairs(list or {}) do
      if n.what == 'go' and t.test then
        -- A test run on a track being made: nothing goes to the server.
        t.goAt, t.delta, t.tyres, t.ref = self.clock, nil, self:raceTyres(), nil
        gpsNext(self)
      elseif n.what == 'go' then
        t.goAt, t.delta, t.tyres, t.liveGap, t.trend, t.trendGap = self.clock, nil, self:raceTyres(), nil, nil, nil
        if not t.review then t.rec = trialGhost.recorder(trials.BY_ID[t.track].checkpoints[1]) end
        if t.ghost then t.ghost.hint = 1 end
        gpsNext(self)
        -- The gap shown at each gate is to the record's times there (a review run's: this session's best).
        local ref
        if t.review then ref = self.reviewSplits and self.reviewSplits[t.track]
        else ref = self.profile and weekly(self.profile, self:trialWeek().index).splits[t.track] end
        t.ref = type(ref) == 'table' and #ref == #t.run.gates and ref or nil
        local week = self:trialWeek()
        if self.mp and self.mp.trialGo then
          self.mp:trialGo(t.review and { track = t.track, review = true } or { week = week.index, track = t.track })
        end
      elseif n.what == 'gate' then
        if t.run.state == 'running' then gpsNext(self) end
        local was = t.ref and t.ref[n.index]
        t.delta = was and (n.time - was) or nil
      elseif n.what == 'finished' then
        local splits = {}
        for k = 1, #t.run.gates do splits[k] = t.run.splits[k] end
        t.resets = t.run.resets
        if t.test then
          local delta, first = self:builderTested(n.time, splits, t.resets)
          t.result = { time = n.time, resets = t.resets, test = true, delta = delta, first = first,
            best = (first or (delta and delta < 0)) or nil }
        else
          self:trialFinished(n.time, splits)
        end
        if t.gpsSet then self.trialWorld:gps(nil); t.gpsSet = false end
      elseif n.what == 'cancelled' then
        t.feedback = CANCELLED[n.reason] or 'Run cancelled.'
        if t.gpsSet then self.trialWorld:gps(nil); t.gpsSet = false end
      end
    end
  end

  -- A run finished in time seconds: kept as the week's best and the track's record when better, and sent to the
  -- server's board.
  function c:trialFinished(time, splits)
    local t = self.trial
    if t.review then
      -- A review run on a Player track: its own times on the server, no prize, and nothing kept in the save.
      self.reviewSplits, self.reviewBest = self.reviewSplits or {}, self.reviewBest or {}
      local had = self.reviewBest[t.track]
      if (t.resets or 0) == 0 and (not had or time < had) then
        self.reviewBest[t.track], self.reviewSplits[t.track] = time, splits
      end
      t.result = { time = time, resets = t.resets or 0, review = true, sent = true, delta = had and time - had or nil,
        first = (not had and (t.resets or 0) == 0) or nil,
        best = had ~= nil and time < had or nil,
        note = (t.resets or 0) > 0 and 'A run with a reset sets no time, but you can rate this track now.'
          or 'A review run: no prize, but you can rate this track now.' }
      if self.mp and self.mp.trialDone then
        self.mp:trialDone({ track = t.track, review = true, time = time, splits = splits, resets = t.resets or 0,
          car = trials.raceConfig(t.tyres), tyres = t.tyres, parts = self:raceCarPartsOk() ~= false })
      end
      self.diag:event('trial_review', string.format('%s %.3f resets %d', t.track, time, t.resets or 0))
      return
    end
    local week = self:trialWeek()
    local mine = weekly(self.profile, week.index)
    local before, record = mine.best[t.track], mine.records[t.track]
    -- A run with a reset sets no time: it isn't your best or your record here either, as it isn't on the board.
    local clean = (t.resets or 0) == 0
    local result = { time = time, bestLap = trials.bestLap(trials.BY_ID[t.track], splits),
      resets = t.resets or 0, best = clean and (before == nil or time < before),
      record = clean and (record == nil or time < record), delta = record and time - record or nil,
      first = (clean and record == nil) or nil }
    if result.best then mine.best[t.track] = time end
    if result.record then mine.records[t.track] = time end
    -- The record's checkpoint times (a record from before they were kept: this run's, until it's beaten).
    if result.record or (clean and not mine.splits[t.track]) then mine.splits[t.track] = splits end
    result.sent = true
    -- The run's path: kept as this PC's ghost when it's the best here, and sent so the server can keep the week's
    -- fastest. A run with a reset sets no time, so its path isn't kept or sent.
    local path = (t.resets or 0) == 0 and t.rec and t.rec:finish(time) or nil
    t.rec = nil
    if path then keepPath(self, t.track, path) end
    if self.mp and self.mp.trialDone then
      self.mp:trialDone({ week = week.index, track = t.track, time = time, splits = splits, resets = t.resets or 0,
        car = trials.raceConfig(t.tyres), tyres = t.tyres, parts = self:raceCarPartsOk() ~= false, path = path })
    end
    if (t.resets or 0) > 0 then result.note = 'A run with a reset does not count for the board.' end
    t.result = result
    self.diag:event('trial_finished', string.format('%s %.3f resets %d', t.track, time, t.resets or 0))
    self:autoSaveSoon('your time trial')
  end

  -- The server's answer to a time sent: accepted with its place, or why not.
  local REFUSED = {
    week = 'the week had ended', track = 'that track is not on this week', no_start = 'the server did not see the run start',
    resets = 'a run with a reset does not count', time = 'the time did not match how long the run took',
    splits = 'the checkpoints did not add up', too_fast = 'it was faster than a car can go', car = 'it was not the race car',
  }
  function c:trialAnswered(d)
    local t = self.trial
    if type(d) ~= 'table' then return end
    local result = t and t.track == d.track and t.result or nil
    if d.ok then
      local place = tonumber(d.place)
      if result then result.place = place end
      if place and place <= 3 and not d.review then
        self:toast('info', 'Time Trials', 'You are ' .. require('earthFreight/mayday').ordinal(place) .. ' on '
          .. (trials.BY_ID[d.track] and trials.BY_ID[d.track].name or 'the track') .. ' this week.')
      end
    elseif result then
      result.refused = REFUSED[d.why] or 'the server did not take it'
    end
  end

  -- A vehicle reset: in the countdown the run is off; while running it is counted, and a run with one is not put on
  -- the board. Our own setting down on the start line is not one.
  function c:trialVehicleReset(vehicleId)
    local t = self.trial
    if not t or not self.hire or not self.hire.trial then return end
    -- Only the race car's own reset: the game tells us about every car's, other players' and traffic's too.
    local mine = self.trialWorld and self.trialWorld.carId and self.trialWorld:carId()
    if vehicleId ~= nil and mine ~= nil and vehicleId ~= mine then return end
    if t.ownResetUntil and self.clock <= t.ownResetUntil then
      t.ownResetUntil = nil
      self.trialWorld:refreeze()
      return
    end
    t.run:reset()
    self:trialNews(t.run:take())
  end

  -- BeamNG.Earth moved its origin (driving on). The gates are kept in latitude and longitude, so nothing moves; the
  -- frame it happened in is skipped.
  function c:trialRebased()
    local t = self.trial
    if not t then return end
    t.run:rebased()
    if self.trialWorld and self.trialWorld.rebased then self.trialWorld:rebased() end
  end
  -- A teleport during a run ends it (our own, to the start, comes before the run).
  function c:trialTeleported()
    local t = self.trial
    if not t then return end
    if t.run:cancel('teleport') then self:trialNews(t.run:take()) end
  end

  -- The server sent this week's Time Trials.
  function c:trialsReceived()
    if self.mp then self.mp.trials = M.clean(self.mp.trialsRaw, self.now()) end
  end

  -- The help page's numbers for Time Trials.
  function c:trialRules()
    return {
      raceCar = trials.RACE_CAR.name,
      trialFirst = dollars(trials.PRIZES[1]), trialSecond = dollars(trials.PRIZES[2]), trialThird = dollars(trials.PRIZES[3]),
      trackSubmits = trials.SUBMITS_PER_WEEK, trackGates = trials.MAX_CHECKPOINTS, trackLaps = trials.MAX_LAPS,
      trialWeekMax = require('earthFreight/trialAdmin').WEEK_MAX,
    }
  end

  -- The Time Trials tab.
  function c:trialsView(current)
    if self.state ~= 'READY' or not self.arrived or not self.profile then return nil end
    local online = self:trialsOnline()
    local week = self:trialWeek()
    local mine = weekly(self.profile, week.index)
    local server = online and self.mp.trials or nil
    local out = {
      online = online or nil, week = week.index, endsIn = week.ends and math.max(0, week.ends - self.now()) or nil,
      prizes = online and (server and server.prizes or trials.PRIZES) or nil,
      waiting = online and not server or nil,
      car = { name = trials.RACE_CAR.name, owned = self:ownsRaceCar() },
      tracks = {}, feedback = self.trialFeedback, inCar = (self.hire and self.hire.trial) and true or nil,
      lastWeek = server and server.lastWeek or nil, community = self:communityView(), paused = trials.PAUSED,
      onlineOnly = not online and M.ONLINE_ONLY or nil,
      admin = self:trialAdminView(), builder = self:builderView(),
    }
    -- Road or Rally: what's picked, and whether it can be changed now (not during a run).
    local run = self.trial and self.trial.run
    local busy = run and (run.state == 'staged' or run.state == 'running') or false
    out.car.tyres = self:raceTyres()
    -- The race car's picture for the Pit prep screen: the game's own, next to the Rally config.
    out.car.picture = '/' .. trials.TYRES.rally.config:gsub('%.pc$', '.jpg')
    out.car.tyreChoices = {}
    for i, id in ipairs(trials.TYRE_ORDER) do
      out.car.tyreChoices[i] = { id = id, name = trials.TYRES[id].name, about = trials.TYRES[id].about }
    end
    out.car.tyresAllowed = out.car.owned and not busy or nil
    for _, id in ipairs(week.tracks or {}) do
      local track = trials.BY_ID[id]
      if track then
        local problem = self:raceProblem(id)
        local row = { id = id, name = track.name, circuit = track.type == 'circuit' or nil, km = track.length / 1000,
          best = mine.best[id], record = mine.records[id], raceAllowed = problem == nil, problem = problem,
          here = (self.trial and self.trial.track == id) or nil }
        row.board = server and server.boards and server.boards[id] or {}
        -- Laps, the layout and height for the card, and who made it with its stars.
        row.laps = trials.laps(track) > 1 and trials.laps(track) or nil
        row.preview = trials.preview(track)
        local meta = server and server.meta and server.meta[id]
        if meta then
          row.by, row.stars, row.votes, row.rated, row.canRate, row.yours = meta.by, meta.stars, meta.votes, meta.rated,
            meta.canRate, meta.yours
        end
        row.place = server and server.mine and server.mine[id] or nil
        -- Online, your best this week is your time on the server's board: the one that counts (a run the server
        -- didn't take isn't on it, and a time set in another game is). Placed below the rows sent, this game's.
        if server and server.boards then
          local onBoard
          for _, e in ipairs(row.board) do if e.you then onBoard = e.time end end
          if onBoard or not row.place then row.best = onBoard end
        end
        out.tracks[#out.tracks + 1] = row
      end
    end
    local t = self.trial
    if t and self.hire and self.hire.trial then
      local track = trials.BY_ID[t.track]
      local snap = t.run:snapshot()
      local run = { id = t.track, track = t.test and ('Test run: ' .. (self.builder and self.builder.name or 'your track')) or track.name,
        test = t.test, review = t.review, tyres = trials.TYRES[self:raceTyres()].name, circuit = track.type == 'circuit' or nil, stage = t.stage, state = snap.state,
        time = snap.time, countdown = snap.countdown and math.ceil(snap.countdown) or nil,
        next = snap.next, total = snap.total, lap = snap.lap, laps = trials.laps(track) > 1 and trials.laps(track) or nil, resets = snap.resets > 0 and snap.resets or nil,
        delta = t.ghost and t.liveGap or (not t.ghost and t.delta) or nil, vsBest = (t.ref ~= nil or t.ghost ~= nil) or nil,
        feedback = t.feedback, result = t.result, startProblem = self:trialStartProblem(), damaged = self:raceCarDamage() > trials.DAMAGE_OK or nil }
      run.startAllowed = snap.state == 'approach' and run.startProblem == nil
      -- The ghost: which one is picked, and which one the run races (none: there's no path for it yet).
      if not t.test and not t.review then
        local g = ghosts(self)
        local top = leader(self, t.track)
        run.ghost = { choice = g.choice, racing = t.ghostKind, name = t.ghostName,
          changeAllowed = snap.state ~= 'staged' and snap.state ~= 'running',
          mine = g.tracks[t.track] ~= nil or nil, week = top ~= nil or nil,
          weekName = top and top.name or nil, weekTime = top and top.time or nil,
          mineTime = g.tracks[t.track] and g.tracks[t.track].time or nil }
      end
      run.repairAllowed = (snap.state == 'approach' or snap.state == 'finished' or snap.state == 'cancelled') and self.hire.stage == 'flying'
      run.againAllowed = self.hire.stage == 'flying' and t.stage ~= 'going' and t.stage ~= 'teleporting'
      run.stopAllowed = snap.state == 'staged' or snap.state == 'running'
      -- The race start screen: at the start in the race car, waiting for the tyres to be picked.
      run.pickTyres = (t.pick and t.stage == 'ready' and snap.state == 'approach' and self.hire.stage == 'flying') or nil
      -- Pit prep on the run card opens it again at the start.
      run.pitsAllowed = (not t.pick and t.stage == 'ready' and snap.state == 'approach' and self.hire.stage == 'flying') or nil
      local start = startOf(t.track)
      run.startMetres = current and location.distance(current, start) or nil
      if snap.state == 'running' or snap.state == 'staged' then
        local car = self.trialWorld:car()
        local gate = t.run:nextGate()
        if car and gate then
          local dx, dy = trialTimer.offset(gate, car.lat, car.lon)
          run.nextMetres = math.sqrt(dx * dx + dy * dy)
        end
      end
      out.run = run
    end
    return out
  end
end

return M
