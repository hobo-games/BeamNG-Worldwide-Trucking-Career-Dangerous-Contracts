-- The base of operations (the home, before the Magnate update): a spot on Earth the player buys,
-- where they park while they claim it. Repairs within HOME_METRES of the spot cost REPAIR_SHARE of the
-- usual price, a trailer parks there for free, and Relocate lists it at the usual fee. (Cars are no
-- longer kept at the base: every player has Your cars, fleet.lua.)
-- Around the town it is in is the base's circle of influence (magnate.lua): its size comes from
-- the owner's best wealth and the region, and jobs with an end inside pay the owner more.
local location = require('earthFreight/location')
local pricing = require('earthFreight/pricing')
local places = require('earthFreight/places')
local magnate = require('earthFreight/magnate')
local distanceUnits = require('earthFreight/distanceUnits')
local depotPlacement = require('earthFreight/depotPlacement')
local depotLayout = require('earthFreight/depotLayout')
local fleet = require('earthFreight/fleet')
local M = {}
local depotFleet = require('earthFreight/depotFleet')

M.PRICE = 250000
M.HOME_METRES = 200
M.REPAIR_SHARE = 0.5
-- How long the game waits for the server's answer before Buy can be pressed again.
M.ASK_SECONDS = 15
-- How often the game checks whose turf the truck is in, for the messages when it changes.
M.TURF_SECONDS = 3
-- Corps (Magnate 3, server only): at most this many truckers a corp, the owner too, and how long after leaving
-- one before asking to join again. The server decides both; these are for the HUD's words.
M.CORP_MAX = 5
M.CORP_WAIT_HOURS = 24

local MAX_INTEGER = 9007199254740991
local dollars = pricing.dollars

function M.attach(c)
  depotFleet.attach(c)
  if c.adapter.depotFrame then c.depot = depotPlacement.new(c.adapter) end
  -- The controller keeps:
  --   self.property: the home owned, as saved, or nil

  --   self.corp: on a server, the corp the player is a member of (Magnate 3), as saved:
  --     { owner, town, latitude, longitude }, the yard being the owner's spot. Kept in step with the server.

  -- Where the player keeps a second trailer: their base's spot, or as a corp member its yard.
  function c:homeSpot()
    return self.property or self.corp or nil
  end

  -- How far the player is from home, or nil.
  function c:homeDistance()
    local here, spot = self.lastSample, self:homeSpot()
    if not spot or not here or not here.valid then return nil end
    return location.distance(here, spot)
  end

  function c:atHome()
    local d = self:homeDistance()
    return d ~= nil and d <= M.HOME_METRES
  end

  -- What the player is worth: cash, plus what their truck and parked cars are worth, plus what they paid
  -- for their trailers (and their parts) and their base.
  function c:wealth()
    local progression = self.profile and self.profile.progression
    if not progression then return 0 end
    local truck = self:carWorth()
    if type(truck) ~= 'number' then
      local saved = self.profile.vehicle
      truck = type(saved) == 'table' and (saved.worth or saved.value) or 0
    end
    local trailer = self.trailerWorth and self:trailerWorth() or 0
    local parked = self.parkedWorth and self:parkedWorth() or 0
    return progression.balance + math.max(0, truck) + parked + trailer + (self.property and self.property.paid or 0)
  end

  -- The town a spot belongs to, for a base's circle: { latitude, longitude, name, boost }, or nil until
  -- a place there is loaded.
  local function townAt(spot)
    local ok, found = pcall(function()
      places.ensure(spot)
      return places.at(spot) or (places.nearest(spot, 1)[1] or {}).place
    end)
    if not ok or type(found) ~= 'table' or not location.valid(found) then return nil end
    return { latitude = found.latitude, longitude = found.longitude, name = found.name, boost = places.boost(found) }
  end

  -- The town a base's circle is around. A base bought before the Magnate update gets it here.
  local function baseTown(self)
    local p = self.property
    if not p.town then p.town = townAt(p) end
    return p.town
  end

  -- The base's circle of influence, or nil: { latitude, longitude, radiusKm, name, boost, peak, mine }.
  -- The circle never shrinks: it is sized by the most wealth the player has had.
  function c:baseCircle()
    local p = self.property
    if not p then return nil end
    local town = baseTown(self)
    if not town then return nil end
    local wealth = math.floor(self:wealth())
    if wealth > (p.peak or 0) then p.peak = wealth end
    -- On a server, half of each corp member's wealth grows it too (the server sends the sum).
    local extra = 0
    for _, b in ipairs(self.mp and self.mp.state == 'server' and self.mp.bases or {}) do
      if b.mine then extra = b.memberWealth or 0 end
    end
    return { latitude = town.latitude, longitude = town.longitude, name = town.name, boost = town.boost,
      radiusKm = magnate.radiusKm(p.peak + extra, town.boost), peak = p.peak, memberWealth = extra, mine = true }
  end

  -- Every circle that counts for this player: their own, and on a server everyone else's, each base's outposts (its
  -- corp's further bases, Magnate 4) too. full: the circle is full size.
  function c:baseCircles()
    local list = {}
    local own = self:baseCircle()
    if own then
      own.full = magnate.isFull(own.radiusKm) or nil
      list[1] = own
    end
    local others = self.mp and self.mp.state == 'server' and self.mp.bases or nil
    for _, b in ipairs(others or {}) do
      if not b.mine then
        list[#list + 1] = { latitude = b.latitude, longitude = b.longitude, radiusKm = b.radiusKm, name = b.town, owner = b.name,
          corp = b.corp or nil, full = magnate.isFull(b.radiusKm) or nil }
      end
      if not b.mine or own then
        for _, o in ipairs(b.outposts or {}) do
          list[#list + 1] = { latitude = o.latitude, longitude = o.longitude, radiusKm = o.radiusKm, name = o.town,
            owner = not b.mine and b.name or nil, mine = b.mine or nil, corp = b.corp or nil, outpost = true,
            full = magnate.isFull(o.radiusKm) or nil }
        end
      end
    end
    return list
  end

  -- The share of the region multiplier bases add at a point for this player: the owner's in their own
  -- turf, a visitor's anywhere else in a circle, 0 outside them all.
  function c:baseShareAt(point)
    return magnate.shareAt(self:baseCircles(), point)
  end

  -- The function jobs.quote takes for that, or nil when there are no circles at all.
  function c:baseShareFunction()
    if #self:baseCircles() == 0 then return nil end
    return function(point) return self:baseShareAt(point) end
  end

  -- Whose turf a point is in, for this player: { town, owner, mine, share } in their own (the bonus there), or
  -- { town, owner, toll } in someone else's (the percent of a delivery's pay that goes to them, nil while the toll
  -- is off), or nil outside.
  -- percent is nil while the turf bonus is off (magnate.BONUS_ON).
  local function bonusPercent(share) local p = magnate.percent(share); return p > 0 and p or nil end
  local function turfInfo(circles, point)
    local t = point and location.valid(point) and magnate.turf(circles, point)
    if not t then return nil end
    if t.mine then return { town = t.name, mine = true, share = magnate.OWNER_SHARE, percent = bonusPercent(magnate.OWNER_SHARE) } end
    if t.corp then return { town = t.name, owner = t.owner, corp = true, share = magnate.MEMBER_SHARE, percent = bonusPercent(magnate.MEMBER_SHARE) } end
    return { town = t.name, owner = t.owner, toll = magnate.TOLL_ON and math.floor(magnate.TOLL * 100 + 0.5) or nil }
  end

  -- Who a delivery to this point pays the turf toll to: the owner's name (or 'another trucker'), or nil.
  function c:baseTollAt(point)
    local t = point and location.valid(point) and magnate.tollAt(self:baseCircles(), point)
    return t and (t.owner or 'another trucker') or nil
  end
  local function round(n, places_) local m = 10 ^ places_; return math.floor(n * m + 0.5) / m end

  -- What the Base map page draws, built only when it asks: every base's circle (town centres only),
  -- the truck, whose turf it is in, and the current job's two ends with whose turf each is in.
  function c:baseMapData()
    local circles = self:baseCircles()
    local out = { ok = true, coreKm = magnate.CORE_KM, circles = {},
      tollPercent = magnate.TOLL_ON and math.floor(magnate.TOLL * 100 + 0.5) or nil, bonus = magnate.BONUS_ON or nil }
    for _, b in ipairs(circles) do
      out.circles[#out.circles + 1] = { latitude = round(b.latitude, 5), longitude = round(b.longitude, 5),
        radiusKm = round(b.radiusKm, 1), town = b.name, owner = b.owner, mine = b.mine or nil, corp = b.corp or nil,
        full = b.full or nil, outpost = b.outpost or nil }
    end
    out.land = self:landView()
    local sample = self.lastSample
    if sample and sample.valid and location.valid(sample) then
      out.truck = { latitude = sample.latitude, longitude = sample.longitude,
        heading = location.finite(sample.heading) and math.floor(sample.heading + 0.5) or nil }
      out.turf = turfInfo(circles, sample)
    else
      out.waiting = sample and sample.reason or 'earth_starting'
    end
    local load = self.load
    if load then
      local from, to = load.origin or load.pickup or places.get(load.from), load.drop or load.destination or load.business or places.get(load.to)
      -- Contracts and beacon packages never get the base bonus (off for now) or pay the toll (off for now). The bonus counts at the pickup
      -- (not on an off-road drop) and the drop-off; the toll only at the drop-off, and is what the job took.
      local counts = not load.contract and not load.beacon
      local function pin(p, name, bonus, toll)
        if not p or not location.valid(p) then return nil end
        local t = turfInfo(circles, p)
        if t then t.counts = ((t.mine or t.corp) and t.percent and bonus or (not t.mine and not t.corp and t.toll and toll)) or nil end
        return { latitude = p.latitude, longitude = p.longitude, name = name, turf = t }
      end
      local fromTown, toTown = load.origin or places.get(load.from), load.destination or places.get(load.to)
      out.job = {
        pickup = pin(from, fromTown and fromTown.name, counts and not load.drop, false),
        dropoff = pin(to, load.drop and 'Off-road drop' or (load.business and load.business.name) or (toTown and toTown.name), counts, counts),
        toll = load.toll and { owner = load.toll.owner, amount = load.toll.amount } or nil,
      }
    end
    return out
  end

  -- Tells the player when they cross into or out of a turf, checked every TURF_SECONDS. A change only
  -- counts once it is seen twice in a row, so driving along a border doesn't keep sending messages.
  function c:watchTurf()
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived then return end
    if self.turfCheckedAt and self.clock - self.turfCheckedAt < M.TURF_SECONDS then return end
    self.turfCheckedAt = self.clock
    local sample = self.lastSample
    if not sample or not sample.valid or not location.valid(sample) then return end
    local t = turfInfo(self:baseCircles(), sample)
    local key = t and ((t.mine and 'mine' or t.corp and 'corp' or (t.owner or '?')) .. '@' .. (t.town or '')) or ''
    if self.turf == nil then self.turf, self.turfKey = t or false, key; return end -- where you start says nothing
    if key == self.turfKey then self.turfPending = nil; return end
    if self.turfPending ~= key then self.turfPending = key; return end
    local was = self.turf
    self.turf, self.turfKey, self.turfPending = t or false, key, nil
    local where = function(x) return x.town and (' around ' .. x.town) or '' end
    if t and t.mine then
      self:toast('info', 'Your turf', t.percent and string.format('You are in your turf%s. Jobs that start and end here pay you up to +%d%%.', where(t), t.percent)
        or string.format('You are in your turf%s.', where(t)))
    elseif t and t.corp then
      self:toast('info', 'Your corp\'s turf', t.percent and string.format('You are in your corp\'s turf%s. Jobs that start and end here pay you up to +%d%%%s.',
        where(t), t.percent, magnate.TOLL_ON and ', and you pay no toll' or '')
        or string.format('You are in your corp\'s turf%s%s.', where(t), magnate.TOLL_ON and '. You pay no toll here' or ''))
    elseif t and not t.toll then
      self:toast('info', 'Base turf', string.format('You are in %s\'s turf%s. No toll: deliver here as you like.',
        t.owner or 'another trucker', where(t)))
    elseif t then
      self:toast('info', 'Base turf', string.format('You are in %s\'s turf%s. Deliveries here pay %d%% of their pay to %s.',
        t.owner or 'another trucker', where(t), t.toll, t.owner or 'them'))
    elseif was then
      local tail = magnate.BONUS_ON and ' No base bonus out here.' or ''
      self:toast('info', 'Base turf', was.mine and 'You have left your turf.' .. tail
        or was.corp and 'You have left your corp\'s turf.' .. tail
        or string.format('You have left %s\'s turf.%s', was.owner or 'another trucker', tail))
    end
  end

  -- Another player's base (or one of their outposts) too close to this town for a new one: the base and the town
  -- that's too close, or nil (magnate.MIN_APART_KM).
  local function tooClose(self, town)
    local others = self.mp and self.mp.state == 'server' and self.mp.bases or nil
    for _, b in ipairs(others or {}) do
      if not b.mine then
        if location.distance(b, town) < magnate.MIN_APART_KM * 1000 then return b, b.town end
        for _, o in ipairs(b.outposts or {}) do
          if location.distance(o, town) < magnate.MIN_APART_KM * 1000 then return b, o.town end
        end
      end
    end
    return nil
  end

  -- What a repair of this much damage costs: REPAIR_SHARE of the usual price at home.
  function c:repairPrice(damage, value)
    local cost = pricing.repairCost(damage, value)
    if cost > 0 and self:atHome() then cost = math.floor(cost * M.REPAIR_SHARE + 0.5) end
    return cost
  end

  -- The base as a Relocate destination.
  function c:homeDestination()
    local p = self.property
    if not p then
      local y = self.corp
      if not y then return nil end
      return { id = 'home', name = 'Corp yard', region = (y.owner or 'Your corp') .. '\'s base' .. (y.town and (', ' .. y.town) or ''),
        latitude = y.latitude, longitude = y.longitude }
    end
    -- Relocate uses Earth terrain. Arrive just beyond the driveway rather than under the slab or roof.
    local arrival = p
    if p.depot then
      local ramps = depotLayout.ramps(p.depot.bays, depotLayout.savedDesign(p.depot))
      local ramp = ramps[2] or ramps[1]
      local x, y = depotLayout.world(depotLayout.rampFrame(ramp), 0, ramp.length + 18)
      arrival = location.destination(p, p.depot.heading + math.deg(math.atan2(x, y)), math.sqrt(x*x + y*y))
    end
    return { id = 'home', name = 'Base', region = p.name or string.format('%.5f, %.5f', p.latitude, p.longitude),
      latitude = arrival.latitude, longitude = arrival.longitude }
  end

  -- Why the player cannot buy a base now, or nil.
  local function busy(self, walking)
    if not self.profile or self.error or self.state ~= 'READY' or not self.arrived or not self.garage then
      return 'Your base is unavailable right now.'
    end
    if self.hire then return self:awayText() end
    if self.onFoot and not walking then return 'Get back in your car first.' end
    if self.stranded then return 'You teleported without paying for a relocation. Pay in the pop-up, or go back first.' end
    if self.booking then return 'Teleport to your relocation booking, or cancel it, first.' end
    if self.pendingCar or self.pendingParts or self.pendingTrailerParts or self.pendingTrailer then return 'Pay for or undo the bill on the Garage tab first.' end
    if self.secondHand then return 'Bringing the car out...' end
    if self.onFoot then
      local distance = self.footCar and location.distance(self.lastSample, self.footCar)
      if not self.ownedParts or self.ownedParts.id ~= self.footCarId or not distance or distance > 260 then return 'Stay near your parked career vehicle.' end
      return nil
    end
    local vehicle = self.lastSample and self.lastSample.valid and self.lastSample.vehicle
    if not self.ownedParts or not vehicle or vehicle.id ~= self.ownedParts.id then return 'Get in your own car first.' end
    if not self.odometer:stopped() then return 'Stop the car first.' end
    return nil
  end

  -- Why Buy this spot cannot be pressed now, or nil.
  function c:claimProblem(walking)
    if self.property then return 'You already own a base.' end
    if self.corp then return 'You are in ' .. (self.corp.owner or 'a') .. '\'s corp. Leave it first: a corp member can\'t own a base.' end
    local problem = busy(self, walking)
    if problem then return problem end
    if not self:canAfford(M.PRICE) then
      return 'Not enough money. You need ' .. dollars(M.PRICE - self.profile.progression.balance) .. ' more.'
    end
    if self.baseAsk and self.clock - self.baseAsk.at < M.ASK_SECONDS then return 'Asking the server...' end
    local here = self.lastSample
    local town = here and here.valid and location.valid(here) and townAt(here) or nil
    local near, at = nil, nil
    if town then near, at = tooClose(self, town) end
    if near then
      return string.format('Too close to %s\'s base in %s. Bases must be %s apart.', near.name, at or 'a town nearby',
        distanceUnits.km(magnate.MIN_APART_KM, '%d'))
    end
    return nil
  end

  -- Buys the spot where the car is parked as the player's base. On a server, the server is asked first
  -- (one base a town, MIN_APART_KM apart), and the base is bought when it says yes (baseClaimAnswered).
  function c:claimHome()
    if self.depot and not self.mp then return self:depotCommand('start') end
    local problem = self:claimProblem()
    local here = self.lastSample
    if not problem and not (here and here.valid and location.valid(here)) then problem = 'Waiting for a valid position.' end
    local town = not problem and townAt(here) or nil
    if not problem and not town then problem = 'Waiting for the towns nearby to load.' end
    if problem then
      self.homeFeedback = problem
      return false
    end
    if self.mp and self.mp.state == 'server' then
      self.baseAsk = { at = self.clock, spot = location.copy(here), town = town }
      self.mp:claimBase({ town = town.name, latitude = town.latitude, longitude = town.longitude, boost = town.boost })
      self.homeFeedback = 'Asking the server whether ' .. tostring(town.name) .. ' is free...'
      return true
    end
    return self:buyBase(location.copy(here), town)
  end

  -- The server's answer: the base is bought where the player asked, or they are told who is there.
  function c:baseClaimAnswered(d)
    local ask = self.baseAsk
    if type(d) ~= 'table' or not ask then return end
    self.baseAsk = nil
    if not d.ok then
      self.homeFeedback = d.why == 'too_close'
        and string.format('Too close to %s\'s base in %s. Bases must be %s apart.', d.by or 'another trucker', d.town or 'a town nearby', distanceUnits.km(magnate.MIN_APART_KM, '%d'))
        or d.why == 'have_one' and 'The server already has a base for you.'
        or d.why == 'in_corp' and 'You are in a corp. Leave it first: a corp member can\'t own a base.'
        or 'The server said no. Try again in a moment.'
      return
    end
    local problem = self:claimProblem()
    local here = self.lastSample
    if not problem and not (here and here.valid and location.distance(here, ask.spot) <= M.HOME_METRES) then
      problem = 'You moved away from the spot. Park there and press Buy again.'
    end
    if problem then
      self.homeFeedback = problem
      return
    end
    self:buyBase(ask.spot, ask.town)
  end

  -- Pays for the base and makes this spot and town the player's base.
  function c:buyBase(spot, town, depot)
    if not self:spend(M.PRICE, 'home') then
      self.homeFeedback = 'Not enough money.'
      return false
    end
    local near = town and town.name
    self.property = { latitude = spot.latitude, longitude = spot.longitude, paid = M.PRICE,
      name = type(near) == 'string' and near ~= '' and #near <= 256 and not near:find('%c') and near or nil, town = town, depot = depot }
    local circle = self:baseCircle()
    self.homeFeedback = 'This spot is your base of operations. You paid ' .. dollars(M.PRICE) .. '.'
    self.diag:event('home_bought', string.format('%.5f,%.5f', spot.latitude, spot.longitude))
    self:showFlash('delivered', 'BASE BOUGHT', circle
      and string.format('Your circle reaches %s around %s. Jobs that start or end inside it pay you more.', distanceUnits.km(circle.radiusKm, '%d'), circle.name or 'your base')
      or 'Jobs that start or end near your base pay you more.')
    self:autoSaveSoon('your base')
    return true
  end

  function c:depotProblem()
    if not self.depot or self.mp then return 'Physical depots are available in single player.' end
    local problem = self:claimProblem(true)
    if problem then return problem end
    local here = self.lastSample
    if not (here and here.valid and location.valid(here)) then return 'Waiting for a valid position.' end
    return nil
  end

  function c:depotCommand(action)
    local depot = self.depot
    if not depot or self.mp then return false end
    if action == 'cancel' then
      depot:cancel()
      self.homeFeedback = 'Depot placement cancelled.'
      return true
    end
    local selected = action:match('^start:(%w+)$')
    if action ~= 'start' and not selected and action ~= 'confirm' then
      local sample = self.lastSample
      return sample and sample.valid and depot:adjust(action, sample) or false
    end
    local problem = self:depotProblem()
    if problem then
      self.homeFeedback = problem
      if action == 'confirm' and (depot.staged or depot.preview and depot.preview.clearing) then depot:cancel() end
      return false
    end
    if action == 'start' or selected then
      local design = depotLayout.design(selected or depotLayout.DEFAULT, depotLayout.VERSION)
      if not design then return false end
      depot:cancel()
      depot:aim(self.lastSample, fleet.BOUGHT_SLOTS * M.CORP_MAX, design)
      self.homeFeedback = nil
      return true
    end
    local preview = depot.preview
    if not preview or not preview.fixed then return false end
    local town = townAt(preview.point)
    if not town then self.homeFeedback = 'Waiting for the towns nearby to load.'; return false end
    if not depot.staged then
      local _, _, failure = depot:build(self.clock, self.lastSample)
      if type(failure) == 'string' then self.diag:event('depot_build_failed', failure, 'W') end
    end
    if not depot:constructionReady(self.clock) then return false end
    local stage = depot.staged
    local spot, data, mesh, frame = stage.point, stage.data, stage.mesh, stage.frame
    if not self:buyBase(spot, town, data) then
      depot:cancel()
      return false
    end
    self:clearDepotFleet()
    depot:use(self.property, mesh, frame)
    self.diag:event('depot_placed', string.format('%.6f, %.6f | heading %d | %d bays', spot.latitude, spot.longitude,
      math.floor(data.heading + 0.5), data.bays))
    self:saveNowOrSoon('placing your depot')
    if self.onFoot then self.homeFeedback = 'Depot placed. Return to your vehicle and stop to save it.' end
    return true
  end

  function c:careerSavePose(sample)
    local pose = location.copy(sample)
    pose.heading = sample.heading
    local property = self.property
    if self.mp or not property or not property.depot or depotLayout.distanceToFootprint(property, sample) ~= 0 then return pose end
    pose.depotHome = depotLayout.homeIdentity(property)
    if not self.garage or not self.garage.depotVehicleGeometry then return pose end
    local vehicle = sample.vehicle
    if not vehicle or not vehicle.id then return pose end
    local ids = { vehicle.id }
    if self.trailerOut and self.trailerOut.hitched then ids[#ids + 1] = self.trailerOut.id end
    for _, element in ipairs(self.train or {}) do
      if element.out.hitched then ids[#ids + 1] = element.out.id end
    end
    local length, width = 0, 0
    for _, id in ipairs(ids) do
      local geometry = self.garage:depotVehicleGeometry(id)
      if not geometry then return pose end
      length, width = length + 2 * geometry.halfLength + 1.2, math.max(width, 2 * geometry.halfWidth)
    end
    pose.rigLength, pose.rigWidth = length, width
    return pose
  end

  function c:prepareDepotResume()
    self.depotResume, self.lastDepotResume, self.insideDepotRigHold = nil, nil, nil
    if self.mp or not self.depot or self.mode ~= 'resume' or not self.property or not self.property.depot then return end
    local distance = depotLayout.distanceToFootprint(self.property, self.startupTarget)
    if not distance or distance > 0 then return end
    local choices = depotLayout.resumeApproaches(self.property, self.startupTarget)
    local profile = self.profile or {}
    local saved = profile.resume or self.startupTarget
    local coupled = (profile.trailer and profile.trailer.stored == false) or (profile.train and #profile.train > 0)
    local identity = depotLayout.homeIdentity(self.property)
    local reason
    if saved.depotHome and saved.depotHome ~= identity then reason = 'The saved depot identity does not match this site.'
    elseif not self.adapter.depotHomePad or not self.adapter.depotRestoreVehicle then reason = 'The engine cannot verify an internal assembly spawn.'
    elseif coupled and not saved.rigLength then reason = 'This saved rig has no measured envelope for a safe assembly spawn.' end
    local pads = not reason and depotLayout.homePads(self.property, saved.rigLength, saved.rigWidth) or {}
    if #pads == 0 and not reason then reason = 'No assembly position fits the saved rig.' end
    self.depotResume = { saved = saved, choices = choices, pads = pads, mode = reason and 'exterior' or 'staging',
      identity = identity, reason = reason, expectedTrain = #(profile.train or {}), expectedLead = coupled and true or nil }
    self.lastDepotResume = self.depotResume
    self.startupTarget = choices[1].point
  end

  function c:depotArrivalReady(sample)
    local resume = self.depotResume
    if not resume then return true end
    if resume.mode == 'placing_home' then
      if location.distance(resume.pad.pose, sample) < 1 and (not self.adapter.depotRestoredPose
          or self.adapter:depotRestoredPose(resume.pad.pose, resume.expectedZ)) then
        resume.mode, self.startupTarget = 'restoring_rig', resume.pad.pose
        self.insideDepotRigHold = resume
        resume.rigDeadline = self.clock + 35
        return true
      end
      if self.clock < resume.deadline then return false end
      resume.mode, resume.reason = 'exterior', 'The vehicle did not reach the validated assembly position.'
      self:teleportToResume()
      return false
    end
    local distance = depotLayout.distanceToFootprint(self.property, sample)
    if not distance or distance < 42 or not self.depot.verified then
      self.teleportFeedback = 'Waiting for the depot collision before restoring your rig.'
      return false
    end
    local a = self.adapter
    local safe = not a.depotSafeApproach and true or a:depotSafeApproach(sample)
    if safe and resume.mode == 'staging' then
      resume.padDeadline = resume.padDeadline or self.clock + 5
      for _, pad in ipairs(resume.pads) do
        local z, reason = a:depotHomePad(self.depot.frame, pad)
        if z then
          local pose = location.copy(pad.point)
          pose.heading = (self.property.depot.heading + pad.heading) % 360
          local moved, why = a:depotRestoreVehicle(pose, z)
          if moved then
            pad.pose, resume.pad, resume.expectedZ = pose, pad, z
            resume.mode, resume.deadline, resume.reason = 'placing_home', self.clock + 3, nil
            self.teleportFeedback = 'Moving to the depot assembly lane.'
            return false
          end
          reason = why
        end
        resume.reason = reason
      end
      if self.clock < resume.padDeadline then
        self.teleportFeedback = resume.reason or 'Checking the depot assembly lane.'
        return false
      end
      resume.mode, resume.reason = 'exterior', resume.reason or 'No safe assembly position was found.'
    end
    if safe then
      if resume.reason then self.teleportFeedback = resume.reason .. ' Resuming at a clear depot entrance.' end
      return true
    end
    if safe == nil then
      self.teleportFeedback = 'Waiting for collision at the depot approach.'
      return false
    end
    self.teleportFeedback = 'This approach is obstructed. Checking the other entrances.'
    if not resume.retryAt or self.clock >= resume.retryAt then
      resume.retryAt = self.clock + 3
      for _, option in ipairs(resume.choices) do
        if location.distance(self.startupTarget, option.point) > 2 and a:depotSafeApproach(option.point) then
          self.startupTarget = option.point
          self:teleportToResume()
          break
        end
      end
    end
    return false
  end

  function c:finishHomeRig(restore, mode, message)
    if restore.held and self.garage.holdDepotTruck then self.garage:holdDepotTruck(restore.held, false) end
    self.insideDepotRigHold, restore.mode = nil, mode
    self.teleportFeedback = message
    self:applyWeight(true)
  end

  function c:homeRigEquipmentChanged(reason)
    local restore = self.insideDepotRigHold
    if not restore then return end
    restore.reconciliation = reason
    restore.expectedLead = self.trailer and not self.trailer.stored or nil
    restore.expectedTrain = #(self.train or {}) + #(self.trainComing or {})
    restore.failures, restore.coupleAttempt = 0, nil
    if not restore.expectedLead and restore.expectedTrain == 0 then
      restore.coupling = 'stored by player'
      self:finishHomeRig(restore, 'home_reconciled', 'Restore ended. The trailer equipment is in storage.')
    end
  end

  function c:watchHomeRig()
    local restore = self.insideDepotRigHold
    if not restore then return end
    local id = self.ownedParts and self.ownedParts.id
    if self.clock >= restore.rigDeadline and not restore.unfrozen then
      if restore.held then self.garage:holdDepotTruck(restore.held, false) end
      restore.unfrozen = true
      restore.coupling = 'waiting for manual coupling'
      self.teleportFeedback = 'Automatic coupling stopped. Finish coupling manually, recover to the road or store the empty rig.'
    end
    if not (self.vehicleProvided and id and not self.partsCheckDue and not self.ourRespawn and not self.arrivingModel) then return end
    local saved = self.profile and self.profile.vehicle
    if saved and saved.config and saved.config.model ~= self.ownedParts.model then
      self.teleportFeedback = 'The saved truck did not finish loading. Restart from the last verified save.'
      restore.coupling = 'owned truck unavailable'
      return
    end
    if not restore.unfrozen and restore.held ~= id and self.garage.holdDepotTruck then
      self.garage:holdDepotTruck(id, true)
      restore.held = id
    end
    local lead = not restore.expectedLead or self.trailerOut and self.trailerOut.hitched
    local train = self.train or {}
    local coupled = #train == restore.expectedTrain
    for _, unit in ipairs(train) do coupled = coupled and unit.out.hitched end
    if lead and coupled and not self.trainComing then
      restore.coupling = 'verified'
      self:finishHomeRig(restore, 'home_ready', 'Your rig is ready in the depot assembly lane.')
      return
    end
    local prior, waiting = id, self.trailerOut
    if waiting and waiting.hitched then
      prior, waiting = waiting.id, nil
      for _, unit in ipairs(train) do
        if not unit.out.hitched then waiting = unit.out; break end
        prior = unit.out.id
      end
    end
    restore.pending = waiting and { parent = prior, trailer = waiting.id } or nil
    if waiting and not restore.unfrozen and self.clock < restore.rigDeadline and self.garage.hitch then
      local attempt = restore.coupleAttempt
      if not attempt or attempt.id ~= waiting.id then
        attempt = { id = waiting.id, count = 0, at = (waiting.at or self.clock) + 2 }
        restore.coupleAttempt = attempt
      end
      if attempt.count < 3 and self.clock >= attempt.at and self.odometer:stopped() then
        attempt.count, attempt.at = attempt.count + 1, self.clock + 3
        if attempt.count == 1 and self.garage.alignDepotCouplers and self:insideFleetDepot()
            and restore.pad and (location.distance(restore.pad.pose, self.lastSample) or math.huge) < 6 then
          attempt.alignment = self.garage:alignDepotCouplers(prior, waiting.id)
        end
        self.garage:hitch(waiting.id, prior)
      end
    end
  end

  function c:retryHomeRig()
    local restore = self.insideDepotRigHold
    if not restore or ((restore.failures or 0) < 4 and not restore.unfrozen) then return false end
    restore.failures, restore.retryAt, restore.rigDeadline = 0, nil, self.clock + 35
    restore.coupleAttempt = nil
    if restore.unfrozen then restore.held, restore.unfrozen = nil, nil end
    return true
  end

  function c:watchDepot(sample)
    local depot = self.depot
    if not depot or not (depot.preview or depot.mesh or self.property and self.property.depot) then return end
    if self.mp or not self.profile or self.error then
      depot:clear()
      return
    end
    if not self.arrived or self.stranded or self.booking or self.hire then depot:cancel() end
    depot.keepForFleet = not self:canMoveDepotFleet()
    self:watchDepotTrailerCleanup()
    depot:update(self.clock, sample, self.property)
    self:watchDepotFleet(self.clock)
    self:watchDepotTrailerParking()
    if depot.preview and (depot.staged or depot.preview.clearing and depot.preview.state == 'valid') then
      self:depotCommand('confirm')
    end
    local resume = self.depotResume
    -- A manual Earth map drop on the original saved slab can leave the stand-in inside the unbuilt lot.
    if resume and resume.mode ~= 'placing_home' and not self.arrived and not resume.autoRequested and self.state == 'READY' and sample.valid
        and (depotLayout.distanceToFootprint(self.property, sample) or math.huge) < 15
        and location.distance(resume.saved, sample) <= self.configuration.resumeRadiusMetres then
      resume.autoRequested = true
      self:teleportToResume()
    end
  end

  function c:depotDiagnostics()
    if not self.depot then return { owned = false, state = 'unavailable' } end
    local state = self.depot:diagnostics(self.property)
    local resume = self.lastDepotResume
    local data = self.property and self.property.depot
    if data then
      local active = depotLayout.savedDesign(data)
      local original = depotLayout.design(data.layout)
      local revised = depotLayout.design(data.layout, depotLayout.VERSION)
      local w, l = depotLayout.dimensions(data.bays, active)
      state.layoutVersion = data.version
      state.footprint = { width = w * 2, length = l * 2,
        original = original and { width = original.width, length = original.length },
        revised = revised and { width = revised.width, length = revised.length },
        localRectangles = depotLayout.rectangles(data.bays, active) }
    end
    if resume then state.resume = { saved = resume.saved, savedInside = true, staged = self.startupTarget,
      mode = resume.mode, reason = resume.reason, identity = resume.identity, assembly = resume.pad,
      candidates = #resume.pads, expectedLead = resume.expectedLead, expectedTrain = resume.expectedTrain,
      collisionReady = state.foundationCollisionReady, coupling = resume.coupling, feedback = self.teleportFeedback,
      cargo = self.load and { id = self.load.id, trailerUnits = self.load.trailerUnits },
      validation = resume.pad and 'assembly pad checked' or resume.reason,
      pending = resume.pending, retries = resume.coupleAttempt, spawnFailures = resume.failures,
      cancellation = self.insideDepotRigHold and (self:homeRigCancelProblem() or 'available') or nil,
      reconciliation = resume.reconciliation } end
    local property = self.property
    state.base = property and { spot = location.copy(property), territoryTown = property.town }
    state.depotSpot = data and location.copy(property) or nil
    state.manualSave = self.manualSaveStatus
    state.vehicleEvent = self.vehicleEvent
    state.fleet = self:depotFleetStatus(true)
    state.rig = self:connectedDepotRig(true)
    state.parkingCandidate, state.parkingRestriction = self.depotParkingCandidate, self.depotParkingRestriction
    state.contract = self.load and { id = self.load.id, trailerUnits = self.load.trailerUnits } or nil
    state.recovery = { feedback = self.recoverFeedback, returning = self.trailerReturning,
      last = self.recoveredAt, pendingFreight = self.pendingFreightTake and self.pendingFreightTake.id }
    state.lastCleanup, state.lastSwitch = self.depotLastCleanup, self.depotLastSwitch
    return state
  end

  -- ----- Corps (Magnate 3) -----------------------------------------------------------------------------------------
  -- On a server, a player without a base can join someone else's: the owner accepts them on the Base tab. Members
  -- keep a car and a trailer at the owner's spot (the yard), get MEMBER_SHARE in its turf and pay no toll there.

  -- The base whose corp the server says this player is in, or nil.
  function c:corpBase()
    for _, b in ipairs(self.mp and self.mp.state == 'server' and self.mp.bases or {}) do
      if b.corp then return b end
    end
    return nil
  end

  -- Leaving a corp, or being removed: trailers in the yard go to the depot for free.
  function c:corpGone(was)
    self.corp, self.leaveArmed = nil, nil
    local lines = {}
    local moved = false
    for _, t in ipairs(require('earthFreight/trailers').allTrailers(self)) do
      if t and t.stored and t.at == 'base' then t.at, moved = 'depot', true end
    end
    if moved then lines[#lines + 1] = 'Your trailer there went to the depot for free.' end
    self:showFlash('cancelled', 'OUT OF THE CORP', string.format('You are no longer in %s\'s corp.', was.owner or 'that')
      .. (#lines > 0 and (' ' .. table.concat(lines, ' ')) or ''))
    self.diag:event('corp_left', tostring(was.owner))
    self:autoSaveSoon('leaving the corp')
  end

  -- Keeps self.corp in step with the server's list of bases: joining, the yard moving, and leaving or being removed.
  function c:watchCorp()
    local mp = self.mp
    if not mp or mp.state ~= 'server' or not self.profile or self.error or self.state ~= 'READY' or not self.arrived then return end
    local done = mp.corpDone
    if done then
      mp.corpDone = nil
      self:corpAnswered(done)
    end
    if not mp.bases or mp.bases == self.corpSeen then return end
    self.corpSeen = mp.bases
    self:watchGrown()
    local b, was = self:corpBase(), self.corp
    if b and not self.property then
      local yard = b.yard or { latitude = b.latitude, longitude = b.longitude }
      local now = { latitude = yard.latitude, longitude = yard.longitude, owner = b.name, town = b.town }
      self.corp = now
      if not was then
        local perks = {}
        if magnate.BONUS_ON then perks[#perks + 1] = string.format('jobs in its turf pay you up to +%d%%', magnate.percent(magnate.MEMBER_SHARE)) end
        if magnate.TOLL_ON then perks[#perks + 1] = 'you pay no toll there, you get an equal share of the tolls others pay there' end
        perks[#perks + 1] = 'its base keeps a trailer for you'
        local text = table.concat(perks, ', ', 1, #perks - 1) .. (#perks > 1 and ', and ' or '') .. perks[#perks]
        self:showFlash('delivered', 'YOU JOINED A CORP', string.format('You are in %s\'s corp: %s.', b.name or 'their', text))
        self.diag:event('corp_joined', tostring(b.name))
        self:autoSaveSoon('joining the corp')
      elseif was.latitude ~= now.latitude or was.longitude ~= now.longitude or was.owner ~= now.owner then
        self:autoSaveSoon('your corp')
      end
    elseif was then
      self:corpGone(was)
    end
  end

  local function corpSend(self, what, t, waiting)
    if not self.mp or self.mp.state ~= 'server' then
      self.homeFeedback = 'Corps are only on a trucking server.'
      return false
    end
    if self.corpAskedAt and self.clock - self.corpAskedAt < M.ASK_SECONDS then
      self.homeFeedback = 'Asking the server...'
      return false
    end
    self.corpAskedAt = self.clock
    self.mp:corp(what, t)
    self.homeFeedback = waiting
    return true
  end

  -- Hours until the player may ask to join a corp again, or nil.
  function c:corpWaitHours()
    local w = self.mp and self.mp.corpWait
    if not w then return nil end
    local left = w.seconds - ((self.mp.now or 0) - (w.at or 0))
    if left <= 0 then return nil end
    return math.max(1, math.ceil(left / 3600))
  end

  -- Why this player can't ask to join a corp now, or nil.
  function c:joinProblem()
    if not self.mp or self.mp.state ~= 'server' then return 'Corps are only on a trucking server.' end
    if self.property then return 'You own a base, so you can\'t join a corp.' end
    if self.corp then return 'You are already in a corp.' end
    local hours = self:corpWaitHours()
    if hours then return string.format('You left a corp recently. You can ask to join one again in %d hour%s.', hours, hours == 1 and '' or 's') end
    return nil
  end

  function c:askToJoin(id)
    local problem = self:joinProblem()
    local base
    for _, b in ipairs(self.mp and self.mp.bases or {}) do if b.id == id and not b.mine then base = b end end
    if not problem and not base then problem = 'That base is gone.' end
    if not problem and base.full then problem = string.format('%s\'s corp is full: %d truckers at most.', base.name, M.CORP_MAX) end
    if problem then
      self.homeFeedback = problem
      return false
    end
    return corpSend(self, 'ask', { base = id }, 'Asking to join ' .. base.name .. '\'s corp...')
  end

  function c:cancelJoin() return corpSend(self, 'cancel', {}, 'Taking your request back...') end

  -- Leave corp asks once first.
  function c:leaveCorp()
    if not self.corp then
      self.homeFeedback = 'You are not in a corp.'
      return false
    end
    if not self.leaveArmed then
      self.leaveArmed = true
      self.homeFeedback = string.format('Leave %s\'s corp? You can\'t join another for %d hours.', self.corp.owner or 'the', M.CORP_WAIT_HOURS)
        .. ' Press Yes, leave to go ahead.'
      return false
    end
    self.leaveArmed = nil
    return corpSend(self, 'leave', {}, 'Leaving the corp...')
  end

  function c:cancelLeaveCorp()
    self.leaveArmed, self.homeFeedback = nil, nil
    return true
  end

  function c:corpAccept(id) return corpSend(self, 'accept', { who = id }, 'Accepting...') end
  function c:corpRefuse(id) return corpSend(self, 'refuse', { who = id }, 'Turning them down...') end
  function c:corpRemove(id) return corpSend(self, 'remove', { who = id }, 'Removing them from your corp...') end

  -- The server's answer to a corp button.
  function c:corpAnswered(d)
    self.corpAskedAt = nil
    if d.ok then
      self.homeFeedback = d.what == 'ask' and 'Asked to join. The owner sees your request on their Base tab.'
        or d.what == 'cancel' and 'Request taken back.'
        or d.what == 'leave' and 'You left the corp.'
        or d.what == 'accept' and 'Accepted. They are in your corp now.'
        or d.what == 'refuse' and 'Turned down.'
        or d.what == 'remove' and string.format('Removed from your corp. They can\'t join another for %d hours.', M.CORP_WAIT_HOURS)
        or nil
      return
    end
    local hours = d.wait and math.max(1, math.ceil(d.wait / 3600))
    self.homeFeedback = d.why == 'have_base' and (d.what == 'accept' and 'They own a base now, so they can\'t join.' or 'You own a base, so you can\'t join a corp.')
      or d.why == 'in_corp' and (d.what == 'accept' and 'They joined another corp.' or 'You are already in a corp.')
      or d.why == 'wait' and string.format('You left a corp recently. You can ask to join one again in %d hour%s.', hours or M.CORP_WAIT_HOURS, hours == 1 and '' or 's')
      or d.why == 'full' and string.format('That corp is full: %d truckers at most.', M.CORP_MAX)
      or d.why == 'gone' and 'They are no longer there.'
      or d.why == 'busy' and 'That base has too many requests waiting. Try again later.'
      or 'The server said no. Try again in a moment.'
  end

  -- ----- The land race (Magnate 4) ---------------------------------------------------------------------------------
  -- On a server, once the newest circle of the player's corp (their own base's, or the one they're a member of) is
  -- full size, anyone in it can open the corp's next base, free, in a town outside all of its circles. The first corp
  -- to hold the server's winning share of Earth's land wins the season.

  -- The server's entry for this player's corp: their own base, else the one they're a member of, or nil.
  function c:myCorpEntry()
    for _, b in ipairs(self.mp and self.mp.state == 'server' and self.mp.bases or {}) do
      if b.mine or b.corp then return b end
    end
    return nil
  end

  -- The land race for the HUD and the Base map: the share of Earth's land this player's corp holds (nil without
  -- one), what wins, who leads and the days left. nil off a server.
  function c:landView()
    local mp = self.mp
    if not mp or mp.state ~= 'server' or not mp.race then return nil end
    local r = mp.race
    local mine = self:myCorpEntry()
    local left = r.left and math.max(0, r.left - ((mp.now or 0) - (r.at or 0)))
    return { percent = mine and mine.land or nil, who = mine and (mine.mine and #(mine.members or {}) == 0 and 'You hold' or 'Your corp holds') or nil,
      win = r.win, leader = r.leader, leaderLand = r.leaderLand, daysLeft = left and math.max(1, math.ceil(left / 86400)) or nil }
  end

  -- The Land Race tab on a server: the land race (each corp holding land, most first, the player's own
  -- marked), the season leaderboard the server sends (wwtcBoard) and the last season's winner. nil off a server, so a
  -- single player game never asks the internet for any of it.
  function c:standingsView()
    local mp = self.mp
    if not mp or mp.state ~= 'server' then return nil end
    local race = self:landView()
    local corps = {}
    for _, b in ipairs(mp.bases or {}) do
      if (b.land or 0) > 0 then
        corps[#corps + 1] = { name = b.name, town = b.town, outposts = #(b.outposts or {}), members = #(b.members or {}),
          land = b.land, worth = b.worth, mine = (b.mine or b.corp) or nil }
      end
    end
    table.sort(corps, function(a, b) if a.land ~= b.land then return a.land > b.land end return a.name < b.name end)
    while #corps > 10 do
      local cut = corps[#corps]
      if cut.mine and #corps > 1 then table.remove(corps, #corps - 1) else table.remove(corps) end
    end
    local board = mp.board
    return { race = race, corps = corps, season = board and board.season, day = board and board.day,
      truckers = board and board.truckers, board = board and board.board or nil, me = board and board.me or nil,
      winner = board and board.winner or nil, hall = board and board.hall or nil, plate = mp.myPlate, waiting = board == nil or nil }
  end

  -- The newest base's town of a corp entry.
  local function newestTown(entry)
    local list = entry.outposts or {}
    return #list > 0 and list[#list].town or entry.town
  end

  -- Why Open a base here cannot be pressed now, or nil.
  function c:openBaseProblem()
    if not self.mp or self.mp.state ~= 'server' then return 'New bases are only on a trucking server.' end
    local mine = self:myCorpEntry()
    if not mine then return 'Buy a base or join a corp first.' end
    if not mine.grown then
      return string.format('Your newest base is not full size yet. It is full at %s of wealth, and your corp has %s.',
        dollars(mine.fullAt or 0), dollars(mine.wealth or 0))
    end
    local problem = busy(self)
    if problem then return problem end
    if self.outpostAsk and self.clock - self.outpostAsk < M.ASK_SECONDS then return 'Asking the server...' end
    local here = self.lastSample
    local town = here and here.valid and location.valid(here) and townAt(here) or nil
    if not town then return 'Waiting for the towns nearby to load.' end
    for _, circle in ipairs(self:baseCircles()) do
      if (circle.mine or circle.corp) and location.distance(circle, town) <= circle.radiusKm * 1000 then
        return 'Inside your corp\'s turf. Go further out: a new base must be outside all of your circles.'
      end
    end
    local near, at = tooClose(self, town)
    if near then
      return string.format('Too close to %s\'s base in %s. Bases must be %s apart.', near.name, at or 'a town nearby',
        distanceUnits.km(magnate.MIN_APART_KM, '%d'))
    end
    return nil
  end

  -- Opens the corp's next base in the town the truck is in: the server says yes or no (outpostAnswered).
  function c:openBase()
    local problem = self:openBaseProblem()
    if problem then
      self.homeFeedback = problem
      return false
    end
    local town = townAt(self.lastSample)
    self.outpostAsk = self.clock
    self.mp:openBase({ town = town.name, latitude = town.latitude, longitude = town.longitude, boost = town.boost })
    self.homeFeedback = 'Asking the server to open a base in ' .. tostring(town.name) .. '...'
    return true
  end

  function c:outpostAnswered(d)
    self.outpostAsk = nil
    if type(d) ~= 'table' then return end
    if d.ok then
      self.homeFeedback = nil
      self:showFlash('delivered', 'NEW BASE', string.format('Your corp has a new base in %s. Its circle starts at %s and grows as your corp gets richer.',
        d.town or 'this town', distanceUnits.km(magnate.START_KM, '%d')))
      self.diag:event('outpost_opened', tostring(d.town))
      return
    end
    self.homeFeedback = d.why == 'not_full' and 'Your newest base is not full size yet.'
      or d.why == 'inside_own' and 'Inside your corp\'s turf. Go further out: a new base must be outside all of your circles.'
      or d.why == 'too_close' and string.format('Too close to %s\'s base in %s. Bases must be %s apart.', d.by or 'another trucker',
        d.town or 'a town nearby', distanceUnits.km(magnate.MIN_APART_KM, '%d'))
      or d.why == 'no_base' and 'Buy a base or join a corp first.'
      or d.why == 'max' and 'Your corp has as many bases as it can have.'
      or 'The server said no. Try again in a moment.'
  end

  -- Says so when the corp's newest circle becomes full size while the player is on (the server tells anyone away).
  function c:watchGrown()
    local entry = self:myCorpEntry()
    local now = { grown = entry and entry.grown or false, count = entry and (1 + #(entry.outposts or {})) or 0 }
    local was = self.grownSeen
    self.grownSeen = now
    if not was or not now.grown or (was.grown and was.count == now.count) then return end
    self:showFlash('delivered', 'BASE FULL SIZE', string.format('Your base in %s is full size. Anyone in your corp can now open a new base in a town outside your turf, on the Base tab.',
      newestTown(entry) or 'your newest town'))
    self.diag:event('base_full', tostring(newestTown(entry)))
  end

  -- The land race card on the Base tab, for a player with a base or in a corp on a server.
  function c:conquestView()
    local entry = self:myCorpEntry()
    if not entry then return nil end
    local list = { { town = entry.town, radiusKm = math.floor(entry.radiusKm + 0.5), full = magnate.isFull(entry.radiusKm) or nil } }
    if entry.mine then
      local own = self:baseCircle()
      if own then list[1].radiusKm, list[1].full = math.floor(own.radiusKm + 0.5), magnate.isFull(own.radiusKm) or nil end
    end
    for _, o in ipairs(entry.outposts or {}) do
      list[#list + 1] = { town = o.town, radiusKm = math.floor(o.radiusKm + 0.5), full = magnate.isFull(o.radiusKm) or nil }
    end
    local problem = self:openBaseProblem()
    local fullAt, wealth = entry.fullAt, entry.wealth or 0
    return { land = entry.land, bases = list, newest = newestTown(entry), grown = entry.grown or nil, fullAt = fullAt, wealth = wealth,
      progress = fullAt and fullAt > 0 and math.min(100, math.floor(wealth * 100 / fullAt)) or nil,
      startKm = magnate.START_KM, maxKm = magnate.MAX_KM,
      openAllowed = problem == nil or nil, openProblem = entry.grown and problem or nil, race = self:landView() }
  end

  -- The Home tab.
  function c:homeView(current)
    if self.state ~= 'READY' or not self.arrived or not self.profile or self.error then return nil end
    local view = { price = M.PRICE, radiusMetres = M.HOME_METRES, repairShare = math.floor(M.REPAIR_SHARE * 100 + 0.5),
      feedback = self.homeFeedback }
    if self.depot and not self.mp and not self.corp then
      local p, problem = self.depot.preview, self:depotProblem()
      local design = self.property and self.property.depot and depotLayout.savedDesign(self.property.depot)
      view.physical = { canStart = problem == nil, problem = problem, layouts = depotLayout.options(),
        defaultLayout = design and design.id or depotLayout.DEFAULT, bays = fleet.BOUGHT_SLOTS * M.CORP_MAX,
        placed = self.property and self.property.depot and self.property.depot.bays or nil }
      if view.physical.placed then
        local fleetState = self:depotFleetStatus()
        view.physical.occupied = fleetState.occupied
      end
      if p then
        view.physical.preview = { state = p.state, status = p.status, bays = p.bays, heading = p.heading,
          fixed = p.fixed, distance = p.distance, layout = p.design and p.design.id, name = p.design and p.design.name,
          width = p.design and p.design.width, length = p.design and p.design.length,
          clearing = p.clearing ~= nil or self.depot.staged ~= nil,
          canConfirm = p.fixed and not p.clearing and not self.depot.staged and (p.state == 'valid' or p.state == 'clearance') and problem == nil }
      end
    end
    -- On a server, everyone else's bases, nearest first.
    local others = {}
    local joinProblem = self:joinProblem()
    local canAsk = not self.property and not self.corp
    for _, b in ipairs(self.mp and self.mp.state == 'server' and self.mp.bases or {}) do
      if not b.mine then
        local names = {}
        for _, m in ipairs(b.members or {}) do names[#names + 1] = m.name end
        others[#others + 1] = { id = b.id, name = b.name, town = b.town, radiusKm = math.floor(b.radiusKm + 0.5),
          distanceMetres = current and location.distance(current, b) or nil,
          inside = current and location.distance(current, b) <= b.radiusKm * 1000 or false,
          members = #names > 0 and table.concat(names, ', ') or nil, corp = b.corp or nil, asked = b.asked or nil,
          full = b.full or nil, canAsk = canAsk and b.id ~= nil and not b.held and not b.asked or nil,
          askAllowed = joinProblem == nil and b.id ~= nil and not b.held and not b.full and not b.asked or nil }
      end
    end
    table.sort(others, function(a, b) return (a.distanceMetres or math.huge) < (b.distanceMetres or math.huge) end)
    while #others > 5 do table.remove(others) end
    view.others = #others > 0 and others or nil
    view.tollPercent = magnate.TOLL_ON and math.floor(magnate.TOLL * 100 + 0.5) or nil
    view.corpMax, view.memberBonus = M.CORP_MAX, bonusPercent(magnate.MEMBER_SHARE)
    view.joinProblem = canAsk and joinProblem or nil
    view.online = self.mp ~= nil and self.mp.state == 'server' or nil
    view.conquest = view.online and self:conquestView() or nil
    local p = self.property
    if not p then
      local problem = self:claimProblem()
      view.claimAllowed, view.claimProblem = problem == nil, problem
      local balance = self.profile.progression.balance
      view.short = balance < M.PRICE and M.PRICE - balance or nil
      local y = self.corp
      if y then
        local base = self:corpBase()
        local names = {}
        for _, m in ipairs(base and base.members or {}) do names[#names + 1] = m.name end
        local d = current and location.distance(current, y) or nil
        view.corp = { owner = y.owner, town = y.town, latitude = y.latitude, longitude = y.longitude,
          members = #names > 0 and table.concat(names, ', ') or nil, radiusKm = base and math.floor(base.radiusKm + 0.5) or nil,
          share = magnate.MEMBER_SHARE, percent = bonusPercent(magnate.MEMBER_SHARE), distanceMetres = d, here = d ~= nil and d <= M.HOME_METRES,
          leaveArmed = self.leaveArmed or nil }
      end
      return view
    end
    local d = current and location.distance(current, p) or nil
    view.owned = { latitude = p.latitude, longitude = p.longitude, name = p.name, paid = p.paid, distanceMetres = d,
      here = d ~= nil and d <= M.HOME_METRES }
    if self.mp and self.mp.state == 'server' then
      local mine
      for _, b in ipairs(self.mp.bases or {}) do if b.mine then mine = b end end
      view.owned.corp = { members = mine and mine.members or {}, requests = mine and mine.requests or {},
        size = 1 + #(mine and mine.members or {}), max = M.CORP_MAX, share = magnate.MEMBER_SHARE,
        percent = bonusPercent(magnate.MEMBER_SHARE) }
    end
    local circle = self:baseCircle()
    if circle then
      local radius = math.floor(circle.radiusKm + 0.5)
      local next = radius < magnate.MAX_KM and math.min(magnate.MAX_KM, (math.floor(radius / 500) + 1) * 500) or nil
      view.circle = { town = circle.name, radiusKm = radius, boost = circle.boost, wealth = math.floor(self:wealth()),
        memberWealth = circle.memberWealth and circle.memberWealth > 0 and circle.memberWealth or nil,
        peak = circle.peak, share = magnate.OWNER_SHARE, percent = bonusPercent(magnate.OWNER_SHARE),
        nextKm = next, nextWealth = next and math.ceil((magnate.wealthFor(next, circle.boost) - (circle.memberWealth or 0)) / 1000) * 1000 or nil,
        maxKm = magnate.MAX_KM, commission = magnate.TOLL_ON and self.mp ~= nil and self.mp.state == 'server' or nil, inside = current and location.distance(current, circle) <= circle.radiusKm * 1000 or false }
    end
    return view
  end
end

return M
