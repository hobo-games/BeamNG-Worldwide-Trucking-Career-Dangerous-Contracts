-- Earth Forest rows handle both visuals and collision. Scope suppression to authored vegetation/prop groups.
local layout = require('earthFreight/depotLayout')
local M = {}
local removable = {
  deciduous = true, conifer = true, pine_west = true, oak_west = true, palm = true, juniper = true,
  creosote = true, tropical = true, shrub = true, desert_shrub = true, tuft = true, fern = true,
  deciduous_clump = true, conifer_clump = true, oak_west_clump = true, mediterranean_clump = true,
  eucalyptus = true, eucalyptus_clump = true, poplar = true,
  oak = true, beech = true, birch = true, pine = true, fir = true, redwood = true,
  cypress = true, olive = true, holm_oak = true, leafoff_n = true, leafoff_s = true,
  rock = true, desert_rock = true, slope_rock = true,
  bench = true, bin = true, picnictable = true, picnicgrill = true,
}

function M.new(modules)
  local regions = {}
  local hooked, previous
  local site = {}

  local function refresh(t, region)
    if not t then return end
    -- Legacy forests are scoped to the live anchor. Geo forests use a nil tile anchor with world-space centres.
    t.refreshNear(region.anchorId, region.frame.x, region.frame.y, region.radius)
    t.refreshNear(nil, region.frame.x, region.frame.y, region.radius)
    -- Earth 1.10's refreshNear marks rows but does not wake an idle update pass. Refreshing a group
    -- with no rows wakes that pass without requesting a rescan of the entire forest.
    if t.refresh then t.refresh('earthFreightDepotWake') end
  end

  local function suppress(group, x, y)
    if previous and previous(group, x, y) then return true end
    if not removable[group] then return false end
    local _, state = modules()
    if not state then return false end
    for _, r in pairs(regions) do
      if state.anchor == r.anchor and math.abs(x - r.frame.x) <= r.radius and math.abs(y - r.frame.y) <= r.radius then
        local px, py = layout.localPoint(r.frame, x, y)
        if layout.contains(r.rects, px, py, 0.005) then return true end
      end
    end
    return false
  end

  function site:supported()
    local trees, state = modules()
    return trees and type(trees.refreshNear) == 'function' and type(trees.hiders) == 'table'
      and state and state.anchor ~= nil or false
  end

  -- Earth can replace its own traffic-sign callback. Reinstall our wrapper around the new owner,
  -- without restoring stale callbacks or changing the behavior of their groups.
  function site:sync()
    local t = modules()
    if not self:supported() or not next(regions) then return end
    if hooked == t and t.suppress == suppress then return end
    if hooked and hooked ~= t and hooked.suppress == suppress then hooked.suppress = previous end
    hooked, previous = t, t.suppress
    t.suppress = suppress
    for _, r in pairs(regions) do refresh(t, r) end
  end

  function site:set(key, frame, count, design)
    if not self:supported() then return false end
    local trees, state = modules()
    local old = regions[key]
    if old and old.anchor == state.anchor and old.frame == frame then self:sync(); return true end
    local r = { frame = frame, rects = layout.rectangles(count, design), radius = layout.radius(count, design),
      anchorId = state.anchorId, anchor = state.anchor }
    regions[key] = r
    self:sync()
    if old and old.anchor == state.anchor then refresh(trees, old) end
    refresh(trees, r)
    return true
  end

  function site:remove(key)
    local r = regions[key]
    if not r then return end
    regions[key] = nil
    local _, state = modules()
    if not next(regions) then
      if hooked and hooked.suppress == suppress then hooked.suppress = previous end
    end
    if state and state.anchor == r.anchor then refresh(hooked, r) end
    if not next(regions) then hooked, previous = nil, nil end
  end

  function site:remaining(key, now)
    local r, t = regions[key], modules()
    if not r or not (t and t.itemsNear) then return end
    if now and r.scanAt and now < r.scanAt + 0.65 then return r.groups, r.removableCount, r.protectedSolid end
    local started = os.clock()
    local groups, removableCount, protectedSolid, blocks = {}, 0, 0, {}
    for _, row in ipairs(t.itemsNear(r.frame.x, r.frame.y, r.radius)) do
      local x, y = layout.localPoint(r.frame, row.x, row.y)
      if layout.contains(r.rects, x, y, 0.005) then
        groups[row.group] = (groups[row.group] or 0) + 1
        local clearable = removable[row.group] == true
        if clearable and row.solid then removableCount = removableCount + 1
        elseif not clearable and row.solid then protectedSolid = protectedSolid + 1 end
        if row.solid and #blocks < 16 then
          blocks[#blocks + 1] = { category = row.group, x = x, y = y, worldX = row.x, worldY = row.y,
            surface = row.z, id = row.id, clearable = clearable }
        end
      end
    end
    if now and removableCount > 0 and (not r.checkedAt or now >= r.checkedAt + 12) then
      r.checkedAt = now
      refresh(t, r)
    end
    r.scanAt, r.groups, r.removableCount, r.protectedSolid = now, groups, removableCount, protectedSolid
    r.obstructions = blocks
    r.scanMs = (os.clock() - started) * 1000
    return groups, removableCount, protectedSolid
  end

  function site:diagnostics(key)
    local r = regions[key]
    if not r then return end
    return { groups = r.groups, remainingRemovable = r.removableCount, protectedSolid = r.protectedSolid,
      obstructions = r.obstructions, lastRefresh = r.checkedAt, scanMs = r.scanMs }
  end

  function site:active(key) return regions[key] ~= nil end
  return site
end

return M
