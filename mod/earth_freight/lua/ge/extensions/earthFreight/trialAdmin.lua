-- The Time Trials tab's admin card, for the server's admins only: every track and whether it's in the weekly prize
-- pick, buttons to put one in or take it out, delete a player track, and next week's three tracks picked by hand (the
-- random pick when not). The server sends wwtcTrialAdmin to admins and checks each change again (wwtcTrialAdminDo).
-- Attached by trialRuns.lua.
local trials = require('earthFreight/trials')
local M = {}

local function text(value, max)
  if type(value) ~= 'string' then return nil end
  value = value:gsub('%c', ' '):gsub('^%s+', ''):gsub('%s+$', '')
  return value ~= '' and value:sub(1, max) or nil
end
local function trackId(v) return type(v) == 'string' and #v <= 24 and v:match('^[a-z0-9_]+$') and v or nil end
local function ids(list, max)
  local out = {}
  if type(list) ~= 'table' then return out end
  for i = 1, math.min(#list, max) do
    local id = trackId(list[i])
    if id then out[#out + 1] = id end
  end
  return out
end

M.MAX_TRACKS = 80
-- The most tracks a week can have (the server's TRIAL_WEEK_MAX).
M.WEEK_MAX = 6
-- The server's wwtcTrialAdmin, checked: { tracks = { { id, name, circuit, km, by, made, now, nextWeek, on, stars, votes,
-- raced, times } }, next = { week, tracks, auto, chosen }, perWeek, weekMax, paused, feedback }. nil when it doesn't add
-- up. times: how many times one of this week's tracks has.
function M.clean(d)
  if type(d) ~= 'table' or type(d.tracks) ~= 'table' then return nil end
  local out = { tracks = {}, perWeek = tonumber(d.perWeek) or 3, weekMax = math.min(M.WEEK_MAX, tonumber(d.weekMax) or M.WEEK_MAX),
    paused = d.paused == true or nil, feedback = text(d.feedback, 200) }
  for i = 1, math.min(#d.tracks, M.MAX_TRACKS) do
    local t = d.tracks[i]
    local id = type(t) == 'table' and trackId(t.id)
    local name = id and (trials.trackName(t.name) or (trials.BY_ID[id] and trials.BY_ID[id].name))
    local length = id and tonumber(t.length)
    if name and length and length > 0 and length < 1e6 then
      local stars = tonumber(t.stars)
      out.tracks[#out.tracks + 1] = { id = id, name = name, circuit = t.type == 'circuit' or nil,
        km = math.floor(length / 100 + 0.5) / 10, by = text(t.by, 32), made = t.made == true or nil,
        now = t.now == true or nil, nextWeek = t.nextWeek == true or nil, on = t.on == true or nil,
        stars = stars and stars >= 1 and stars <= 5 and stars or nil, votes = math.max(0, math.floor(tonumber(t.votes) or 0)),
        raced = math.max(0, math.floor(tonumber(t.raced) or 0)),
        times = t.on == true and math.max(0, math.floor(tonumber(t.times) or 0)) or nil }
    end
  end
  local n = type(d.next) == 'table' and d.next or {}
  out.next = { week = tonumber(n.week), tracks = ids(n.tracks, 6), auto = ids(n.auto, 6), chosen = n.chosen == true or nil }
  return out
end

function M.attach(c)
  function c:trialAdminAllowed()
    return self.mp ~= nil and self.mp.state == 'server' and self.mp.admin ~= nil and self.mp.trialAdmin ~= nil
  end

  function c:trialAdminReceived()
    if not self.mp then return end
    self.mp.trialAdmin = M.clean(self.mp.trialAdminRaw)
    local card = self.mp.trialAdmin
    if card and card.feedback then self.trialAdminFeedback, self.trialAdminSending = card.feedback, nil end
  end

  local function find(self, id)
    for _, t in ipairs(self.mp.trialAdmin.tracks) do if t.id == id then return t end end
    return nil
  end

  -- add, drop or delete a track (delete asks twice), auto: next week back to the random pick, on: on this week from
  -- now, off: off this week now (asks twice, as its times go).
  function c:trialPool(action, id)
    if not self:trialAdminAllowed() then return false end
    if action ~= 'add' and action ~= 'drop' and action ~= 'delete' and action ~= 'auto' and action ~= 'on' and action ~= 'off' then
      return false
    end
    local t = action ~= 'auto' and find(self, id) or nil
    if action ~= 'auto' and not t then return false end
    if action == 'delete' or action == 'off' then
      if action == 'delete' and not t.made then return false end
      if action == 'off' and not t.on then return false end
      local armed = action .. ':' .. id
      if self.trialDeleteArmed ~= armed then
        self.trialDeleteArmed = armed
        if action == 'delete' then
          self.trialAdminFeedback = 'Press Confirm to delete ' .. t.name .. ' for good.'
        else
          local n = t.times or 0
          self.trialAdminFeedback = 'Press Confirm to take ' .. t.name .. ' off this week now. ' .. (n > 0 and
            (n .. (n == 1 and ' time goes' or ' times go') .. ' with it, and it pays no prizes.') or 'Nobody has a time on it yet.')
        end
        return false
      end
    end
    self.trialDeleteArmed = nil
    if not (self.mp.trialAdminDo and self.mp:trialAdminDo({ action = action, id = t and t.id or nil })) then
      self.trialAdminFeedback = 'Not connected to the server.'
      return false
    end
    self.trialAdminSending, self.trialAdminFeedback = self.clock, 'Sending...'
    return true
  end

  -- Next week's tracks, by hand: three different tracks from the card.
  function c:trialNext(list)
    if not self:trialAdminAllowed() or type(list) ~= 'table' then return false end
    local card = self.mp.trialAdmin
    local chosen, seen = {}, {}
    for i = 1, #list do
      local id = trackId(list[i])
      if not id or seen[id] or not find(self, id) then
        self.trialAdminFeedback = 'Pick ' .. card.perWeek .. ' different tracks.'
        return false
      end
      seen[id], chosen[#chosen + 1] = true, id
    end
    if #chosen ~= card.perWeek then self.trialAdminFeedback = 'Pick ' .. card.perWeek .. ' different tracks.'; return false end
    self.trialDeleteArmed = nil
    if not (self.mp.trialAdminDo and self.mp:trialAdminDo({ action = 'next', tracks = chosen })) then
      self.trialAdminFeedback = 'Not connected to the server.'
      return false
    end
    self.trialAdminSending, self.trialAdminFeedback = self.clock, 'Sending...'
    return true
  end

  -- For the Time Trials tab, admins only.
  function c:trialAdminView()
    if not self:trialAdminAllowed() then return nil end
    if self.trialAdminSending and self.clock - self.trialAdminSending > 20 then
      self.trialAdminSending, self.trialAdminFeedback = nil, 'No answer from the server. Try again.'
    end
    local card = self.mp.trialAdmin
    local names = {}
    local rows, pool, onWeek = {}, 0, 0
    for i, t in ipairs(card.tracks) do
      names[t.id] = t.name
      local copy = {}
      for k, v in pairs(t) do copy[k] = v end
      copy.deleteArmed = self.trialDeleteArmed == 'delete:' .. t.id or nil
      copy.offArmed = self.trialDeleteArmed == 'off:' .. t.id or nil
      if t.on then onWeek = onWeek + 1 end
      rows[i] = copy
      if t.nextWeek then pool = pool + 1 end
    end
    local function named(list)
      local out = {}
      for i, id in ipairs(list) do out[i] = { id = id, name = names[id] or (trials.BY_ID[id] and trials.BY_ID[id].name) or id } end
      return out
    end
    return { tracks = rows, pool = pool, perWeek = card.perWeek, onWeek = onWeek, weekMax = card.weekMax,
      weekFull = onWeek >= card.weekMax or nil, paused = card.paused, sending = self.trialAdminSending ~= nil or nil,
      feedback = self.trialAdminFeedback,
      next = { week = card.next.week, tracks = named(card.next.tracks), auto = named(card.next.auto), chosen = card.next.chosen } }
  end
end

return M
