-- Runtime paint is a render-only TSStatic. No paint triangles enter the ProceduralMesh collider.
local M = {}
local paintId = 'earthFreightDepot_paint'
local cache = {}

function M.document(quads)
  local xyz, faces = {}, {}
  for i, q in ipairs(quads) do
    local index = 4 * (i - 1)
    for _, v in ipairs(q) do xyz[#xyz + 1] = string.format('%.5f %.5f %.5f', v.x, v.y, v.z) end
    faces[#faces + 1] = string.format('%d 0 %d 0 %d 0 %d 0 %d 0 %d 0', index, index+1, index+2, index, index+2, index+3)
  end
  return string.format([[<?xml version="1.0" encoding="utf-8"?>
<COLLADA xmlns="http://www.collada.org/2005/11/COLLADASchema" version="1.4.1">
<asset><unit name="meter" meter="1"/><up_axis>Z_UP</up_axis></asset>
<library_effects><effect id="paintfx"><profile_COMMON><technique sid="common"><lambert><diffuse><color>0.9 0.73 0.27 1</color></diffuse></lambert></technique></profile_COMMON></effect></library_effects>
<library_materials><material id="paint" name="%s"><instance_effect url="#paintfx"/></material></library_materials>
<library_geometries><geometry id="lines" name="depotMarkings"><mesh>
<source id="position"><float_array id="coords" count="%d">%s</float_array>
<technique_common><accessor source="#coords" count="%d" stride="3"><param name="X" type="float"/><param name="Y" type="float"/><param name="Z" type="float"/></accessor></technique_common>
</source><source id="normal"><float_array id="norm" count="3">0 0 1</float_array>
<technique_common><accessor source="#norm" count="1" stride="3"><param name="X" type="float"/><param name="Y" type="float"/><param name="Z" type="float"/></accessor></technique_common>
</source><vertices id="vertices"><input semantic="POSITION" source="#position"/></vertices>
<triangles material="paint" count="%d"><input semantic="VERTEX" source="#vertices" offset="0"/><input semantic="NORMAL" source="#normal" offset="1"/><p>%s</p></triangles>
</mesh></geometry></library_geometries>
<library_visual_scenes><visual_scene id="Depot"><node id="depotMarkings100" name="depotMarkings100"><instance_geometry url="#lines"><bind_material><technique_common><instance_material symbol="paint" target="#paint"/></technique_common></bind_material></instance_geometry></node></visual_scene></library_visual_scenes>
<scene><instance_visual_scene url="#Depot"/></scene></COLLADA>]],
    paintId, #xyz * 3, table.concat(xyz, ' '), #xyz, #quads * 2, table.concat(faces, ' '))
end

function M.place(frame, quads, key, name, material)
  if not (writeFile and quatFromDir and FS) or #quads == 0 then return end
  local path = '/temp/earthFreight_depot_markings3_' .. key .. '.dae'
  if not cache[path] then
    if not writeFile(path, M.document(quads)) then return end
    cache[path] = true
  end
  if not FS:fileExists(path) then cache[path] = nil; return end
  local paint
  local ok = pcall(function()
    material()
    paint = createObject('TSStatic')
    paint.canSave = false
    paint:setField('shapeName', 0, path)
    paint:setField('collisionType', 0, 'None')
    paint:setField('decalType', 0, 'None')
    -- The local +Y axis of COLLADA aligns with the same frame as the solid depot.
    local r = quatFromDir(vec3(frame.s, frame.c, 0), vec3(0, 0, 1))
    paint:setPosRot(frame.x, frame.y, frame.z, r.x, r.y, r.z, r.w)
    assert(paint:registerObject(name) ~= false and paint:getField('collisionType', 0) == 'None')
    scenetree.MissionGroup:add(paint.obj)
  end)
  if ok then return paint end
  if paint then pcall(function() paint:delete() end) end
end

return M
