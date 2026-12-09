local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
-- The vehicle menu's Spawn new runs Replace while the menu is open and the player is in their own truck.
local menuPick = require('earthFreight/menuPick')

local function world()
  local w = { clock = 0, calls = {}, inTruck = true, mod = false }
  w.vehicles = {
    spawnNewVehicle = function(model, options) w.calls[#w.calls + 1] = { 'new', model, options }; return 'new car' end,
    replaceVehicle = function(model, options, vehicle)
      w.calls[#w.calls + 1] = { 'replace', model, options, vehicle }; return 'replaced'
    end,
  }
  w.gate = menuPick.new({
    vehicles = function() return w.vehicles end,
    now = function() return w.clock end,
    fromMod = function() return w.mod end,
    inOwnTruck = function() return w.inTruck end,
    notACar = function(model) return model == 'tanker' end,
  })
  return w
end

-- Not caught before the menu opens.
do
  local w = world()
  T.eq(w.vehicles.spawnNewVehicle('pickup', {}), 'new car', 'nothing caught before the menu opens')
  T.eq(w.calls[1][1], 'new', 'spawned new')
end

-- The menu open: Spawn new becomes Replace, keeping the config but not the spawn place.
do
  local w = world()
  T.check(w.gate:open(), 'catch put in')
  local result = w.vehicles.spawnNewVehicle('us_semi', { config = 'cfg.pc', pos = 1, rot = 2, autoEnterVehicle = true, paint = 'red' })
  T.eq(result, 'replaced', 'replace ran instead')
  T.eq(w.calls[1][1], 'replace', 'replace called')
  T.eq(w.calls[1][2], 'us_semi', 'same model')
  T.eq(w.calls[1][3].config, 'cfg.pc', 'config kept')
  T.eq(w.calls[1][3].paint, 'red', 'paint kept')
  T.eq(w.calls[1][3].pos, nil, 'spawn place dropped')
  T.eq(w.calls[1][3].autoEnterVehicle, nil, 'auto enter dropped')
  T.eq(w.calls[1][4], nil, 'replaces the player vehicle')
  T.eq(w.gate.caught, 1, 'counted')
  -- Opening again does not wrap twice.
  w.gate:open()
  w.vehicles.spawnNewVehicle('us_semi', {})
  T.eq(#w.calls, 2, 'one call each time')
end

-- The mod's own spawns, and the player out of their truck, go through as they are.
do
  local w = world()
  w.gate:open()
  w.mod = true
  w.vehicles.spawnNewVehicle('thief', { pos = 1 })
  T.eq(w.calls[1][1], 'new', 'mod spawn not caught')
  T.eq(w.calls[1][3].pos, 1, 'mod spawn keeps its options')
  w.mod, w.inTruck = false, false
  w.vehicles.spawnNewVehicle('pickup', {})
  T.eq(w.calls[2][1], 'new', 'not caught out of the own truck')
  -- A trailer keeps Spawn new: it already ends up behind the truck.
  w.inTruck = true
  w.vehicles.spawnNewVehicle('tanker', {})
  T.eq(w.calls[3][1], 'new', 'trailer not caught')
end

-- Back to driving: caught a moment longer (the pick can arrive after), then not.
do
  local w = world()
  w.gate:uiState('menu.vehicles')
  w.clock = 20
  w.gate:uiState('play')
  w.clock = 21
  w.vehicles.spawnNewVehicle('a', {})
  T.eq(w.calls[1][1], 'replace', 'still caught just after closing')
  w.clock = 20 + menuPick.CLOSE_SECONDS + 1
  w.vehicles.spawnNewVehicle('b', {})
  T.eq(w.calls[2][1], 'new', 'not caught once closed')
  -- The parts menu does not open the catch.
  w.gate:uiState('menu.vehicleconfig.parts')
  w.vehicles.spawnNewVehicle('c', {})
  T.eq(w.calls[3][1], 'new', 'parts menu leaves it off')
end

-- Never closed: the catch ends by itself.
do
  local w = world()
  w.gate:open()
  w.clock = menuPick.OPEN_SECONDS + 1
  w.vehicles.spawnNewVehicle('a', {})
  T.eq(w.calls[1][1], 'new', 'catch timed out')
end

-- BeamMP putting its own Spawn new in place: the next opening sits in front of it. Unloading puts it back.
do
  local w = world()
  w.gate:open()
  local mine = w.vehicles.spawnNewVehicle
  local mp = function() w.calls[#w.calls + 1] = { 'mp' } end
  w.vehicles.spawnNewVehicle = mp
  w.gate:open()
  T.check(w.vehicles.spawnNewVehicle == mine, 'catch back in front')
  w.gate:remove()
  T.check(w.vehicles.spawnNewVehicle == mp, 'BeamMP function put back')
  w.vehicles.spawnNewVehicle('a', {})
  T.eq(w.calls[1][1], 'mp', 'BeamMP spawns again')
end

-- The real stack check: a call from a file of this mod is the mod's own.
do
  local gate = menuPick.new({})
  T.eq(gate.env.fromMod(), false, 'test file is not the mod')
end

T.done('menu pick')
