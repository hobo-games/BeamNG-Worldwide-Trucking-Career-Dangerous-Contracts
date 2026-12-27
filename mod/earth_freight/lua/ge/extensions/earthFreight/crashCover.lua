-- Crash cover: insurance that keeps the job (MadMerick, 24 Dec). Repair bills cost so much that skipping them was the
-- sensible choice, so players never paid them and learnt that crashes cost nothing. Now every crash costs a little,
-- straight away or out of the job's pay, and the truck's repairs are covered:
--  * On a job, each crash takes JOB_SHARE of that job's pay, at most MAX_JOB_SHARE in all, off the pay at delivery.
--  * With no job on, a crash costs NO_JOB_SHARE of what the truck is worth (at least NO_JOB_MIN), paid now. Short of
--    it, it is owed as insurance debt (workshop.lua), which comes out of the next deliveries.
--  * A crash's damage is insured: reset once stopped, or press Repair, and it is fixed for free. Resetting while moving
--    counts as a crash, so a reset can't save a bad corner. A flat tyre is fixed the same way.
--  * Any other damage (small knocks, a part that failed, such as a clutch) is a normal repair, paid at the garage's
--    price (MadMerick, 25 Dec: "players should be able to choose to repair any damage or use insurance"). A reset once
--    stopped with such damage on the truck charges that repair, owed as insurance debt when short; a reset from one of
--    the mod's own moves (a tow, a teleport) leaves it owed on the Garage tab instead.
-- The insured damage is self.insured ({ id, damage }): the crash hits since the truck was last fixed.
-- A crash is CRASH_DAMAGE of new damage within CRASH_SECONDS: a sudden hit. Damage that creeps up slowly, as a heavy
-- truck's frame and springs settle under its load and trailers, is no crash (Hobo, 24 Dec: 7 crashes for one light
-- post on a road train). Dangerous contracts
-- (a job with a contract, the desert run included) keep their own rules: nothing here applies on one, and repairs are
-- priced as before. attach(c) adds these methods to a controller made by core.new.
local pricing = require('earthFreight/pricing')
local M = {}

-- One-line settings. Tune these after testing in game. ON false goes back to the old rules everywhere: repairs owed
-- at their price and the insurance claim after a serious crash.
M.ON = true
M.CRASH_DAMAGE, M.CRASH_SECONDS = 1000, 2
M.JOB_SHARE, M.MAX_JOB_SHARE = 0.10, 0.30
M.NO_JOB_SHARE, M.NO_JOB_MIN = 0.02, 100
-- A reset this soon after one of the mod's own moves of the car (a tow, Recover rig, an insurance claim, a teleport the
-- mod asked for) is that move's, not the player's.
M.OWN_MOVE_SECONDS = 10
-- Saves written under these rules keep the uninsured repair owed with the car. An older save's damage was the old,
-- unpaid repair bills, which are written off once (progression.damageRules).
M.DAMAGE_RULES = 2

local dollars = pricing.dollars

-- What a job's crashes take off its pay: JOB_SHARE each, at most MAX_JOB_SHARE, in whole dollars.
function M.jobCut(pay, crashes)
  if type(pay) ~= 'number' or pay <= 0 or type(crashes) ~= 'number' or crashes <= 0 then return 0 end
  return math.floor(pay * math.min(M.MAX_JOB_SHARE, crashes * M.JOB_SHARE) + 0.5)
end

-- What a crash with no job on costs, for a truck worth this much.
function M.noJobFee(worth)
  worth = tonumber(worth) or 0
  if worth ~= worth or worth < 0 then worth = 0 end
  return math.max(M.NO_JOB_MIN, math.floor(worth * M.NO_JOB_SHARE + 0.5))
end

local function percent(share) return math.floor(share * 100 + 0.5) end

function M.attach(c)
  -- Whether crash cover applies now: always, except on a dangerous contract.
  function c:repairCovered()
    if self.policyActive and self:policyActive() then return true end
    local load = self.load
    return M.ON and not (load and load.contract)
  end

  -- How much of this truck's damage is insured: the crash hits since it was last fixed. A respawn keeps it for the bill
  -- the respawn opens (insuredStash), until the parts are checked.
  function c:insuredFor(id)
    if not self:repairCovered() then return 0 end
    for _, held in ipairs({ self.insured, self.insuredStash }) do
      if held and held.id == id then return held.damage end
    end
    return 0
  end

  -- The damage of the truck that is not insured: all of it when crash cover doesn't apply.
  function c:uninsuredDamage(damage, id)
    return math.max(0, (damage or 0) - self:insuredFor(id))
  end

  -- The repair price of the player's own truck (id when known): its uninsured damage at the garage's price.
  function c:carRepairPrice(damage, value, id)
    if self.policyActive and self:policyActive() then return self:policyCost() end
    if id == nil and self.ownedParts then id = self.ownedParts.id end
    return self:repairPrice(self:uninsuredDamage(damage, id), value)
  end

  -- The job a crash comes off, or nil: the job on board, unless it is in the truck parked for a robber chase.
  local function coveredJob(self)
    local load = self.load
    if not load or load.contract or self.bulkLoad then return nil end
    if self.jobCarParked and self:jobCarParked() then return nil end
    if type(load.pay) ~= 'number' or load.pay <= 0 then return nil end
    return load
  end

  -- What the crashes so far take off the job on board.
  function c:crashCut(load)
    if self.policyActive and self:policyActive() then return 0 end
    load = load or self.load
    if not load or load.contract then return 0 end
    return M.jobCut(load.pay, load.crashes or 0)
  end

  -- Counts one crash: off the job's pay, or paid now with no job on. why is 'damage' or 'moving_reset'.
  function c:countCrash(why, detail)
    if self.policyActive and self:policyActive() then return end
    if not self.profile then return end
    local title = why == 'moving_reset' and 'RESET WHILE MOVING' or 'CRASH'
    local first = why == 'moving_reset' and 'Resetting while moving counts as a crash. ' or ''
    local load = coveredJob(self)
    if load then
      local before = self:crashCut(load)
      load.crashes = (load.crashes or 0) + 1
      local cut = self:crashCut(load)
      self.diag:event('crash', string.format('%s job %d -> %d', why, before, cut) .. (detail and (' (' .. detail .. ')') or ''))
      local text = cut > before
        and (dollars(cut - before) .. ' comes off this job\'s pay for insurance, ' .. dollars(cut) .. ' in all.')
        or ('This job has already lost the most it can: ' .. dollars(cut) .. '.')
      self:showFlash('crash', title, first .. text .. ' Stop and reset to fix the truck for free.')
      self:autoSaveSoon('a crash')
      return
    end
    local fee = M.noJobFee(self:carWorth())
    local paid = math.min(fee, self.profile.progression.balance)
    if paid > 0 then self:spend(paid, 'insurance') end
    local short = fee - paid
    if short > 0 then self.profile.progression.insuranceOwed = self:insuranceOwed() + short end
    self.diag:event('crash', string.format('%s no job %d (%d owed)', why, fee, short) .. (detail and (' (' .. detail .. ')') or ''))
    self:showFlash('crash', title, first .. 'The insurance cost ' .. dollars(fee) .. '.'
      .. (short > 0 and (' You were ' .. dollars(short) .. ' short: that comes out of your next deliveries.') or '')
      .. ' Stop and reset to fix the truck for free.')
    self:autoSaveSoon('a crash')
  end

  -- Whether one of the mod's own moves of the car could have caused a reset just now.
  function c:ownMove()
    local now, grace = self.clock or 0, M.OWN_MOVE_SECONDS
    local function recent(at) return at ~= nil and now - at <= grace end
    return self.ourRespawn or self.insurancePending or (self.insuredUntil and now <= self.insuredUntil)
      or (self.recoverUntil and now <= self.recoverUntil) or recent(self.towedAt)
      or recent(self.contractTeleportAt) or recent(self.bookingTeleportAt)
      or self.pendingParts or self.pendingCar or self.trailerSpawning
      or (self.settleUntil and now < self.settleUntil) or false
  end

  -- The game reset the player's truck (Insert or the recovery menu). Moving, that is a crash; stopped, it is free.
  function c:crashCoverReset(vehicleId)
    if self.policyActive and self:policyActive() then return end
    local owned = self.ownedParts
    if not owned or vehicleId ~= owned.id or not self.vehicleProvided or not self.arrived then return end
    if self.hire or self.onFoot or not self:repairCovered() or self:ownMove() then return end
    self.lastReset = { at = self.clock or 0, id = vehicleId, moving = self.odometer and not self.odometer:stopped() or false }
    if self.lastReset.moving then
      local raw = self.rawDamage
      if raw and raw.id == vehicleId then self.insured = { id = vehicleId, damage = raw.damage } end
      self:countCrash('moving_reset')
    end
  end

  -- The game reset the truck, mending damage that was not insured (watchResets). After the player's own reset once
  -- stopped, that repair is charged now (owed as insurance debt when short); after anything else, it stays owed.
  function c:chargeReset(uninsured, vehicleId)
    if self.policyActive and self:policyActive() then return end
    local reset = self.lastReset
    local mine = reset and reset.id == vehicleId and not reset.moving and (self.clock or 0) - reset.at <= M.OWN_MOVE_SECONDS
    self.lastReset = nil
    if uninsured < pricing.REPAIR_MIN_DAMAGE then return end
    local value = self:carValueOf(vehicleId)
    if not mine then
      self.owedDamage = self.owedDamage + uninsured
      self.quote = nil
      self.diag:event('reset_owed', string.format('%.1f uninsured damage', uninsured))
      self:showFlash('cancelled', 'REPAIR STILL OWED', 'Only crash damage is insured. '
        .. dollars(self:repairPrice(self.owedDamage, value)) .. ' of other damage is still owed on the Garage tab.')
      return
    end
    local cost = self:repairPrice(uninsured, value)
    local paid = math.min(cost, self.profile.progression.balance)
    if paid > 0 then self:spend(paid, 'repair') end
    local short = cost - paid
    if short > 0 then self.profile.progression.insuranceOwed = self:insuranceOwed() + short end
    self.diag:event('reset_repair', string.format('%.1f uninsured damage, %d (%d owed)', uninsured, cost, short))
    self:showFlash('cancelled', 'REPAIRED: ' .. dollars(cost), 'Only crash damage is insured, so the reset charged the repair of the rest.'
      .. (short > 0 and (' You were ' .. dollars(short) .. ' short: that comes out of your next deliveries.') or ''))
    self:autoSaveSoon('your repair')
  end

  -- Called every tick with the truck's damage reading (as vehicleDamage gives it): counts a crash when the damage rose
  -- by CRASH_DAMAGE or more within the last CRASH_SECONDS. The readings of that window are kept; after a crash, or a
  -- lower reading (a reset, a repair, a new car), it starts again from the reading now.
  function c:watchCrashes(raw)
    if self.policyActive and self:policyActive() then return end
    local owned = self.ownedParts
    if not raw or not owned or raw.id ~= owned.id or self.hire or self.onFoot or self.ourRespawn
        or self.insurancePending or self.pendingParts or self.pendingCar or not self:repairCovered() then
      self.crashWindow = nil
      return
    end
    local now = self.clock or 0
    local window = self.crashWindow
    if not window or window.id ~= raw.id then
      self.crashWindow = { id = raw.id, readings = { { at = now, damage = raw.damage } } }
      return
    end
    local kept, lowest = {}, raw.damage
    for _, r in ipairs(window.readings) do
      if now - r.at <= M.CRASH_SECONDS then
        kept[#kept + 1] = r
        lowest = math.min(lowest, r.damage)
      end
    end
    local last = window.readings[#window.readings]
    if last and raw.damage < last.damage then kept, lowest = {}, raw.damage end
    kept[#kept + 1] = { at = now, damage = raw.damage }
    window.readings = kept
    local hit = raw.damage - lowest
    if hit >= M.CRASH_DAMAGE then
      window.readings = { { at = now, damage = raw.damage } }
      self.insured = { id = raw.id, damage = math.min(raw.damage, self:insuredFor(raw.id) + hit) }
      self:countCrash('damage', string.format('%.0f in %gs, %s', hit, M.CRASH_SECONDS, tostring(owned.model)))
    end
  end

  -- For the Garage tab: what crash cover costs, or nil when it doesn't apply.
  function c:crashCoverView()
    if self.policyActive and self:policyActive() then return nil end
    if not self:repairCovered() then return nil end
    local owned = self.ownedParts
    return { percent = percent(M.JOB_SHARE), maxPercent = percent(M.MAX_JOB_SHARE), noJobFee = M.noJobFee(self:carWorth()),
      insured = owned and self:insuredFor(owned.id) >= pricing.REPAIR_MIN_DAMAGE or nil }
  end

  -- A delivery's pay after its crashes, and a line for the delivery message ('' when none).
  function c:payAfterCrashes(load)
    if self.policyActive and self:policyActive() then
      local cut = self:policyClose(false)
      return math.max(0,load.pay-cut), cut>0 and (' Insurance deducted '..dollars(cut)..'.') or ''
    end
    local cut = self:crashCut(load)
    if cut <= 0 then return load.pay, '' end
    local n = load.crashes or 0
    return math.max(0, load.pay - cut), ' Insurance took ' .. dollars(cut) .. ' for ' .. n .. (n == 1 and ' crash.' or ' crashes.')
  end
end

return M
