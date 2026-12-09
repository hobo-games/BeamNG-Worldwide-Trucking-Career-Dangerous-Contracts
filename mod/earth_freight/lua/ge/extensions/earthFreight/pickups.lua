-- Pickup points: where a town's jobs are taken, and where a job that has no real business to go to
-- is delivered. Every town has one: the town's own point in the place list, moved onto the nearest
-- road once the player is close enough for the game to have that road. Stop within RADIUS metres
-- of it. Nothing is put into the world. The place list is the same for every player, and so are
-- Earth's roads, so online everyone has the same pickup point in a town.
-- The pure part is first; the controller's side below. The game calls are pickupWorld's.
local location = require('earthFreight/location')
local places = require('earthFreight/places')
local business = require('earthFreight/business')
local M = {}

-- One-line settings. Tune these after testing in game.
-- Take a job, or deliver one, stopped within this many metres of the pickup point.
M.RADIUS = 50
-- The roads round a town's point are looked at once the player is within SNAP_NEAR_METRES of it,
-- SETTLE_SECONDS after they first came that close (Earth brings the roads in as the player nears),
-- and then every CHECK_SECONDS until the point is settled.
M.SNAP_NEAR_METRES, M.SETTLE_SECONDS, M.CHECK_SECONDS = 1500, 4, 1
-- The point moves onto a road at most MAX_SNAP_METRES from it, so it stays well inside its town
-- (a village's circle is 300 m). With no road that close once the player is within LOCK_METRES of
-- the point, it stays where it is.
M.MAX_SNAP_METRES, M.LOCK_METRES = 200, 400
-- On a job, the HUD counts down the metres and shows the needle once the drop-off point is this close.
M.COUNTDOWN_METRES = 500

function M.compass(current, spot, heading)
  local away = location.distance(current, spot)
  if not away then return nil end
  local bearing = away > 1 and location.bearing(current, spot) or nil
  return {
    distanceMetres = away,
    direction = bearing and location.compassPoint(bearing) or nil,
    letters = bearing and location.compassLetters(bearing) or nil,
    arrow = bearing and location.finite(heading) and (bearing - heading) % 360 or nil,
  }
end

-- The point on the road for a town, from the player's place in the world (x, y on Earth's east-north
-- frame, and their position on Earth) and the game side's nearest road. Returns the point, or false
-- when there is no road close enough, or nil when the roads can't be read.
function M.snap(world, me, geo, town)
  local d, b = location.distance(geo, town), location.bearing(geo, town)
  if not d or not b then return nil end
  local x, y = me.x + math.sin(math.rad(b)) * d, me.y + math.cos(math.rad(b)) * d
  local road = world:road(x, y, me.z)
  if not road or not location.finite(road.metres) then return nil end
  if road.metres > M.MAX_SNAP_METRES then return false end
  local dx, dy = road.x - me.x, road.y - me.y
  local spot = location.destination(geo, (math.deg(math.atan2(dx, dy)) + 360) % 360, math.sqrt(dx * dx + dy * dy))
  return spot and location.valid(spot) and spot or nil
end

function M.attach(c)
  -- A town's pickup point: on the road once settled, else the town's own point.
  function c:pickupSpot(place)
    if not place then return nil end
    local spot = self.pickupSpots and self.pickupSpots[place.id]
    if spot then return spot end
    return { latitude = place.latitude, longitude = place.longitude }
  end

  -- Recognise resolved freight access independently of the geographic town
  -- circle. The rest of the town/garage simulation keeps using that circle.
  function c:freightTownHere(here)
    if not self.townAccessReady or self.mp then return here end
    if here and self:atPickup(here) then return here end
    local town = self.roadsideTown
    if town and self:atPickup(town) then return town end
    return here
  end

  function c:watchTownAccess(sample)
    local tracked = places.get(self.gpsTown or self.gpsPickup)
    local destination = self.load and self.load.destination
    local pending = destination and destination.accessPending
    if pending and (not tracked or tracked.id == destination.id) then
      tracked = places.get(destination.id) or destination
    end
    local active = self.load and self.load.to
    local candidates = places.within(sample, M.SNAP_NEAR_METRES)
    if tracked then table.insert(candidates, 1, tracked) end
    self.roadsideTown = nil
    local nearestAccess, nextTown, nextDistance
    for _, town in ipairs(candidates) do
      local spot = self.pickupSpots[town.id]
      if spot then
        local away = location.distance(sample, spot)
        if away and away <= 180 and (not nearestAccess or away < nearestAccess) then
          self.roadsideTown, nearestAccess = town, away
        end
      elseif town.id ~= active or pending then
        self.pickupSeen[town.id] = self.pickupSeen[town.id] or self.clock
        local d = town == tracked and -1 or location.distance(sample, town) or math.huge
        if self.clock - self.pickupSeen[town.id] >= M.SETTLE_SECONDS and (not nextDistance or d < nextDistance) then
          nextTown, nextDistance = town, d
        end
      end
    end
    if not nextTown then return end
    self.pickupSeen[nextTown.id] = self.clock
    local spot = self.townSite(self.adapter, nextTown)
    if not spot and tracked == nextTown and self.adapter.gpsRoadEndpoint then
      local routed = self.adapter:gpsRoadEndpoint(nextTown)
      if routed then self.townRoadTarget = { id = nextTown.id, point = routed } end
      routed = routed or (self.townRoadTarget and self.townRoadTarget.id == nextTown.id and self.townRoadTarget.point)
      if (location.distance(sample, routed) or math.huge) <= 170 then
        spot = self.townSite(self.adapter, nextTown, routed)
      end
    end
    if not spot then return end
    self.pickupSpots[nextTown.id], self.pickupSeen[nextTown.id] = spot, nil
    local away = location.distance(sample, spot)
    if away and (not nearestAccess or away < nearestAccess) then self.roadsideTown = nextTown end
    self.diag:event('town_freight_access', string.format('%s | %.6f,%.6f | %.0f m from pin',
      nextTown.id, spot.latitude, spot.longitude, location.distance(nextTown, spot) or 0))
    if pending and destination.id == nextTown.id then
      -- A new contract can gain roadside access once. Keep the original
      -- delivery point valid and leave its locked pay and distance alone.
      destination.access, destination.accessPending = location.copy(spot), nil
      self:gpsToJob()
      self.tradeFeedback = 'Roadside freight access found at ' .. destination.name .. '.'
      self:saveNowOrSoon('finding roadside freight access')
    elseif not self.load and not self.pendingFreightTake then
      local label = self.gpsTown == nextTown.id and nextTown.name
        or self.gpsPickup == nextTown.id and nextTown.name .. ' pickup point'
      if label then
        self.roadMeasure = nil
        self.adapter:setDestination(spot, label)
      end
    end
  end

  -- How far the player is from a town's pickup point, and whether they are within RADIUS of it.
  function c:atPickup(place, current)
    current = current or (self.lastSample and self.lastSample.valid and self.lastSample or nil)
    local spot = current and self:pickupSpot(place)
    local away = spot and location.distance(current, spot)
    return away ~= nil and away <= M.RADIUS, away
  end

  -- Why the player is not at a town's pickup point, to take a job ('take') or deliver one, or nil
  -- when they are.
  function c:pickupProblem(place, deliver, spot)
    local away = location.distance(self.lastSample, spot or self:pickupSpot(place))
    local inside = away and away <= M.RADIUS
    if inside then return nil end
    local what = deliver and 'drop-off point' or 'pickup point'
    return 'Drive to the ' .. what .. ' in ' .. place.name .. (away and (', ' .. math.floor(away + 0.5) .. ' m away,') or '')
      .. ' and stop within ' .. M.RADIUS .. ' m of it to ' .. (deliver and 'deliver.' or 'take a job.')
  end

  -- Moves the pickup points of the towns near the player onto their roads. Called every frame; does
  -- its work every CHECK_SECONDS, one town at a time.
  function c:watchPickups()
    if not self.pickupWorld then return end
    if self.pickupCheckAt and self.clock - self.pickupCheckAt < M.CHECK_SECONDS then return end
    self.pickupCheckAt = self.clock
    local sample = self.lastSample
    if self.state ~= 'READY' or not self.arrived or self.hire or self.onFoot or not sample or not sample.valid then return end
    self.pickupSpots = self.pickupSpots or {}
    self.pickupSeen = self.pickupSeen or {}
    -- Existing unsnapshotted deliveries retain the original upstream snapping.
    local legacy = self.load and not self.load.fuelRun and not self.load.destination and not self.load.business
    self.townAccessReady = not self.mp and self.townSite ~= nil and not legacy
    if self.townAccessReady then self:watchTownAccess(sample) end
    self:watchOriginalPickups(sample)
  end

  function c:watchOriginalPickups(sample)
    local spots, seen, towns = self.pickupSpots, self.pickupSeen
    if self.townAccessReady then
      -- Ordinary freight can use more distant roadside access. Fuel keeps the original snap.
      self.fuelPickupSpots = self.fuelPickupSpots or {}
      self.fuelPickupSeen = self.fuelPickupSeen or {}
      spots, seen, towns = self.fuelPickupSpots, self.fuelPickupSeen, {}
      local load = self.load
      local town = places.get(load and load.fuelRun and load.to or self.fuelHubId)
      if town and not (load and load.business) then towns[1] = town end
    else
      towns = places.within(sample, M.SNAP_NEAR_METRES)
    end
    for _, place in ipairs(towns) do
      if not spots[place.id] and (location.distance(sample, place) or math.huge) <= M.SNAP_NEAR_METRES then
        local sawAt = seen[place.id]
        if not sawAt then
          seen[place.id] = self.clock
        elseif self.clock - sawAt >= M.SETTLE_SECONDS then
          local me = self.pickupWorld:where()
          if not me then return end
          local spot = M.snap(self.pickupWorld, me, sample, place)
          if spot == false and (location.distance(sample, place) or math.huge) <= M.LOCK_METRES then
            spot = { latitude = place.latitude, longitude = place.longitude }
          end
          if spot then
            spots[place.id] = { latitude = spot.latitude, longitude = spot.longitude }
            seen[place.id] = nil
            self.diag:event('pickup', string.format('%s %.0f m from the town point', place.id,
              location.distance(place, spot) or 0))
            if self.load and self.load.fuelRun and self.load.to == place.id then self:gpsToJob() end
            if self.gpsDepot == place.id then self:gpsToDepot() end
            if self.townAccessReady then return end
            -- A GPS set to the town follows its point onto the road.
            if self.gpsTown == place.id then
              if self.load and self.load.to == place.id and not self.load.business and not self.load.destination then self:gpsToJob()
              else self:gpsToTown(place.id) end
            end
            if self.gpsPickup == place.id then self:gpsToPickup() end
            return
          end
        end
      end
    end
  end

  -- The current pickup point for the Town page and dash.
  function c:pickupView(place, current)
    local freight = place and place.type == 'business' and not self.mp and self.freight
    if not place or not current or self.load and not freight then return nil end
    local sample = self.lastSample
    local heading = sample and (freight and self.onFoot and sample.cameraHeading or sample.heading) or self.heading
    local spot = freight and (self.onFoot and freight:pickupPoint(place) or freight:accessPoint(place))
      or self:pickupSpot(place)
    local view = M.compass(current, spot, heading)
    if not view then return nil end
    view.name, view.radiusMetres = place.name, M.RADIUS
    view.inZone = view.distanceMetres <= M.RADIUS
    if freight then
      local inZone, metres, door, radius = freight:proximity(place, current, self.onFoot)
      view.inZone, view.door, view.radiusMetres = inZone, door, radius
      view.distanceMetres = metres or view.distanceMetres
    end
    view.distanceMetres = math.floor(view.distanceMetres + 0.5)
    view.gps = self.gpsPickup == place.id or nil
    view.gpsAllowed = self.adapter.setDestination ~= nil and not self.hire
    return view
  end

  function c:jobDropSpot(driving)
    local load = self.load
    if not load or load.drop then return nil end
    local stop = load.destination
    if stop and stop.type == 'business' and self.freight and not self.mp then
      if not driving and self.onFoot then return self.freight:pickupPoint(stop) end
      return self.freight:accessPoint(stop)
    end
    if load.fuelRun then return load.business or self:fuelTownSpot(places.get(load.to)) end
    return stop and (stop.access or stop) or load.business or self:pickupSpot(places.get(load.to))
  end

  -- Delivery compass to the actual stop. Close to it, show straight-line metres and the delivery radius.
  function c:dropPointView(current)
    local load = self.load
    if not load or load.drop or not current then return nil end
    local town = load.destination or places.get(load.to)
    local spot = self:jobDropSpot()
    local sample = self.lastSample
    local heading = sample and (self.onFoot and sample.cameraHeading or sample.heading or sample.cameraHeading) or self.heading
    local view = M.compass(current, spot, heading)
    if not view then return nil end
    view.name = load.business and load.business.name or town.name .. (town.type == 'business' and '' or ' drop-off point')
    if town.type == 'business' and self.freight and not self.mp then
      local inZone, metres, placed, radius = self.freight:proximity(town, current, self.onFoot, nil, true)
      view.door, view.inZone, view.radiusMetres = placed, inZone, radius
      if metres then view.distanceMetres = metres end
    else
      view.radiusMetres = load.business and business.radius(load.business) or town.type == 'business' and business.RADIUS or M.RADIUS
      view.inZone = view.distanceMetres <= view.radiusMetres
    end
    view.near = view.distanceMetres <= ((load.business or town.type == 'business') and math.max(business.COUNTDOWN_METRES, 2 * view.radiusMetres) or M.COUNTDOWN_METRES)
    view.distanceMetres = math.floor(view.distanceMetres + 0.5)
    return view
  end

  -- Guide the driver to the active board's access point.
  function c:gpsToPickup()
    local place = self:boardOrigin(self:freightTownHere(self:here()), self.lastSample)
    if not place or not self.adapter.setDestination or self.hire then
      self.gpsFeedback = 'The GPS cannot be set right now.'
      return false
    end
    local name = place.name .. ' pickup point'
    local spot = place.type == 'business' and self.freight:accessPoint(place) or self:pickupSpot(place)
    local ok, why = self.adapter:setDestination(spot, name)
    self.diag:event('gps', ok and ('pickup:' .. place.id) or tostring(why), ok and 'I' or 'W')
    self.gpsTown, self.gpsContract, self.gpsDepot, self.gpsRun = nil, nil, nil, nil
    self.gpsPickup = ok and place.id or nil
    self.vipGpsId = nil
    self.gpsFeedback = ok and ('The GPS is set to the ' .. name .. '.') or 'Could not set the GPS.'
    return ok == true
  end
end

return M
