-- Weekly Time Trials: the rules. Every week (Monday 00:00 Sydney time to the next) three of the tracks in
-- timeTrial/tracks.lua are raced, in one race car everyone buys once. Online the server keeps a board for each track
-- and pays its top three when the week ends; in single player each track has gold, silver and bronze times that pay
-- once a week. The timing is Time Trials for BeamNG.Earth's (timeTrial/session.lua, by logicbox). Pure maths; no game
-- globals. The server plugin has its own copy of the week and the pick: a test checks the two agree.
local M = {}

M.TRACKS = require('earthFreight/timeTrial/tracks')
M.BY_ID = {}
for _, t in ipairs(M.TRACKS) do M.BY_ID[t.id] = t end

-- The race car: one config for everyone, bought once on the Time Trials tab for the game's Value of it. Its tuning and
-- paint are free and kept with it; its parts are the config's and can't be changed. For now the sightseeing Moonhawk
-- (MadMerick, 29 Nov 2026), until a race car of his own.
M.RACE_CAR = { model = 'moonhawk', config = 'vehicles/moonhawk/earth_freight_sightseeing.pc', name = 'Moonhawk Sightseeing' }
-- Its price when the game can't read the config's Value.
M.RACE_CAR_PRICE = 56000
-- How many tracks each week.
M.PER_WEEK = 3
-- Online: what 1st, 2nd and 3rd on each track are paid when the week ends (the server's own setting is the one paid).
M.PRIZES = { 500000, 250000, 100000 }
-- Single player: each track's medals, as an average speed over its length, and what each pays, once a week.
M.MEDALS = {
  { id = 'gold', name = 'Gold', kmh = 80, pay = 50000 },
  { id = 'silver', name = 'Silver', kmh = 65, pay = 25000 },
  { id = 'bronze', name = 'Bronze', kmh = 50, pay = 10000 },
}
-- Online, a run with a reset doesn't count for the board. A reset still adds this to the clock, as in single player.
M.RESET_PENALTY = 5
-- A section between checkpoints faster than this on average, in a straight line, isn't believed.
M.MAX_KMH = 300
-- The car must be within this of the start to stage there after a teleport, and is set down on the line.
M.START_METRES = 200
-- Damage up to this is a scratch: the car can still start. More needs the free repair first.
M.DAMAGE_OK = 50

-- Sydney's clock: AEST (UTC+10), and AEDT (UTC+11) from the first Sunday in October at 2:00 to the first Sunday in
-- April at 3:00. Days from 1970-01-01 for a date (Howard Hinnant's days_from_civil).
local function days(y, m, d)
  y = m <= 2 and y - 1 or y
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local mp = (m + 9) % 12
  local doy = math.floor((153 * mp + 2) / 5) + d - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
end
local function year(utc)
  -- Close enough to find the year (the switches are far from New Year).
  return 1970 + math.floor(utc / 31556952)
end
-- The first Sunday of a month, as days from 1970.
local function firstSunday(y, m)
  local d = days(y, m, 1)
  local weekday = (d + 4) % 7 -- 0 is Sunday (1970-01-01 was a Thursday)
  return d + (7 - weekday) % 7
end
-- The UTC moment of a switch on a first Sunday: both happen at 16:00 UTC the Saturday before.
local function switchAt(y, m) return firstSunday(y, m) * 86400 - 8 * 3600 end

-- Sydney's offset from UTC, in seconds, at a UTC moment.
function M.sydneyOffset(utc)
  local y = year(utc)
  for _, yy in ipairs({ y - 1, y, y + 1 }) do
    if utc >= switchAt(yy, 10) and utc < switchAt(yy + 1, 4) then return 11 * 3600 end
  end
  return 10 * 3600
end

-- The week a UTC moment is in: { index, starts, ends } (UTC seconds). Weeks run Monday 00:00 to Monday 00:00
-- Sydney time; index counts them from 1970 (week 0 started on Monday 5 January 1970... less 3 days).
function M.week(utc)
  utc = math.floor(tonumber(utc) or 0)
  local localDay = math.floor((utc + M.sydneyOffset(utc)) / 86400)
  local index = math.floor((localDay + 3) / 7)
  local function startOf(i)
    local localStart = (i * 7 - 3) * 86400
    return localStart - M.sydneyOffset(localStart - 10 * 3600)
  end
  return { index = index, starts = startOf(index), ends = startOf(index + 1) }
end

-- A number for a string, the same in LuaJIT and the server's Lua 5.3.
local function hash(text)
  local h = 7
  for i = 1, #text do h = (h * 131 + text:byte(i)) % 2147483647 end
  return h
end
M.hash = hash

-- One week's tracks, given last week's (a set of ids): PER_WEEK of them in a shuffled order seeded by the week, none
-- of last week's while there are enough others, and at least one circuit when there is one.
local function pickOne(index, list, last)
  local order = {}
  for _, t in ipairs(list) do order[#order + 1] = { t = t, h = hash(index .. ':' .. t.id) } end
  table.sort(order, function(a, b) if a.h ~= b.h then return a.h < b.h end return a.t.id < b.t.id end)
  local fresh, old = {}, {}
  for _, o in ipairs(order) do
    if last[o.t.id] then old[#old + 1] = o.t else fresh[#fresh + 1] = o.t end
  end
  local pool = {}
  for _, t in ipairs(fresh) do pool[#pool + 1] = t end
  for _, t in ipairs(old) do pool[#pool + 1] = t end
  local chosen = {}
  for i = 1, math.min(M.PER_WEEK, #pool) do chosen[i] = pool[i] end
  local function circuit(t) return t.type == 'circuit' end
  local has = false
  for _, t in ipairs(chosen) do has = has or circuit(t) end
  if not has and #chosen > 0 then
    for i = #chosen + 1, #pool do
      if circuit(pool[i]) then chosen[#chosen] = pool[i]; break end
    end
  end
  return chosen
end

-- The week the weekly tracks started from (23 November 2026): each week's tracks follow on from the week before's,
-- from here on, so the same week always gets the same tracks, and on the server too.
M.FIRST_WEEK = 2969

-- The ids of week index's tracks, from list (M.TRACKS when nil).
function M.pick(index, list)
  list = list or M.TRACKS
  local last, chosen = {}, {}
  for i = math.min(index, M.FIRST_WEEK), index do
    chosen = pickOne(i, list, last)
    last = {}
    for _, t in ipairs(chosen) do last[t.id] = true end
  end
  local ids = {}
  for i, t in ipairs(chosen) do ids[i] = t.id end
  return ids
end

local R = 6371008.8
local function metres(a, b)
  local p1, p2 = math.rad(a.lat), math.rad(b.lat)
  local dp, dl = p2 - p1, math.rad(b.lon - a.lon)
  local h = math.sin(dp / 2) ^ 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ^ 2
  return 2 * R * math.asin(math.min(1, math.sqrt(h)))
end

-- The straight-line metres of each section in the order it's driven: a sprint's start to its finish, a circuit's
-- one lap back to the start.
function M.sections(track)
  local cps, out = track.checkpoints, {}
  for i = 2, #cps do out[#out + 1] = metres(cps[i - 1], cps[i]) end
  if track.type == 'circuit' then out[#out + 1] = metres(cps[#cps], cps[1]) end
  return out
end

-- Whether a run's time and splits (since GO, one per checkpoint after the start, the last being the finish) could
-- have been driven: true, or false and why ('splits' or 'too_fast').
function M.believable(track, time, splits)
  local sections = M.sections(track)
  if type(time) ~= 'number' or time <= 0 or type(splits) ~= 'table' or #splits ~= #sections then return false, 'splits' end
  local before = 0
  for i, s in ipairs(splits) do
    if type(s) ~= 'number' or s < before then return false, 'splits' end
    if (s - before) < sections[i] / (M.MAX_KMH / 3.6) then return false, 'too_fast' end
    before = s
  end
  if math.abs(splits[#splits] - time) > 0.5 then return false, 'splits' end
  return true
end

-- A track's medal times in seconds: { { id, name, seconds, pay } } best first.
function M.medalTimes(track)
  local out = {}
  for i, m in ipairs(M.MEDALS) do
    out[i] = { id = m.id, name = m.name, pay = m.pay, seconds = math.floor(track.length / (m.kmh / 3.6) + 0.5) }
  end
  return out
end

-- The medals a time wins: the best one and every one below it, best first.
function M.medalsFor(track, seconds)
  local out = {}
  for _, m in ipairs(M.medalTimes(track)) do
    if seconds <= m.seconds then out[#out + 1] = m end
  end
  return out
end

-- '3:12.408', or '48.020' under a minute.
function M.clock(seconds)
  if type(seconds) ~= 'number' or seconds ~= seconds or seconds < 0 then return '--' end
  local ms = math.floor(seconds * 1000 + 0.5)
  local m, s, f = math.floor(ms / 60000), math.floor(ms / 1000) % 60, ms % 1000
  if m > 0 then return string.format('%d:%02d.%03d', m, s, f) end
  return string.format('%d.%03d', s, f)
end

return M
