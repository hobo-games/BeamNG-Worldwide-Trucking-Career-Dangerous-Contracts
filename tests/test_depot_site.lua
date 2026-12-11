local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
local layout = require('earthFreight/depotLayout')
local site = require('earthFreight/depotSite')
local design = layout.design('classic')
local forest = { hiders = {} }
local earth = { anchor = {}, anchorId = 'first' }
local refreshes = {}
local traffic = function(group) return group == 'signal' end
forest.suppress = traffic
function forest.refreshNear(anchor, x, y, radius)
  refreshes[#refreshes + 1] = { anchor = anchor, x = x, y = y, radius = radius }
end
local lease = site.new(function() return forest, earth end)
local frame = layout.frame(200, 400, 30, 25)

T.check(lease:supported(), 'Earth exposes the local forest refresh and filter contract')
T.check(lease:set('preview', frame, 20, design), 'confirmation can temporarily clear the site')
for _, category in ipairs({'deciduous', 'shrub', 'fern', 'rock', 'bench', 'eucalyptus', 'eucalyptus_clump', 'oak', 'leafoff_s'}) do
  T.check(forest.suppress(category, 200, 400), category .. ' is excluded from site rows')
end
for _, category in ipairs({'road', 'building', 'door', 'fence', 'guardrail', 'pylon', 'wall', 'gasstation', 'cliff'}) do
  T.check(not forest.suppress(category, 200, 400), category .. ' remains protected')
end
T.check(forest.suppress('signal', 200, 400), 'Earth traffic callback remains active')
T.check(not forest.suppress('rock', 500, 400), 'objects outside the footprint survive')
T.check(refreshes[1].anchor == 'first' and refreshes[2].anchor == nil, 'legacy and geographic tiles are refreshed')

lease:set('owned', frame, 20, design)
lease:remove('preview')
T.check(forest.suppress('deciduous', 200, 400), 'owned site retains clearance after the trial ends')
forest.suppress = function(group) return group == 'giveway' end
local replaced = forest.suppress
lease:sync()
T.check(forest.suppress('giveway', 200, 400) and forest.suppress('conifer', 200, 400), 'a regenerated Earth callback is preserved')
earth.anchor = {}
earth.anchorId = 'rebased'
T.check(not forest.suppress('rock', 200, 400), 'stale world coordinates do not clear someone else’s terrain')
local moved = layout.frame(-100, 20, 30, 25)
lease:set('owned', moved, 20, design)
T.check(forest.suppress('rock', -100, 20) and not forest.suppress('rock', 200, 400), 'suppression follows only the reconstructed site after streaming')
local before = #refreshes
lease:remove('owned')
T.eq(forest.suppress, replaced, 'relocation/restart restores the exact Earth callback')
T.check(#refreshes > before, 'released rows are refreshed to bring the original objects back')
T.check(not forest.suppress('conifer', -100, 20), 'the original site is no longer suppressed')

T.done('Protected and reversible depot scenery clearance')
