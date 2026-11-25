-- Overture supplies pickup businesses. GeoNames towns still own the boards and job progression.
local location = require('earthFreight/location')
local places = require('earthFreight/places')
local goods = require('earthFreight/goods')
local pickups = require('earthFreight/pickups')
local M = {}
local SEARCH_RADIUS, DOOR_RANGE, INTERACT_RADIUS = 3000, 500, 18
local RETRY_SECONDS, MAX_PER_TOWN = 20, 3

local function clean(row)
  if type(row) ~= 'table' or type(row.id) ~= 'string' or type(row.name) ~= 'string'
      or row.name == '' or row.open == 'permanently_closed' or row.open == 'temporarily_closed' then return nil end
  local key = row.id:lower():gsub('-', '')
  local depot = { key = key, name = row.name, latitude = row.lat, longitude = row.lon }
  if #key ~= 32 or not key:match('^[0-9a-f]+$') or not location.valid(depot) then return nil end
  return depot
end

-- Append offers with a stable id, including the original destination so a stale HUD click cannot take a different job.
function M.addOffers(board, depots)
  local parcel
  for _, job in ipairs(board) do
    if not job.drop and not job.contract and goods.get(job.good).kind == 'parcel' then parcel = job; break end
  end
  if not parcel then return board end
  for _, depot in ipairs(depots) do
    local offer = {}
    for k, v in pairs(parcel) do offer[k] = v end
    offer.id, offer.depot = 'depot_' .. depot.key .. '_' .. parcel.id, depot
    board[#board + 1] = offer
  end
  return board
end

function M.new(adapter, scene, report)
  local d = { towns = {} }
  local query, marker, retryAt, release

  local function clearDoor()
    if marker and marker.object then pcall(function() marker.object:delete() end) end
    marker = nil
  end

  function d:clear()
    clearDoor()
    if release then release(); release = nil end
    query, retryAt = nil, nil
    self.towns = {}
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
    if next(self.towns) == nil then return nil end
    local town = self:nearestTown(current)
    for _, depot in ipairs(town and self.towns[town.id] or {}) do
      if location.distance(current, depot) <= DOOR_RANGE then return town end
    end
  end

  function d:distance(depot, current)
    if marker and marker.depot == depot and marker.hit then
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
    local pending = marker and marker.depot == depot and marker.pending
    return not pending and metres ~= nil and metres <= (door and INTERACT_RADIUS or pickups.RADIUS), metres, door, pending
  end

  function d:update(current, town, clock)
    if not current then
      clearDoor()
      query = nil
      return
    end
    if not adapter.findFreightDepots then return end
    town = town or self:nearestTown(current)
    if query and (not town or query.town ~= town.id or clock >= query.untilAt) then query = nil end
    if town and not query and not self.towns[town.id] and (not retryAt or clock >= retryAt) then
      local ticket = { town = town.id, untilAt = clock + 130 }
      query, retryAt = ticket, clock + RETRY_SECONDS
      local sent = adapter:findFreightDepots(town, function(result)
        if query ~= ticket or type(result) ~= 'table' or result.pending then return end
        query = nil
        if result.error or result.truncated or not result.complete then return end
        local seen, rows = {}, {}
        for _, row in ipairs(result.places or {}) do
          local depot = clean(row)
          if depot and not seen[depot.key] then
            seen[depot.key] = true
            rows[#rows + 1] = depot
          end
          if #rows >= MAX_PER_TOWN then break end
        end
        self.towns[ticket.town] = rows
        report('freight_businesses', ticket.town .. ': ' .. #rows)
      end)
      if not sent and query == ticket then query = nil end
    end

    local target, near = nil, DOOR_RANGE
    for _, depot in ipairs(town and self.towns[town.id] or {}) do
      local metres = location.distance(current, depot)
      if metres and metres < near then target, near = depot, metres end
    end
    if marker and (marker.depot ~= target or (not marker.hit and clock >= marker.untilAt)) then clearDoor() end
    if marker or not target or not adapter.freightFootprints or not adapter.watchEntranceFrame
        or not adapter:entranceFrame(target) then return end
    if not release then release = adapter:watchEntranceFrame(clearDoor) end
    if not release then return end
    local ticket = { depot = target, untilAt = clock + 130, pending = true }
    marker = ticket
    local sent = adapter:freightFootprints(target, function(result)
      if marker ~= ticket or type(result) ~= 'table' or result.pending then return end
      ticket.untilAt, ticket.pending = clock + RETRY_SECONDS, false
      if result.error or result.truncated or not result.complete then return end
      local ok, hit = pcall(scene.resolve, adapter, target, result.buildings or {})
      if ok and hit then
        local spawned, object = pcall(scene.spawn, hit)
        if spawned and object then
          ticket.hit, ticket.object = hit, object
          report('freight_door', target.name)
        end
      end
    end)
    if not sent then ticket.untilAt, ticket.pending = clock + RETRY_SECONDS, false end
  end
  return d
end

return M
