-- The Time Trials tab's side of the controller: buying the race car, taking it to this week's tracks, timing the runs
-- (Time Trials for BeamNG.Earth's timing, timeTrial/session.lua by logicbox) and what a time wins. attach(c) adds these
-- methods to a controller made by core.new; they share its state.
-- The race car takes the player's car's place as the sightseeing car does (flights.lua): a hire with trial = true, so
-- teleports cost nothing, the car's job waits and nothing is saved until the player is back in their own car. The
-- game side of a run (the car's position, setting it on the start line, drawing the checkpoints) is the world given to
-- core.new (timeTrial/world.lua; a fake in the tests).
-- Online the server keeps the boards and pays the prizes (wwtcTrials, wwtcTrialGo, wwtcTrialDone, wwtcTrialResult);
-- in single player each track's medals pay once a week.
local location = require('earthFreight/location')
local pricing = require('earthFreight/pricing')
local trials = require('earthFreight/trials')
local sessionMod = require('earthFreight/timeTrial/session')
local M = {}

local dollars = pricing.dollars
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
local MEDAL_LEVEL = { gold = 1, silver = 2, bronze = 3 }

-- The career's weekly times, kept in the save: { week, best = { [track] = s }, medals = { [track] = level },
-- records = { [track] = s } }. A new week starts best and medals again; records are every week's best.
local function weekly(profile, index)
  local t = profile.trials
  if type(t) ~= 'table' then
    t = { records = {} }
    profile.trials = t
  end
  t.records = t.records or {}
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
      out[#out + 1] = { place = #out + 1, name = text(e.name, 32) or 'A trucker', time = e.time, you = e.you == true or nil }
    end
  end
  return out
end
function M.clean(d, now)
  if type(d) ~= 'table' or type(d.week) ~= 'number' or type(d.tracks) ~= 'table' then return nil end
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
  for _, id in ipairs(out.tracks) do
    out.boards[id] = board(type(d.boards) == 'table' and d.boards[id])
    local place = type(d.mine) == 'table' and tonumber(d.mine[id])
    out.mine[id] = place and place >= 1 and place == math.floor(place) and place or nil
  end
  if type(d.lastWeek) == 'table' then
    out.lastWeek = {}
    for i = 1, math.min(#d.lastWeek, 6) do
      local w = d.lastWeek[i]
      local track = type(w) == 'table' and type(w.track) == 'string' and trials.BY_ID[w.track]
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
  -- This week: { index, starts, ends, tracks = { ids } }, the server's online, else worked out here.
  function c:trialWeek()
    local online = self.mp and self.mp.state == 'server' and self.mp.trials
    if online then return online end
    local w = trials.week(self.now())
    w.tracks = trials.pick(w.index)
    return w
  end
  function c:trialsOnline() return self.mp ~= nil and self.mp.state == 'server' end

  function c:raceCarPrice()
    local value = self.garage and self.garage.carValue and self.garage:carValue(trials.RACE_CAR.model, trials.RACE_CAR.config)
    return math.floor(tonumber(value) or trials.RACE_CAR_PRICE)
  end
  function c:ownsRaceCar() return self.profile ~= nil and type(self.profile.raceCar) == 'table' end

  function c:buyRaceCarProblem()
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived then return 'Time Trials open once you are at your start or last save.' end
    if self:ownsRaceCar() then return 'You already own the race car.' end
    if self.hire then return self:awayText() end
    if self:insuranceOwed() > 0 then return 'Pay off your insurance debt on the Garage tab first.' end
    local price = self:raceCarPrice()
    if not self:canAfford(price) then
      return 'Not enough money. The race car costs ' .. dollars(price) .. ': you need ' .. dollars(price - self.profile.progression.balance) .. ' more.'
    end
    return nil
  end

  -- Buy the race car: the first press asks to confirm.
  function c:buyRaceCar()
    local problem = self:buyRaceCarProblem()
    if problem then self.raceCarArmed, self.trialFeedback = false, problem; return false end
    local price = self:raceCarPrice()
    if not self.raceCarArmed then
      self.raceCarArmed = true
      self.trialFeedback = 'Press Confirm to buy the ' .. trials.RACE_CAR.name .. ' for ' .. dollars(price) .. '.'
      return false
    end
    self.raceCarArmed = false
    if not self:spend(price, 'race_car') then return false end
    self.profile.raceCar = { model = trials.RACE_CAR.model }
    self.trialFeedback = 'You own the ' .. trials.RACE_CAR.name .. '. Pick a track below and press Race.'
    self.diag:event('race_car_bought', tostring(price))
    self:saveNowOrSoon('buying the race car')
    return true
  end

  -- The race car's config: its .pc file's parts, with the tuning and paint the player last gave it.
  function c:raceCarConfig()
    local car = trials.RACE_CAR
    local pc = self.garage.readConfig and self.garage:readConfig(car.config)
    if type(pc) ~= 'table' then return car.config end
    local kept = self.profile and self.profile.raceCar or {}
    pc.model = pc.model or car.model
    pc.partConfigFilename = car.config
    if type(kept.vars) == 'table' then pc.vars = kept.vars end
    if type(kept.paints) == 'table' then pc.paints = kept.paints end
    return pc
  end

  -- Why Race on a track is off, or nil.
  function c:raceProblem(id)
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived or not self.garage or not self.trialWorld then
      return 'Time Trials open once you are at your start or last save.'
    end
    if not self:ownsRaceCar() then return 'Buy the race car first.' end
    local week, on = self:trialWeek(), false
    for _, t in ipairs(week.tracks or {}) do on = on or t == id end
    if not on or not trials.BY_ID[id] then return 'That track is not on this week.' end
    if self.hire and not self.hire.trial then return self:awayText() end
    if self.hire and self.hire.stage ~= 'flying' then return 'Wait for the race car.' end
    local run = self.trial and self.trial.session
    if run and (run.state == 'staged' or run.state == 'running') then return 'Finish or stop this run first.' end
    if not self.hire then return self:leaveCarProblem('race') end
    return nil
  end

  -- Race: in the race car already, Earth teleports it to the track's start. Otherwise the game is saved first and the
  -- race car takes the car's place, then goes there. The car, its job and its fuel wait for Back to my car.
  function c:raceTrack(id)
    local problem = self:raceProblem(id)
    if problem then self.trialFeedback = problem; return false end
    local track = trials.BY_ID[id]
    self:clearTrial()
    self.trial = { track = id, stage = 'going', at = self.clock,
      session = sessionMod.new(track, self.trialWorld.geo, { resetPenalty = trials.RESET_PENALTY }) }
    self.trialFeedback = nil
    if self.hire then return true end
    if not self:manualSave() then
      self.trial = nil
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
      self.hire, self.ourRespawn, self.trial = nil, nil, nil
      self:applyWeight(true)
      self.trialFeedback = 'Could not bring out the race car. Your game is saved; try again.'
      self.diag:event('race_car_failed', tostring(why) .. (detail and (': ' .. detail) or ''), 'E')
      return false
    end
    self.quote, self.lastDamage = nil, nil
    self.diag:event('trial_started', id)
    return true
  end

  -- The tuning and paint on the race car now, kept with it for next time.
  function c:keepRaceCarSetup()
    if not self:ownsRaceCar() or not self.garage or not self.garage.parts then return end
    local ok, snap = pcall(self.garage.parts, self.garage)
    local config = ok and type(snap) == 'table' and snap.model == trials.RACE_CAR.model and snap.config or nil
    if type(config) ~= 'table' then return end
    if type(config.vars) == 'table' then self.profile.raceCar.vars = config.vars end
    if type(config.paints) == 'table' then self.profile.raceCar.paints = config.paints end
  end

  -- Lets go of the run: the car is no longer held, and the GPS is the player's own again.
  function c:clearTrial()
    if not self.trial then return end
    if self.trialWorld then
      self.trialWorld:freeze(false)
      if self.trial.gpsSet then self.trialWorld:gps(nil) end
    end
    self.trial = nil
  end

  -- Back to my car, from the Time Trials tab: the tuning and paint are kept, then the car comes back as from
  -- sightseeing (an Earth teleport back to it first when it is far away).
  function c:trialBack()
    if not self.hire or not self.hire.trial then return false end
    local run = self.trial and self.trial.session
    if run and (run.state == 'staged' or run.state == 'running') then run:cancel('abort') end
    self:keepRaceCarSetup()
    self:clearTrial()
    self:autoSaveSoon('the time trials')
    return self:backToCar(false)
  end

  -- Whether the race car's parts are still its config's. nil when they can't be read.
  function c:raceCarPartsOk()
    if not self.garage or not self.garage.parts or not self.garage.stockParts then return nil end
    local ok, snap = pcall(self.garage.parts, self.garage)
    if not ok or type(snap) ~= 'table' or snap.model ~= trials.RACE_CAR.model then return false end
    snap.configFile = trials.RACE_CAR.config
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
    local run = t.session
    if run.state == 'staged' or run.state == 'running' then return false end
    local pc = self.garage.readConfig and self.garage:readConfig(trials.RACE_CAR.config) or trials.RACE_CAR.config
    local ok = self.garage:repair(pc)
    t.feedback = ok and 'Repaired, for free.' or 'Could not repair the race car. Try again.'
    t.ownResetUntil = self.clock + M.OWN_RESET_SECONDS
    return ok and true or false
  end

  -- Why Start is off, or nil: stopped inside the start, the car undamaged and as its config comes.
  function c:trialStartProblem()
    local t = self.trial
    if not t or not self.hire or not self.hire.trial or self.hire.stage ~= 'flying' then return 'Pick a track first.' end
    local run = t.session
    if run.state ~= 'approach' then return nil end
    if t.stage == 'teleporting' then return 'Teleporting to the start...' end
    if self:raceCarDamage() > trials.DAMAGE_OK then return 'The race car is damaged. Press Repair for free first.' end
    if self:raceCarPartsOk() == false then return 'The race car\'s parts were changed. Press Repair for free to put them back.' end
    if not run.canStart then return 'Stop inside the green start to begin.' end
    return nil
  end

  -- Start: sets the car down behind the start line and counts down from 3.
  function c:trialStart()
    local t = self.trial
    if self:trialStartProblem() or not t or t.session.state ~= 'approach' then return false end
    if self.trialWorld:placeAtStart(t.session) then t.ownResetUntil = self.clock + M.OWN_RESET_SECONDS end
    if not t.session:start() then return false end
    t.result, t.feedback = nil, nil
    self:handleTrialEvents()
    return true
  end

  -- Stop: ends the run, back to the start's approach.
  function c:trialAbort()
    local t = self.trial
    if not t then return false end
    local ok = t.session:cancel('abort')
    self:handleTrialEvents()
    return ok
  end

  -- Run again: back to the start (a free teleport when it is far), for another go.
  function c:trialAgain()
    local t = self.trial
    if not t or not self.hire or not self.hire.trial then return false end
    if t.session.state == 'staged' or t.session.state == 'running' then return false end
    if t.session.state == 'finished' then t.session:restart() end
    self:handleTrialEvents()
    t.stage, t.at, t.result = 'going', self.clock, nil
    return true
  end

  -- The track's start, as a place.
  local function startOf(id)
    local cp = trials.BY_ID[id].checkpoints[1]
    return { latitude = cp.lat, longitude = cp.lon }
  end

  -- Called every tick: takes the race car to the start once it has turned up, and sets it down there.
  function c:watchTrial()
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
        t.feedback = 'BeamNG.Earth could not teleport you. Drive to the start: ' .. (away and string.format('%.1f km', away / 1000) or 'far') .. ' away.'
      end
      return
    end
    if t.stage == 'teleporting' then
      if away and away <= trials.START_METRES and self.trialWorld.geo.ready() then
        t.nearAt = t.nearAt or self.clock
        if self.clock - t.nearAt >= M.SETTLE_SECONDS then
          if self.trialWorld:placeAtStart(t.session) then t.ownResetUntil = self.clock + M.OWN_RESET_SECONDS end
          t.stage = 'ready'
        end
      elseif self.clock - t.at >= M.TELEPORT_SECONDS then
        t.stage = 'ready'
        t.feedback = 'Not at the start yet? Press Run again, or drive there.'
      end
    end
  end

  -- Called every frame from the game's update, with the simulation's time step: the run's timing.
  function c:trialUpdate(dtReal, dtSim)
    local t = self.trial
    if not t or not self.hire or not self.hire.trial or self.hire.stage ~= 'flying' or not self.trialWorld then return end
    local car = self.trialWorld:car()
    if not car then return end
    t.session:update({ pos = car.pos, speed = car.speed, dt = math.max(0, tonumber(dtSim) or 0), dtReal = tonumber(dtReal) or 0,
      shape = car.shape })
    self:handleTrialEvents()
    self.trialWorld:freeze(t.session.state == 'staged')
    self.trialWorld:draw(t.session, car)
  end

  -- The GPS to the run's next checkpoint.
  local function gpsNext(self)
    local t = self.trial
    local i = t.session:nextCheckpointIndex()
    local cp = i and trials.BY_ID[t.track].checkpoints[i]
    if cp then
      self.trialWorld:gps(cp, trials.BY_ID[t.track].name)
      t.gpsSet = true
    end
  end

  function c:handleTrialEvents()
    local t = self.trial
    if not t then return end
    for _ = 1, 4 do
      local events = t.session:popEvents()
      if #events == 0 then return end
      for _, e in ipairs(events) do
        if e.event == 'staged' then
          gpsNext(self)
        elseif e.event == 'go' then
          t.goAt, t.resets = self.clock, 0
          local week = self:trialWeek()
          if self.mp and self.mp.trialGo then self.mp:trialGo({ week = week.index, track = t.track }) end
        elseif e.event == 'split' then
          gpsNext(self)
        elseif e.event == 'reset' then
          t.resets = (t.resets or 0) + 1
        elseif e.event == 'lap' then
          -- A circuit is one lap from a standing start.
          t.session:stop()
        elseif e.event == 'finished' then
          local time = e.circuit and e.fastestLap or e.total
          local splits = {}
          for k = 1, #t.session.seq do splits[k] = t.session.splits[k] end
          if time then self:trialFinished(time, splits) end
          if t.gpsSet then self.trialWorld:gps(nil); t.gpsSet = false end
        elseif e.event == 'cancelled' then
          t.feedback = CANCELLED[e.reason] or 'Run cancelled.'
          if t.gpsSet then self.trialWorld:gps(nil); t.gpsSet = false end
        end
      end
    end
  end

  -- A run finished in time seconds: kept as the week's best and the track's record when better; online it goes to the
  -- server's board, offline it may win medals.
  function c:trialFinished(time, splits)
    local t = self.trial
    local track = trials.BY_ID[t.track]
    local week = self:trialWeek()
    local mine = weekly(self.profile, week.index)
    local before, record = mine.best[t.track], mine.records[t.track]
    local result = { time = time, resets = t.resets or 0, best = before == nil or time < before, record = record == nil or time < record }
    if result.best then mine.best[t.track] = time end
    if result.record then mine.records[t.track] = time end
    if self:trialsOnline() then
      result.sent = true
      if self.mp.trialDone then
        self.mp:trialDone({ week = week.index, track = t.track, time = time, splits = splits, resets = t.resets or 0,
          car = trials.RACE_CAR.config, parts = self:raceCarPartsOk() ~= false })
      end
      if (t.resets or 0) > 0 then result.note = 'A run with a reset does not count for the board.' end
    else
      local won = trials.medalsFor(track, time)
      local had = mine.medals[t.track] or (#trials.MEDALS + 1)
      local pay, names = 0, {}
      for _, m in ipairs(won) do
        if MEDAL_LEVEL[m.id] < had then pay, names[#names + 1] = pay + m.pay, m.name end
      end
      if won[1] and MEDAL_LEVEL[won[1].id] < had then mine.medals[t.track] = MEDAL_LEVEL[won[1].id] end
      if pay > 0 then
        self:addMoney(pay)
        self:cashSound()
        result.medals, result.pay = table.concat(names, ', '), pay
        self:toast('info', 'Time Trials', table.concat(names, ', ') .. ' on ' .. track.name .. ': ' .. dollars(pay) .. '.')
      end
    end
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
      if place and place <= 3 then
        self:toast('info', 'Time Trials', 'You are ' .. require('earthFreight/mayday').ordinal(place) .. ' on '
          .. (trials.BY_ID[d.track] and trials.BY_ID[d.track].name or 'the track') .. ' this week.')
      end
    elseif result then
      result.refused = REFUSED[d.why] or 'the server did not take it'
    end
  end

  -- A vehicle reset: during a run it costs the penalty (and online the run no longer counts); our own setting down
  -- on the start line is not one.
  function c:trialVehicleReset()
    local t = self.trial
    if not t or not self.hire or not self.hire.trial then return end
    if t.ownResetUntil and self.clock <= t.ownResetUntil then
      t.ownResetUntil = nil
      self.trialWorld:refreeze()
      return
    end
    t.session:onReset()
    self:handleTrialEvents()
  end

  -- BeamNG.Earth moved its origin (driving on) or teleported the car.
  function c:trialRebased(info)
    if self.trialWorld then self.trialWorld.geo.onRebased(info) end
    local t = self.trial
    if not t then return end
    t.session:onRebased(type(info) == 'table' and info.purpose or 'rebase')
    self:handleTrialEvents()
  end
  function c:trialTeleported()
    local t = self.trial
    if not t then return end
    t.session:onTeleported()
    self:handleTrialEvents()
  end

  -- The server sent this week's Time Trials.
  function c:trialsReceived()
    if self.mp then self.mp.trials = M.clean(self.mp.trialsRaw, self.now()) end
  end

  -- The help page's numbers for Time Trials.
  function c:trialRules()
    return {
      raceCar = trials.RACE_CAR.name, raceCarPrice = dollars(self:raceCarPrice()),
      trialFirst = dollars(trials.PRIZES[1]), trialSecond = dollars(trials.PRIZES[2]), trialThird = dollars(trials.PRIZES[3]),
      medalGold = dollars(trials.MEDALS[1].pay), medalSilver = dollars(trials.MEDALS[2].pay), medalBronze = dollars(trials.MEDALS[3].pay),
      trialPenalty = trials.RESET_PENALTY,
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
      car = { name = trials.RACE_CAR.name, owned = self:ownsRaceCar(), price = self:raceCarPrice(),
        buyProblem = not self:ownsRaceCar() and self:buyRaceCarProblem() or nil, armed = self.raceCarArmed or nil },
      tracks = {}, feedback = self.trialFeedback, inCar = (self.hire and self.hire.trial) and true or nil,
      lastWeek = server and server.lastWeek or nil,
    }
    out.car.buyAllowed = not out.car.owned and out.car.buyProblem == nil
    for _, id in ipairs(week.tracks or {}) do
      local track = trials.BY_ID[id]
      if track then
        local problem = self:raceProblem(id)
        local row = { id = id, name = track.name, circuit = track.type == 'circuit' or nil, km = track.length / 1000,
          best = mine.best[id], record = mine.records[id], raceAllowed = problem == nil, problem = problem,
          here = (self.trial and self.trial.track == id) or nil }
        if online then
          row.board = server and server.boards and server.boards[id] or {}
          row.place = server and server.mine and server.mine[id] or nil
        else
          row.medals = trials.medalTimes(track)
          local level = mine.medals[id]
          for _, m in ipairs(row.medals) do m.won = level ~= nil and MEDAL_LEVEL[m.id] >= level or nil end
        end
        out.tracks[#out.tracks + 1] = row
      end
    end
    local t = self.trial
    if t and self.hire and self.hire.trial then
      local track = trials.BY_ID[t.track]
      local snap = t.session:snapshot()
      local run = { track = track.name, circuit = track.type == 'circuit' or nil, stage = t.stage, state = snap.state,
        time = snap.time, countdown = snap.countdown and math.ceil(snap.countdown) or nil, ready = snap.ready,
        next = snap.next, total = snap.total, lastDelta = snap.lastDelta, resets = t.resets,
        feedback = t.feedback, result = t.result, startProblem = self:trialStartProblem(), damaged = self:raceCarDamage() > trials.DAMAGE_OK or nil }
      run.startAllowed = snap.state == 'approach' and run.startProblem == nil
      run.repairAllowed = (snap.state == 'approach' or snap.state == 'finished' or snap.state == 'cancelled') and self.hire.stage == 'flying'
      run.againAllowed = snap.state == 'approach' or snap.state == 'finished' or snap.state == 'cancelled'
      run.stopAllowed = snap.state == 'staged' or snap.state == 'running'
      local start = startOf(t.track)
      run.startMetres = current and location.distance(current, start) or nil
      if snap.state == 'running' or snap.state == 'staged' then
        local car = self.trialWorld:car()
        local i = t.session:nextCheckpointIndex()
        local frame = car and i and t.session:checkpointFrame(i)
        if frame then
          local dx, dy = frame.pos.x - car.pos.x, frame.pos.y - car.pos.y
          run.nextMetres = math.sqrt(dx * dx + dy * dy)
        end
      end
      out.run = run
    end
    return out
  end
end

return M
