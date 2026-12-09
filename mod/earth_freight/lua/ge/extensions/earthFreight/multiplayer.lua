-- Careers on a BeamMP server. On a server running the Worldwide Trucking server plugin
-- (MadMerick's own server), the career is the server's: it is fetched on joining, kept in a folder of its
-- own on this PC while playing (never the single-player save folder), and every save is sent back to the server.
-- On a server without the plugin, the multiplayer career is kept on this PC only, again apart from the single-player
-- one. The messages and frames are described at the top of the server plugin. No game globals here: the game's
-- sending, JSON and files are given to new().
local persistence = require('earthFreight/persistence')
local mayday = require('earthFreight/mayday')
local M = {
  PROTO = 1, CHUNK = 20000, SAVE_MAX = 4 * 1024 * 1024,
  ROOT = '/settings/earthFreight/mp/',
  -- How long to wait for the server's answer before treating it as a server without the plugin.
  WAIT_SECONDS = 20,
  -- The question is asked again every HELLO_EVERY seconds while waiting: one asked while BeamMP is still joining can
  -- be lost, which left a player on a trucking server with a career kept on their PC instead of the server's. After
  -- giving up it is still asked every LATE_EVERY seconds for LATE_FOR seconds, and a late answer brings the server's
  -- career in.
  HELLO_EVERY = 5, LATE_EVERY = 15, LATE_FOR = 600,
  -- A save the server hasn't confirmed after CONFIRM_SECONDS is shown as not kept there yet, and sent again every
  -- RESEND_EVERY seconds until it is. BeamMP can lose a player while their game keeps running (a "ghost"
  -- connection): their saves then never reach the server, and joining again used to bring back the server's older
  -- career over the newer one on their PC.
  CONFIRM_SECONDS = 30, RESEND_EVERY = 30,
  -- Next to the career's save slots: the generation and money of the newest save sent and not yet confirmed. A
  -- save on this PC newer than the server's is only kept on joining when it matches this, so a copy edited by hand
  -- still loses to the server's.
  UNCONFIRMED = 'unconfirmed.json',
}
-- This copy's build number, written into the ZIP by the release workflow (tools/package.py); nil in a copy not
-- built by it. Sent on joining, so a server can turn away an older copy than its own.
do
  local ok, build = pcall(require, 'earthFreight/build')
  M.BUILD = ok and type(build) == 'number' and build or nil
end
M.KEYS = M.ROOT .. 'keys.json'
M.LOCAL = M.ROOT .. 'local/'
M.PREFS = M.ROOT .. 'prefs.json'

-- Text from the server for the HUD: one line, trimmed, at most max characters.
function M.cleanText(value, max)
  if type(value) ~= 'string' then return nil end
  value = value:gsub('%c', ' '):gsub('^%s+', ''):gsub('%s+$', '')
  if value == '' then return nil end
  return value:sub(1, max or 60)
end

-- The server's player list, checked: an id and a name each, and a town where the server knows it.
-- A champion plate from the server (S1 CHAMP, S12 CORP, S3 2ND, S3 3RD): nil unless it is one.
function M.cleanPlate(v)
  if type(v) ~= 'string' or #v > 12 then return nil end
  local season, what = v:match('^S(%d+) (%u+)$')
  if not season and v:match('^S%d+ [23][NR]D$') then return v end
  return season and (what == 'CHAMP' or what == 'CORP') and v or nil
end

function M.cleanPlayers(list)
  local out = {}
  for _, p in ipairs(list) do
    if type(p) == 'table' and type(p.id) == 'number' and p.id >= 0 and p.id == math.floor(p.id) and #out < 64 then
      local lat, lon = tonumber(p.latitude), tonumber(p.longitude)
      local spot = lat and lon and math.abs(lat) <= 90 and math.abs(lon) <= 180 and { latitude = lat, longitude = lon } or nil
      local wins = tonumber(p.wins)
      out[#out + 1] = { id = p.id, name = M.cleanText(p.name, 32) or 'A trucker', town = M.cleanText(p.town, 40),
        region = M.cleanText(p.region, 60), doing = M.cleanText(p.doing, 80), near = spot, plate = M.cleanPlate(p.plate),
        wins = wins and wins >= 1 and wins < 1000 and math.floor(wins) or nil }
    end
  end
  return out
end

-- The admin robber's list (wwtcAdmin), sent only to the server's admins: the players who can be robbed now, by id, name,
-- town and what they're doing.
function M.cleanTargets(list)
  local out = {}
  for _, p in ipairs(type(list) == 'table' and list or {}) do
    if type(p) == 'table' and type(p.id) == 'number' and p.id >= 0 and p.id == math.floor(p.id) and #out < 64 then
      out[#out + 1] = { id = p.id, name = M.cleanText(p.name, 32) or 'A trucker', town = M.cleanText(p.town, 40),
        doing = M.cleanText(p.doing, 80) }
    end
  end
  return out
end

-- A { latitude, longitude } from the server, checked, or nil.
local function spotOf(t)
  local lat, lon = type(t) == 'table' and tonumber(t.latitude), type(t) == 'table' and tonumber(t.longitude)
  if not lat or not lon or math.abs(lat) > 90 or math.abs(lon) > 180 then return nil end
  return { latitude = lat, longitude = lon }
end

-- A corp's members or join requests from the server: { id, name } each.
local function people(list)
  local out = {}
  for _, m in ipairs(type(list) == 'table' and list or {}) do
    local id = type(m) == 'table' and tonumber(m.id)
    if id and id >= 1 and id == math.floor(id) and #out < 32 then out[#out + 1] = { id = id, name = M.cleanText(m.name, 32) or 'A trucker' } end
  end
  return out
end

-- The server's bases of operations, checked: each owner's name, the town, its centre and the circle's radius in km,
-- and whether it is this player's own. Since corps (Magnate 3) also its number, its members, whether it is full,
-- half its members' wealth (which grows the circle), and for this player: whether they are a member (then the yard,
-- the owner's spot) or have asked to join, and for the owner the requests waiting.
-- Since the land race (Magnate 4) also each base's outposts (its corp's further bases: town, centre and radius), the
-- share of Earth's land its corp holds (land, a percentage), and for this player's own corp: whether its newest circle
-- is full size (grown), the corp wealth that fills it (fullAt) and the corp's wealth now.
local function outpostsOf(list)
  local out = {}
  for _, o in ipairs(type(list) == 'table' and list or {}) do
    local spot, r = spotOf(o), type(o) == 'table' and tonumber(o.radiusKm)
    if spot and r and r > 0 and r <= 20000 and #out < 64 then
      out[#out + 1] = { town = M.cleanText(o.town, 40), latitude = spot.latitude, longitude = spot.longitude, radiusKm = r }
    end
  end
  return out
end
local function money(v)
  v = tonumber(v)
  return v and v >= 0 and v < 1e15 and math.floor(v) or nil
end
local function percent(v)
  v = tonumber(v)
  return v and v >= 0 and v <= 100 and v or nil
end

function M.cleanBases(list)
  local out = {}
  for _, b in ipairs(type(list) == 'table' and list or {}) do
    local lat, lon, r = type(b) == 'table' and tonumber(b.latitude), type(b) == 'table' and tonumber(b.longitude),
      type(b) == 'table' and tonumber(b.radiusKm)
    if lat and lon and r and math.abs(lat) <= 90 and math.abs(lon) <= 180 and r > 0 and r <= 20000 and #out < 256 then
      local id, extra = tonumber(b.id), tonumber(b.memberWealth)
      local corp = b.corp == true and b.mine ~= true
      out[#out + 1] = { name = M.cleanText(b.name, 32) or 'A trucker', town = M.cleanText(b.town, 40),
        latitude = lat, longitude = lon, radiusKm = r, mine = b.mine == true,
        id = id and id >= 1 and id == math.floor(id) and id or nil,
        memberWealth = extra and extra >= 0 and extra < 1e15 and math.floor(extra) or 0,
        members = people(b.members), full = b.full == true, held = b.held == true,
        corp = corp, asked = b.asked == true and not corp, yard = corp and spotOf(b.yard) or nil,
        requests = b.mine == true and people(b.requests) or nil,
        outposts = outpostsOf(b.outposts), land = percent(b.land) or 0, grown = b.grown == true,
        fullAt = money(b.fullAt), wealth = money(b.wealth), worth = money(b.worth) }
    end
  end
  return out
end

-- The land race from the server, checked: the land that wins (a percentage), the seconds left when it came (at the
-- session clock now), and who leads with how much. nil if it's missing.
function M.cleanRace(r, now)
  if type(r) ~= 'table' then return nil end
  local left = tonumber(r.left)
  return { win = percent(r.win), left = left and left >= 0 and left < 3650 * 86400 and math.floor(left) or nil, at = now or 0,
    leader = M.cleanText(r.leader, 32), leaderLand = percent(r.leaderLand) }
end

-- The season's leaderboard from the server, checked (wwtcBoard): the top truckers by wealth with their place, base towns
-- (every town a corp's owner holds), the corp a member is in,
-- deliveries and season wins, which one is this player, this player's own row when they're further down, and the
-- last season's winner. nil if it's missing.
local function boardRow(r)
  if type(r) ~= 'table' then return nil end
  local rank, wealth = tonumber(r.rank), money(r.wealth)
  if not rank or rank < 1 or rank > 100000 or rank ~= math.floor(rank) or not wealth then return nil end
  local deliveries, wins = tonumber(r.deliveries), tonumber(r.wins)
  return { rank = rank, name = M.cleanText(r.name, 32) or 'A trucker', baseTown = M.cleanText(r.baseTown, 40), corp = M.cleanText(r.corp, 32), wealth = wealth,
    deliveries = deliveries and deliveries >= 0 and deliveries < 1e9 and math.floor(deliveries) or 0,
    wins = wins and wins >= 1 and wins < 1000 and math.floor(wins) or nil, mine = r.mine == true }
end
local function cleanWinner(w, season)
  if type(w) ~= 'table' or not tonumber(w.season or season) then return nil end
  local members = {}
  for _, m in ipairs(type(w.members) == 'table' and w.members or {}) do
    local name = M.cleanText(m, 32)
    if name and #members < 32 then members[#members + 1] = name end
  end
  return { season = math.floor(tonumber(w.season or season)), owner = M.cleanText(w.owner, 32) or 'A trucker', town = M.cleanText(w.town, 40),
    members = #members > 0 and members or nil, land = percent(w.land) }
end
function M.cleanBoard(d)
  if type(d) ~= 'table' or type(d.board) ~= 'table' then return nil end
  local board = {}
  for _, r in ipairs(d.board) do
    local row = boardRow(r)
    if row and #board < 20 then board[#board + 1] = row end
  end
  local winner = cleanWinner(d.winner)
  -- The Hall of Fame: every season's winner, newest first, each with 2nd and 3rd place.
  local hall = {}
  for _, w in ipairs(type(d.hall) == 'table' and d.hall or {}) do
    local e = cleanWinner(w)
    if e and #hall < 20 then
      local podium = {}
      for _, q in ipairs(type(w.podium) == 'table' and w.podium or {}) do
        local c = cleanWinner(q, e.season)
        if c and #podium < 2 then podium[#podium + 1] = c end
      end
      e.podium = #podium > 0 and podium or nil
      e.why = w.why == 'time' and 'time' or nil
      hall[#hall + 1] = e
    end
  end
  local season, day, truckers = tonumber(d.season), tonumber(d.day), tonumber(d.truckers)
  local me = boardRow(d.me)
  if me then me.mine = true end
  return { season = season and season >= 1 and math.floor(season) or nil, day = day and day >= 1 and day < 100000 and math.floor(day) or nil,
    truckers = truckers and truckers >= 0 and truckers < 1e6 and math.floor(truckers) or nil,
    board = board, me = me, winner = winner, hall = #hall > 0 and hall or nil }
end

-- The server's "while you were away" summary, checked: how long ago this player left, their leaderboard place now and
-- then, the turf tolls paid to them (the biggest payers by name) and what happened to their corp. nil if it's empty.
local function whole(v, max)
  v = tonumber(v)
  return v and v >= 0 and v <= (max or 1e12) and math.floor(v) or nil
end
function M.cleanAway(d)
  if type(d) ~= 'table' then return nil end
  local away = { since = whole(d.since, 3650 * 86400), place = whole(d.place, 1e6), was = whole(d.was, 1e6),
    of = whole(d.of, 1e6), news = {} }
  if away.place == 0 then away.place = nil end
  if away.was == 0 then away.was = nil end
  local t = type(d.tolls) == 'table' and d.tolls or nil
  local amount = t and whole(t.amount, 1e9)
  if amount and amount > 0 then
    local from = {}
    for _, f in ipairs(type(t.from) == 'table' and t.from or {}) do
      local paid = type(f) == 'table' and whole(f.amount, 1e9)
      if paid and #from < 5 then from[#from + 1] = { name = M.cleanText(f.name, 32) or 'A trucker', amount = paid } end
    end
    away.tolls = { amount = amount, jobs = math.max(1, whole(t.jobs, 1e6) or 1), from = from, others = whole(t.others, 1e6) }
  end
  for _, line in ipairs(type(d.news) == 'table' and d.news or {}) do
    local text = M.cleanText(line, 160)
    if text and #away.news < 10 then away.news[#away.news + 1] = text end
  end
  if not away.since and not away.tolls and #away.news == 0 then return nil end
  return away
end

local function validId(k) return type(k) == 'string' and #k == 32 and not k:find('[^0-9a-f]') end

-- On joining: the save on this PC in dir when it is newer than the server's (serverSave, or nil for none) and is
-- the one this PC sent and the server never confirmed (UNCONFIRMED). Otherwise nil, and the server's career wins.
function M.unsent(io, dir, serverSave)
  local ok, present = pcall(io.exists, dir .. M.UNCONFIRMED)
  if not ok or not present then return nil end
  local readOK, marker = pcall(io.read, dir .. M.UNCONFIRMED)
  if not readOK or type(marker) ~= 'table' then return nil end
  local save = persistence.new(io, dir):load()
  if not save or save.generation ~= marker.generation or save.progression.balance ~= marker.balance then return nil end
  local serverGeneration = serverSave and tonumber(serverSave.generation) or 0
  if save.generation <= serverGeneration then return nil end
  return save
end

-- Splits text into frames ('v|id|i|n|piece'), as the server does.
function M.frames(id, text, size)
  size = size or M.CHUNK
  local n = math.max(1, math.ceil(#text / size))
  local out = {}
  for i = 1, n do
    out[i] = table.concat({ tostring(M.PROTO), tostring(id), tostring(i), tostring(n), text:sub((i - 1) * size + 1, i * size) }, '|')
  end
  return out
end

-- Adds a frame to an inbox; the whole message once its last piece is in, else nil.
function M.receive(inbox, frame)
  if type(frame) ~= 'string' then return nil end
  local v, id, i, n, piece = frame:match('^(%d+)|(%d+)|(%d+)|(%d+)|(.*)$')
  v, i, n = tonumber(v), tonumber(i), tonumber(n)
  if v ~= M.PROTO or not i or not n or n < 1 or i < 1 or i > n or n * M.CHUNK > M.SAVE_MAX + M.CHUNK then
    inbox.id = nil
    return nil
  end
  if inbox.id ~= id or inbox.n ~= n then inbox.id, inbox.n, inbox.parts, inbox.got = id, n, {}, 0 end
  if not inbox.parts[i] then inbox.parts[i], inbox.got = piece, inbox.got + 1 end
  if inbox.got < n then return nil end
  local text = table.concat(inbox.parts, '', 1, n)
  inbox.id, inbox.parts = nil, nil
  return text
end

-- deps: send(event, text), encode(table) -> text, decode(text) -> table, io (read, exists, write, mkdir, remove),
-- decodeFile(path) -> table (the game's JSON file reader; io.read).
-- state: 'waiting' (asked the server), 'server' (the server's career is here), 'local' (no plugin on this server).
function M.new(deps)
  local s = { state = 'waiting', inbox = {}, sent = 0 }
  local io = deps.io

  local function decode(text)
    local ok, value = pcall(deps.decode, text)
    if ok and type(value) == 'table' then return value end
  end

  function s:start(clock)
    self.askedAt, self.helloAt = clock or 0, clock or 0
    deps.send('wwtcHello', tostring(M.PROTO))
  end

  -- Asks again until the server answers; gives up after WAIT_SECONDS (the career is then kept on this PC), but still
  -- asks now and then for a while.
  function s:tick(clock)
    clock = clock or 0
    self.now = clock
    if self.state == 'server' then return self:resend(clock) end
    if self.server or not self.askedAt then return end
    local since = clock - self.askedAt
    if self.state == 'waiting' and since > M.WAIT_SECONDS then self.state, self.dir = 'local', M.LOCAL end
    local every = self.state == 'waiting' and M.HELLO_EVERY or M.LATE_EVERY
    if since <= M.LATE_FOR and clock - (self.helloAt or self.askedAt) >= every then
      self.helloAt = clock
      deps.send('wwtcHello', tostring(M.PROTO))
    end
  end

  function s:ready() return self.state ~= 'waiting' end
  function s:directory() return self.dir end

  local function keys()
    local ok, present = pcall(io.exists, M.KEYS)
    local list = ok and present and select(2, pcall(io.read, M.KEYS)) or nil
    return type(list) == 'table' and list or {}
  end

  function s:receive(event, data)
    if event == 'wwtcServer' then
      local d = decode(data)
      if not d or tonumber(d.v) ~= M.PROTO or not validId(d.server) or type(d.season) ~= 'number'
          or d.season < 1 or d.season ~= math.floor(d.season) then return false end
      -- Asked more than once, the server answers each time: the game joins once.
      if self.server then return true end
      self.server, self.season = d.server, d.season
      local key = keys()[d.server]
      deps.send('wwtcJoin', deps.encode({ v = M.PROTO, key = validId(key) and key or nil, build = M.BUILD }))
      return true
    elseif event == 'wwtcCareer' then
      if not self.server then return false end
      local text = M.receive(self.inbox, data)
      local d = text and decode(text)
      if not d or not validId(d.key) or d.season ~= self.season then return false end
      -- The key is kept first: losing it loses the career on a guest's next join.
      local list = keys()
      if list[self.server] ~= d.key then
        list[self.server] = d.key
        pcall(io.mkdir, M.ROOT)
        pcall(io.write, M.KEYS, list)
      end
      local dir = M.ROOT .. self.server .. '/season-' .. tostring(self.season) .. '/'
      pcall(io.mkdir, dir)
      local serverSave = type(d.save) == 'table' and d.save or nil
      self.confirmedBalance = serverSave and type(serverSave.progression) == 'table'
        and tonumber(serverSave.progression.balance) or nil
      -- Saves made here that never reached the server (a lost connection) are kept and sent to it now.
      local unsent = M.unsent(io, dir, serverSave)
      if not unsent then
        -- The server's career replaces whatever this PC kept of it; none on the server means a new career.
        for _, slot in ipairs({ 'save-a.json', 'save-b.json', M.UNCONFIRMED }) do
          if io.remove then pcall(io.remove, dir .. slot) end
        end
        if serverSave then pcall(io.write, dir .. 'save-a.json', serverSave) end
      end
      self.key, self.dir, self.state = d.key, dir, 'server'
      if unsent then
        self.recovered = { balance = unsent.progression.balance, from = self.confirmedBalance }
        self:push(unsent)
      end
      return true
    elseif event == 'wwtcRejoined' then
      -- The server had lost this player and has them back (see 'rejoin' below): what it missed is sent again.
      local d = decode(data)
      if not d or d.key ~= self.key then return false end
      self.rejoinAskedAt = nil
      if self.pending then self:sendText(self.pending.text) end
      return true
    elseif event == 'wwtcMayday' then
      -- Mayday Rescue: the call out now (checked by mayday.clean in the game).
      local d = decode(data)
      if not d then return false end
      self.mayday = d
      return true
    elseif event == 'wwtcMaydayWon' then
      -- The server's answer to maydayWin: { round, ok, why, reward } (checked by mayday.cleanAnswer).
      local d = decode(data)
      if not d then return false end
      self.maydayWon = d
      return true
    elseif event == 'wwtcReward' then
      -- Money the server owes this player (a Mayday Rescue win): { id, amount, why }, added to the money in core.lua.
      local r = mayday.cleanReward(decode(data))
      if not r then return false end
      self.reward = r
      return true
    elseif event == 'wwtcTrials' then
      -- This week's Time Trials: its tracks, boards and prizes (checked by trialRuns.clean in core.lua).
      local d = decode(data)
      if not d then return false end
      self.trialsRaw = d
      return true
    elseif event == 'wwtcTrackAdded' then
      -- The server's answer to trackAdd (a player's new Time Trials track): { ok, why, id, name }.
      local d = decode(data)
      if not d then return false end
      self.trackAdded = d
      return true
    elseif event == 'wwtcCommunity' then
      -- Player tracks (checked by playerTracks.cleanCommunity in core.lua).
      local d = decode(data)
      if not d then return false end
      self.communityRaw = d
      return true
    elseif event == 'wwtcTrialAdmin' then
      -- Admins only: the Time Trials admin card (checked by trialAdmin.clean in core.lua).
      local d = decode(data)
      if not d then return false end
      self.trialAdminRaw = d
      return true
    elseif event == 'wwtcTrackDef' then
      -- The server's answer to trackGet: { id, def } with a Player track's checkpoints.
      local d = decode(data)
      if not d then return false end
      self.trackDef = d
      return true
    elseif event == 'wwtcTrialGhost' then
      -- The server's answer to trialGhostGet: { track, week, name, time, path } (checked by trialRuns in core.lua).
      local d = decode(data)
      if not d then return false end
      self.trialGhost = d
      return true
    elseif event == 'wwtcTrialResult' then
      -- The server's answer to trialDone: { track, ok, why, place }.
      local d = decode(data)
      if not d then return false end
      self.trialResult = d
      return true
    elseif event == 'wwtcVip' then
      -- VIP Race Transit: the two jobs everyone sees (checked by vip.clean in vipRuns.lua).
      local d = decode(data)
      if not d then return false end
      self.vipRaw = d
      return true
    elseif event == 'wwtcVipResult' then
      -- The server's answer to vipDone: { job, ok, why, grade, pay, time } (the money comes as a reward).
      local d = decode(data)
      if not d then return false end
      self.vipResult = d
      return true
    elseif event == 'wwtcSaveNow' then
      -- The server restarts for an update soon: the game saves now (core.lua).
      local d = decode(data)
      if not d then return false end
      self.restartIn = type(d.seconds) == 'number' and d.seconds or nil
      return true
    elseif event == 'wwtcPlayers' then
      -- Everyone else on the server, by name and town, for Relocate to a player.
      local d = decode(data)
      if not d or type(d.players) ~= 'table' then return false end
      self.players = M.cleanPlayers(d.players)
      -- This game's own BeamMP id and champion plate, for the plates on everyone's cars (M.plates).
      self.myId = type(d.id) == 'number' and d.id >= 0 and d.id == math.floor(d.id) and d.id or nil
      self.myPlate = M.cleanPlate(d.plate)
      return true
    elseif event == 'wwtcLocate' then
      -- Someone wants to relocate to this player: the game answers with here() (core.lua).
      local d = decode(data)
      if not d or type(d.ask) ~= 'number' then return false end
      self.locate = { ask = d.ask, name = M.cleanText(d.name, 32) or 'A trucker' }
      return true
    elseif event == 'wwtcBases' then
      -- Every base of operations on the server, for the circles (magnate.lua).
      local d = decode(data)
      if not d or type(d.bases) ~= 'table' then return false end
      self.bases = M.cleanBases(d.bases)
      local wait = type(d.corp) == 'table' and tonumber(d.corp.wait) or nil
      self.corpWait = wait and wait > 0 and { seconds = math.min(wait, 7 * 86400), at = self.now or 0 } or nil
      self.race = M.cleanRace(d.race, self.now)
      return true
    elseif event == 'wwtcBoard' then
      -- The season's leaderboard, for the Land Race tab.
      local d = decode(data)
      local board = M.cleanBoard(d)
      if not board then return false end
      self.board = board
      return true
    elseif event == 'wwtcOutpostDone' then
      -- The answer to openBase(): { ok, why, by, town }.
      local d = decode(data)
      if not d then return false end
      self.outpostDone = { ok = d.ok == true, why = M.cleanText(d.why, 20), by = M.cleanText(d.by, 32), town = M.cleanText(d.town, 40) }
      return true
    elseif event == 'wwtcCorpDone' then
      -- The answer to corp(): { do, ok, why, wait }.
      local d = decode(data)
      if not d then return false end
      self.corpDone = { what = M.cleanText(d['do'], 10), ok = d.ok == true, why = M.cleanText(d.why, 20),
        wait = tonumber(d.wait) }
      return true
    elseif event == 'wwtcBaseClaimed' then
      -- The answer to claimBase(): { ok, why, by, town }.
      local d = decode(data)
      if not d then return false end
      self.baseClaimed = { ok = d.ok == true, why = M.cleanText(d.why, 20), by = M.cleanText(d.by, 32), town = M.cleanText(d.town, 40) }
      return true
    elseif event == 'wwtcCommission' then
      -- Commission owed to this player's base: { id, amount, jobs, by }, added to the money in core.lua.
      local d = decode(data)
      if not d then return false end
      local id, amount = tonumber(d.id), tonumber(d.amount)
      if not id or id < 1 or id ~= math.floor(id) or not amount or amount < 0 or amount > 1000000 then return false end
      self.commission = { id = id, amount = math.floor(amount), jobs = math.max(1, math.floor(tonumber(d.jobs) or 1)),
        by = M.cleanText(d.by, 32) }
      return true
    elseif event == 'wwtcAway' then
      -- What happened while this player was off the server, for the HUD's card (core.lua awayView).
      local d = decode(data)
      if not d then return false end
      self.away = M.cleanAway(d)
      return true
    elseif event == 'wwtcWatch' then
      -- How many are watching this player live on the server page: { on, viewers }.
      local d = decode(data)
      if not d then return false end
      local viewers = math.floor(tonumber(d.viewers) or 0)
      self.watch = { on = d.on == true and viewers > 0, viewers = math.max(0, math.min(999, viewers)) }
      return true
    elseif event == 'wwtcFound' then
      -- The answer to find(): the other player's spot, or why not.
      local d = decode(data)
      if not d then return false end
      self.found = d
      return true
    elseif event == 'wwtcAdmin' then
      -- This player is one of the server's admins: who they can rob as the admin robber (adminRobber.lua).
      local d = decode(data)
      if not d then return false end
      self.admin = { targets = M.cleanTargets(d.targets) }
      return true
    elseif event == 'wwtcAdminSpot' or event == 'wwtcAdminState' or event == 'wwtcRob' then
      -- The admin robber: where to drop in and how it went (to the admin), or the robbery itself (to the player robbed).
      local d = decode(data)
      if not d then return false end
      self[event == 'wwtcAdminSpot' and 'adminSpot' or event == 'wwtcAdminState' and 'adminState' or 'rob'] = d
      return true
    elseif event == 'wwtcRobAsk' then
      -- An admin wants to rob this player: the game answers with the spot ahead of the car, or why not.
      local d = decode(data)
      if not d or type(d.ask) ~= 'number' then return false end
      self.robAsk = { ask = d.ask }
      return true
    elseif event == 'wwtcSaved' then
      local d = decode(data)
      if not d then return false end
      if d.ok == true then
        self.saveError, self.savedGeneration = nil, d.generation
        if self.pending and tonumber(d.generation) and d.generation >= self.pending.generation then
          self.confirmedBalance = self.pending.balance
          self:clearPending()
        end
      elseif d.why == 'rejoin' then
        -- The server no longer knows this player (it lost the connection, or its plugin was reloaded): join again,
        -- without reloading the career, then send the save again. Not a refusal: nothing is shown for it.
        self:rejoin()
      else
        self.saveError = type(d.why) == 'string' and d.why:sub(1, 40) or 'refused'
        -- The server has a newer save than this one (from another PC): this one is never going to be kept.
        if self.saveError == 'out_of_date' then self:clearPending() end
      end
      return true
    end
    return false
  end

  function s:sendText(text)
    self.sent = self.sent + 1
    if self.pending then self.pending.sentAt = self.now end
    for _, frame in ipairs(M.frames(self.sent, text)) do deps.send('wwtcSave', frame) end
  end

  function s:clearPending()
    self.pending = nil
    if self.dir and io.remove then pcall(io.remove, self.dir .. M.UNCONFIRMED) end
  end

  -- Sends a save to the server, after the game wrote it here. Until the server says it kept it, it is pending: noted
  -- on this PC (see UNCONFIRMED) and sent again now and then.
  function s:push(save)
    if self.state ~= 'server' then return false end
    local ok, text = pcall(deps.encode, save)
    if not ok or type(text) ~= 'string' then return false end
    local balance = type(save.progression) == 'table' and save.progression.balance or nil
    self.pending = { generation = save.generation, balance = balance, text = text,
      since = self.pending and self.pending.since or self.now }
    if self.dir then pcall(io.write, self.dir .. M.UNCONFIRMED, { generation = save.generation, balance = balance }) end
    self:sendText(text)
    return true
  end

  -- Sends a pending save again every RESEND_EVERY seconds.
  function s:resend(clock)
    local p = self.pending
    if not p then return end
    p.since, p.sentAt = p.since or clock, p.sentAt or clock
    if clock - p.sentAt >= M.RESEND_EVERY then self:sendText(p.text) end
  end

  -- Asks the server to take this player back, at most every RESEND_EVERY seconds.
  function s:rejoin()
    local now = self.now or 0
    if self.rejoinAskedAt and now - self.rejoinAskedAt < M.RESEND_EVERY then return end
    self.rejoinAskedAt = now
    deps.send('wwtcJoin', deps.encode({ v = M.PROTO, key = self.key, build = M.BUILD, again = true }))
  end

  -- When the server hasn't confirmed a save for CONFIRM_SECONDS: { balance = the money in its last confirmed save
  -- (nil for none), seconds = how long }. Otherwise nil.
  function s:unconfirmed(clock)
    local p = self.pending
    clock = clock or self.now
    if not p or not p.since or not clock or clock - p.since < M.CONFIRM_SECONDS then return nil end
    return { balance = self.confirmedBalance, seconds = clock - p.since }
  end

  -- A message to the server's plugin, once the career is the server's.
  local function shipEvent(event, body)
    if s.state ~= 'server' then return false end
    body.v = M.PROTO
    local ok, text = pcall(deps.encode, body)
    if not ok or type(text) ~= 'string' then return false end
    deps.send(event, text)
    return true
  end
  -- Mayday Rescue: this player landed on an edge (n, e, s or w) of the circle, or reached the scene.
  function s:maydayStart(round, edge) return shipEvent('wwtcMaydayStart', { round = round, edge = edge }) end
  function s:maydayWin(round) return shipEvent('wwtcMaydayWin', { round = round }) end
  -- On a run: how far the car is from the scene (to 100 m, never where it is), for everyone's standings.
  function s:maydayPos(round, metres) return shipEvent('wwtcMaydayPos', { round = round, metres = metres }) end
  -- Time Trials: a run's GO ({ week, track }), and its time when it finished ({ week, track, time, splits, resets, car,
  -- parts }), for the week's board.
  function s:trialGo(t) return shipEvent('wwtcTrialGo', t) end
  -- VIP Race Transit: a job picked up ({ job }), which starts the server's clock, and delivered ({ job, time }).
  function s:vipGo(job) return shipEvent('wwtcVipGo', { job = job }) end
  function s:vipDone(job, time) return shipEvent('wwtcVipDone', { job = job, time = time }) end
  function s:vipCancel(job) return shipEvent('wwtcVipCancel', { job = job }) end
  function s:trialDone(t) return shipEvent('wwtcTrialDone', t) end
  -- This week's fastest path on a track, for its ghost ({ week, track }); answered with wwtcTrialGhost.
  function s:trialGhostGet(t) return shipEvent('wwtcTrialGhostGet', t) end
  -- A player's new Time Trials track: { name, type, checkpoints = { { lat, lon, alt, heading, width } } }.
  function s:trackAdd(t) return shipEvent('wwtcTrackAdd', t) end
  -- Player tracks: a track's checkpoints, to race it, and the player's stars for one ({ id, stars }).
  function s:trackGet(id) return shipEvent('wwtcTrackGet', { id = id }) end
  function s:trackRate(t) return shipEvent('wwtcTrackRate', t) end
  -- An admin's change to the weekly prize pick: { action = add | drop | delete | next | auto, id, tracks }.
  function s:trialAdminDo(t) return shipEvent('wwtcTrialAdminDo', t) end
  -- The server page: where the player is (a town, never exact coordinates), what they're doing and whether they let
  -- people watch them live, and each delivery.
  function s:where(t) return shipEvent('wwtcWhere', t) end
  -- Whether the trucking HUD is on screen: the server reminds a player without it how to add it, in chat, to them only.
  function s:hud(on) return shipEvent('wwtcHud', { on = on == true }) end
  function s:delivered(t) return shipEvent('wwtcDelivered', t) end
  -- Relocate to a player: asks where player id is, and answers the same question about this player.
  function s:find(id) return shipEvent('wwtcFind', { to = id }) end
  function s:here(t) return shipEvent('wwtcHere', t) end
  -- This PC's choices for every server (prefs.json): findable, whether other players may relocate to this one (yes
  -- unless turned off).
  local function prefs(self)
    if self.prefsKept == nil then
      local ok, present = pcall(io.exists, M.PREFS)
      local kept = ok and present and select(2, pcall(io.read, M.PREFS)) or nil
      kept = type(kept) == 'table' and kept or {}
      self.prefsKept = { findable = kept.findable ~= false }
    end
    return self.prefsKept
  end
  local function setPref(self, name, on)
    local kept = prefs(self)
    kept[name] = on == true
    pcall(io.mkdir, M.ROOT)
    pcall(io.write, M.PREFS, { findable = kept.findable })
    return kept[name]
  end
  function s:findable() return prefs(self).findable end
  function s:setFindable(on) return setPref(self, 'findable', on) end
  -- Whether people may watch this player live on the server page: everyone can be (MadMerick: it's only Street View).
  function s:watchable() return true end
  -- Watch a player live: where the car is, every few seconds while someone watches ({ latitude, longitude, heading,
  -- kmh }, or { away = true } out of the car).
  function s:live(t) return shipEvent('wwtcLive', t) end
  -- The admin robber: the admin starts ('start', to), is in place ('ready', car), fires his EMP ('emp') or stops
  -- ('stop'); the player robbed answers where the drop-in spot is, and tells how it went (with how far a miss was).
  function s:adminRob(what, t)
    t = t or {}
    t['do'] = what
    return shipEvent('wwtcAdminRob', t)
  end
  function s:robSpot(t) return shipEvent('wwtcRobSpot', t) end
  function s:robNews(what, metres) return shipEvent('wwtcRobNews', { what = what, metres = metres }) end
  -- The live feed: a robbery of this player. who 'robber' (AI or admin alike) or 'thief'; what 'struck', then 'caught',
  -- 'escaped' or 'dropped'. taken: what was taken; paid: what catching them paid back. The server words it, and only
  -- trusts the amounts within the game's own limits.
  function s:robbed(who, what, taken, paid)
    return shipEvent('wwtcRobbed', { who = who, what = what, amount = type(taken) == 'number' and math.floor(taken) or nil,
      paid = type(paid) == 'number' and math.floor(paid) or nil })
  end
  -- The Shed in the Desert, for the live feed: what 'set off', 'gave up' or 'caught', and what the load cost.
  function s:desert(what, cost)
    return shipEvent('wwtcDesert', { what = what, amount = type(cost) == 'number' and math.floor(cost) or nil })
  end
  -- A base of operations: asks the server whether this town is free (one base a town, 10 km apart).
  function s:claimBase(t) return shipEvent('wwtcBaseClaim', t) end
  -- The land race: opens the corp's next base in this town, once its newest circle is full size.
  function s:openBase(t) return shipEvent('wwtcOutpost', t) end
  -- Corps: ask to join a base (base = its number), cancel, leave, or as its owner accept, refuse or remove (who).
  function s:corp(what, t)
    t = t or {}
    t['do'] = what
    return shipEvent('wwtcCorp', t)
  end
  return s
end

-- The career store for a session: the usual two save slots, in the session's folder. Loading waits for the server
-- ('mp_waiting'), and every save is also sent to the server.
function M.store(session, io)
  local inner
  local store = { blocked = true }
  function store:load()
    if not session:ready() then
      self.blocked = true
      return nil, 'mp_waiting'
    end
    inner = persistence.new(io, session:directory())
    local save, why = inner:load()
    self.blocked = inner.blocked
    return save, why
  end
  function store:save(candidate)
    if not inner then return nil, 'storage_locked' end
    local saved, why = inner:save(candidate)
    if saved then session:push(saved) end
    return saved, why
  end
  return store
end

-- The champion plates to show, by BeamMP player id: this player's own and everyone else's who has one.
function M.plates(session)
  local plates, any = {}, false
  if type(session) ~= 'table' then return plates, false end
  if session.myId and session.myPlate then plates[session.myId] = session.myPlate; any = true end
  for _, p in ipairs(session.players or {}) do
    if p.plate then plates[p.id] = p.plate; any = true end
  end
  return plates, any
end

-- The game's side: whether this is a BeamMP session, and BeamMP's own sending and event handlers.
function M.game()
  local g = {}
  function g.inSession()
    local net = rawget(_G, 'MPCoreNetwork')
    if type(net) ~= 'table' or type(net.isMPSession) ~= 'function' then return false end
    local ok, on = pcall(net.isMPSession)
    return ok and on == true and type(rawget(_G, 'TriggerServerEvent')) == 'function'
  end
  function g.send(event, text) TriggerServerEvent(event, text) end
  -- Registers handler(event, data) for the server's events, once.
  local listening = false
  function g.listen(handler)
    if listening or type(rawget(_G, 'AddEventHandler')) ~= 'function' then return listening end
    for _, event in ipairs({ 'wwtcServer', 'wwtcCareer', 'wwtcSaved', 'wwtcMayday', 'wwtcMaydayWon', 'wwtcReward', 'wwtcSaveNow',
        'wwtcPlayers', 'wwtcLocate', 'wwtcFound', 'wwtcWatch', 'wwtcBases', 'wwtcBaseClaimed', 'wwtcCommission', 'wwtcRejoined',
        'wwtcCorpDone', 'wwtcAway', 'wwtcOutpostDone', 'wwtcBoard', 'wwtcAdmin', 'wwtcAdminSpot', 'wwtcAdminState', 'wwtcRobAsk',
        'wwtcRob', 'wwtcTrials', 'wwtcTrialResult', 'wwtcTrackAdded', 'wwtcCommunity', 'wwtcTrackDef', 'wwtcTrialAdmin', 'wwtcTrialGhost',
        'wwtcVip', 'wwtcVipResult' }) do
      AddEventHandler(event, function(data) handler(event, data) end, 'earthFreight')
    end
    listening = true
    return true
  end
  -- BeamMP's name for a car in this game ('3-0': player 3's first car), and back: the admin robber's car is told to the
  -- player robbed by that name, and their game finds it by it. nil when BeamMP can't say.
  local function vehicles()
    local v = rawget(_G, 'MPVehicleGE')
    return type(v) == 'table' and v or nil
  end
  function g.serverCarId(gameId)
    local v = vehicles()
    if not v or type(v.getServerVehicleID) ~= 'function' then return nil end
    local ok, id = pcall(v.getServerVehicleID, gameId)
    return ok and type(id) == 'string' and id:match('^%d+%-%d+$') and id or nil
  end
  -- Puts each player's champion plate (plates, by BeamMP player id) on every car of theirs in this game, ours and
  -- everyone else's: BeamMP names a car by its owner's id ('3-0'). A plate already showing isn't drawn again, and a car
  -- whose owner has none keeps its own.
  function g.applyPlates(plates)
    local v, all = vehicles(), rawget(_G, 'getAllVehicles')
    local cv = rawget(_G, 'core_vehicles')
    if not v or type(all) ~= 'function' or type(cv) ~= 'table' or type(cv.setPlateText) ~= 'function' then return false end
    local ok, list = pcall(all)
    if not ok or type(list) ~= 'table' then return false end
    for _, veh in ipairs(list) do
      local okId, gameId = pcall(function() return veh:getID() end)
      local serverId = okId and g.serverCarId(gameId)
      local owner = serverId and tonumber(serverId:match('^(%d+)%-'))
      local text = owner and plates[owner]
      if text then
        local okText, now = pcall(function() return veh:getDynDataFieldbyName('licenseText', 0) end)
        if not okText or now ~= text then pcall(cv.setPlateText, text, gameId) end
      end
    end
    return true
  end
  function g.gameCarId(serverId)
    local v = vehicles()
    if not v or type(v.getGameVehicleID) ~= 'function' or type(serverId) ~= 'string' then return nil end
    local ok, id = pcall(v.getGameVehicleID, serverId)
    return ok and type(id) == 'number' and id >= 0 and id or nil
  end
  return g
end

return M
