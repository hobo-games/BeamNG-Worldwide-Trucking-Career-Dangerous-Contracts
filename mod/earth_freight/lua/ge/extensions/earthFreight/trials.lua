-- Weekly Time Trials: the rules. Every week (Monday 00:00 Sydney time to the next) three tracks are raced, in one
-- race car everyone has. Time Trials are online only: the server keeps a board for each track and pays its top three
-- when the week ends. Pure maths; no game globals. The server plugin has its own copy of the week and the pick: a test checks the two agree.
local M = {}

-- Set to a line for the tab to pause Time Trials (no run can start, and the tab says why). nil: they're on.
M.PAUSED = nil

-- The built-in tracks: none until the new ones come with the rebuild. Tracks players made come from the server
-- (M.register).
M.TRACKS = {}
M.BY_ID = {}
for _, t in ipairs(M.TRACKS) do M.BY_ID[t.id] = t end

-- The race car: MadMerick's ETK I-Series, the same for everyone, bought once on the Time Trials tab for the game's Value
-- of it. Before each run the player picks its tyres: Road (MadMerick's race kit on sport tyres) or Rally (his rally
-- kit on rally tyres, with rally suspension and lights), each its own config. Its tuning and paint are free and kept with it; its parts are the config's and can't
-- be changed. config is the Road one, for its price.
M.RACE_CAR = { model = 'etki', config = 'vehicles/etki/earth_freight_racecar_road.pc', name = 'ETK I-Series race car' }
M.TYRES = {
  road = { id = 'road', name = 'Road', about = 'race kit on sport tyres, for tarmac', config = 'vehicles/etki/earth_freight_racecar_road.pc' },
  rally = { id = 'rally', name = 'Rally', about = 'rally kit on rally tyres, for gravel and dirt', config = 'vehicles/etki/earth_freight_racecar_rally.pc' },
}
M.TYRE_ORDER = { 'road', 'rally' }
-- The config for a tyre choice (Road when it isn't one).
function M.raceConfig(tyres) return (M.TYRES[tyres] or M.TYRES.road).config end
-- The tyre choice a config is, or nil.
function M.tyresOf(config)
  for _, id in ipairs(M.TYRE_ORDER) do if M.TYRES[id].config == config then return id end end
end
-- Its price when the game can't read the config's Value.
-- How many tracks each week.
M.PER_WEEK = 3
-- Online: what 1st, 2nd and 3rd on each track are paid when the week ends (the server's own setting is the one paid).
M.PRIZES = { 500000, 250000, 100000 }
-- A run with a reset doesn't count for the board.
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

-- Each section's metres for the speed check: along the road the track's maker drove (track.road) where the track has
-- it, else the straight line.
function M.checkMetres(track)
  local out = M.sections(track)
  local road = type(track.road) == 'table' and #track.road == #out and track.road or nil
  if road then
    for i, m in ipairs(out) do out[i] = math.max(m, road[i]) end
  end
  return out
end

-- Whether a run's time and splits (since GO, one per checkpoint after the start, the last being the finish) could
-- have been driven: true, or false and why ('splits' or 'too_fast').
function M.believable(track, time, splits)
  local sections = M.checkMetres(track)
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

-- Tracks players made (Player tracks, playerTracks.lua): sent by the server with the week's tracks and raced online
-- like the built-in ones. The server checks them the same way when they're made, and keeps them.
M.MIN_WIDTH, M.MAX_WIDTH, M.DEFAULT_WIDTH = 3, 60, 12
M.MAX_CHECKPOINTS = 40
M.CIRCUIT_MIN = 3
M.MIN_METRES, M.MAX_METRES = 1000, 60000
-- A section's road can be at most this many times its straight line (plus 500 m).
M.ROAD_TIMES = 5
M.NAME_MAX = 40
-- How many tracks a player can send the server a week, unless the server says otherwise (admins have no limit).
M.SUBMITS_PER_WEEK = 5

-- A track's name, tidied: letters, digits, spaces and a few marks, at most NAME_MAX characters. nil when nothing's left.
function M.trackName(text)
  if type(text) ~= 'string' then return nil end
  local name = text:gsub("[^%w%s%.,'!%(%)%-\128-\255]", ''):gsub('%s+', ' '):gsub('^ ', ''):gsub(' $', '')
  if #name > M.NAME_MAX then name = name:sub(1, M.NAME_MAX):gsub('[\128-\191]+$', ''):gsub('[\192-\255]$', ''):gsub(' $', '') end
  return name ~= '' and name or nil
end

local function number(v, low, high)
  return type(v) == 'number' and v == v and v >= low and v <= high
end

-- A made track checked: { id, name, type, length, checkpoints = { { lat, lon, alt, heading, width } }, road, made = true },
-- or nil and why. The length is the straight lines between its checkpoints (and back to the start on a circuit). road
-- (optional, from the track builder) is the metres driven along each section when it was made: kept when each is at
-- least its straight line, and at most ROAD_TIMES that plus 500 m.
function M.checkTrack(d)
  if type(d) ~= 'table' then return nil, 'not a track' end
  if type(d.id) ~= 'string' or not d.id:match('^[a-z0-9_]+$') or #d.id > 32 then return nil, 'id' end
  local name = M.trackName(d.name)
  if not name then return nil, 'Give the track a name.' end
  local circuit = d.type == 'circuit'
  if d.type ~= 'circuit' and d.type ~= 'sprint' then return nil, 'Pick sprint or circuit.' end
  local cps = type(d.checkpoints) == 'table' and d.checkpoints or {}
  if #cps < 2 then return nil, 'A track needs a start and at least one more checkpoint.' end
  if circuit and #cps < M.CIRCUIT_MIN then return nil, 'A circuit needs at least ' .. M.CIRCUIT_MIN .. ' checkpoints.' end
  if #cps > M.MAX_CHECKPOINTS then return nil, 'At most ' .. M.MAX_CHECKPOINTS .. ' checkpoints.' end
  local out = {}
  for i, c in ipairs(cps) do
    if type(c) ~= 'table' or not number(c.lat, -90, 90) or not number(c.lon, -180, 180) or not number(c.alt, -500, 9000)
        or not number(c.heading, 0, 360) or not number(c.width, M.MIN_WIDTH, M.MAX_WIDTH) then
      return nil, 'Checkpoint ' .. i .. ' is not a place.'
    end
    out[i] = { lat = c.lat, lon = c.lon, alt = c.alt, heading = c.heading, width = c.width }
  end
  local track = { id = d.id, name = name, type = circuit and 'circuit' or 'sprint', checkpoints = out, made = true }
  local length = 0
  for i, m in ipairs(M.sections(track)) do
    if m < 20 then return nil, 'Checkpoints ' .. i .. ' and ' .. (i % #out + 1) .. ' are too close together.' end
    length = length + m
  end
  if length < M.MIN_METRES then return nil, 'Too short: a track must be at least ' .. M.MIN_METRES / 1000 .. ' km.' end
  if length > M.MAX_METRES then return nil, 'Too long: at most ' .. M.MAX_METRES / 1000 .. ' km.' end
  track.length = math.floor(length + 0.5)
  local straight = M.sections(track)
  if type(d.road) == 'table' and #d.road == #straight then
    local road = {}
    for i, m in ipairs(straight) do
      local r = d.road[i]
      if not number(r, m * 0.98, m * M.ROAD_TIMES + 500) then road = nil; break end
      road[i] = math.floor(math.max(r, m) + 0.5)
    end
    track.road = road
  end
  return track
end

-- The server's made tracks (a list of track tables): each one that checks out is kept by its id, as long as it isn't
-- one of the built-in ids. Returns how many.
function M.register(defs)
  local n = 0
  if type(defs) ~= 'table' then return n end
  for i = 1, math.min(#defs, 10) do
    local d = defs[i]
    local existing = type(d) == 'table' and M.BY_ID[d.id]
    if not (existing and not existing.made) then
      local t = M.checkTrack(d)
      if t then M.BY_ID[t.id] = t; n = n + 1 end
    end
  end
  return n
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
