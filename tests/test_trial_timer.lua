local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
local timer = require('earthFreight/trialTimer')
local trials = require('earthFreight/trials')

-- Our own Time Trials run (trialTimer.lua): gates kept in latitude and longitude, crossed by the car's step each frame.

local R = 6371008.8
local LAT0, LON0 = 44, 7.4
-- A point this many metres east and north of LAT0, LON0.
local function at(east, north)
  return LAT0 + math.deg(north / R), LON0 + math.deg(east / (R * math.cos(math.rad(LAT0))))
end
local function gate(east, north, heading, width, alt)
  local lat, lon = at(east, north)
  return { lat = lat, lon = lon, alt = alt or 100, heading = heading, width = width or 12 }
end
-- A sprint north: the start at 0, gates every 500 m.
local function sprint(n)
  local cps = {}
  for i = 1, n do cps[i] = gate(0, (i - 1) * 500, 0) end
  return trials.checkTrack({ id = 'n', name = 'North', type = 'sprint', checkpoints = cps })
end

-- Drives a run: frames of dt seconds, the car at where(t) (east, north, alt) at clock t. Returns everything that
-- happened and the frames driven.
local function drive(run, where, seconds, dt, each)
  local all, t = {}, 0
  local frames = math.floor(seconds / dt + 0.5)
  for f = 1, frames do
    t = f * dt
    local e, n, alt = where(t)
    local lat, lon = at(e, n)
    if each then each(f, t) end
    for _, x in ipairs(run:update({ lat = lat, lon = lon, alt = alt or 100, speed = 30, dt = dt })) do all[#all + 1] = x end
    if run.state == 'finished' or run.state == 'cancelled' then break end
  end
  return all
end
local function stage(run)
  local lat, lon = at(0, 0)
  run:update({ lat = lat, lon = lon, alt = 100, speed = 0, dt = 1 / 60 })
  T.check(run.canStart, 'stopped on the start, the run can start')
  T.check(run:start(), 'Start')
  local news, frames = {}, 0
  while run.state == 'staged' and frames < 1000 do
    frames = frames + 1
    news = run:update({ lat = lat, lon = lon, alt = 100, speed = 0, dt = 1 / 60 })
  end
  T.eq(news[1] and news[1].what, 'go', 'GO after the countdown')
  T.near(frames / 60, timer.COUNTDOWN, 0.02, 'which lasts ' .. timer.COUNTDOWN .. ' seconds')
  T.eq(run.state, 'running', 'running')
end
local function find(list, what)
  local out = {}
  for _, x in ipairs(list) do if x.what == what then out[#out + 1] = x end end
  return out
end

-- ----- A sprint at 30 m/s: every gate's time to the millisecond, whatever the frame rate --------------------------------
for _, dt in ipairs({ 1 / 60, 1 / 23, 0.1 }) do
  local track = sprint(5)
  local run = timer.new(track)
  T.eq(run.state, 'approach', 'a new run waits at the start')
  stage(run)
  local news = drive(run, function(t) return 0.5, t * 30 end, 120, dt)
  local gates = find(news, 'gate')
  T.eq(#gates, 4, 'four gates after the start')
  for i, g in ipairs(gates) do T.near(g.time, i * 500 / 30, 0.001, 'gate ' .. i .. ' at its exact time, ' .. math.floor(1 / dt) .. ' fps') end
  T.eq(run.state, 'finished', 'the last gate is the finish')
  T.near(run.time, 2000 / 30, 0.001, 'the time is the last gate\'s')
  T.check(trials.believable(track, run.time, run.splits), 'and the server would believe it')
end

-- ----- What doesn't count --------------------------------------------------------------------------------------------------
do
  local run = timer.new(sprint(3))
  stage(run)
  -- Past the gate's side: 12 m wide, so 7 m off the middle misses it.
  local news = drive(run, function(t) return 7, t * 30 end, 18, 1 / 60)
  T.eq(#find(news, 'gate'), 0, 'driving past the side of a gate misses it')
  -- Back and through it again the right way, in the middle.
  news = drive(run, function(t) return 7 - t * 7, 540 - t * 30 end, 1, 1 / 60)
  news = drive(run, function(t) return 0, 510 - t * 30 end, 1, 1 / 60)
  T.eq(#find(news, 'gate'), 0, 'through it the wrong way does not count')
  news = drive(run, function(t) return 0, 480 + t * 30 end, 3, 1 / 60)
  T.eq(#find(news, 'gate'), 1, 'through it the right way does')
end
do
  local cps = { gate(0, 0, 0), gate(0, 500, 0, 12, 100), gate(0, 1200, 0) }
  local run = timer.new(trials.checkTrack({ id = 'b', name = 'Bridge', type = 'sprint', checkpoints = cps }))
  stage(run)
  local news = drive(run, function(t) return 0, t * 30, 125 end, 20, 1 / 60)
  T.eq(#find(news, 'gate'), 0, 'on a bridge 25 m above the gate, it does not count')
end
do
  -- A gate facing east (heading 90), driven through going east.
  local cps = { gate(0, 0, 90), gate(600, 0, 90), gate(1200, 0, 90) }
  local run = timer.new(trials.checkTrack({ id = 'e', name = 'East', type = 'sprint', checkpoints = cps }))
  stage(run)
  local news = drive(run, function(t) return t * 30, 0 end, 60, 1 / 60)
  T.eq(#find(news, 'gate'), 2, 'gates facing east count driving east')
  T.near(run.time, 40, 0.001, 'at the right time')
end

-- ----- A circuit: one lap from a standing start, back through the start -----------------------------------------------------
do
  -- A 400 m square: start on the south side going east, then north, west, south.
  local cps = { gate(0, 0, 90), gate(200, 200, 0), gate(0, 400, 270), gate(-200, 200, 180) }
  local track = trials.checkTrack({ id = 'sq', name = 'Square', type = 'circuit', checkpoints = cps })
  local run = timer.new(track)
  T.eq(#run.gates, 4, 'a circuit\'s gates end with the start')
  stage(run)
  -- Round a square 200 m out from the middle (0, 200): east along the south, then north, west, south, back east.
  local function lap(t)
    local d = t * 20
    if d < 200 then return d, 0 end
    if d < 600 then return 200, d - 200 end
    if d < 1000 then return 200 - (d - 600), 400 end
    if d < 1400 then return -200, 400 - (d - 1000) end
    return -200 + (d - 1400), 0
  end
  local news = drive(run, lap, 100, 1 / 60)
  T.eq(#find(news, 'gate'), 4, 'all four gates')
  T.eq(run.state, 'finished', 'finished back through the start')
  T.near(run.time, 1600 / 20, 0.001, 'one lap\'s time')
  T.eq(#run.splits, #trials.sections(track), 'a time for each section')
  T.check(trials.believable(track, run.time, run.splits), 'believed')
end

-- ----- A circuit of three laps: the gates go round three times, the lap shows, and each lap's time is kept ------------
do
  local cps = { gate(0, 0, 90), gate(200, 200, 0), gate(0, 400, 270), gate(-200, 200, 180) }
  local track = trials.checkTrack({ id = 'sq3', name = 'Square Three', type = 'circuit', laps = 3, checkpoints = cps })
  T.eq(track.laps, 3, 'three laps kept')
  T.eq(trials.laps(track), 3, 'and read back')
  local run = timer.new(track)
  T.eq(#run.gates, 12, 'four gates a lap, three times')
  stage(run)
  T.eq(run:snapshot().lap, 1, 'lap 1'); T.eq(run:snapshot().laps, 3, 'of 3')
  local function lap(t)
    local d = (t * 20) % 1600
    if d < 200 then return d, 0 end
    if d < 600 then return 200, d - 200 end
    if d < 1000 then return 200 - (d - 600), 400 end
    if d < 1400 then return -200, 400 - (d - 1000) end
    return -200 + (d - 1400), 0
  end
  local laps = {}
  drive(run, lap, 300, 1 / 60, function() laps[run:snapshot().lap or 0] = true end)
  T.check(laps[2] and laps[3], 'laps 2 and 3 shown on the way')
  T.eq(run.state, 'finished', 'finished after the third lap')
  T.near(run.time, 3 * 1600 / 20, 0.001, 'three laps\' time')
  T.eq(#run.splits, 12, 'a time at every gate of every lap')
  T.check(trials.believable(track, run.time, run.splits), 'believed')
  local times = trials.lapTimes(track, run.splits)
  T.eq(#times, 3, 'three lap times')
  T.near(times[1], 80, 0.001, 'each lap 80 s'); T.near(times[3], 80, 0.001, 'the last too')
  T.near(trials.bestLap(track, run.splits), 80, 0.001, 'best lap')
  T.check(not trials.believable(track, 80, { run.splits[1], run.splits[2], run.splits[3], run.splits[4] }), 'one lap is not a three-lap run')
  T.eq(trials.bestLap(trials.checkTrack({ id = 'sq1', name = 'Square One', type = 'circuit', checkpoints = cps }), run.splits), nil,
    'a one-lap track has no best lap to pick')
  T.eq(track.length, trials.checkTrack({ id = 'sq1', name = 'Square One', type = 'circuit', checkpoints = cps }).length,
    'the length is one lap\'s')
  local bad, why = trials.checkTrack({ id = 'sqx', name = 'Square X', type = 'circuit', laps = 11, checkpoints = cps })
  T.eq(bad, nil, 'more than ' .. trials.MAX_LAPS .. ' laps is refused'); T.check(why ~= nil, 'with why')
  T.eq(trials.checkTrack({ id = 'n2', name = 'North Two', type = 'sprint', laps = 3, checkpoints = { gate(0, 0, 0), gate(0, 1200, 0) } }).laps,
    nil, 'a sprint has no laps')
end

-- ----- A track card's picture ---------------------------------------------------------------------------------------------
do
  local cps = { gate(0, 0, 90, 12, 100), gate(400, 0, 0, 12, 130), gate(400, 400, 270, 12, 120), gate(0, 400, 180, 12, 90) }
  local p = trials.preview(trials.checkTrack({ id = 'pv', name = 'Preview', type = 'circuit', checkpoints = cps }))
  T.eq(p.w, trials.PREVIEW_W, 'its box')
  local pts = {}
  for x, y in p.line:gmatch('([%d%.%-]+),([%d%.%-]+)') do pts[#pts + 1] = { x = tonumber(x), y = tonumber(y) } end
  T.eq(#pts, 5, 'every gate, and back to the start on a circuit')
  for _, q in ipairs(pts) do T.check(q.x >= 0 and q.x <= p.w and q.y >= 0 and q.y <= p.h, 'inside the box') end
  T.check(pts[2].x > pts[1].x, 'east is right'); T.check(pts[3].y < pts[2].y, 'north is up')
  T.eq(p.start.x, pts[1].x, 'the start marked')
  T.eq(p.low, 90, 'lowest gate'); T.eq(p.high, 130, 'highest'); T.eq(p.climb, 40, 'climbing 30 m then 10 m back to the start')
  T.eq(trials.preview({ checkpoints = { cps[1] } }), nil, 'nothing to draw with one gate')
end

-- ----- Origin shifts, teleports and resets -----------------------------------------------------------------------------------
do
  -- BeamNG.Earth moves its world under the car: latitude and longitude stay the same, so the run goes on as if nothing
  -- happened, and even the frame it happened in only loses that frame.
  local run = timer.new(sprint(3))
  stage(run)
  local news = drive(run, function(t) return 0, t * 30 end, 60, 1 / 60, function(f) if f % 600 == 0 then run:rebased() end end)
  T.eq(#find(news, 'gate'), 2, 'every gate counts through origin shifts')
  T.eq(run.state, 'finished', 'and the run finishes')
  T.near(run.time, 1000 / 30, 0.001, 'with the right time')
  T.eq(#find(news, 'cancelled'), 0, 'never cancelled')
end
do
  local run = timer.new(sprint(3))
  stage(run)
  local news = drive(run, function(t) return 0, t < 5 and t * 30 or 5000 end, 10, 1 / 60)
  T.eq(find(news, 'cancelled')[1] and find(news, 'cancelled')[1].reason, 'jump', 'a jump of kilometres cancels the run')
  T.eq(run.state, 'cancelled', 'cancelled')
  T.eq(run:start(), false, 'no Start until it is back at the start')
  run:again()
  T.eq(run.state, 'approach', 'Again: back to the approach')
  T.eq(run.next, 1, 'with nothing passed')
end
do
  local run = timer.new(sprint(3))
  T.eq(run:start(), false, 'no Start away from the start line')
  local lat, lon = at(0, 0)
  run:update({ lat = lat, lon = lon, speed = 10, dt = 0.1 })
  T.eq(run.canStart, false, 'nor while moving')
  stage(run)
  T.eq(run:reset(), true, 'a reset while running')
  T.eq(run.state, 'running', 'goes on')
  T.eq(run.resets, 1, 'and is counted')
  local news = drive(run, function(t) return 0, t * 30 end, 60, 1 / 60)
  T.eq(run.state, 'finished', 'a run with a reset still finishes')
  T.eq(#find(news, 'gate'), 2, 'every gate after the reset counts')

  local again = timer.new(sprint(3))
  again:update({ lat = lat, lon = lon, speed = 0, dt = 0.1 })
  again:start()
  again:reset()
  T.eq(again.state, 'cancelled', 'a reset in the countdown ends the run')
  T.eq(again:take()[1].reason, 'reset', 'and says why')
  T.eq(again:cancel('abort'), false, 'a cancelled run cannot be cancelled again')
end
do
  local run = timer.new(sprint(3))
  stage(run)
  T.eq(run:cancel('abort'), true, 'Stop')
  T.eq(run:take()[1].what, 'cancelled', 'says so at once')
  T.eq(#run:take(), 0, 'only once')
end

-- ----- The clock is the simulation's: paused, it stops ------------------------------------------------------------------------
do
  local run = timer.new(sprint(3))
  stage(run)
  local lat, lon = at(0, 0)
  run:update({ lat = lat, lon = lon, speed = 0, dt = 0 })
  T.eq(run.clock, 0, 'no time passes while the game is paused')
  T.eq(run:snapshot().state, 'running', 'the HUD sees it running')
  T.eq(run:snapshot().total, 2, 'with the gates to go')
  T.eq(run:nextCheckpoint(), 2, 'and the next is checkpoint 2')
end

-- ----- Across the date line --------------------------------------------------------------------------------------------------
do
  local e, n = timer.offset({ lat = 0, lon = 179.9999 }, 0, -179.9999)
  T.near(e, 22.2, 0.1, 'east across 180 degrees is a short way east')
  T.near(n, 0, 0.001, 'and not north')
end

T.done('trial timer')
