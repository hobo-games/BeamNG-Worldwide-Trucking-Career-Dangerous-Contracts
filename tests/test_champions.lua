local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
require('fixtures')
local MPC = require('earthFreight/multiplayer')

-- Champion plates from the server: only the four kinds, with a season number.
do
  T.eq(MPC.cleanPlate('S1 CHAMP'), 'S1 CHAMP', 'champion')
  T.eq(MPC.cleanPlate('S12 CORP'), 'S12 CORP', 'corp')
  T.eq(MPC.cleanPlate('S3 2ND'), 'S3 2ND', '2nd'); T.eq(MPC.cleanPlate('S3 3RD'), 'S3 3RD', '3rd')
  T.eq(MPC.cleanPlate('S1 KING'), nil, 'nothing else'); T.eq(MPC.cleanPlate('"S1 CHAMP'), nil, 'no quotes')
  T.eq(MPC.cleanPlate(12), nil, 'not a number')
end

-- The players list keeps each player's plate and wins, and this game's own id and plate.
do
  local s = MPC.new({ send = function() end, encode = function() return '' end, decode = require('json').decode })
  s.state = 'server'
  s:receive('wwtcPlayers', require('json').encode({ v = 1, id = 4, plate = 'S1 CORP', players = {
    { id = 2, name = 'Hybrid', plate = 'S1 CHAMP', wins = 1 }, { id = 7, name = 'Sam', plate = 'S1 BOSS' }, { id = 9, name = 'Ruby' } } }))
  T.eq(s.myId, 4, 'our own id'); T.eq(s.myPlate, 'S1 CORP', 'and plate')
  T.eq(s.players[1].wins, 1, 'wins kept'); T.eq(s.players[2].plate, nil, 'a made-up plate is dropped')
  local plates, any = MPC.plates(s)
  T.check(any and plates[4] == 'S1 CORP' and plates[2] == 'S1 CHAMP' and plates[7] == nil and plates[9] == nil, 'plates by player id')
  T.eq(select(2, MPC.plates({ players = { { id = 1 } } })), false, 'nobody with a plate: nothing to do')

  -- The game puts them on each owner's cars, once: car 10 is ours (4-0), 11 Hybrid's (2-0), 12 Ruby's (9-0).
  local drawn, fields = {}, { [10] = '', [11] = 'S1 CHAMP', [12] = 'RUBY 1' }
  local function car(id) return { getID = function() return id end, getDynDataFieldbyName = function() return fields[id] end } end
  rawset(_G, 'MPVehicleGE', { getServerVehicleID = function(id) return ({ [10] = '4-0', [11] = '2-0', [12] = '9-0' })[id] end })
  rawset(_G, 'getAllVehicles', function() return { car(10), car(11), car(12) } end)
  rawset(_G, 'core_vehicles', { setPlateText = function(text, id) drawn[#drawn + 1] = id .. ' ' .. text; fields[id] = text end })
  local g = MPC.game()
  T.check(g.applyPlates(plates), 'applied')
  T.eq(#drawn, 1, 'only the plate not showing yet is drawn'); T.eq(drawn[1], '10 S1 CORP', 'on our car')
  T.eq(fields[12], 'RUBY 1', 'a car whose owner has no honour keeps its own plate')
  g.applyPlates(plates)
  T.eq(#drawn, 1, 'and not again')
  rawset(_G, 'MPVehicleGE', nil); rawset(_G, 'getAllVehicles', nil); rawset(_G, 'core_vehicles', nil)
  T.eq(MPC.game().applyPlates(plates), false, 'nothing to do outside BeamMP')
end

-- The Hall of Fame on the Land Race tab.
do
  local b = MPC.cleanBoard({ board = {}, hall = { { season = 1, owner = 'Hybrid', members = { 'Kez' }, land = 15.2, why = 'land',
    podium = { { owner = 'Sam', land = 9.1 }, { owner = 'Ruby', land = 4 }, { owner = 'Extra' } } }, { owner = 'no season' } } })
  T.eq(#b.hall, 1, 'one season, the bad entry dropped')
  T.check(b.hall[1].owner == 'Hybrid' and b.hall[1].members[1] == 'Kez' and b.hall[1].land == 15.2, 'the winner')
  T.check(#b.hall[1].podium == 2 and b.hall[1].podium[1].owner == 'Sam' and b.hall[1].podium[2].owner == 'Ruby', '2nd and 3rd only')
  T.eq(MPC.cleanBoard({ board = {} }).hall, nil, 'no Hall of Fame before a season is won')
end

T.done('Season prizes')
