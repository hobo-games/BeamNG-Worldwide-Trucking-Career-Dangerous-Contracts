local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
local F = require('fixtures')
local layout = require('earthFreight/depotLayout')
local workshop = require('earthFreight/workshop')
local design = layout.design('classic', layout.VERSION)
local bays = layout.parking(20, design)

local function depotCareer()
  local g = F.garage()
  g.fitted.hitch = 'semi_fifthwheel'
  local c = F.controller({ garage = g })
  F.advance(c, 3)
  local property = F.copy(F.PENRITH)
  local _, toes = layout.grade(20, function() return 20, 20 end, design)
  property.paid, property.depot = 200000, {
    layout = 'classic', version = layout.VERSION, bays = 20, height = 20, heading = 0, toes = toes
  }
  c.property, c.depot = property, { verified = true, frame = layout.frame(0, 0, 20, 0) }
  function g:enableDepotAsset(id) return self:exists(id) end
  function g:cargoStorage(id)
    local asset = self.trailers[id]
    return asset and asset.model == 'dryvan' and { { kind = 'parcel', capacity = 4096 } } or {}
  end
  function g:depotVehicleGeometry(id)
    local asset = self.trailers[id]
    local bay = asset and asset.bay
    if not bay then return end
    return { x = bay.x, y = bay.y, cx = bay.x, cy = bay.y, heading = bay.heading,
      speed = 0, halfWidth = 1.3, halfLength = 6 }
  end
  return c, g
end

local function parked(c, g, model, slot, fifthWheel)
  local bay = bays[slot]
  local config = 'vehicles/' .. model .. '/base.pc'
  local id = g:spawnTrailer(model, config)
  local record = { model = model, name = model, config = config, paid = 6000, at = 'base', stored = true,
    maxKg = model == 'dryvan' and 22400 or nil, assetId = 'asset-' .. slot,
    parking = { id = 'asset-' .. slot, bay = bay.id, x = bay.x, y = bay.y, heading = bay.heading } }
  g.trailers[id].bay = bay
  if fifthWheel then g.trailers[id].fitted.hitch = 'lead_fifthwheel' end
  if model == 'tanker' then g.trailers[id].loadVolume = { name = 'Load Volume', max = 34000, value = 0 } end
  T.check(c:adoptDepotAsset(record, id), 'owned ' .. model .. ' is already physical in its bay')
  return id, record
end

do
  local c, g = depotCareer()
  local tanker, first = parked(c, g, 'tanker', 1)
  local van, second = parked(c, g, 'dryvan', 2)
  c.trailer, c.spareTrailers = first, { second }
  c:couplerChanged(1, tanker, true)
  T.check(c:reconcileDepotCoupling(), 'single physical tanker registers')
  T.eq(c:trailerSpace().litres, 34000, 'single tanker capacity follows the owned trailer')
  c:couplerChanged(1, tanker, false)
  c:couplerChanged(1, van, true)
  T.check(c:reconcileDepotCoupling(), 'coupling another owned trailer switches without a Garage action')
  T.eq(c.trailer, second, 'the physical dry van becomes the commercial lead')
  T.eq(c:trailerSpace().slots, 4096, 'the active cargo capacity changes to the dry van')
  T.eq(c:trailerSpace().maxKg, 22400, 'the dry van retains its payload limit')
  T.check(first.stored and g:exists(tanker), 'the former tanker remains owned and physically parked')
end

do
  local c, g = depotCareer()
  local van, lead = parked(c, g, 'dryvan', 1)
  local dolly, converter = parked(c, g, 'dolly', 2)
  local tanker, tail = parked(c, g, 'tanker', 3)
  c.trailer, c.spareTrailers = lead, { converter, tail }
  c.lastDamage = { id = c.ownedParts.id, damage = workshop.SERIOUS_DAMAGE + 1 }
  c.owedDamage = 2524
  T.check(c:seriousCrash(), 'the vehicle has the same serious-crash state as the reported session')
  function c.odometer:stopped() return false end
  c:couplerChanged(tanker, dolly, true)
  c:couplerChanged(dolly, van, true)
  c:couplerChanged(1, van, true)
  T.eq(#c:connectedDepotRig().pending, 3, 'complete owned connected equipment starts pending commercial registration')
  local balance, nextId = c.profile.progression.balance, g.nextTrailerId
  T.check(c:reconcileDepotCoupling(), 'the whole A-double registers in one pass despite the outstanding repair')
  T.eq(c.trailerOut.id, van, 'dry van is the commercial lead')
  T.eq(c.train[1].out.id, dolly, 'the dolly with both couplings registers')
  T.eq(c.train[2].out.id, tanker, 'the tanker registers behind the dolly')
  T.eq(c.train[1].t, converter, 'registration retains the owned dolly record')
  T.eq(c.train[2].t, tail, 'registration retains the owned tanker record')
  T.eq(#c.spareTrailers, 0, 'commercial trailers leave the parked list')
  T.eq(c:trailerSpace().slots, 4096, 'A-double retains the lead cargo slots')
  T.eq(c:trailerSpace().litres, 34000, 'A-double includes the second trailer capacity')
  T.eq(c:depotExtraRigProblem(), nil, 'supported equipment clears the warning')
  T.eq(c.owedDamage, 2524, 'registration does not settle the repair bill')
  c:couplerChanged(dolly, van, true)
  c:couplerChanged(tanker, dolly, true)
  T.check(not c:reconcileDepotCoupling(), 'repeated coupling events do not register duplicates')
  T.eq(g.nextTrailerId, nextId, 'physical registration creates no duplicate vehicle')
  T.eq(c.profile.progression.balance, balance, 'physical registration is not a delivery')
  c:couplerChanged(tanker, 9999, true)
  T.eq(#c:connectedDepotRig().extra, 1, 'additional unowned equipment is still recognised as non-commercial')
  T.eq(c:trailerSpace().litres, 34000, 'unsupported equipment adds no commercial space')
  T.check(c:connectedDepotRig().graph[tanker][9999], 'unsupported equipment stays connected')
  c:couplerChanged(tanker, 9999, false)
  local extra, spare = parked(c, g, 'dryvan', 4)
  c.spareTrailers[1] = spare
  c:couplerChanged(tanker, extra, true)
  T.check(not c:reconcileDepotCoupling(), 'an owned third trailer still exceeds the commercial limit')
  T.eq(#c:connectedDepotRig().extra, 1, 'the owned third trailer is reported as extra')
  T.eq(c:trailerSpace().slots, 4096, 'the extra owned dry van grants no additional cargo capacity')
  T.check(spare.stored and g:exists(extra) and c:connectedDepotRig().graph[tanker][extra],
    'unsupported attached ownership and the physical connection remain intact')
end

do
  local c, g = depotCareer()
  local van, lead = parked(c, g, 'dryvan', 1, true)
  local tanker, tail = parked(c, g, 'tanker', 2)
  c.trailer, c.spareTrailers = lead, { tail }
  c:couplerChanged(1, van, true)
  T.check(c:reconcileDepotCoupling(), 'first B-double component registers incrementally')
  c:couplerChanged(van, tanker, true)
  T.check(c:reconcileDepotCoupling(), 'a compatible lead fifth wheel registers the second trailer directly')
  T.eq(c.train[1].out.id, tanker, 'B-double has the same physical second trailer')
  T.eq(#c.train, 1, 'B-double requires no dolly')
end

do
  local c, g = depotCareer()
  local van, lead = parked(c, g, 'dryvan', 1)
  local dolly, converter = parked(c, g, 'dolly', 2)
  local tanker, tail = parked(c, g, 'tanker', 3)
  c.trailer, c.spareTrailers = lead, { converter, tail }
  c:couplerChanged(1, van, true)
  c:reconcileDepotCoupling()
  c:couplerChanged(van, dolly, true)
  local load = { good = 'bricks', units = 10, trailerUnits = 10, pay = 300 }
  c.load = load
  T.check(not c:reconcileDepotCoupling(), 'automatic registration preserves the equipment allocated to a loaded delivery')
  T.check(not c:addToRig(1, true), 'the manual fallback uses the same cargo restriction')
  T.eq(c.load, load, 'the active load and reward remain the same')
  T.check(converter.stored and g:exists(dolly), 'blocked registration preserves ownership and the live connection')
  T.eq(c:trailerSpace().litres, 0, 'unregistered equipment does not add capacity')
  c.load = nil
  local balance, nextId = c.profile.progression.balance, g.nextTrailerId
  T.check(c:addToRig(1, true), 'manual delivery reconciles an already connected dolly')
  T.eq(c.train[1].out.id, dolly, 'manual fallback reuses the connected object')
  T.eq(g.nextTrailerId, nextId, 'manual reconciliation does not spawn a duplicate')
  T.eq(c.profile.progression.balance, balance, 'manual reconciliation does not charge delivery')
  c:couplerChanged(dolly, tanker, true)
  T.check(c:reconcileDepotCoupling(), 'automatic incremental assembly adds the final trailer')
  T.eq(c.train[2].out.id, tanker, 'manual and automatic registration share the commercial chain')
end

T.done('Native depot coupling and commercial rig registration')
