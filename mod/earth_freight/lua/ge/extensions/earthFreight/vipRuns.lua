-- VIP Race Transit's side of the controller (the rules and routes are vip.lua): the board of two jobs, Teleport to
-- pickup, picking the VIP up, the clock and the arrival. attach(c) adds these methods to a controller made by core.new;
-- they share its state.
-- Online the server keeps the board (wwtcVip), starts its own clock when a VIP is picked up (wwtcVipGo), checks the
-- time when they are dropped off (wwtcVipDone) and pays by a reward. Cancel VIP run (asked twice) ends a run for
-- nothing and moves the board on: that job is replaced by the next one straight away (wwtcVipCancel online). In single player the game keeps its own board
-- and pays straight away. Nothing about a run is saved: a run in progress when the game closes is lost.
-- A run is one car from pickup to drop-off. Repairs and the tow are allowed (the clock keeps going); a teleport, a
-- hop on the big map, changing cars or leaving the car for a helicopter ends it.
local location = require('earthFreight/location')
local pricing = require('earthFreight/pricing')
local vip = require('earthFreight/vip')
local M = {}

local dollars = pricing.dollars
-- How long to wait for the server's answer to a drop-off before asking again.
M.ANSWER_WAIT_SECONDS = 15

-- What ends a run early, in words for the HUD.
local ENDED = {
  teleport = 'You teleported, so the VIP Race Transit run is over.',
  hop = 'Your car jumped ahead, so the VIP Race Transit run is over.',
  car = 'Changing cars ended the VIP Race Transit run: a run is one car from pickup to drop-off.',
  heli = 'Leaving your car for a helicopter or sightseeing ended the VIP Race Transit run.',
  late = 'Too late: more than 10% over the time.',
  cancelled = 'You cancelled the VIP Race Transit run. The next VIP job is already on the board.',
}
-- Why the server didn't pay a drop-off.
local REFUSED = {
  no_start = 'The server never heard you pick the VIP up, so this run does not count.',
  job = 'The server no longer knows that VIP job.',
  too_fast = 'The server could not believe that run: it was too fast for the road.',
  late = 'The server timed you at more than 10% over: the VIP missed out, so nothing is paid.',
}
local GRADES = {
  early = 'Early! The bonus is yours.',
  on_time = 'On time.',
  late = 'A little late: half pay.',
}

function M.attach(c)
  function c:vipOnline() return self.mp ~= nil and self.mp.state == 'server' end

  -- Single player's board: BOARD_SIZE jobs, a done one replaced REPLACE_SECONDS later.
  function c:vipLocalBoard()
    local b = self.vipLocal
    if not b then
      b = { seq = 0, jobs = {} }
      self.vipLocal = b
    end
    local taken = {}
    for _, j in ipairs(b.jobs) do taken[j.route] = true end
    for i = 1, vip.BOARD_SIZE do
      local j = b.jobs[i]
      if not j or (j.state == 'done' and self.clock >= (j.replaceAt or 0)) then
        if j then taken[j.route] = nil end
        b.seq = b.seq + 1
        b.jobs[i] = vip.newJob(b.seq, taken)
        taken[b.jobs[i].route] = true
      end
    end
    return b
  end

  -- The pace the board's times are set at: the server's online, AVERAGE_KMH in single player.
  function c:vipPace()
    return self:vipOnline() and self.vipServer and self.vipServer.kmh or vip.AVERAGE_KMH
  end

  -- The seconds every time to beat allows to get going: the server's online, START_SECONDS in single player.
  function c:vipStart()
    if self:vipOnline() and self.vipServer then return self.vipServer.start or 0 end
    return vip.START_SECONDS
  end

  -- The jobs on the board, as vip.job makes them (with left counting down to a done job's replacement).
  function c:vipJobs()
    local out = {}
    if self:vipOnline() then
      local s = self.vipServer
      if not s then return out end
      local gone = self.clock - (s.at or self.clock)
      for _, d in ipairs(s.jobs) do
        local j = vip.job(d, s.kmh, s.start)
        if j and j.left then j.left = math.max(0, j.left - gone) end
        out[#out + 1] = j
      end
      return out
    end
    for _, d in ipairs(self:vipLocalBoard().jobs) do
      local j = vip.job(d)
      if j and d.state == 'done' then j.left = math.max(0, (d.replaceAt or self.clock) - self.clock) end
      out[#out + 1] = j
    end
    return out
  end

  function c:vipJob(id)
    for _, j in ipairs(self:vipJobs()) do if j.id == id then return j end end
    return nil
  end

  -- The server's board arrived.
  function c:vipReceived()
    local d = self.mp and vip.clean(self.mp.vipRaw)
    if d then
      d.at = self.clock
      self.vipServer = d
    end
  end

  -- Why a VIP can't be picked up or teleported to now, or nil.
  function c:vipProblem()
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived then return 'VIP Race Transit is unavailable right now.' end
    if self.vipRun then return 'You already have a VIP on board.' end
    if self.hire then return self:awayText() end
    if self.onFoot then return 'Get back in your car first.' end
    if self.load then return 'Deliver or abandon your job first: a VIP needs your full attention.' end
    if self.stranded then return 'You teleported without paying for a relocation. Pay in the pop-up, or go back first.' end
    if self.pendingParts or self.pendingCar or self.pendingTrailerParts or self.pendingTrailer then return 'Settle your garage bill first.' end
    if self.maydayRun then return 'Finish your Mayday Rescue run first.' end
    return nil
  end

  -- GPS to a job's pickup.
  function c:vipGps(id)
    local j = self:vipJob(id)
    if not j or not self.adapter.setDestination or self.state ~= 'READY' or not self.arrived or self.hire then
      self.vipFeedback = 'The GPS cannot be set right now.'
      return false
    end
    local ok = self.adapter:setDestination(j.from.point, 'VIP pickup: ' .. j.from.name)
    self.gpsTown, self.gpsContract, self.gpsDepot, self.gpsRun, self.gpsPickup = nil, nil, nil, nil, nil
    self.vipGpsId = ok and id or nil
    self.vipFeedback = ok and ('The GPS is set to the pickup at ' .. j.from.name .. '. Stop there and ' .. j.vip.name
      .. ' gets in, then the GPS goes on to ' .. j.to.name .. '.')
      or ('Could not set the GPS. Paste ' .. string.format('%.5f, %.5f', j.from.point.latitude, j.from.point.longitude)
        .. ' into the BeamNG.Earth map instead.')
    return ok == true
  end

  -- Teleport to pickup: a free relocation to a spot a little off the pickup, so two players don't land on each other.
  -- The VIP never gets in by themselves after a teleport, even with the GPS on that pickup: the world needs time to
  -- load, so the clock waits for Pick up passenger, and that waits for the ground under the car.
  function c:vipTeleport(id)
    local j = self:vipJob(id)
    local problem = self:vipProblem()
    if not problem and not j then problem = 'That VIP job is no longer on offer.' end
    if not problem and j.done then problem = 'Someone already got that VIP there. A new job comes soon.' end
    local here = self.lastSample
    if not problem and here and here.valid and (location.distance(here, j.from.point) or math.huge) <= vip.PICKUP_METRES then
      problem = 'You are at the pickup. Stop and press Pick up.'
    end
    if not problem and self.booking then problem = 'You already have a relocation booked to ' .. self.booking.name .. '.' end
    if not problem then
      local land = vip.landing(j.from.point)
      if not self:book({ id = 'vip', name = 'the VIP pickup at ' .. j.from.name, region = j.country,
        latitude = land.latitude, longitude = land.longitude }, true, true) then problem = self.shippingFeedback end
    end
    if problem then
      self.vipFeedback = problem
      return false
    end
    local ok = self:teleportToBooking()
    if ok then self.vipGpsId, self.vipLanded = nil, j.id end
    self.vipFeedback = ok and ('Off to ' .. j.from.name .. '. Let the world load and take your time: the clock only starts'
      .. ' when you press Pick up passenger.')
      or (self.shippingFeedback or 'BeamNG.Earth did not take the teleport.')
    return ok
  end

  -- Why this job's VIP can't be picked up here and now, or nil.
  function c:vipPickUpProblem(j, here)
    local problem = self:vipProblem()
    if problem then return problem end
    if not j then return 'That VIP job is no longer on offer.' end
    if j.done then return 'Someone already got that VIP there. A new job comes soon.' end
    if self.booking then return 'Teleport to your relocation booking, or cancel it, first.' end
    local d = here and here.valid and location.distance(here, j.from.point)
    if not d or d > vip.PICKUP_METRES then return 'Drive to the pickup and stop within ' .. vip.PICKUP_METRES .. ' m of it.' end
    if self.vipLanded == j.id and self.trialWorld and self.trialWorld.ready and not self.trialWorld:ready() then
      return 'The world is still loading around you. Pick up passenger comes on once it has.'
    end
    if self.odometer and not self.odometer:stopped() then return 'Stop to pick the VIP up.' end
    return nil
  end

  -- Pick up: the clock starts, the GPS goes to the drop-off, and online the server starts its own clock.
  function c:vipPickUp(id)
    local j = self:vipJob(id)
    local problem = self:vipPickUpProblem(j, self.lastSample)
    if problem then
      self.vipFeedback = problem
      return false
    end
    j.kmh, j.start = self:vipPace(), self:vipStart()
    self.vipCancelArmed, self.vipLanded = nil, nil
    self.vipRun = { job = j, elapsed = 0, model = self.ownedParts and self.ownedParts.model, online = self:vipOnline() }
    if self.vipRun.online then self.mp:vipGo(j.id) end
    self.vipGpsId, self.vipFeedback = nil, nil
    local gps = self:vipGpsDropOff()
    self:showFlash('delivered', 'VIP ON BOARD: GO!', j.vip.name .. ' is in. Get them to '
      .. j.to.name .. ' in ' .. vip.clock(j.target) .. ' (' .. vip.clock(j.early) .. ' for the ' .. math.floor(vip.BONUS_SHARE * 100 + 0.5) .. '% bonus).'
      .. (gps and ' The GPS is set.' or ' Follow the arrow.'))
    self.diag:event('vip_start', j.id .. ':' .. j.route .. ':' .. j.dir)
    return true
  end

  -- GPS to the drop-off of the VIP on board: set as they get in, and again with the run's GPS button.
  function c:vipGpsDropOff()
    local run = self.vipRun
    if not run or not self.adapter.setDestination then return false end
    local ok = self.adapter:setDestination(run.job.to.point, 'VIP drop-off: ' .. run.job.to.name) == true
    self.gpsTown, self.gpsContract, self.gpsDepot, self.gpsRun, self.gpsPickup = nil, nil, nil, nil, nil
    run.gps = ok
    return ok
  end

  -- With the GPS set to a job's pickup, stopping there picks the VIP up: the player already chose that job.
  function c:vipAutoPickUp()
    local id = self.vipGpsId
    if not id then return end
    local j = self:vipJob(id)
    if not j or j.done then
      self.vipGpsId = nil
      return
    end
    local here = self.lastSample
    local d = here and here.valid and location.distance(here, j.from.point)
    if not d or d > vip.PICKUP_METRES then return end
    if self:vipPickUpProblem(j, here) == nil then self:vipPickUp(id) end
  end

  -- Cancel VIP run: the first press asks, the second ends the run for nothing and the board moves on to the next job.
  -- Not while the server is checking a drop-off.
  function c:vipCancel()
    local run = self.vipRun
    if not run or run.claim then
      self.vipCancelArmed = nil
      return false
    end
    if not self.vipCancelArmed then
      self.vipCancelArmed = true
      self.vipFeedback = 'Press Confirm cancel to drop the VIP run. You get nothing for it, and the next VIP job takes its place.'
      return false
    end
    local j = run.job
    if run.online then
      self.mp:vipCancel(j.id)
    else
      -- The single-player board: this job goes now, and the next takes its place on the next tick.
      for _, d in ipairs(self:vipLocalBoard().jobs) do
        if d.id == j.id then d.state, d.replaceAt = 'done', self.clock end
      end
    end
    self:endVip('cancelled')
    return true
  end

  -- A run ends without a drop-off.
  function c:endVip(why)
    local run = self.vipRun
    if not run then return end
    self.vipRun, self.vipClaim, self.vipCancelArmed = nil, nil, nil
    local text = ENDED[why] or 'The VIP Race Transit run is over.'
    if why == 'late' then
      text = text .. ' ' .. run.job.vip.name .. (run.job.dir == vip.TO_TRACK and ' missed first practice.' or ' missed their flight.')
    end
    self.vipFeedback = text
    self:showFlash('cancelled', why == 'cancelled' and 'VIP RUN CANCELLED' or 'VIP RACE TRANSIT OVER', text .. ' No pay.')
    self.diag:event('vip_ended', tostring(why))
  end

  -- At the drop-off: graded, and paid now (single player) or once the server agrees (online).
  function c:vipArrived()
    local run = self.vipRun
    local j = run.job
    local time = run.elapsed
    local grade, pay = vip.grade(time, j.target, j.km)
    if run.online then
      run.claim = { at = self.clock, time = time }
      self.mp:vipDone(j.id, math.floor(time * 10 + 0.5) / 10)
      self.vipFeedback = 'Dropped off in ' .. vip.clock(time) .. '. Checking your time with the server...'
      self.diag:event('vip_arrived', j.id .. ':' .. string.format('%.1f', time))
      return
    end
    self.vipRun = nil
    if grade == 'failed' then return self:endVip('late') end
    self:addMoney(pay)
    self:cashSound()
    local debt = self:payDebtFrom(pay)
    -- The single-player board: this job is done, and another takes its place.
    for _, d in ipairs(self:vipLocalBoard().jobs) do
      if d.id == j.id then d.state, d.replaceAt = 'done', self.clock + vip.REPLACE_SECONDS end
    end
    self:vipPaidFlash(j, time, grade, pay, debt)
    self:saveNowOrSoon('your VIP Race Transit run')
    self.diag:event('vip_delivered', string.format('%s %s %.1f for %d', j.route, grade, time, pay))
  end

  function c:vipPaidFlash(j, time, grade, pay, extra)
    self:showFlash('delivered', 'VIP DELIVERED: +' .. dollars(pay), j.vip.name .. ' made it to ' .. j.to.name .. ' in '
      .. vip.clock(time) .. ' of ' .. vip.clock(j.target) .. '. ' .. (GRADES[grade] or '') .. (extra or ''))
  end

  -- The server's answer to a drop-off. The money comes as a reward.
  function c:vipAnswered(d)
    local run = self.vipRun
    if type(d) ~= 'table' or not run or not run.claim or d.job ~= run.job.id then return end
    self.vipRun = nil
    local j = run.job
    if d.ok == true then
      local pay = math.max(0, math.floor(tonumber(d.pay) or 0))
      local time = tonumber(d.time) or run.claim.time
      self:vipPaidFlash(j, time, d.grade, pay, ' The money comes in a moment.')
      self.vipFeedback = nil
      self.diag:event('vip_paid', string.format('%s %s %d', j.route, tostring(d.grade), pay))
    else
      self.vipFeedback = REFUSED[d.why] or 'The server did not count that run.'
      self:showFlash('cancelled', 'VIP NOT PAID', self.vipFeedback)
      self.diag:event('vip_refused', tostring(d.why), 'W')
    end
  end

  -- Every tick: the single-player board, and a run's clock, checks and arrival.
  function c:watchVip(dt)
    if not self:vipOnline() and self.profile then self:vipLocalBoard() end
    local run = self.vipRun
    if not run then return self:vipAutoPickUp() end
    if run.claim then
      -- Waiting for the server: ask again if it doesn't answer.
      if self.clock - run.claim.at > M.ANSWER_WAIT_SECONDS then
        run.claim.at = self.clock
        self.mp:vipDone(run.job.id, math.floor(run.claim.time * 10 + 0.5) / 10)
      end
      return
    end
    if self.hire then return self:endVip('heli') end
    if self.pendingCar or (run.model and self.ownedParts and self.ownedParts.model ~= run.model) then return self:endVip('car') end
    if not (self.paused and self.paused()) then run.elapsed = run.elapsed + (dt or 0) end
    if run.elapsed > run.job.last then return self:endVip('late') end
    local sample = self.lastSample
    if self.state ~= 'READY' or not self.arrived or self.onFoot or not sample or not sample.valid then return end
    local d = location.distance(sample, run.job.to.point)
    if d and d <= vip.ARRIVE_METRES and self.odometer and self.odometer:stopped() then self:vipArrived() end
  end

  -- The HUD: the board on the Town tab, and a run's live timing at the top.
  function c:vipView(current)
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived then return nil end
    local here = type(current) == 'table' and location.valid(current) and current or nil
    local heading = self.lastSample and location.finite(self.lastSample.heading) and self.lastSample.heading or self.heading
    local out = { feedback = self.vipFeedback, pickupMetres = vip.PICKUP_METRES, arriveMetres = vip.ARRIVE_METRES,
      kmh = self:vipPace(), startSeconds = math.floor(self:vipStart() + 0.5), bonusPercent = math.floor(vip.BONUS_SHARE * 100 + 0.5),
      latePercent = math.floor((vip.LATE_SHARE - 1) * 100 + 0.5), online = self:vipOnline() or nil }
    local run = self.vipRun
    if run then
      local j = run.job
      local away = here and location.distance(here, j.to.point)
      local bearing = away and away > 1 and location.bearing(here, j.to.point) or nil
      -- Ahead of pace when what's left of the road at AVERAGE_KMH fits in what's left of the target: the road left is
      -- the straight line left times the route's road km over its straight line.
      local straight = location.distance(j.from.point, j.to.point) or 1
      local roadLeft = away and away * (j.km * 1000 / math.max(straight, 1)) or nil
      -- What's left of the seconds to get going counts too.
      local need = roadLeft and roadLeft / 1000 / (j.kmh or vip.AVERAGE_KMH) * 3600
        + math.max(0, (j.start or 0) - run.elapsed) or nil
      local left = j.target - run.elapsed
      -- How far ahead (+) or behind (-) of the time to beat, in seconds, if the rest is driven at the pace; and whether
      -- that would still be inside the bonus time.
      local gap = need and math.floor(left - need + 0.5) or nil
      out.run = { name = j.vip.name, title = j.vip.title, to = j.to.name, from = j.from.name,
        elapsed = vip.clock(run.elapsed), target = vip.clock(j.target), left = vip.clock(math.abs(left)), over = left < 0 or nil,
        bonusLeft = run.elapsed < j.early and vip.clock(j.early - run.elapsed) or nil,
        lastLeft = vip.clock(math.max(0, j.last - run.elapsed)),
        pay = j.pay, bonusPay = j.bonusPay, distanceMetres = away,
        direction = bearing and location.compassPoint(bearing) or nil,
        arrow = bearing and heading and (bearing - heading) % 360 or nil,
        ahead = need and need <= left or false, gap = gap and vip.clock(math.abs(gap)) or nil,
        bonusPace = need and need <= j.early - run.elapsed or nil, inZone = away ~= nil and away <= vip.ARRIVE_METRES,
        gps = run.gps or nil, toTrack = j.dir == vip.TO_TRACK or nil,
        checking = run.claim ~= nil or nil, cancelAllowed = run.claim == nil or nil,
        cancelArmed = self.vipCancelArmed or nil }
      return out
    end
    local problem = self:vipProblem()
    out.problem = problem
    out.jobs = {}
    for _, j in ipairs(self:vipJobs()) do
      local d = here and location.distance(here, j.from.point)
      local bearing = d and d > 1 and location.bearing(here, j.from.point) or nil
      local pickProblem = not j.done and d and d <= vip.PICKUP_METRES and self:vipPickUpProblem(j, self.lastSample) or nil
      out.jobs[#out.jobs + 1] = { id = j.id, title = j.vip.title, name = j.vip.name, label = j.vip.label, kind = j.vip.kind, line = j.line,
        from = j.from.name, to = j.to.name, fromShort = j.from.short, toShort = j.to.short, country = j.country,
        toTrack = j.dir == vip.TO_TRACK or nil, km = j.km, target = vip.clock(j.target), early = vip.clock(j.early),
        last = vip.clock(j.last), pay = j.pay, bonusPay = j.bonusPay, done = j.done, left = j.left,
        distanceMetres = d, direction = bearing and location.compassPoint(bearing) or nil,
        atPickup = d ~= nil and d <= vip.PICKUP_METRES or nil,
        pickUpAllowed = not j.done and d ~= nil and d <= vip.PICKUP_METRES and pickProblem == nil or nil,
        pickUpProblem = pickProblem,
        teleportAllowed = not j.done and problem == nil and not self.booking and not (d and d <= vip.PICKUP_METRES) or nil,
        gps = self.vipGpsId == j.id or nil,
        pickup = { latitude = j.from.point.latitude, longitude = j.from.point.longitude } }
      -- The job waiting where the player is, for the card at the top of the HUD on any tab: the one with the GPS on
      -- it first. Not while VIPs are off for now (a load on board, say), so driving past an airport shows nothing.
      local row = out.jobs[#out.jobs]
      if row.atPickup and not j.done and not problem and (not out.waiting or row.gps) then out.waiting = row end
    end
    return out
  end
end

return M
