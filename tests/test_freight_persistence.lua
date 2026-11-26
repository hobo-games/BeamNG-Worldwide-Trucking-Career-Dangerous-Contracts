local dir = arg[0]:match('^(.*)[/\\]') or '.'
local T = dofile(dir .. '/testlib.lua')
local F = require('fixtures')
local P = require('earthFreight/persistence')
local MP = require('earthFreight/multiplayer')
local location = require('earthFreight/location')
local places = require('earthFreight/places')
local business = require('earthFreight/business')
local build284 = dofile(dir .. '/build284_freight_saves.lua')
local A, B = P.DIRECTORY .. 'save-a.json', P.DIRECTORY .. 'save-b.json'

local function samePoint(actual, expected, message)
  T.check(actual and actual.latitude == expected.latitude and actual.longitude == expected.longitude, message)
end

local function restart(io, saved)
  local adapter = F.adapter(F.copy(saved.resume))
  local garage = F.garage()
  garage.fitted = F.copy(saved.vehicle.config.parts)
  local c, _, _, _, cargo = F.controller({ io = io, adapter = adapter, garage = garage })
  c:tick(0.1)
  c:vehicleSpawned()
  F.advance(c, 2)
  T.eq(c.loadStatus, 'loaded', 'a fresh controller loads the save')
  T.check(c.arrived, 'the career resumes at the saved position')
  return c, adapter, cargo
end

local function deliver(c, adapter, destination, label)
  local pay, balance, jobsDone = c.load.pay, c.profile.progression.balance, c.profile.progression.jobsDone or 0
  F.drive(c, adapter, destination)
  T.check(c:deliver(), label .. ' delivers at the saved endpoint: ' .. tostring(c.tradeFeedback))
  T.eq(c.profile.progression.balance, balance + pay, label .. ' pays the agreed amount')
  T.eq(c.profile.progression.jobsDone, jobsDone + 1, label .. ' advances progression once')
  T.eq(c.load, nil, label .. ' clears the completed load')
end

for _, name in ipairs({ 'town', 'business', 'offRoad', 'trailer', 'beforeCollection', 'afterCollection' }) do
  local case = build284[name]
  local saved = case.profile
  local io = F.io({ [A] = F.copy(saved), [F.CONFIG] = F.config() })
  local c, adapter, cargo = restart(io, saved)
  T.check(P.equal(c.profile.progression, saved.progression), name .. ' keeps upstream balance and progression')
  T.check(P.equal(c.profile.vehicle.config, saved.vehicle.config), name .. ' retains the owned truck configuration')
  T.eq(c.playerName, saved.playerName, name .. ' keeps the player name')
  if saved.beacon then
    T.eq(c.load, nil, 'a beacon saved before collection has no cargo on board')
    samePoint(c.beacon.pickup, case.pickup, 'uncollected beacon keeps its pickup')
    samePoint(c.beacon.drop, case.destination, 'uncollected beacon keeps its drop-off')
    T.eq(c.beacon.line, saved.beacon.line, 'uncollected beacon keeps its identity')
    T.near(c.beacon.left, saved.beacon.left, 3, 'the timer resumes from the saved countdown')
    F.drive(c, adapter, case.pickup)
    T.check(c:pickUpBeacon(), 'collect the restored beacon')
    T.check(c:manualSave(), 'save the newly collected beacon')
    c, adapter = restart(io, c.profile)
  else
    T.check(P.equal(c.load, saved.load), name .. ' keeps the complete upstream load and progress')
    if name == 'trailer' then
      T.check(P.equal(c.profile.trailer, saved.trailer), 'the owned trailer, configuration and value are kept')
      T.check(c.trailerOut, 'restart brings the trailer back out')
      c:couplerChanged(1, c.trailerOut.id, true)
      T.check(cargo.trailerWeights[#cargo.trailerWeights].kg > 0, 'the restored units are loaded onto the trailer')
    end
    samePoint(c.load.pickup or c:pickupSpot(places.get(c.load.from)), case.pickup, name .. ' keeps the recorded origin')
    if case.originalOfferId and not c.load.drop then
      T.eq(c.load.good .. '_' .. c.load.to, case.originalOfferId, name .. ' retains its upstream offer identity fields')
    end
  end
  local route = c:view().load
  samePoint(c.load.drop or route.destination, case.destination, name .. ' restores the recorded destination')
  deliver(c, adapter, case.destination, name)
end

-- A direct indexed job whose destination is beyond the legacy HUD lookup radius of its town.
local pickup = location.destination(F.PENRITH, 90, 250)
local destination = location.destination(F.PENRITH, 180, 8000)
local function row(id, point, name)
  return string.format('%s\t%.7f\t%.7f\t1\t%s\n', id, point.latitude, point.longitude, name)
end
local index = F.freightCatalog({ s35e150 = row(string.rep('a', 32), pickup, 'Freight pickup')
  .. row(string.rep('b', 32), destination, 'Remote warehouse') })
for _, onFoot in ipairs({ false, true }) do
  local adapter = F.adapter()
  function adapter:findFreightDepots() return false end
  local scene = {}
  if onFoot then
    function adapter:entranceFrame() return 0, 0, {x = 2, y = 0, z = 0} end
    function adapter:watchEntranceFrame() return function() end end
    function adapter:freightFootprints(_, done) done({ complete = true }); return true end
    function scene.resolve() return { pos = {x = 0, y = 0, z = 0} } end
    function scene.spawn() return { delete = function() end } end
  end
  local c, io, _, garage = F.controller({ adapter = adapter, freightScene = scene, freightCatalog = index })
  garage.fitted.box = 'pickup_cargo_load_box_m'
  F.advance(c, 3)
  c.robbersOffSaved = true
  c:setJobDistance('medium')
  F.drive(c, adapter, pickup)
  if onFoot then garage.walking = true; F.advance(c, 0.2) end
  local offer
  for _, row in ipairs(c:view().freightTerminal.jobs) do
    if row.to == 'Remote warehouse' and row.allowed then offer = row; break end
  end
  assert(offer)
  T.eq(offer.depot.destination, 'Remote warehouse', 'the direct offer uses the indexed destination')
  T.check(c:takeJob(offer.id, 50), 'accept the direct route')
  if onFoot then
    T.check(not c:manualSave(), 'saving still requires re-entering the truck')
    garage.walking = false
    F.advance(c, 0.1)
    T.check(c.loadWeightAt, 'the load is accepted and its physical weight is still queued')
  else
    F.drive(c, adapter, location.destination(pickup, 180, 400))
    T.check(c.load.drivenKm > 0, 'distance driven before Save')
  end
  local accepted = F.copy(c.load)
  T.check(places.nearest(accepted.destination, 1)[1].metres > business.MAX_FROM_TOWN,
    'the pinned destination lies outside the legacy town lookup radius')
  T.check(c:manualSave(), 'save the direct route: ' .. tostring(c.feedback))
  local saved = assert(c.store:load())
  T.check(P.equal(saved.load, accepted), 'the save retains every accepted load field')
  T.eq(saved.load.jobId, offer.id, 'the original offer ID is persisted')

  for _, mutate in ipairs({
    function(load) load.destination = nil end,
    function(load) load.destination.type = 'unknown' end,
    function(load) load.origin.latitude = 91 end,
    function(load) load.to = nil end,
    function(load) load.beacon = true end,
    function(load) load.jobId = 'bad id' end,
  }) do
    local invalid = F.copy(saved)
    mutate(invalid.load)
    local _, why = P.validate(invalid)
    T.eq(why, 'invalid_load', 'an invalid pickup, destination or ID is refused')
  end

  local latestSlot = io.files[A] and io.files[A].generation == saved.generation and A or B
  local valid = F.copy(io.files[latestSlot])
  local invalid = F.copy(saved)
  invalid.load.origin = nil
  local writes = io.writes
  local result, why = c.store:save(invalid)
  T.eq(result, nil, 'a network load with a missing origin is refused')
  T.eq(why, 'invalid_load', 'the invalid load is diagnosed')
  T.eq(io.writes, writes, 'invalid direct-load shape triggers no disk write')
  io.writeFails = true
  T.eq(c.store:save(saved), nil, 'an interrupted write is reported')
  T.check(P.equal(io.files[latestSlot], valid), 'the last valid slot survives both failures')
  io.writeFails = false

  local r, restarted, cargo = restart(io, saved)
  T.check(P.equal(r.load, accepted), 'the route and progress restore without the original discovery provider')
  samePoint(r.load.origin, accepted.origin, 'restart retains the original pickup coordinates')
  samePoint(r:view().load.destination, accepted.destination, 'restart retains the original delivery coordinates')
  local weight = cargo.weights[#cargo.weights]
  T.check(weight and weight.kg > 0, 'the accepted cargo is reapplied after restart')
  T.check(r:gpsToJob(), 'GPS can route to the saved delivery without a catalog')
  samePoint(restarted.gps[#restarted.gps], accepted.destination, 'GPS uses the saved business coordinates')
  deliver(r, restarted, accepted.destination, 'direct business freight')
end

-- Protocol v1 transports an upstream save through a mocked BeamMP session and leaves local SP alone.
do
  local saved = build284.town.profile
  local io = F.io({ [A] = F.copy(saved) })
  local sent, messages = {}, {}
  local function encode(data)
    local key = 'payload-' .. (#messages + 1)
    messages[#messages + 1], messages[key] = key, F.copy(data)
    return key
  end
  local session = MP.new({ io = io, encode = encode, decode = function(key) return messages[key] end,
    send = function(event, text) sent[#sent + 1] = { event = event, text = text } end })
  session:start(0)
  T.eq(sent[1].event, 'wwtcHello', 'existing handshake event')
  T.eq(sent[1].text, '1', 'existing wire protocol version')
  T.check(session:receive('wwtcServer', encode({ v = 1, server = string.rep('a', 32), season = 1 })), 'server reply joins')
  T.eq(sent[2].event, 'wwtcJoin', 'join event is unchanged')
  local career = encode({ key = string.rep('b', 32), season = 1, save = saved })
  for _, frame in ipairs(MP.frames(1, career)) do session:receive('wwtcCareer', frame) end
  local store = MP.store(session, io)
  local profile = assert(store:load())
  T.check(P.equal(profile.load, saved.load), 'the upstream server load restores')
  local updated = assert(store:save(profile))
  local message = sent[#sent]
  T.eq(message.event, 'wwtcSave', 'the save still uses the original event')
  T.check(P.equal(messages[MP.receive({}, message.text)], updated), 'the framed transport retains the same save fields')
  T.check(session:receive('wwtcSaved', encode({ ok = true, generation = updated.generation })), 'server acknowledgment is handled')
  T.eq(session.pending, nil, 'the acknowledged generation clears the pending save')
  T.check(P.equal(io.files[A], saved), 'isolated multiplayer writes leave the SP save alone')
end

T.done('Freight persistence and Build 284 compatibility')
