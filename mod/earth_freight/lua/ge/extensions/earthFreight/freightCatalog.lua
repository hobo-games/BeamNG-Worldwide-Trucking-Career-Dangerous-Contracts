-- Overture business tiles use the same naming, size and local grid as GeoNames.
local location = require('earthFreight/location')
local places = require('earthFreight/places')
local M = { CACHE_TILES = 12, CACHE_RECORDS = 75000 }
local STEP, CELL = places.TILE_DEGREES, places.CELL_DEGREES
local COLS = 360 / CELL
local floor = math.floor

local function readTile(key)
  local path = 'earthFreight/freightCatalogTiles/' .. key
  local rows = require(path)
  package.loaded[path] = nil
  return rows
end

function M.new(index, read, capacity)
  if not index then
    local ok, bundled = pcall(require, 'earthFreight/freightCatalogTiles/index')
    if not ok then return nil end
    index = bundled
  end
  read, capacity = read or readTile, capacity or M.CACHE_TILES
  local cache, count, clock, records, evictions = {}, 0, 0, 0, 0
  local catalog = { release = index.release }

  function catalog:cacheStats()
    return { tiles = count, records = records, evictions = evictions }
  end

  local function tile(key)
    if not index.tiles[key] then return nil end
    clock = clock + 1
    local entry = cache[key]
    if entry then entry.used = clock; return entry.cells end
    local ok, rows = pcall(read, key)
    if not ok or type(rows) ~= 'string' then return nil end
    entry = { cells = {}, used = clock, records = 0 }
    for id, y, x, kind, name in rows:gmatch('([0-9a-f]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\n]+)\n') do
      local place = places.business(id, name, tonumber(y), tonumber(x), index.categories[tonumber(kind)])
      if place then
        place.catalog = true
        local cell = floor(place.latitude / CELL) * COLS + floor(place.longitude / CELL) % COLS
        local bucket = entry.cells[cell] or {}
        entry.cells[cell] = bucket
        bucket[#bucket + 1] = place
        entry.records = entry.records + 1
      end
    end
    if entry.records > M.CACHE_RECORDS then return entry.cells end
    while count >= capacity or records + entry.records > M.CACHE_RECORDS do
      local oldest
      for k, value in pairs(cache) do
        if not oldest or value.used < cache[oldest].used then oldest = k end
      end
      records, evictions = records - cache[oldest].records, evictions + 1
      cache[oldest] = nil
      count = count - 1
    end
    count = count + 1
    cache[key], records = entry, records + entry.records
    return entry.cells
  end

  function catalog:within(point, minKm, maxKm, limit, exclude, rank)
    local found, touched = {}, {}
    if not location.valid(point) then return found end
    local angular = maxKm / places.ROAD_FACTOR / 6371
    local degrees = math.deg(angular)
    local south = math.max(-90, point.latitude - degrees)
    local north = math.min(90, point.latitude + degrees)
    local ratio = math.sin(angular) / math.cos(math.rad(point.latitude))
    local half = (math.abs(point.latitude) + degrees >= 90 or ratio >= 1) and 180 or math.deg(math.asin(ratio))
    local west = floor((point.longitude - half) / CELL)
    local east = math.min(west + COLS - 1, floor((point.longitude + half) / CELL))
    for tileY = floor(south / STEP), math.min(90 / STEP - 1, floor(north / STEP)) do
      for tileX = floor(west * CELL / STEP), floor(east * CELL / STEP) do
        local key = places.tileKey(tileY * STEP, tileX * STEP)
        local cells = touched[key]
        if cells == nil then cells = tile(key) or false; touched[key] = cells end
        if cells then
          local tileSouth, tileWest = tileY * STEP / CELL, tileX * STEP / CELL
          local tileNorth = tileSouth + STEP / CELL - (tileY == 90 / STEP - 1 and 0 or 1)
          for y = math.max(tileSouth, floor(south / CELL)), math.min(tileNorth, floor(north / CELL)) do
            for x = math.max(tileWest, west), math.min(tileWest + STEP / CELL - 1, east) do
              for _, place in ipairs(cells[y * COLS + x % COLS] or {}) do
                local metres = places.roadEstimate(point, place)
                if place.id ~= exclude and metres and (minKm == 0 or metres > minKm * 1000) and metres <= maxKm * 1000 then
                  found[#found + 1] = { place = place, metres = metres, rank = rank and rank(place) }
                end
              end
            end
          end
        end
      end
    end
    table.sort(found, function(a, b)
      if a.rank ~= b.rank then return a.rank < b.rank end
      return a.metres == b.metres and a.place.id < b.place.id or a.metres < b.metres
    end)
    local nearest, ids, names = {}, {}, {}
    for _, row in ipairs(found) do
      local place = row.place
      local name = place.name:lower()
      local duplicate = ids[place.id]
      for _, prior in ipairs(names[name] or {}) do
        if location.distance(prior, place) <= 300 then duplicate = true; break end
      end
      if not duplicate then
        nearest[#nearest + 1] = row
        if #nearest == limit then break end
        ids[place.id] = true
        local similar = names[name] or {}
        names[name] = similar
        similar[#similar + 1] = place
      end
    end
    return nearest
  end
  return catalog
end

return M
