-- Time Trials' Player tracks, online: the tracks players have sent to the server, where everyone can race them for fun
-- (a review run, no prize) and rate them once they have finished one. The server's admins decide which go in the
-- weekly prize pick. Making tracks in game comes back with the Time Trials rebuild. Attached by trialRuns.lua.
local trials = require('earthFreight/trials')
local M = {}

local function text(value, max)
  if type(value) ~= 'string' then return nil end
  value = value:gsub('%c', ' '):gsub('^%s+', ''):gsub('%s+$', '')
  return value ~= '' and value:sub(1, max) or nil
end
local function seconds(v) return type(v) == 'number' and v == v and v > 0 and v < 86400 and v or nil end
local function whole(v, low, high)
  v = tonumber(v)
  return v and v == math.floor(v) and v >= low and v <= high and v or nil
end

-- The server's wwtcCommunity, checked: { tracks = { { id, name, circuit, laps (a circuit of 2 or more), km, by, stars, votes, top = { { name, time,
-- you } }, best, rated, yours, canRate, pick } }, left, perWeek }. nil when it doesn't add up.
M.MAX_TRACKS = 30
function M.cleanCommunity(d)
  if type(d) ~= 'table' or type(d.tracks) ~= 'table' then return nil end
  local out = { tracks = {}, left = whole(d.left, 0, 100), perWeek = whole(d.perWeek, 0, 100) or trials.SUBMITS_PER_WEEK }
  for i = 1, math.min(#d.tracks, M.MAX_TRACKS) do
    local t = d.tracks[i]
    local id = type(t) == 'table' and type(t.id) == 'string' and t.id:match('^c%d+$') and #t.id <= 12 and t.id
    local name = id and trials.trackName(t.name)
    local length = id and tonumber(t.length)
    if name and length and length > 0 and length < 1e6 then
      local stars = tonumber(t.stars)
      local row = { id = id, name = name, circuit = t.type == 'circuit' or nil, km = math.floor(length / 100 + 0.5) / 10,
        laps = t.type == 'circuit' and whole(t.laps, 2, trials.MAX_LAPS) or nil,
        by = text(t.by, 32) or 'A trucker', stars = stars and stars >= 1 and stars <= 5 and math.floor(stars * 10 + 0.5) / 10 or nil,
        votes = whole(t.votes, 0, 100000) or 0, top = {}, best = seconds(t.best), rated = whole(t.rated, 1, 5),
        yours = t.yours == true or nil, canRate = t.canRate == true or nil, pick = t.pick == true or nil }
      if type(t.top) == 'table' then
        for j = 1, math.min(#t.top, 3) do
          local e = t.top[j]
          if type(e) == 'table' and seconds(e.time) then
            row.top[#row.top + 1] = { place = #row.top + 1, name = text(e.name, 32) or 'A trucker', time = e.time, you = e.you == true or nil }
          end
        end
      end
      out.tracks[#out.tracks + 1] = row
    end
  end
  return out
end

function M.attach(c)
  local function community(self) return self.mp and self.mp.community or nil end

  -- Player tracks: the server's list, sent on joining and whenever it changes.
  function c:communityReceived()
    if self.mp then self.mp.community = M.cleanCommunity(self.mp.communityRaw) end
  end
  local function row(self, id)
    local list = community(self)
    for _, t in ipairs(list and list.tracks or {}) do if t.id == id then return t end end
    return nil
  end

  function c:reviewProblem(id)
    if not self:trialsOnline() then return 'Player tracks are on the server.' end
    if not row(self, id) then return 'That track is not on Player tracks any more.' end
    if self.reviewWanted then return 'Getting a track from the server...' end
    return self:raceProblem(id, true)
  end

  -- Race on Player tracks: a review run, for fun and to rate the track. The game asks the server for its checkpoints
  -- first, unless it has them.
  function c:reviewTrack(id)
    local problem = self:reviewProblem(id)
    if problem then self.trialFeedback = problem; return false end
    local known = trials.BY_ID[id]
    if known and known.made then return self:raceTrack(id, true) end
    if not (self.mp.trackGet and self.mp:trackGet(id)) then self.trialFeedback = 'Not connected to the server.'; return false end
    self.reviewWanted = { id = id, at = self.clock }
    self.trialFeedback = 'Getting the track from the server...'
    return true
  end

  -- The server's answer to trackGet: { id, def }.
  function c:trackDefReceived(d)
    local want = self.reviewWanted
    if not want or type(d) ~= 'table' or d.id ~= want.id then return end
    self.reviewWanted = nil
    local def = d.def
    if type(def) ~= 'table' or def.id ~= want.id or trials.register({ def }) == 0 then
      self.trialFeedback = 'The server could not send that track. Try again.'
      return
    end
    self.trialFeedback = nil
    self:raceTrack(want.id, true)
  end

  -- Stars for a track the player has finished, not their own: 1 to 5, and the server keeps their last.
  function c:rateTrack(id, stars)
    -- On Player tracks, or one of this week's (made by a player) on the Time Trials tab.
    local week = self.mp and self.mp.trials and self.mp.trials.meta
    local t = row(self, id) or (week and week[id] and { name = trials.BY_ID[id] and trials.BY_ID[id].name or 'the track',
      canRate = week[id].canRate })
    stars = whole(stars, 1, 5)
    if not t or not t.canRate or not stars then return false end
    if not (self.mp.trackRate and self.mp:trackRate({ id = id, stars = stars })) then
      self.trialFeedback = 'Not connected to the server.'
      return false
    end
    t.rated = stars
    if week and week[id] then week[id].rated = stars end
    self.trialFeedback = 'You gave ' .. t.name .. ' ' .. stars .. (stars == 1 and ' star.' or ' stars.')
    return true
  end

  -- For the Time Trials tab: Player tracks, with what can be pressed on each.
  function c:communityView()
    if not self:trialsOnline() then return nil end
    if self.reviewWanted and self.clock - self.reviewWanted.at > 20 then
      self.reviewWanted, self.trialFeedback = nil, 'No answer from the server. Try again.'
    end
    local list = community(self)
    if not list then return { waiting = true } end
    local out = { tracks = {}, left = list.left, perWeek = list.perWeek }
    for i, t in ipairs(list.tracks) do
      local problem = self:reviewProblem(t.id)
      local copy = {}
      for k, v in pairs(t) do copy[k] = v end
      copy.raceAllowed, copy.problem = problem == nil, problem
      copy.here = (self.trial and self.trial.track == t.id) or nil
      out.tracks[i] = copy
    end
    return out
  end
end

return M
