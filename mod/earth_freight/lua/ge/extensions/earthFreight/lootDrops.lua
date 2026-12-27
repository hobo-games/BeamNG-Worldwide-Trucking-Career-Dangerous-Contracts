-- Roadside opportunities on ordinary deliveries. Unfitted parts expire when the driver leaves.
local location = require('earthFreight/location')
local M = {}

-- One-line settings. Tune these after testing in game.
-- A drop lands a tier-dependent distance ahead, within CONE degrees either side of the truck's heading, and within
-- TOWARD_DROP degrees of the way to the job's drop-off, so it is never behind the job.
M.CONE, M.TOWARD_DROP = 60, 90
-- Once the truck is within SETTLE_METRES the drop moves OFF_ROAD_MIN to OFF_ROAD_MAX metres off the nearest road, out
-- of water, tried every SETTLE_SECONDS. Any ground will do, steep or not (MadMerick, 24 Dec: "it's fine anywhere"). When
-- TRIES goes find no such spot (no road map there yet, say), the drop stays where it was picked: it is never called off.
M.SETTLE_METRES, M.OFF_ROAD_MIN, M.OFF_ROAD_MAX = 1500, 40, 150
M.SETTLE_SECONDS, M.TRIES = 1, 8
-- Every ROLL_KM driven on a job with no drop out, a new one comes with CHANCE: about one every 30 km.
M.ROLL_KM, M.CHANCE = 5, 1 / 6
-- No drop when the job's drop-off is under MIN_DROP_OFF_METRES away, nor within KEEP_CLEAR metres of the drop-off.
M.MIN_DROP_OFF_METRES, M.KEEP_CLEAR = 6000, 1000
-- The beam shows within BEAM_METRES. The parts can be fitted stopped (under STOPPED m/s) within FIT_METRES of it.
M.BEAM_METRES, M.FIT_METRES, M.STOPPED = 2000, 15, 0.15
-- Driving LEAVE_METRES away from the drop after reaching it ends it. There is no time limit (MadMerick, 24 Dec: it
-- only punished slow trucks and careful driving): a drop not reached goes once the truck is GONE_METRES from it and
-- heading away, so an ignored one never blocks the next.
M.LEAVE_METRES, M.GONE_METRES = 50, 10000
M.COLLAPSE_SECONDS = 15
M.PARTS = { 'body', 'other', 'other' }
-- Stories are independent of the truck and part slots. The player discovers the parts at the beam.
M.TIERS = {
  { beam='blue', color='#4d99ff', min=2000, max=8000, rolls=1, count=2, stories={
    {'Helpful locals', 'A local driver heard you were coming through. He has spare parts you can fit before your next run.'},
    {'Retired trucker', 'A retired haulier is clearing his shed. He wants his spares back on the road.'},
    {'Workshop clear-out', 'A mechanic needs room for a new service bay. Collect the spares before the builders arrive.'},
    {'Fellow driver', 'A driver has traded in her rig. She left the spare parts for whoever comes through next.'},
    {'Farmyard find', 'A farmer found unopened boxes of truck parts while clearing the machinery shed.'},
    {'Depot move', 'The local haulier is moving yards. Take what you can use before the last truck leaves.'},
    {'Roadside favour', 'A driver you passed put in a good word at the yard. The crew kept some spare parts for you.'},
    {'Old stock', 'A parts counter is making room for a new shipment. The last of the old stock is free to working drivers.'},
    {'Truck club', 'The local truck club has finished its swap meet. Members left a few parts for passing drivers.'},
    {'Return load', 'A driver needs space for a return load. He can spare a few parts from his workshop kit.'}
  }},
  { beam='amber', color='#ff922e', min=5000, max=12000, rolls=3, count=2, stories={
    {'Fleet renewal', 'A haulage company just replaced its fleet. Its mechanics have set aside surplus parts for you.'},
    {'Cancelled order', 'A workshop was left with an uncollected order. The customer paid the bill and asked them to pass it on.'},
    {'Closing down', 'A supplier is shutting up shop. The owner is giving the last stock to drivers on shift.'},
    {'Service campaign', 'A distributor is running a free fitting day. The crew has a gap before its next booking.'},
    {'Demo stock', 'A travelling parts rep has finished the last show of the season. The display stock is yours to fit.'},
    {'Training workshop', 'Apprentices need a working vehicle for a supervised fitting session. The college covers the parts.'},
    {'Parts exchange', 'Two local fleets pooled their surplus stock. A dispatcher put your name down for a collection.'},
    {'Warehouse move', 'A supplier is merging warehouses. A pallet of surplus parts has been released for local fitting.'},
    {'Rebuild surplus', 'A fleet rebuild came in under budget. The workshop has spare components left over.'},
    {'Driver appreciation', 'A freight co-op is thanking drivers who keep the region supplied. Stop by for a free fitting.'}
  }},
  { beam='gold', color='#ffdc54', min=8000, max=15000, rolls=5, count=3, stories={
    {'Driver sponsorship', 'A parts maker is sponsoring a working driver on this route. Your rig has been selected.'},
    {'Liquidation clearance', 'A transport company has closed. The drivers’ association bought the remaining stock to share.'},
    {'A trucker’s legacy', 'A veteran driver is passing on a lifetime collection. His family kept a selection for your run.'},
    {'Field trials', 'A manufacturer wants components on vehicles doing real freight work. It will cover your fitting today.'},
    {'Workshop anniversary', 'A family workshop is celebrating fifty years on the road by outfitting one passing rig.'},
    {'Fleet sponsorship', 'A regional fleet has offered to sponsor your next service. Its parts team is waiting for you.'},
    {'Driver relief fund', 'A local transport charity has funded a parts package for an owner-driver on this route.'},
    {'Show truck spares', 'A show team has retired its display rig. Its sponsor is giving away the remaining spare stock.'},
    {'Supply contract', 'A distributor has won a new supply contract. It is celebrating with a free fitting for a working driver.'},
    {'Factory open day', 'A factory open day has one fitting slot left. The crew has reserved it for your truck.'}
  }}
}

function M.tier(roll, remaining)
  local i = roll < 0.80 and 1 or roll < 0.97 and 2 or 3
  while i > 1 and remaining < M.TIERS[i].min + M.KEEP_CLEAR do i = i - 1 end
  return M.TIERS[i]
end

function M.story(tier, history, random)
  local pool, recent = {}, {}
  for _, title in ipairs(history) do recent[title] = true end
  for _, story in ipairs(tier.stories) do
    if not recent[story[1]] then pool[#pool+1] = story end
  end
  local story = pool[math.min(#pool, math.floor(random() * #pool) + 1)]
  history[#history+1] = story[1]
  if #history > 4 then table.remove(history, 1) end
  return story
end

-- Parts. Every part slot on the truck can turn up, as in CarKov: its kind is the first of these whose word is in the
-- slot's type or name; else the slot's own description; else 'Body part'.
M.PART_KINDS = {
  { 'turbo', 'Turbo' }, { 'supercharger', 'Supercharger' }, { 'intake', 'Intake' }, { 'exhaust', 'Exhaust' },
  { 'ecu', 'Engine tune' }, { 'engine', 'Engine' }, { 'transmission', 'Gearbox' }, { 'differential', 'Differential' },
  { 'finaldrive', 'Final drive' }, { 'brake', 'Brakes' }, { 'coilover', 'Suspension' }, { 'spring', 'Springs' },
  { 'shock', 'Shocks' }, { 'swaybar', 'Anti-roll bars' }, { 'tire', 'Tyres' }, { 'wheel', 'Wheels' },
  { 'radiator', 'Radiator' }, { 'door', 'Door' }, { 'hood', 'Bonnet' }, { 'bonnet', 'Bonnet' }, { 'bumper', 'Bumper' },
  { 'fender', 'Wing panel' }, { 'tailgate', 'Tailgate' }, { 'trunk', 'Boot lid' }, { 'hatch', 'Hatch' },
  { 'mirror', 'Mirror' }, { 'headlight', 'Headlights' }, { 'taillight', 'Tail lights' }, { 'light', 'Lights' },
  { 'seat', 'Seat' }, { 'windshield', 'Windscreen' }, { 'glass', 'Glass' }, { 'spoiler', 'Spoiler' },
  { 'wing', 'Rear wing' }, { 'grille', 'Grille' }, { 'roof', 'Roof' }, { 'skin', 'Paint job' }, { 'paint', 'Paint job' },
  { 'interior', 'Interior' }, { 'dash', 'Dashboard' },
}
M.MECHANICAL = { Turbo = true, Supercharger = true, Intake = true, Exhaust = true, ['Engine tune'] = true, Engine = true,
  Gearbox = true, Differential = true, ['Final drive'] = true, Brakes = true, Suspension = true, Springs = true,
  Shocks = true, ['Anti-roll bars'] = true, Tyres = true, Wheels = true, Radiator = true }
function M.isBody(kind) return not M.MECHANICAL[kind] end
-- Never these, as in CarKov: what the truck can't drive or hold together without.
M.NEVER = { 'mount', 'steer', 'hitch', 'hub', 'fueltank', 'fuel', 'trailer', 'licenseplate', 'license_plate',
  'subframe', 'crossmember', 'axle', 'driveshaft', 'halfshaft', 'radsupport', 'radiator_support', 'core_support',
  'pedal', 'shifter', 'oilpan', 'oil_pan', 'flywheel', 'clutch', 'torqueconverter',
  -- Nor what changes a delivery: cargo boxes and tanks, what tows a trailer, and what cargo sits on.
  'cargo', 'tank', 'fifthwheel', 'fifth_wheel', 'pintle', 'coupler', 'coupling', 'kingpin', 'gooseneck', 'tow',
  'bed', 'deck', 'flatbed', 'tray', 'payload', 'ballast', 'rack', 'jato', 'rocket' }
-- Nor the frame or body shell: fitting one brings a whole truck's worth of parts with it. A slot is that when its name
-- or type has frame or chassis in it, or ends in _body (a trim or lettering one doesn't count).
function M.isFrame(s)
  s = tostring(s or ''):lower()
  if s:find('frame', 1, true) or s:find('chassis', 1, true) then return true end
  return s:match('_body$') ~= nil and not s:find('trim', 1, true) and not s:find('lettering', 1, true)
end

-- What kind of part goes in a slot, from its types, its name and its description; nil for one that never drops.
function M.kindOf(types, name, description)
  local words = {}
  for _, t in ipairs(types or {}) do words[#words + 1] = tostring(t):lower() end
  words[#words + 1] = tostring(name or ''):lower()
  for _, s in ipairs(words) do
    for _, never in ipairs(M.NEVER) do if s:find(never, 1, true) then return nil end end
    if M.isFrame(s) then return nil end
  end
  for _, k in ipairs(M.PART_KINDS) do
    for _, s in ipairs(words) do if s:find(k[1], 1, true) then return k[2] end end
  end
  if type(description) == 'string' and description ~= '' then
    local d = description:lower()
    for _, never in ipairs(M.NEVER) do if d:find(never, 1, true) then return nil end end
    if M.isFrame(d) then return nil end
    return description
  end
  return 'Body part'
end

-- Picks a slot and a part for it from slots ({ kind, options = { { part, name, value } }, value }), for want 'body' or
-- 'other': an upgrade worth more than what is fitted where the truck has one, else any part of that sort; any slot at
-- all when none is of that sort. skip: { [path] = true } for slots already used. Returns slot, option, or nil.
function M.choose(slots, want, random, skip)
  local fit, any = {}, {}
  for _, s in ipairs(slots or {}) do
    if not (skip and skip[s.path]) and #(s.options or {}) > 0 then
      any[#any + 1] = s
      if (want == 'body') == M.isBody(s.kind) then fit[#fit + 1] = s end
    end
  end
  local pool = #fit > 0 and fit or any
  if #pool == 0 then return nil end
  local order = {}
  for i = 1, #pool do order[i] = pool[i] end
  for i = #order, 2, -1 do local j = math.floor(random() * i) + 1; order[i], order[j] = order[j], order[i] end
  for _, s in ipairs(order) do
    local better = {}
    for _, o in ipairs(s.options) do if (o.value or 0) > (s.value or 0) then better[#better + 1] = o end end
    if #better > 0 then return s, better[math.min(#better, math.floor(random() * #better) + 1)] end
  end
  local s = order[1]
  return s, s.options[math.min(#s.options, math.floor(random() * #s.options) + 1)]
end

-- Signed degrees from bearing a round to bearing b, -180 to 180.
function M.turn(a, b) return ((b - a) % 360 + 540) % 360 - 180 end

-- Where a new drop goes: within its distance band within CONE of heading, toward the drop-off, at least KEEP_CLEAR from it.
-- nil when no such point turns up in TRIES goes, or the drop-off is too close.
function M.pick(here, heading, dropOff, random, tier)
  tier = tier or M.TIERS[1]
  if not location.valid(here) or not location.finite(heading) then return nil end
  local toDrop = location.valid(dropOff) and location.bearing(here, dropOff) or nil
  if toDrop and (location.distance(here, dropOff) or 0) < M.MIN_DROP_OFF_METRES then return nil end
  local limit = toDrop and math.min(tier.max, location.distance(here, dropOff) - M.KEEP_CLEAR) or tier.max
  if limit < tier.min then return nil end
  for _ = 1, M.TRIES do
    local bearing = (heading + (random() * 2 - 1) * M.CONE) % 360
    local metres = tier.min + (limit - tier.min) * random()
    local point = location.destination(here, bearing, metres)
    if point and location.valid(point) and (not toDrop or math.abs(M.turn(toDrop, bearing)) <= M.TOWARD_DROP)
        and (not toDrop or (location.distance(point, dropOff) or 0) >= M.KEEP_CLEAR) then
      return { latitude = point.latitude, longitude = point.longitude }
    end
  end
  return nil
end

-- Where a drop at world x, y goes beside road ({ x, y, dx, dy, metres }, the nearest road): where it is when that is
-- already OFF_ROAD_MIN to OFF_ROAD_MAX metres off it, else that far off the road on the same side (either side when
-- it sits on the road). Returns x, y.
function M.offRoad(road, x, y, random)
  local metres = road.metres or 0
  if metres >= M.OFF_ROAD_MIN and metres <= M.OFF_ROAD_MAX then return x, y end
  local nx, ny = -(road.dy or 0), road.dx or 1
  local side = (x - road.x) * nx + (y - road.y) * ny
  if math.abs(side) < 1 then side = random() < 0.5 and -1 or 1 end
  side = side < 0 and -1 or 1
  local away = M.OFF_ROAD_MIN + 10 + (M.OFF_ROAD_MAX - M.OFF_ROAD_MIN - 40) * random()
  return road.x + nx * side * away, road.y + ny * side * away
end

function M.rewards(slots, tier, random)
  local parts, skip = {}, {}
  for i = 1, tier.count do
    local slot, option, upgrade
    for _ = 1, tier.rolls do
      local candidate, part = M.choose(slots, M.PARTS[i], random, skip)
      if not candidate then break end
      local better = (part.value or 0) > (candidate.value or 0)
      if not slot or (better and not upgrade) or (better == upgrade and (part.value or 0) > (option.value or 0)) then
        slot, option, upgrade = candidate, part, better
      end
    end
    if not slot then break end
    skip[slot.path] = true
    parts[#parts+1] = { path = slot.path, part = option.part, name = option.name, kind = slot.kind,
      replaces = slot.replaces, value = option.value, wasValue = slot.value }
  end
  return #parts > 0 and parts or nil
end

function M.attach(c)
  local function dropOff(self)
    local load = self.load
    if not load then return nil end
    if load.drop then return load.drop end
    return self.jobDropSpot and self:jobDropSpot(true) or nil
  end

  -- Whether drops come now: on an ordinary delivery (fuel and power runs count), driving the truck, not on a Dangerous
  -- Contract, a beacon's package, a VIP run, a trial, a heli hire or an unpaid relocation.
  function c:lootAllowed()
    local load = self.load
    if not load or load.contract or load.beacon or self.vipRun or self.hire or self.trial or self.stranded then
      return false
    end
    return true
  end

  local function clear(self, why, note)
    local drop = self.lootDrop
    if drop and drop.gps and why ~= 'ended' and self.load and self.load == self.lootLoad
        and (not self.adapter.destinationMatches or self.adapter:destinationMatches(drop.gps)) then
      local target = dropOff(self)
      if location.valid(target) then self.adapter:setDestination(target, 'Delivery') end
    end
    if self.lootDrop then self.diag:event('loot_drop_' .. why, '') end
    self.lootDrop = nil
    self.lootFeedback = note
  end

  -- The world point of a drop, from the truck's world place: { x, y, z } relative to where it is.
  local function toWorld(me, here, point)
    local d, b = location.distance(here, point), location.bearing(here, point)
    if not d or not b then return nil end
    return me.x + math.sin(math.rad(b)) * d, me.y + math.cos(math.rad(b)) * d
  end

  -- Moves the drop off the nearest road, out of water. True once placed, false when this go found no spot.
  local function settle(self, drop, here)
    local w = self.pickupWorld
    local me = w and w:where()
    if not me then return false end
    local x, y = toWorld(me, here, drop.point)
    if not x then return false end
    local road = w:road(x, y, me.z)
    if not road or not location.finite(road.metres) then return false end
    local nx, ny = M.offRoad(road, x, y, self.random)
    local again = w:road(nx, ny, me.z)
    if again and location.finite(again.metres) and again.metres < M.OFF_ROAD_MIN then return false end
    -- Only water rules a spot out. Ground not loaded yet reads as dry.
    local h = w.ground and w:ground(nx, ny, me.z)
    if h and w.wet and w:wet(nx, ny, h) then return false end
    local dx, dy = nx - me.x, ny - me.y
    local spot = location.destination(here, (math.deg(math.atan2(dx, dy)) + 360) % 360, math.sqrt(dx * dx + dy * dy))
    if not (spot and location.valid(spot)) then return false end
    local target = dropOff(self)
    if location.valid(target) and (location.distance(spot, target) or 0) < M.KEEP_CLEAR then return false end
    drop.point, drop.settled = { latitude = spot.latitude, longitude = spot.longitude }, true
    self.diag:event('loot_drop_settled', string.format('%.5f,%.5f', spot.latitude, spot.longitude))
    return true
  end

  -- Read the JBeam catalogue once. Each slot gets independent draws from the
  -- normal pool. Prefer upgrades, then price, and never offer the same slot twice.
  local function rollParts(self, tier)
    if not (self.garage and self.garage.lootSlots) then return nil end
    local slots = self.garage:lootSlots()
    if not slots or #slots == 0 then return nil end
    return M.rewards(slots, tier, self.random)
  end

  -- Every tick: new drops while driving a job, moving a drop off road as the truck nears, and ending old ones.
  function c:watchLoot(sample)
    -- A Fit whose respawn never came back: let the next one try.
    if self.lootFitting and self.clock - self.lootFitting.at > 20 then self.lootFitting = nil end
    local drop = self.lootDrop
    if not self:lootAllowed() then
      if drop then clear(self, 'ended') end
      self.lootLoad = nil
      return
    end
    local load = self.load
    if self.lootLoad ~= load then
      if drop then clear(self, 'ended'); drop = nil end
      self.lootLoad, self.lootNextKm = load, (load.drivenKm or 0) + M.ROLL_KM
    end
    local here = sample and sample.valid and location.valid(sample) and sample or nil
    if not here then return end
    if not drop then
      if self.onFoot or (load.drivenKm or 0) < self.lootNextKm then return end
      self.lootNextKm = self.lootNextKm + M.ROLL_KM
      if self.random() >= M.CHANCE then return end
      local target = dropOff(self)
      if not location.valid(target) then return end
      local tier = M.tier(self.random(), location.distance(here, target))
      local point = M.pick(here, sample.heading, target, self.random, tier)
      if not point then return end
      self.lootHistory = self.lootHistory or {}
      local story = M.story(tier, self.lootHistory, self.random)
      self.lootDrop = { point = point, at = self.clock, tier = tier, title = story[1], message = story[2] }
      self.lootFeedback = nil
      self.diag:event('loot_drop', string.format('%.5f,%.5f', point.latitude, point.longitude))
      self:toast('info', story[1], 'Roadside opportunity • up to ' .. tier.count .. ' free parts')
      return
    end
    local away = location.distance(here, drop.point)
    if not away then return end
    if drop.arrived then
      if away > M.LEAVE_METRES then clear(self, 'left', 'You drove away from the loot drop, so its parts are gone.') end
      return
    end
    local heading = sample.heading
    local behind = location.finite(heading) and math.abs(M.turn(heading, location.bearing(here, drop.point) or heading)) > 90
    if away >= M.GONE_METRES and behind then
      return clear(self, 'passed', 'You drove on past the roadside offer, so it has gone.')
    end
    if not drop.settled and away <= M.SETTLE_METRES and not self.onFoot then
      if drop.nextTry and self.clock < drop.nextTry then return end
      drop.nextTry, drop.tries = self.clock + M.SETTLE_SECONDS, (drop.tries or 0) + 1
      if not settle(self, drop, here) and drop.tries >= M.TRIES then
        -- No spot beside a road: the parts wait where they were picked, rather than the offer being called off.
        drop.settled = true
        self.diag:event('loot_drop_kept', string.format('%.5f,%.5f', drop.point.latitude, drop.point.longitude))
      end
      return
    end
    if drop.settled and away <= M.FIT_METRES and not self.onFoot and location.finite(sample.speed) and math.abs(sample.speed) < M.STOPPED then
      drop.parts = rollParts(self, drop.tier)
      if not drop.parts then return clear(self, 'no_parts', 'The locals had no parts that fit your truck.') end
      drop.arrived, drop.closed = true, nil
      self.lootFeedback = nil
      self.diag:event('loot_drop_reached', tostring(#drop.parts) .. ' parts')
    end
  end

  -- Every frame: the coloured beam over a drop within BEAM_METRES.
  function c:drawLootBeam()
    local drop, here = self.lootDrop, self.lastSample
    if not drop or not self.adapter.drawBeam or not (here and location.valid(here)) then return end
    if (location.distance(here, drop.point) or math.huge) <= M.BEAM_METRES then self.adapter:drawBeam(drop.point, drop.tier.beam) end
  end

  function c:toggleLoot()
    local drop = self.lootDrop
    if not drop or drop.arrived then return false end
    drop.folded = not self:lootFolded(drop)
    return true
  end

  function c:lootFolded(drop)
    if drop.arrived then return false end
    if drop.folded ~= nil then return drop.folded end
    return self.clock - drop.at >= M.COLLAPSE_SECONDS
  end

  -- Pass or Leave ends the opportunity.
  function c:closeLoot()
    if not self.lootDrop then return false end
    clear(self, 'closed', nil)
    self.lootFeedback = nil
    return true
  end

  -- GPS to the road nearest the drop (the GPS can't route off road; the needle does the last stretch).
  function c:lootGps()
    local drop = self.lootDrop
    if not drop or not self.adapter.setDestination then return false end
    local ok = self.adapter:setDestination(drop.point, 'Loot drop')
    if ok then
      drop.gps, drop.folded = location.copy(drop.point), true
    else
      drop.folded = false
    end
    self.lootFeedback = ok and 'The GPS is set to the loot drop. Follow the needle for the last part, off road.'
      or string.format('Could not set the GPS. Paste %.5f, %.5f into the BeamNG.Earth map instead.', drop.point.latitude, drop.point.longitude)
    return ok == true
  end

  -- Why a part can't be fitted now, or nil.
  function c:lootFitProblem(part)
    local drop = self.lootDrop
    if not drop or not drop.arrived then return 'Stop at the loot drop first.' end
    local sample = self.lastSample
    if not sample or not sample.valid or not location.finite(sample.speed) or math.abs(sample.speed) >= M.STOPPED
        or (location.distance(sample, drop.point) or math.huge) > M.FIT_METRES then
      return 'Stop beside the beam to fit parts.'
    end
    if not part then return 'That part is gone.' end
    if part.fitted then return 'Already fitted.' end
    if self.lootFitting then return 'Fitting the other part. Wait a moment.' end
    if self.pendingParts or self.pendingCar then return 'Pay or undo your parts bill on the Garage tab first.' end
    if self.onFoot then return 'Get back in your truck first.' end
    if not (self.garage and self.garage.fitPart) or self.respawned or self.partsCheckDue then return 'Wait a moment.' end
    return nil
  end

  -- Fit: puts part n on the truck for free. The truck respawns where it stands; the parts check takes the new parts
  -- in as paid for, with no bill (workshop.lua's checkParts sees lootFitting).
  function c:lootFit(n)
    local drop = self.lootDrop
    local part = drop and drop.parts and drop.parts[n]
    local problem = self:lootFitProblem(part)
    if problem then self.lootFeedback = problem; return false end
    if self.partsNeedRepair and self:partsNeedRepair(function()
      if self.lootDrop==drop and drop.parts[n]==part then self:lootFit(n) end
    end) then return false end
    self:beforeRespawn()
    local before = self.ownedParts and self.ownedParts.config
    local ok, why = self.garage:fitPart(part.path, part.part)
    if not ok then
      self:respawnFailed()
      self.lootFeedback = 'Could not fit the ' .. tostring(part.name) .. '. Try again.'
      self.diag:event('loot_fit_failed', tostring(why), 'W')
      return false
    end
    self.lootFitting = { name = part.name, at = self.clock, before = before }
    part.fitted = true
    if self.trailerOut and self.garage.hitch then self.garage:hitch(self.trailerOut.id) end
    self.lootFeedback = 'Fitted the ' .. tostring(part.name) .. ' for free.'
    self.diag:event('loot_fit', tostring(part.part))
    return true
  end

  -- From the parts check, after a Fit: the truck with its new part, taken in as paid for. When the part takes the rig
  -- above the player's licence, the old setup goes back (also with no bill).
  function c:lootFitted(snapshot)
    local fitting = self.lootFitting
    self.lootFitting = nil
    self:adoptParts(snapshot)
    self:autoSaveSoon('your free part')
    self:photoSoon()
    if fitting.revert then return true end
    local class = self.rigClass and self:rigClass()
    local problem = class and self.licenceProblem and self:licenceProblem(class)
    if problem and fitting.before and self.garage.repair then
      self:beforeRespawn()
      local ok = self.garage:repair(fitting.before)
      if ok then
        self.lootFitting = { revert = true, at = self.clock }
        if self.trailerOut and self.garage.hitch then self.garage:hitch(self.trailerOut.id) end
        self.lootFeedback = 'The ' .. tostring(fitting.name) .. ' would take your rig above your licence, so the locals took it back.'
      else
        self:respawnFailed()
      end
    end
    return true
  end

  -- The card under the dash, and the Jobs map's pin.
  function c:lootView()
    local drop, here = self.lootDrop, self.lastSample
    if not drop then return self.lootFeedback and { note = self.lootFeedback, gone = true } or nil end
    local v = { at = location.copy(drop.point), message = drop.message, title = drop.title,
      color = drop.tier.color, count = drop.parts and #drop.parts or drop.tier.count,
      folded = self:lootFolded(drop), arrived = drop.arrived or nil, note = self.lootFeedback,
      fitMetres = M.FIT_METRES, gpsAllowed = self.adapter.setDestination ~= nil or nil }
    if here and location.valid(here) then
      local metres, bearing = location.distance(here, drop.point), location.bearing(here, drop.point)
      v.distanceMetres = metres and math.floor(metres + 0.5)
      if bearing then
        v.direction = location.compassPoint(bearing)
        local heading = self.onFoot and here.cameraHeading or here.heading
        if location.finite(heading) then v.arrow = (bearing - heading) % 360 end
      end
    end
    if drop.parts then
      v.parts = {}
      for i, p in ipairs(drop.parts) do
        v.parts[i] = { n = i, name = p.name, kind = p.kind, replaces = p.replaces, value = p.value and math.floor(p.value + 0.5),
          fitted = p.fitted or nil, problem = not p.fitted and self:lootFitProblem(p) or nil }
      end
    end
    return v
  end

  -- A note left after a drop ended goes once the player has seen it.
  function c:dismissLootNote()
    if self.lootDrop then return false end
    self.lootFeedback = nil
    return true
  end
end

return M
