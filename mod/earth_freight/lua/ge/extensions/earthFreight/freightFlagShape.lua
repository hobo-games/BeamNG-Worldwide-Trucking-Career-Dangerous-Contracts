-- Use the installed mesh with isolated materials. Only the derived shape goes in BeamNG's temp folder.
local M = {}
local sourcePath = '/levels/johnson_valley/art/shapes/misc/featherflag_beamng.dae'
local tempPath = '/temp/earthFreight_delivery_flag.dae'
local texturePath = '/art/shapes/earthFreight/delivery_flag.color.png'
local checked, prepared

local function numbers(text)
  local out = {}
  for v in text:gmatch('%S+') do out[#out + 1] = assert(tonumber(v)) end
  return out
end

function M.retexture(source)
  local updated, sleeveMeshes = 0, {}
  local shape = source:gsub('<geometry%s.-</geometry>', function(mesh)
    local fabric = mesh:match('<triangles material="clutter_commercial%-material".-<p>(.-)</p>')
    if not fabric then return mesh end
    local positions = numbers(assert(mesh:match('<float_array id="[^"]+%-positions%-array"[^>]*>(.-)</float_array>')))
    local coords = numbers(assert(mesh:match('<float_array id="[^"]+%-map%-0%-array"[^>]*>(.-)</float_array>')))
    local pole = mesh:match('<triangles material="wca_objects1%-material".-<p>(.-)</p>')
    if pole then
      local meshId = assert(mesh:match('<geometry%s+id="([^"]+)"'))
      sleeveMeshes['#' .. meshId] = true
      local corners = numbers(pole)
      for i = 1, #corners, 3 do
        local vertex, uv = corners[i] * 3 + 1, corners[i+2] * 2 + 1
        -- The curved arm is wrapped in the same yellow as the fabric. Its
        -- straight support stays black, using the same mesh and triangles.
        coords[uv], coords[uv+1] = math.max(0, math.min(1, positions[vertex] * 4)), 0.5
      end
      mesh = mesh:gsub('material="wca_objects1%-material"', 'material="earthFreight_delivery_flag_sleeve-material"')
    end
    local corners = numbers(fabric)
    assert(#corners % 9 == 0)
    local sides = {}
    for i = 1, #corners, 9 do
      local a, b, c = corners[i] * 3 + 1, corners[i + 3] * 3 + 1, corners[i + 6] * 3 + 1
      local facing = (positions[b+2] - positions[a+2]) * (positions[c] - positions[a])
        - (positions[b] - positions[a]) * (positions[c+2] - positions[a+2])
      local back = facing > 0
      sides[back] = true
      for j = i, i + 6, 3 do
        local p, uv = corners[j] * 3 + 1, corners[j+2] * 2 + 1
        assert(coords[uv] and coords[uv+1])
        local across = (positions[p] - 0.04) / 1.18
        local along = (positions[p+2] - 0.98) / 5
        -- Both faces put the top line next to the pole. Reverse the lengthwise
        -- direction on the opposite face so the complete phrase is readable.
        coords[uv], coords[uv+1] = back and 1 - along or along, 1 - across
      end
    end
    assert(sides[true] and sides[false])
    for i, v in ipairs(coords) do coords[i] = string.format('%.6f', v) end
    -- The visible pole extends below ground in the stock model. Trim that buried section
    -- so the same pole ends at the ground or the mounting point, with the fabric untouched.
    for i = 3, #positions, 3 do
      if positions[i] < 0 then positions[i] = 0 end
    end
    mesh = mesh:gsub('(<float_array id="[^"]+%-positions%-array"[^>]*>).-</float_array>', function(open)
      return open .. table.concat(positions, ' ') .. '</float_array>'
    end)
    updated = updated + 1
    return (mesh:gsub('(<float_array id="[^"]+%-map%-0%-array"[^>]*>).-</float_array>', function(open)
      return open .. table.concat(coords, ' ') .. '</float_array>'
    end))
  end)
  if updated < 2 then return nil end
  shape = shape:gsub('clutter_commercial_b%.color%.png', texturePath)
  shape = shape:gsub('clutter_commercial', 'earthFreight_delivery_flag')
  shape = shape:gsub('(<material id="wca_objects1%-material".-</material>)', function(material)
    return material .. material:gsub('wca_objects1%-material', 'earthFreight_delivery_flag_sleeve-material')
      :gsub('name="wca_objects1"', 'name="earthFreight_delivery_flag_sleeve"')
  end)
  shape = shape:gsub('<instance_geometry%s.-</instance_geometry>', function(instance)
    local mesh = instance:match('url="([^"]+)"')
    if sleeveMeshes[mesh] then
      return (instance:gsub('wca_objects1%-material', 'earthFreight_delivery_flag_sleeve-material'))
    end
    return instance
  end)
  shape = shape:gsub('wca_objects1', 'earthFreight_delivery_flag_pole')
  -- The source has a collision mesh. Omit its scene node as well as disabling TSStatic collision.
  shape = shape:gsub('<node id="Colmesh%-1".-</node>', '')
  return shape
end

function M.stockShape()
  if checked then return prepared end
  checked = true
  if readFile and writeFile and FS and FS:fileExists(sourcePath) then
    local ok, shape = pcall(function()
      local source = readFile(sourcePath)
      return source and M.retexture(source)
    end)
    if ok and shape and writeFile(tempPath, shape) and FS:fileExists(tempPath) then prepared = tempPath end
  end
  if not prepared and log then log('W', 'earthFreight', 'freight_flag: stock mesh unavailable, using the packaged flag') end
  return prepared
end

function M.stockFailed(reason)
  prepared = nil
  if log then log('W', 'earthFreight', 'freight_flag: stock TSStatic failed, using the packaged flag: ' .. tostring(reason)) end
end

return M
