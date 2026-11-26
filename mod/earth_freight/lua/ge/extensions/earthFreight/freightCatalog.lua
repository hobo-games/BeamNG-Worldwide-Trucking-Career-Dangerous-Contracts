-- Optional offline Overture index, for searches wider than Earth's local places API.
local location = require('earthFreight/location')
local places = require('earthFreight/places')
local M = {}
local STEP = 5

function M.new(data)
  if not data then
    local ok, bundled = pcall(require, 'earthFreight/freightCatalogData')
    if not ok then return nil end
    data = bundled
  end
  local catalog = {}

  function catalog:within(point, minKm, maxKm, limit, exclude)
    local result = {}
    if not location.valid(point) then return result end
    local angular = maxKm / places.ROAD_FACTOR / 6371
    local degrees = math.deg(angular)
    local south = math.max(-90, math.floor((point.latitude - degrees) / STEP) * STEP)
    local north = math.min(85, math.floor((point.latitude + degrees) / STEP) * STEP)
    local ratio = math.sin(angular) / math.cos(math.rad(point.latitude))
    local half = (math.abs(point.latitude) + degrees >= 90 or ratio >= 1) and 180 or math.deg(math.asin(ratio))
    local west = math.floor((point.longitude - half) / STEP) * STEP
    local east = math.min(west + 360 - STEP, math.floor((point.longitude + half) / STEP) * STEP)
    for lat = south, north, STEP do
      for lon = west, east, STEP do
        local key = lat .. ',' .. ((lon + 180) % 360 - 180)
        for id, y, x, name in (data[key] or ''):gmatch('([0-9a-f]+)\t([^\t]+)\t([^\t]+)\t([^\n]+)\n') do
          local depot = { key = id, name = name, latitude = tonumber(y), longitude = tonumber(x) }
          local km = places.roadEstimate(point, depot)
          if id ~= exclude and km and (minKm == 0 or km > minKm * 1000) and km <= maxKm * 1000 then
            result[#result + 1] = { depot = depot, metres = km }
          end
        end
      end
    end
    table.sort(result, function(a, b)
      if a.metres ~= b.metres then return a.metres < b.metres end
      return a.depot.key < b.depot.key
    end)
    local nearest, seen = {}, {}
    for _, row in ipairs(result) do
      local name = row.depot.name:lower()
      local duplicate = false
      for _, prior in ipairs(seen[name] or {}) do
        if location.distance(prior, row.depot) <= 300 then duplicate = true; break end
      end
      if not duplicate then
        nearest[#nearest + 1] = row
        if #nearest == limit then break end
        seen[name] = seen[name] or {}
        seen[name][#seen[name] + 1] = row.depot
      end
    end
    return nearest
  end
  return catalog
end

return M
