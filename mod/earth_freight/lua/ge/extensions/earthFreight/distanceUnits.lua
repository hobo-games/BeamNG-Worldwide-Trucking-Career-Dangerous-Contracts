-- How distances and speeds read in the game's messages: kilometres or miles. The player picks it with the
-- km | mi switch on the HUD (kept in the HUD's browser storage), and the HUD sends it here each time it opens.
-- Only the words change: the game, its saves and the server all keep working in metres and km.
local M = {}

M.METRES_PER_MILE = 1609.344
M.imperial = false

-- 'mi' for miles, anything else for kilometres.
function M.set(units)
  M.imperial = units == 'mi'
  return true
end

function M.name() return M.imperial and 'mi' or 'km' end

-- A number of km in the player's unit, as a number.
function M.fromKm(km)
  km = tonumber(km) or 0
  return M.imperial and km * 1000 / M.METRES_PER_MILE or km
end

-- A distance given in km, as text: '12.3 km' or '7.6 mi'. fmt is a string.format pattern for the number,
-- '%.1f' unless given. '%d' rounds to whole ones, except under 10 miles, where a round number of km
-- (2 km, 5 km) would lose too much: those get one decimal, without a trailing '.0'.
function M.km(km, fmt)
  local v = M.fromKm(km)
  if fmt == nil then fmt = '%.1f' end
  if fmt == '%d' and M.imperial and v < 10 then
    return (string.format('%.1f', v):gsub('%.0$', '')) .. ' ' .. M.name()
  end
  if fmt == '%d' then v = math.floor(v + 0.5) end
  return string.format(fmt, v) .. ' ' .. M.name()
end

-- The same, given in metres.
function M.metres(metres, fmt) return M.km((tonumber(metres) or 0) / 1000, fmt) end

-- A speed given in km/h, as text: '80 km/h' or '50 mph'.
function M.kmh(kmh)
  kmh = tonumber(kmh) or 0
  if M.imperial then return math.floor(kmh * 1000 / M.METRES_PER_MILE + 0.5) .. ' mph' end
  return math.floor(kmh + 0.5) .. ' km/h'
end

return M
