-- The places you trade at, worldwide: the generated region tiles in tiles/ (built offline by
-- tools/make_places.py from GeoNames), loaded as you get near them, and lookups on them. No game
-- globals.
-- A tile is TILE_DEGREES square; ensure(point) loads the one the point is in and the eight around
-- it, so every place within a few hundred km is there. Tiles stay loaded once read. Lookups go
-- through a grid of CELL_DEGREES cells, so they only look at the places close by.
local location = require('earthFreight/location')
local config = require('earthFreight/config')
local index = require('earthFreight/placesIndex')
local M = { list = {}, maxBoost = index.maxBoost }

-- How close you have to be to trade at a place, by its size: a city depot is bigger than a village store.
M.ARRIVAL_METRES = { city = 800, town = 500, village = 300 }
-- The nearby list shows straight-line distance times this, marked as an estimate of the road distance.
M.ROAD_FACTOR = 1.3
M.TILE_DEGREES = index.tileDegrees
M.CELL_DEGREES = 0.25
local CELL_DEGREES = M.CELL_DEGREES
-- The farthest nearest() looks before giving up, in metres.
local SEARCH_LIMIT = 3000000
local SIZES = { c = 'city', t = 'town', v = 'village' }
local TOWN_LOCATION = { __index = { type = 'town', source = 'geonames' } }
local floor, max, min, cos, rad = math.floor, math.max, math.min, math.cos, math.rad

-- Reads a tile's module; tests replace it.
M.readTile = function(key)
  local name = 'earthFreight/tiles/' .. key
  local ok, tile = pcall(require, name)
  package.loaded[name] = nil -- the parsed places are kept, not the text
  return ok and tile or nil
end

local byId, cells, loaded = {}, {}, {}

local function cellKey(row, col) return row * 4000 + col end
local function cellOf(lat, lon) return floor((lat + 90) / CELL_DEGREES), floor((lon + 180) / CELL_DEGREES) end
local LON_CELLS = floor(360 / CELL_DEGREES)

-- The tile a point is in, named after its south-west corner, like s35e150.
function M.tileKey(lat, lon)
  local d = M.TILE_DEGREES
  local south = max(-90, min(90 - d, floor(lat / d) * d))
  local west = ((floor(lon / d) * d + 180) % 360) - 180
  return (south < 0 and 's' or 'n') .. math.abs(south) .. (west < 0 and 'w' or 'e') .. math.abs(west)
end

-- Adds a tile's places, once. Returns how many it added.
function M.loadTile(key)
  if loaded[key] then return 0 end
  loaded[key] = true
  if not index.tiles[key] then return 0 end
  local tile = M.readTile(key)
  if type(tile) ~= 'table' or type(tile.places) ~= 'string' then return 0 end
  local added = 0
  for line in tile.places:gmatch('[^\n]+') do
    local id, name, lat, lon, size, boost, region = line:match('^(%d+)\t([^\t]+)\t([^\t]+)\t([^\t]+)\t(%a)\t(%d+)\t(%d+)$')
    if id and not byId['gn' .. id] then
      local place = setmetatable({ id = 'gn' .. id, name = name, latitude = tonumber(lat), longitude = tonumber(lon),
        size = SIZES[size] or 'village', boost = tonumber(boost) / 10, region = tile.regions[tonumber(region)],
      }, TOWN_LOCATION)
      place.category = place.size
      byId[place.id] = place
      M.list[#M.list + 1] = place
      local row, col = cellOf(place.latitude, place.longitude)
      local k = cellKey(row, col)
      cells[k] = cells[k] or {}
      table.insert(cells[k], place)
      added = added + 1
    end
  end
  return added
end

-- Loads the tiles in and around the one a point is in. Returns how many places that added.
function M.ensure(point)
  if not location.valid(point) then return 0 end
  local added, d = 0, M.TILE_DEGREES
  for dy = -1, 1 do
    for dx = -1, 1 do
      local lat = point.latitude + dy * d
      if lat >= -90 and lat < 90 then added = added + M.loadTile(M.tileKey(lat, point.longitude + dx * d)) end
    end
  end
  return added
end

function M.get(id) return byId[id] end

function M.business(id, name, latitude, longitude, category)
  local place = { id = id, name = name, latitude = latitude, longitude = longitude,
    type = 'business', source = 'overture', category = category }
  if type(id) == 'string' and #id == 32 and id:match('^[0-9a-f]+$') and type(name) == 'string'
      and name ~= '' and location.valid(place) then return place end
end

local businessRanks = {
  freight_and_cargo_service = 1, motor_freight_trucking = 1, freight_forwarding_agency = 1,
  distribution_service = 1, railroad_freight = 1, b2b_transportation_and_storage_service = 1, warehouse = 1,
  industrial_facility_or_service = 2, manufacturer = 2,
}

function M.businessRank(place)
  local category = place.category or ''
  return businessRanks[category] or (category:find('place_of_worship$', 1) and 4 or 3)
end

-- Nearby uses one estimated-road distance and one ordering rule across providers.
function M.nearby(point, band, limit, except, businesses, eligible)
  local out, seen = {}, {}
  local function add(place)
    if place.id == except or seen[place.id] then return end
    local metres = M.roadEstimate(point, place)
    if metres and (not band or (band[1] == 0 or metres > band[1] * 1000) and metres <= band[2] * 1000)
        and (not eligible or eligible(place, metres)) then
      seen[place.id] = true
      out[#out + 1] = { place = place, metres = metres }
    end
  end
  local towns = band and M.within(point, band[2] * 1000 / M.ROAD_FACTOR) or nil
  if towns then
    for _, town in ipairs(towns) do add(town) end
  else
    for _, row in ipairs(M.nearest(point, limit, except)) do add(row.place) end
  end
  for _, place in ipairs(businesses or {}) do add(place) end
  table.sort(out, function(a, b)
    return a.metres == b.metres and a.place.id < b.place.id or a.metres < b.metres
  end)
  local nearest, counts = {}, { town = 0, business = 0 }
  for _, row in ipairs(out) do
    local kind = row.place.type or 'town'
    if counts[kind] < limit then
      counts[kind] = counts[kind] + 1
      nearest[#nearest + 1] = row
    end
  end
  return nearest
end

-- The loaded places within about this many metres of a point (and some a little farther).
function M.within(point, metres)
  local out = {}
  if not location.valid(point) then return out end
  local dLat = metres / 111000
  local c = cos(rad(point.latitude))
  local row0, col0 = cellOf(max(-90, point.latitude - dLat), point.longitude)
  local row1 = cellOf(min(89.999, point.latitude + dLat), point.longitude)
  local cols = (c <= 0.01 or dLat / c >= 180) and LON_CELLS or (floor(dLat / c / CELL_DEGREES) + 1)
  cols = min(cols, floor(LON_CELLS / 2))
  for row = row0, row1 do
    for col = col0 - cols, col0 + cols do
      local list = cells[cellKey(row, col % LON_CELLS)]
      if list then for _, place in ipairs(list) do out[#out + 1] = place end end
    end
  end
  return out
end

function M.arrivalMetres(place)
  return M.ARRIVAL_METRES[place.size] or M.ARRIVAL_METRES.village
end

-- The place's pay boost, 1 when it has none.
function M.boost(place)
  return place and place.boost or 1
end

-- The place whose arrival circle you are in (the nearest, if circles overlap), and how far its
-- centre is; nil when you are at none.
function M.at(point)
  local best, bestDistance
  for _, place in ipairs(M.within(point, M.ARRIVAL_METRES.city)) do
    local d = location.distance(point, place)
    if d and d <= M.arrivalMetres(place) and (not bestDistance or d < bestDistance) then best, bestDistance = place, d end
  end
  return best, bestDistance
end

-- Business freight shares the economy only when its geographic pin is inside a town.
-- Keep results for recently seen IDs even when a catalog tile is evicted.
local economicTowns, economicOrder, economicSlot = {}, {}, 1
function M.economicTown(place)
  if place and place.type == 'business' and require('earthFreight/depotFreight').isStop(place) then return nil end
  if not place or place.type ~= 'business' then return place end
  local entry = economicTowns[place.id]
  if entry and entry.latitude == place.latitude and entry.longitude == place.longitude then
    return entry.town
  end
  M.ensure(place)
  local town = M.at(place)
  if not entry then
    local old = economicOrder[economicSlot]
    if old then economicTowns[old] = nil end
    economicOrder[economicSlot] = place.id
    economicSlot = economicSlot % 1024 + 1
  end
  economicTowns[place.id] = { latitude = place.latitude, longitude = place.longitude, town = town }
  return town
end

local function byDistance(a, b)
  if a.metres ~= b.metres then return a.metres < b.metres end
  return a.place.id < b.place.id
end

-- The n places nearest a point, nearest first, as { place, metres }; except leaves one place out.
function M.nearest(point, n, except)
  local found, radius = {}, 10000
  while true do
    found = {}
    for _, place in ipairs(M.within(point, radius)) do
      if place.id ~= except then
        local d = location.distance(point, place)
        if d and d <= radius then found[#found + 1] = { place = place, metres = d } end
      end
    end
    if #found >= n or radius >= SEARCH_LIMIT then break end
    radius = radius * 2
  end
  table.sort(found, byDistance)
  local out = {}
  for i = 1, min(n, #found) do out[i] = found[i] end
  return out
end

-- The n places whose estimated road distance from point is closest to roadMetres, nearest first,
-- as { place, metres } with metres the straight-line distance like nearest.
function M.around(point, roadMetres, n, except)
  local target = roadMetres / M.ROAD_FACTOR
  local margin, found = 10000, {}
  while true do
    local radius = target + margin
    -- Any place farther than radius is at least this far off the distance asked for.
    local bound = radius * M.ROAD_FACTOR - roadMetres
    found = {}
    local sure = 0
    for _, place in ipairs(M.within(point, radius)) do
      if place.id ~= except then
        local d = location.distance(point, place)
        if d and d <= radius then
          local off = math.abs(d * M.ROAD_FACTOR - roadMetres)
          found[#found + 1] = { place = place, metres = d, off = off }
          if off <= bound then sure = sure + 1 end
        end
      end
    end
    if sure >= n or radius >= SEARCH_LIMIT then break end
    margin = margin * 2
  end
  table.sort(found, function(a, b)
    if a.off ~= b.off then return a.off < b.off end
    return a.place.id < b.place.id
  end)
  local out = {}
  for i = 1, min(n, #found) do out[i] = { place = found[i].place, metres = found[i].metres } end
  table.sort(out, byDistance)
  return out
end

-- The estimated road distance between two points, in metres.
function M.roadEstimate(a, b)
  local d = location.distance(a, b)
  return d and d * M.ROAD_FACTOR or nil
end

-- The places paying the most (from placesIndex.lua), for the paid-shipping offers, as places
-- that are not loaded into the lookups.
local hardest
function M.hardest()
  if not hardest then
    hardest = {}
    for line in (index.hardest or ''):gmatch('[^\n]+') do
      local id, name, lat, lon, boost, region = line:match('^(%d+)\t([^\t]+)\t([^\t]+)\t([^\t]+)\t(%d+)\t([^\t]+)$')
      if id then
        hardest[#hardest + 1] = { id = 'gn' .. id, name = name, latitude = tonumber(lat), longitude = tonumber(lon),
          boost = tonumber(boost) / 10, region = region }
      end
    end
  end
  return hardest
end

-- Searching by name, for shipping: placesNames.lua (read the first time) lists every place's
-- folded name with its id and tile, sorted by name and then size. The query is folded the same way
-- for plain letters and digits; the tiles of the places found are loaded so they can be shown.
local names
M.readNames = function()
  local ok, list = pcall(require, 'earthFreight/placesNames')
  package.loaded['earthFreight/placesNames'] = nil
  return ok and list or nil
end

function M.searchKey(text)
  if type(text) ~= 'string' then return '' end
  local words = {}
  for word in text:lower():gmatch('[a-z0-9]+') do words[#words + 1] = word end
  return table.concat(words, ' ')
end

-- Up to n places whose name starts with the query, exact names first, then bigger places first.
function M.search(query, n)
  local key = M.searchKey(query)
  if #key < 2 then return {} end
  if not names then
    names = M.readNames() or { tiles = {}, names = '' }
    names.names = '\n' .. names.names -- every line starts after a newline, the first one too
  end
  local text, out = names.names, {}
  local exact, prefix = {}, {}
  local at = text:find('\n' .. key, 1, true)
  while at do
    local stop = text:find('\n', at + 1, true) or (#text + 1)
    local line = text:sub(at + 1, stop - 1)
    local name, id, tile = line:match('^([^\t]+)\t(%d+)\t(%d+)$')
    if not name or name:sub(1, #key) ~= key then break end
    local list = name == key and exact or prefix
    if #list < n then list[#list + 1] = { id = 'gn' .. id, tile = names.tiles[tonumber(tile)] } end
    -- Exact names sort before longer ones, so once the list is full of longer ones it is done.
    if #exact >= n or #prefix >= n then break end
    at = stop <= #text and stop or nil
  end
  for _, list in ipairs({ exact, prefix }) do
    for _, hit in ipairs(list) do
      if #out >= n then break end
      if hit.tile then M.loadTile(hit.tile) end
      local place = byId[hit.id]
      if place then out[#out + 1] = place end
    end
  end
  return out
end

-- A new game starts at the start town, so its tiles are always there.
M.ensure(config.START)

return M
