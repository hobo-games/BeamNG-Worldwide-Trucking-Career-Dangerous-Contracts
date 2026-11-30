-- Use the installed mesh with isolated materials. Only the derived shape goes in BeamNG's temp folder.
local M = {}
local sourcePath = '/levels/johnson_valley/art/shapes/misc/featherflag_beamng.dae'
local tempPath = '/temp/earthFreight_delivery_flag_v2.dae'
local material = 'earthFreight_delivery_flag_v2'
M.fallbackPath = '/art/shapes/earthFreight/delivery_flag_v2.dae'
local checked, prepared

local function numbers(text)
  local out = {}
  for v in text:gmatch('%S+') do out[#out + 1] = assert(tonumber(v)) end
  return out
end

function M.retexture(source, authored)
  local updated, trimMeshes = 0, {}
  local shape = source:gsub('<geometry%s.-</geometry>', function(mesh)
    local fabric = mesh:match('<triangles material="clutter_commercial%-material".-<p>(.-)</p>')
    if not fabric then return mesh end
    local positions = numbers(assert(mesh:match('<float_array id="[^"]+%-positions%-array"[^>]*>(.-)</float_array>')))
    local coords = numbers(assert(mesh:match('<float_array id="[^"]+%-map%-0%-array"[^>]*>(.-)</float_array>')))
    mesh = mesh:gsub('<triangles material="wca_objects1%-material".-</triangles>', function(section)
      local data = numbers(assert(section:match('<p>(.-)</p>')))
      local upright, trim = {}, {}
      assert(#data % 9 == 0)
      for i = 1, #data, 9 do
        local a, b, c = data[i] * 3 + 1, data[i+3] * 3 + 1, data[i+6] * 3 + 1
        -- The upper bent tube follows the fabric edge. Give it a solid
        -- yellow material while the supporting upright stays black.
        local edge = math.min(positions[a+2], positions[b+2], positions[c+2]) > 4.5
          and math.max(positions[a], positions[b], positions[c]) > 0.055
        local group = edge and trim or upright
        for j = i, i + 8 do group[#group + 1] = data[j] end
      end
      local function split(group, symbol)
        if #group == 0 then return '' end
        return (section:gsub('material="wca_objects1%-material"', 'material="' .. symbol .. '-material"')
          :gsub('count="%d+"', 'count="' .. (#group / 9) .. '"', 1)
          :gsub('<p>.-</p>', '<p>' .. table.concat(group, ' ') .. '</p>'))
      end
      if #trim > 0 then trimMeshes['#' .. assert(mesh:match('<geometry%s+id="([^"]+)"'))] = true end
      return split(upright, material .. '_pole') .. split(trim, material .. '_trim')
    end)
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
  shape = shape:gsub('clutter_commercial%-material', material .. '-material')
  shape = shape:gsub('wca_objects1%-material', material .. '_pole-material')
  shape = shape:gsub('(<bind_vertex_input%s+semantic=")[^"]+(" input_semantic="TEXCOORD" input_set="0")', '%1UVSET0%2')
  shape = shape:gsub('<instance_geometry%s.-</instance_geometry>', function(instance)
    if not trimMeshes[instance:match('url="([^"]+)"')] then return instance end
    return (instance:gsub('<instance_material%s.-</instance_material>', function(binding)
      if not binding:find(material .. '_pole-material', 1, true) then return binding end
      return binding .. binding:gsub(material .. '_pole%-material', material .. '_trim-material')
    end))
  end)
  -- Use the exact same authored libraries for both assets. Keeping a stock
  -- effect here lets the importer choose an inherited texture or UV mapping.
  for _, name in ipairs({ 'library_images', 'library_effects', 'library_materials' }) do
    local pattern = '<' .. name .. '[%s>].-</' .. name .. '>'
    local library = assert(authored:match(pattern))
    local replacements
    shape, replacements = shape:gsub(pattern, function() return library end)
    assert(replacements == 1)
  end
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
      local authored = readFile(M.fallbackPath)
      return source and authored and M.retexture(source, authored)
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
