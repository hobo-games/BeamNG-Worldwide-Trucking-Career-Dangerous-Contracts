-- Business discovery and the local physical pickup marker.
local location = require('earthFreight/location')
local places = require('earthFreight/places')
local pickups = require('earthFreight/pickups')
local jobs = require('earthFreight/jobs')
local M = {}
local SEARCH_RADIUS, DOOR_RANGE = 3000, 500
local RETRY_SECONDS, MAX_PER_TOWN = 20, 3
local DOOR_RETRY_SECONDS, DOOR_TIMEOUT = 5, 15
M.INTERACT_RADIUS, M.WALK_RADIUS = 18, 3
M.VEHICLE_RADIUS = pickups.RADIUS

local function clean(row)
  if type(row) ~= 'table' or type(row.id) ~= 'string' or type(row.name) ~= 'string'
      or row.name == '' or row.open == 'permanently_closed' or row.open == 'temporarily_closed' then return nil end
  local key = row.id:lower():gsub('-', '')
  return places.business(key, row.name, row.lat, row.lon, row.category)
end

function M.new(adapter, scene, report, catalog)
  local d = { towns = {}, revision = 0 }
  local query, marker, retryAt, release, lastFailure, doorClock
  local catalogCache, localTown, localDepots, commercial = {}, nil, {}, {}

  local function clearDoor()
    if marker and marker.object then pcall(function() marker.object:delete() end) end
    marker = nil
  end

  function d:clear()
    clearDoor()
    if release then release(); release = nil end
    query, retryAt, lastFailure = nil, nil, nil
    self.towns = {}
    catalogCache, localTown, localDepots, commercial = {}, nil, {}, {}
  end

  function d:catalogNearby(point, distance)
    if not catalog or not location.valid(point) then return {} end
    local key = distance or 'any'
    local band = key == 'local' and { 0, DOOR_RANGE * places.ROAD_FACTOR / 1000 }
      or key == 'approach' and { 0, SEARCH_RADIUS * places.ROAD_FACTOR / 1000 }
      or jobs.FILTERS[key] or { 0, jobs.LONG_KM }
    local cached = catalogCache[key]
    if cached and cached.point.latitude == point.latitude and cached.point.longitude == point.longitude then return cached.rows end
    local rows = catalog:within(point, band[1], band[2], key == 'local' and 3 or 6)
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

  function d:distance(depot, current)
    if marker and marker.depot.id == depot.id and marker.hit then
      local _, _, pose = adapter:entranceFrame(depot)
      if pose then
        local p = marker.hit.pos
        return math.sqrt((p.x - pose.x)^2 + (p.y - pose.y)^2 + (p.z - pose.z)^2), true
      end
      local point, resolved = self:pickupPoint(depot)
      return resolved and location.distance(current, point) or nil, true
    end
    return location.distance(current, depot), false
  end

  function d:proximity(depot, current)
    local metres, door = self:distance(depot, current)
    local radius = door and M.WALK_RADIUS or M.VEHICLE_RADIUS
    return metres ~= nil and metres <= radius, metres, door, radius
  end

  function d:terminal(current, origins, onFoot)
    local best, nearest
    for _, depot in ipairs(origins) do
      local _, metres, door, radius = self:proximity(depot, current)
      local near = metres ~= nil and metres <= (door and not onFoot and M.INTERACT_RADIUS or radius)
      if metres and (door or not onFoot) and (not best or near and not best.near
          or near == best.near and (metres < nearest or metres == nearest and depot.id < best.id)) then
        local pending = marker and marker.depot.id == depot.id and marker.pending
        best = { id = depot.id, door = door, pending = pending, near = near }
        nearest = metres
      end
    end
    return best
  end

  function d:pickupPoint(depot)
    if marker and marker.hit and marker.depot.id == depot.id and adapter.entranceGeo then
      local point = adapter:entranceGeo(marker.hit.pos)
      if point then return point, marker.hit end
    end
    return depot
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
    local origins = (townId and self:depots(townId)) or localDepots
    local extra = marker and marker.hit and marker.depot
    if not extra then return origins end
    for _, stop in ipairs(origins) do if stop.id == extra.id then return origins end end
    local out = { extra }
    for _, stop in ipairs(origins) do out[#out + 1] = stop end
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

  function d:update(current, town, clock, load, selected)
    doorClock = clock
    if not current then
      clearDoor()
      query = nil
      localTown, localDepots = nil, {}
      return
    end
    if load then
      query = nil
    else
      self:discover(current, town, clock)
    end

    local destination = load and load.destination
    local target, near
    if destination and destination.type == 'business' then
      near = location.distance(current, destination)
      if near and near <= DOOR_RANGE then target = destination end
    end
    -- Keep the existing door while nearby, including immediately after unloading. A different
    -- business at the player's current stop may take over when they move away from this door.
    local markerMetres = marker and location.distance(current, marker.depot)
    if not target and markerMetres and markerMetres <= DOOR_RANGE then target, near = marker.depot, markerMetres end
    if not load then
      for _, depot in ipairs(self:origins(localTown)) do
        local metres = location.distance(current, depot)
        if metres and metres <= DOOR_RANGE and (not target or metres < near and
            (not marker or not marker.hit or metres <= M.VEHICLE_RADIUS and markerMetres > M.VEHICLE_RADIUS)) then
          target, near = depot, metres
        end
      end
      local selectedMetres = selected and location.distance(current, selected)
      if selectedMetres and selectedMetres <= DOOR_RANGE and (not target or selectedMetres <= M.VEHICLE_RADIUS) then
        target = selected
      end
    end
    self:updateDoor(target, clock)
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

  local function doorFailure(stop, reason)
    local detail = stop.name .. ': ' .. tostring(reason)
    if not lastFailure or lastFailure.id ~= stop.id
        or (lastFailure.detail ~= detail and doorClock - lastFailure.at >= RETRY_SECONDS) then
      report('freight_door_unavailable', detail)
      lastFailure = { id = stop.id, detail = detail, at = doorClock }
    end
  end

  function d:updateDoor(target, clock)
    if marker and (not target or marker.depot.id ~= target.id) then clearDoor() end
    if marker and not marker.hit and clock >= marker.untilAt then
      if marker.pending then doorFailure(marker.depot, 'building lookup timed out') end
      clearDoor()
    end
    if marker or not target or not adapter.freightFootprints or not adapter.watchEntranceFrame
        or not adapter:entranceFrame(target) then return end
    if not release then release = adapter:watchEntranceFrame(clearDoor) end
    if not release then return end
    local ticket = { depot = target, untilAt = clock + DOOR_TIMEOUT, pending = true }
    marker = ticket
    local sent = adapter:freightFootprints(target, function(result)
      if marker ~= ticket or type(result) ~= 'table' or result.pending then return end
      ticket.untilAt, ticket.pending = doorClock + DOOR_RETRY_SECONDS, false
      if result.error or result.truncated or not result.complete then
        doorFailure(target, result.error or 'building outlines incomplete')
        return
      end
      local ok, hit, reason = pcall(scene.resolve, adapter, target, result.buildings or {})
      if ok and hit then
        local spawned, object = pcall(scene.spawn, hit)
        if spawned and object then
          ticket.hit, ticket.object = hit, object
          lastFailure = nil
          report('freight_door', target.name)
          return
        end
        reason = 'door prop could not be placed'
      end
      doorFailure(target, ok and (reason or 'no suitable entrance') or hit)
    end)
    if not sent and ticket.pending then
      ticket.untilAt, ticket.pending = clock + DOOR_RETRY_SECONDS, false
      doorFailure(target, 'building lookup unavailable')
    end
  end
  return d
end

return M
