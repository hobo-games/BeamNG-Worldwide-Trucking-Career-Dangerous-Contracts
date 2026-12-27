local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
-- Exercise the legacy crash and garage rules retained for sessions without automatic cover.
require('earthFreight/policyConfig').enabled=false
local F = require('fixtures')
local P = require('earthFreight/persistence')
local Core = require('earthFreight/core')
local places = require('earthFreight/places')
local goods = require('earthFreight/goods')
local jobs = require('earthFreight/jobs')
local fuel = require('earthFreight/fuel')
local location = require('earthFreight/location')
local contracts = require('earthFreight/contracts')
local workshop = require('earthFreight/workshop')
-- These tests check the garage's own rules: repairs owed at their price and the insurance claim, which still apply on
-- a dangerous contract. Crash cover, which replaces them everywhere else, is tested in test_crash_cover.lua.
require('earthFreight/crashCover').ON = false
local A, B = P.DIRECTORY .. 'save-a.json', P.DIRECTORY .. 'save-b.json'
-- The newer of the two save slots: the one the game loads.
local function newest(io)
  local a, b = io.files[A], io.files[B]
  if not a or (b and b.generation > a.generation) then return b end
  return a
end
local north = 1 / 111195.0802 -- degrees latitude per metre

local function placeNamed(name)
  for _, p in ipairs(places.list) do if p.name == name then return p end end
end
local penrith, stClair = placeNamed('Penrith'), placeNamed('St Clair')

-- A fresh start: go to Penrith, get the starter car there, save.
do
  local c, io, a, g = F.controller()
  a.pose = F.position(-33.9, 151.2); g.starter = { engine = 'burnside_engine_i6' }
  T.eq(c.state, 'EARTH_UNAVAILABLE', 'waits for the first vehicle position')
  c:tick(0.1)
  T.eq(c.state, 'READY', 'any valid position starts the session')
  T.eq(c:view().stateLabel, 'GO TO PENRITH', 'player told to go to Penrith')
  T.eq(c:view().resume.latitude, F.PENRITH.latitude, 'Penrith coordinates shown')
  T.check(not c:manualSave(), 'save locked until the player arrives'); T.eq(io.writes, 0, 'no writes')
  T.eq(c:view().balance, Core.STARTING_MONEY, 'a new game starts with the starting money')
  T.eq(#g.spawns, 0, 'no starter car away from Penrith')
  a.pose = F.copy(F.PENRITH); c:tick(0.1)
  T.check(c:view().arrived, 'arrived in Penrith'); T.eq(#g.spawns, 1, 'starter car given on arrival')
  T.eq(g.spawns[1].config, Core.STARTER_CONFIG, 'the Earth Freight starter config')
  c:vehicleSpawned(); c:tick(0.1)
  T.eq(c.ownedParts.parts.engine, 'burnside_engine_i6', 'starter parts taken as paid for')
  T.eq(c:view().here.name, 'Penrith', 'in Penrith')
  T.check(c:manualSave(), 'saved'); T.eq(io.files[A].atStart, nil, 'the save is no longer at the start')
  local r = F.controller({ io = io })
  T.eq(r.mode, 'resume', 'a reload resumes'); T.eq(r:view().balance, Core.STARTING_MONEY, 'money kept')
  r.adapter = F.adapter(F.position(-33.9, 151.2)); r:tick(0.1)
  T.eq(r:view().stateLabel, 'GO TO YOUR LAST SAVE', 'a reload asks to go back to the save')
  T.eq(r:view().resume.latitude, F.PENRITH.latitude, 'with its coordinates')
  T.check(not r:manualSave(), 'save locked until back at the save')
  r.adapter.pose = F.copy(F.PENRITH); r:tick(0.1)
  T.check(r:view().arrived, 'back at the save'); T.eq(r:view().flash.title, 'WELCOME BACK', 'welcomed back')
  T.check(r:manualSave(), 'saving works again')
end

-- Start here: with no fixed start, the player teleports anywhere, such as Leeds, and starts there.
-- A new game later starts there again, or wherever Start here is pressed next.
do
  local io = F.io()
  local leeds = F.position(53.7997, -1.5492)
  local c, _, a, g = F.controller({ io = io, adapter = F.adapter(F.copy(leeds)) })
  T.eq(c.startupTarget, nil, 'no fixed start without a base in config.json')
  T.check(not c:startHere(), 'nothing to start before Earth is ready')
  c:tick(0.1)
  local v = c:view()
  T.eq(v.stateLabel, 'CHOOSE WHERE YOU START', 'the player is asked to choose a start')
  T.eq(v.resume, nil, 'no coordinates to go to'); T.check(not v.teleportAllowed, 'nothing to teleport to')
  T.check(v.sessionStatus:find('Start here') ~= nil, 'told to press Start here')
  T.check(v.startHereAllowed, 'Start here offered'); T.check(not c:newGame(), 'no new game before starting')
  T.check(not c:manualSave(), 'no save before starting'); T.eq(#g.spawns, 0, 'no starter car yet')
  T.check(c:startHere(), 'started in Leeds')
  v = c:view()
  T.check(v.arrived, 'arrived'); T.eq(v.flash.title, 'WELCOME TO LEEDS', 'welcomed to Leeds')
  T.eq(v.startTown, 'Leeds', 'the start is Leeds'); T.check(not v.startHereAllowed, 'Start here is used up')
  T.check(not c:startHere(), 'only once')
  c:tick(0.1); T.eq(#g.spawns, 1, 'the starter car is given in Leeds')
  c:vehicleSpawned(); c:tick(0.6); c:tick(0.6)
  T.check(c:manualSave(), 'saved'); T.near(io.files[A].base.latitude, leeds.latitude, 1e-9, 'Leeds is saved as the start')
  -- A new game, pressed in York, goes back to Leeds.
  F.drive(c, a, F.position(53.9590, -1.0815))
  c:addMoney(1000); c:newGame()
  T.check(c:view().saveFeedback:find('Leeds') ~= nil, 'the warning names Leeds')
  T.check(c:newGame(), 'new game'); c:tick(0.1)
  v = c:view()
  T.eq(v.stateLabel, 'GO TO LEEDS', 'a new game goes back to Leeds')
  T.near(v.resume.latitude, leeds.latitude, 1e-9, 'with its coordinates')
  T.check(v.startHereAllowed, 'or Start here somewhere else')
  -- Start here in York instead makes York the start.
  T.check(not c:view().arrived, 'not at the start yet')
  T.check(c:startHere(), 'started in York'); T.eq(c:view().startTown, 'York', 'the start is York')
  c:tick(0.1); c:vehicleSpawned(); c:tick(0.6); c:tick(0.6)
  T.check(c:manualSave(), 'saved'); T.near(io.files[A].base.latitude, 53.9590, 1e-9, 'York is saved as the start')
  -- Not saved: a reload offers the spot pressed again, and Start here still works.
  local u = F.controller({ io = F.io(), adapter = F.adapter(F.copy(leeds)) })
  u:tick(0.1); T.check(u:startHere(), 'started'); u:reload(); u.adapter.pose = F.position(53.9590, -1.0815); u:tick(0.1)
  T.eq(u:view().stateLabel, 'GO TO LEEDS', 'an unsaved start is offered again after a reload')
  -- Far from every town, in the Sahara: the start is not named after a town far away.
  local sahara = F.controller({ io = F.io(), adapter = F.adapter(F.position(23.0, 2.0)) })
  sahara:tick(0.1); T.check(sahara:startHere(), 'started in the desert')
  T.eq(sahara:view().startTown, nil, 'no town name'); T.eq(sahara:view().flash.title, 'WELCOME TO YOUR START', 'welcomed to the start')
end

-- Teleport there: Earth is asked to take the player to the save, or to the start town.
do
  local c, io, a = F.controller()
  a.pose = F.position(-33.9, 151.2)
  T.check(not c:teleportToResume(), 'nothing to teleport to before Earth is ready')
  c:tick(0.1)
  T.check(c:view().teleportAllowed, 'offered on the way to Penrith')
  T.check(c:teleportToResume(), 'asked'); T.eq(#a.teleports, 1, 'one teleport asked of Earth')
  T.eq(a.teleports[1].latitude, F.PENRITH.latitude, 'to Penrith'); T.eq(a.teleports[1].name, 'Worldwide Trucking: Penrith', 'named for Earth')
  T.check(not c:view().teleportAllowed, 'the button rests while Earth loads')
  T.check(c:view().teleportFeedback:find('Teleporting') ~= nil, 'the player is told it is on its way')
  c:tick(31)
  T.check(c:view().teleportAllowed, 'offered again if the car never got there')
  T.check(c:view().teleportFeedback:find('Not there yet') ~= nil, 'and told to try again')
  a.pose = F.copy(F.PENRITH); c:tick(0.1)
  T.check(c:view().arrived, 'arriving works as after pasting the coordinates')
  T.check(not c:view().teleportAllowed and c:view().teleportFeedback == nil, 'no button once there')
  T.check(not c:teleportToResume(), 'no teleport once there'); T.eq(#a.teleports, 1, 'nothing more asked')
  c:manualSave()
  local r = F.controller({ io = io })
  local ra = F.adapter(F.position(-33.9, 151.2)); r.adapter = ra; r:tick(0.1)
  T.check(r:teleportToResume(), 'a reload offers the teleport to the save')
  T.eq(ra.teleports[1].name, 'Worldwide Trucking: last save', 'named as the last save')
  T.near(ra.teleports[1].latitude, io.files[A].resume.latitude, 1e-12, 'to where it was saved')
  local f = F.controller({ io = io })
  local fa = F.adapter(F.position(-33.9, 151.2)); fa.teleportRefused = true; f.adapter = fa; f:tick(0.1)
  T.check(not f:teleportToResume(), 'Earth refusing is reported')
  T.check(f:view().teleportAllowed, 'the button stays')
  T.check(f:view().teleportFeedback:find('did not take') ~= nil, 'the player is told to copy the coordinates')
  local n = F.controller({ io = io }); n.adapter = F.adapter(F.position(-33.9, 151.2)); n.adapter.teleport = nil; n:tick(0.1)
  T.check(not n:view().teleportAllowed, 'no button without Earth\'s teleport')
end

-- Cargo space comes from the cargo boxes fitted; with none it is the boot.
do
  local cargo = require('earthFreight/cargo')
  local boot = cargo.capacity({ parts = { engine = 'x' }, names = {} })
  T.eq(boot.slots, cargo.BOOT.slots, 'no box: boot slots'); T.check(boot.boot, 'marked as the boot')
  local m = cargo.capacity({ parts = { a = 'pickup_cargo_load_box_m', b = 'x' }, names = { pickup_cargo_load_box_m = 'Cargo Load Box M' } })
  T.eq(m.slots, 4, 'box M holds 4 slots'); T.eq(m.kg, 130, 'box M weight limit'); T.eq(m.boxes[1], 'Cargo box M', 'box listed')
  T.eq(cargo.box('van_cargo_load_box_xl').slots, 128, 'XL matched before L')
  T.eq(cargo.box('cargo_load_box_l').slots, 16, 'L')
  T.eq(cargo.box('x', 'Cargo Load Box S').slots, 1, 'matched on the display name')
  T.eq(cargo.box('pickup_bed_cargo_net'), nil, 'a part without a box is not a box')
  T.eq(cargo.box('cargo_load_fluid_tank_xl'), nil, 'tanks are not parcel boxes')
  T.eq(cargo.tank('pickup_cargo_load_fluid_tank_xl').litres, 800, 'a fluid tank XL holds 800 L')
  T.eq(cargo.tank('x', 'Cargo Load Fluid Tank M').litres, 200, 'matched on the display name')
  T.eq(cargo.tank('pickup_fueltank_xl', 'Fuel Tank XL'), nil, 'the car fuel tank is not cargo')
  T.eq(cargo.tank('cargo_load_box_l'), nil, 'a box is not a tank')
  local both = cargo.capacity({ parts = { a = 'pickup_cargo_load_box_m', t = 'pickup_cargo_load_fluid_tank_l' }, names = {} })
  T.eq(both.slots, 4, 'the box gives slots'); T.eq(both.litres, 400, 'the tank gives litres')
  T.eq(both.tankParts[1], 'pickup_cargo_load_fluid_tank_l', 'the tank part is known')
  T.eq(cargo.partsFor(both, goods.get('water'))[1], 'pickup_cargo_load_fluid_tank_l', 'fluid weight goes in the tank')
  T.eq(cargo.partsFor(both, goods.get('parts'))[1], 'pickup_cargo_load_box_m', 'parcels in the box')
  T.eq(cargo.capacity({ parts = { t = 'pickup_cargo_load_fluid_tank_s' }, names = {} }).boot, true, 'a tank alone leaves parcels in the boot')
  -- The starter Burnside: a holder in the boot seating five M boxes.
  local starter = cargo.capacity({ parts = {
    burnside_trunk_load = 'burnside_cargo_load_box_5M_trunk',
    a = 'cargo_load_box_M_trunk_A_90deg', b = 'cargo_load_box_M_trunk_B_90deg', c = 'cargo_load_box_M_trunk_C_90deg',
    d = 'cargo_load_box_M_trunk_D_90deg', e = 'cargo_load_box_M_trunk_E' },
    names = { burnside_cargo_load_box_5M_trunk = '5x Cargo Load Box M' } })
  T.eq(#starter.boxes, 5, 'five M boxes, holder not counted')
  T.eq(starter.slots, 20, 'five M boxes of slots')
  local units, slots, kg = cargo.fits({ slots = 16, kg = 600 }, goods.get('bricks'))
  T.eq(units, 4, 'bricks in a Cargo box L run out of weight first'); T.eq(slots, 12, 'in 12 slots'); T.eq(kg, 510, 'their weight')
  units = cargo.fits({ slots = 128, kg = 2500 }, goods.get('parts'))
  T.eq(units, 128, 'parts fill a Cargo box XL')
end

-- The job board: take a job in Penrith, the GPS goes to the drop-off, drive there, get paid in full.
do
  local c, io, a, g, w = F.controller()
  g.fitted.box = 'pickup_cargo_load_box_m'
  c.now = function() return 50000 end
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  local v = c:view()
  T.eq(v.here.name, 'Penrith', 'in Penrith'); T.check(v.town.stopped, 'stopped')
  T.eq(v.region.name, 'Australia', 'the region is named'); T.near(v.region.boost, 1, 1e-9, 'flat Sydney roads add nothing')
  T.eq(v.space.slots, 4, 'the box gives 4 slots')
  T.eq(#v.nearbyRows, 6, 'nearby list shows 6 places'); T.check(v.nearbyRows[1].distanceMetres > 3000 * places.ROAD_FACTOR, 'distances are road estimates')
  T.eq(#v.nearbyRows[1].dots, 4, 'a dot per good: parts, bricks, water and fuel')
  T.eq(#v.town.jobs, 3 * jobs.ROUNDS + jobs.LONG_HAULS + 1, 'the board lists rounds of parts, bricks and a fluid, the long hauls and the off-road drop (the Shed in the Desert is off for now)')
  T.eq(v.town.jobs[1].goodId, 'parts', 'parts first'); T.eq(v.town.jobs[2].goodId, 'bricks', 'then bricks')
  T.eq(v.town.jobs[3].goodId, jobs.fluid(penrith).id, 'then the town fluid')
  local count = #v.town.jobs
  local firstLong = count - jobs.LONG_HAULS
  for i = firstLong, count - 1 do
    T.check(v.town.jobs[i].long and v.town.jobs[i].distanceMetres > 20000, 'then the long hauls past 20 km')
  end
  T.check(v.town.jobs[count].drop, 'then the drop')
  -- The jobs board's map: each job's drop-off, the board's town and the player.
  for _, j in ipairs(v.town.jobs) do
    if not (j.contract and j.contract.special) then T.check(location.valid(j.at), 'job ' .. j.goodId .. ' has a place on the map') end
  end
  T.check(location.distance(v.town.at, v.town.jobs[firstLong].at) > 20000 / places.ROAD_FACTOR, "the long haul's pin is out past 20 km by road")
  T.check(location.valid(v.town.at), "the board's town is on the map")
  T.check(location.valid(v.town.me), 'so is the player')
  T.check(location.valid(v.town.pickup.at), 'and the pickup point, for the map before the jobs board opens')
  for _, j in ipairs(v.town.jobs) do T.check(j.contract == nil or j.contract.special, 'no road dangerous contract: they are off for now') end
  T.eq(v.career.contractsOn, nil, 'and the start page leaves out the Dangerous count')
  T.check(v.town.jobs[3].fluid and v.town.jobs[3].units == 0 and not v.town.jobs[3].allowed, 'a fluid needs a tank')
  for _, j in ipairs(v.town.jobs) do
    -- A brick (127.5 kg) just fits one box M (130 kg).
    if j.goodId == 'bricks' then T.check(j.units == 1 and j.allowed, j.id .. ' fits one box M')
    elseif not j.fluid then T.check(j.pay > 0 and j.allowed, j.id .. ' pays and can be taken') end
    if not j.long then T.check(j.distanceMetres <= 20000 + 1e-6, j.id .. ' within 20 km') end
  end
  T.check(v.bestJob ~= nil and v.bestJob.from == 'Penrith', 'the best job is suggested')
  -- The Distance filter: the board is built for it, and a job taken comes from that board.
  T.eq(v.town.distance, 'any', 'the filter starts at Any')
  T.check(c:setJobDistance('long'), 'filter set'); T.eq(c:view().town.distance, 'long', 'the HUD is told')
  for i = 1, 3 do
    local j = c:view().town.jobs[i]
    T.check(j.distanceMetres > jobs.BANDS[3][1] * 1000 or j.outside, j.id .. ' is a long run')
  end
  T.check(c:setJobDistance('nonsense'), 'anything else'); T.eq(c:view().town.distance, 'any', 'goes back to Any')
  local id = F.offer(c, stClair, 'food')
  local job = c:board(penrith)[1]
  local pay = jobs.quote(job, 2, c.needs, 50000).pay
  T.eq(c:view().town.jobs[1].pay, pay, 'the board shows one total pay for the car')
  T.eq(c:view().town.jobs[1].units, 2, 'food fills the box: 2 units of 2 slots')
  local before = c:view().balance
  T.check(c:takeJob(id), 'job taken')
  T.eq(c:view().balance, before, 'nothing to pay')
  T.eq(c.load.units, 2, 'filled the box'); T.eq(c.load.kg, 85, 'real weight'); T.eq(c.load.pay, pay, 'pay locked in')
  T.eq(a.gps[1].name, 'St Clair', 'GPS set to the drop-off'); T.near(a.gps[1].latitude, stClair.latitude, 1e-9, 'at its coordinates')
  T.eq(w.weights[#w.weights].kg, 85, 'weight put on the car')
  T.eq(w.weights[#w.weights].parts[1], 'pickup_cargo_load_box_m', 'on the box')
  T.check(not c:takeJob(c:view().town.jobs[2].id), 'one job at a time')
  T.check(not c:view().town.jobs[2].allowed, 'the board says so')
  T.check(not c:deliver(), 'not delivered in Penrith'); T.check(c:view().tradeFeedback:find('St Clair'), 'told where it goes')
  T.eq(c:view().load.to, 'St Clair', 'HUD shows the drop-off'); T.eq(c:view().load.pay, pay, 'and the pay')
  -- A shortage there would not change the pay now.
  c.now = function() return 50100 end
  F.drive(c, a, stClair)
  v = c:view()
  T.eq(v.here.name, 'St Clair', 'arrived at St Clair')
  T.check(v.load.drivenKm > 9, 'distance driven with the job counted')
  T.eq(v.town.delivery.pay, pay, 'the pay shown'); T.check(v.town.delivery.allowed, 'delivery allowed')
  local need = jobs.need(stClair, goods.get('food'), c.needs, 50100)
  T.check(c:deliver(), 'delivered')
  T.eq(c:view().balance, before + pay, 'paid in full')
  T.eq(c.load, nil, 'job done'); T.eq(w.weights[#w.weights].kg, 0, 'weight taken off')
  T.check(c:view().flash.title:find('DELIVERED'), 'delivery shown')
  T.eq(c.profile.progression.jobsDone, 1, 'one job done')
  T.check(jobs.need(stClair, goods.get('food'), c.needs, 50100) < need, 'St Clair wants food a little less')
  T.check(c:manualSave(), 'saved after the run')
  T.eq(io.files[A].progression.jobsDone, 1, 'jobs done saved'); T.eq(io.files[A].needs[1].place, stClair.id, 'the delivery saved')
  local r = F.controller({ io = io })
  T.near(jobs.need(stClair, goods.get('food'), r.needs, 50100), jobs.need(stClair, goods.get('food'), c.needs, 50100), 1e-9, 'and loaded')
end

-- Autosave: taking a job and delivering it each save at once (the car is stopped for both), so quitting or being
-- sent off by a server update straight after keeps the job and the pay. A save that can't happen then waits for the
-- next stop, as a purchase's does.
do
  local c, io, a, g = F.controller()
  g.fitted.box = 'pickup_cargo_load_box_m'
  c.now = function() return 50000 end
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  local writes = io.writes
  local id = F.offer(c, stClair, 'food')
  T.check(c:takeJob(id), 'job taken')
  T.eq(io.writes, writes + 1, 'taking a job saves at once')
  T.eq(c:view().saveFeedback, 'Saved automatically after your new job.', 'and says so')
  T.eq(newest(io).load.good, 'food', 'the job is in the save')
  F.drive(c, a, stClair)
  T.check(c:deliver(), 'delivered')
  T.check(not c:view().flash.text:find('Save to keep'), 'no reminder to press Save')
  T.eq(io.writes, writes + 2, 'the delivery saves at once')
  T.eq(c:view().saveFeedback, 'Saved automatically after your delivery.', 'and says so')
  T.eq(newest(io).progression.jobsDone, 1, 'the delivery is in the save')
  T.eq(newest(io).load, nil, 'and the job is gone from it')
  T.eq(c:view().unsavedBalance, 0, 'the pay is kept')
  F.advance(c, 10)
  T.eq(io.writes, writes + 2, 'only once')
  -- When it can't save then (a relocation booked, say), it waits until it can, at the next stop.
  c.booking = { id = 'x', name = 'X', region = 'Y', fee = 0 }
  T.check(not c:saveNowOrSoon('your delivery'), 'not saved while a relocation is booked')
  T.eq(io.writes, writes + 2, 'nothing written')
  c.booking = nil
  a.pose = location.destination(a.pose, 0, 50); c:tick(1)
  a.pose = location.destination(a.pose, 0, 50); c:tick(1)
  F.advance(c, Core.AUTOSAVE_SECONDS - 0.5)
  T.eq(io.writes, writes + 2, 'waits until stopped for a few seconds')
  F.advance(c, 2)
  T.eq(io.writes, writes + 3, 'saved itself once stopped')
  T.eq(c:view().saveFeedback, 'Saved automatically after your delivery.', 'named after what was done')
  -- A relocation booking puts it off, as it does Save.
  c:autoSaveSoon('buying parts'); c.booking = { id = 'x', name = 'X', region = 'Y', fee = 0 }
  F.advance(c, 10); T.eq(io.writes, writes + 3, 'not while a relocation is booked')
  c.booking = nil; F.advance(c, Core.AUTOSAVE_SECONDS + 0.5)
  T.eq(io.writes, writes + 4, 'saved once the booking is gone')
  T.eq(c:view().saveFeedback, 'Saved automatically after buying parts.', 'named after what was done')
end

-- Timed save: every five minutes with something new to keep, the game saves itself at the next stop, never while
-- driving, a relocation is booked or a dangerous contract teleport is loading. Parked and idle, it writes nothing.
do
  local c, io, a = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  T.check(c:manualSave(), 'saved by hand first')
  local writes = io.writes
  F.advance(c, Core.TIMED_SAVE_SECONDS + 30)
  T.eq(io.writes, writes, 'parked with nothing new: no save')
  -- Drive for longer than five minutes: nothing is written on the move.
  for _ = 1, Core.TIMED_SAVE_SECONDS + 20 do
    a.pose = location.destination(a.pose, 90, 20); c:tick(1)
  end
  T.check(c.autoSave and c.autoSave.timed, 'a timed save is waiting')
  T.eq(io.writes, writes, 'not saved while driving')
  F.advance(c, Core.AUTOSAVE_SECONDS + 2)
  T.eq(io.writes, writes + 1, 'saved at the stop')
  T.eq(c:view().saveFeedback, 'Saved automatically.', 'and says so')
  T.eq(c:view().unsavedDistanceKm, 0, 'the distance is kept')
  T.near(c.profile.resume.latitude, a.pose.latitude, 1e-6, 'where the car stopped')
  -- A relocation booked holds it off, as it does Save.
  for _ = 1, 10 do a.pose = location.destination(a.pose, 90, 20); c:tick(1) end
  c.booking = { id = 'x', name = 'X', region = 'Y', fee = 0 }
  F.advance(c, Core.TIMED_SAVE_SECONDS + 10)
  T.eq(io.writes, writes + 1, 'not while a relocation is booked')
  c.booking = nil
  -- So does a dangerous contract teleport still loading.
  c.contractTeleportAt = c.clock
  F.advance(c, Core.AUTOSAVE_SECONDS + 2)
  T.eq(io.writes, writes + 1, 'not while a contract teleport loads')
  c.contractTeleportAt = nil
  F.advance(c, Core.AUTOSAVE_SECONDS + 2)
  T.eq(io.writes, writes + 2, 'saved once it is clear')
  -- A save made any other way starts the five minutes again.
  for _ = 1, 10 do a.pose = location.destination(a.pose, 90, 20); c:tick(1) end
  F.advance(c, Core.TIMED_SAVE_SECONDS - 60)
  T.check(c:manualSave(), 'saved by hand')
  F.advance(c, 120)
  T.eq(io.writes, writes + 3, 'no timed save straight after')
end

-- The Nearby list shows which way each town is, and its GPS button routes there.
do
  local c, _, a = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  local v = c:view()
  T.check(v.gpsAllowed, 'GPS offered')
  T.eq(v.nearbyMe, nil, 'in a town the jobs map has the player, not Nearby')
  local away = location.destination(a.pose, 0, 20000)
  a.pose.latitude, a.pose.longitude = away.latitude, away.longitude
  c:tick(1); c:tick(1)
  local out = c:view()
  T.check(out.town == nil and #out.nearbyRows > 0, 'out of town, Nearby lists places')
  T.near(out.nearbyMe.latitude, away.latitude, 1e-6, 'and gives the player for its map')
  a.pose = F.copy(F.PENRITH); c:tick(1); c:tick(1)
  v = c:view()
  for _, p in ipairs(v.nearbyRows) do
    local bearing = location.bearing(a.pose, places.get(p.id))
    T.eq(p.direction, location.compassPoint(bearing), p.name .. ' has its direction')
    T.eq(p.letters, location.compassLetters(bearing), p.name .. ' and its letters')
  end
  T.eq(location.compassLetters(0), 'N', 'north is N'); T.eq(location.compassLetters(135), 'SE', '135 degrees is SE')
  T.eq(location.compassLetters(350), 'N', '350 degrees is N'); T.eq(location.compassLetters(0 / 0), nil, 'no bearing, no letters')
  local town = v.nearbyRows[2]
  T.check(c:gpsToTown(town.id), 'GPS set')
  T.eq(a.gps[#a.gps].name, town.name, 'to that town'); T.near(a.gps[#a.gps].latitude, places.get(town.id).latitude, 1e-9, 'at its middle')
  v = c:view()
  T.eq(v.gpsFeedback, 'The GPS is set to ' .. town.name .. '.', 'and says so')
  T.check(v.nearbyRows[2].gps and not v.nearbyRows[1].gps, 'its button is marked')
  T.check(not c:gpsToTown('nowhere'), 'an unknown town is refused')
  a.gpsMissing = true
  T.check(not c:gpsToTown(town.id), 'no GPS in Earth')
  T.check(c:view().gpsFeedback:find('Paste') ~= nil, 'told to paste the coordinates instead')
  T.check(not c:view().nearbyRows[2].gps, 'nothing marked')
  -- Taking a job sets the GPS to its drop-off, which is then the town marked.
  a.gpsMissing = nil
  local id = F.offer(c, stClair, 'food')
  T.check(c:takeJob(id), 'job taken')
  v = c:view()
  T.eq(v.gpsFeedback, nil, 'the old GPS message is gone')
  for _, p in ipairs(v.nearbyRows) do T.eq(p.gps, p.id == stClair.id or nil, p.name .. ' marked only if it is the drop-off') end
end

-- A town job's GPS button routes to its drop-off before the job is taken.
do
  local c, _, a = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  local id = F.offer(c, stClair, 'food')
  local job
  for _, j in ipairs(c:view().town.jobs) do if j.id == id then job = j end end
  T.eq(job.toId, stClair.id, 'the job names its drop-off town'); T.eq(job.gps, nil, 'its GPS is not set yet')
  T.check(c:gpsToTown(job.toId), 'GPS set from the job')
  T.eq(a.gps[#a.gps].name, 'St Clair', 'to the drop-off'); T.eq(c.load, nil, 'without taking the job')
  local v = c:view()
  for _, j in ipairs(v.town.jobs) do
    if j.drop or j.contract then T.eq(j.gps, nil, j.id .. ': no GPS mark on a drop or contract')
    else T.eq(j.gps, j.toId == stClair.id or nil, j.id .. ' marked only if it goes to St Clair') end
  end
  T.eq(v.gpsFeedback, 'The GPS is set to St Clair.', 'and says so')
  -- A dangerous contract's GPS goes to the start of its road; an off-road drop has none.
  -- Contracts are off for now, so one is put on the board here.
  local cj = jobs.contractJob(penrith, 0)
  local board = c.board
  c.board = function(self, place) local list = board(self, place); list[#list + 1] = F.copy(cj); return list end
  v = c:view()
  local contract
  for _, j in ipairs(v.town.jobs) do if j.contract then contract = j end end
  T.check(contract ~= nil and contract.contract.id ~= nil, 'the board names the contract')
  local section = contracts.get(contract.contract.id)
  T.check(c:gpsToContract(section.id), 'GPS set to the contract')
  T.near(a.gps[#a.gps].latitude, section.start.latitude, 1e-9, 'at the start of its road')
  T.eq(a.gps[#a.gps].name, section.name .. ' start', 'named after it')
  v = c:view()
  for _, j in ipairs(v.town.jobs) do T.eq(j.gps, j.contract and not j.contract.special and true or nil, j.id .. ': only the contract is marked now') end
  T.check(v.gpsFeedback:find(section.name) ~= nil, 'the message names the road')
  T.eq(c.load, nil, 'nothing taken'); T.check(not c:gpsToContract('nowhere'), 'an unknown contract is refused')
end

-- Jobs need the car stopped in a town, fit the car, and must be driven.
do
  local c, _, a = F.controller()
  c:tick(0.1)
  local id = F.offer(c, stClair, 'food')
  T.check(not c:takeJob(id), 'not before the car has stopped')
  c:tick(0.6); c:tick(0.6)
  T.check(not c:takeJob('food_nowhere'), 'not a job that is not on the board')
  local bricks = F.offer(c, stClair, 'bricks')
  T.check(not c:takeJob(bricks), 'bricks do not fit the boot')
  T.check(c:view().tradeFeedback:find('3 slots'), 'told how much room bricks need')
  T.check(not c:view().town.jobs[1].allowed, 'the board greys it out')
  T.check(c:takeJob(id), 'food fits the boot'); T.eq(c.load.units, 1, 'one unit of food')
  -- A short hop (under 2 km) keeps the job but is not driving.
  a.pose = location.destination(F.PENRITH, 90, 1500); c:tick(0.1)
  T.check(c.load ~= nil, 'short hop keeps the job'); T.eq(c.load.drivenKm, 0, 'and does not count')
  local balance = c:view().balance
  c.load.drivenKm = 1; a.pose = F.copy(stClair); c:tick(0.1); c:tick(0.6); c:tick(0.6)
  T.check(c.load == nil, 'a long teleport cancels the job')
  T.eq(c:view().balance, balance - jobs.ABANDON_FEE, 'for the abandon fee')
  T.eq(c:view().flash.kind, 'cancelled', 'player told the job was lost')
  T.check(c:view().stranded ~= nil, 'an unbooked teleport strands the player')
  T.check(c:tradeProblem(c:here()):find('without paying for a relocation'), 'and stops jobs')
  -- Teleporting back to where they left from frees them.
  a.pose = location.destination(F.PENRITH, 90, 1500); c:tick(0.1)
  T.eq(c.stranded, nil, 'back where they left from'); T.eq(c:view().flash.title, 'BACK ON THE ROAD', 'told so')
  a.pose = F.copy(stClair); c.stranded = nil; c.odometer:reset(); c.lastDriven = nil; c:tick(0.1); c:tick(0.6); c:tick(0.6)
  -- A job not driven far enough does not deliver.
  local back = F.offer(c, penrith, 'parts')
  T.check(c:takeJob(back), 'job to Penrith'); a.pose = F.copy(F.PENRITH); c.odometer:reset(); c.lastDriven = nil
  c:tick(0.1); c:tick(0.6); c:tick(0.6); c.load.drivenKm = 2
  T.check(not c:deliver(), 'not driven far enough'); T.check(c:view().town.delivery.problem:find('Drive it here'), 'told to drive')
  c.load.drivenKm = 9; T.check(c:deliver(), 'delivers once driven')
  -- Abandoning asks first, then costs $1,000, or all the money when there is less.
  c:takeJob(F.offer(c, stClair, 'parts'))
  balance = c:view().balance
  T.check(not c:abandonJob(), 'abandon asks first'); T.check(c:view().abandonArmed, 'armed')
  T.check(c:abandonJob(), 'abandoned'); T.eq(c.load, nil, 'job gone')
  T.eq(c:view().balance, balance - 1000, 'it cost $1,000')
  c:takeJob(F.offer(c, stClair, 'parts')); c.profile.progression.balance = 400
  c:abandonJob(); T.check(c:abandonJob(), 'abandoned with little money'); T.eq(c:view().balance, 0, 'took what there was')
end

-- Rough driving damages the car, never the cargo: a delivery pays in full.
do
  local c, _, a, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c:takeJob(F.offer(c, stClair, 'parts'))
  local pay = c.load.pay
  g.damage = 600; c:tick(0.1); g.damage = 5000; c:tick(0.1)
  F.drive(c, a, stClair)
  T.eq(c:view().town.delivery.pay, pay, 'paid in full after damage')
  T.eq(c:view().insurance, nil, 'no insurance for a dent')
  T.check(c:deliver(), 'delivered')
end

-- Saves keep the job; an unknown good is dropped; cargo bought before the job board is refunded.
do
  local c, io = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c:takeJob(F.offer(c, stClair, 'food'))
  T.check(c:manualSave(), 'saved with a job'); T.eq(newest(io).load.good, 'food', 'job saved'); T.check(newest(io).load.pay > 0, 'with its pay')
  local r = F.controller({ io = io })
  T.eq(r.load.good, 'food', 'job restored'); T.eq(r.load.to, stClair.id, 'with its drop-off'); T.eq(r.load.pay, c.load.pay, 'and its pay')
  newest(io).load.good = 'unobtainium'
  r = F.controller({ io = io })
  T.eq(r.load, nil, 'unknown good dropped')
  local bad = F.copy(io.files[A]); bad.load = { good = 'food', slots = 0, pay = 1, from = 'x' }
  T.eq(P.validate(bad), nil, 'a job with no slots is refused')
  bad.load = { good = 'food', slots = 1, from = 'x' }
  T.eq(P.validate(bad), nil, 'a job with no pay is refused')
  bad.load = { good = 'food', slots = 1, paid = 1, from = 'x', condition = 0.4 }
  T.check(P.validate(bad) ~= nil, 'an old save with a cargo condition still loads')
  T.eq(P.validate(bad).load.condition, nil, 'and the condition is dropped')
  -- An old save with bought cargo on board: the cargo is taken off and its money given back.
  local old = F.copy(io.files[A])
  old.load = { good = 'food', slots = 2, kg = 16, paid = 120, from = penrith.id, to = stClair.id, drivenKm = 1 }
  old.progression.balance = 500
  local o = F.controller({ io = F.io({ [F.CONFIG] = F.config(), [A] = old }) })
  T.eq(o.load, nil, 'the bought cargo is taken off')
  T.eq(o:view().balance, 620, 'its money is refunded'); T.eq(o:view().unsavedBalance, 120, 'and Save keeps it')
  local oa = F.adapter(F.copy(old.resume)); o.adapter = oa; o:tick(0.1)
  T.check(o:view().flash.text:find('refunded', 1, true), 'the player is told')
end

-- What a claim costs: a share of the repair growing to 25% at $300,000, at least $1,000, at most the repair.
do
  T.eq(workshop.claimFee(60000, 5000, 1000), 1000, 'starting out: $1,000')
  T.eq(workshop.claimFee(60000, 60000, 1000), 3000, '$60,000 pays 5%')
  T.eq(workshop.claimFee(60000, 150000, 1000), 7500, '$150,000 pays 12.5%')
  T.eq(workshop.claimFee(60000, 300000, 1000), 15000, '$300,000 pays a quarter')
  T.eq(workshop.claimFee(60000, 2000000, 1000), 15000, 'and never more')
  T.eq(workshop.claimFee(600, 0, 1000), 600, 'never more than a cheap repair')
  T.eq(workshop.claimFee(20000, 0, 4000), 4000, "a beacon's higher minimum")
  T.eq(workshop.claimFee(0, 0, 1000), 1000, 'unknown repair: the minimum')
end

-- Insurance after a serious crash: the car back on the road and fixed for $1,000, the job lost.
do
  local c, io, a, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c:takeJob(F.offer(c, stClair, 'food'))
  g.damage = 14000; c:tick(0.1)
  T.eq(c:view().insurance, nil, 'not for a moderate crash')
  T.check(not c:claimInsurance(), 'refused')
  g.damage = 20000; c:tick(0.1)
  local ins = c:view().insurance
  T.check(ins ~= nil and ins.allowed, 'offered after a serious crash'); T.eq(ins.fee, math.min(1000, ins.repair), 'for $1,000 when starting out')
  T.eq(ins.topWealth, 300000, 'says where the cover stops shrinking'); T.eq(ins.topPercent, 25, 'at 25%')
  T.check(ins.loseJob, 'the job would be lost'); T.check(ins.repair > 0, 'the repair is shown to compare')
  local balance = c:view().balance
  T.check(not c:claimInsurance(), 'asks first'); T.check(c:view().insurance.armed, 'armed')
  T.check(c:claimInsurance(), 'claimed'); T.eq(g.roadTrips, 1, 'the car is sent back to the road')
  T.check(c:view().insurance.pending, 'towing'); T.eq(g.repairs, 0, 'fixed once it lands')
  -- The move back to the road is a jump, but not a teleport.
  a.pose = location.destination(F.PENRITH, 0, 3000); c:tick(0.5); c:tick(0.5); c:tick(0.6)
  T.eq(g.repairs, 1, 'fixed'); T.eq(c.stranded, nil, 'not stranded')
  T.eq(c:view().balance, balance - ins.fee, 'charged the claim'); T.eq(c.load, nil, 'the job is lost')
  T.eq(c:view().flash.title, 'INSURANCE CLAIMED', 'told so')
  c:vehicleSpawned(); c:tick(0.1); c:tick(0.1)
  T.eq(c:view().insurance, nil, 'no more offer once fixed')
  -- Where the game cannot find a road the car is fixed where it is, and a short balance is all taken.
  g.noRoad = true; g.damage = 40000; c.profile.progression.balance = 300; c:tick(0.1)
  c:claimInsurance(); T.check(c:claimInsurance(), 'claimed again')
  T.eq(g.repairs, 2, 'fixed straight away'); T.eq(c:view().balance, 0, 'took what there was')
  local owed = c:insuranceOwed()
  T.check(owed > 0, 'the rest is owed, not forgiven'); T.eq(c:view().insuranceDebt.owed, owed, 'shown on the HUD')
  T.check(c:view().flash.text:find('short', 1, true) ~= nil, 'told so')
  T.check(c:view().garageLocked:find('insurance debt', 1, true), 'parts and cars are off until it is paid')
  T.check(not c:view().insuranceDebt.payAllowed, 'cannot pay it off yet'); T.check(not c:payInsurance(), 'refused')
  -- The normal repair keeps the job.
  c:vehicleSpawned(); c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = 50000
  a.pose = F.copy(F.PENRITH); c.odometer:reset(); c.lastDriven = nil; c:tick(0.1); c:tick(0.6); c:tick(0.6)
  T.check(c:takeJob(F.offer(c, stClair, 'food')), 'a new job')
  g.damage = 30000; c:tick(0.1)
  c:requestRepairQuote(); T.check(c:repairVehicle(), 'repaired instead'); T.check(c.load ~= nil, 'the job is kept')
  -- Half of a delivery's pay goes to the debt.
  c.profile.progression.insuranceOwed = 1000000
  local before = c:view().balance
  local pay = c.load.pay
  F.drive(c, a, stClair); T.check(c:deliver(), 'delivered')
  local took = math.floor(pay * 0.5)
  T.eq(c:view().balance, before + pay - took, 'half the pay kept'); T.eq(c:insuranceOwed(), 1000000 - took, 'half paid off the debt')
  T.check(c:view().flash.text:find('insurance debt', 1, true) ~= nil, 'the delivery says so')
  -- It is kept by Save, and can be paid off in one go.
  c.profile.progression.insuranceOwed = 2000
  c.lastSample.valid = true; T.check(c:manualSave(), 'saved')
  local r = F.controller({ io = io }); T.eq(r:insuranceOwed(), 2000, 'still owed after a reload')
  c.profile.progression.balance = 2500
  T.check(c:view().insuranceDebt.payAllowed, 'can pay it off'); T.check(c:payInsurance(), 'paid off')
  T.eq(c:view().balance, 500, '$2,000 taken'); T.eq(c:view().insuranceDebt, nil, 'nothing owed'); T.eq(c:view().garageLocked, nil, 'garage open again')
  -- A small debt is cleared by one delivery, and only what is owed is taken.
  c.profile.progression.insuranceOwed = 10
  T.eq(c:payDebtFrom(1000), ' $10 went to your insurance debt, which is now paid off.', 'paid off'); T.eq(c:insuranceOwed(), 0, 'cleared')
end

-- Tow: get out, walk to within 50 m of the car and have it brought to you for $500. It keeps the
-- job and fixes nothing: damage the game resets on the way stays owed. Short of $500, the fee is
-- owed, and parts and cars cannot be bought until it is paid. Towing is free for now, so the fee is
-- set here to test it.
do
  local W = require('earthFreight/workshop')
  W.TOW_FEE = 500
  local c, io, a, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  T.check(c:takeJob(F.offer(c, stClair, 'food')), 'a job')
  g.damage = 8000; c:tick(0.1)
  local tow = c:view().tow
  T.check(tow ~= nil and not tow.onFoot, 'the Tow card shows in the car'); T.eq(tow.fee, 500, 'for $500'); T.eq(tow.range, 50, 'within 50 m')
  T.check(not tow.allowed and tow.getOutAllowed, 'get out first')
  T.check(not c:towHere(), 'not from inside the car'); T.eq(c:view().repairFeedback, 'Get out of your car first.', 'told so')
  -- Getting out spawns the unicycle: it is not a car being bought, and nothing about the car changes.
  T.check(c:getOut(), 'out'); g.vehicleId, a.vehicle = 99, { id = 99, model = 'unicycle' }
  c:vehicleSpawned(99); c:tick(0.1); c:tick(0.1)
  T.check(c:view().onFoot, 'on foot'); T.eq(c.pendingCar, nil, 'the unicycle is not a car to pay for')
  T.eq(g.parked[#g.parked], 1, 'the parked car is kept out of traffic, so it is not respawned elsewhere')
  T.check(c:view().garageLocked ~= nil, 'parts and cars wait until back in the car')
  T.check(not c:view().saveAllowed, 'no saving on foot'); T.check(not c:manualSave(), 'save refused')
  local km = c.profile.progression.totalDistanceKm
  a.pose = location.destination(c.lastSample, 90, 40); for _ = 1, 10 do c:tick(1) end
  T.eq(c.profile.progression.totalDistanceKm, km, 'walking is not driving')
  -- Too far, then close enough.
  g.carAway = 80; c:tick(0.1)
  T.check(not c:view().tow.allowed, 'too far'); T.eq(c:view().tow.distance, 80, 'the distance is shown')
  T.check(not c:towHere(), 'refused'); T.check(c:view().repairFeedback:find('80 m away', 1, true), 'told how far')
  g.carAway = 40; c:tick(0.1)
  T.check(c:view().tow.allowed, 'within 50 m')
  local balance = c:view().balance
  T.check(not c:towHere(), 'asks first'); T.check(c:view().tow.armed, 'armed')
  -- The car was 1 in the fixture; the tow puts the player back in it, and the game resets it.
  g.vehicleId, g.towResets = 1, true
  c.maydayRun = { round = 1, edge = 'e', at = c.clock }
  T.check(c:towHere(), 'towed'); a.vehicle = { id = 1, model = 'pickup' }
  c:vehicleReset(1); c:tick(0.1); c:tick(0.1)
  T.check(c.maydayRun ~= nil, 'a tow of a few metres keeps a Mayday Rescue run going'); c.maydayRun = nil
  -- A Mayday Rescue call that ends mid-run (it moved on, or someone else won) says so instead of vanishing.
  local flashBefore = c.flash
  c.maydayRun = { round = 65, edge = 'n', at = c.clock }
  c.mayday = { round = 66, state = 'open', spot = { name = 'Cheaha Mountain' } }
  c:maydayCallEnded({ round = 65, state = 'open', spot = { name = 'Elelim' } })
  T.eq(c.maydayRun, nil, 'the run is over when the call moves on')
  T.eq(c:view().flash.title, 'MAYDAY RUN OVER', 'told the run is over')
  T.check(c:view().flash.text:find('Nobody reached the scene near Elelim in time', 1, true), 'told the call moved on')
  c.maydayRun = { round = 66, edge = 's', at = c.clock }
  c.mayday = { round = 66, state = 'won', winner = 'Psygo', spot = { name = 'Cheaha Mountain' } }
  c:maydayCallEnded({ round = 66, state = 'open', spot = { name = 'Cheaha Mountain' } })
  T.check(c:view().flash.text:find('Psygo reached the scene near Cheaha Mountain first', 1, true), 'told who won')
  c.mayday, c.maydayFeedback, c.flash = nil, nil, flashBefore
  T.eq(g.tows, 1, 'brought over'); T.eq(c:view().balance, balance - 500, 'charged $500')
  T.check(c.load ~= nil, 'the job is kept'); T.eq(c.owedDamage, 8000, 'the damage is still owed')
  T.eq(c:view().flash.title, 'REPAIR STILL OWED', 'told so'); T.check(c:view().flash.text:find('Towing', 1, true), 'by the tow')
  T.check(not c:view().onFoot, 'back in the car'); T.eq(c.pendingCar, nil, 'no car bill'); T.eq(c:view().garageLocked, nil, 'garage open')
  local parked = #g.parked; c:tick(0.1); T.eq(#g.parked, parked, 'not held while in it'); T.check(g.unparked > 0, 'given back to traffic')
  -- Short of $500: the tow still works, and the fee is owed.
  c.profile.progression.balance = 300
  c:getOut(); g.vehicleId, a.vehicle, g.carAway = 99, { id = 99, model = 'unicycle' }, 10; c:tick(0.1)
  T.check(c:view().tow.short, 'short of the fee')
  c:towHere(); g.vehicleId = 1; T.check(c:towHere(), 'towed anyway'); a.vehicle = { id = 1, model = 'pickup' }; c:tick(0.1)
  T.eq(c:view().balance, 300, 'nothing taken'); T.eq(c:view().tow.owed, 500, '$500 owed')
  T.check(c:view().garageLocked:find('tow fee', 1, true), 'parts and cars are off until it is paid')
  T.check(c:usedCarProblem():find('tow fee', 1, true), 'second-hand cars too')
  T.check(not c:view().tow.payAllowed, 'cannot pay yet'); T.check(not c:payTow(), 'refused')
  -- It is kept by Save and paid back later.
  c.lastSample.valid = true; T.check(c:manualSave(), 'saved')
  local r = F.controller({ io = io }); T.eq(r:towOwed(), 500, 'still owed after a reload')
  c.profile.progression.balance = 900; c:tick(0.1)
  T.check(c:view().tow.payAllowed, 'can pay'); T.check(c:payTow(), 'paid')
  T.eq(c:view().balance, 400, '$500 taken'); T.eq(c:view().tow.owed, nil, 'nothing owed'); T.eq(c:view().garageLocked, nil, 'garage open again')
  -- A tow the game refuses costs nothing.
  c:getOut(); g.vehicleId, a.vehicle, g.towFails = 99, { id = 99, model = 'unicycle' }, true; c:tick(0.1)
  c:towHere(); T.check(not c:towHere(), 'refused'); T.eq(c:view().balance, 400, 'not charged'); T.eq(c:towOwed(), 0, 'nothing owed')
  W.TOW_FEE = 0
end

-- Towing is free for now: nothing is charged or owed, and a fee owed from before is let off.
do
  local c, io, a, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.towOwed = 500
  T.eq(c:view().tow.fee, 0, 'free'); T.eq(c:view().tow.owed, nil, 'the old fee is let off'); T.eq(c:view().garageLocked, nil, 'garage open')
  c.profile.progression.balance = 0
  c:getOut(); g.vehicleId, a.vehicle, g.carAway = 99, { id = 99, model = 'unicycle' }, 10; c:tick(0.1)
  T.check(c:view().tow.allowed, 'towing with no money')
  c:towHere(); g.vehicleId = 1; T.check(c:towHere(), 'towed'); a.vehicle = { id = 1, model = 'pickup' }; c:tick(0.1)
  T.eq(c:view().balance, 0, 'nothing taken'); T.eq(c:towOwed(), 0, 'nothing owed')
  T.check(c:view().flash.text:find('free', 1, true), 'told it was free')
end

-- Insert, or the game's recovery, puts the car back as new: the repair it needed is still owed,
-- a serious crash still offers insurance, and the fuel and the load's weight are put back.
do
  local c, io, a, g, cargo, f = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  T.check(c:takeJob(F.offer(c, stClair, 'food')), 'a job')
  c:fuelReading(1, 12, 50)
  g.damage = 30000; c:tick(0.1)
  local owed = c:view().insurance.repair
  T.check(owed > 0, 'a serious crash')
  local weights = #cargo.weights
  c:vehicleReset(1); g.damage = 0; c:tick(0.1); c:tick(0.1)
  T.eq(c.owedDamage, 30000, 'the damage is still owed')
  T.eq(c:view().repairOwed, owed, 'shown as repair still owed')
  T.eq(c:view().flash.title, 'REPAIR STILL OWED', 'told so')
  T.check(c:view().insurance ~= nil, 'insurance still offered'); T.eq(c:view().insurance.repair, owed, 'for the same repair')
  T.near(f.sets[#f.sets].litres, 12, 1e-9, 'the fuel it had is put back')
  T.eq(#cargo.weights, weights + 1, 'the load weight is put back on')
  -- A second crash and reset adds to it; a repair pays the lot.
  g.damage = 1000; c:tick(0.1); c:vehicleReset(1); g.damage = 0; c:tick(0.1)
  T.eq(c.owedDamage, 31000, 'both crashes owed')
  c.profile.progression.balance = 100000; c:requestRepairQuote()
  T.eq(c.quote.cost, require('earthFreight/pricing').repairCost(31000, c:carValueOf(1)), 'the quote covers both')
  T.check(c:repairVehicle(), 'repaired'); T.eq(c.owedDamage, 0, 'nothing owed')
  c:vehicleSpawned(); c:tick(0.1); c:tick(0.1)
  T.eq(c.owedDamage, 0, 'our own respawn is not a reset')
  -- A reset with no damage owes nothing; one saved keeps it.
  c:vehicleReset(1); c:tick(0.1); T.eq(c.owedDamage, 0, 'nothing to owe')
  g.damage = 4000; c:tick(0.1); g.damage = 0; c:tick(0.1)
  T.check(c:manualSave(), 'saved'); T.eq(newest(io).vehicle.damage, 4000, 'saved as owed')
  -- The game reloading the car with the same parts mends it too; the repair is still owed.
  g.damage = 2000; c:tick(0.1); g.damage = 0; c:vehicleSpawned(); c:tick(0.1); c:tick(0.1)
  T.eq(c.owedDamage, 6000, 'a reload is not a free repair')
  -- So does undoing part changes in the parts menu.
  c:abandonJob(); c:addMoney(10000)
  g.damage = 1000; c:tick(0.1); g:fit('turbo', 'pickup_turbo'); c:vehicleSpawned(); c:tick(0.1)
  T.eq(c.pendingParts.damage, 7000, 'the bill holds the repair')
  g.damage = 500; c:tick(0.1); c:vehicleReset(1); g.damage = 0; c:tick(0.1)
  g:fit('turbo', nil); c:vehicleSpawned(); c:tick(0.1)
  T.eq(c.pendingParts, nil, 'changes undone'); T.eq(c.owedDamage, 7500, 'the repair and the later crash are still owed')
  -- Paying a parts bill pays the repair in it, not a crash reset since.
  g:fit('turbo', 'pickup_turbo'); c:vehicleSpawned(); c:tick(0.1)
  g.damage = 800; c:tick(0.1); c:vehicleReset(1); g.damage = 0; c:tick(0.1)
  T.check(c:buyParts(), 'parts paid'); T.eq(c.owedDamage, 800, 'the later crash is still owed')
end

-- The car drops onto its springs after a part change, a reset or a new load, and a heavy part can
-- bend a little on the way down: what it picks up settling is not damage, only what comes after.
do
  local c, io, a, g = F.controller({ settle = true })
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  F.advance(c, 5)
  c:addMoney(10000)
  -- A part change: the car bounces and the game reads damage, even a lot, while it settles.
  g:fit('turbo', 'pickup_turbo'); c:vehicleSpawned(); c:tick(0.1)
  T.check(c.pendingParts ~= nil, 'a parts bill'); T.eq(c.pendingParts.repair, 0, 'nothing to repair on it')
  g.damage = 300; c:tick(0.1); g.damage = 20000; c:tick(0.5)
  T.eq(c.lastDamage.damage, 0, 'settling is not damage'); T.eq(c:view().insurance, nil, 'no insurance offer')
  -- The game may still show the old car's damage just after the respawn: its drop is no reset.
  g.damage = 0; c:tick(0.1); g.damage = 300; c:tick(0.1)
  T.eq(c.owedDamage, 0, 'nothing owed'); T.check(not (c:view().flash and c:view().flash.title == 'REPAIR STILL OWED'), 'no repair warning')
  F.advance(c, 4)
  T.eq(c.lastDamage.damage, 0, 'still none once it has settled'); T.check(c:buyParts(), 'paid'); T.eq(c.owedDamage, 0, 'with no repair owed')
  -- Trying another part, and putting it back, owes nothing either.
  g:fit('turbo', nil); c:vehicleSpawned(); c:tick(0.1); g.damage = 900; c:tick(0.1)
  g:fit('turbo', 'pickup_turbo'); c:vehicleSpawned(); c:tick(0.1); g.damage = 400; F.advance(c, 5)
  T.eq(c.pendingParts, nil, 'back to the paid parts'); T.eq(c.owedDamage, 0, 'nothing owed'); T.eq(c.lastDamage.damage, 0, 'no damage')
  -- A crash after it has settled counts as usual.
  g.damage = 2400; c:tick(0.1)
  T.eq(c.lastDamage.damage, 2000, 'only the crash counts')
  -- A new load: the car sinks and bounces, and keeps the damage it had.
  c:startSettle(true); g.damage = 2700; c:tick(0.1)
  T.eq(c.lastDamage.damage, 2000, 'the crash is kept, the settling is not')
  T.eq(c.owedDamage, 0, 'and it is no reset')
  F.advance(c, 5); g.damage = 3700; c:tick(0.1)
  T.eq(c.lastDamage.damage, 3000, 'later damage counts again')
  -- Insert still owes the damage it clears.
  c:vehicleReset(1); g.damage = 0; c:tick(0.1)
  T.eq(c.owedDamage, 3000, 'a reset is not a free repair')
  g.damage = 500; c:tick(0.1)
  T.eq(c.owedDamage, 3000, 'its settling adds nothing'); T.eq(c.lastDamage.damage, 3000, 'just what is owed')
end

-- Fuel at a petrol station pump: the continent's real price, petrol and diesel apart; the game's
-- own pump prompt is charged too, and what the money does not cover goes back out of the tank.
do
  local c, io, a, g, _, f = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  T.eq(f.shown, 1, 'the game\'s gas stations are turned on once')
  -- Out of town, at a pump.
  a.pose = location.destination(F.PENRITH, 0, 1900); c:tick(0.1)
  f.pump = { brand = 'Ampol', name = 'Ampol Foodary' }
  c:tick(2.1); c:fuelReading(1, 20, 50, 'diesel'); c:tick(0.1)
  local r = c:view().refuel
  T.check(r.atPump, 'at the pump'); T.eq(r.station, 'Ampol', 'the station by its brand')
  T.eq(r.continent, 'Oceania', 'Australia is Oceania'); T.eq(r.fuelType, 'Diesel', 'a diesel car')
  T.eq(r.pricePerLitre, fuel.price('Oceania', 'diesel'), 'the continent\'s diesel price')
  T.check(r.pricePerLitre == fuel.PRICES.Oceania.diesel, 'no town markup at a pump')
  T.check(r.allowed, 'Refuel offered at the pump, out of town'); T.eq(c:view().town, nil, 'no town panel')
  local before = c:view().balance
  T.check(c:refuel(), 'refuel sent at the pump')
  c:fuelSet(1, f.sets[#f.sets].serial, 20, 50, 50)
  T.eq(c:view().balance, before - fuel.cost(30, fuel.PRICES.Oceania.diesel), 'charged the pump price')
  -- The game's own Refuel prompt fills 20 L: charged at the pump price.
  c:tick(2.1); c:fuelReading(1, 30, 50, 'diesel')
  before = c:view().balance
  c:tick(2.1); c:fuelReading(1, 50, 50, 'diesel')
  T.eq(c:view().balance, before - fuel.cost(20, fuel.PRICES.Oceania.diesel), 'the game\'s own pump is charged')
  T.check(c:view().fuelFeedback:find('Filled 20.0 L at Ampol', 1, true), 'told what the pump cost')
  -- Short of money: only what is paid for stays in the tank.
  c:tick(2.1); c:fuelReading(1, 10, 50, 'diesel')
  c.profile.progression.balance = 15
  local sets = #f.sets
  c:tick(2.1); c:fuelReading(1, 50, 50, 'diesel')
  local paid = math.floor(15 / fuel.PRICES.Oceania.diesel)
  T.eq(#f.sets, sets + 1, 'the tank is set back'); T.near(f.sets[#f.sets].litres, 10 + paid, 1e-9, 'to what was paid for')
  T.eq(f.sets[#f.sets].serial, 0, 'setting it back is not a refuel'); T.near(c.fuel.litres, 10 + paid, 1e-9, 'kept as paid for')
  T.check(c:view().balance >= 0, 'never below zero'); T.check(c:view().fuelFeedback:find('the rest went back', 1, true), 'told why')
  -- Away from the pump the tank rising is the game resetting the car (a relocation, a tow,
  -- Insert): not charged, and put back to what it was.
  c.profile.progression.balance = 1000
  f.pump = nil; c:tick(2.1); c:fuelReading(1, 10, 50, 'diesel')
  local setsBefore = #f.sets
  c:tick(2.1); c:fuelReading(1, 50, 50, 'diesel')
  T.eq(c:view().balance, 1000, 'no pump, no charge')
  T.eq(#f.sets, setsBefore + 1, 'a reset\'s free fill is undone'); T.near(f.sets[#f.sets].litres, 10, 1e-9, 'back to 10 L')
  T.eq(f.sets[#f.sets].serial, 0, 'free, not a refuel'); T.near(c.fuel.litres, 10, 1e-9, 'the tank counts as 10 L')
  c:fuelSet(1, 0, 50, 10, 50); T.eq(c:view().balance, 1000, 'putting it back costs nothing')
  -- Burning fuel, or a small wobble in the reading, is left alone.
  c:tick(2.1); c:fuelReading(1, 9.5, 50, 'diesel'); c:tick(2.1); c:fuelReading(1, 10, 50, 'diesel')
  T.eq(#f.sets, setsBefore + 1, 'no set back for a small rise')
  -- Trying out another car: its own full tank is not touched.
  c.pendingCar = { id = 1, fromId = 1 }
  c:tick(2.1); c:fuelReading(1, 50, 50, 'diesel'); T.eq(#f.sets, setsBefore + 1, 'a car on trial keeps its fuel')
  c.pendingCar = nil
  -- Away from pumps and towns Refuel still works, at the roadside price (MadMerick, 18 Nov: 20 times).
  c:tick(2.1); c:fuelReading(1, 9, 50, 'diesel')
  T.eq(c:view().refuel.problem, nil, 'Refuel works at the roadside')
  T.check(c:view().refuel.roadside, 'priced as the roadside'); T.check(c:view().refuel.allowed, 'Refuel offered at the roadside')
  T.check(c:view().refuel.warning:find('Roadside fuel costs 20 times the pump price', 1, true), 'warned it costs 20 times as much')
  T.eq(c:view().refuel.pricePerLitre, fuel.price(c:fuelPrice().continent, 'diesel', 'roadside'), 'the roadside price')
end

-- In game the car can answer a Refuel before its tanks show the new level (MadMerick, 15 Nov: "Refuelled
-- 0.0 L for $0", then the tank went back down). The next reading that shows the fuel charges it, and
-- the free-fill check does not take it back out.
do
  local c, io, a, g, _, f = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c:fuelReading(1, 10, 100); c:tick(0.1)
  local quote = c:view().town.refuel
  T.check(c:view().town.refuelAllowed, 'town Refuel offered')
  local before, price = c:view().balance, fuel.price('Oceania', 'gasoline', true)
  T.check(c:refuel(), 'refuel sent'); local set = f.sets[#f.sets]
  T.near(set.litres, 10 + quote.litres, 1e-9, 'asked for the quoted litres')
  c:fuelSet(1, set.serial, 10, 10, 100)
  T.eq(c:view().balance, before, 'nothing charged while the tanks still read the old level')
  T.eq(c:view().fuelFeedback, 'Refuelling...', 'still refuelling'); T.check(not c:refuel(), 'not twice')
  local sets = #f.sets
  c:tick(2.1); c:fuelReading(1, 10 + quote.litres, 100)
  T.eq(#f.sets, sets, 'the new fuel is not taken back out')
  T.eq(c:view().balance, before - fuel.cost(quote.litres, price), 'charged once the reading shows it')
  T.check(c:view().fuelFeedback:find(string.format('Refuelled %.1f L', quote.litres), 1, true), 'told what went in')
  T.near(c.fuel.litres, 10 + quote.litres, 1e-9, 'the tank keeps it')
  c:tick(2.1); c:fuelReading(1, 10 + quote.litres, 100)
  T.eq(c:view().balance, before - fuel.cost(quote.litres, price), 'charged only once')
  -- A Refuel the tanks never show gives up, uncharged.
  c:fuelReading(1, 20, 100); before = c:view().balance
  T.check(c:refuel(), 'sent again'); c:fuelSet(1, f.sets[#f.sets].serial, 20, 20, 100)
  for _ = 1, 6 do c:tick(2.1); c:fuelReading(1, 20, 100) end
  T.eq(c:view().balance, before, 'not charged'); T.check(c:view().fuelFeedback:find('did not go through', 1, true), 'told it failed')
end

-- Prices: one per continent, from the country; the rest of the world pays the average.
do
  T.eq(fuel.continent('Germany'), 'Europe', 'Germany is Europe'); T.eq(fuel.continent('Mexico'), 'North America', 'Mexico is North America')
  T.eq(fuel.continent('Saudi Arabia'), 'Asia', 'the Middle East is Asia'); T.eq(fuel.continent('Death Road'), 'South America', 'Death Road is in Bolivia')
  T.eq(fuel.continent('Antarctica'), nil, 'Antarctica has no roads')
  T.eq(fuel.price(nil, 'diesel'), fuel.WORLD.diesel, 'world average elsewhere')
  T.eq(fuel.TOWN_PRICE_TIMES, 5, 'towns cost 5 times the pump price')
  T.eq(fuel.ROADSIDE_PRICE_TIMES, 20, 'the roadside costs 20 times the pump price')
  T.eq(fuel.price('Europe', 'diesel', 'roadside'), math.floor(fuel.PRICES.Europe.diesel * 2000 + 0.5) / 100, 'roadside 20 times as much')
  T.eq(fuel.price('Europe', 'diesel', 'town'), fuel.price('Europe', 'diesel', true), 'town by name or flag')
  T.eq(fuel.price('Europe', 'diesel', 'pump'), fuel.price('Europe', 'diesel'), 'pump by name or nothing')
  T.eq(fuel.price('Europe', 'gasoline', true), math.floor(fuel.PRICES.Europe.gasoline * 500 + 0.5) / 100, 'towns cost 5 times as much')
  local was = fuel.PRICE_PERCENT; fuel.PRICE_PERCENT = 50
  T.eq(fuel.price('Europe', 'diesel'), math.floor(fuel.PRICES.Europe.diesel * 50 + 0.5) / 100, 'one setting scales every price')
  fuel.PRICE_PERCENT = was
  -- Every country in the place list has a continent.
  local missing = {}
  for _, p in ipairs(places.list) do
    if p.region and p.region ~= 'Antarctica' and not fuel.continent(p.region) then missing[p.region] = true end
  end
  T.eq(next(missing), nil, 'every country has a continent')
end

-- Fuel: read from the car, Refuel fills it in a town, charged for what went in.
do
  local c, io, a, g, _, f = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  T.check(f.reads > 0, 'the car is asked for its fuel')
  T.check(not c:view().town.refuelAllowed, 'no Refuel without a reading')
  c:fuelReading(1, 20, 50); c:tick(0.1)
  local quote = c:view().town.refuel
  T.near(quote.litres, 30, 1e-9, 'fills the tank'); T.eq(quote.cost, fuel.cost(30, fuel.price('Oceania', 'gasoline', true)), 'priced per litre at the town price')
  T.check(c:view().town.refuelAllowed, 'Refuel offered in town')
  T.check(c:view().refuel.warning:find('5 times the pump price', 1, true), 'warned to use a pump instead')
  T.check(not c:view().refuel.atPump, 'not at a pump')
  T.check(c:refuel(), 'refuel sent'); T.near(f.sets[1].litres, 50, 1e-9, 'tank set to full')
  T.check(not c:refuel(), 'one refuel at a time'); T.eq(c:view().fuelFeedback, 'Refuelling...', 'told on the Garage tab')
  local before = c:view().balance
  c:fuelSet(1, f.sets[1].serial, 20, 50, 50)
  T.eq(c:view().balance, before - fuel.cost(30, fuel.price('Oceania', 'gasoline', true)), 'charged for 30 L')
  T.check(c:view().fuelFeedback:find('Refuelled 30.0 L'), 'told what it cost'); T.eq(c:view().tradeFeedback, nil, 'not on the Town tab')
  T.check(c:view().town.refuel.full, 'tank now full'); T.check(not c:view().town.refuelAllowed, 'nothing to fill')
  c:fuelSet(1, f.sets[1].serial, 20, 50, 50); T.eq(c:view().balance, before - fuel.cost(30, fuel.price('Oceania', 'gasoline', true)), 'a repeated answer is not charged twice')
  -- Short of money: fills as far as it goes.
  c.profile.progression.balance = 50; c:fuelReading(1, 12, 50)
  T.near(c:view().town.refuel.litres, math.floor(50 / fuel.price('Oceania', 'gasoline', true)), 1e-9, 'only what the money buys')
  -- Away from a town Refuel still works, at 20 times the pump price, and must be stopped.
  c.profile.progression.balance = 10000
  a.pose = location.destination(F.PENRITH, 0, 1900); c:tick(0.1); c:tick(0.6); c:tick(0.6)
  T.eq(c:view().town, nil, 'no town panel out of town')
  local roadside = fuel.price('Oceania', 'gasoline', 'roadside')
  T.eq(roadside, math.floor(fuel.PRICES.Oceania.gasoline * 2000 + 0.5) / 100, '20 times the pump price')
  c:fuelReading(1, 40, 50); T.eq(c:view().refuel.pricePerLitre, roadside, 'priced at the roadside')
  local wanted = 50 - c.fuel.litres
  T.eq(c:view().refuel.cost, fuel.cost(wanted, roadside), 'quoted at the roadside price')
  local balance = c:view().balance
  T.check(c:refuel(), 'refuel out of town'); c:fuelSet(1, f.sets[#f.sets].serial, 50 - wanted, 50, 50)
  T.eq(c:view().balance, balance - fuel.cost(wanted, roadside), 'charged the roadside price')
  T.check(c:view().fuelFeedback:find('A petrol station pump would have cost ' .. require('earthFreight/pricing').dollars(fuel.cost(wanted, roadside / 20)), 1, true),
    'told what a pump would have cost')
  c:fuelReading(1, 12, 50)
  -- A repair respawns the car with a full tank; the fuel it had is put back, free.
  c.profile.progression.balance = 10000; g.damage = 2000; c:tick(0.1)
  c:fuelReading(1, 12, 50)
  c:requestRepairQuote(); T.check(c:repairVehicle(), 'repaired')
  local sets = #f.sets
  c:vehicleSpawned(); c:tick(0.1); c:tick(0.1)
  T.eq(#f.sets, sets + 1, 'fuel put back after the respawn'); T.near(f.sets[#f.sets].litres, 12, 1e-9, 'as it was')
  T.eq(f.sets[#f.sets].serial, 0, 'a restore is not a refuel')
  local balance = c:view().balance
  c:fuelSet(1, 0, 50, 12, 50); T.eq(c:view().balance, balance, 'a restore is free')
  -- A repair the game refused leaves the fuel readings going.
  g.damage = 2000; c:tick(0.1); c:requestRepairQuote(); g.accepts = false
  T.check(not c:repairVehicle(), 'repair refused'); g.accepts = true
  c:fuelReading(1, 11, 50); T.near(c.fuel.litres, 11, 1e-9, 'readings carry on after a failed repair')
  c:fuelReading(1, 12, 50)
  -- Save keeps the fuel, and the saved car gets it back.
  T.check(c:manualSave(), 'saved'); T.near(io.files[A].vehicle.fuelLitres, 12, 1e-9, 'fuel saved')
  local r, _, ra, rg, _, rf = F.controller({ io = io })
  ra.pose = F.copy(io.files[A].resume); r:tick(0.1)
  T.eq(#rg.spawns, 1, 'saved car given back'); r:vehicleSpawned(); r:tick(0.1); r:tick(0.1)
  T.near(rf.sets[#rf.sets].litres, 12, 1e-9, 'with the fuel it was saved with')
end

-- Saved in a town with fuel: until the car reports its tank, the saved fuel is only waiting to go
-- back in, so the town shows no refuel and the game does not pause.
do
  local c, io, a = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c:fuelReading(1, 12, 50)
  T.check(c:manualSave(), 'saved in town with fuel'); T.near(io.files[A].vehicle.fuelLitres, 12, 1e-9, 'fuel saved')
  local r, _, ra = F.controller({ io = io })
  ra.pose = F.copy(io.files[A].resume); r:tick(0.1); r:tick(0.6); r:tick(0.6)
  local v = r:view()
  T.eq(v.state, 'READY', 'not paused'); T.check(v.town ~= nil, 'back in town')
  T.eq(v.town.refuel, nil, 'no refuel quote before a tank reading')
  r:vehicleSpawned(); r:tick(0.1); r:tick(0.1); r:fuelReading(1, 12, 50)
  T.check(r:view().town.refuel ~= nil, 'a reading brings the refuel quote back')
end

-- The GPS is optional: with Earth's GPS missing, or turned off, the delivery still works.
do
  local a = F.adapter(); a.gpsMissing = true
  local c = F.controller({ adapter = a })
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  T.check(c:takeJob(F.offer(c, stClair, 'food')), 'job taken without a GPS'); T.check(c:view().tradeFeedback:find('Set the GPS yourself'), 'told to set it')
  local cfg = F.config(); cfg.autoGps = false
  local a2 = F.adapter()
  local c2 = F.controller({ adapter = a2, io = F.io({ [F.CONFIG] = cfg }) })
  c2:tick(0.1); c2:tick(0.6); c2:tick(0.6)
  T.check(c2:takeJob(F.offer(c2, stClair, 'food')), 'job taken with the GPS turned off'); T.eq(#a2.gps, 0, 'GPS left alone')
end

-- Garage: parts bills (copied from Enduro), and a cargo box is a part like any other.
do
  local c, _, a, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  g:fit('box', 'pickup_cargo_load_box_m'); c:vehicleSpawned(); c:tick(0.1)
  local bill = c:view().partsChange
  T.eq(bill.partsCost, 600, 'box billed at its part value'); T.eq(bill.added[1].name, 'Cargo Load Box M', 'by its name')
  T.eq(c:view().space.slots, 2, 'space stays the boot until it is paid for')
  local food = F.offer(c, stClair, 'food')
  T.check(not c:takeJob(food), 'no jobs with a bill open')
  T.check(c:buyParts(), 'box bought'); T.eq(c:view().space.slots, 4, 'box space now usable')
  c:tick(0.6); c:tick(0.6)
  T.check(c:takeJob(food), 'filled the box'); T.eq(c.load.units, 2, 'two food in the box')
  local full = c.load.pay
  c.load = nil; c.profile.load = nil
  T.check(c:takeJob(F.offer(c, stClair, 'food'), 50), 'half the food'); T.eq(c.load.units, 1, 'one food')
  T.eq(c.load.kg, 42.5, 'half the weight'); T.eq(c.load.slots, 2, 'half the slots'); T.check(math.abs(c.load.pay - full / 2) <= 5, 'half the pay, to the nearest $10')
  c.load = nil; c.profile.load = nil
  T.check(c:takeJob(F.offer(c, stClair, 'food'), 10), 'a tenth of the food'); T.eq(c.load.units, 1, 'still at least one unit')
  c.load = nil; c.profile.load = nil
  T.check(c:takeJob(food), 'filled the box again')
  g:fit('turbo', 'pickup_turbo'); c:vehicleSpawned(); c:tick(0.1)
  c.profile.progression.balance = 100000
  T.check(c:view().buyPartsAllowed, 'a turbo leaves the box alone')
  T.check(c:revertParts(false), 'turbo put back')
  g:fit('box', ''); c:vehicleSpawned(); c:tick(0.1)
  T.check(not c:view().buyPartsAllowed, 'cannot keep a change the load no longer fits')
  T.check(not c:buyParts(), 'refused'); T.check(c:view().partsFeedback:find('would not fit'), 'told why')
  T.eq(c:view().partsChange.removed[1].refund, 180, 'the box sold back is shown with its refund')
  T.check(c:revertParts(false), 'reverted')
  -- A car picked in the selector is billed, but not while carrying a load.
  g.vehicleId, g.model, a.vehicle = 2, 'sport', { id = 2, model = 'sport' }; c:tick(0.1)
  T.check(c:view().carChange ~= nil, 'car billed'); T.check(c:view().carChange.oldName ~= nil, 'names the car traded in')
  T.check(c:view().carChange.repair ~= nil, 'shows what its damage took off the trade-in'); T.check(not c:view().buyCarAllowed, 'not with a job on board')
  T.check(not c:buyCar(), 'refused with a job')
  T.eq(Core.STARTER_MODEL, 'burnside', 'starter model')
end

-- The HUD is hidden in the game's parts menu, so each change to the parts bill opens a box over it.
do
  local Workshop = require('earthFreight/workshop')
  local c, _, _, g = F.controller()
  local bills, toasts, states = {}, {}, {}
  c.trigger = function(name, data)
    if name == 'EarthFreightPartsBill' then bills[#bills + 1] = data end
    if name == 'toastrMsg' then toasts[#toasts + 1] = data end
    if name == 'ChangeState' then states[#states + 1] = data end
  end
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  g:fit('box', 'pickup_cargo_load_box_m'); c:vehicleSpawned(); c:tick(0.1)
  T.eq(#bills, 1, 'a part change opens the box'); T.check(bills[1].open, 'open')
  T.eq(bills[1].total, 'Parts bill so far: $600', 'with its total'); T.eq(bills[1].detail, 'Parts $600, repair $0.', 'and split')
  T.eq(bills[1].money, 'You have ' .. require('earthFreight/pricing').dollars(c.profile.progression.balance) .. '.', 'with the money the player has')
  T.eq(bills[1].short, nil, 'not short')
  T.eq(#bills[1].lines, 1, 'lists the parts'); T.eq(bills[1].lines[1].label, '+ Cargo Load Box M', 'by name')
  T.eq(bills[1].lines[1].amount, '$600', 'with its price'); T.eq(bills[1].cost, 600, 'and the total to pay')
  T.check(bills[1].payAllowed, 'can pay from the box')
  c:partsBillShown(bills[1].serial); F.advance(c, 3)
  T.eq(#toasts, 0, 'no corner pop-up once the box showed'); T.eq(#bills, 1, 'and the box stays open')
  c:vehicleSpawned(); c:tick(0.1)
  T.eq(#bills, 1, 'the same bill again does not open it twice')
  c.profile.progression.balance = 100
  g:fit('box', 'pickup_cargo_load_box_l'); c:vehicleSpawned(); c:tick(0.1)
  T.eq(#bills, 2, 'another change shows the new bill'); T.eq(bills[2].short, 'You are $1,400 short.', 'says how much is missing')
  T.eq(bills[2].money, 'You have $100.', 'and the money the player has')
  T.check(not bills[2].payAllowed, 'cannot pay when short')
  F.advance(c, Workshop.BILL_FALLBACK_SECONDS + 0.2)
  T.eq(#toasts, 1, 'a corner pop-up when the box did not show'); T.eq(toasts[1].type, 'warning', 'a warning when short')
  T.check(toasts[1].msg:find('Parts bill so far: $1,500 (parts $1,500, repair $0). You have $100. You are $1,400 short.', 1, true), 'with the same bill')
  F.advance(c, 3); T.eq(#toasts, 1, 'only once')
  g:fit('box', ''); c:vehicleSpawned(); c:tick(0.1)
  T.eq(bills[#bills].open, false, 'undoing in the parts menu closes the box'); T.check(toasts[2].msg:find('Nothing to pay'), 'and says nothing to pay')
  c.profile.progression.balance = 5000
  g:fit('box', 'pickup_cargo_load_box_m'); c:vehicleSpawned(); c:tick(0.1)
  local shown = bills[#bills]
  T.check(shown.open and shown.payAllowed, 'a bill the player can pay')
  T.check(not c:payPartsBill(shown.serial - 1), 'an older bill is not paid'); T.eq(c.profile.progression.balance, 5000, 'nothing charged')
  local count = #bills
  T.check(c:payPartsBill(shown.serial), 'paid from the box'); T.eq(c.profile.progression.balance, 4400, 'charged the bill')
  T.check(toasts[#toasts].msg:find('Bought for $600'), 'says it was paid'); F.advance(c, 1)
  T.eq(#bills, count + 1, 'paying closes the box'); T.eq(bills[#bills].open, false, 'closed')
  T.eq(#states, 1, 'and closes the parts menu'); T.eq(states[1].state, 'play', 'back to the car')
  -- Not paid: the menu stays open so the player can change the parts.
  c.profile.progression.balance = 100
  g:fit('box', 'pickup_cargo_load_box_l'); c:vehicleSpawned(); c:tick(0.1)
  T.check(not c:payPartsBill(bills[#bills].serial), 'short of money: not paid'); T.eq(#states, 1, 'and the menu stays open')
  -- Undo and leave: the paid parts back, nothing charged, and the menu closed.
  local undoBill = bills[#bills]
  T.check(not c:undoPartsBill(undoBill.serial - 1), 'an older bill is not undone'); T.eq(#states, 1, 'menu still open')
  T.check(c:undoPartsBill(undoBill.serial), 'undone from the box'); T.eq(c.profile.progression.balance, 100, 'nothing charged')
  T.eq(c.pendingParts, nil, 'no bill left'); T.check(toasts[#toasts].msg:find('paid parts are back'), 'says the parts are back')
  T.eq(#states, 2, 'and closes the parts menu'); T.eq(states[2].state, 'play', 'back to the car')
end

-- The camera (camera.lua): the camera the player drives with is remembered for each car, and put
-- back after the parts menu, a respawn, a teleport or a swap back into the car. The free camera the
-- player chose themselves is left on.
do
  local Core = require('earthFreight/core')
  local Camera = require('earthFreight/camera')
  local c, _, a = F.controller()
  local cam = { free = false, name = 'driver', backs = 0 }
  c.camera = { isFree = function() return cam.free end, name = function() return cam.name end,
    backToCar = function(wanted)
      cam.backs = cam.backs + 1; cam.free = false
      if wanted then cam.name = wanted end
      return true
    end }
  F.advance(c, 12)
  T.eq(c.cameras['1|pickup'], 'driver', 'the camera the player drives with is remembered for the car')
  cam.name = 'chase'; F.advance(c, 0.5)
  T.eq(c.cameras['1|pickup'], 'chase', 'and follows them changing camera')

  -- Buy parts: the menu turns the free camera on, and closing it puts the chase camera back.
  T.check(not c:partsMenuClosed(true), 'nothing to do before Buy parts')
  T.check(c:partsMenuOpening(false), 'Buy parts notes the camera'); cam.free = true; cam.name = 'free'
  T.check(not c:partsMenuClosed(false), 'a HUD built as the menu opens is not the menu closing')
  F.advance(c, 5)
  T.eq(c.cameras['1|pickup'], 'chase', 'the free camera of the open menu is not remembered')
  T.check(not c.cameraChosenFree, 'nor taken as the player\'s choice')
  -- The parts change respawns the car, which goes back to its default camera.
  c:vehicleSpawned(1)
  T.check(c:partsMenuClosed(true), 'the menu closed')
  F.advance(c, 0.1)
  T.check(not cam.free, 'off the free camera'); T.eq(cam.name, 'chase', 'and back on the chase camera')
  cam.free = true; F.advance(c, 2)
  T.check(not cam.free, 'and again when the game turns the free camera back on a moment later')
  F.advance(c, 4)
  local count = cam.backs; F.advance(c, 3)
  T.eq(cam.backs, count, 'only checked for a moment')
  T.check(not c:partsMenuClosed(true), 'once per Buy parts')

  -- The game's own Ctrl+W: the parts menu is seen opening and closing from the game's screens.
  T.check(pcall(Core.onUiChangedState, 'menu.vehicleconfig.parts', 'play'), 'the game\'s UI hook is safe to call')
  c:partsMenuOpening(true); cam.free = true; cam.name = 'free'; F.advance(c, 4)
  c:vehicleSpawned(1); cam.free, cam.name = false, 'orbit'
  T.check(c:partsMenuClosed(true), 'closing the menu opened with Ctrl+W counts too')
  F.advance(c, 0.2)
  T.eq(cam.name, 'chase', 'the respawn\'s default camera is swapped for the chase camera')
  F.advance(c, 5)

  -- A respawn without the menu, such as a tanker's Load Volume: the chase camera back too.
  cam.name = 'orbit'; c:vehicleSpawned(1); F.advance(c, 0.2)
  T.eq(cam.name, 'chase', 'a respawn keeps the camera')
  F.advance(c, 4)
  -- A player changing camera a moment after is left on it: only the free camera is put back late.
  c:vehicleSpawned(1); F.advance(c, Camera.NAME_SECONDS + 0.2); cam.name = 'relative'; F.advance(c, 3)
  T.eq(cam.name, 'relative', 'a camera changed after the respawn is kept')
  F.advance(c, 1)
  T.eq(c.cameras['1|pickup'], 'relative', 'and remembered')
  cam.name = 'chase'; F.advance(c, 1)
  -- Someone else's car spawning is nothing to do with the player's camera.
  cam.name = 'orbit'; c:vehicleSpawned(99); F.advance(c, 1)
  T.eq(cam.name, 'orbit', 'traffic spawning leaves the camera alone')
  cam.name = 'chase'; F.advance(c, 1)

  -- A teleport: Earth turns the free camera on while the terrain loads, then puts the car down with a reset.
  cam.free, cam.name = true, 'free'; F.advance(c, 3)
  T.check(c.cameraChosenFree, 'the free camera on for a while looks like the player\'s choice')
  c:vehicleReset(1); F.advance(c, 0.2)
  T.check(not cam.free, 'but the teleport landing puts the car\'s own camera back')
  T.eq(cam.name, 'chase', 'the chase camera')
  F.advance(c, 12)

  -- The player's own free camera (Shift+C), long before: left on through the parts menu and a teleport.
  cam.free, cam.name = true, 'free'; F.advance(c, Camera.TELEPORT_FREE_SECONDS + 1)
  c:partsMenuOpening(false); F.advance(c, 2); c:partsMenuClosed(true); F.advance(c, 4)
  T.check(cam.free, 'the free camera chosen before Buy parts stays on')
  c:vehicleReset(1); F.advance(c, 12)
  T.check(cam.free, 'and through a teleport')
  cam.free, cam.name = false, 'chase'; F.advance(c, 1)

  -- Back from the helicopter: it took the car's id, and the car comes back on its own camera.
  a.vehicle = { id = 1, model = 'heli' }; cam.name = 'orbit'; F.advance(c, 2)
  T.eq(c.cameras['1|heli'], 'orbit', 'the helicopter\'s camera is its own')
  a.vehicle = { id = 1, model = 'pickup' }; cam.free = true; F.advance(c, 0.5)
  T.check(not cam.free, 'back in the car, off the free camera'); T.eq(cam.name, 'chase', 'and on its chase camera')
  F.advance(c, 12)

  -- On foot, the walking camera is the game's own.
  c.garage.walking = true
  cam.free = true; c:vehicleReset(1); F.advance(c, 2)
  T.check(cam.free, 'left alone on foot')
  c.garage.walking = nil

  -- The HUD built again after the menu closes counts as it closing.
  cam.free, cam.name = false, 'chase'; F.advance(c, 1)
  c:partsMenuOpening(false); cam.free = true
  c:mount(false); F.advance(c, 2); c:mount(true)
  F.advance(c, 1)
  T.check(not cam.free, 'the HUD coming back puts the car\'s camera back too')
  -- Buy parts pressed but the menu never came up: the camera is noted again.
  c:partsMenuOpening(false); F.advance(c, Camera.MENU_GONE_SECONDS + 1)
  T.eq(c.partsCamera, nil, 'a menu that never opened is not waited for')
  T.check(pcall(Core.onUiChangedState, 'play', 'menu.vehicleconfig.parts'), 'leaving the menu is safe to call')
end

-- The game's newer pause menu (MadMerick, 17 Dec): the parts menu is pause.vehicle.configurationcombined and the
-- vehicle menu pause.vehicle.vehicleSelector. Leaving either puts back the camera the player had when they opened it,
-- and a car bought there, or with Second hand, starts on that camera too.
do
  local Camera = require('earthFreight/camera')
  T.eq(Camera.menuRoute('pause.vehicle.configurationcombined'), 'parts', 'the new parts menu')
  T.eq(Camera.menuRoute('menu.vehicleconfig.parts'), 'parts', 'the old parts menu')
  T.eq(Camera.menuRoute('pause.vehicle.vehicleSelector'), 'cars', 'the new vehicle menu')
  T.eq(Camera.menuRoute('pause.vehicle.vehicleSelector.vehicle'), 'cars', 'a car in it')
  T.eq(Camera.menuRoute('menu.vehicles'), 'cars', 'the old vehicle menu')
  T.eq(Camera.menuRoute('play'), nil, 'driving is no menu'); T.eq(Camera.menuRoute(nil), nil, 'nor is nothing')
  T.check(Camera.playRoute('play'), 'play is driving')
  T.check(not Camera.playRoute('pause.vehicle'), 'the pause menu is not'); T.check(not Camera.playRoute('menu'), 'nor the old menu')

  local c, _, a = F.controller()
  local cam = { free = false, name = 'driver', backs = 0 }
  c.camera = { isFree = function() return cam.free end, name = function() return cam.name end,
    backToCar = function(wanted)
      cam.backs = cam.backs + 1; cam.free = false
      if wanted then cam.name = wanted end
      return true
    end }
  F.advance(c, 12)
  cam.name = 'relative'; F.advance(c, 1)
  T.eq(c.cameras['1|pickup'], 'relative', 'the player drives on the relative camera')

  -- Buy parts: the new menu shows the car on its orbit and close-up cameras, never the free camera.
  c:partsMenuOpening(false); c:partsMenuOpening(true, 'parts'); cam.name = 'partFocus'
  F.advance(c, Camera.MENU_GONE_SECONDS + 5)
  T.check(c.partsCamera ~= nil, 'a menu the game said opened is waited for, though the free camera never came on')
  T.eq(c.cameras['1|pickup'], 'relative', 'its cameras are not remembered')
  cam.name = 'orbit'; c:vehicleSpawned(1); F.advance(c, 1)
  -- Closing it: the game puts the orbit camera on, then the free camera a moment later.
  T.check(c:partsMenuClosed(true), 'the menu closed'); F.advance(c, 0.1)
  T.eq(cam.name, 'relative', 'back on the camera the player had when they pressed Buy parts')
  cam.name = 'orbit'; F.advance(c, 2.5)
  T.eq(cam.name, 'relative', 'even when the game swaps to the orbit camera after a moment')
  cam.free = true; F.advance(c, 1)
  T.check(not cam.free, 'and off the free camera')
  F.advance(c, 10)

  -- A camera that is only the menu's is never remembered, even if the game leaves it on.
  cam.name = 'partFocus'; F.advance(c, 1)
  T.eq(c.cameras['1|pickup'], 'relative', 'the close-up camera is not the player\'s')
  cam.name = 'chase'; F.advance(c, 1)

  -- Buy new truck or trailer: the new truck replaces the car and arrives on its default camera.
  c:partsMenuOpening(false, 'cars'); cam.free = true; cam.name = 'free'
  c:partsMenuOpening(true, 'cars'); F.advance(c, 3)
  a.vehicle = { id = 1, model = 'us_semi' }; cam.free, cam.name = false, 'orbit'; F.advance(c, 0.2)
  T.eq(c.cameras['1|us_semi'], 'chase', 'the new truck takes the camera the player had')
  T.check(c:partsMenuClosed(true), 'the vehicle menu closed'); cam.free = true; F.advance(c, 0.2)
  T.check(not cam.free, 'off the free camera'); T.eq(cam.name, 'chase', 'and on the chase camera in the new truck')
  F.advance(c, 12)
  T.eq(c.cameraCarry, nil, 'carried only for the buy')

  -- The vehicle menu swaps the car while it is still open, and the HUD is built again then: that is not the menu
  -- closing, and the menu's free camera is not taken as the player's choice (MadMerick, 18 Dec).
  T.eq(Camera.menuRoute('menu.vehiclesnew'), 'cars', 'the vehicle menu outside the pause menu')
  cam.name = 'driver'; F.advance(c, 1)
  c:partsMenuOpening(false, 'cars'); c:partsMenuOpening(true, 'cars'); cam.free, cam.name = true, 'free'
  F.advance(c, 2); c:mount(false); c:mount(true)
  T.check(c.partsCamera ~= nil, 'the HUD rebuilt inside the menu is not it closing')
  a.vehicle = { id = 1, model = 'us_semi_h' }; F.advance(c, Camera.FREE_CHOICE_SECONDS + 10)
  T.check(not c.cameraChosenFree, 'the menu\'s free camera is not the player\'s choice')
  T.check(c:partsMenuClosed(true), 'the game says the menu closed'); F.advance(c, 0.2)
  T.check(not cam.free, 'off the free camera'); T.eq(cam.name, 'driver', 'and on the driver camera in the new truck')
  F.advance(c, 12)
  a.vehicle = { id = 1, model = 'us_semi' }; F.advance(c, 12)
  cam.name = 'chase'; F.advance(c, 1)

  -- Second hand: the car comes out on its default camera, and gets the player's.
  cam.name = 'driver'; F.advance(c, 1)
  T.check(c:carryCamera(), 'a second-hand car carries the camera')
  a.vehicle = { id = 1, model = 'etk800' }; cam.name = 'orbit'; F.advance(c, 0.2)
  T.eq(cam.name, 'driver', 'the second-hand car starts on the driver camera')
  F.advance(c, Camera.CARRY_SECONDS + 1)
  -- Later swaps, such as into the helicopter, are left to that car's own camera.
  a.vehicle = { id = 1, model = 'heli' }; cam.name = 'orbit'; F.advance(c, 1)
  T.eq(cam.name, 'orbit', 'nothing carried long after')

  -- The player's own free camera before Buy new truck stays on.
  a.vehicle = { id = 1, model = 'pickup' }; F.advance(c, 12)
  cam.free, cam.name = true, 'free'; F.advance(c, Camera.TELEPORT_FREE_SECONDS + 1)
  c:partsMenuOpening(false, 'cars'); c:partsMenuOpening(true, 'cars'); F.advance(c, 2)
  c:partsMenuClosed(true); F.advance(c, 4)
  T.check(cam.free, 'the free camera chosen before stays on')
end

-- Pit prep's Tune the car: leaving the race car's tuning screen closes the panel over it, and Escape lands back in the
-- car, not on the game's pause menu. Only for that tuning screen.
do
  local was = rawget(_G, 'guihooks')
  local fired = {}
  guihooks = { trigger = function(event, data) fired[#fired + 1] = { event, data } end }
  local function sent(event, key, value)
    for _, f in ipairs(fired) do if f[1] == event and (key == nil or (f[2] and f[2][key] == value)) then return true end end
    return false
  end
  pcall(Core.tuneRaceCarOpening)
  Core.onUiChangedState('menu.vehicleconfig.tuning', 'play')
  Core.onUiChangedState('menu.mainmenu', 'menu.vehicleconfig.tuning')
  T.check(sent('EarthFreightTunePanel', 'open', false), 'the panel is closed')
  T.check(sent('ChangeState', 'state', 'play'), 'Escape out of tuning goes straight back to driving')
  fired = {}
  pcall(Core.tuneRaceCarOpening)
  Core.onUiChangedState('menu.vehicleconfig.tuning', 'play')
  Core.onUiChangedState('play', 'menu.vehicleconfig.tuning')
  T.check(sent('EarthFreightTunePanel'), 'Back to grid closes the panel too')
  T.check(not sent('ChangeState'), 'already driving: nothing more to do')
  fired = {}
  Core.onUiChangedState('menu.vehicleconfig.parts', 'play')
  Core.onUiChangedState('menu.mainmenu', 'menu.vehicleconfig.parts')
  T.check(#fired == 0, 'the parts menu opened any other way is left alone')
  guihooks = was
end

-- Repairs are priced by the car's Value, as in Enduro.
do
  local pricing = require('earthFreight/pricing')
  local diff = pricing.partsDiff({ parts = { a = 'x', b = 'y' }, values = { x = 105, y = 105 } },
    { parts = { a = 'z', b = '' }, values = { z = 100 } })
  T.eq(diff.removed[1].refund + diff.removed[2].refund, 64, 'each refund rounded on its own')
  T.eq(diff.cost, 100 - 64, 'the bill adds up line by line')
  T.eq(pricing.repairCost(1000, 25000), 600, 'moderate damage on a $25,000 car')
  T.eq(pricing.repairCost(1000, 5000), 200, 'a $5,000 car pays a fifth as much per point')
  T.eq(pricing.repairCost(49, 100000), 0, 'a scratch is free')
  T.eq(pricing.dollars(1234567), '$1,234,567', 'dollars formatted')
  -- A car's worth: its price plus the parts fitted in place of its config's own.
  local car = { value = 3500, parts = { a = 'x', b = 'turbo', c = '', d = 'mystery' }, stock = { a = 'x', b = 'stock', c = 'bumper', d = '' },
    values = { x = 100, turbo = 2400, stock = 400, bumper = 300 } }
  T.eq(pricing.partsWorth(car), 2400 - 400 - 300 + pricing.DEFAULT_PART_PRICE, 'added parts at their price, less the stock ones they replaced')
  T.eq(pricing.carWorth(car), 3500 + 1950, 'the car with its parts')
  T.eq(pricing.partsWorth({ value = 3500, parts = { a = 'turbo' }, values = { turbo = 2400 } }), 0, 'stock parts unknown, nothing added')
  T.eq(pricing.carWorth({ parts = {}, stock = {} }), nil, 'no price, no worth')
  T.eq(pricing.carWorth({ value = 100, parts = { a = '' }, stock = { a = 'big' }, values = { big = 5000 } }), 0, 'never below $0')
end

-- New game: asks once, then starts over in Penrith with the starting money.
do
  local c, io = F.controller()
  c:tick(0.1); c:addMoney(10000); T.check(c:manualSave(), 'saved')
  T.check(not c:cancelNewGame(), 'nothing to cancel yet')
  T.check(not c:newGame(), 'asks first'); T.eq(c:view().newGameArmed, true, 'asking')
  T.check(c:cancelNewGame(), 'Keep my game'); T.eq(c:view().newGameArmed, false, 'no longer asking')
  T.check(not c:newGame(), 'asks again after a cancel'); T.check(c:newGame(), 'confirmed')
  T.eq(c:view().startingMoney, Core.STARTING_MONEY, 'the HUD knows the starting money')
  T.eq(c:view().balance, Core.STARTING_MONEY, 'starting money'); T.eq(c.mode, 'start', 'back to the start')
  T.eq(io.files[B].atStart, true, 'saved at the start')
  local v = c:view()
  T.check(v.saveFeedback:find('-33.75000000, 150.70000000', 1, true), 'the new-game message gives the coordinates')
  T.near(v.resume.latitude, -33.75, 1e-9, 'the HUD shows where to go'); T.eq(v.startTown, 'Penrith', 'named')
end

-- New game while still in an upgraded starter car, on the start spot: a fresh starter car replaces
-- it, so the paid-for parts are not carried into the new game.
do
  local c, io, a, g = F.controller()
  g.starter = { engine = 'burnside_engine_i6' }
  a.pose = F.copy(F.PENRITH); c:tick(0.1); c:vehicleSpawned(); c:tick(0.1)
  c:addMoney(10000); g:fit('turbo', 'pickup_turbo'); c:vehicleSpawned(); c:tick(0.1)
  local cash = c:view().cashSound
  T.check(c:buyParts(), 'turbo paid for'); T.eq(c:view().cashSound, cash + 1, 'paying plays the cha-ching')
  c:tick(0.1); T.eq(c.ownedParts.parts.turbo, 'pickup_turbo', 'turbo owned')
  T.check(c:manualSave(), 'saved'); c:newGame(); T.check(c:newGame(), 'new game')
  c:tick(0.1)
  T.check(c:view().arrived, 'arrives straight away on the start spot')
  T.eq(c:view().flash.title, 'WELCOME TO PENRITH', 'welcomed')
  T.eq(#g.spawns, 2, 'a fresh starter car is spawned'); T.eq(g.fitted.turbo, nil, 'the turbo is gone')
  c:vehicleSpawned(); c:tick(0.6); c:tick(0.6)
  T.eq(c.ownedParts.parts.turbo, nil, 'the turbo is not owned'); T.eq(c.pendingParts, nil, 'no bill')
  T.eq(c:view().balance, Core.STARTING_MONEY, 'starting money')
  T.eq(c:view().town.problem, nil, 'can trade in Penrith')
end

-- Off the start spot, the card says how far and that driving there counts too.
do
  local c, io, a = F.controller()
  a.pose = F.position(-33.75 + 300 * north, 150.7); c:tick(0.1)
  local v = c:view()
  T.near(v.resumeDistanceMetres, 300, 0.01, 'distance to the spot'); T.eq(v.resumeRadiusMetres, 50, 'how close counts')
  F.drive(c, a, F.PENRITH); T.check(c:view().arrived, 'driving onto the spot arrives')
end

-- Relocating resets the car as Insert does: the repair it needed is still owed, even when its
-- damage cannot be read while Earth loads the terrain.
do
  local shipping = require('earthFreight/shipping')
  local c, _, a, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  g.damage = 5000; c:tick(0.1)
  T.check(c:book(F.PLACES.coroico), 'booked'); T.check(c:teleportToBooking(), 'teleport asked')
  g.unreadable = true; c:tick(0.1)
  c:vehicleReset(1); g.damage = 0; c:tick(0.1)
  g.unreadable = nil
  a.pose = location.destination(F.PLACES.coroico, 0, 1000); c:tick(0.1); c:tick(0.6); c:tick(0.6)
  T.eq(c.booking, nil, 'relocated')
  T.eq(c.owedDamage, 5000, 'relocating is not a free repair')
  T.check(c:view().repairOwed ~= nil, 'shown as repair still owed')
end

-- A booked relocation where Earth puts the car down first a few km off while it loads the terrain,
-- then at the booking in one long loading frame that doesn't read as a jump: still relocated, not
-- stranded with "You teleported without paying for a relocation".
do
  local shipping = require('earthFreight/shipping')
  local c, _, a = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  local coroico = F.PLACES.coroico
  T.check(c:book(F.PLACES.coroico), 'booked'); T.check(c:teleportToBooking(), 'teleport asked')
  a.pose = location.destination(coroico, 0, 8000); c:tick(0.1)
  T.check(c.stranded ~= nil and c.booking ~= nil, 'the first spot, off the booking, strands for now')
  a.pose = location.destination(coroico, 0, 500); c:tick(60)
  T.eq(c.booking, nil, 'the booking is used up on landing'); T.eq(c.stranded, nil, 'and the stranding forgiven')
  T.eq(c:view().flash.title, 'RELOCATED TO COROICO', 'told they arrived')
  T.check(c:view().saveAllowed, 'Save works')
end

-- A relocation: BeamNG.Earth puts the car down while the terrain loads, and it bumps on the way
-- down. That is not damage; the damage it had before stays, and a crash once it has settled counts.
do
  local shipping = require('earthFreight/shipping')
  local W = require('earthFreight/workshop')
  local c, _, a, g = F.controller({ settle = true })
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  F.advance(c, 5)
  g.damage = 1000; c:tick(0.1)
  T.eq(c.lastDamage.damage, 1000, 'a crash before leaving')
  local coroico = F.PLACES.coroico
  T.check(c:book(F.PLACES.coroico), 'booked'); T.check(c:teleportToBooking(), 'teleport asked')
  a.pose = location.destination(coroico, 0, 500); c:tick(0.1)
  T.eq(c:view().flash.title, 'RELOCATED TO COROICO', 'arrived')
  g.damage = 1800; c:tick(0.1); F.advance(c, W.SETTLE_SECONDS + 2); g.damage = 3000; c:tick(0.1)
  T.eq(c.lastDamage.damage, 1000, 'the landing adds nothing, even a while after')
  T.eq(c.owedDamage, 0, 'and owes nothing')
  -- Earth placing it again with a reset: the crash from before is still owed, the bump is not.
  c:vehicleReset(1); g.damage = 200; c:tick(0.1)
  T.eq(c.owedDamage, 1000, 'the crash from before is still owed'); T.eq(c.lastDamage.damage, 1000, 'and nothing more')
  F.advance(c, W.LANDING_SETTLE_SECONDS); g.damage = 700; c:tick(0.1)
  T.eq(c.lastDamage.damage, 1500, 'a crash once it has settled counts')
end

-- A booked relocation that lands, then reads back at the old spot for a moment while BeamNG.Earth
-- finishes placing the car, then settles a little way from where it first read: the booking was
-- used up by the first reading, but the player is where they paid to go, so they are not stranded
-- with "You teleported without paying for a relocation".
do
  local shipping = require('earthFreight/shipping')
  local c, _, a = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  local coroico = F.PLACES.coroico
  T.check(c:book(F.PLACES.coroico), 'booked'); T.check(c:teleportToBooking(), 'teleport asked')
  a.pose = location.destination(coroico, 90, 2500); c:tick(0.1)
  T.eq(c.booking, nil, 'the first reading near the booking uses it up')
  a.pose = F.copy(F.PENRITH); c:tick(0.1)
  a.pose = location.destination(coroico, 270, 1000); c:tick(0.1); c:tick(0.6)
  T.eq(c.stranded, nil, 'settled at the booking: not stranded')
  T.eq(c:view().flash.title, 'RELOCATED TO COROICO', 'still told they arrived')
  T.check(c:view().saveAllowed, 'Save works')
  -- The grace is only for settling in: after it, a teleport away and back strands as ever.
  c:tick(Core.LANDING_GRACE_SECONDS or 120)
  a.pose = F.PLACES.bormio; c:tick(0.1)
  T.check(c.stranded ~= nil, 'a later unbooked teleport still strands')
  a.pose = location.destination(coroico, 90, 3000); c:tick(0.1); c:tick(0.6)
  T.check(c.stranded ~= nil, 'and near the old booking is not where they left from')
end

-- The same, but the stray reading comes first after landing and the car never reads back where it
-- first landed: still not stranded once it is at the booking.
do
  local shipping = require('earthFreight/shipping')
  local c, _, a = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  local coroico = F.PLACES.coroico
  T.check(c:book(F.PLACES.coroico), 'booked'); T.check(c:teleportToBooking(), 'teleport asked')
  a.pose = location.destination(coroico, 0, 3000); c:tick(0.1)
  a.pose = F.PLACES.bormio; c:tick(0.1)
  a.pose = location.destination(coroico, 180, 1500); c:tick(0.1); c:tick(0.6)
  T.eq(c.stranded, nil, 'not stranded at the booking')
end

-- Shipping: book with an empty car, teleport to the coordinates, arrive with the booking used up.
do
  local shipping = require('earthFreight/shipping')
  local c, io, a = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  local v = c:view()
  T.eq(v.shipping.destinations, nil, 'no list of places: the big map goes anywhere'); T.check(v.shipping.mapAllowed, 'the big map is offered')
  local coroico = F.PLACES.coroico
  local fee = c:relocationFee(F.PENRITH, coroico)
  T.eq(fee, shipping.fee(F.PENRITH, coroico, c:relocationClass()), 'priced by the class of the rig moved')
  T.check(fee >= 300 and fee <= 600, 'a Learner car is cheap to move: ' .. fee)
  c:takeJob(F.offer(c, stClair, 'food'))
  T.check(not c:book(F.PLACES.coroico), 'not with a job on board'); T.check(c:view().shipping.feedback:find('cargo cannot'), 'told why')
  c.load = nil
  T.check(not c:book(F.PLACES.penrith), 'not to where you are')
  T.check(not c:book(F.PLACES.nowhere), 'not to an unknown place')
  local before = c:view().balance
  T.check(c:book(F.PLACES.coroico), 'booked'); T.eq(c:view().balance, before - fee, 'fee paid')
  T.check(not c:book(F.PLACES.bormio), 'one booking at a time')
  T.check(not c:view().saveAllowed, 'no Save while a booking is open'); T.check(not c:manualSave(), 'save refused')
  T.check(c:cancelShipping(), 'cancelled'); T.eq(c:view().balance, before, 'refunded')
  T.check(c:book(F.PLACES.coroico), 'booked again')
  T.eq(c:view().shipping.booking.latitude, coroico.latitude, 'coordinates to paste')
  -- Teleport asks Earth to take the car there, and rests while Earth loads.
  T.check(c:view().shipping.booking.teleportAllowed, 'Teleport offered with the booking')
  T.check(c:teleportToBooking(), 'teleport asked'); T.eq(#a.teleports, 1, 'one teleport asked of Earth')
  T.eq(a.teleports[1].latitude, coroico.latitude, 'to the booking'); T.eq(a.teleports[1].name, 'Worldwide Trucking: Coroico', 'named for Earth')
  T.check(not c:view().shipping.booking.teleportAllowed and c:view().shipping.booking.teleporting, 'the button rests while Earth loads')
  a.teleportRefused = true; c:cancelShipping(); c:book(F.PLACES.coroico)
  T.check(not c:teleportToBooking(), 'Earth refusing is reported'); T.check(c:view().shipping.feedback:find('did not take'), 'told to copy instead')
  a.teleportRefused = nil
  -- Earth pauses while it teleports; the jump still counts as one.
  a.valid = false; c:tick(0.1)
  a.valid = true; a.pose = location.destination(coroico, 0, 1000); c:tick(0.1); c:tick(0.6); c:tick(0.6)
  T.eq(c.booking, nil, 'booking used up'); T.eq(c.stranded, nil, 'not stranded')
  T.eq(c:view().flash.title, 'RELOCATED TO COROICO', 'told they arrived')
  T.eq(c:view().region.name, 'Death Road', 'in the Death Road region'); T.check(c:view().region.boost >= 1.85, 'rough roads pay nearly double')
  T.check(c:view().saveAllowed, 'Save works again')
  -- Teleporting on without a booking (the big map's Teleport here) strands you, and the coordinates to go back are shown.
  a.pose = F.PLACES.bormio; c:tick(0.1); c:tick(0.6)
  local stranded = c:view().stranded
  T.check(stranded ~= nil and location.distance(stranded, coroico) < 1500, 'go back to where you left')
  T.eq(c:view().flash.title, 'RELOCATE HERE?', 'told to pay or go back')
  local km = c:view().totalDistanceKm
  a.pose = location.destination(F.PLACES.bormio, 0, 200); c:tick(1)
  T.eq(c:view().totalDistanceKm, km, 'driving does not count while stranded')
  T.check(not c:manualSave(), 'and nothing saves')
  -- Booking shipping from where you are frees you once you land.
  T.check(c:book(F.PLACES.leh), 'shipping can be booked while stranded')
  T.eq(c:view().relocateHere, nil, 'no pay pop-up while a booking is open')
  a.pose = F.PLACES.leh; c:tick(0.1); c:tick(0.6)
  T.eq(c.stranded, nil, 'shipped on, no longer stranded')
  -- The big map: teleport anywhere, then the pop-up asks to pay what a booking there would have cost.
  c.landing = nil
  local leh = F.copy(c.lastSample)
  a.pose = F.copy(F.PLACES.bormio); c:tick(0.1)
  local pop = c:view().relocateHere
  T.check(pop ~= nil and pop.landing and not pop.payAllowed, 'the pop-up waits while the car lands')
  T.check(not c:payRelocation(), 'Pay waits too')
  c:tick(1); c:tick(1); c:tick(1.5)
  pop = c:view().relocateHere
  -- As the game prices it: free when the town sponsoring relocations now (it changes with the real clock) is near.
  local mapFee = c:mapRelocationFee(leh, c.lastSample)
  T.eq(pop.fee, mapFee, 'the fee from where they left, as a booking costs'); T.check(pop.payAllowed, 'Pay offered')
  T.eq(pop.name, 'Bormio', 'named after the town there')
  local cash = c:view().balance
  T.check(c:payRelocation(), 'paid'); T.eq(c:view().balance, cash - mapFee, 'the fee is taken')
  T.eq(c.stranded, nil, 'no longer stranded'); T.eq(c:view().relocateHere, nil, 'the pop-up closes')
  T.eq(c:view().flash.title, 'RELOCATED TO BORMIO', 'welcomed')
  -- Earth settling the car in a little off is not another teleport.
  a.pose = location.destination(F.PLACES.bormio, 90, 2500); c:tick(0.1); c:tick(0.6)
  T.eq(c.stranded, nil, 'settling in after paying does not strand')
  km = c:view().totalDistanceKm
  a.pose = location.destination(F.PLACES.bormio, 90, 2520); c:tick(1)
  T.check(c:view().totalDistanceKm > km, 'driving counts again')
  -- Go back: free, Earth takes the car back where it left.
  c.landing = nil
  local bormio = F.copy(c.lastSample)
  a.pose = F.copy(F.PLACES.leh); c:tick(0.1); c:tick(1); c:tick(1); c:tick(1.5)
  cash = c:view().balance
  T.check(c:view().relocateHere.backAllowed, 'Go back offered')
  local asked = #a.teleports
  T.check(c:goBackUnpaid(), 'going back'); T.eq(#a.teleports, asked + 1, 'Earth asked to teleport')
  T.check(location.distance(a.teleports[#a.teleports], bormio) < 10, 'to where they left')
  T.check(c:view().relocateHere.goingBack and not c:view().relocateHere.payAllowed, 'the pop-up says so')
  a.pose = F.copy(bormio); c:tick(0.1); c:tick(0.6)
  T.eq(c.stranded, nil, 'back where they left'); T.eq(c:view().balance, cash, 'nothing paid')
  -- Not enough money: only Go back.
  c.landing = nil
  a.pose = F.copy(F.PLACES.leh); c:tick(0.1); c:tick(1); c:tick(1); c:tick(1.5)
  c.profile.progression.balance = 10
  pop = c:view().relocateHere
  T.check(not pop.payAllowed and pop.problem:find('Not enough money'), 'cannot pay: ' .. tostring(pop.problem))
  T.check(not c:payRelocation(), 'refused'); T.eq(c:view().balance, 10, 'nothing taken')
end

-- Relocation prices: by the licence class of the rig moved, a little more the farther, half to a base, free to
-- the sponsoring town.
do
  local shipping = require('earthFreight/shipping')
  local licence = require('earthFreight/licence')
  T.eq(#shipping.CLASS_FEES, #licence.CLASSES, 'a price for every licence class')
  for i = 2, #shipping.CLASS_FEES do T.check(shipping.CLASS_FEES[i] > shipping.CLASS_FEES[i - 1], 'bigger classes cost more: ' .. licence.CLASSES[i].id) end
  T.eq(shipping.classFee(1), 300, 'Learner $300'); T.eq(shipping.classFee(licence.index('HC')), 7000, 'Heavy Combination $7,000')
  T.eq(shipping.classFee(licence.index('RT')), 30000, 'Road Train Master $30,000')
  T.eq(shipping.classFee(nil), 300, 'unknown reads as Learner'); T.eq(shipping.classFee(99), 30000, 'past the top reads as the top')
  local here = { latitude = 0, longitude = 0 }
  local near = location.destination(here, 90, 100)
  local far = location.destination(here, 90, 3000000)
  T.eq(shipping.fee(here, near, 1), 300, 'nearby costs the class price')
  T.eq(shipping.fee(here, far, 1), 390, '3,000 km is 30% more')
  T.eq(shipping.fee({ latitude = 0, longitude = 0 }, { latitude = 0, longitude = 180 }, 1), 600, 'the far side of the world is at most double')
  T.eq(shipping.fee(here, far, 1, 'base'), 195, 'a base is half price')
  T.eq(shipping.fee(here, far, 9, 'sponsored'), 0, 'the sponsoring town pays')
  T.eq(shipping.fee(here, nil, 1), nil, 'nowhere has no price')
  -- The controller prices the rig the player drives, or their licence while it can't be read.
  local c = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.rigClass = function() return licence.index('MR') end
  T.eq(c:relocationFee(here, near), 2400, 'a Medium Rigid costs $2,400')
  c.rigClass = function() return nil end
  c.profile.progression.licence = { class = 'HR', km = 0 }
  T.eq(c:relocationFee(here, near), 4000, 'unread rig: the licence held')
  T.eq(c:view().shipping.rig.id, 'HR', 'the Relocate tab shows the class'); T.eq(#c:view().shipping.ladder, #licence.CLASSES, 'and every class\'s price')
  -- A corp's further bases are listed too, each at half price, and each can be booked.
  local bormio = F.PLACES.bormio
  c.mp = { state = 'server', bases = { { mine = true, town = 'Penrith', radiusKm = 50, outposts = { { town = 'Bormio', latitude = bormio.latitude, longitude = bormio.longitude, radiusKm = 50 } } } } }
  local bases = c:shippingView(location.copy(c.lastSample)).bases
  local outpost = bases[#bases]
  T.eq(outpost.id, 'outpost_1', 'the corp\'s further base is listed'); T.eq(outpost.name, 'Bormio', 'by its town')
  T.eq(outpost.fee, c:relocationFee(c.lastSample, bormio, 'base'), 'at half price')
  c.profile.progression.balance = 100000
  T.check(c:bookShipping('outpost_1'), 'booked'); T.eq(c.booking.fee, outpost.fee, 'for that price'); T.eq(c.booking.name, 'Bormio', 'to that base')
  T.check(c:cancelShipping(), 'cancelled')
  T.check(not c:bookShipping('outpost_2'), 'not a base the corp does not have')
end

-- The sponsored relocation: a town in one of the hardest regions, a new one every 5 minutes, pays for relocating
-- there. A save from before, with a fee waiting to be paid back, still gets it back with the first delivery near it.
do
  local shipping = require('earthFreight/shipping')
  local hardest = places.hardest()
  T.check(#hardest > 100, 'hundreds of hard places: ' .. #hardest)
  for _, p in ipairs(hardest) do
    T.check(p.boost >= 2.3 and p.boost <= 3, p.name .. ' pays 2.3x to 3x')
    places.ensure(p)
    local near = places.nearest(p, 1, p.id)[1]
    T.check(near and near.metres * places.ROAD_FACTOR <= 7000, p.name .. ' has a delivery within 7 km')
  end
  T.eq(shipping.offer(1000, hardest), shipping.offer(1199, hardest), 'the same offer within 5 minutes')
  local changed = false
  for w = 1, 5 do if shipping.offer(w * 300, hardest) ~= shipping.offer(0, hardest) then changed = true end end
  T.check(changed, 'and a new one after')
  local _, left = shipping.offer(1000, hardest); T.eq(left, 200, 'seconds until the next')
  local c, io, a, g = F.controller()
  g.fitted.box = 'pickup_cargo_load_box_m'
  c.now = function() return 1000 end
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  local offer = c:view().shipping.offer
  T.eq(offer.name, shipping.offer(1000, hardest).name, 'the offer is on the HUD'); T.eq(offer.secondsLeft, 200, 'with its time left')
  T.check(offer.boost >= 1.65, 'from the hardest places'); T.check(offer.allowed, 'bookable')
  local before = c:view().balance
  T.eq(offer.fee, 0, 'free'); T.check(offer.fullFee > 0, 'with what it would cost')
  T.check(c:bookOffer(), 'offer booked'); T.eq(c:view().balance, before, 'the town pays')
  T.check(c:view().shipping.booking.offer, 'the booking is the offer')
  c.now = function() return 5000 end -- the offer moves on; the booking still counts
  local target = places.hardest()[1]
  for _, p in ipairs(places.hardest()) do if p.name == offer.name then target = p end end
  a.pose = { latitude = target.latitude, longitude = target.longitude }; c:tick(0.1); c:tick(0.6); c:tick(0.6)
  T.eq(c.booking, nil, 'shipped'); T.eq(c.offer, nil, 'nothing to pay back')
  T.check(c:view().flash.text:find('paid for your relocation'), 'told the town paid')
  -- An older save's refund waiting.
  c.offer = { latitude = target.latitude, longitude = target.longitude, name = target.name, fee = 250 }
  offer = { name = target.name, fee = 250 }
  T.check(c:manualSave(), 'saved'); T.eq(io.files[A].offer.fee, offer.fee, 'the save keeps it')
  local r = F.controller({ io = io }); T.eq(r.offer.name, offer.name, 'and a reload has it back')
  -- A delivery near the town pays it back.
  local here = c:here()
  T.check(here ~= nil, 'arrived in ' .. offer.name)
  local nearby = places.nearest(here, 1, here.id)[1].place
  T.check(c:takeJob(F.offer(c, nearby, 'food')), 'a job taken')
  c.load.from, c.load.drivenKm = here.id, 1000
  a.pose = { latitude = nearby.latitude, longitude = nearby.longitude }; c.odometer:reset(); c.lastDriven = nil
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  local balance = c:view().balance
  local payout = c.load.pay
  T.check(c:deliver(), 'delivered')
  T.eq(c:view().balance, balance + payout + offer.fee, 'the shipping is paid back')
  T.check(c:view().flash.text:find('paid back'), 'told so'); T.eq(c.offer, nil, 'only once')
end

-- The player's name: set on the start page, kept by Save and by New game, used in greetings.
do
  local c, io, a = F.controller()
  a.pose = F.position(-33.9, 151.2); c:tick(0.1)
  T.check(c:setPlayerName('  Sam   Lee '), 'name set'); T.eq(c:view().playerName, 'Sam Lee', 'spaces tidied')
  T.check(c:view().nameUnsaved, 'not saved yet')
  T.check(not c:setPlayerName('Sam"); os.exit() --'), 'quotes refused'); T.eq(c.playerName, 'Sam Lee', 'name unchanged')
  T.check(not c:setPlayerName(('x'):rep(81)), 'too long refused'); T.check(not c:setPlayerName(7), 'not text refused')
  a.pose = F.copy(F.PENRITH); c:tick(0.1)
  T.eq(c:view().flash.title, 'WELCOME TO PENRITH, SAM LEE', 'greeted on arrival')
  T.check(c:manualSave(), 'saved'); T.eq(c:view().saveFeedback, 'Saved, Sam Lee.', 'saved by name')
  T.eq(io.files[A].playerName, 'Sam Lee', 'name in the save'); T.check(not c:view().nameUnsaved, 'name saved')
  local r = F.controller({ io = io })
  T.eq(r:view().playerName, 'Sam Lee', 'name loaded')
  r:newGame(); T.check(r:newGame(), 'new game')
  T.eq(r:view().playerName, 'Sam Lee', 'New game keeps the name'); T.eq(r.mode, 'start', 'at the start again')
  T.check(r:setPlayerName(''), 'cleared'); T.eq(r:view().playerName, nil, 'no name'); T.check(r:view().nameUnsaved, 'clearing is unsaved too')
end


-- The load slider: a straight share of a full load, in whole units and tens of dollars.
do
  T.eq(jobs.SHARE_STEP, 10, 'slider steps of 10%')
  local u, p = jobs.share(6, 2400, 50); T.eq(u, 3, 'half of 6 bricks'); T.eq(p, 1200, 'for half the pay')
  u, p = jobs.share(20, 1700, 70); T.eq(u, 14, '70% of 20 parts'); T.eq(p, 1190, 'for 70% of the pay')
  u, p = jobs.share(6, 2400, 100); T.eq(u, 6, 'all of it'); T.eq(p, 2400, 'for all the pay')
  u, p = jobs.share(1, 500, 10); T.eq(u, 1, 'never less than one unit'); T.eq(p, 500, 'one unit is the whole job')
  u, p = jobs.share(3, 1000, 50); T.eq(u, 2, 'shares round to whole units'); T.eq(p, 670, 'paid for the units taken')
  u, p = jobs.share(0, 0, 50); T.eq(u, 0, 'nothing fits'); T.eq(p, 0, 'nothing paid')
end

-- Fluid jobs: a tank bought in the garage, a load in litres, its weight in the tank.
do
  local c, io, a, g, w = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  local fluid = jobs.fluid(penrith)
  local row = c:view().town.jobs[3]
  T.check(row.fluid and row.units == 0, 'no tank: the fluid job cannot be filled')
  local id = F.offer(c, stClair, fluid.id)
  T.check(not c:takeJob(id), 'not without a tank'); T.check(c:view().tradeFeedback:find('needs a fluid tank'), 'told to fit a tank')
  g.values.pickup_cargo_load_fluid_tank_l = 900; g.names.pickup_cargo_load_fluid_tank_l = 'Cargo Load Fluid Tank L'
  g:fit('tank', 'pickup_cargo_load_fluid_tank_l'); c:vehicleSpawned(); c:tick(0.1)
  T.eq(c:view().partsChange.added[1].name, 'Cargo Load Fluid Tank L', 'the tank is billed in the garage')
  T.check(c:buyParts(), 'tank bought'); T.eq(c:view().space.litres, 400, 'the HUD shows 400 L of tank')
  c:tick(0.6); c:tick(0.6)
  T.eq(c:view().town.jobs[1].units, 400 / fluid.litres, 'the offered job fills the tank'); T.check(c:view().town.jobs[1].fluid, 'as a fluid')
  T.eq(c:view().town.jobs[1].litres, 400, 'in litres')
  T.check(c:takeJob(id, 50), 'half a tank'); T.eq(c.load.slots, 200, '200 L'); T.near(c.load.kg, 200 * fluid.kg / fluid.litres, 1e-9, 'its weight')
  T.eq(c:view().load.litres, 200, 'the HUD shows litres')
  T.eq(c:view().tradeFeedback, nil, 'no message repeats the job card')
  T.eq(w.weights[#w.weights].parts[1], 'pickup_cargo_load_fluid_tank_l', 'the weight goes in the tank')
  T.eq(w.weights[#w.weights].fluid.litres, 200, 'poured in as 200 L'); T.near(w.weights[#w.weights].fluid.density, fluid.kg / fluid.litres, 1e-9, 'at its density')
  T.eq(w.weights[#w.weights].fluid.tanks[1], 'pickup_cargo_load_fluid_tank_l', 'into the fitted tank')
  -- The car says how big its tank really is, which replaces the guess.
  T.check(w.tankReads > 0, 'the car is asked how big its tank is')
  local car = c.ownedParts.id
  c:tanksRead(car + 1, 300); T.eq(c:space().litres, 400, 'another car\'s answer is ignored')
  c:tanksRead(car, 0); T.eq(c:space().litres, 400, 'no fluid container: the guess stays')
  c:tanksRead(car, 299.6); T.eq(c:space().litres, 300, 'the real size'); T.eq(c:space().tankKg, 300, 'and its weight limit')
  local reads = w.tankReads; c:tick(fuel.READ_EVERY_SECONDS + 1); T.eq(w.tankReads, reads, 'asked once per car')
  c:beforeRespawn(); T.eq(c:space().litres, 400, 'a respawn asks again')
  g:fit('tank', ''); c:vehicleSpawned(); c:tick(0.1)
  T.check(not c:view().buyPartsAllowed, 'the tank cannot go while it holds the load')
  T.check(c:revertParts(false), 'put back')
end

-- A vanilla tanker: its tank is part of the body, with no Cargo Load tank part, so its space is
-- whatever the car says its fluid containers hold.
do
  local c, io, a, g, w = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  T.check(w.tankReads > 0, 'a car with no tank part is still asked about its fluid containers')
  T.eq(c:space().litres, 0, 'no space until it answers')
  local car = c.ownedParts.id
  c:tanksRead(car, 0); T.eq(c:space().litres, 0, 'a car with no fluid container has no tank')
  T.eq(#c:space().tanks, 0, 'and lists none')
  c:beforeRespawn()
  c:tanksRead(car, 11999.7)
  T.eq(c:space().litres, 12000, 'the tanker\'s own tank'); T.eq(c:space().tankKg, 12000, 'and its weight limit')
  T.eq(c:space().tanks[1], 'Built-in tank', 'named on the Garage tab'); T.eq(c:view().space.litres, 12000, 'the HUD shows it')
  local fluid = jobs.fluid(penrith)
  local id = F.offer(c, stClair, fluid.id)
  T.check(c:takeJob(id, 10), 'a fluid job goes in the tanker'); T.eq(c.load.slots, 1200, 'a tenth of the tank')
  T.eq(w.weights[#w.weights].fluid.litres, 1200, 'poured into its containers')
  T.eq(#w.weights[#w.weights].parts, 0, 'with no tank part to put the weight on')
  -- A turbo mid-job: the respawn clears the tank's answer, but the tank is the same, so the job still fits.
  c.profile.progression.balance = 100000
  g:fit('turbo', 'pickup_turbo'); c:beforeRespawn(); c:vehicleSpawned(); c:tick(0.1)
  T.check(c:view().buyPartsAllowed, 'a turbo can be bought with a fuel load in the tanker')
  T.check(c:buyParts(), 'and is'); T.check(c.load ~= nil, 'the load stays on board')
end

-- The off-road drop: no GPS, an arrow to a spot about 2 km out, delivered stopped within 100 m.
do
  local c, io, a = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  local job = jobs.dropJob(penrith, 0)
  job.good, job.id, job.jackpot = 'parts', 'drop_parts_' .. penrith.id, nil
  local board = c.board
  c.board = function(self, place) local list = board(self, place); list[#list] = F.copy(job); return list end
  local row = c:view().town.jobs[#c:view().town.jobs]
  T.check(row.drop, 'the board ends with the off-road drop'); T.eq(row.to, 'Off-road drop', 'named so')
  T.eq(row.direction, location.compassPoint(location.bearing(penrith, job.drop)), 'with its direction')
  T.near(row.distanceMetres, location.distance(penrith, job.drop), 1e-6, 'and its distance')
  local gps = #a.gps
  T.check(c:takeJob(job.id), 'drop taken'); T.eq(#a.gps, gps, 'no GPS route')
  T.eq(c:view().tradeFeedback, nil, 'the drop card on the Route tab says to follow the arrow')
  T.near(c.load.drop.latitude, job.drop.latitude, 1e-12, 'the spot is on the load')
  local v = c:view()
  T.eq(v.load.to, 'off-road drop', 'the HUD shows an off-road drop'); T.eq(v.load.destination, nil, 'with no coordinates to copy')
  T.check(not v.load.drop.inZone and not v.load.drop.delivery.allowed, 'not in the drop zone yet')
  T.eq(v.town.delivery, nil, 'nothing to deliver in town')
  T.check(not c:deliver(), 'not delivered in town'); T.check(c:view().tradeFeedback:find('100 m'), 'told to drive to the spot')
  -- Driven there with no GPS, the arrow points the way.
  local half = location.destination(penrith, location.bearing(penrith, job.drop), 1000)
  F.drive(c, a, half)
  T.check(c:view().load.drop.arrow < 1 or c:view().load.drop.arrow > 359, 'the arrow points straight ahead')
  F.drive(c, a, job.drop)
  -- Saved and loaded, the job keeps its spot.
  T.check(c:manualSave(), 'saved'); T.near(io.files[A].load.drop.latitude, job.drop.latitude, 1e-12, 'the spot is in the save')
  local r = F.controller({ io = io })
  T.near(r.load.drop.latitude, c.load.drop.latitude, 1e-12, 'a reload keeps the spot')
  -- Delivered stopped in the zone, once driven.
  c.odometer:reset(); c:tick(0.1)
  T.check(not c:view().load.drop.delivery.allowed, 'not while moving')
  c:tick(0.6); c:tick(0.6)
  local balance, pay, done = c:view().balance, c.load.pay, c.profile.progression.jobsDone or 0
  T.check(c:view().load.drop.inZone and c:view().load.drop.delivery.allowed, 'in the zone and stopped')
  T.check(c:deliver(), 'delivered'); T.eq(c:view().balance, balance + pay, 'paid in full')
  T.eq(c.load, nil, 'job done'); T.eq(c.profile.progression.jobsDone, done + 1, 'the boards move on')
  T.check(c:view().flash.title:find('DELIVERED'), 'told so')
  -- A job not driven does not deliver at the spot.
  local d, d2 = F.controller()
  d:tick(0.1); d:tick(0.6); d:tick(0.6)
  local j2 = jobs.dropJob(penrith, 0); j2.good, j2.id = 'parts', 'drop_parts_' .. penrith.id
  local b2 = d.board
  d.board = function(self, place) local list = b2(self, place); list[#list] = F.copy(j2); return list end
  T.check(d:takeJob(j2.id), 'another drop')
  d2.pose = F.copy(j2.drop); d.odometer:reset(); d.lastDriven = nil; d:tick(0.1); d:tick(0.6); d:tick(0.6)
  T.check(not d:deliver(), 'a lift to the spot does not deliver')
end

-- Dangerous contracts: on every board, relocated to the start for the fee, paid the road's multiple of a 5 km job
-- at the finish once the section is driven. A claim costs $4,000; abandoning before the start pays
-- the relocation back.
-- Always Zoji La, a plain 2 km road, so adding a road to the list doesn't change these tests.
local function onContract(c)
  local job, section = jobs.contractJob(penrith, 0), contracts.get('zoji_la')
  job.contract, job.km, job.drop = section.id, section.km, F.copy(section.finish)
  job.good, job.id = 'parts', 'contract_parts_' .. job.contract
  local board = c.board
  c.board = function(self, place) local list = board(self, place); list[#list] = F.copy(job); return list end
  return job, contracts.get(job.contract)
end
do
  local c, io, a, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = 10000
  local job, section = onContract(c)
  local row = c:view().town.jobs[#c:view().town.jobs]
  T.check(row.contract ~= nil and not row.drop, 'the board ends with a dangerous contract'); T.eq(row.to, section.name, 'named for its section')
  T.eq(row.contract.fee, contracts.FEE, 'with its relocation fee'); T.eq(row.contract.pays, section.pay, 'and its pay multiple');
  T.eq(row.distanceMetres, 2000, 'about 2 km'); T.check(row.allowed, 'can be taken')
  local q = c:jobQuote(job)
  T.eq(q.pay, math.floor(jobs.basePay(goods.get('parts'), q.units, 5) * section.pay / 10 + 0.5) * 10, 'its multiple of a 5 km job')
  T.eq(c:bestJob(penrith).to ~= section.name, true, 'not suggested as the best job on the Route tab')
  T.check(c:takeJob(job.id, 50), 'taken at half load'); T.eq(c.load.units, math.floor(q.units / 2 + 0.5), 'half the load')
  T.eq(c:view().balance, 10000 - contracts.FEE, 'the relocation is paid')
  T.eq(#a.teleports, 1, 'Earth is asked to teleport'); T.near(a.teleports[1].latitude, section.start.latitude, 1e-12, 'to the start')
  T.eq(a.teleports[1].name, 'Worldwide Trucking: ' .. section.name, 'named for Earth')
  T.eq(c:view().tradeFeedback, nil, 'teleporting: the contract card says the rest')
  local v = c:view()
  T.check(v.load.contract and not v.load.contract.started, 'the HUD shows the contract, not started')
  T.check(not v.load.drop.delivery.allowed, 'nothing to deliver yet'); T.check(not c:deliver(), 'not delivered in town')
  T.check(c:view().tradeFeedback:find('Teleport to the start'), 'told to go to the start')
  -- Saved before the start, the contract is kept.
  T.check(c:manualSave(), 'saved'); T.eq(io.files[A].load.contract, section.id, 'the section is in the save')
  local r = F.controller({ io = io })
  T.eq(r.load.contract, section.id, 'a reload keeps the contract'); T.eq(r.load.started, nil, 'not started')
  -- The teleport lands at the start: no load lost, not stranded, the contract starts.
  a.pose = F.copy(section.start); c:tick(0.1); c:tick(0.6); c:tick(0.6)
  T.check(c.load and c.load.started, 'started at the start'); T.eq(c.stranded, nil, 'not stranded')
  T.check(c:view().flash.title:find('DANGEROUS CONTRACT'), 'told so'); T.eq(c:view().balance, 10000 - contracts.FEE, 'no abandon fee')
  T.near(a.gps[#a.gps].latitude, section.finish.latitude, 1e-12, 'the GPS is set to the finish')
  T.check(c:view().flash.text:find('GPS', 1, true), 'and the player is told')
  T.check(not c:teleportToContract(), 'no more teleport once started')
  -- Driven to the finish and stopped there, it delivers.
  F.drive(c, a, section.finish)
  T.check(c:view().load.drop.inZone and c:view().load.drop.delivery.allowed, 'at the finish and stopped')
  local pay = c.load.pay
  T.check(c:deliver(), 'delivered'); T.eq(c:view().balance, 10000 - contracts.FEE + pay, 'paid in full')
  T.check(c:view().flash.text:find(section.name, 1, true), 'over the section')
  -- A delivered road is counted for the career page, and stays in rotation on the boards.
  T.eq(c.profile.progression.contractsDone[1], section.id, 'the road is counted')
  c.board = nil
  local again = false
  for seed = 0, 20 do again = again or jobs.contractJob(penrith, seed).contract == section.id end
  T.check(again, 'the delivered road comes round on the board again')
  T.check(c:manualSave(), 'saved'); T.eq(io.files[B].progression.contractsDone[1], section.id, 'kept in the save')
  local r2 = F.controller({ io = io })
  T.eq(r2.profile.progression.contractsDone[1], section.id, 'and after a reload')
  -- A lift to the finish does not deliver.
  local d, da = F.controller()
  d:tick(0.1); d:tick(0.6); d:tick(0.6)
  d.profile.progression.balance = 10000
  local j2, s2 = onContract(d)
  T.check(d:takeJob(j2.id), 'another contract')
  da.pose = F.copy(s2.start); d:tick(0.1); d:tick(0.6); d:tick(0.6)
  da.pose = F.copy(s2.finish); d.odometer:reset(); d.lastDriven = nil; d:tick(0.1); d:tick(0.6); d:tick(0.6)
  T.check(not d:deliver(), 'a lift to the finish does not deliver')
end

-- A crash on a dangerous contract: the claim costs what it does on any job, and the contract is lost.
do
  local c, io, a, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = 10000
  local job, section = onContract(c)
  T.check(c:takeJob(job.id), 'taken')
  a.pose = F.copy(section.start); c:tick(0.1); c:tick(0.6); c:tick(0.6)
  g.damage = 20000; c:tick(0.1)
  local fee = c:view().insurance.fee
  T.eq(fee, workshop.claimFee(c:view().insurance.repair, c:wealth(), workshop.INSURANCE_FEE), 'the usual claim')
  T.check(fee < 4000, 'not the old $4,000')
  c:claimInsurance(); T.check(c:claimInsurance(), 'claimed')
  a.pose = location.destination(section.start, 0, 50); c:tick(0.5); c:tick(0.5); c:tick(0.6)
  T.eq(c.load, nil, 'the contract is lost'); T.eq(c:view().balance, 10000 - contracts.FEE - fee, 'charged the claim')
end

-- A rich player's claim costs the whole repair; it still puts the car back on the road.
do
  local c, io, a, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = 600000
  g.damage = 30000; c:tick(0.1)
  local ins = c:view().insurance
  T.check(ins ~= nil and ins.allowed, 'still offered'); T.eq(ins.fee, math.max(1000, math.floor(ins.repair * 0.25 + 0.5)), 'for a quarter of the repair')
  T.eq(ins.sharePercent, 25, 'says so')
  T.check(ins.wealth >= 600000, 'counts their wealth')
  c.profile.progression.balance = 100000; c:tick(0.1)
  ins = c:view().insurance
  T.eq(ins.fee, math.max(1000, math.floor(ins.repair * 0.25 * ins.wealth / 300000 + 0.5)), 'a smaller share when less rich')
end

-- Abandoned before the start, the relocation is paid back; not enough money, no contract.
do
  local c, io, a = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = 5000
  local job = onContract(c)
  T.check(c:takeJob(job.id), 'taken')
  c:abandonJob(); T.check(c:view().tradeFeedback:find('paid back'), 'the player is told the relocation comes back')
  T.check(c:abandonJob(), 'abandoned'); T.eq(c:view().balance, 5000 - jobs.ABANDON_FEE, 'only the abandon fee is lost')
  c.profile.progression.balance = 100
  T.check(not c:view().town.jobs[#c:view().town.jobs].allowed, 'the contract needs the relocation fee')
  T.check(not c:takeJob(job.id), 'refused'); T.check(c:view().tradeFeedback:find('relocation'), 'told why')
end

-- With every road delivered, every board still carries a dangerous contract, and every road
-- still comes round; an old save listing delivered roads loads and keeps them all in rotation.
-- Contracts are off for now: switched on here, they work as before.
do
  jobs.CONTRACTS = true
  local done = {}
  for _, sec in ipairs(contracts.LIST) do done[#done + 1] = sec.id end
  local seen = {}
  for seed = 0, #contracts.LIST * 3 do
    local b = jobs.board(penrith, seed, {}, 0)
    T.check(b[#b].contract ~= nil, 'a contract on the board (seed ' .. seed .. ')')
    seen[b[#b].contract] = true
  end
  for _, sec in ipairs(contracts.LIST) do T.check(seen[sec.id], sec.id .. ' is in rotation') end
  local c, io = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.contractsDone = done; T.check(c:manualSave(), 'saved with every road done')
  local r = F.controller({ io = io }); r:tick(0.1); r:tick(0.6); r:tick(0.6)
  T.eq(#r.profile.progression.contractsDone, #contracts.LIST, 'the old save loads with every road done')
  local b = r:board(penrith)
  T.check(b[#b].contract ~= nil, 'and its boards still carry a dangerous contract')
  r:newGame(); T.check(r:newGame(), 'a new game')
  T.eq(r.profile.progression.contractsDone, nil, 'starts with no roads done')
  jobs.CONTRACTS = false
end

-- Carhuaz runs between the points MadMerick checked in game, about 1.7 km apart as the crow flies.
-- A section's driveKm (no road sets it now) holds the load back until that much is driven.
do
  local section = contracts.get('carhuaz')
  T.eq(section.pay, 6, 'Carhuaz pays 6 times'); T.eq(section.driveKm, nil, 'and needs no extra distance driven')
  T.near(section.start.latitude, -9.348192, 1e-9, 'starts at the checked point'); T.near(section.start.longitude, -77.608967, 1e-9, 'start longitude')
  T.near(section.finish.latitude, -9.346662, 1e-9, 'finishes at the checked point'); T.near(section.finish.longitude, -77.624370, 1e-9, 'finish longitude')
  local apart = location.distance(section.start, section.finish)
  T.check(apart > 1600 and apart < 1800, 'about 1.7 km apart')
  local c, io, a = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = 10000
  section.driveKm = 2.5
  local job = onContract(c)
  job.contract, job.km, job.drop, job.id = section.id, section.km, F.copy(section.finish), 'contract_parts_carhuaz'
  local board = c.board
  c.board = function(self, place) local list = board(self, place); list[#list] = F.copy(job); return list end
  T.check(c:takeJob(job.id), 'taken')
  -- A save from before the move, with the old finish, finishes at the new one.
  c.load.drop = { latitude = -9.33145, longitude = -77.63152 }
  T.check(c:manualSave(), 'saved'); local r = F.controller({ io = io })
  T.near(r.load.drop.latitude, section.finish.latitude, 1e-12, 'an old save finishes at the new finish')
  c.load.drop = F.copy(section.finish)
  a.pose = F.copy(section.start); c:tick(0.1); c:tick(0.6); c:tick(0.6)
  T.check(c.load and c.load.started, 'started')
  F.drive(c, a, section.finish)
  T.check(c:view().load.drop.inZone, 'at the finish')
  T.check(not c:deliver(), 'but it does not deliver before driving the 2.5 km set')
  T.check(c:view().tradeFeedback:find('2.5 km', 1, true), 'told the 2.5 km it needs')
  c.load.drivenKm = 2.6; c:tick(0.6)
  T.check(c:deliver(), 'delivers once that is driven')
  section.driveKm = nil
end

-- Each checked road pays its own multiple: Death Road 8, Zoji La 4, Ravin de Piquet 4, Carhuaz, Anta and Marcará 6, Sani Pass 3.
do
  T.eq(contracts.get('death_road').pay, 8, 'Death Road pays 8 times'); T.eq(contracts.get('zoji_la').pay, 4, 'Zoji La 4 times')
  T.eq(contracts.get('sani_pass').pay, 3, 'Sani Pass 3 times')
  T.eq(contracts.get('grimsel_pass').pay, 2.5, 'Grimsel Pass 2.5 times')
  local start, finish = contracts.get('grimsel_pass').start, contracts.get('grimsel_pass').finish
  T.check(location.distance(start, finish) > contracts.FINISH_RADIUS, 'its start is outside the finish circle')
  local grimsel = jobs.contractJob(penrith, 0)
  grimsel.good, grimsel.contract = 'parts', 'grimsel_pass'
  T.eq(jobs.quote(grimsel, 10, {}, 0).pay, math.floor(jobs.basePay(goods.get('parts'), 10, 5) * 2.5 / 10 + 0.5) * 10, 'a Grimsel Pass job pays 2.5 times')
  T.eq(contracts.get('ravin_de_piquet').pay, 4, 'Ravin de Piquet 4 times')
  local anta = contracts.get('anta')
  T.eq(anta.pay, 6, 'Anta 6 times'); T.eq(anta.name, 'Anta', 'named Anta')
  T.near(anta.start.latitude, -9.333995, 1e-9, 'Anta starts at the checked point'); T.near(anta.finish.longitude, -77.635877, 1e-9, 'and finishes at it')
  local antaApart = location.distance(anta.start, anta.finish)
  T.check(antaApart > 1500 and antaApart < 1700, 'Anta is about 1.6 km start to finish')
  local marcara = contracts.get('marcara')
  T.eq(marcara.pay, 6, 'Marcará 6 times'); T.eq(marcara.name, 'Marcará', 'named Marcará'); T.eq(marcara.km, 3, 'shown as 3 km')
  T.near(marcara.start.latitude, -9.330824, 1e-9, 'Marcará starts at the checked point'); T.near(marcara.finish.longitude, -77.580823, 1e-9, 'and finishes at it')
  local marcaraApart = location.distance(marcara.start, marcara.finish)
  T.check(marcaraApart > 2300 and marcaraApart < 2600, 'Marcará is about 2.4 km start to finish')
  local piquet = contracts.get('ravin_de_piquet')
  T.check(location.distance(piquet.start, piquet.finish) > contracts.FINISH_RADIUS, 'its start is outside the finish circle')
  local job = jobs.contractJob(penrith, 0)
  job.good, job.contract = 'parts', 'sani_pass'
  T.eq(jobs.quote(job, 10, {}, 0).pay, math.floor(jobs.basePay(goods.get('parts'), 10, 5) * 3 / 10 + 0.5) * 10, 'a Sani Pass job pays 3 times')
end

-- Second-hand cars: the town's cars, spawned worn in place of the player's and billed at their price.
do
  local UsedCars = require('earthFreight/usedCars')
  local c, io, a, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = 100000
  T.eq(c:view().usedCars, nil, 'the list is closed until Buy second hand')
  c:openUsedCars(true)
  local list = c:view().usedCars
  T.eq(#list.offers, 2, 'two cars for sale'); T.eq(list.tradeIn, 10000, 'trade-in is half the car')
  local seen = {}
  for _, o in ipairs(list.offers) do
    seen[o.name] = true
    T.check(o.price >= 0.7 * o.newPrice - 50 and o.price <= 1.05 * o.newPrice + 50, 'priced at 70% to 105% of new')
    T.eq(o.cost, o.price - 10000, 'less the trade-in'); T.check(o.allowed, 'affordable')
  end
  T.check(seen['Sport GT'] and seen['Pickup D15'], 'no trailers and no mod cars')
  T.check(c:view().usedCars.offers[1].price == list.offers[1].price, 'the same town keeps its cars')
  local slot, offer
  for i, o in ipairs(list.offers) do if o.name == 'Sport GT' then slot, offer = i, o end end
  -- Not with a job on board.
  c.load = { good = 'food' }
  T.check(not c:buyUsedCar(slot), 'refused with a job'); T.check(c:usedCarProblem():find('job'), 'told why')
  c.load = nil
  T.check(c:buyUsedCar(slot), 'car brought out'); T.eq(g.spawns[#g.spawns].config, 'vehicles/sport/gt.pc', 'its config')
  T.eq(c:view().usedCars, nil, 'the list closes')
  c:vehicleSpawned(); c:tick(0.1)
  local bill = c:view().carChange
  T.eq(bill.price, offer.price, 'billed at the second-hand price'); T.eq(bill.used.km, offer.km, 'with its km')
  T.eq(bill.cost, offer.cost, 'as the card said')
  T.eq(#g.wears, 1, 'made to look worn'); T.eq(g.wears[1].km, offer.km, 'by its km'); T.eq(g.wears[1].model, 'sport', 'on the new car')
  T.check(g.wears[1].look < 1, 'faded')
  T.check(c:buyCar(), 'bought'); T.eq(c.ownedParts.value, offer.price, 'worth what was paid')
  T.eq(c:view().balance, 100000 - offer.cost, 'paid')
  c:openUsedCars(true)
  T.check(c:view().usedCars.offers[slot].sold, 'shown as bought'); T.check(not c:buyUsedCar(slot), 'not twice')
  -- A part change keeps its value and its wear.
  g:fit('engine', 'sport_engine_race'); g.values.sport_engine_race = 9000; c:vehicleSpawned(); c:tick(0.1)
  T.eq(#g.wears, 2, 'worn again after the respawn'); T.check(c:buyParts(), 'parts paid')
  T.eq(c.ownedParts.value, offer.price, 'still worth what was paid'); T.eq(c.ownedParts.km, offer.km, 'and keeps its km')
  -- Save keeps the price and km; a reload brings the car back at that value, worn.
  c:tick(0.6); c:tick(0.6)
  T.check(c:manualSave(), 'saved'); T.eq(io.files[A].vehicle.value, offer.price, 'value saved'); T.eq(io.files[A].vehicle.km, offer.km, 'km saved')
  local r, _, ra, rg = F.controller({ io = io })
  ra.pose = F.copy(io.files[A].resume); r:tick(0.1)
  r:vehicleSpawned(); r:tick(0.1)
  T.eq(r.ownedParts.value, offer.price, 'reloaded at what was paid'); T.check(r.ownedParts.used, 'still second-hand')
  T.eq(rg.wears[#rg.wears].km, offer.km, 'and worn again')
end

-- The EF-4 rocket from the game's vehicle selector: drifting off in the air does not bring the own car back, landing does.
do
  local c, _, a, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  local up = 5000
  c.aircraft = { height = function() return up end }
  g.vehicleId, g.model, g.fitted = 7, 'ef_rocket', { body = 'ef_rocket' }
  a.vehicle = { id = 7, model = 'ef_rocket' }
  c:vehicleSpawned(); c:tick(0.1); c:tick(0.1)
  c:tick(0.6); c:tick(0.6); T.check(c.pendingCar and c.pendingCar.position, 'an unpaid car')
  local before = #g.spawns
  a.pose.latitude = a.pose.latitude + 0.01; a.pose.speed = 0; c:tick(0.6); c:tick(0.6)
  T.check(c.pendingCar ~= nil and #g.spawns == before, 'still in the rocket up there')
  up = nil; c:tick(0.6); T.check(c.pendingCar ~= nil, 'and too high to feel the ground')
  up = 9; c:tick(0.6); c:tick(0.6); T.check(c.pendingCar == nil and #g.spawns > before, 'landed, the own car is back')
end

-- Getting your own car back drops the second-hand sale.
do
  local c, _, _, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = 100000
  c:openUsedCars(true)
  T.check(c:buyUsedCar(1), 'car brought out'); c:vehicleSpawned(); c:tick(0.1)
  T.check(c:view().carChange.used ~= nil, 'billed as second-hand')
  T.check(c:revertCar(false), 'own car back'); c:vehicleSpawned(); c:tick(0.1)
  T.eq(c.secondHand, nil, 'sale dropped'); T.eq(c:view().carChange, nil, 'no bill'); T.eq(c.ownedParts.model, 'pickup', 'own car')
  -- A car that never spawns is dropped after a few seconds.
  local before = #g.spawns
  g.configParts['vehicles/pickup/d15.pc'] = nil
  c:openUsedCars(true); T.check(c:buyUsedCar(2), 'asked'); T.eq(#g.spawns, before + 1, 'spawn asked')
  F.advance(c, 6)
  T.eq(c.secondHand, nil, 'dropped'); T.eq(c:view().carChange, nil, 'nothing billed')
end

-- Home: buy the spot you are parked on, keep your old car there when buying another, swap
-- between them at home, half-price repairs there, and Relocate lists it.
do
  local Home = require('earthFreight/home')
  local pricing = require('earthFreight/pricing')
  local c, io, a, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  local spot = F.copy(a.pose)
  c.profile.progression.balance = 100000
  T.check(not c:view().home.claimAllowed, 'not without the money'); T.eq(c:view().home.short, Home.PRICE - 100000, 'told how short')
  T.check(not c:claimHome(), 'refused when short'); T.eq(c:view().balance, 100000, 'nothing paid')
  T.eq(c:view().shipping.home, nil, 'no home on Relocate yet')
  -- Without a home a car bill can still keep the old car: Your cars starts with two slots.
  c:openUsedCars(true); T.eq(c:view().usedCars.offers[1].keepCost, c:view().usedCars.offers[1].price, 'a keep price without a home')
  c:openUsedCars(false)
  T.eq(c:view().fleet.slots, 2, 'two slots to start'); T.check(c:view().fleet.hint:find('base', 1, true), 'told a base gives a 3rd')
  T.eq(c:view().fleet.buySlot, nil, 'no slot to buy without a base')
  c.profile.progression.balance = 900000
  T.check(not c:buyCarSlot(), 'refused without a base'); T.eq(c.fleetFeedback, 'Buy or join a base first.', 'told why')
  T.eq(c:view().balance, 900000, 'nothing paid')
  c.storedCars[1] = { config = { model = 'pickup' }, name = 'Spare', worth = 1000 }
  T.check(not c:carSlotFree(), 'one parked car fills two slots')
  c.storedCars[1] = nil
  c.profile.progression.balance = 400000
  c.load = { good = 'food' }; T.eq(c:claimProblem(), nil, 'a job does not stop buying a home'); c.load = nil
  T.check(c:claimHome(), 'bought'); T.eq(c:view().balance, 400000 - Home.PRICE, 'paid $250,000')
  T.near(c.property.latitude, spot.latitude, 1e-12, 'where the car is parked')
  T.check(not c:claimHome(), 'only one home'); T.eq(c:view().balance, 400000 - Home.PRICE, 'not charged twice')
  local v = c:view().home
  T.check(v.owned and v.owned.here, 'at home'); T.eq(#c:view().fleet.parked, 0, 'nothing parked yet')
  T.eq(c:view().fleet.slots, 3, 'three slots with a base'); T.eq(c:view().fleet.used, 1, 'one used, by the car being driven')
  F.advance(c, 4); T.check(io.files[A] and io.files[A].property, 'saved itself with the home')
  T.eq(io.files[A].property.paid, Home.PRICE, 'with what was paid')
  -- A second-hand car, keeping the old one: the full price, and the old car goes home with its damage.
  g.damage = 2000; c:tick(0.1)
  c:openUsedCars(true)
  local slot, offer
  for i, o in ipairs(c:view().usedCars.offers) do if o.name == 'Sport GT' then slot, offer = i, o end end
  T.eq(offer.keepCost, offer.price, 'keeping costs the full price')
  T.check(c:buyUsedCar(slot), 'car brought out'); c:vehicleSpawned(); c:tick(0.1)
  local bill = c:view().carChange
  T.eq(bill.keepCost, offer.price, 'the bill offers keeping the old car'); T.check(bill.keepCost > bill.cost, 'it costs more than the trade-in')
  T.check(c:view().keepCarAllowed, 'and can be paid'); T.eq(bill.slotsFull, nil, 'a slot is free'); T.eq(bill.keepSlot, 2, 'slot 2')
  local before = c:view().balance
  T.check(c:buyCar(true), 'bought, keeping the old car')
  T.eq(c:view().balance, before - offer.price, 'paid the full price')
  T.eq(c.ownedParts.model, 'sport', 'driving the new car')
  local stored = c.storedCars[1]
  T.eq(stored.config.model, 'pickup', 'the old car is parked'); T.eq(stored.config.parts.engine, 'pickup_engine_v8', 'with its parts')
  T.eq(stored.damage, 2000, 'and the repair it needs'); T.eq(stored.worth, 20000, 'and what it was worth')
  local parkedCar = c:view().fleet.parked[1]
  T.eq(parkedCar.name, 'pickup', 'shown in Your cars'); T.eq(parkedCar.repair, pricing.repairCost(2000, 20000), 'with its repair')
  T.eq(parkedCar.slot, 2, 'in slot 2'); T.eq(c:view().fleet.used, 2, 'two slots used')
  T.eq(math.floor(c:wealth()), c:view().balance + c:carWorth() + 20000 + Home.PRICE, 'a parked car counts in wealth')
  -- Every slot full: the next bill only trades in.
  local first = c.storedCars[1]
  for i = 2, 4 do c.storedCars[i] = first end
  T.eq(c:view().fleet.over, 2, 'two cars over the three slots are kept'); T.eq(#c:view().fleet.parked, 4, 'and shown')
  c:openUsedCars(true); T.eq(c:view().usedCars.offers[1].keepCost, nil, 'no keep price with every slot full')
  local other = slot == 1 and 2 or 1
  T.check(c:buyUsedCar(other), 'another car out'); c:vehicleSpawned(); c:tick(0.1)
  T.eq(c:view().carChange.keepCost, nil, 'no keeping'); T.check(c:view().carChange.slotsFull, 'every slot is taken')
  T.check(c:view().carChange.slotHint:find('4th', 1, true), 'told a 4th slot can be bought')
  T.check(not c:buyCar(true), 'keep refused'); T.check(c:revertCar(false), 'own car back'); c:vehicleSpawned(); c:tick(0.1)
  T.eq(c.ownedParts.model, 'sport', 'the Sport GT is back')
  -- Sell frees a slot: the trade-in price, less its repair.
  local selling = c:view().fleet.parked[4]
  T.eq(selling.sale, math.floor(20000 * pricing.CAR_TRADE_IN_SHARE - selling.repair + 0.5), 'sells at the trade-in price')
  local cash = c:view().balance
  T.check(c:sellParkedCar(4), 'sold'); T.eq(c:view().balance, cash + selling.sale, 'paid for it')
  T.check(c:sellParkedCar(3) and c:sellParkedCar(2), 'two more sold'); T.eq(#c.storedCars, 1, 'one parked car left')
  T.check(not c:sellParkedCar(2), 'an empty slot sells nothing')
  -- With a base a 4th slot can be bought, once, for $200,000.
  T.check(c:carSlotFree(), 'a slot is free'); c.storedCars[2] = c.storedCars[1]
  T.check(not c:carSlotFree(), 'three slots full'); c.storedCars[2] = nil
  local buy = c:view().fleet.buySlot
  T.eq(buy.price, 200000, '$200,000'); T.check(not buy.allowed, 'not with too little money')
  c.profile.progression.balance = 250000
  T.check(c:view().fleet.buySlot.allowed, 'allowed with the money')
  T.check(c:buyCarSlot(), 'bought'); T.eq(c:view().balance, 50000, 'paid $200,000')
  T.eq(c:view().fleet.slots, 4, 'four slots'); T.eq(c:view().fleet.buySlot, nil, 'nothing more to buy')
  T.check(not c:buyCarSlot(), 'only once'); T.eq(c:view().balance, 50000, 'not charged twice')
  c.storedCars[2], c.storedCars[3] = c.storedCars[1], c.storedCars[1]
  T.check(not c:carSlotFree(), 'four slots full'); c.storedCars[2], c.storedCars[3] = nil, nil
  c.profile.progression.balance = 400000
  -- Away from home Relocate lists home at half price.
  local away = location.destination(spot, 90, 1000)
  F.drive(c, a, away)
  T.check(not c:atHome(), 'away')
  T.check(c:view().shipping.home.here, 'within 5 km Relocate counts you as home')
  local far = location.destination(spot, 90, 20000)
  local ship = c:shippingView(far).home
  T.eq(ship.fee, c:relocationFee(far, spot, 'base'), 'home at half price'); T.check(math.abs(ship.fee - ship.fullFee / 2) <= 1, 'half the usual fee'); T.check(ship.allowed, 'bookable')
  T.eq(c:shippingView(far).bases[1].id, 'home', 'the first of the bases')
  T.eq(ship.name, 'Base', 'called Base')
  T.check(not c:bookShipping('home'), 'not booked from nearby'); T.eq(c.shippingFeedback, 'You are already at your base.', 'Book goes to the base')
  -- Repairs away from home cost the usual price, and half at home.
  g.damage = 3000; c:tick(0.1)
  T.check(c:requestRepairQuote(), 'quoted'); local full = c.quote.cost
  local damage = c:inspectDamage().damage
  T.check(damage >= 3000, 'damaged'); T.eq(full, pricing.repairCost(damage, offer.price), 'the usual price away')
  F.drive(c, a, location.destination(spot, 90, 150))
  T.check(c:atHome(), 'within 200 m is home'); T.check(c:view().repairAtHome, 'the HUD says so')
  T.check(c:requestRepairQuote(), 'quoted at home'); T.eq(c.quote.cost, math.floor(full * 0.5 + 0.5), 'half price at home')
  T.check(c:view().shipping.home.here, 'Relocate says you are home')
  -- Not with a job on board.
  c.load = { good = 'food' }; T.check(c:swapProblem():find('job'), 'not with a job'); c.load = nil
  -- Swap: the stored pickup comes out with its damage owed; the Sport GT goes home with its own.
  c:fuelReading(1, 20, 60)
  local spawns = #g.spawns
  T.check(not c:swapCars(2), 'an empty slot does not swap')
  local cash2 = c:view().balance
  T.check(c:swapCars(1), 'swapped'); T.eq(#g.spawns, spawns + 1, 'the parked car spawned')
  T.eq(c:view().balance, cash2 - 250, 'a driver brought it for $250')
  T.eq(g.spawns[#g.spawns].model, 'pickup', 'the pickup'); T.eq(g.spawns[#g.spawns].config.parts.engine, 'pickup_engine_v8', 'with its parts')
  c:vehicleSpawned(); c:tick(0.1); c:tick(0.1)
  T.eq(c.ownedParts.model, 'pickup', 'driving the pickup'); T.eq(c:view().carChange, nil, 'no bill for your own car')
  T.eq(c.owedDamage, 2000, 'its repair is still owed')
  T.eq(c.storedCars[1].config.model, 'sport', 'the Sport GT is parked in its slot'); T.eq(c.storedCars[1].damage, damage, 'with its damage')
  T.eq(c.storedCars[1].value, offer.price, 'and its second-hand value'); T.eq(c.storedCars[1].km, offer.km, 'and km')
  T.near(c.storedCars[1].fuelLitres, 20, 1e-9, 'and its fuel')
  -- And back: the Sport GT keeps its second-hand value, wear and fuel.
  c:tick(0.6); c:tick(0.6)
  local fuels = #c.fuelTank.sets
  T.check(c:swapCars(1), 'swapped back'); c:vehicleSpawned(); c:tick(0.1); c:tick(0.1)
  T.eq(c.ownedParts.model, 'sport', 'driving the Sport GT'); T.eq(c.ownedParts.value, offer.price, 'worth what was paid')
  T.check(c.ownedParts.used, 'still second-hand'); T.eq(g.wears[#g.wears].km, offer.km, 'worn again')
  T.eq(#c.fuelTank.sets, fuels + 1, 'its fuel put back'); T.near(c.fuelTank.sets[#c.fuelTank.sets].litres, 20, 1e-9, 'as it was')
  T.eq(c.owedDamage, damage, 'its own repair owed'); T.eq(c.storedCars[1].config.model, 'pickup', 'the pickup is parked again')
  -- Issue 391: swapping in a parked car of the same model, read a moment early (the old car's parts), then the real
  -- one: no parts bill and no purchase.
  do
    c:tick(0.6); c:tick(0.6)
    local keep = c.storedCars[1]
    local twin = F.copy(keep)
    local parts = F.copy(g.fitted)
    local slot = next(parts)
    parts[slot] = tostring(parts[slot]) .. '_twin'
    twin.config = { model = 'sport', parts = parts }
    c.storedCars[1] = twin
    local spawn, held = g.spawnConfig, nil
    g.spawnConfig = function(self, model, config) held = { model, config }; return true end
    T.check(c:swapCars(1), 'swapped for a twin')
    c:vehicleSpawned(); c:tick(0.1); c:tick(0.1)
    g.spawnConfig = spawn
    g:spawnConfig(held[1], held[2])
    c:vehicleSpawned(); c:tick(0.1); c:tick(0.1)
    T.eq(c.pendingParts, nil, 'the twin loading a moment late is no parts bill')
    T.eq(c.pendingCar, nil, 'nor a purchase')
    T.eq(c.ownedParts.parts[slot], parts[slot], 'and it is the car driven now')
    c:tick(0.6); c:tick(0.6)
    T.check(c:swapCars(1), 'swapped back from the twin'); c:vehicleSpawned(); c:tick(0.1); c:tick(0.1)
    c.storedCars[1] = keep
  end
  -- Save keeps the home and the stored car; a reload brings both back.
  c:tick(0.6); c:tick(0.6)
  T.check(c:manualSave(), 'saved')
  local saved = io.files[c.store.slot == 'a' and A or B]
  T.eq(#saved.storedCars, 1, 'the stored car saved'); T.eq(saved.storedCars[1].config.model, 'pickup', 'the pickup')
  local r = F.controller({ io = io })
  T.eq(r.property.paid, Home.PRICE, 'home back after a reload'); T.eq(r.storedCars[1].damage, 2000, 'with the stored car')
  T.eq(r.storedCars[1].worth, 20000, 'and its worth'); T.check(r.extraCarSlot, 'and the bought slot')
  T.eq(r:carSlots(), 4, 'four slots after a reload')
  -- Without the base the bought slot doesn't count.
  r.property = nil; T.eq(r:carSlots(), 2, 'two slots without a base')
end

-- The Magnate update: a base's circle of influence around its town, sized by wealth, and the owner's
-- bonus on jobs with an end inside it.
do
  local Home = require('earthFreight/home')
  local magnate = require('earthFreight/magnate')
  local c, io, a, g = F.controller()
  g.fitted.box = 'pickup_cargo_load_box_m'
  c.now = function() return 50000 end
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  local before = {}
  for _, j in ipairs(c:view().town.jobs) do before[j.id] = j.pay end
  T.eq(c:view().home.circle, nil, 'no circle without a base')
  c.profile.progression.balance = 400000
  T.check(c:claimHome(), 'base bought')
  local v = c:view().home
  local wealth = 400000 - Home.PRICE + (c.ownedParts.value or 0) + Home.PRICE
  T.eq(v.circle.town, 'Penrith', 'around the town it is in'); T.eq(v.circle.wealth, wealth, 'cash, truck and base')
  T.eq(v.circle.radiusKm, math.floor(magnate.radiusKm(wealth, 1) + 0.5), 'sized by wealth')
  T.check(v.circle.radiusKm >= 800 and v.circle.radiusKm < 1600, 'a big circle from the start, short of full size'); T.check(v.circle.inside, 'and you are inside it')
  -- The turf bonus is switched off (magnate.BONUS_ON): your own turf pays the same as anywhere else.
  T.eq(magnate.BONUS_ON, false, 'the turf bonus is switched off')
  T.eq(v.circle.percent, nil, 'the Base tab promises no bonus')
  for _, j in ipairs(c:view().town.jobs) do
    T.eq(j.basePercent, nil, 'no base bonus on ' .. j.id); T.eq(j.pay, before[j.id], 'and the same pay on ' .. j.id)
  end
  -- Switched back on, it works as before.
  magnate.BONUS_ON = true
  v = c:view().home
  T.eq(v.circle.percent, 20, 'the owner gets up to +20%')
  T.check(v.circle.nextKm % 500 == 0 and v.circle.nextKm > v.circle.radiusKm and v.circle.nextKm <= v.circle.radiusKm + 500 and v.circle.nextWealth > wealth, 'and how to grow it')
  -- Town jobs in the circle pay about 20% more on flat ground: the bonus is half of +0.4 at each end.
  local town = 0
  for _, j in ipairs(c:view().town.jobs) do
    if not j.contract and not j.drop and j.units > 0 then
      town = town + 1
      -- About +20%: a little more where the town's region multiplier is above 1, less with one end outside.
      T.check(j.basePercent and j.basePercent >= 10 and j.basePercent <= 25, 'your base about +20% on ' .. j.id)
      T.check(math.abs(j.pay - before[j.id] * (1 + j.basePercent / 100)) <= 10 + before[j.id] * 0.006, 'and paid that much more on ' .. j.id)
    elseif j.drop then
      T.eq(j.basePercent, 20, 'an off-road drop gets +20% too')
    elseif j.contract then
      T.eq(j.basePercent, nil, 'dangerous contracts are left alone for now')
    end
  end
  T.check(town > 0, 'town jobs checked')
  magnate.BONUS_ON = false
  -- The circle never shrinks: spending leaves it as it was, and the best wealth is saved.
  local radius = v.circle.radiusKm
  c.profile.progression.balance = 0
  T.eq(c:view().home.circle.radiusKm, radius, 'spending keeps the circle')
  c:tick(0.6); c:tick(0.6)
  T.check(c:manualSave(), 'saved')
  local saved = io.files[c.store.slot == 'a' and A or B]
  T.eq(saved.property.peak, wealth, 'the best wealth saved'); T.eq(saved.property.town.name, 'Penrith', 'with the town')
  local r = F.controller({ io = io })
  T.eq(r.property.peak, wealth, 'and back after a reload')
end

-- The Base map's data and the messages when the truck crosses into or out of a turf.
do
  local Home = require('earthFreight/home')
  local c, io, a, g = F.controller()
  g.fitted.box = 'pickup_cargo_load_box_m'
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  local toasts = {}
  c.toast = function(self, kind, title, text) if title:find('turf', 1, true) then toasts[#toasts + 1] = text end end
  local d = c:baseMapData()
  T.check(d.ok, 'base map answers'); T.eq(#d.circles, 0, 'no circles without a base'); T.eq(d.turf, nil, 'and no turf')
  T.eq(d.tollPercent, nil, 'the page doesn\'t explain a toll while it is switched off')
  T.check(d.truck and d.truck.latitude == a.pose.latitude, 'the truck is on it')
  c.profile.progression.balance = 400000
  T.check(c:claimHome(), 'base bought')
  d = c:baseMapData()
  T.eq(#d.circles, 1, 'your circle'); T.check(d.circles[1].mine, 'marked as yours'); T.eq(d.circles[1].town, 'Penrith', 'around its town')
  T.check(d.turf and d.turf.mine, 'you are in your turf'); T.eq(d.turf.percent, nil, 'worth no bonus while it is off')
  T.eq(d.bonus, nil, 'and the page knows the bonus is off')
  -- A job's two ends, with whose turf each is in.
  local job
  for _, j in ipairs(c:view().town.jobs) do if not job and not j.contract and not j.drop and j.units > 0 then job = j end end
  T.check(c:takeJob(job.id), 'job taken')
  d = c:baseMapData()
  T.check(d.job and d.job.pickup and d.job.dropoff, 'both ends of the job')
  T.eq(d.job.pickup.name, 'Penrith', 'picked up in Penrith'); T.check(d.job.pickup.turf.mine and not d.job.pickup.turf.counts, 'in your turf, with no bonus to count')

  -- Crossing borders: told once the change is seen twice in a row. Before the base, the truck started outside
  -- every turf, which was said nothing about.
  local circles = c:baseCircles()
  c.baseCircles = function() return circles end
  for _ = 1, 3 do c:tick(Home.TURF_SECONDS + 0.1) end
  T.eq(toasts[1], 'You are in your turf around Penrith.', 'a new base: you are in your turf, with no bonus')
  T.eq(#toasts, 1, 'said once')
  T.check(c:view().turf and c:view().turf.mine, 'the HUD line says you are in your turf'); T.eq(c:view().turf.percent, nil, 'with no bonus')
  for k in pairs(toasts) do toasts[k] = nil end
  circles = {}
  c:tick(Home.TURF_SECONDS + 0.1)
  T.eq(#toasts, 0, 'a change seen once waits')
  c:tick(Home.TURF_SECONDS + 0.1)
  T.eq(toasts[1], 'You have left your turf.', 'leaving your turf')
  T.eq(c:view().turf, nil, 'and the HUD line goes away outside every turf')
  -- The turf toll is switched off for now: someone else's turf costs nothing.
  local magnate = require('earthFreight/magnate')
  T.eq(magnate.TOLL_ON, false, 'the turf toll is switched off')
  circles = { { latitude = a.pose.latitude, longitude = a.pose.longitude, radiusKm = 20, name = 'Penrith', owner = 'Belake' } }
  c:tick(Home.TURF_SECONDS + 0.1); c:tick(Home.TURF_SECONDS + 0.1)
  T.eq(toasts[2], "You are in Belake's turf around Penrith. No toll: deliver here as you like.", 'entering someone else\'s turf, no toll')
  T.eq(c:view().turf.owner, 'Belake', 'the HUD line names the owner'); T.eq(c:view().turf.toll, nil, 'and no toll')
  circles = {}
  c:tick(Home.TURF_SECONDS + 0.1); c:tick(Home.TURF_SECONDS + 0.1)
  for k in pairs(toasts) do toasts[k] = nil end
  -- With the toll switched back on, it says what it takes.
  magnate.TOLL_ON = true
  circles = { { latitude = a.pose.latitude, longitude = a.pose.longitude, radiusKm = 20, name = 'Penrith', owner = 'Belake' } }
  c:tick(Home.TURF_SECONDS + 0.1); c:tick(Home.TURF_SECONDS + 0.1)
  T.eq(toasts[1], "You are in Belake's turf around Penrith. Deliveries here pay 20% of their pay to Belake.", 'entering someone else\'s turf')
  T.eq(c:view().turf.owner, 'Belake', 'the HUD line names the owner'); T.eq(c:view().turf.toll, 20, 'and the toll')
  circles = {}
  c:tick(Home.TURF_SECONDS + 0.1)
  circles = { { latitude = a.pose.latitude, longitude = a.pose.longitude, radiusKm = 20, name = 'Penrith', owner = 'Belake' } }
  c:tick(Home.TURF_SECONDS + 0.1); c:tick(Home.TURF_SECONDS + 0.1)
  T.eq(#toasts, 1, 'a blip along a border says nothing')
  magnate.TOLL_ON = false
end

-- The circle's size (Magnate 4): 800 km at $250,000 on flat ground, 4× the wealth doubles the area, bigger on steep
-- ground, full size (1,600 km, the USA's size) at $4,000,000; whose turf a spot is where circles overlap; and the toll.
do
  local magnate = require('earthFreight/magnate')
  T.near(magnate.radiusKm(250000, 1), 800, 1e-9, '800 km at $250,000')
  T.near(magnate.radiusKm(1000000, 1), 800 * math.sqrt(2), 1e-9, '$1,000,000 reaches about 1,130 km')
  T.near(magnate.radiusKm(2200000, 1), 800 * (8.8 ^ 0.25), 1e-9, '$2,200,000 reaches about 1,380 km')
  T.near(magnate.radiusKm(4000000, 1), 1600, 1e-9, 'full size at $4,000,000')
  T.eq(magnate.radiusKm(9000000, 1), 1600, 'and no bigger')
  T.check(magnate.isFull(1600) and not magnate.isFull(1500), 'full size is 1,600 km')
  T.near(magnate.radiusKm(250000, 3), 800 * (3 ^ 0.25), 1e-9, 'Death Road reaches further')
  T.near(magnate.wealthFor(1600, 1), 4000000, 1e-3, 'the wealth for a size')
  T.near(magnate.wealthFor(1600, 2), 2000000, 1e-3, 'less on steep ground')
  local big = { latitude = 0, longitude = 0, radiusKm = 4000, mine = true }
  local small = { latitude = 0, longitude = 3000 / 111.195, radiusKm = 2000, owner = 'Belake' }
  local function at(km) return { latitude = 0, longitude = km / 111.195 } end
  T.eq(magnate.turf({ big, small }, at(1900)), big, 'the bigger circle pushes the border')
  T.eq(magnate.turf({ big, small }, at(2100)), small, 'to 2,000 km from it, 1,000 km from the smaller')
  T.eq(magnate.turf({ big, small }, at(2950)), small, 'a base keeps its 100 km core')
  T.eq(magnate.shareAt({ big, small }, at(10)), 0, 'the turf bonus is switched off: nothing in your own turf')
  T.eq(magnate.percent(magnate.OWNER_SHARE), 0, 'and no percent to show')
  magnate.BONUS_ON = true
  T.near(magnate.shareAt({ big, small }, at(10)), 0.4, 1e-9, 'switched on, the owner gets it in their own turf')
  magnate.BONUS_ON = false
  T.eq(magnate.shareAt({ big, small }, at(2500)), 0, 'no visitors\' bonus')
  T.eq(magnate.tollAt({ big, small }, at(2500)), nil, 'the toll is switched off: none in someone else\'s turf')
  magnate.TOLL_ON = true
  T.eq(magnate.tollAt({ big, small }, at(2500)), small, 'switched on, a toll in someone else\'s turf')
  T.eq(magnate.tollAt({ big, small }, at(10)), nil, 'none in your own')
  T.eq(magnate.tollAt({ big, small }, at(9000)), nil, 'or outside every turf')
  magnate.TOLL_ON = false
  local left, toll = magnate.afterToll(6230)
  T.eq(toll, 1250, '20% toll, to $10'); T.eq(left, 4980, 'the rest for the driver')
end

-- Parked cars need no home, up to four of them, and a parked car needs a config.
do
  local save = F.save(1)
  save.storedCars = { { config = { model = 'pickup' } } }
  T.check(P.validate(save), 'a parked car without a home loads')
  save.property = { latitude = 1, longitude = 2, paid = 250000 }
  T.check(P.validate(save), 'a home with a parked car loads')
  save.storedCars = { { name = 'x' } }
  T.eq(select(2, P.validate(save)), 'invalid_home', 'a parked car needs its config')
  save.storedCars = {}
  for i = 1, 4 do save.storedCars[i] = { config = { model = 'pickup' } } end
  T.check(P.validate(save), 'four parked cars load')
  save.extraCarSlot = true; T.check(P.validate(save), 'a bought slot loads')
  save.extraCarSlot = 'yes'; T.eq(select(2, P.validate(save)), 'invalid_home', 'a bought slot is true or nothing')
  save.extraCarSlot = nil
  save.thiefClock = { played = 4000, hour = 1, due = 5400, last = 1800 }
  T.eq(P.validate(save).thiefClock.due, 5400, 'the base thief count loads')
  save.thiefClock = { played = 4000.5 }; T.eq(select(2, P.validate(save)), 'invalid_identity', 'whole seconds only')
  save.thiefClock = { hour = 1 }; T.eq(select(2, P.validate(save)), 'invalid_identity', 'played is needed')
  save.thiefClock = nil
  save.storedCars[5] = { config = { model = 'sport' } }
  T.eq(select(2, P.validate(save)), 'invalid_home', 'no more than four')
  save.storedCars, save.property.paid = nil, -1
  T.eq(select(2, P.validate(save)), 'invalid_home', 'a home has a price')
  save.property = nil
  T.check(P.validate(save), 'saves without a home still load')
end

-- The offers themselves: fixed per town, never the same car twice, cheaper ones have more km.
do
  local U = require('earthFreight/usedCars')
  local list = {}
  for i = 1, 50 do list[i] = { model = 'm' .. i, key = 'k', value = 10000 + i * 1000, source = 'BeamNG - Official', type = 'Car' } end
  list[51] = { model = 'tr', key = 'k', value = 1, type = 'Trailer' }
  list[52] = { model = 'prop', key = 'k', value = 1, type = 'Prop' }
  list[53] = { model = 'free', key = 'k', value = 0, type = 'Car' }
  local cands = U.candidates(list)
  T.eq(#cands, 50, 'trailers, props and priceless configs left out')
  local a1, a2 = U.offers('penrith', cands), U.offers('penrith', U.candidates(list))
  T.eq(a1[1].model, a2[1].model, 'same town, same cars'); T.eq(a1[2].price, a2[2].price, 'same price')
  local differs = false
  for _, town in ipairs({ 'katoomba', 'lithgow', 'bathurst', 'orange' }) do
    local o = U.offers(town, cands)
    T.check(o[1].model ~= o[2].model, 'two different cars')
    if o[1].model ~= a1[1].model then differs = true end
    for _, x in ipairs(o) do
      T.check(x.km >= U.KM_LOW and x.km <= U.KM_HIGH, 'km in range')
      T.eq(x.price % 100, 0, 'rounded to $100')
    end
  end
  T.check(differs, 'other towns sell other cars')
  T.eq(U.look(0), 1, 'new looks new'); T.near(U.look(U.KM_HIGH), U.LOOK_WORN, 1e-9, 'high km looks worn')
  T.eq(#U.offers('x', {}), 0, 'nothing to sell, no offers')
end

-- Caught by the game's traffic police: a ticket or an arrest takes $200, never more than the player
-- has, adds a line under the game's own arrest message, and saves once the car stops. Nothing before arriving.
do
  local c, _, a = F.controller()
  a.pose = F.copy(F.PENRITH)
  local sent = {}
  c.trigger = function(name, data) sent[#sent + 1] = { name = name, data = data } end
  T.check(not c:policeAction('arrest', { mode = 1 }), 'no fine before the session starts')
  c:tick(0.1); c:vehicleSpawned(); c:tick(0.1)
  local start = c:view().balance
  T.check(not c:policeAction('start', { mode = 1 }), 'a pursuit starting costs nothing')
  T.check(not c:policeAction('evade', { mode = 2 }), 'getting away costs nothing')
  T.check(c:policeAction('arrest', { mode = 1 }), 'ticketed')
  T.eq(c:view().balance, start - Core.POLICE_FINE, '$200 taken')
  T.eq(c:view().flash.title, 'POLICE TICKET', 'the HUD says so')
  T.eq(sent[#sent].name, 'Message', "a line in the game's own message area")
  T.check(sent[#sent].data.category ~= 'traffic', "that does not replace the police's own message")
  T.eq(sent[#sent].data.msg, 'Police fine: $200 taken. You have ' .. require('earthFreight/pricing').dollars(start - 200) .. ' left.', 'with the fine and the money left')
  T.check(c.autoSave ~= nil, 'saved once the car stops')
  c:policeAction('arrest', { mode = 3 })
  T.eq(c:view().flash.title, 'ARRESTED BY THE POLICE', 'an arrest costs the same')
  c.profile.progression.balance = 50
  c:policeAction('arrest', { mode = 1 })
  T.eq(c:view().balance, 0, 'never below zero')
  T.eq(sent[#sent].data.msg, 'Police fine: $50 taken (all you had, of $200). You have $0 left.', 'only what the player had')
end

-- Where you are, by name: Earth's street, town, state and country first, the mod's own towns when
-- Earth has none.
do
  local c, io, a = F.controller()
  c:tick(0.1); c:tick(0.6)
  local w = c:view().where
  T.eq(w.title, 'Penrith', 'in a town, its name'); T.eq(w.area, 'Australia', 'and its country from the mod')
  T.eq(w.street, nil, 'no street without Earth'); T.eq(w.fromEarth, false, 'the mod filled it in')
  a.names = { street = 'High Street', place = 'Penrith', region = 'New South Wales', country = 'Australia' }
  w = c:view().where
  T.eq(w.street, 'High Street', "Earth's street"); T.eq(w.area, 'New South Wales, Australia', "Earth's state and country")
  T.check(w.fromEarth, 'from Earth')
  a.names = { street = 'Great Western Highway' }
  w = c:view().where
  T.eq(w.area, 'Australia', 'a street alone keeps the country from the mod'); T.eq(w.street, 'Great Western Highway', 'with the street')
  a.pose = { latitude = -33.75, longitude = 150.55 }; a.names = nil
  c:tick(0.6)
  w = c:view().where
  T.check(w.title:match('^%d+%.%d km [a-z-]+ of .+$') ~= nil, 'between towns, how far from the nearest: ' .. w.title)
  a.names = { place = 'Blaxland', region = 'New South Wales', country = 'Australia' }
  T.eq(c:view().where.title, 'Blaxland', "between the mod's towns, Earth's town")
  a.pose = { latitude = 23.0, longitude = 2.0 }; a.names = nil
  c:tick(0.6)
  T.eq(c:view().where.title, 'Far from any town', 'deep in the Sahara')
end

-- Trailers: bought new, hitched behind the car, loaded first, stored, brought out, sold.
do
  local TR = require('earthFreight/trailers')
  local hitched = F.garage(); hitched.fitted.hitch = 'pickup_tow_hitch'
  local c, io, a, g, w = F.controller({ garage = hitched })
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = 100000
  T.eq(c:view().trailer.owned, nil, 'no trailer to start with'); T.eq(c:view().trailer.offers, nil, 'the list is closed')
  c:openTrailers(true)
  local offers = c:view().trailer.offers
  T.eq(#offers, 1, 'only the trailers for sale, no cars or other trailers, one card each')
  T.eq(offers[1].name, 'Box utility trailer', 'by its name on the list'); T.eq(#offers[1].buys, 2, 'with boxes or with tanks')
  T.eq(offers[1].buys[1].fit, 'Boxes', 'cheapest first'); T.eq(offers[1].buys[2].price, 30000, 'at its game price')
  T.check(offers[1].buys[1].allowed, 'affordable'); T.eq(offers[1].maxKg, 600, 'the most it carries')
  T.eq(offers[1].hitch, 'ball', 'the hitch it needs'); T.eq(offers[1].hitchFound, true, 'and the car has one')
  T.check(c:buyTrailer(1), 'bought'); T.eq(c:view().balance, 95000, 'paid')
  T.eq(c.trailer.name, 'Box utility trailer with boxes', 'named with what is fitted'); T.eq(c.trailer.maxKg, 600, 'its limit kept')
  T.eq(c:view().trailer.owned.space.kg, 600, 'no job puts more on it than its limit')
  -- The rest of this test loads more than that, so it gets a bigger limit.
  c.trailer.maxKg = 5000; c:readTrailerSpace()
  local id = c.trailerOut.id
  T.eq(g.trailers[id].config, 'vehicles/boxutility/earth_freight_trailer_boxes.pc', 'spawned behind the car')
  T.check(not c:buyTrailer(2), 'not while one is out'); T.check(c.trailerFeedback:find('Store your trailer first', 1, true), 'told why')
  -- A spawn of the trailer is not a change to the car.
  c:vehicleSpawned(id); T.check(not c.partsCheckDue, 'no parts check for the trailer')
  local v = c:view().trailer
  T.check(v.owned.out and not v.owned.hitched, 'out, not hitched yet'); T.eq(v.owned.space.slots, 100, 'its space read')
  -- Unhitched, it adds nothing; hitched, its space comes first.
  local to = F.offer(c, stClair, 'parts')
  T.eq(c:jobQuote(c:board(penrith)[1]).units, 2, 'only the car (its boot) while unhitched')
  c:couplerChanged(1, id, true)
  T.check(c:view().trailer.owned.hitched, 'hitched')
  local q = c:jobQuote(c:board(penrith)[1])
  T.eq(q.units, 102, 'trailer and car'); T.eq(q.trailerUnits, 100, 'a full load fills both')
  -- A part load is shared: each carries about the same share of its room.
  T.check(c:takeJob(to, 50), 'half a load taken'); T.eq(c.load.units, 51, 'half'); T.eq(c.load.trailerUnits, 50, 'half the trailer')
  T.near(w.trailerWeights[#w.trailerWeights].kg, 50 * 12.75, 1e-9, 'its weight on the trailer'); T.eq(w.trailerWeights[#w.trailerWeights].id, id, 'that trailer')
  T.eq(w.trailerWeights[#w.trailerWeights].hitchShare, 0.12, 'centred ahead of the axles for a ball hitch')
  T.near(w.weights[#w.weights].kg, 12.75, 1e-9, 'the rest in the car')
  -- Save keeps it hitched, but not unhitched.
  c:couplerChanged(id, 1, false)
  T.check(not c:manualSave(), 'no save unhitched'); T.check(c.feedback:find('Hitch your trailer'), 'told to hitch or store')
  F.drive(c, a, stClair)
  T.check(not c:deliver(), 'not delivered unhitched'); T.check(c.tradeFeedback:find('Hitch your trailer'), 'told to hitch')
  c:couplerChanged(1, id, true)
  T.check(c:manualSave(), 'saved hitched')
  local saved = io.files[A].trailer or io.files[B].trailer
  T.eq(saved.model, 'boxutility', 'trailer saved'); T.eq(saved.stored, false, 'out'); T.eq(saved.paid, 5000, 'with its price')
  T.eq((io.files[A].load or io.files[B].load).trailerUnits, 50, 'the load in it saved')
  -- A reload brings it back out once the car is back.
  local r, _, ra, rg = F.controller({ io = io })
  ra.pose = F.copy(a.pose); r:tick(0.1); r:vehicleSpawned(); r:tick(0.1); r:tick(0.1)
  T.check(r.trailerOut ~= nil, 'trailer back out'); T.eq(rg.trailers[r.trailerOut.id].model, 'boxutility', 'the same trailer')
  T.eq(r.load.trailerUnits, 50, 'with its load')
  T.check(c:deliver(), 'delivered hitched')
  -- Storing it with a job in it: a warning first, then the load is lost and the fee charged. With no
  -- base it goes to the depot, for the depot's fee.
  T.check(c:takeJob(F.offer(c, penrith, 'parts')), 'another job'); T.check(c.load.trailerUnits > 0, 'in the trailer')
  local before = c:view().balance
  F.advance(c, TR.SETTLE_SECONDS + 0.2) -- past the jolt of hitching
  g.trailers[id].damage = 4000; F.advance(c, 1.2)
  T.check(not c:view().trailer.parkAllowed and not c:view().trailer.sendAllowed, 'no base to park it at')
  T.check(not c:storeTrailer('base'), 'not to a base it does not have'); T.check(c.trailerFeedback:find('base of operations'), 'told why')
  T.check(c:view().trailer.depotAllowed, 'the depot takes it')
  T.check(not c:storeTrailer('depot'), 'asks first'); T.eq(c:view().trailer.storeArmed, 'depot', 'warning shown')
  T.check(c.trailerFeedback:find('loses the whole load'), 'the warning says so')
  T.check(c:storeTrailer('depot'), 'stored'); T.eq(c.load, nil, 'load lost')
  T.eq(c:view().balance, before - 1000 - TR.DEPOT_FEE, 'abandon fee and depot fee charged')
  T.eq(g.trailers[id], nil, 'taken out of the world'); T.check(c:view().trailer.owned.stored, 'stored')
  T.eq(c:view().trailer.owned.at, 'depot', 'at the depot')
  -- It keeps its damage: the repair comes off the sale.
  local repair = c:view().trailer.owned.repair
  T.check(repair and repair > 0, 'stored damaged'); T.eq(c:view().trailer.owned.sale, TR.salePrice(5000, repair), '75% less the repair')
  -- Bring out works anywhere, for the depot's fee, and it still needs its repair.
  T.eq(c:view().trailer.bringOutFee, TR.DEPOT_FEE, 'what it costs to bring out')
  before = c:view().balance
  T.check(c:bringOutTrailer(), 'brought out'); T.check(c:view().trailer.owned.repair == repair, 'still damaged')
  T.eq(c:view().balance, before - TR.DEPOT_FEE, 'paid the depot')
  T.check(not c:sellTrailer(), 'only a stored trailer sells')
  T.check(c:storeTrailer('depot'), 'stored with no job, no warning')
  T.check(c:repairTrailer(), 'repaired'); T.eq(c:view().trailer.owned.repair, nil, 'nothing owed')
  T.eq(c:trailersAllowed(), 3, 'three trailer slots without a base'); T.eq(c:view().trailer.buyProblem, nil, 'a second can be bought')
  before = c:view().balance
  T.check(not c:sellTrailer(), 'asks first'); T.check(c:sellTrailer(), 'sold')
  T.eq(c:view().balance, before + 3750, 'for 75%'); T.eq(c.trailer, nil, 'gone')
  -- A trailer that disappears is taken to the depot, for free.
  T.check(c:buyTrailer(1), 'bought again'); local again = c.trailerOut.id
  before = c:view().balance
  g.trailers[again] = nil; F.advance(c, 1.2)
  T.eq(c.trailerOut, nil, 'no longer out'); T.check(c.trailer.stored, 'stored'); T.eq(c.trailer.at, 'depot', 'at the depot')
  T.eq(c:view().balance, before, 'for nothing')
  -- A trailer the player did not buy is noticed but adds nothing.
  c:couplerChanged(1, 777, true)
  T.check(c:view().trailer.foreign, 'not theirs'); T.eq(c:trailerSpace(), nil, 'no space from it')
end

-- A trailer's limit: a job fills the trailer first, up to the most it carries, then the car; the
-- trailer counts in wealth at what was paid for it.
do
  local TR = require('earthFreight/trailers')
  local c, io, a, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = 100000
  local wealth = c:wealth()
  T.check(c:buyTrailer(1), 'bought'); local id = c.trailerOut.id
  T.eq(c:wealth(), wealth, 'buying a trailer keeps wealth the same: it counts at what was paid')
  c:couplerChanged(1, id, true)
  local to = F.offer(c, stClair, 'parts')
  local q = c:jobQuote(c:board(penrith)[1])
  T.eq(q.trailerUnits, math.floor(600 / goods.get('parts').kg), 'the trailer takes up to 600 kg')
  T.eq(q.units, q.trailerUnits + 2, 'the rest goes in the car')
  -- An older save's trailer has no limit saved: the list gives it.
  T.eq(TR.limitOf('boxutility', 'vehicles/boxutility/earth_freight_trailer_fluid.pc'), 600, 'by its .pc')
  T.eq(TR.limitOf('boxutility', { partConfigFilename = 'vehicles/boxutility/earth_freight_trailer_boxes.pc' }), 600, 'or the .pc its parts came from')
  T.eq(TR.limitOf('flatbed', 'vehicles/flatbed/logs.pc'), nil, 'none for a trailer not for sale')
  T.eq(c:view().trailer.offers, nil, 'the list closes once bought')
  c.trailer.maxKg = nil
  T.eq(c:trailerLimit(), 600, 'so an older trailer gets its limit too')
  -- Hitches are read from the car's part names.
  local h = TR.hitches({ parts = { a = 'semi_fifthwheel', b = 'pickup_gooseneck_hitch', c = 'van_tow_hitch', d = 'x_pintle_hitch' } })
  T.check(h.fifthwheel and h.gooseneck and h.ball, 'fifth wheel, gooseneck and ball'); T.eq(TR.hitches(nil).ball, nil, 'none without parts')
  T.eq(h.pintle, true, 'a pintle hitch is a drawbar hitch')
  T.eq(TR.hitches({ parts = { a = 'truck_drawbeam' } }).pintle, true, 'so is a drawbeam')
  T.eq(TR.hitches({ parts = { a = 'truck_drawbeam' } }).ball, nil, 'and neither is a ball hitch')
  -- The EU tankers are drawbar trailers, with no weight on the hitch.
  T.eq(TR.hitchOf('eu_trailers', 'vehicles/eu_trailers/tanker3a.pc'), 'pintle', 'the 3 axle EU tanker takes a drawbar')
  T.eq(TR.hitchOf('eu_trailers', 'vehicles/eu_trailers/tanker2a.pc'), 'pintle', 'so does the 2 axle one')
  T.eq(TR.limitOf('eu_trailers', 'vehicles/eu_trailers/tanker2a.pc'), 16800, 'which holds 16,800 L')
  T.eq(TR.HITCH_SHARE.pintle, nil, 'a drawbar trailer puts no load on the hitch')
end

-- A load is split between the car and the trailer, each to the same share of its room.
do
  local TR = require('earthFreight/trailers')
  T.eq(TR.split(102, 102, 100), 100, 'a full load fills the trailer')
  T.eq(TR.split(51, 102, 100), 50, 'half a load: half the trailer'); T.eq(TR.split(10, 110, 100), 9, 'a tenth: a tenth of each, rounded')
  T.eq(TR.split(1, 102, 100), 1, 'one unit goes where most of the room is')
  T.eq(TR.split(60, 70, 20), 17, 'about the same share of each')
  T.eq(TR.split(60, 70, 60), 51, 'never more in the car than it holds (10)')
  T.eq(TR.split(5, 5, 0), 0, 'no trailer room: all in the car'); T.eq(TR.split(0, 10, 5), 0, 'no load')
  T.eq(TR.split(3, 3, 3), 3, 'only the trailer has room')
  T.eq(TR.hitchOf('tiltdeck', 'vehicles/tiltdeck/earth_freight_30ft_gooseneck_boxes.pc'), 'gooseneck', 'the hitch of a trailer for sale')
  T.eq(TR.hitchOf('flatbed', 'vehicles/flatbed/logs.pc'), nil, 'none for one not for sale')
  T.eq(TR.HITCH_SHARE.ball, 0.12, 'a ball hitch takes 12%'); T.eq(TR.HITCH_SHARE.fifthwheel, 0.2, 'a fifth wheel 20%')
end

-- Trailer parts are billed like car parts: a change made in the game's own parts menu opens a
-- trailer parts bill on the Garage tab. Pay keeps the parts (and adds them to the trailer's worth),
-- Undo or driving off puts the paid ones back. The weight limit stays the trailer's own.
do
  local c, io, a, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = 100000
  T.check(c:buyTrailer(1), 'trailer bought'); local id = c.trailerOut.id
  c:couplerChanged(1, id, true); c:tick(0.1)
  T.eq(c.trailerOut.parts.deck, 'flatbed_deck', 'the parts it came out with are the paid ones')
  local paid, balance = c.trailer.paid, c:view().balance
  -- The player switches into the trailer and fits a box in the parts menu, which respawns it.
  g:enter(id)
  g.trailers[id].fitted.box = 'pickup_cargo_load_box_l'
  c:vehicleSpawned(id); c:tick(0.1)
  T.eq(c.pendingCar, nil, 'not a car bill'); T.eq(c.pendingParts, nil, 'nor a car parts bill')
  local bill = c.pendingTrailerParts
  T.check(bill ~= nil, 'a trailer parts bill opens'); T.eq(bill.cost, 1500, 'the box at its price')
  T.eq(g.trailers[id].fitted.box, 'pickup_cargo_load_box_l', 'the box stays on while the bill is open')
  T.eq(g.trailerRepairs, 0, 'nothing put back')
  local v = c:view()
  T.eq(v.trailerPartsChange.cost, 1500, 'the bill is on the Garage tab'); T.check(v.trailerPartsChange.payAllowed, 'and can be paid')
  T.eq(v.trailerPartsChange.added[1].name, 'Cargo Load Box L', 'by the part\'s name')
  T.check(c.partsBill and c.partsBill.trailer, 'the bill box shows over the parts menu')
  T.check(c:payHereProblem(nil, 0) ~= nil, 'paying for a relocation waits for the bill')
  T.check(c:trailerProblem() ~= nil, 'and so do trailer moves')
  local cash = c:view().cashSound
  T.check(c:buyTrailerParts(), 'paid'); T.eq(c:view().cashSound, cash + 1, 'paying plays the cha-ching')
  T.eq(c:view().balance, balance - 1500, 'charged its price'); T.eq(c.trailer.paid, paid + 1500, 'the trailer is worth more')
  T.eq(c:trailerWorth(), paid + 1500, 'and so is the player')
  T.eq(c.pendingTrailerParts, nil, 'the bill is closed'); T.eq(g.vehicleId, 1, 'back in the truck')
  T.eq(type(c.trailer.config), 'table', 'its parts are kept'); T.eq(c.trailer.config.parts.box, 'pickup_cargo_load_box_l', 'with the box')
  T.eq(c.trailer.config.partConfigFilename, 'vehicles/boxutility/earth_freight_trailer_boxes.pc', 'naming the trailer it was sold as')
  T.eq(c:trailerLimit(), 600, 'its weight limit is still the trailer\'s')
  -- Save keeps the parts, and loading keeps them too.
  local saved = c:savedTrailer()
  local TR = require('earthFreight/trailers')
  local back = TR.clean(saved)
  T.eq(back.config.parts.box, 'pickup_cargo_load_box_l', 'a saved trailer keeps its paid parts')
  T.eq(TR.limitOf(back.model, back.config), 600, 'and its weight limit')
  -- A respawn with the paid parts opens nothing.
  c:vehicleSpawned(id); c:tick(0.1)
  T.eq(c.pendingTrailerParts, nil, 'no bill for the parts paid for')
  -- Taking the box off sells it back for 30%; Undo puts it back for free.
  balance = c:view().balance
  g:enter(id)
  g.trailers[id].fitted.box = nil
  c:vehicleSpawned(id); c:tick(0.1)
  bill = c.pendingTrailerParts
  T.check(bill ~= nil, 'a bill for taking it off'); T.eq(bill.removed[1].refund, 450, 'sold back for 30%'); T.eq(bill.cost, 0, 'never pays out')
  T.check(c:revertTrailerParts(), 'undone')
  T.eq(g.trailers[id].fitted.box, 'pickup_cargo_load_box_l', 'the paid box is back'); T.eq(g.vehicleId, 1, 'back in the truck')
  c:vehicleSpawned(id); c:tick(0.1)
  T.eq(c.pendingTrailerParts, nil, 'no bill after the undo'); T.eq(c:view().balance, balance, 'nothing charged')
  -- Driving off without paying undoes the change.
  local repairs = g.trailerRepairs
  g.trailers[id].fitted.extra = 'pickup_cargo_load_box_m'
  c:vehicleSpawned(id); c:tick(0.1)
  T.check(c.pendingTrailerParts ~= nil, 'another bill')
  F.drive(c, a, location.destination(a.pose, 0, 60))
  T.eq(c.pendingTrailerParts, nil, 'dropped after driving off'); T.eq(g.trailerRepairs, repairs + 1, 'the paid parts put back')
  T.eq(g.trailers[id].fitted.extra, nil, 'without the new box'); T.eq(c:view().balance, balance, 'and nothing charged')
  -- A trailer saved with a .pc only still loads as that setup.
  local old = TR.clean({ model = 'boxutility', name = 'Box utility trailer', paid = 6500,
    config = 'vehicles/boxutility/earth_freight_trailer_boxes.pc' })
  T.eq(old.config, 'vehicles/boxutility/earth_freight_trailer_boxes.pc', 'a .pc setup is kept as it is')
  local odd = TR.clean({ model = 'boxutility', name = 'X', paid = 1, config = { model = 'boxutility', parts = {} } })
  T.eq(type(odd.config), 'table', 'a config naming no .pc file is kept as it is')
end

-- A trailer parts bill can't be paid when the part of the job in the trailer would no longer fit.
do
  local c, io, a, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = 100000
  T.check(c:buyTrailer(1), 'trailer bought'); local id = c.trailerOut.id
  c:couplerChanged(1, id, true); c:tick(0.1)
  -- Ten crates of the job in the trailer (watched straight away: no tick, as the load is made up).
  c.load = { good = 'parts', units = 10, trailerUnits = 10, kg = 10 * goods.get('parts').kg, slots = 10 * goods.get('parts').slots }
  g.trailers[id].fitted = { deck = 'flatbed_deck', box = 'pickup_cargo_load_box_m' }
  c:vehicleSpawned(id); c:watchTrailerParts()
  T.check(c.pendingTrailerParts ~= nil, 'a bill')
  c.trailerOut.space = { slots = 0, kg = 0, litres = 0, tankKg = 0 }
  T.check(not c:buyTrailerPartsAllowed(), 'the load would not fit')
  T.check(not c:buyTrailerParts(), 'so it is not paid')
  T.check(c.trailerFeedback:find('would not fit', 1, true) ~= nil, 'and says why')
  c.load = nil
end

-- Buying a trailer from the game's vehicle menu: the pick replaces the truck, so the truck comes
-- back where it stood, and the trailer comes out behind it once it stands still, with the load it
-- was sold with taken off and a trailer bill. Buy keeps it, Undo or driving off takes it away.
do
  local TR = require('earthFreight/trailers')
  local c, io, a, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = 100000
  local truck = c.ownedParts.model
  g.carValues.flatbed, g.values.flatbed_logs, g.names.flatbed_logs, g.axleCount = 30000, 4000, 'Log load', 3
  -- Picked in place of the truck.
  g.model, g.fitted = 'flatbed', { deck = 'flatbed_deck', flatbed_load = 'flatbed_logs' }
  c:vehicleSpawned(); c:tick(0.1)
  T.eq(c.pendingCar, nil, 'not billed as a car'); T.eq(g.model, truck, 'the truck is back')
  T.check(c.trailerPick ~= nil, 'the trailer waits to come out')
  T.eq(c.trailerPick.price, 26000, 'its Value less the logs taken off'); T.eq(c.trailerPick.maxKg, 24000, '8 t on each of 3 axles')
  c:vehicleSpawned(); c:tick(0.1)
  T.eq(c.ownedParts.model, truck, 'the truck is the player\'s again'); T.eq(c.pendingCar, nil, 'with no car bill')
  F.advance(c, 3)
  T.check(c.trailerOut ~= nil, 'the trailer is out behind the truck')
  local id = c.trailerOut.id
  T.eq(g.trailers[id].model, 'flatbed', 'the trailer picked'); T.eq(g.trailers[id].fitted.flatbed_load, '', 'without its logs')
  T.eq(g.trailers[id].fitted.deck, 'flatbed_deck', 'and with the rest of it')
  local v = c:view()
  T.eq(v.trailer.bill.price, 26000, 'a trailer bill on the Garage tab'); T.check(v.trailer.bill.payAllowed, 'that can be paid')
  T.eq(v.trailer.bill.maxKg, 24000, 'saying how much it carries'); T.check(v.trailer.bill.loads, 'and that its load came off')
  T.check(c:trailerSaveProblem() ~= nil, 'no saving before it is paid for')
  local balance = v.balance
  T.check(c:buyPickedTrailer(), 'bought')
  T.eq(c:view().balance, balance - 26000, 'charged its price'); T.eq(c.trailer.paid, 26000, 'worth what was paid')
  T.eq(c.trailer.unpaid, nil, 'owned'); T.eq(c:trailerLimit(), 24000, 'with its weight limit')
  T.eq(c:view().trailer.bill, nil, 'the bill is closed')
  -- A second pick while that one is out is refused, and the truck comes back.
  g.model, g.fitted = 'dryvan', { deck = 'dryvan_body' }
  c:vehicleSpawned(); c:tick(0.1)
  T.eq(c.trailerPick, nil, 'not while a trailer is out'); T.eq(g.model, truck, 'the truck is back')
  T.check(c.trailerFeedback:find('Store your trailer', 1, true) ~= nil, 'and says why')
  c:vehicleSpawned(); c:tick(0.1)
  -- Stored, another pick (a new vehicle this time, as Spawn new does) comes out and can be undone.
  T.check(c:storeTrailer('depot'), 'stored')
  F.advance(c, 1)
  g.vehicleId, g.model, g.fitted, a.vehicle = 2, 'dryvan', { deck = 'dryvan_body' }, { id = 2, model = 'dryvan' }
  c:vehicleSpawned(2); c:tick(0.1)
  T.check(c.trailerPick ~= nil, 'picked'); T.eq(c.trailerPick.price, TR.DEFAULT_PRICE, 'a flat price when it has none')
  T.eq(c.trailerPick.maxKg, 24000, 'and 8 t an axle')
  a.vehicle = { id = 2, model = truck }; c:vehicleSpawned(2); c:tick(0.1)
  F.advance(c, 3)
  T.check(c.pendingTrailer ~= nil, 'billed'); T.eq(c.trailer.model, 'dryvan', 'in use while billed')
  T.eq(#c.spareTrailers, 1, 'the flatbed is parked')
  local out = c.trailerOut.id
  T.check(c:undoPickedTrailer(), 'undone')
  T.check(g.trailers[out] == nil, 'the trailer is taken away'); T.eq(c.trailer.model, 'flatbed', 'the flatbed is back in use')
  T.eq(#c.spareTrailers, 0, 'and no longer parked'); T.eq(c:view().balance, balance - 26000 - TR.DEPOT_FEE, 'nothing charged but the depot')
  -- Driving off without paying takes it away too.
  g.model, g.fitted, a.vehicle = 'dryvan', { deck = 'dryvan_body' }, { id = 2, model = 'dryvan' }
  c:vehicleSpawned(2); c:tick(0.1)
  a.vehicle = { id = 2, model = truck }; c:vehicleSpawned(2); c:tick(0.1)
  F.advance(c, 3)
  T.check(c.pendingTrailer ~= nil, 'billed again')
  F.drive(c, a, location.destination(a.pose, 0, 60))
  T.eq(c.pendingTrailer, nil, 'taken away after driving off'); T.eq(c.trailer.model, 'flatbed', 'the flatbed is in use again')
  -- A prop is not for sale: the truck comes back with a reason.
  g.model, g.fitted, a.vehicle = 'barrier', {}, { id = 2, model = 'barrier' }
  c:vehicleSpawned(2); c:tick(0.1)
  T.eq(c.pendingCar, nil, 'a prop is not billed'); T.eq(g.model, truck, 'the truck is back')
  T.check(c.trailerFeedback:find('not a vehicle you can buy', 1, true) ~= nil, 'and says why')
  a.vehicle = { id = 2, model = truck }; c:vehicleSpawned(2); c:tick(0.1)
  T.eq(c.pendingCar, nil, 'still no car bill')
end

-- The maths for trailers bought from the vehicle menu.
do
  local TR = require('earthFreight/trailers')
  T.eq(TR.pickKind('Trailer', 'flatbed'), 'trailer', 'a trailer'); T.eq(TR.pickKind('Car', 'dolly'), 'trailer', 'a dolly')
  T.eq(TR.pickKind('Prop', 'barrier'), 'prop', 'a prop'); T.eq(TR.pickKind('Truck', 'pickup'), nil, 'a truck is a car')
  T.check(TR.isLoad('/flatbed_load/', 'flatbed_logs'), 'logs in a load slot'); T.check(TR.isLoad('/cargo/', 'steel_coils'), 'coils')
  T.check(not TR.isLoad('/flatbed_load/', 'pickup_cargo_load_box_l'), 'cargo boxes are never a load')
  T.check(not TR.isLoad('/frame/', 'flatbed_logo'), 'only in a load slot')
  T.eq(TR.limitFor('flatbed', 'vehicles/flatbed/earth_freight_53ft_boxes.pc', 3), 19700, 'a tuned trailer keeps its limit')
  T.eq(TR.limitFor('flatbed', 'vehicles/flatbed/logs.pc', 2), 16000, '8 t an axle')
  T.eq(TR.limitFor('flatbed', nil, nil), 8000, 'one axle when not known')
  T.eq(TR.pickPrice(0), TR.DEFAULT_PRICE, 'a $0 Value gets the flat price')
  T.eq(TR.pickPrice(10000, { values = { logs = 9000 } }, { { part = 'logs' } }), 2500, 'never below a quarter of its Value')
end

-- The game's own tankers keep their tank in the Load Volume setting, with no cargo container: the
-- tank's size is that setting's most, and the axle limit does not cut it down.
do
  local TR = require('earthFreight/trailers')
  local s = TR.spaceWith({}, nil, 16000, { name = 'load_volume', max = 34000, value = 34000 })
  T.eq(s.litres, 34000, 'the Load Volume is the tank'); T.eq(s.tankKg, 34000, 'all of it carried')
  T.eq(s.slots, 0, 'no parcel room'); T.eq(s.maxKg, 16000, 'the limit kept for parcels')
  T.eq(TR.spaceWith({ { kind = 'fluid', capacity = 800 } }, nil, 600, { max = 34000 }).litres, 800, 'a container wins')
  T.eq(TR.spaceWith({ { kind = 'fluid', capacity = 800 } }, nil, 600).tankKg, 600, 'a fitted tank keeps the limit')
  T.eq(TR.spaceWith({}, nil, 16000, { max = 0 }).litres, 0, 'no setting, no tank')
  -- Hitched, a Randolph tanker bought from the vehicle menu takes a fuel run.
  local semi = F.garage(); semi.fitted.hitch = 'semi_fifthwheel'
  local c, _, _, g = F.controller({ garage = semi })
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = 100000
  T.check(c:buyTrailer(1), 'a trailer'); local id = c.trailerOut.id
  g.storage = {}
  g.trailers[id].loadVolume = { name = 'load_volume', max = 34000, value = 34000 }
  c.trailer.maxKg = 16000; c:readTrailerSpace()
  T.eq(c.trailerOut.space.litres, 34000, 'its tank read'); T.eq(c.trailerOut.space.tankKg, 34000, 'not cut to the axle limit')
  c:couplerChanged(1, id, true)
  T.eq(c:trailerSpace().litres, 34000, 'hitched, its tank counts')
end

-- Trailer slots: 3, 4 with a base, 5 with the bought trailer slot. The base keeps every
-- parked trailer, hitched and swapped for free within 200 m, sent and delivered for the haulier's
-- fee away from it; repairs there are half price; Your trailers lists the parked ones.
do
  local TR = require('earthFreight/trailers')
  local location = require('earthFreight/location')
  local c, io, a, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = 2000000
  T.eq(c:trailersAllowed(), 3, 'three trailer slots to start')
  local spot = F.copy(a.pose)
  T.check(c:buyBase(spot), 'base bought'); T.check(c:atHome(), 'at the base')
  T.eq(c:trailersAllowed(), 4, 'four with a base')
  T.check(c:buyTrailer(1), 'first trailer'); local first = c.trailerOut.id
  local v = c:view().trailer
  T.check(v.parkAllowed, 'Park at base offered'); T.check(not v.sendAllowed, 'no sending when already there')
  T.eq(c:trailerMoveFee('base'), 0, 'free at the base')
  T.check(v.buyProblem:find('Store your trailer first', 1, true), 'store before buying the next')
  local before = c:view().balance
  T.check(c:storeTrailer('base'), 'parked'); T.eq(c:view().balance, before, 'for nothing')
  T.eq(g.trailers[first], nil, 'out of the world'); T.eq(c.trailer.at, 'base', 'at the base')
  T.check(c:view().trailer.spotFree, 'the base keeps more')
  -- Two more: each one bought parks the one before it in Your trailers.
  local wealth = c:wealth()
  T.check(c:buyTrailer(1), 'second'); T.check(c:storeTrailer('base'), 'parked')
  T.check(c:buyTrailer(1), 'third')
  T.eq(#c.spareTrailers, 2, 'two parked'); T.eq(c.spareTrailers[1].at, 'base', 'at the base')
  T.eq(#c:view().trailer.spares, 2, 'listed on Your trailers'); T.eq(c:view().trailer.count, 3, 'three owned')
  T.eq(c:trailerWorth(), 15000, 'all three count'); T.eq(c:wealth(), wealth, 'buying keeps wealth the same')
  T.check(c:storeTrailer('base'), 'parked')
  T.check(c:buyTrailer(1), 'fourth with a base'); T.check(c:storeTrailer('base'), 'parked')
  T.check(not c:buyTrailer(1), 'no fifth yet'); T.check(c.trailerFeedback:find('Buy a 5th trailer slot', 1, true), 'told how')
  -- A car slot is not a trailer slot; the 5th trailer slot is bought on its own.
  c.extraCarSlot = true
  T.eq(c:trailersAllowed(), 4, 'a 4th car slot gives no trailer slot')
  local beforeSlot = c:view().balance
  T.check(c:buyTrailerSlot(), 'the 5th trailer slot bought'); T.eq(c:view().balance, beforeSlot - TR.SLOT_PRICE, 'for $100,000')
  T.eq(c:trailersAllowed(), 5, 'five with the bought slot'); T.check(not c:buyTrailerSlot(), 'only once')
  T.check(c:buyTrailer(1), 'fifth'); T.eq(#c.spareTrailers, 4, 'four parked')
  T.check(not c:view().trailer.buyAllowed, 'no sixth')
  T.check(c:view().trailer.buyProblem:find('Sell one first', 1, true), 'sell one first')
  -- Swap at the base: the one out parks, the one chosen comes out, free.
  local fourth = c.trailerOut.id
  local row = c:view().trailer.spares[2]
  T.check(row.swapShown and row.swapAllowed, 'Swap offered on each parked trailer')
  local chosen = c.spareTrailers[2]
  before = c:view().balance
  T.check(c:swapTrailers(2), 'swapped'); T.eq(c:view().balance, before, 'for nothing')
  T.eq(g.trailers[fourth], nil, 'the fourth parked'); T.eq(c.trailer, chosen, 'the chosen one in use')
  T.eq(c.spareTrailers[2].at, 'base', 'the fourth in its place'); T.eq(c.trailer.stored, false, 'out')
  T.check(not c:swapTrailers(9), 'no such trailer')
  -- Away from the base the swap is refused and Send to base charges the haulier.
  F.drive(c, a, location.destination(spot, 90, 50000))
  T.check(not c:atHome(), 'away'); T.check(not c:swapTrailers(1), 'no swap away')
  T.check(c.trailerFeedback:find('Drive to your base', 1, true), 'told to drive there')
  local d = c:homeDistance()
  local fee = TR.haulFee(d)
  T.eq(fee, 100 + math.floor(d / 1000 * 0.02 + 0.5), '$100 and 2 cents a km')
  T.check(c:view().trailer.sendAllowed, 'Send to base offered'); T.eq(c:view().trailer.haulFee, fee, 'at the haulier fee')
  before = c:view().balance
  T.check(c:storeTrailer('base'), 'sent'); T.eq(c:view().balance, before - fee, 'charged the fee')
  -- Hitch on Your trailers brings a parked one out, for the haulier's fee away from the base.
  T.eq(c:view().trailer.spares[1].hitchFee, fee, 'Hitch shows the fee')
  local wanted = c.spareTrailers[1]
  T.check(c:hitchSpareTrailer(1), 'hitched'); T.eq(c.trailer, wanted, 'that one in use')
  T.eq(c:view().balance, before - 2 * fee, 'charged again'); T.check(c.trailerOut ~= nil, 'out')
  T.check(not c:hitchSpareTrailer(1), 'not with one out')
  -- Repairs at the base cost half.
  T.check(c:storeTrailer('depot'), 'to the depot'); T.eq(c.trailer.at, 'depot', 'at the depot')
  c.trailer.damage = 4000
  local full = c:trailerRepairPrice()
  F.drive(c, a, spot)
  T.check(c:atHome(), 'back at the base'); T.eq(c:trailerRepairPrice(), math.floor(full * 0.5 + 0.5), 'half price at the base')
  T.eq(c:view().trailer.bringOutFee, TR.DEPOT_FEE, 'the depot costs the same anywhere')
  -- Use this trailer: a parked one changes places with the one in use while none is out.
  local inUse = c.trailer
  T.check(c:switchTrailer(3), 'switched'); T.eq(c.spareTrailers[3], inUse, 'the other parked in its place')
  -- Sell on Your trailers asks first, then pays 75% less its repair.
  local selling = c.spareTrailers[3]
  local price = c:view().trailer.spares[3].sale
  T.eq(price, TR.salePrice(selling.paid, require('earthFreight/pricing').repairCost(4000, selling.paid)), '75% less the repair')
  before = c:view().balance
  T.check(not c:sellSpareTrailer(3), 'asks first'); T.check(c:view().trailer.spares[3].sellArmed, 'Confirm sale shown')
  T.check(c:sellSpareTrailer(3), 'sold'); T.eq(c:view().balance, before + price, 'paid'); T.eq(#c.spareTrailers, 3, 'three parked')
  -- All saved, and loaded back.
  T.check(c:bringOutTrailer(), 'hitched from base')
  c:couplerChanged(1, c.trailerOut.id, true); c:tick(0.6); c:tick(0.6)
  T.check(c:manualSave(), 'saved')
  local saved = io.files[A].spareTrailers and io.files[A] or io.files[B]
  T.eq(#saved.spareTrailers, 3, 'the parked trailers saved'); T.eq(saved.spareTrailer, nil, 'not the old way')
  local r = F.controller({ io = io })
  r:tick(0.1)
  T.eq(#r.spareTrailers, 3, 'and loaded'); T.eq(r:trailerWorth(), c:trailerWorth(), 'all counted after loading')
  -- Selling the one in use makes the first parked one the one in use.
  T.check(c:storeTrailer('base'), 'parked again')
  local nextUp = c.spareTrailers[1]
  c:sellTrailer(); T.check(c:sellTrailer(), 'sold'); T.eq(c.trailer, nextUp, 'the first parked in use'); T.eq(#c.spareTrailers, 2, 'two parked')
end

-- Road trains: a dolly and a second trailer added behind the lead from Your trailers, each hitched
-- to the one ahead, the job split between them, parked, stored and brought back after a reload.
do
  local TR = require('earthFreight/trailers')
  local semi = F.garage(); semi.fitted.hitch = 'semi_fifthwheel'
  local c, io, a, g, w = F.controller({ garage = semi })
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = 2000000
  local spot = F.copy(a.pose)
  T.check(c:buyBase(spot), 'base bought')
  T.check(c:buyTrailer(1), 'lead bought'); local lead = c.trailerOut.id
  c.trailer.maxKg = 5000; c:readTrailerSpace()
  local box = 'vehicles/boxutility/earth_freight_trailer_boxes.pc'
  c.spareTrailers = {
    { model = 'semi_dolly', config = 'vehicles/semi_dolly/base.pc', name = 'Dolly', paid = 3000, stored = true, at = 'base' },
    { model = 'boxutility', config = box, name = 'Second', paid = 5000, stored = true, at = 'base', maxKg = 5000 },
    { model = 'boxutility', config = box, name = 'Third', paid = 5000, stored = true, at = 'base', maxKg = 5000 },
  }
  T.eq(c:trailerCount(), 3, 'a dolly takes no trailer slot')
  T.check(c:rigAddProblem(1):find('Hitch a trailer', 1, true), 'the lead must be hitched first')
  c:couplerChanged(1, lead, true); F.advance(c, TR.SETTLE_SECONDS + 0.2)
  T.check(c:rigAddProblem(2):find('Add your dolly first', 1, true), 'no second trailer without a dolly or fifth wheel')
  local rows = c:view().trailer.spares
  T.check(rows[1].dolly and rows[1].rigShown and rows[1].rigAllowed, 'Add to rig offered on the dolly')
  T.eq(rows[1].rigFee, 0, 'free at the base')
  -- The dolly, then the second trailer, each behind the end of the rig.
  local before = c:view().balance
  T.check(c:addToRig(1), 'dolly added'); T.eq(c:view().balance, before, 'for nothing at the base')
  local dolly = c.train[1].out.id
  T.eq(g.trailers[dolly].behind, lead, 'behind the lead'); T.check(c:trainVehicle(dolly), 'one of the road train')
  c:vehicleSpawned(dolly); T.check(not c.partsCheckDue, 'no parts check for it')
  T.eq(c:rigAddProblem(1), nil, 'a trailer can follow the dolly')
  T.check(c:addToRig(1), 'second trailer added'); local second = c.train[2].out.id
  T.eq(g.trailers[second].behind, dolly, 'behind the dolly')
  T.check(c:rigAddProblem(1):find('as long as it can be', 1, true), 'two behind the lead at most')
  local v = c:view().trailer
  T.eq(#v.train, 2, 'the road train listed'); T.eq(v.train[1].dolly, true, 'the dolly first')
  T.eq(#v.rig, 3, 'the rig line: lead, dolly, trailer')
  -- Each hitches to the one ahead; only hitched ones add room.
  local slots = c:trailerSpace().slots
  c:couplerChanged(lead, dolly, true); c:couplerChanged(second, dolly, true)
  T.check(c.train[1].out.hitched and c.train[2].out.hitched, 'both hitched')
  T.eq(c:trailerSpace().slots, slots + 100, 'the second trailer adds its room, the dolly none')
  -- A job is split between the trailers by each one's share of the room.
  T.check(c:takeJob(F.offer(c, stClair, 'parts')), 'a full load taken')
  T.eq(c.load.trailerUnits, 200, 'both trailers full')
  local shares = c:trainShares(200, require('earthFreight/goods').get(c.load.good))
  T.eq(shares[1] + shares[2] + shares[3], 200, 'every unit in one of them'); T.eq(shares[2], 0, 'none on the dolly')
  T.eq(shares[3], 100, 'half on the second')
  local onSecond
  for _, wt in ipairs(w.trailerWeights) do if wt.id == second then onSecond = wt end end
  T.check(onSecond and onSecond.kg > 0, 'weight set on the second trailer')
  T.check(c:rigParkProblem(1):find('Deliver your job first', 1, true), 'no parking with part of the job on it')
  T.check(c:rigAddProblem(1), 'nor adding')
  c:couplerChanged(dolly, second, false)
  T.check(c:trailerDeliveryProblem(), 'no delivery with a loaded trailer unhitched')
  T.check(not c:manualSave(), 'no save with it unhitched')
  c:couplerChanged(dolly, second, true)
  T.eq(c:trailerDeliveryProblem(), nil, 'delivers with all hitched')
  F.advance(c, TR.SETTLE_SECONDS + 0.2)
  T.check(c:manualSave(), 'saved')
  local saved = io.files[A].train and io.files[A] or io.files[B]
  T.eq(#saved.train, 2, 'the road train saved'); T.eq(saved.train[2].name, 'Second', 'in order')
  -- After a reload it comes back behind the lead, one at a time, once each is hitched.
  local r, _, ra, rg = F.controller({ io = io, garage = (function() local x = F.garage(); x.fitted.hitch = 'semi_fifthwheel'; return x end)() })
  ra.pose = F.copy(a.pose); r:tick(0.1); r:vehicleSpawned(); r:tick(0.1); r:tick(0.1)
  T.check(r.trailerOut ~= nil, 'lead back out'); T.eq(#r.trainComing, 2, 'the road train waits')
  r:couplerChanged(1, r.trailerOut.id, true); F.advance(r, TR.SETTLE_SECONDS + 0.2)
  T.eq(#r.train, 1, 'the dolly comes back first'); T.eq(rg.trailers[r.train[1].out.id].model, 'semi_dolly', 'the dolly')
  r:couplerChanged(r.trailerOut.id, r.train[1].out.id, true); F.advance(r, TR.SETTLE_SECONDS + 0.2)
  T.eq(#r.train, 2, 'then the second trailer'); T.eq(r.trainComing, nil, 'nothing left to come')
  -- Delivered, then Park takes that element and everything behind it.
  F.drive(c, a, stClair)
  T.check(c:deliver(), 'delivered')
  F.drive(c, a, spot)
  T.eq(c:rigParkProblem(1), nil, 'park allowed')
  T.check(c:parkFromRig(1), 'parked the dolly and the trailer behind it')
  T.eq(#c.train, 0, 'no road train'); T.eq(#c.spareTrailers, 3, 'both back on Your trailers')
  T.eq(c.spareTrailers[2].name, 'Dolly', 'in their order'); T.eq(c.spareTrailers[3].name, 'Second', 'front first')
  T.eq(g.trailers[dolly], nil, 'out of the world'); T.eq(g.trailers[second], nil, 'both')
  -- Storing the lead takes the road train with it.
  T.check(c:addToRig(2), 'dolly again'); T.check(c.train[1] ~= nil, 'out')
  T.check(c:storeTrailer('base'), 'lead stored'); T.eq(#c.train, 0, 'the road train went too')
  T.eq(#c.spareTrailers, 3, 'its trailers parked')
  -- The 5th slot is shown and bought on Your trailers.
  local slotsView = c:view().trailer.slots
  T.eq(slotsView.allowed, 4, 'four with a base'); T.eq(slotsView.buyPrice, TR.SLOT_PRICE, 'the 5th slot price')
  T.check(slotsView.buyAllowed, 'can be bought')
end

-- A B-double: a lead trailer with its own fifth wheel takes a second trailer with no dolly; a
-- truck with no fifth wheel cannot build a road train.
do
  local TR = require('earthFreight/trailers')
  local semi = F.garage(); semi.fitted.hitch = 'semi_fifthwheel'
  local c, _, a, g = F.controller({ garage = semi })
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = 2000000
  T.check(c:buyTrailer(1), 'lead bought'); local lead = c.trailerOut.id
  g.trailers[lead].fitted.coupler = 'btrain_fifthwheel'
  c.trailerOut.fifthWheel = nil
  c.spareTrailers = { { model = 'boxutility', config = 'vehicles/boxutility/earth_freight_trailer_boxes.pc', name = 'B', paid = 5000, stored = true, at = 'depot' } }
  c:couplerChanged(1, lead, true); F.advance(c, TR.SETTLE_SECONDS + 0.2)
  T.eq(c:rigAddProblem(1), nil, 'a second trailer on the lead trailer fifth wheel')
  local before = c:view().balance
  T.check(c:addToRig(1), 'added'); T.eq(c:view().balance, before - TR.DEPOT_FEE, 'the depot fee without a base')
  T.eq(g.trailers[c.train[1].out.id].behind, lead, 'straight behind the lead')
  -- Without a fifth wheel on the truck.
  local plain = F.garage(); plain.fitted.hitch = 'pickup_tow_hitch'
  local p = F.controller({ garage = plain })
  p:tick(0.1); p:tick(0.6); p:tick(0.6)
  p.profile.progression.balance = 2000000
  T.check(p:buyTrailer(1), 'lead bought'); p:couplerChanged(1, p.trailerOut.id, true); F.advance(p, TR.SETTLE_SECONDS + 0.2)
  p.spareTrailers = { { model = 'semi_dolly', config = 'vehicles/semi_dolly/base.pc', name = 'Dolly', paid = 3000, stored = true, at = 'depot' } }
  T.check(p:rigAddProblem(1):find('fifth wheel', 1, true), 'road trains need a semi')
  T.check(not p:addToRig(1), 'refused')
end

-- An older save's stored trailer goes to the base if there is one, else the depot; its second
-- trailer joins Your trailers.
do
  local s = F.save(1)
  s.trailer = { model = 'boxutility', config = 'vehicles/boxutility/earth_freight_trailer_boxes.pc', name = 'Old', paid = 5000, stored = true }
  local c = F.controller({ io = F.io({ [F.CONFIG] = F.config(), [A] = F.copy(s) }) })
  c:tick(0.1)
  T.eq(c.trailer.at, 'depot', 'no base: the depot')
  s.property = { latitude = 1, longitude = 2, paid = 250000 }
  s.spareTrailer = { model = 'boxutility', config = 'vehicles/boxutility/earth_freight_trailer_boxes.pc', name = 'Two', paid = 1, stored = true, at = 'base' }
  c = F.controller({ io = F.io({ [F.CONFIG] = F.config(), [A] = F.copy(s) }) })
  c:tick(0.1)
  T.eq(c.trailer.at, 'base', 'with a base: at the base')
  T.eq(#c.spareTrailers, 1, 'the old second trailer is on Your trailers'); T.eq(c.spareTrailers[1].name, 'Two', 'that one')
  local P2 = require('earthFreight/persistence')
  s.spareTrailer.stored = false
  T.eq(select(2, P2.validate(s)), 'invalid_trailer', 'a parked trailer is always stored')
  s.spareTrailer = nil
  s.spareTrailers = { { model = 'boxutility', config = 'vehicles/boxutility/earth_freight_trailer_boxes.pc', name = 'A', paid = 1, stored = true } }
  T.check(P2.validate(s), 'a list of parked trailers loads'); T.eq(#P2.validate(s).spareTrailers, 1, 'kept')
  s.spareTrailers = { 1, 2, 3, 4, 5 }; T.eq(select(2, P2.validate(s)), 'invalid_trailer', 'no more than the slots')
  s.spareTrailers = { { model = 'boxutility', name = 'A', paid = 1, stored = true } }
  s.trailer = nil; T.eq(select(2, P2.validate(s)), 'invalid_trailer', 'none parked without one in use')
end

-- A saved trailer is checked like the rest of the save.
do
  local P2 = require('earthFreight/persistence')
  local s = F.save(1)
  s.trailer = { model = 'boxutility', config = 'vehicles/boxutility/earth_freight_trailer_boxes.pc', name = 'Cargo Boxes XL', paid = 5000, stored = true }
  T.check(P2.validate(s) ~= nil, 'a stored trailer loads'); T.eq(P2.validate(s).trailer.paid, 5000, 'its price kept')
  s.trailer.paid = -1
  local ok, why = P2.validate(s); T.eq(ok, nil, 'a bad price is refused'); T.eq(why, 'invalid_trailer', 'and says why')
end

-- The start page's Your truck card and career: the car once the player is in it, its worth, the
-- repair it needs now and how far it is along the Rust Bucket to Rig line.
do
  local W = require('earthFreight/workshop')
  T.eq(W.climb(W.RUST_VALUE), 0, 'the starter is a rust bucket'); T.eq(W.climb(W.RIG_VALUE), 1, 'a rig is at the end')
  T.eq(W.climb(W.RIG_VALUE * 10), 1, 'and no further'); T.eq(W.climb(1000), 0, 'nor below the start')
  local mid = W.climb(math.sqrt(W.RUST_VALUE * W.RIG_VALUE)); T.check(math.abs(mid - 0.5) < 1e-9, 'halfway by value on a log scale')
  T.eq(W.climb(nil), nil, 'unknown worth, no marker'); T.eq(W.climb(0 / 0), nil, 'nor for a bad number')
  local c, io, a, g = F.controller()
  a.pose = F.position(-33.9, 151.2); g.starter = { engine = 'burnside_engine_i6' }
  c:tick(0.1)
  T.eq(c:view().car, nil, 'no card before the player is in their car')
  T.eq(c:view().career.jobsDone, 0, 'no jobs yet'); T.eq(c:view().career.contractsDone, 0, 'no dangerous roads yet')
  T.eq(c:view().career.contractsTotal, #contracts.LIST, 'out of every dangerous road')
  a.pose = F.copy(F.PENRITH); c:tick(0.1); c:vehicleSpawned(); c:tick(0.1)
  local card = c:view().car
  T.check(card ~= nil, 'the card once in the starter car'); T.eq(card.value, 3500, 'its worth')
  T.eq(card.repair, 0, 'no damage'); T.eq(card.preview, nil, 'no picture where the garage has none')
  T.eq(card.climb, W.climb(3500), 'on the line by its worth')
  g.preview = function(_, model, config) return '/vehicles/' .. model .. '/picture.jpg' end
  T.eq(c:view().car.preview, '/vehicles/burnside/picture.jpg', 'the picture from the garage')
  g.preview = function() error('changed') end
  T.eq(c:view().car.preview, nil, 'a broken picture lookup leaves the card without one')
  g.damage = 5000; c:tick(0.1)
  T.check(c:view().car.repair > 0, 'damage shows as the repair it needs')
end

-- Parts count in what the truck is worth: on the Your truck card, in repairs and the trade-in,
-- in wealth and in the worth saved for a server's leaderboard.
do
  local Workshop, pricing = require('earthFreight/workshop'), require('earthFreight/pricing')
  local g = F.garage()
  g.fitted = { engine = 'pickup_engine_v8', intake = 'pickup_intake_stock' }
  -- The config the pickup came as fits the stock intake.
  function g:stockParts(snapshot) return { engine = 'pickup_engine_v8', intake = 'pickup_intake_stock' } end
  local c, io = F.controller({ garage = g })
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  T.eq(c:view().car.value, 20000, 'a stock car is worth its price')
  local tradeBefore = c:tradeIn(0)
  local wealthBefore = c:wealth()
  g:fit('intake', 'pickup_intake_race'); c:vehicleSpawned(); c:tick(0.1)
  local paid = c:view().partsChange.cost
  T.check(c:buyParts(), 'race intake bought')
  local worth = 20000 + 800 - 100
  T.eq(c:view().car.value, worth, 'worth its price plus the part, less the stock part it replaced')
  T.eq(c:carValueOf(c.ownedParts.id), worth, 'repairs are priced from it')
  T.eq(c:view().car.climb, Workshop.climb(worth), 'and it moves up the Rust Bucket to Rig line')
  T.eq(c:tradeIn(0), tradeBefore + math.floor((800 - 100) * pricing.CAR_TRADE_IN_SHARE + 0.5), 'the trade-in counts the part')
  T.eq(c:wealth(), wealthBefore - paid + 700, 'wealth keeps the part, less the stock one sold back for less')
  T.check(c:manualSave(), 'saved'); T.eq(io.files[A].vehicle.worth, worth, 'the worth saved for the leaderboard counts the part')
  T.eq(io.files[A].vehicle.value, nil, 'while a new car still saves no price of its own')
end

-- A photo of the player's car after parts are paid for, shown on the Your truck card.
do
  local c, _, a, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  local photos, files, removed = 0, {}, {}
  g.takePhoto = function() photos = photos + 1; files.pickup = '/vehicles/pickup/earth_freight_my_truck.jpg'; return true end
  g.photo = function(_, model) return files[model] end
  g.removePhoto = function(_, model) removed[#removed + 1] = model; files[model] = nil end
  c:mount(true)
  T.check(c:view().car.preview == nil, 'no photo before one is taken')
  g:fit('box', 'pickup_cargo_load_box_m'); c:vehicleSpawned(); c:tick(0.1)
  c:tick(5); T.eq(photos, 0, 'no photo while a bill is open')
  T.check(c:buyParts(), 'box bought')
  c:tick(0.5); T.eq(photos, 0, 'not straight away: the menus close first')
  c:mount(true); c:tick(3); c:mount(true); c:tick(0.1)
  T.eq(photos, 1, 'taken once the car has stood a moment')
  c:tick(5); T.eq(photos, 1, 'and only once')
  local card = c:view().car
  T.check(card.preview:find('^/vehicles/pickup/earth_freight_my_truck%.jpg%?v='), 'the card shows the photo, fetched afresh')
  g.takePhoto = function() return false, 'photo_unavailable' end
  c:photoSoon(); c:mount(true); c:tick(3.5); c:mount(true); c:tick(0.1)
  T.check(c:view().car.preview:find('earth_freight_my_truck'), 'a failed photo keeps the last one')
  T.check(c.photoAt == nil, 'and is not retried every frame')
end

-- The Garage's service bay shows the player's own truck as soon as possible: a photo is taken once the car they
-- are in stands still, with no bill needed (a new game, a loaded save), and again after a repair.
do
  local c, _, a, g = F.controller()
  local photos = 0
  g.takePhoto = function() photos = photos + 1; return true end
  g.photo = function(_, model) return photos > 0 and ('/vehicles/' .. model .. '/earth_freight_my_truck.jpg') or nil end
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c:mount(true); c:tick(3.5); c:mount(true); c:tick(0.1)
  T.eq(photos, 1, 'a photo of the starting car with no bill')
  T.check(c:view().car.preview:find('earth_freight_my_truck'), 'the bay shows it')
  c:mount(true); c:tick(5); c:mount(true); c:tick(0.1)
  T.eq(photos, 1, 'and only once for that car')
  g.damage = 4000; c:tick(0.1); c:addMoney(50000)
  c:requestRepairQuote(); c:tick(0.1)
  T.check(c:repairVehicle(), 'repaired')
  g.damage = 0; c:vehicleSpawned(); c:tick(0.1)
  c:mount(true); c:tick(3.5); c:mount(true); c:tick(0.1)
  T.eq(photos, 2, 'taken again of the mended truck')
end

-- Another car of the same model: the last car's photo goes, so the card never shows the wrong car.
do
  local c, _, a, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  local files, removed = { pickup = '/vehicles/pickup/earth_freight_my_truck.jpg' }, {}
  g.photo = function(_, model) return files[model] end
  g.removePhoto = function(_, model) removed[#removed + 1] = model; files[model] = nil end
  g.takePhoto = function() return true end
  T.check(c:view().car.preview:find('earth_freight_my_truck'), 'the photo of the pickup')
  c:addMoney(50000)
  g.vehicleId, a.vehicle = 2, { id = 2, model = 'pickup' }; c:tick(0.1)
  T.check(c:view().carChange ~= nil, 'another pickup billed')
  T.check(c:buyCar(), 'bought'); T.eq(removed[1], 'pickup', 'the old pickup photo removed')
  T.eq(c:view().car.preview, nil, 'no photo of the old car on the new one')
  -- A different model takes the old one's photo with it too.
  files.pickup = '/vehicles/pickup/earth_freight_my_truck.jpg'; removed = {}
  g.vehicleId, g.model, a.vehicle = 3, 'sport', { id = 3, model = 'sport' }; c:tick(0.1)
  T.check(c:buyCar(), 'sport bought'); T.eq(removed[1], 'pickup', 'the pickup photo removed')
  T.eq(removed[2], 'sport', 'and any old sport photo')
end

-- The car of the last save is on the start page the moment the game loads, before the player is
-- back at it: its name, worth, picture, the repair it was saved with and its cargo space. Once the
-- player is back, the car itself takes over with the same name.
do
  local c, io, a, g = F.controller()
  local parts = g.parts
  g.parts = function(self, id)
    local snapshot, why = parts(self, id)
    if snapshot and snapshot.model == 'pickup' then snapshot.name = 'Pickup D15' end
    return snapshot, why
  end
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  g:fit('box', 'pickup_cargo_load_box_m'); c:vehicleSpawned(); c:tick(0.1)
  T.check(c:buyParts(), 'box bought'); c:tick(0.6); c:tick(0.6)
  g.damage = 4000; c:tick(0.1)
  T.check(c:manualSave(), 'saved'); T.eq(io.files[A].vehicle.name, 'Pickup D15', 'the name saved with the car')
  local fresh = F.garage()
  local r = F.controller({ io = io, garage = fresh, adapter = F.adapter(F.position(-33.9, 151.2)) })
  fresh.preview = function(_, model) return '/vehicles/' .. model .. '/d15.jpg' end
  r:tick(0.1)
  T.check(not r:view().arrived, 'not back at the save yet')
  local card = r:view().car
  T.check(card ~= nil, 'the saved car shown straight away'); T.eq(card.name, 'Pickup D15', 'by its name')
  T.eq(card.value, 20000, 'its worth'); T.eq(card.preview, '/vehicles/pickup/d15.jpg', 'its picture')
  T.check(card.repair > 0, 'the repair it was saved with'); T.eq(card.climb, require('earthFreight/workshop').climb(20000), 'on the line')
  T.eq(r:view().space.slots, 4, 'its cargo box'); T.check(not r:view().space.boot, 'not just the boot')
  fresh.photo = function(_, model) return '/vehicles/' .. model .. '/earth_freight_my_truck.jpg' end
  T.check(r:view().car.preview:find('^/vehicles/pickup/earth_freight_my_truck%.jpg%?v='), 'our photo of it, once there is one')
  r.adapter.pose = F.copy(F.PENRITH); r:tick(0.1); r:vehicleSpawned(); r:tick(0.1)
  T.check(r:view().arrived, 'back at the save'); T.eq(r.ownedParts.name, 'Pickup D15', 'the car keeps its name')
  T.eq(r:view().car.name, 'Pickup D15', 'and the card still says it')
  -- A new game shows no saved car: the starter is waiting.
  local n = F.controller({ adapter = F.adapter(F.position(-33.9, 151.2)) })
  n:tick(0.1); T.eq(n:view().car, nil, 'nothing saved, nothing shown')
end

-- Saved car configs list their parts, or only a parts tree; either gives the parts for the card.
do
  local W = require('earthFreight/workshop')
  T.eq(W.configParts({ parts = { box = 'pickup_cargo_load_box_m' } }).box, 'pickup_cargo_load_box_m', 'the parts list')
  local tree = W.configParts({ partsTree = { chosenPartName = 'pickup', path = '/', children = {
    box = { chosenPartName = 'pickup_cargo_load_box_m', path = '/box/' } } } })
  T.eq(tree['/box/'], 'pickup_cargo_load_box_m', 'read from the tree'); T.eq(tree['/'], 'pickup', 'with the body')
  T.check(next(W.configParts(nil)) == nil, 'no config, no parts')
end


-- New game with a damaged car: the repair it needed belongs to the old game. Teleporting to the
-- start resets the old car on the way, and the fresh starter car owes nothing.
do
  local c, io, a, g = F.controller()
  a.pose = F.copy(F.PENRITH); c:tick(0.1); c:vehicleSpawned(); c:tick(0.6); c:tick(0.6)
  g.damage = 5000; c:tick(0.1)
  -- A reset in the old game leaves its repair owed, and Save keeps it.
  c:vehicleReset(1); g.damage = 0; c:tick(0.1); c:tick(0.1)
  T.eq(c.owedDamage, 5000, 'owed in the old game'); T.check(c:manualSave(), 'saved')
  g.damage = 3000; c:tick(0.1)
  c:newGame(); T.check(c:newGame(), 'new game')
  T.eq(c.owedDamage, 0, 'nothing owed in the new game'); T.eq(c:view().repairOwed, nil, 'no repair owed on the Garage tab')
  -- Off to the map and back to Penrith: Earth's teleport resets the old car on the way.
  a.pose = F.position(-33.9, 151.2); c:tick(0.1)
  c:vehicleReset(1); g.damage = 0; c:tick(0.1); c:tick(0.1)
  T.eq(c.owedDamage, 0, 'resetting the old car on the way owes nothing')
  a.pose = F.copy(F.PENRITH); c:tick(0.1)
  T.eq(#g.spawns, 2, 'a fresh starter car'); c:vehicleSpawned(); c:tick(0.6); c:tick(0.6)
  T.eq(c.owedDamage, 0, 'the starter car owes nothing'); T.eq(c:view().repairOwed, nil, 'no repair owed')
  T.check(not (c:view().flash and c:view().flash.title == 'REPAIR STILL OWED'), 'no repair warning')
  T.check(c:manualSave(), 'saved'); T.eq(F.controller({ io = io }).owedDamage, 0, 'the save owes no repair')
  local card = c:view().car
  if card then T.eq(card.repair, 0, 'the start page card shows no repair') end
end

-- A player who has never put the HUD on screen is told how, once: an OK pop-up with the steps, never again.
do
  local function watched(options)
    options = options or {}
    options.io = options.io or F.io({ [F.CONFIG] = F.config(), [F.HUD_HINT_FILE] = false })
    local c, io = F.controller(options)
    c.toasts, c.dialogs = {}, {}
    c.trigger = function(name, data)
      if name == 'toastrMsg' then c.toasts[#c.toasts + 1] = data end
      if name == 'showConfirmationDialog' then c.dialogs[#c.dialogs + 1] = data end
    end
    return c, io
  end
  local function steps(c)
    local n = 0
    for _, e in ipairs(c.dialogs) do if e.title == Core.HUD_HINT_TITLE then n = n + 1 end end
    for _, e in ipairs(c.toasts) do if e.title == Core.HUD_HINT_TITLE then n = n + 1 end end
    return n
  end
  T.eq(F.HUD_HINT_FILE, Core.HUD_HINT_FILE, 'the tests know where it is remembered')
  local c, io = watched()
  F.advance(c, Core.HUD_HINT_SECONDS - 1)
  T.eq(steps(c), 0, 'not straight away')
  F.advance(c, 2)
  T.eq(steps(c), 1, 'no HUD for a while: a pop-up says how to add it')
  local d = c.dialogs[1]
  T.check(d.text:find('+ Add app', 1, true) ~= nil, 'with the steps')
  T.check(d.text:find('"Worldwide Trucking HUD"', 1, true) ~= nil, 'naming the HUD as the HUD Apps menu does')
  T.check(d.text:find('only shows once', 1, true) ~= nil, 'and saying it shows once')
  T.eq(#d.buttons, 1, 'one button'); T.eq(d.buttons[1].label, 'OK', 'OK')
  T.eq(#c.toasts, 0, 'not a corner pop-up')
  F.advance(c, 600)
  T.eq(steps(c), 1, 'never again, however long the HUD is missing')
  c:endMission(); c:reload()
  F.advance(c, Core.HUD_HINT_SECONDS * 3)
  T.eq(steps(c), 1, 'nor on a new level')
  local again = watched({ io = io })
  F.advance(again, Core.HUD_HINT_SECONDS * 3)
  T.eq(steps(again), 0, 'nor after a restart: it is remembered')

  c = watched()
  F.advance(c, 5)
  c:mount(true)
  F.advance(c, 600)
  T.eq(steps(c), 0, 'a player with the HUD on screen is never told')

  local adapter = F.adapter(); adapter.valid, adapter.reason = false, 'earth_missing'
  c = watched({ adapter = adapter })
  F.advance(c, Core.HUD_HINT_SECONDS * 3)
  T.eq(steps(c), 0, 'nor on a level without BeamNG.Earth')

  -- The dialog can't be shown: the steps in the corner instead, still once.
  c = watched()
  c.trigger = function(name, data)
    if name == 'showConfirmationDialog' then error('no dialog') end
    if name == 'toastrMsg' then c.toasts[#c.toasts + 1] = data end
  end
  F.advance(c, Core.HUD_HINT_SECONDS + 1)
  T.eq(#c.toasts, 1, 'a corner pop-up instead')
  T.check(c.toasts[1].msg:find('.Earth (edit layout)', 1, true) ~= nil, 'playing alone: the .Earth layout')
  F.advance(c, 600)
  T.eq(#c.toasts, 1, 'once')

  -- On a server, not while the career is on its way (the join is still settling), then the BeamMP layout.
  local mp = { inSession = function() return true end, send = function() end, listen = function() return true end,
    encode = function() return '' end, decode = function() return {} end }
  c = watched({ multiplayer = mp })
  F.advance(c, Core.HUD_HINT_SECONDS + 1)
  T.eq(steps(c), 0, 'not while the server is still answering')
  F.advance(c, 30)
  T.eq(steps(c), 1, 'then on a server too')
  T.check(c.dialogs[1].text:find('BeamMP (edit layout)', 1, true) ~= nil, 'on a server: the BeamMP layout')

  -- The layout the game has up is named as the HUD Apps menu shows it, whatever it is.
  for name, title in pairs({ beammp = 'BeamMP', beamngEarthMP = '.Earth multiplayer', beamngEarth = '.Earth', My_Layout = 'My_Layout' }) do
    c = watched({ layout = function() return name end })
    F.advance(c, Core.HUD_HINT_SECONDS + 1)
    T.check(c.dialogs[1].text:find(title .. ' (edit layout)', 1, true) ~= nil, name .. ' is shown as ' .. title)
    T.check(c.dialogs[1].text:find('another layout', 1, true) ~= nil, 'and that each layout has its own apps')
  end
  c = watched({ layout = function() error('no game state') end })
  F.advance(c, Core.HUD_HINT_SECONDS + 1)
  T.check(c.dialogs[1].text:find('.Earth (edit layout)', 1, true) ~= nil, 'unknown: the usual one')
  c = watched({ layout = function() return '  ' end })
  F.advance(c, Core.HUD_HINT_SECONDS + 1)
  T.check(c.dialogs[1].text:find('.Earth (edit layout)', 1, true) ~= nil, 'blank: the usual one')
end

-- With the game's layouts at hand, the HUD is added for the player with one press, on the layout that's up.
do
  local function layouts(current)
    local l = { now = current, added = {} }
    l.current = function() return l.now and F.copy(l.now) end
    l.add = function(filename, app, placement)
      if l.fails then return false end
      l.added[#l.added + 1] = { filename = filename, app = app, placement = F.copy(placement) }
      l.now.has = true
      return true
    end
    return l
  end
  local function watched(options)
    options = options or {}
    options.io = options.io or F.io({ [F.CONFIG] = F.config(), [F.HUD_HINT_FILE] = false })
    local c, io = F.controller(options)
    c.toasts, c.dialogs = {}, {}
    c.trigger = function(name, data)
      if name == 'toastrMsg' then c.toasts[#c.toasts + 1] = data end
      if name == 'showConfirmationDialog' then c.dialogs[#c.dialogs + 1] = data end
    end
    return c, io
  end
  local function titled(c, title)
    local n = 0
    for _, e in ipairs(c.toasts) do if e.title == title then n = n + 1 end end
    return n
  end
  local bmp = { filename = '/settings/ui_apps/layouts/default/beammp.uilayout.json', title = 'BeamMP', has = false }
  local l = layouts(F.copy(bmp))
  local c = watched({ layouts = l })
  F.advance(c, Core.HUD_HINT_SECONDS + 1)
  T.eq(#c.dialogs, 1, 'a pop-up asks to add the HUD')
  T.eq(titled(c, Core.HUD_HINT_TITLE), 0, 'instead of the steps')
  local d = c.dialogs[1]
  T.eq(d.title, Core.HUD_ASK_TITLE, 'its title')
  T.check(d.text:find('<b>BeamMP</b> layout', 1, true) ~= nil, 'naming the layout that is up')
  T.check(d.text:find('only asks once', 1, true) ~= nil, 'saying it asks once')
  T.eq(#d.buttons, 2, 'two buttons')
  T.eq(d.buttons[2].label, 'Add the HUD', 'Add the HUD')
  T.check(d.buttons[2].luaCallback:find('earthFreight_core.addHud(true)', 1, true) ~= nil, 'which adds it')
  T.eq(d.buttons[1].label, 'No thanks', 'No thanks')
  T.check(d.buttons[1].luaCallback:find('earthFreight_core.addHud(false)', 1, true) ~= nil, 'which does not')
  F.advance(c, 600)
  T.eq(#c.dialogs + titled(c, Core.HUD_HINT_TITLE), 1, 'nothing more while it waits for an answer')
  T.check(c:addHud(true), 'Add the HUD')
  T.eq(#l.added, 1, 'the HUD is added once')
  T.eq(l.added[1].filename, bmp.filename, 'to the layout that is up')
  T.eq(l.added[1].app, Core.HUD_APP, 'the trucking HUD')
  for k, v in pairs(Core.HUD_PLACEMENT) do T.eq(l.added[1].placement[k], v, 'where the HUD Apps menu puts it: ' .. k) end
  T.eq(titled(c, Core.HUD_ADDED_TITLE), 1, 'and a pop-up says so')
  T.check(c:addHud(true), 'a second press is fine'); T.eq(#l.added, 1, 'and adds nothing more')

  -- Already on the layout that's up: never asked, even if it is slow to show.
  l = layouts({ filename = 'a', title = '.Earth', has = true })
  c = watched({ layouts = l })
  F.advance(c, 600)
  T.eq(#c.dialogs + #c.toasts, 0, 'a player who has the HUD on this layout is never asked')

  -- No thanks: nothing more, on this layout or another (joining a server), nor after a restart.
  l = layouts({ filename = 'earth', title = '.Earth', has = false })
  local io
  c, io = watched({ layouts = l })
  F.advance(c, Core.HUD_HINT_SECONDS + 1)
  T.eq(#c.dialogs, 1, 'asked')
  T.eq(c:addHud(false), false, 'No thanks'); T.eq(#l.added, 0, 'adds nothing')
  F.advance(c, 600)
  T.eq(#c.dialogs + #c.toasts, 1, 'nothing more')
  c:endMission(); c:reload()
  l.now = { filename = 'mp', title = 'BeamMP', has = false }
  F.advance(c, Core.HUD_HINT_SECONDS + 1)
  T.eq(#c.dialogs + #c.toasts, 1, 'another layout: not asked again')
  c = watched({ layouts = l, io = io })
  F.advance(c, Core.HUD_HINT_SECONDS + 1)
  T.eq(#c.dialogs + #c.toasts, 0, 'after a restart: not asked again')

  -- Adding fails: the steps instead.
  l = layouts({ filename = 'earth', title = '.Earth', has = false }); l.fails = true
  c = watched({ layouts = l })
  F.advance(c, Core.HUD_HINT_SECONDS + 1)
  T.eq(c:addHud(true), false, 'not added')
  T.eq(titled(c, Core.HUD_HINT_TITLE), 1, 'the steps straight away')
  T.check(c.toasts[1].msg:find('could not be added', 1, true) ~= nil, 'saying it could not be added')

  -- The game's layouts throwing, or with no layout up: the steps, as without them.
  c = watched({ layouts = { current = function() error('broken') end, add = function() return false end } })
  F.advance(c, Core.HUD_HINT_SECONDS + 1)
  T.eq(#c.dialogs, 1, 'one pop-up'); T.eq(c.dialogs[1].title, Core.HUD_HINT_TITLE, 'with the steps')

  -- A layout title can't put markup in the pop-up.
  l = layouts({ filename = 'x', title = '<script>x</script>', has = false })
  c = watched({ layouts = l })
  F.advance(c, Core.HUD_HINT_SECONDS + 1)
  T.check(c.dialogs[1].text:find('<script>', 1, true) == nil, 'markup taken out')
end

-- Online, the server is told whether the HUD is on screen, each time that changes, for its chat reminders.
do
  local sent = {}
  local mp = { inSession = function() return true end, listen = function() return true end,
    send = function(event, text) if event == 'wwtcHud' then sent[#sent + 1] = text:find('"on":true', 1, true) ~= nil end end,
    encode = function(t) return '{"on":' .. tostring(t.on) .. '}' end, decode = function() return {} end }
  local c = F.controller({ multiplayer = mp })
  c.mp.state = 'server'; c:reload()
  F.advance(c, Core.HUD_HINT_SECONDS - 1)
  T.eq(#sent, 0, 'nothing while the HUD may still be coming')
  F.advance(c, 2)
  T.eq(sent[1], false, 'missing: off')
  F.advance(c, 240)
  T.eq(#sent, 1, 'said once')
  c:mount(true); c:tick(0.1)
  T.eq(sent[2], true, 'on screen: on'); T.eq(#sent, 2, 'once')
  c.mp.state = 'local'; c.hudSent = nil; c:tick(0.1)
  T.eq(#sent, 2, 'nothing to a server without the plugin')
end

-- The game's name tags are kept off, and turned off again if the player turns them on.
do
  local on, calls = true, 0
  local c = F.controller({ nametagsOff = function() calls = calls + 1; local was = on; on = false; return was end })
  c:tick(0.1)
  T.eq(on, false, 'name tags off straight away')
  on = true
  F.advance(c, 3)
  T.eq(on, false, 'turned on in Options: off again within a few seconds')
  T.check(calls <= 4, 'checked every 2 s, not every frame (' .. calls .. ')')
end

-- The help page's numbers come from the game's own rules, so its text matches the prices in play.
do
  local c = F.controller()
  c:tick(0.1)
  local rules = c:view().rules
  T.eq(rules.robberMinKm, 5, 'how long a job robbers come for')
  T.eq(rules.robberTake, nil, 'what robbers take is never on the help page')
  T.eq(rules.basePrice, '$250,000', 'what a base costs')
  T.eq(rules.driveFee, '$250', 'what Drive costs')
  T.eq(rules.empSeconds, 20, 'EMP charge time')
  T.eq(rules.online, false, 'single player is not online')
end

-- The special delivery (special.lua): hidden unless shown, bought with the player's own money, moved to the
-- Rub' al Khali with a free full tank, paid PAY_TIMES the cost at the shed. Give up loses the lot and goes back.
do
  local special = require('earthFreight/special')
  local function specialRows(c)
    local out = {}
    for _, j in ipairs(c:view().town.jobs) do if j.contract and j.contract.special then out[#out + 1] = j end end
    return out
  end
  T.eq(special.OPEN, false, 'switched off for now (MadMerick, 17 Dec)')
  special.OPEN = true
  T.near(location.distance(special.START, special.FINISH), 20000, 1, 'the shed is 20 km from the start')
  T.near((location.bearing(special.START, special.FINISH) + 180) % 360 - 180, 0, 1e-6, 'due north')
  T.check(special.visible(true, false, false) and special.visible(false, false, false), 'shown to everyone, online or not')
  special.OPEN = false
  T.check(special.visible(true, true, false) and not special.visible(true, false, true), 'hidden: online, admins only, the switch does not count')
  T.check(special.visible(false, false, true) and not special.visible(false, false, false), 'hidden: in single player, the switch')
  special.OPEN = true -- the rest of the run is tested as if open; put back to false at the end of this block
  for _, g in ipairs(goods.carried()) do T.check(not g.special, g.id .. ': precursors are never posted on a board') end

  local desertRunRocks = require('earthFreight/desertRun')
  local cargo = require('earthFreight/cargo')
  -- Open: on every board, no switch needed.
  local h = F.controller(); h:tick(0.1); h:tick(0.6); h:tick(0.6)
  T.eq(#specialRows(h), 2, 'on the board without the switch')

  -- Shown with the switch in config.json.
  local cfg = F.config(); cfg.specialDelivery = true
  local io = F.io({ [F.CONFIG] = cfg })
  local c, _, a, g, _, f = F.controller({ io = io })
  -- A crate weighs more than the boot holds (MadMerick, 28 Nov: 4 times heavier), so the car gets an L box.
  T.eq(goods.get('precursors').kg, 85, 'a crate weighs 85 kg'); T.eq(special.unitPrice(goods.get('precursors')), 510, 'and costs $510')
  T.eq(special.unitPrice(goods.get('precursors_fluid')), 51, '10 litres of liquid cost $51, the same $6 a kg')
  T.eq(special.maxUnits(goods.get('precursors')), 294, 'a full run is 294 crates')
  -- A full run needs 10 XL boxes (MadMerick, 28 Nov): 9 hold too little.
  local xl = cargo.box('cargo_load_box_xl')
  T.check(cargo.fits({ slots = 10 * xl.slots, kg = 10 * xl.kg }, goods.get('precursors')) >= 294, '10 XL boxes take a full run')
  T.check(cargo.fits({ slots = 9 * xl.slots, kg = 9 * xl.kg }, goods.get('precursors')) < 294, '9 do not')
  T.eq(cargo.fits(cargo.capacity(nil), goods.get('precursors')), 0, 'the boot takes no crate')
  g.fitted.box = 'pickup_cargo_load_box_l'
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = 1000000
  local rows = specialRows(c)
  T.eq(#rows, 2, 'solid and fluid cards'); T.eq(rows[1].goodId, 'precursors', 'solid first')
  local row = rows[1]
  T.check(row.units > 0 and row.allowed, 'the car can carry crates')
  local unit = special.unitPrice(goods.get('precursors'))
  T.eq(row.contract.unitPrice, unit, 'the price of a unit'); T.eq(row.contract.cost, unit * row.units, 'and of a full load')
  T.eq(row.pay, row.contract.cost * special.PAY_TIMES, 'pays 6 times the cost'); T.eq(row.contract.fee, nil, 'no relocation fee')
  T.check(c:takeJob(row.id), 'bought'); local cost = c.load.cost
  T.eq(cost, unit * c.load.units, 'what the load cost'); T.eq(c.load.pay, cost * special.PAY_TIMES, 'pays 6 times that')
  T.eq(c:view().balance, 1000000 - cost, 'paid for with the player\'s own money')
  T.near(a.teleports[#a.teleports].latitude, special.START.latitude, 1e-9, 'Earth takes the car to the start')
  T.check(c.load.back ~= nil, 'remembers where it was taken')
  T.check(c:view().giveUp ~= nil and not c:view().giveUp.started, 'Give up instead of Abandon')
  -- Kept in the save.
  T.check(c:manualSave(), 'saved')
  local r = F.controller({ io = io })
  T.eq(r.load.cost, cost, 'a reload keeps the cost'); T.check(r.load.back ~= nil, 'and where to go back to')
  -- At the start: started, no GPS, and the tank is filled once the car reports it.
  local gpsBefore = #a.gps
  a.pose = F.copy(special.START); c:tick(0.1); c:tick(0.6); c:tick(0.6)
  T.check(c.load and c.load.started, 'started'); T.eq(#a.gps, gpsBefore, 'no GPS: there are no roads')
  T.check(c:view().flash.title:find('DANGEROUS CONTRACT'), 'told so')
  -- Earth's rocks go while the run is on (MadMerick, 28 Nov), and come back after unless the player had them off.
  do
    local rocks = { on = true, calls = 0 }
    local fake = { setRocks = function(_, on) rocks.calls = rocks.calls + 1; local was = rocks.on; rocks.on = on; return true, was end }
    local d = { adapter = fake }; desertRunRocks.attach(d)
    d:desertRocks(true); d:desertRocks(true)
    T.check(not rocks.on and rocks.calls == 1, 'rocks off once for the run')
    d:desertRocks(false); T.check(rocks.on, 'and back on after')
    rocks.on = false; d:desertRocks(true); d:desertRocks(false)
    T.check(not rocks.on, 'left off when the player had them off')
    local none = { adapter = {} }; desertRunRocks.attach(none); none:desertRocks(true)
    T.eq(none.rocksHidden, nil, 'no Earth: nothing to do')
  end
  c:fuelReading(1, 12, 80)
  T.eq(f.sets[#f.sets].litres, 80, 'the tank is filled'); T.eq(c:view().balance, 1000000 - cost, 'for free')
  c:fuelReading(1, 12, 80); c:fuelReading(1, 80, 80)
  T.eq(f.sets[#f.sets].litres, 80, 'the fill is not undone as a reset')
  T.eq(c.fuel.litres, 80, 'full')
  -- No repairs or insurance on the run (MadMerick, 27 Nov).
  local workshopM = require('earthFreight/workshop')
  T.check(not c:requestRepairQuote(), 'no repair quote'); T.eq(c:view().repairFeedback, workshopM.DESERT_NO_REPAIRS, 'told why')
  T.check(not c:view().repairQuoteAllowed, 'no Get quote button')
  c.quote = { vehicleId = 1, cost = 100 }
  T.check(not c:repairVehicle(), 'nor a repair')
  T.check(not c:insuranceAllowed(), 'no insurance claim'); T.check(not c:claimInsurance(), 'refused')
  T.eq(c:view().repairFeedback, workshopM.DESERT_NO_REPAIRS, 'told why')
  T.eq(c:view().insurance, nil, 'no insurance card')
  -- The Raiders (desertRun.lua): a pretend game's cars, all at the truck.
  T.eq(c.load.emps, special.EMP_CHARGES, 'the EMP has 3 charges for the whole run')
  T.eq(special.EMP_CHARGES, 3, 'three, as MadMerick asked')
  T.eq(c:view().desert.charges, 3, 'shown on the HUD'); T.eq(c:view().desert.totalCharges, 3, 'of three')
  local desertRun = require('earthFreight/desertRun')
  local raiderPack = require('earthFreight/raiderPack')
  local function fakeRaiderCar()
    local rcar = { cars = {}, next = 500, preloaded = 0, speed = 20 }
    function rcar:walker() return { id = 1, x = 0, y = 0, z = 0, dx = 0, dy = 1, speed = 0 } end
    function rcar:player() return { id = 1, x = 0, y = 0, z = 0, dx = 0, dy = 1, speed = self.speed } end
    function rcar:preload(n) self.preloaded = n; return n end
    function rcar:take() self.next = self.next + 1; return self.next, 'own' end
    function rcar:place(id, x, y) self.cars[id] = { x = x, y = y, z = 0, speed = 10 }; return true end
    function rcar:goTo() return true end
    function rcar:ground() return 0 end
    function rcar:state(id) return self.cars[id] end
    function rcar:calm() end
    function rcar:release(id) self.cars[id] = nil end
    function rcar:shove(id, x, y, truck) self.shoved = { id = id, from = { x, y }, truck = truck }; return true end
  function rcar:removeAll() self.removed = true end
    return rcar
  end
  local rcar = fakeRaiderCar()
  c.raiderCar = rcar
  c:tick(0.1)
  T.eq(rcar.preloaded, raiderPack.MAX, 'four cars loaded at the start, so none hitch the drive')
  T.eq(c:view().desert.up, 0, 'no Raider straight away')
  for _ = 1, math.ceil((desertRun.FIRST_SECONDS + desertRun.GAP_SECONDS * 4) / 0.5) do c:tick(0.5) end
  T.eq(c:view().desert.up, raiderPack.MAX, 'then they keep coming, four at most')
  T.eq(c:view().desert.emp.charges, 3, 'the EMP button with them')
  -- The EMP (emp.lua): the nearest Raider within 15 m is hit, and every press uses a charge.
  local emp = require('earthFreight/emp')
  local near = c.raiders.raiders[1]
  for _, r in ipairs(c.raiders.raiders) do rcar.cars[r.id].x, rcar.cars[r.id].y = 0, 100 end
  rcar.cars[near.id].x, rcar.cars[near.id].y = 0, 10
  for _ = 1, 2 do c:tick(0.5) end
  T.check(c:view().desert.emp.inRange, 'a Raider 10 m away is in range')
  T.check(c:empHotkey(), 'the Fire EMP key hits it')
  T.eq(rcar.shoved and rcar.shoved.id, near.id, 'and shoves it'); T.check(not rcar.shoved.truck, 'away from the player')
  T.eq(near.state, 'DOWN', 'its engine cut, it is down')
  T.eq(c.load.emps, 2, 'a charge used'); T.eq(c:view().desert.charges, 2, 'two left on the HUD')
  T.eq(c:view().desert.up, 3, 'one down')
  T.check(c:view().desert.line:find('EMP', 1, true), 'told so')
  T.check(not c:view().desert.emp.ready, 'then it charges')
  T.eq(c:fireEmp(), false, 'and does not fire while charging'); T.eq(c.load.emps, 2, 'nor use a charge')
  -- A miss: the nearest is 100 m away. It still uses a charge.
  for _ = 1, math.ceil(emp.CHARGE_SECONDS / 0.5) + 1 do c:tick(0.5) end
  T.check(c:view().desert.emp.ready, 'charged after 20 s')
  T.check(not c:view().desert.emp.inRange, 'the rest are out of range')
  T.eq(c:fireEmp(), false, 'a miss'); T.eq(c.load.emps, 1, 'still uses a charge')
  T.check(c:view().desert.emp.feedback:find('15 m', 1, true), 'and says how close to get')
  T.check(c:manualSave(), 'saved with the charges')
  T.eq(F.controller({ io = io }).load.emps, 1, 'a reload keeps the charges')
  -- None left: it can't fire.
  c.load.emps = 0
  for _ = 1, math.ceil(emp.CHARGE_SECONDS / 0.5) + 1 do c:tick(0.5) end
  T.eq(c:fireEmp(), false, 'no charges, no EMP'); T.eq(c:view().desert.emp.feedback, 'No EMP charges left.', 'told so')
  T.eq(c.load.emps, 0, 'never below none')
  -- The shed (MadMerick, 27 Nov): put down at the finish once 2.5 km away, again each time the distance halves, and
  -- left once put down within 300 m.
  local sheds = {}
  local shedThere = false
  c.shedWorld = {
    where = function() return { x = 100, y = 200, z = 30 } end,
    there = function() return shedThere end,
    remove = function() shedThere = false; sheds.removed = (sheds.removed or 0) + 1 end,
    place = function(_, x, y, z, g) shedThere = true; sheds[#sheds + 1] = { x = x, y = y, z = g }; return g end,
    groundAt = function() return sheds.ground end,
    move = function(_, x, y, z) sheds.moved = z; return shedThere end,
  }
  sheds.ground = 30
  F.drive(c, a, location.destination(special.FINISH, 180, 3000))
  T.eq(#sheds, 0, 'no shed 3 km out')
  F.drive(c, a, location.destination(special.FINISH, 180, 2400))
  for _ = 1, 2 do c:tick(0.5) end
  T.check(#sheds >= 1 and c.shed.metres <= 2500, 'put down once within 2.5 km')
  T.near(sheds[#sheds].x, 100, 1, 'due north of the player'); T.near(sheds[#sheds].y, 200 + c.shed.metres, 1, 'at the finish')
  local first = c.shed.metres
  F.drive(c, a, location.destination(special.FINISH, 180, 60))
  for _ = 1, 2 do c:tick(0.5) end
  T.check(#sheds >= 2 and c.shed.metres <= 300 and c.shed.metres > 0, 'put down again as the distance halves, last within 300 m')
  T.near(sheds[#sheds].y, 200 + c.shed.metres, 1, 'still at the finish')
  T.check(c.shed.metres < first / 2 + 1, 'closer to right')
  local count = #sheds
  for _ = 1, 4 do c:tick(0.5) end
  T.eq(#sheds, count, 'then it stays')
  -- Floating (MadMerick, 27 Nov): the ground is looked at again every 2 s, and the shed settled onto it.
  T.eq(c.shed.z, 30, 'on the ground found')
  sheds.ground = 28.5
  for _ = 1, 5 do c:tick(0.5) end
  T.eq(sheds.moved, 28.5, 'finer ground came in: moved down to it'); T.eq(c.shed.z, 28.5, 'and kept')
  T.eq(#sheds, count, 'moved, not put down again')
  sheds.ground = 45
  for _ = 1, 5 do c:tick(0.5) end
  T.eq(c.shed.z, 30, 'ground more than 2 m above the car close by: put at the car\'s height')
  -- Driven to the shed and stopped: paid 6 times, with a message that stays until Close (MadMerick, 27 Nov).
  local cBack = F.copy(c.load.back)
  F.drive(c, a, special.FINISH)
  T.check(c:view().load.drop.inZone and c:view().load.drop.delivery.allowed, 'at the shed and stopped')
  local cTeleports = #a.teleports
  T.check(c:deliver(), 'delivered'); T.eq(c:view().balance, 1000000 - cost + cost * special.PAY_TIMES, 'paid 6 times the cost')
  local done = c:view().desertDone
  T.check(done and done.pay == cost * special.PAY_TIMES and done.cost == cost and done.times == 6, 'the message says what the sheikh paid')
  T.eq(c.profile.progression.contractsDone, nil, 'not counted as a dangerous contract')
  c:tick(0.1); c:tick(0.5)
  T.check(c.raiders ~= nil and not rcar.removed, 'the Raiders stay while the message is open')
  for _, r in ipairs(c.raiders.raiders) do
    T.check(r.state == 'FLEE' or r.state == 'DOWN', 'and the ones up speed away')
  end
  T.eq(c:view().desert, nil, 'the Raiders panel goes')
  T.check(shedThere, 'the shed stays')
  T.eq(#a.teleports, cTeleports, 'no teleport until Close')
  T.eq(#c.specialRuns, 1, 'one run counted towards the day')
  local cReloaded = F.controller({ io = io })
  T.eq(#cReloaded.specialRuns, 1, 'saved as the message opened, run counted')
  T.eq(cReloaded.desertDone and cReloaded.desertDone.pay, cost * special.PAY_TIMES, 'a reload shows the message again')
  T.check(c:closeDesertDone(), 'Close')
  T.check(rcar.removed and c.raiders == nil, 'then the Raiders go and their cars are deleted')
  T.check(not shedThere, 'and the shed')
  T.eq(#a.teleports, cTeleports + 1, 'Earth takes the player back')
  T.near(a.teleports[#a.teleports].latitude, cBack.latitude, 1e-9, 'to where the load was taken')
  T.eq(c:view().desertDone, nil, 'the message gone'); T.check(not c:closeDesertDone(), 'closed once')
  T.check(c:manualSave(), 'saved'); T.eq(F.controller({ io = io }).desertDone, nil, 'and gone from the save')
  a.pose = F.copy(cBack); c:tick(0.1); c:tick(0.6); c:tick(0.6)
  T.eq(c.stranded, nil, 'the trip back is not an unpaid relocation')

  -- Cancelled before the start: the cost is paid back.
  local d, dio, da, dg = F.controller({ io = F.io({ [F.CONFIG] = cfg }) })
  dg.fitted.box = 'pickup_cargo_load_box_l'
  d:tick(0.1); d:tick(0.6); d:tick(0.6)
  d.profile.progression.balance = 500000
  T.check(d:takeJob(specialRows(d)[1].id, 50), 'half a load bought')
  local paid = d.load.cost
  T.eq(paid, unit * d.load.units, 'half the cost')
  T.check(not d:abandonJob(), 'asks first'); T.check(d:view().tradeFeedback:find('paid back'), 'says it is paid back')
  T.check(d:abandonJob(), 'cancelled'); T.eq(d:view().balance, 500000, 'all paid back, no abandon fee')

  -- Given up in the desert: the lot is lost and Earth takes the player back.
  T.check(d:takeJob(specialRows(d)[1].id), 'bought again'); paid = d.load.cost
  -- Each step goes to the server's live feed (MadMerick, 27 Nov).
  local feedSent = {}
  local realReport = d.reportDesert
  local gate = { mp = { state = 'server', desert = function(_, what, cost) feedSent[#feedSent + 1] = what .. ':' .. tostring(cost) end } }
  realReport(gate, 'set off', 5); T.eq(feedSent[1], 'set off:5', 'sent on a server')
  gate.mp.state = 'off'; realReport(gate, 'set off', 5); T.eq(#feedSent, 1, 'not in single player')
  feedSent = {}
  function d:reportDesert(what, cost) feedSent[#feedSent + 1] = what .. ':' .. tostring(cost) end
  local back = F.copy(d.load.back)
  da.pose = F.copy(special.START); d:tick(0.1); d:tick(0.6); d:tick(0.6)
  T.check(d.load.started, 'in the desert')
  T.check(not d:abandonJob(), 'asks first'); T.check(d:view().tradeFeedback:find('lose the load'), 'says the load is lost')
  local teleports = #da.teleports
  T.check(d:abandonJob(), 'given up'); T.eq(d.load, nil, 'no load'); T.eq(d:view().balance, 500000 - paid, 'the cost is lost, no fee')
  T.eq(table.concat(feedSent, ','), 'set off:' .. paid .. ',gave up:' .. paid, 'the feed hears the setting off and the giving up')
  T.eq(#da.teleports, teleports + 1, 'Earth takes the player back'); T.near(da.teleports[#da.teleports].latitude, back.latitude, 1e-9, 'to where it was taken')
  da.pose = F.copy(back); d:tick(0.1); d:tick(0.6); d:tick(0.6)
  T.eq(d.stranded, nil, 'the trip back is not an unpaid relocation')

  -- A Raider's EMP (MadMerick, 27 Nov): it fires only at a truck doing 5 km/h or less, from within 15 m, and that ends
  -- the run like Give up, but the player is only taken back once they close the message.
  T.check(d:takeJob(specialRows(d)[1].id), 'bought a third time'); paid = d.load.cost
  local balance = d:view().balance
  back = F.copy(d.load.back)
  da.pose = F.copy(special.START); d:tick(0.1); d:tick(0.6); d:tick(0.6)
  local drc = fakeRaiderCar()
  local empHit = 0
  d.thiefCar = { empPlayer = function() empHit = empHit + 1; return true end, empPlayerEnd = function() empHit = empHit + 10 end }
  d.raiderCar = drc
  for _ = 1, math.ceil((desertRun.FIRST_SECONDS + 2) / 0.5) do d:tick(0.5) end
  T.check(d.raiders:up() >= 1, 'a Raider is up next to the truck')
  for id, car in pairs(drc.cars) do car.x, car.y = 0, 8 end
  T.check(d.load ~= nil, 'driving at 72 km/h, no Raider fires')
  drc.speed = 1.6
  for _ = 1, 4 do d:tick(0.5) end
  T.check(d.load ~= nil, 'at 6 km/h it still does not')
  drc.speed = 1.3
  local goes = {}
  function drc:goTo(id, aim) goes[id] = aim; return true end
  d:tick(0.5); d:tick(0.5)
  T.check(d.load ~= nil, 'at 5 km/h or less, not straight away')
  teleports = #da.teleports
  for _ = 1, 4 do d:tick(0.5) end
  T.eq(d.load, nil, 'after 2 seconds a Raider fires its EMP: the load is lost')
  T.eq(empHit, 1, 'the truck\'s engine dies')
  T.check(drc.shoved and drc.shoved.truck and drc.shoved.from[2] == 8, 'shoved away from the Raider that fired')
  T.check(d:view().empSound > 0, 'with the EMP sound')
  T.eq(d:view().balance, balance, 'and what it cost')
  T.eq(d:view().raiderCaught.cost, paid, 'the message says what was lost')
  T.eq(feedSent[#feedSent], 'caught:' .. paid, 'and the feed that Raiders caught them')
  local raiderPackM = require('earthFreight/raiderPack')
  T.check(d.raiders ~= nil and #d.raiders.raiders >= 1, 'the Raiders stay, so the player sees them')
  local fleeing = d.raiders.raiders[1]
  T.eq(fleeing.state, 'FLEE', 'they speed away')
  goes = {}
  d:tick(0.5); d:tick(0.5)
  local aim = goes[fleeing.id]
  T.check(aim and aim.speed == raiderPackM.FLEE_MPS and aim.y > 8, 'fast, away from the truck')
  T.eq(d:view().desert, nil, 'no Raiders panel: the run is over')
  drc.cars[fleeing.id].y = 600
  d:tick(0.5); d:tick(0.5)
  T.check(drc.cars[fleeing.id] == nil, 'gone once 500 m away')
  for _ = 1, 4 do d:tick(0.5) end
  T.eq(#da.teleports, teleports, 'no teleport until the message is closed')
  local reloaded = F.controller({ io = dio })
  T.eq(reloaded.raiderCaught and reloaded.raiderCaught.cost, paid, 'saved as the message opened: a reload shows it again')
  T.eq(reloaded.load, nil, 'without the load')
  T.check(d:closeRaiderCaught(), 'Close')
  T.eq(d.raiders, nil, 'the rest go when it is closed')
  T.eq(empHit, 11, 'the engine back')
  T.eq(#da.teleports, teleports + 1, 'then Earth takes the player back')
  T.near(da.teleports[#da.teleports].latitude, back.latitude, 1e-9, 'to where the load was taken')
  T.eq(d:view().raiderCaught, nil, 'the message gone'); T.check(not d:closeRaiderCaught(), 'closed once')
  d:manualSave(); T.eq(F.controller({ io = dio }).raiderCaught, nil, 'and gone from the save')
  da.pose = F.copy(back); d:tick(0.1); d:tick(0.6); d:tick(0.6)
  T.eq(d.stranded, nil, 'the trip back is not an unpaid relocation')

  -- Not enough money for the load.
  local e, _, _, eg = F.controller({ io = F.io({ [F.CONFIG] = cfg }) })
  eg.fitted.box = 'pickup_cargo_load_box_xl'
  e:tick(0.1); e:tick(0.6); e:tick(0.6)
  e.profile.progression.balance = unit - 1
  T.check(not specialRows(e)[1].allowed, 'not even one unit')
  T.check(specialRows(e)[1].contract.short:find('to buy even one unit', 1, true), 'the card says why')
  e.profile.progression.balance = unit
  T.check(not e:takeJob(specialRows(e)[1].id), 'a full load is too dear'); T.check(e:view().tradeFeedback:find('Load slider'), 'told to take less')
  T.check(e:takeJob(specialRows(e)[1].id, 3), 'a smaller load')

  -- The cap (MadMerick, 27 Nov): a load costs at most $150,000, so a run pays at most $900,000, however much the car carries.
  T.eq(special.MAX_COST, 150000, 'loads up to $150,000')
  e.profile.progression.balance = 10000000
  local realSpace = e.space
  function e:space() return { slots = 100000, kg = 1000000, litres = 1000000, tankKg = 1000000, parts = {}, tankParts = {} } end
  for _, row in ipairs(specialRows(e)) do
    T.check(row.contract.cost <= special.MAX_COST and row.contract.cost > special.MAX_COST * 0.9, 'a huge tank or box takes $150,000 at most')
    T.check(row.pay <= special.MAX_COST * special.PAY_TIMES, 'and pays $900,000 at most')
  end
  T.check(specialRows(e)[1].contract.summary:find('pays at most $900,000', 1, true), 'the jobs board says so')
  e.space = realSpace

  -- At most 1 run delivered a day, by the real clock (MadMerick, 6 Dec; 2 before). Failed runs don't count.
  T.eq(special.RUNS_PER_DAY, 1, 'one a day')
  local g, _, _, gg = F.controller({ io = F.io({ [F.CONFIG] = cfg }) })
  gg.fitted.box = 'pickup_cargo_load_box_l'
  g:tick(0.1); g:tick(0.6); g:tick(0.6)
  g.profile.progression.balance = 1000000
  local now = 5000000
  g.now = function() return now end
  T.check(specialRows(g)[1].allowed, 'open')
  T.check(specialRows(g)[1].contract.summary:find('One paid drop a day; failed tries are unlimited.', 1, true), 'the jobs board says so')
  g.specialRuns = { now - 3600 }
  T.check(not specialRows(g)[1].allowed, 'one delivered in the last 24 hours: closed')
  T.eq(specialRows(g)[1].contract.wait, 'Time to next precursor drop: 23 h 0 min. You get one paid drop every 24 hours, and you have made it.', 'a countdown to the next (MadMerick, 27 Nov)')
  T.check(not g:takeJob(specialRows(g)[1].id), 'not taken'); T.eq(g:view().tradeFeedback, specialRows(g)[1].contract.wait, 'told why')
  now = now + 23 * 3600
  T.check(specialRows(g)[1].allowed, 'a day after the first, open again')
  T.check(g:manualSave(), 'saved')

  -- With under 5 km to go, a Raider within 15 m fires its one EMP at any speed (MadMerick, 27 Nov). Above 5 km/h
  -- it doesn't end the run: the engine dies for a while and the player has to deal with it.
  local k, _, ka, kg = F.controller({ io = F.io({ [F.CONFIG] = cfg }) })
  kg.fitted.box = 'pickup_cargo_load_box_l'
  k:tick(0.1); k:tick(0.6); k:tick(0.6)
  k.profile.progression.balance = 1000000
  T.check(k:takeJob(specialRows(k)[1].id), 'bought')
  ka.pose = F.copy(special.START); k:tick(0.1); k:tick(0.6); k:tick(0.6)
  local krc = fakeRaiderCar()
  local kHits = {}
  k.thiefCar = { empPlayer = function() kHits[#kHits + 1] = 'dead' end, empPlayerBrakeOff = function() kHits[#kHits + 1] = 'brakes' end,
    empPlayerEnd = function() kHits[#kHits + 1] = 'back' end }
  k.raiderCar = krc
  for _ = 1, math.ceil((desertRun.FIRST_SECONDS + 2) / 0.5) do k:tick(0.5) end
  for _, car in pairs(krc.cars) do car.x, car.y = 0, 8 end
  F.drive(k, ka, location.destination(special.FINISH, 180, 6000))
  T.eq(#kHits, 0, '6 km to go at 72 km/h: no Raider fires')
  F.drive(k, ka, location.destination(special.FINISH, 180, 4500))
  for _, car in pairs(krc.cars) do car.x, car.y = 0, 8 end
  for _ = 1, 6 do k:tick(0.5) end
  T.eq(kHits[1], 'dead', 'under 5 km to go, a Raider fires at 72 km/h: the engine dies')
  T.check(k.load ~= nil and k.raiderCaught == nil, 'but the run goes on')
  T.check(k:view().desert.line:find('engine is dead', 1, true), 'told so')
  local used = 0
  for _, h in ipairs(k.raiders.raiders) do if h.empUsed then used = used + 1 end end
  local dead = 0
  for _, x in ipairs(kHits) do if x == 'dead' then dead = dead + 1 end end
  T.check(used >= 1 and used == dead, 'each EMP fired is that Raider\'s one EMP')
  for _ = 1, math.ceil(desertRun.STALL_SECONDS / 0.5) + 1 do k:tick(0.5) end
  local got = table.concat(kHits, ',')
  T.check(got:find('brakes', 1, true) and got:find('back', 1, true), 'the brakes let off, then the engine is back')
  -- Every Raider fires only once: with all of them used, none fires again.
  for _, h in ipairs(k.raiders.raiders) do h.empUsed = true end
  local before = #kHits
  for _ = 1, 6 do k:tick(0.5) end
  T.eq(#kHits, before, 'no Raider fires twice')
  special.OPEN = false
end


-- Mayday Rescue: Earth putting the car down on an edge (it reads a few hundred metres off for a moment) is not a hop
-- that ends the run, but a real hop later is.
do
  local c, _, a = F.controller()
  local mayday = require('earthFreight/mayday')
  c:tick(0.1); c:tick(0.6)
  local edge = F.copy(a.pose)
  c.maydayRun = { round = 1, edge = 's', at = c.clock }
  c.landing = { latitude = edge.latitude, longitude = edge.longitude, at = c.clock, mayday = true }
  a.pose = location.destination(edge, 160, 475); c:tick(0.1)
  T.check(c.maydayRun ~= nil, 'a jump by the landing spot just after landing keeps the run')
  a.pose = F.copy(edge); c:tick(0.1)
  T.check(c.maydayRun ~= nil, 'and so does the jump back')
  c:tick(mayday.SETTLE_SECONDS + 1)
  a.pose = location.destination(edge, 0, 450); c:tick(0.1)
  T.eq(c.maydayRun, nil, 'once the car is down, a hop ends the run')
  T.check(c.maydayFeedback:find('jumped ahead', 1, true), 'told why')
  -- Straight after landing, a hop well away from the landing spot still ends it.
  a.pose = F.copy(edge); c:tick(0.1); c:tick(0.6)
  c.maydayRun = { round = 1, edge = 's', at = c.clock }
  c.landing = { latitude = edge.latitude, longitude = edge.longitude, at = c.clock, mayday = true }
  a.pose = location.destination(edge, 0, 1500); c:tick(0.1)
  T.eq(c.maydayRun, nil, 'a hop far from the landing spot ends the run even just after landing')
end

-- A car picked in the game's vehicle menu: when the licence covers it the menu closes and the bill opens on the Garage
-- tab; above the licence the menu stays open and a pop-up says why (MadMerick, 18 Dec: left on the vehicle menu).
do
  local c, io, a, g = F.controller()
  local sent = {}
  local trigger = c.trigger
  c.trigger = function(name, view) sent[#sent + 1] = { name = name, data = view }; return trigger(name, view) end
  local function closes()
    local n = 0
    for _, e in ipairs(sent) do if e.name == 'ChangeState' and e.data.state == 'play' then n = n + 1 end end
    return n
  end
  local function toasted(title)
    for _, e in ipairs(sent) do if e.name == 'toastrMsg' and e.data.title == title then return e.data end end
  end
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = 100000
  local heavy = {}
  g.mass = function(_, id) return heavy[id] or 1500 end
  -- The fixture's own car is a D-Series, a Light Commercial rig.
  c.profile.progression.licence = { class = 'LC', km = 175 }
  c:partsMenuOpening(false, 'cars'); c:partsMenuOpening(true, 'cars')
  g.vehicleId, g.model, a.vehicle = 2, 'sport', { id = 2, model = 'sport' }; c:tick(0.1); c:tick(0.1)
  T.check(c:view().carChange ~= nil, 'the car is billed')
  T.eq(closes(), 1, 'a car the licence covers closes the vehicle menu')
  T.eq(c:view().carBillShown, 1, 'and the HUD is told to open its bill')
  T.check(c:view().licence.carLine:find('This is a Learner %(L%)') ~= nil, 'the bill names the car\'s class')
  T.check(c:revertCar(false), 'car given back'); c:vehicleSpawned(); c:tick(0.1); c:tick(0.1)
  c:partsMenuClosed(true)
  -- A truck above the licence: the menu stays open.
  c:partsMenuOpening(false, 'cars'); c:partsMenuOpening(true, 'cars')
  heavy[3] = 12000
  g.vehicleId, g.model, a.vehicle = 3, 'sport', { id = 3, model = 'sport' }; c:tick(0.1); c:tick(0.1)
  T.check(c:view().carChange ~= nil, 'the truck is billed')
  T.eq(closes(), 1, 'the menu is left open')
  local box
  for _, e in ipairs(sent) do if e.name == 'EarthFreightTooBig' then box = e.data end end
  T.check(box and box.open, 'a box over the menu')
  T.eq(box.need.id, 'MR', 'names the licence the truck needs'); T.eq(box.held.id, 'LC', 'and the one held')
  T.check(box.hint:find('km more') ~= nil, 'and how far there is to go')
  c:tooBigShown(box.serial); F.advance(c, 2)
  T.eq(toasted('Above your licence'), nil, 'no corner pop-up once the box showed')
  T.check(not c:view().buyCarAllowed, 'it cannot be bought')
  T.check(c:view().licence.carLine:find('You need a Medium Rigid licence') ~= nil, 'and its bill says so in red')
  T.eq(c.menuPick, nil, 'asked once')
  -- Get my car back on the box: the car goes back, the menu closes and so does the box.
  T.check(c:tooBigBack(), 'own car back'); T.eq(closes(), 2, 'and the menu closes')
  c:vehicleSpawned(); c:tick(0.1); c:tick(0.1)
  local closed = false
  for _, e in ipairs(sent) do if e.name == 'EarthFreightTooBig' and not e.data.open then closed = true end end
  T.check(closed, 'the box closes')
  T.eq(c.tooBig, nil, 'nothing left open')
  -- A box the HUD never showed falls back to a corner pop-up.
  c:partsMenuClosed(true)
  c:partsMenuOpening(false, 'cars'); c:partsMenuOpening(true, 'cars')
  heavy[4] = 12000
  g.vehicleId, g.model, a.vehicle = 4, 'sport', { id = 4, model = 'sport' }; c:tick(0.1); c:tick(0.1); F.advance(c, 2)
  T.check(toasted('Above your licence').msg:find('Medium Rigid') ~= nil, 'the pop-up says which licence is needed')
end

-- The Car yard: a new car from the yard comes out with a new car bill, at its own price, not worn.
do
  local c, io, _, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  c.profile.progression.balance = 100000
  c.profile.progression.licence = { class = 'RT', km = 1850 }
  c.profile.progression.licenceRules = require('earthFreight/licence').RULES
  T.eq(c:view().carYard, nil, 'the yard is closed until opened')
  c:openCarYard(true)
  g.configList = { { model = 'pickup', key = 'd15_fleet_M_facelift', source = 'BeamNG - Official', value = 33000 } }
  local yard = c:view().carYard
  local ute, count = nil, 0
  for _, k in ipairs(yard.classes) do for _, car in ipairs(k.cars) do count = count + 1; if car.name == 'Gavril D-Series' then ute = car end end end
  T.eq(count, 1, 'only the models the game has')
  T.check(ute ~= nil and ute.allowed, 'the D-Series is in the yard')
  T.eq(ute.price, 31000, 'at its price')
  T.check(c:buyYardCar(ute.index), 'car brought out'); T.eq(g.spawns[#g.spawns].config, 'vehicles/pickup/d15_fleet_M_facelift.pc', 'selected Fleet config')
  T.eq(c:view().carYard, nil, 'the yard closes for the bill')
  local wears = #g.wears
  c:vehicleSpawned(); c:tick(0.1)
  local bill = c:view().carChange
  T.check(bill ~= nil, 'a bill opens, even for the model the player already drives')
  T.eq(bill.price, 31000, 'billed at its price'); T.eq(bill.used, nil, 'as a new car')
  T.eq(#g.wears, wears, 'and not made to look worn')
  T.check(c:buyCar(), 'bought'); T.eq(c.ownedParts.value, 31000, 'worth its price'); T.eq(c.ownedParts.used, nil, 'not second hand')
  T.eq(c.secondHand, nil, 'nothing left waiting')
  -- It keeps the yard's price, not the game's price for its config, through part changes and a reload.
  g:fit('engine', 'pickup_engine_race'); c:vehicleSpawned(); c:tick(0.1)
  T.check(c:buyParts(), 'parts paid'); T.eq(c.ownedParts.value, 31000, 'still its yard price after parts')
  c:tick(0.6); c:tick(0.6)
  T.check(c:manualSave(), 'saved'); T.eq(io.files[A].vehicle.value, 31000, 'the yard price is saved')
  T.eq(io.files[A].vehicle.km, nil, 'with no km')
  local r, _, ra = F.controller({ io = io })
  ra.pose = F.copy(io.files[A].resume); r:tick(0.1)
  r:vehicleSpawned(); r:tick(0.1)
  T.eq(r.ownedParts.value, 31000, 'reloaded at its yard price'); T.eq(r.ownedParts.used, nil, 'and still not second hand')
end

T.done('Earth Freight controller')

-- On foot, a teleport takes only the walker: the player is taken back to the car, and getting back in is no teleport.
-- The Relocate tab's coordinates box is the backup to the big map: it teleports, then the pay pop-up asks.
do
  local shipping = require('earthFreight/shipping')
  local c, io, a, g = F.controller()
  c:tick(0.1); c:tick(0.6); c:tick(0.6)
  local car = F.copy(c.lastSample)
  T.check(c:getOut(), 'out'); g.vehicleId, a.vehicle = 99, { id = 99, model = 'unicycle' }
  c:vehicleSpawned(99); c:tick(0.1); c:tick(0.1)
  T.check(c:view().onFoot, 'on foot'); T.eq(c:view().footAway, nil, 'next to the car: no pop-up')
  local asked = #a.teleports
  a.pose = F.copy(F.PLACES.bormio); c:tick(0.1); c:tick(0.6)
  T.eq(c.stranded, nil, 'a walker is never stranded'); T.eq(c:view().relocateHere, nil, 'nor asked to pay')
  T.eq(#a.teleports, asked + 1, 'Earth asked to take the walker back')
  T.check(location.distance(a.teleports[#a.teleports], car) < 10, 'to the car')
  T.eq(c:view().flash.title, 'BACK TO YOUR TRUCK', 'told why')
  local away = c:view().footAway
  T.check(away ~= nil and away.teleporting and not away.backAllowed, 'the pop-up shows the car, on the way back')
  T.check(location.distance(away, car) < 10, 'with its coordinates to copy')
  -- Earth refusing: the button and the coordinates are the backup.
  for _ = 1, 31 do c:tick(1) end
  a.teleportRefused = true
  T.check(c:view().footAway.backAllowed, 'Teleport back to my truck offered again')
  T.check(not c:goBackToCar(), 'refused'); T.check(c:view().footAway.feedback:find('Copy'), 'told to copy')
  a.teleportRefused = nil
  -- Getting back in the car from far away (the game's switch vehicle): the car never moved, so no teleport.
  g.vehicleId, a.vehicle, g.walking = 1, { id = 1, model = 'pickup' }, false
  a.pose = F.copy(car); c:tick(0.1); c:tick(0.6); c:tick(0.6)
  T.check(not c:view().onFoot, 'in the car'); T.eq(c.stranded, nil, 'not stranded'); T.eq(c:view().footAway, nil, 'the pop-up is gone')
  local km = c.profile.progression.totalDistanceKm
  a.pose = location.destination(car, 0, 20); c:tick(1)
  T.check(c.profile.progression.totalDistanceKm > km, 'driving counts')
  -- The coordinates box: teleports there, and the pop-up asks to pay.
  T.check(not c:relocateTo(95, 0), 'not past the pole'); T.check(c:view().shipping.feedback:find('not coordinates'), 'told so')
  T.check(not c:relocateTo(car.latitude, car.longitude), 'not a hop'); T.check(c:view().shipping.feedback:find('Drive there'), 'told to drive')
  T.check(c:relocateTo(F.PLACES.leh.latitude, F.PLACES.leh.longitude), 'teleport asked')
  T.eq(a.teleports[#a.teleports].latitude, F.PLACES.leh.latitude, 'to the coordinates')
  a.pose = F.copy(F.PLACES.leh); c:tick(0.1); c:tick(1); c:tick(1); c:tick(1.5)
  local pop = c:view().relocateHere
  T.check(pop ~= nil and pop.payAllowed, 'the pay pop-up'); T.check(location.distance(pop, c.lastDriven) > 1000, 'with where they left')
  local cash = c:view().balance
  T.check(c:payRelocation(), 'paid'); T.eq(c:view().balance, cash - pop.fee, 'the fee taken')
  c.load = { units = 1 }
  T.check(not c:relocateTo(F.PLACES.bormio.latitude, F.PLACES.bormio.longitude), 'not with a job on board'); T.check(c:view().shipping.feedback:find('cargo cannot'), 'told why')
  c.load = nil
end
