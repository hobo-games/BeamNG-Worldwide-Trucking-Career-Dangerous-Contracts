local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
require('fixtures')
local units = require('earthFreight/distanceUnits')
local trials = require('earthFreight/trials')

-- The km | mi switch (distanceUnits.lua): kilometres until the HUD says miles, and only the words change.
do
  T.eq(units.imperial, false, 'kilometres by default')
  T.eq(units.km(12.34), '12.3 km', 'one decimal in km')
  T.eq(units.metres(2000, '%d'), '2 km', 'whole km')
  T.eq(units.kmh(80), '80 km/h', 'speed in km/h')
  T.check(units.set('mi'), 'miles picked')
  T.eq(units.km(16.09344), '10.0 mi', 'km to miles')
  T.eq(units.metres(1609.344 * 25.6), '25.6 mi', 'metres to miles')
  T.eq(units.km(800, '%d'), '497 mi', 'whole miles')
  T.eq(units.metres(2000, '%d'), '1.2 mi', 'a small whole number of km keeps a decimal in miles')
  T.eq(units.km(1.609344, '%d'), '1 mi', 'without a trailing .0')
  T.eq(units.kmh(80), '50 mph', 'speed in mph')
  T.eq(units.name(), 'mi', 'named mi')
  T.eq(require('earthFreight/core').setUnits('km'), true, 'the HUD switches it back through core')
  T.eq(units.imperial, false, 'back to kilometres')
  units.set('nonsense'); T.eq(units.imperial, false, 'anything else is kilometres')
end

-- A game message follows it: Time Trials' track rules.
do
  local function far(metres) return { lat = metres / 111195, lon = 0, alt = 0, heading = 0, width = 10 } end
  local track = { id = 'x', name = 'Long one', type = 'sprint', checkpoints = { far(0), far(30000), far(61000) } }
  local _, why = trials.checkTrack(track)
  do
    T.check(why:find('60 km', 1, true) ~= nil, 'the limit in km: ' .. tostring(why))
    units.set('mi')
    _, why = trials.checkTrack(track)
    T.check(why:find('37 mi', 1, true) ~= nil, 'the limit in miles: ' .. tostring(why))
    units.set('km')
  end
end

T.done('km | mi switch')
