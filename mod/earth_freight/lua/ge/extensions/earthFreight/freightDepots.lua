-- Business discovery and nearby freight doors and signs.
local location = require('earthFreight/location')
local places = require('earthFreight/places')
local pickups = require('earthFreight/pickups')
local jobs = require('earthFreight/jobs')
local M = {}
local SEARCH_RADIUS, DOOR_RANGE = 3000, 500
local SCENE_RANGE, SCENE_MARGIN, SCAN_SECONDS, WORK_SECONDS = 180, 45, 1, 0.25
local RETRY_SECONDS, MAX_PER_TOWN = 20, 3
local DOOR_RETRY_SECONDS, DOOR_TIMEOUT = 5, 15
M.WALK_RADIUS = 3
M.VEHICLE_RADIUS = pickups.RADIUS

local function clean(row)
  if type(row) ~= 'table' or type(row.id) ~= 'string' or type(row.name) ~= 'string'
      or row.name == '' or row.open == 'permanently_closed' or row.open == 'temporarily_closed' then return nil end
  local key = row.id:lower():gsub('-', '')
  return places.business(key, row.name, row.lat, row.lon, row.category)
end

function M.new(adapter, scene, report, catalog, townPickup)
  local d = { towns = {}, revision = 0 }
  local query, retryAt, release, scanAt, workAt, doorClock
  local markers, request = {}, nil
  local catalogCache, localTown, localDepots, commercial = {}, nil, {}, {}

  local function remove(object)
    if object then pcall(function() object:delete() end) end
  end

  local function clearScene()
    for _, marker in pairs(markers) do
      remove(marker.door)
      remove(marker.sign)
    end
    markers, request, scanAt, workAt = {}, nil, nil, nil
  end

  function d:clear()
    clearScene()
    if release then release(); release = nil end
    query, retryAt = nil, nil
    self.towns = {}
    catalogCache, localTown, localDepots, commercial = {}, nil, {}, {}
  end

  function d:catalogNearby(point, distance)
    if not catalog or not location.valid(point) then return {} end
    local key = distance or 'any'
    local band = key == 'scene' and { 0, SCENE_RANGE * places.ROAD_FACTOR / 1000 }
      or key == 'local' and { 0, DOOR_RANGE * places.ROAD_FACTOR / 1000 }
      or key == 'approach' and { 0, SEARCH_RADIUS * places.ROAD_FACTOR / 1000 }
      or jobs.FILTERS[key] or { 0, jobs.LONG_KM }
    local cached = catalogCache[key]
    if cached and cached.point.latitude == point.latitude and cached.point.longitude == point.longitude then return cached.rows end
    local limit = key == 'local' and 3 or 6
    if key == 'scene' then limit = nil end
    local rows = catalog:within(point, band[1], band[2], limit)
    catalogCache[key] = { point = location.copy(point), rows = rows }
    return rows
  end

  function d:nearby(current, distance)
    local found = {}
    for _, row in ipairs(self:catalogNearby(current, distance)) do found[#found + 1] = row.place end
    for _, depots in pairs(self.towns) do
      for _, depot in ipairs(depots) do found[#found + 1] = depot end
    end
    return found
  end

  function d:depots(townId)
    local found = self.towns[townId]
    if localTown ~= townId or #localDepots == 0 then return found end
    if not found or #found == 0 then return localDepots end
    local out, seen = {}, {}
    for _, source in ipairs({ localDepots, found }) do
      for _, depot in ipairs(source) do
        if not seen[depot.id] then
          seen[depot.id] = true
          out[#out + 1] = depot
        end
      end
    end
    return out
  end

  function d:nearestTown(current)
    if not location.valid(current) then return nil end
    local nearest
    for _, town in ipairs(places.within(current, SEARCH_RADIUS)) do
      local metres = location.distance(current, town)
      if metres and metres <= SEARCH_RADIUS and (not nearest or metres < nearest.metres
          or metres == nearest.metres and town.id < nearest.town.id) then nearest = { town = town, metres = metres } end
    end
    return nearest and nearest.town
  end

  function d:proximity(stop, current, onFoot, live)
    local marker = markers[stop.id]
    local hit = marker and marker.hit
    local metres, radius
    if onFoot and hit then
      local pose = live or adapter.entrancePose and adapter:entrancePose()
      if not pose then
        local _, _, frame = adapter:entranceFrame(stop)
        pose = frame
      end
      if pose and math.abs(hit.pos.z - pose.z) <= M.WALK_RADIUS then
        metres = math.sqrt((hit.pos.x - pose.x)^2 + (hit.pos.y - pose.y)^2)
      end
      radius = M.WALK_RADIUS
    else
      metres, radius = location.distance(current, stop), M.VEHICLE_RADIUS
    end
    return (not onFoot or hit ~= nil) and metres ~= nil and metres <= radius, metres, hit ~= nil, radius
  end

  function d:terminal(current, origins, onFoot)
    local best, nearest, stop
    local live = onFoot and adapter.entrancePose and adapter:entrancePose()
    for _, depot in ipairs(origins) do
      local near, metres, door = self:proximity(depot, current, onFoot, live)
      if near and (not best or metres < nearest or metres == nearest and depot.id < best.id) then
        best = { id = depot.id, name = depot.name, door = door, near = true }
        nearest, stop = metres, depot
      end
    end
    return best, stop
  end

  function d:pickupPoint(stop)
    local marker = markers[stop.id]
    local point = marker and marker.doorPoint
    return point or stop, point
  end

  function d:accessPoint(stop)
    local marker = markers[stop.id]
    local point = marker and marker.access
    return point or stop, point
  end

  function d:compass(current, heading)
    if not current or (next(self.towns) == nil and not localTown and not catalog) then return nil end
    local best, seen = nil, {}
    -- Discovery covers 3 km around each town, so any pickup within 3 km is linked to a town within 6 km.
    for _, town in ipairs(places.within(current, 2 * SEARCH_RADIUS)) do
      for _, depot in ipairs(self:depots(town.id) or {}) do
        seen[depot.id] = true
        local point, door = self:pickupPoint(depot)
        local view = pickups.compass(current, point, heading)
        if view and view.distanceMetres <= SEARCH_RADIUS and (not best or view.distanceMetres < best.distanceMetres
            or view.distanceMetres == best.distanceMetres and depot.id < best.id) then
          view.id, view.town, view.name, view.door = depot.id, town.id, depot.name, door ~= nil
          best = view
        end
      end
    end
    for _, row in ipairs(self:catalogNearby(current, 'approach')) do
      if not seen[row.place.id] then
        local point, door = self:pickupPoint(row.place)
        local view = pickups.compass(current, point, heading)
        if view and (not best or view.distanceMetres < best.distanceMetres) then
          view.id, view.name, view.catalog, view.door = row.place.id, row.place.name, true, door ~= nil
          best = view
        end
      end
    end
    return best
  end

  function d:origins(townId)
    local out, seen = {}, {}
    for _, stop in ipairs(self:depots(townId) or localDepots) do
      out[#out + 1], seen[stop.id] = stop, true
    end
    for id, marker in pairs(markers) do
      if not seen[id] and marker.stop.type == 'business' then out[#out + 1] = marker.stop end
    end
    return out
  end

  function d:hasLocations()
    return catalog ~= nil or next(self.towns) ~= nil
  end

  function d:context(stop)
    if stop.type ~= 'business' or stop.boost then return stop end
    places.ensure(stop)
    local nearest = places.nearest(stop, 1)[1]
    local region = nearest and nearest.metres <= jobs.LONG_KM * 1000 and nearest.place
    stop.region, stop.boost = region and region.region or nil, places.boost(region)
    return stop
  end

  function d:candidates(origin, band)
    local found, seen = {}, {}
    local function eligible(stop, metres) return jobs.freightDistanceAllowed(origin, stop, metres) end
    local function add(stop, metres, rank)
      if stop.id == origin.id or seen[stop.id] or metres <= band[1] * 1000 or metres > band[2] * 1000
          or not eligible(stop, metres) then return end
      seen[stop.id] = true
      found[#found + 1] = { place = stop, km = metres / 1000, rank = rank }
    end
    for _, row in ipairs(catalog and catalog:within(origin, band[1], band[2], jobs.FREIGHT_LIMIT,
        origin.id, places.businessRank, eligible) or {}) do
      add(row.place, row.metres, row.rank)
    end
    for _, depots in pairs(self.towns) do
      for _, stop in ipairs(depots) do
        add(stop, places.roadEstimate(origin, stop), places.businessRank(stop))
      end
    end
    if #found < jobs.FREIGHT_TARGET then
      for _, row in ipairs(places.nearby(origin, band, jobs.FREIGHT_TARGET - #found, origin.id, nil, eligible)) do
        add(row.place, row.metres, 5)
      end
    end
    table.sort(found, function(a, b)
      if a.rank ~= b.rank then return a.rank < b.rank end
      if a.km ~= b.km then return a.km < b.km end
      return a.place.id < b.place.id
    end)
    for i = #found, jobs.FREIGHT_LIMIT + 1, -1 do found[i] = nil end
    for _, row in ipairs(found) do self:context(row.place) end
    return found
  end

  local function remember(ticket, rows, source)
    query = nil
    d.towns[ticket.town] = rows
    d.revision = d.revision + 1
    report('freight_businesses', ticket.town .. ': ' .. #rows .. (source and (' (' .. source .. ')') or ''))
  end

  local function pickupRows(result)
    local seen, rows = {}, {}
    for _, row in ipairs(type(result.places) == 'table' and result.places or {}) do
      local depot = clean(row)
      if depot and not seen[depot.id] then
        seen[depot.id] = true
        rows[#rows + 1] = depot
      end
      if #rows >= MAX_PER_TOWN then break end
    end
    return rows
  end

  local commercialRadii = { 3000, 10000, 25000 }
  local function seekCommercial(ticket, town, stage)
    local radius = commercialRadii[stage]
    if not radius or not adapter.findCommercialFreight then
      remember(ticket, {}, 'commercial fallback')
      return
    end
    local sent = adapter:findCommercialFreight(town, function(result)
      if query ~= ticket or type(result) ~= 'table' or result.pending then return end
      local rows = not result.error and pickupRows(result) or {}
      if #rows == 0 then
        if not result.complete then ticket.incomplete = true end
        if stage < #commercialRadii then seekCommercial(ticket, town, stage + 1)
        elseif ticket.incomplete then query = nil
        else remember(ticket, {}, 'commercial fallback') end
        return
      end
      for _, depot in ipairs(rows) do commercial[depot.id] = depot end
      remember(ticket, rows, 'commercial fallback')
    end, radius)
    if not sent and query == ticket then
      if stage == 1 then query = nil
      elseif ticket.incomplete then query = nil
      else remember(ticket, {}, 'commercial fallback') end
    end
  end

  function d:discover(current, town, clock)
    town = town or self:nearestTown(current)
    local rows = self:catalogNearby(current, 'local')
    local closeCommercial = {}
    if #rows == 0 then
      for _, depot in pairs(commercial) do
        local metres = location.distance(current, depot)
        if metres and metres <= DOOR_RANGE then closeCommercial[#closeCommercial + 1] = depot end
      end
    end
    localTown, localDepots = town and town.id, {}
    for _, row in ipairs(rows) do localDepots[#localDepots + 1] = row.place end
    for _, depot in ipairs(closeCommercial) do localDepots[#localDepots + 1] = depot end
    if query and (not town or query.town ~= town.id or clock >= query.untilAt) then query = nil end
    if town and adapter.findFreightDepots and (#rows == 0 and #self:catalogNearby(current, 'approach') == 0)
        and location.distance(current, town) <= SEARCH_RADIUS
        and not query and not self.towns[town.id] and (not retryAt or clock >= retryAt) then
      local ticket = { town = town.id, untilAt = clock + 130 }
      query, retryAt = ticket, clock + RETRY_SECONDS
      local sent = adapter:findFreightDepots(town, function(result)
        if query ~= ticket or type(result) ~= 'table' or result.pending then return end
        if result.error or result.truncated or not result.complete then query = nil; return end
        local rows = pickupRows(result)
        if #rows > 0 then remember(ticket, rows)
        else seekCommercial(ticket, town, 1) end
      end)
      if not sent and query == ticket then query = nil end
    end
  end

  local function doorFailure(marker, reason)
    if marker.failure ~= reason and doorClock >= (marker.logAt or 0) then
      report('freight_door_unavailable', marker.stop.name .. ': ' .. tostring(reason))
      marker.failure, marker.logAt = reason, doorClock + RETRY_SECONDS
    end
    marker.retry = doorClock + DOOR_RETRY_SECONDS
  end

  local function placeDoor(marker, buildings)
    local ok, hit, reason = pcall(scene.resolve, adapter, marker.stop, buildings)
    if ok and hit then
      local spawned, object = pcall(scene.spawn, hit)
      if spawned and object then
        marker.hit, marker.door = hit, object
        marker.doorPoint = adapter.entranceGeo and adapter:entranceGeo(hit.pos)
        marker.signRetry = nil
        report('freight_door', marker.stop.name)
        return
      end
      reason = 'door prop could not be placed'
    end
    doorFailure(marker, ok and (reason or 'no suitable entrance') or hit)
  end

  function d:update(current, town, clock, load, selected)
    doorClock = clock
    if not current then
      clearScene()
      query, localTown, localDepots = nil, nil, {}
      return
    end
    if clock >= (scanAt or 0) then
      scanAt = clock + SCAN_SECONDS
      self:discover(current, town, clock)
      local function include(stop, radius, priority)
        if not stop then return end
        local business = stop.type == 'business'
        if not business and not townPickup then return end
        local point = stop
        if not business then
          local pickup = townPickup(stop)
          point = { id = stop.id, name = stop.name, latitude = pickup.latitude, longitude = pickup.longitude }
        end
        local metres = location.distance(current, point)
        if metres <= radius then
          local marker = markers[stop.id] or { stop = stop }
          if marker.point and (marker.point.latitude ~= point.latitude or marker.point.longitude ~= point.longitude) then
            marker.signMoved, marker.signRetry = true, nil
          end
          marker.point = point
          marker.metres, marker.priority, marker.keep = metres, math.min(priority, marker.priority or priority), true
          markers[stop.id] = marker
        end
      end
      for _, marker in pairs(markers) do marker.keep, marker.priority = nil, nil end
      for _, row in ipairs(self:catalogNearby(current, 'scene')) do include(row.place, SCENE_RANGE, 3) end
      for _, stops in pairs(self.towns) do
        for _, stop in ipairs(stops) do include(stop, SCENE_RANGE, 3) end
      end
      if townPickup then
        -- A town point can be snapped up to 200 m from its geographic pin.
        for _, stop in ipairs(places.within(current, SCENE_RANGE + pickups.MAX_SNAP_METRES)) do
          include(stop, SCENE_RANGE, 3)
        end
      end
      include(selected, DOOR_RANGE, 2)
      include(load and (load.origin or places.get(load.from)), DOOR_RANGE, 2)
      if load and not load.drop and not load.business then
        include(load.destination or places.get(load.to), DOOR_RANGE, 1)
      end
      for id, marker in pairs(markers) do
        if not marker.keep then
          marker.metres = location.distance(current, marker.point)
          marker.priority = 3
          if marker.metres > SCENE_RANGE + SCENE_MARGIN then
            if request and request.marker == marker then request = nil end
            remove(marker.door)
            remove(marker.sign)
            markers[id] = nil
          end
        end
      end
    end

    if request and clock >= request.untilAt then
      doorFailure(request.marker, 'building lookup timed out')
      request = nil
    end
    if clock < (workAt or 0) or next(markers) == nil then return end
    workAt = clock + WORK_SECONDS
    if not release and adapter.watchEntranceFrame then release = adapter:watchEntranceFrame(clearScene) end
    if not release then return end
    local function before(a, b)
      return not b or a.priority < b.priority or a.priority == b.priority and
        (a.metres < b.metres or a.metres == b.metres and a.stop.id < b.stop.id)
    end
    local sign, door
    for _, marker in pairs(markers) do
      if marker.keep then
        if scene.signSite and clock >= (marker.signRetry or 0)
            and (not marker.sign or marker.signMoved or marker.hit and not marker.signAtDoor) and before(marker, sign) then sign = marker end
        if not request and marker.stop.type == 'business' and scene.resolve and scene.spawn and not marker.door
            and clock >= (marker.retry or 0) and before(marker, door) then door = marker end
      end
    end
    if sign then
      sign.signRetry = clock + DOOR_RETRY_SECONDS
      local site = scene.signSite(adapter, sign.point, sign.hit)
      if site then
        sign.sign = scene.showSign(site, sign.sign)
        if sign.sign then
          sign.signAtDoor, sign.signMoved = sign.hit ~= nil, nil
          sign.access = site.access and adapter.entranceGeo and adapter:entranceGeo(site.access)
        end
      end
    end
    if not door or not adapter:entranceFrame(door.stop) then return end
    if door.buildings then placeDoor(door, door.buildings); return end
    if not adapter.freightFootprints then return end
    local ticket = { marker = door, untilAt = clock + DOOR_TIMEOUT }
    request = ticket
    local sent = adapter:freightFootprints(door.stop, function(result)
      if request ~= ticket or type(result) ~= 'table' or result.pending then return end
      request = nil
      if result.error or result.truncated or not result.complete then
        doorFailure(door, result.error or 'building outlines incomplete')
        return
      end
      local buildings = result.buildings or {}
      if #buildings > 0 then door.buildings = buildings end
      placeDoor(door, buildings)
    end)
    if not sent and request == ticket then
      request = nil
      doorFailure(door, 'building lookup unavailable')
    end
  end
  return d
end

return M
