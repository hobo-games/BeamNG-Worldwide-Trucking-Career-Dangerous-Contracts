-- Overture supplies pickup businesses. GeoNames towns still own the boards and job progression.
local location = require('earthFreight/location')
local places = require('earthFreight/places')
local goods = require('earthFreight/goods')
local pickups = require('earthFreight/pickups')
local business = require('earthFreight/business')
local jobs = require('earthFreight/jobs')
local M = {}
local SEARCH_RADIUS, DOOR_RANGE = 3000, 500
local RETRY_SECONDS, MAX_PER_TOWN = 20, 3
M.INTERACT_RADIUS, M.WALK_RADIUS = 18, 3

local function clean(row)
  if type(row) ~= 'table' or type(row.id) ~= 'string' or type(row.name) ~= 'string'
      or row.name == '' or row.open == 'permanently_closed' or row.open == 'temporarily_closed' then return nil end
  local key = row.id:lower():gsub('-', '')
  return places.business(key, row.name, row.lat, row.lon, row.category)
end

-- Append offers with a stable id, including the original destination so a stale HUD click cannot take a different job.
function M.addOffers(board, depots, destination)
  local parcels = {}
  for _, job in ipairs(board) do
    if not job.drop and not job.contract and not job.long and goods.get(job.good).kind == 'parcel' then
      parcels[#parcels + 1] = job
    end
  end
  for _, depot in ipairs(depots) do
    for _, parcel in ipairs(parcels) do
      local offer = {}
      for k, v in pairs(parcel) do offer[k] = v end
      offer.id, offer.depot = 'depot_' .. depot.id .. '_' .. parcel.id, depot
      local route = destination and destination(depot, parcel)
      if route then
        offer.to, offer.km, offer.destinationBusiness = route.town, route.km, route.stop
        offer.id = offer.id .. '_' .. route.id
        offer.outside = nil
      end
      board[#board + 1] = offer
    end
  end
  return board
end

local deliveryKinds = {
  freight_and_cargo_service = 'depot', motor_freight_trucking = 'depot', freight_forwarding_agency = 'depot',
  b2b_transportation_and_storage_service = 'depot', distribution_service = 'depot', railroad_freight = 'depot', warehouse = 'warehouse',
  manufacturer = 'factory', industrial_facility_or_service = 'factory', building_supply_store = 'builders',
  hardware_home_and_garden_store = 'hardware', car_parts_and_accessories = 'car_parts',
}
local freightKinds = { depot = true, warehouse = true, factory = true }

local function deliveryKind(depot)
  local worship = type(depot.category) == 'string' and depot.category:match('place_of_worship$')
  return deliveryKinds[depot.category] or (worship and 'worship' or 'business')
end

local function preferredDestination(depot)
  return freightKinds[deliveryKind(depot)]
end

function M.new(adapter, scene, report, catalog)
  local d = { towns = {}, deliveries = {} }
  local query, marker, retryAt, release, lastFailure
  local catalogCache, routeCache, localTown, localDepots, commercial = {}, {}, nil, {}, {}
  local routeCount = 0

  local function clearDoor()
    if marker and marker.object then pcall(function() marker.object:delete() end) end
    marker = nil
  end

  function d:clear()
    clearDoor()
    if release then release(); release = nil end
    query, retryAt, lastFailure = nil, nil, nil
    self.towns, self.deliveries = {}, {}
    catalogCache, routeCache, localTown, localDepots, commercial = {}, {}, nil, {}, {}
    routeCount = 0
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

  function d:destination(depot, parcel, distance)
    local key = depot.id .. ':' .. (distance or 'any')
    local candidates = routeCache[key]
    if not candidates then
      if routeCount >= 64 then routeCache, routeCount = {}, 0 end
      local band = jobs.FILTERS[distance] or { 0, jobs.LONG_HAUL[2] }
      local rows = catalog and catalog:within(depot, band[1], band[2], 2, depot.id, preferredDestination) or {}
      if catalog and #rows == 0 then rows = catalog:within(depot, band[1], band[2], 2, depot.id) end
      local seen = { [depot.id] = true }
      candidates = {}
      local function add(stop, metres, kind)
        if seen[stop.id] then return end
        seen[stop.id] = true
        candidates[#candidates + 1] = { depot = stop, metres = metres, kind = kind, priority = freightKinds[kind] and 1 or 2 }
      end
      for _, row in ipairs(rows) do add(row.place, row.metres, deliveryKind(row.place)) end
      for _, townRows in pairs(self.towns) do
        for _, stop in ipairs(townRows) do
          local metres = places.roadEstimate(depot, stop)
          if metres > band[1] * 1000 and metres <= band[2] * 1000 then
            add(stop, metres, deliveryKind(stop))
          end
        end
      end
      table.sort(candidates, function(a, b)
        if a.priority ~= b.priority then return a.priority < b.priority end
        if a.metres ~= b.metres then return a.metres < b.metres end
        return a.depot.id < b.depot.id
      end)
      routeCache[key] = { candidates[1], candidates[2] }
      routeCount = routeCount + 1
    end
    local first, second = candidates[1], candidates[2]
    local row = parcel.good == 'bricks' and second and second.priority == first.priority and second or first
    if not row then return nil end
    if row.route == nil then
      places.ensure(row.depot)
      local anchor = places.nearest(row.depot, 1)[1]
      local stop = business.clean({ name = row.depot.name, kind = row.kind,
        latitude = row.depot.latitude, longitude = row.depot.longitude })
      row.route = anchor and stop and { town = anchor.place.id, km = row.metres / 1000, stop = stop, id = row.depot.id } or false
    end
    return row.route or nil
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

  function d:boardTown(current)
    if localTown then
      for _, depot in ipairs(localDepots) do
        local metres = location.distance(current, depot)
        if metres and metres <= DOOR_RANGE then return places.get(localTown) end
      end
    end
    if next(self.towns) == nil then return nil end
    local town = self:nearestTown(current)
    for _, depot in ipairs(town and self.towns[town.id] or {}) do
      if location.distance(current, depot) <= DOOR_RANGE then return town end
    end
  end

  function d:distance(depot, current)
    if marker and marker.depot.id == depot.id and marker.hit then
      local _, _, pose = adapter:entranceFrame(depot)
      if pose then
        local p = marker.hit.pos
        return math.sqrt((p.x - pose.x)^2 + (p.y - pose.y)^2 + (p.z - pose.z)^2), true
      end
    end
    return location.distance(current, depot), false
  end

  function d:pickup(depot, current)
    local metres, door = self:distance(depot, current)
    local pending = marker and marker.depot.id == depot.id and marker.pending
    return not pending and metres ~= nil and metres <= (door and M.INTERACT_RADIUS or pickups.RADIUS), metres, door, pending
  end

  function d:terminal(current, townId, onFoot)
    local best, nearest
    for _, depot in ipairs(self:depots(townId) or {}) do
      local _, metres, door, pending = self:pickup(depot, current)
      local radius = door and (onFoot and M.WALK_RADIUS or M.INTERACT_RADIUS) or pickups.RADIUS
      local near = metres and metres <= radius
      if metres and (door or not onFoot) and (not best or near and not best.near
          or near == best.near and (metres < nearest or metres == nearest and depot.id < best.id)) then
        best = { id = depot.id, name = depot.name, door = door, pending = pending, near = near }
        nearest = metres
      end
    end
    return best
  end

  function d:pickupPoint(depot)
    if marker and marker.hit and marker.depot.id == depot.id and adapter.entranceGeo then
      local point = adapter:entranceGeo(marker.hit.pos)
      if point then return point, true end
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
          view.id, view.town, view.name, view.door = depot.id, town.id, depot.name, door
          best = view
        end
      end
    end
    for _, row in ipairs(self:catalogNearby(current, 'approach')) do
      if not seen[row.place.id] then
        local view = pickups.compass(current, row.place, heading)
        if view and (not best or view.distanceMetres < best.distanceMetres) then
          view.id, view.name, view.catalog = row.place.id, row.place.name, true
          best = view
        end
      end
    end
    return best
  end

  function d:delivery(job)
    if job.destinationBusiness then return job.destinationBusiness, 'business' end
    if job.depot.catalog then return nil, 'town' end
    local request = self.deliveries[job.to]
    if not request or request.pending then return nil, 'pending' end
    local town = places.get(job.to)
    local best, priority
    for _, depot in ipairs(request.rows or {}) do
      if depot.id ~= job.depot.id and location.distance(town, depot) <= SEARCH_RADIUS then
        local kind = deliveryKind(depot)
        local rank = freightKinds[kind] and 1 or 2
        if not priority or rank < priority then
          local candidate = business.clean({ name = depot.name, kind = kind,
            latitude = depot.latitude, longitude = depot.longitude }, town)
          if candidate then best, priority = candidate, rank end
        end
      end
    end
    if best then return best, 'business' end
    return nil, request.failed and 'unavailable' or 'town'
  end

  function d:checkDeliveries(board, clock)
    for _, job in ipairs(board) do
      if job.depot and not job.depot.catalog and not job.destinationBusiness then
        local town, request = places.get(job.to), self.deliveries[job.to]
        if request and request.pending and clock >= request.untilAt then
          request.pending, request.failed = false, true
        end
        if not request then
          local ticket = { pending = true, untilAt = clock + 130 }
          self.deliveries[job.to] = ticket
          local sent = adapter:findFreightDepots(town, function(result)
            if self.deliveries[town.id] ~= ticket or not ticket.pending or type(result) ~= 'table' or result.pending then return end
            ticket.pending, ticket.rows = false, {}
            ticket.failed = result.error or result.truncated or not result.complete
            for _, row in ipairs(result.places or {}) do
              local depot = clean(row)
              if depot then ticket.rows[#ticket.rows + 1] = depot end
            end
          end, true)
          if not sent then ticket.pending, ticket.failed = false, true end
        end
      end
    end
  end

  local function remember(ticket, rows, source)
    query = nil
    d.towns[ticket.town] = rows
    if #rows > 0 then routeCache, routeCount = {}, 0 end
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

  function d:update(current, town, clock, hauling)
    if hauling then
      -- Keep the placed pickup door while its surroundings are in use. Earth events clear it
      -- immediately when the world frame changes, even if there is no fresh player position yet.
      query = nil
      local away = marker and current and location.distance(current, marker.depot)
      if marker and (not marker.hit or (away and away > DOOR_RANGE)) then clearDoor() end
      return
    end
    if not current then
      clearDoor()
      query = nil
      localTown, localDepots = nil, {}
      return
    end
    town = town or self:nearestTown(current)
    local rows = self:catalogNearby(current, 'local')
    local closeCommercial = {}
    if #rows == 0 then
      for _, depot in pairs(commercial) do
        local metres = location.distance(current, depot)
        if metres and metres <= DOOR_RANGE then closeCommercial[#closeCommercial + 1] = depot end
      end
    end
    if (#rows > 0 or #closeCommercial > 0) and not town then
      local nearest = places.nearest(current, 1)[1]
      town = nearest and nearest.place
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

    local target, near = nil, DOOR_RANGE
    for _, depot in ipairs(town and self:depots(town.id) or localDepots) do
      local metres = location.distance(current, depot)
      if metres and metres < near then target, near = depot, metres end
    end
    if marker and (not target or marker.depot.id ~= target.id or (not marker.hit and clock >= marker.untilAt)) then clearDoor() end
    if marker or not target or not adapter.freightFootprints or not adapter.watchEntranceFrame
        or not adapter:entranceFrame(target) then return end
    if not release then release = adapter:watchEntranceFrame(clearDoor) end
    if not release then return end
    local ticket = { depot = target, untilAt = clock + 130, pending = true }
    marker = ticket
    local function logFailure(reason)
      local detail = target.name .. ': ' .. tostring(reason)
      if detail ~= lastFailure then report('freight_door_unavailable', detail) end
      lastFailure = detail
    end
    local sent = adapter:freightFootprints(target, function(result)
      if marker ~= ticket or type(result) ~= 'table' or result.pending then return end
      ticket.untilAt, ticket.pending = clock + RETRY_SECONDS, false
      if result.error or result.truncated or not result.complete then
        logFailure(result.error or 'building outlines incomplete')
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
      logFailure(ok and (reason or 'no suitable entrance') or hit)
    end)
    if not sent then ticket.untilAt, ticket.pending = clock + RETRY_SECONDS, false end
  end
  return d
end

return M
