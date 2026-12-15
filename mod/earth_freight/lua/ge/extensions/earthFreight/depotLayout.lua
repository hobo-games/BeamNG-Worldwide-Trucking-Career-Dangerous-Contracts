-- Metres in a depot-local frame. +Y is the heading that was saved with the base.
local location = require('earthFreight/location')
local designs = require('earthFreight/depotDesigns')
local cfg=require("earthFreight/infrastructureConfig")
local M = {
  VERSION = designs.standard[designs.DEFAULT] and 4 or 3, MAX_CONNECTION = 118, HALF_WIDTH = 74, HALF_LENGTH = 75, DEPTH = 5, SHOULDER = 4, RAMP_HALF = 12, RAMP_LENGTH = 42,
  SAMPLE_SPACING = 4, MAX_RELIEF = 4, SLAB_CLEARANCE = 0.20, OBSTRUCTION = 0.25,
  ROAD_GRADE = 0.085, GRADE_CHANGE = 0.045, MAX_GRADE = 0.10, MAX_CROSS_GRADE = 0.06, EDGE_TOLERANCE = 0.12, LOAD_RADIUS = cfg.staticIn, UNLOAD_RADIUS = cfg.staticOut,
  BAY_LENGTH = 28, BAY_WIDTH = 6, WAREHOUSE_HALF_WIDTH = 14, WAREHOUSE_HALF_LENGTH = 18,
  DOOR_WIDTH = 10, DOOR_HEIGHT = 6.5, ROOF_HEIGHT = 8, RAMP_LANES = 4,
}

function M.halfLength(count)
  return math.max(M.HALF_LENGTH, math.ceil(count / 2) * M.BAY_WIDTH / 2 + 38)
end

function M.design(id, version)
  local choices = version == 4 and designs.standard or version == 3 and designs.compact or designs
  return type(id) == 'string' and choices[id] and choices[id].id == id and choices[id] or nil
end

local shortened=setmetatable({},{__mode='k'})
function M.shorten(d)
  if shortened[d] then return shortened[d] end
  local copy = {}
  for k,v in pairs(d) do copy[k]=v end
  copy.ramps={}
  for i,r in ipairs(d.ramps) do
    local ramp={}
    for k,v in pairs(r) do ramp[k]=v end
    ramp.length=math.min(12,r.length)
    copy.ramps[i]=ramp
  end
  shortened[d]=copy
  return copy
end

-- Only the compact approach parameters are persisted. Templates stay immutable.
function M.mouthOffsets(r)
  local h=r.width/2
  return {-h-M.SHOULDER,-h,-h/2,0,h/2,h,h+M.SHOULDER}
end

function M.withAccess(d,access,depth)
  if not d or type(access)~='table' or #access<1 or #access>2
      or not location.finite(depth) or depth<M.DEPTH or depth>2*M.DEPTH then return end
  local result={ramps={},access={},depth=depth}
  for k,v in pairs(d) do if k~='ramps' then result[k]=v end end
  local seen={}
  for i,a in ipairs(access) do
    if type(a)~='table' or not d.ramps[a.index] or seen[a.index]
        or not location.finite(a.length) or not location.finite(a.shift) or not location.finite(a.skew)
        or a.length<12 or a.length>M.RAMP_LENGTH+M.MAX_CONNECTION or math.abs(a.skew)>0.85
        or a.length-math.abs(a.skew)*(d.ramps[a.index].width/2+M.SHOULDER)<10
        or math.abs(a.shift)>math.min(a.length/4,a.length^2/360) then return end
    local r={}
    for k,v in pairs(d.ramps[a.index]) do r[k]=v end
    r.length,r.shift,r.skew,r.standard=a.length,a.shift,a.skew,a.standard==true or nil
    if a.mouth then
      if type(a.mouth)~='table' or #a.mouth~=7 then return end
      r.mouth={}
      for j,x in ipairs(M.mouthOffsets(r)) do
        local y=a.mouth[j]
        if not location.finite(y) or y<10 or math.abs(y-a.length-a.skew*x)>2.5 then return end
        r.mouth[j]=y
      end
    end
    if a.profile then
      if type(a.profile)~='table' or #a.profile<13 or #a.profile>49 then return end
      r.profile={}
      for j,lift in ipairs(a.profile) do
        if not location.finite(lift) or lift<0 or lift>10 or ((j==1 or j==#a.profile) and lift~=0) then return end
        r.profile[j]=lift
      end
    end
    result.ramps[i],seen[a.index]=r,true
    result.access[i]={width=r.width,index=a.index,length=a.length,shift=a.shift,skew=a.skew,standard=r.standard,profile=r.profile,mouth=r.mouth}
  end
  local first=result.ramps[1]
  result.entrance={x=first.x,y=first.y}
  return result
end

function M.savedTemplate(data)
  local d=data and data.version ~= 1 and M.design(data.layout, data.version) or nil
  if d and data.access~=nil then
    -- Pre-8.1 toe heights and mouth samples were measured across a 24 m deck.
    if d.capacity and type(data.access)=='table' and type(data.access[1])=='table'
        and (data.access[1].width or 24)==24 and d.ramps[1].width~=24 then
      local original=d
      d={ramps={}}
      for k,v in pairs(original) do if k~='ramps' then d[k]=v end end
      for i,r in ipairs(original.ramps) do
        local copy={}
        for k,v in pairs(r) do copy[k]=v end
        copy.width=24
        d.ramps[i]=copy
      end
    end
  end
  return d
end

function M.savedDesign(data)
  local d=M.savedTemplate(data)
  if d and data.access~=nil then return M.withAccess(d,data.access,data.depth) end
  return d and data.short and M.shorten(d) or d
end

function M.price(d)
  if not d then return end
  local capacity,cost=d.capacity,d.infrastructureCost
  -- Standalone legacy catalogues have only the original fleet-sized pad.
  -- Never offer those layouts alongside the current purchasable designs.
  if not capacity and designs.DEFAULT=='classic' then
    capacity=require('earthFreight/fleet').BOUGHT_SLOTS * require('earthFreight/home').CORP_MAX
    cost=0
  end
  if capacity and cost then return capacity*cfg.bayValue+cost end
end

function M.options()
  local choices = {}
  for _, id in ipairs(designs.ORDER) do
    local d = M.design(id, M.VERSION)
    if d then choices[#choices + 1] = { id = id, name = d.name, size=d.size, price=M.price(d), capacity=d.capacity, preview=d.preview or d.id, description = d.description, width = d.width, length = d.length } end
  end
  return choices
end

M.DEFAULT = designs.DEFAULT

function M.clean(p)
  if type(p) ~= 'table' or (p.version ~= 1 and p.version ~= 2 and p.version ~= 3 and p.version ~= 4) or not location.finite(p.heading)
      or p.heading < 0 or p.heading >= 360 or not location.finite(p.height) or math.abs(p.height) > 12000
      or not location.finite(p.bays) or p.bays < 1 or p.bays > 60 or p.bays % 1 ~= 0 then return nil end
  local d = M.savedDesign(p)
  if d and d.capacity and p.bays~=d.capacity then return nil end
  if p.version ~= 1 and not d then return nil end
  local ramps = M.ramps(p.bays, d or nil)
  local result = { parkingRevision=p.parkingRevision==81 and 81 or nil, short = p.short==true or nil, version = p.version, layout = d and d.id or nil, heading = p.heading, height = p.height, bays = p.bays, toes = {} }
  if d and d.access then result.access,result.depth,result.drivewayVersion=d.access,d.depth,p.drivewayVersion==7 and 7 or nil end
  if p.identityLayout and type(p.identityLayout)=='string' and p.identityLayout:match('^[a-z]+$') and location.finite(p.identityVersion) then
    result.identityLayout,result.identityVersion=p.identityLayout,p.identityVersion
  end
  for side, ramp in ipairs(ramps) do
    local row = type(p.toes) == 'table' and p.toes[side]
    if type(row) ~= 'table' then return nil end
    result.toes[side] = {}
    for i = 1, M.RAMP_LANES + 1 do
      local z = row[i]
      if not location.finite(z) or math.abs(z) > ramp.length * M.MAX_GRADE then return nil end
      result.toes[side][i] = z
    end
  end
  local a=p.arrival
  if type(a)=='table' and location.finite(a.radius) and a.radius>=7 and a.radius<=40 and a.radius%1==0
      and location.finite(a.index) and a.index>=1 and a.index<=256 and a.index%1==0 then
    result.arrival={radius=a.radius,index=a.index}
  end
  if d and p.connection ~= nil then
    local road = p.connection
    if type(road) ~= 'table' or type(road.ramp) ~= 'number' or not ramps[road.ramp]
        or type(road.sections) ~= 'table' or #road.sections < 2 or #road.sections > 28 then return nil end
    result.connection = { ramp = road.ramp, sections = {} }
    local function cleanPoint(v)
      local limit = math.max(d.width, d.length) / 2 + M.RAMP_LENGTH + M.MAX_CONNECTION + 15
      if type(v) ~= 'table' or not location.finite(v.x) or not location.finite(v.y) or not location.finite(v.z)
          or math.abs(v.x) > limit or math.abs(v.y) > limit or math.abs(v.z) > 16 then return end
      return { x = v.x, y = v.y, z = v.z }
    end
    for i, section in ipairs(road.sections) do
      if type(section) ~= 'table' then return nil end
      local row = {}
      for lane = 1, M.RAMP_LANES + 1 do
        row[lane] = cleanPoint(section[lane])
        if not row[lane] then return nil end
      end
      result.connection.sections[i] = row
    end
  end
  return result
end

function M.frame(x, y, z, heading)
  local angle = math.rad(heading)
  return { x = x, y = y, z = z, c = math.cos(angle), s = math.sin(angle) }
end

function M.world(f, x, y, z)
  return f.x + f.c * x + f.s * y, f.y - f.s * x + f.c * y, f.z + (z or 0)
end

function M.localPoint(f, x, y)
  local dx, dy = x - f.x, y - f.y
  return f.c * dx - f.s * dy, f.s * dx + f.c * dy
end

function M.geographicLocal(property, p)
  local metres = location.distance(property, p)
  if not metres then return end
  local azimuth = location.bearing(property, p) or property.depot.heading
  local heading = math.rad(azimuth - property.depot.heading)
  return math.sin(heading) * metres, math.cos(heading) * metres
end

function M.geographicPoint(property, x, y)
  return location.destination(property, property.depot.heading + math.deg(math.atan2(x, y)), math.sqrt(x*x + y*y))
end

function M.distanceToFootprint(property, p)
  local x, y = M.geographicLocal(property, p)
  if not x then return end
  local b = property.depot
  local closest = math.huge
  for _, r in ipairs(M.rectangles(b.bays, M.savedDesign(b))) do
    local dx, dy = math.max(r[1] - x, 0, x - r[3]), math.max(r[2] - y, 0, y - r[4])
    closest = math.min(closest, math.sqrt(dx*dx + dy*dy))
  end
  return closest
end

-- A staging point beyond a ramp leaves room for the stock trailer restore to run behind the tractor.
function M.resumeApproaches(property, saved)
  local b, candidates = property.depot, {}
  for _, ramp in ipairs(M.ramps(b.bays, M.savedDesign(b))) do
    local f = M.rampFrame(ramp)
    for _, across in ipairs({ 0, -18, 18 }) do
      local x, y = M.world(f, across, ramp.length + 52)
      local p = M.geographicPoint(property, x, y)
      candidates[#candidates + 1] = { point = p, ramp = ramp.id, distance = location.distance(saved, p) }
    end
  end
  table.sort(candidates, function(a, b)
    if a.distance ~= b.distance then return a.distance < b.distance end
    return a.ramp < b.ramp
  end)
  return candidates
end

function M.dimensions(count, d)
  if d then return d.width / 2, d.length / 2 end
  return M.HALF_WIDTH, M.halfLength(count)
end

function M.ramps(count, d)
  if d then return d.ramps end
  local y = M.halfLength(count)
  return {
    { id = 'south', x = 0, y = -y, heading = 180, width = 2 * M.RAMP_HALF, length = M.RAMP_LENGTH },
    { id = 'north', x = 0, y = y, heading = 0, width = 2 * M.RAMP_HALF, length = M.RAMP_LENGTH },
  }
end

function M.rampFrame(ramp)
  return M.frame(ramp.x, ramp.y, 0, ramp.heading)
end

-- Edge runs leave each ramp its full width and an extra metre on both sides.
function M.fence(count, d)
  local w, h = M.dimensions(count, d)
  local edges = {
    { x = -w, y = -h, heading = 90, length = 2*w, id = 'south' },
    { x = w, y = h, heading = 270, length = 2*w, id = 'north' },
    { x = -w, y = h, heading = 180, length = 2*h, id = 'west' },
    { x = w, y = -h, heading = 0, length = 2*h, id = 'east' },
  }
  local lines = {}
  for _, e in ipairs(edges) do
    local f = M.frame(e.x, e.y, 0, e.heading)
    local start = 0
    for _, ramp in ipairs(M.ramps(count, d)) do
      if e.id == ramp.id then
        local _, m = M.localPoint(f, ramp.x, ramp.y)
        local before = math.max(0, m - ramp.width/2 - 1)
        if before > 0 then
          lines[#lines + 1] = { x = e.x, y = e.y, heading = e.heading, length = before }
        end
        start = math.min(e.length, m + ramp.width/2 + 1)
        break
      end
    end
    if start < e.length then
      local x, y = M.world(f, 0, start)
      lines[#lines + 1] = { x = x, y = y, heading = e.heading, length = e.length - start }
    end
  end
  return lines
end

-- Smooth lateral shift with parallel end tangents. Skew trims the toe to the road edge.
function M.reach(r,x)
  if not r.mouth then return r.length+(r.skew or 0)*x end
  local h=r.width/2
  local u=x < -h and 1+(x+h)/M.SHOULDER or x>h and 5+(x-h)/M.SHOULDER or 3+2*x/h
  local i=math.max(0,math.min(5,math.floor(u)))
  return r.mouth[i+1]+(r.mouth[i+2]-r.mouth[i+1])*(u-i)
end

function M.path(r,x,t)
  return x+(r.shift or 0)*t*t*(3-2*t), M.reach(r,x)*t
end

function M.rectangles(count, d)
  local x, y = M.dimensions(count, d)
  local rects = { { -x, -y, x, y } }
  for _, ramp in ipairs(M.ramps(count, d)) do
    local f, half = M.rampFrame(ramp), ramp.width / 2 + M.SHOULDER
    local steps=ramp.shift and 12 or 1
    for j=1,steps do
      local bounds={math.huge,math.huge,-math.huge,-math.huge}
      for _,t in ipairs({(j-1)/steps,j/steps}) do
        for _,u in ipairs(ramp.mouth and M.mouthOffsets(ramp) or {-half,half}) do
          local x,y=M.world(f,M.path(ramp,u,t))
          bounds[1],bounds[2]=math.min(bounds[1],x),math.min(bounds[2],y)
          bounds[3],bounds[4]=math.max(bounds[3],x),math.max(bounds[4],y)
        end
      end
      rects[#rects+1]=bounds
    end
  end
  return rects
end

function M.radius(count, d, connection)
  local radius = 0
  for _, r in ipairs(M.rectangles(count, d)) do
    radius = math.max(radius, math.sqrt(math.max(r[1]^2, r[3]^2) + math.max(r[2]^2, r[4]^2)))
  end
  return radius + (connection and M.MAX_CONNECTION + 15 or 0)
end

local function within(r, x, y, pad)
  return x >= r[1] - pad and x <= r[3] + pad and y >= r[2] - pad and y <= r[4] + pad
end

function M.contains(rects, x, y, pad)
  for _, r in ipairs(rects) do
    if within(r, x, y, pad or 0) then return true end
  end
  return false
end

-- Clip a segment against an axis-aligned rectangle, including boundary touch.
local function clip(low, high, start, delta, first, last)
  if math.abs(delta) < 1e-8 then
    if start < low or start > high then return end
    return first, last
  end
  local a, b = (low - start) / delta, (high - start) / delta
  first, last = math.max(first, math.min(a, b)), math.min(last, math.max(a, b))
  if first <= last then return first, last end
end

function M.segment(rects, ax, ay, bx, by, pad)
  for _, r in ipairs(rects) do
    local first, last = clip(r[1] - pad, r[3] + pad, ax, bx - ax, 0, 1)
    if first and clip(r[2] - pad, r[4] + pad, ay, by - ay, first, last) then return true end
  end
  return false
end

function M.overlaps(rects, ring)
  for i, a in ipairs(ring) do
    local b = ring[i % #ring + 1]
    if M.segment(rects, a.x, a.y, b.x, b.y, 1) then return true end
  end
  -- A large building may contain an entire rectangle without touching its perimeter.
  for _, r in ipairs(rects) do
    local x, y = (r[1] + r[3]) / 2, (r[2] + r[4]) / 2
    local inside = false
    for i, a in ipairs(ring) do
      local b = ring[i % #ring + 1]
      if (a.y > y) ~= (b.y > y) and x < a.x + (b.x - a.x) * (y - a.y) / (b.y - a.y) then inside = not inside end
    end
    if inside then return true end
  end
  return false
end

function M.parking(count, d)
  local result = {}
  if d then
    count=d.capacity or count
    for block, row in ipairs(d.parking) do
      local n = math.floor(count / #d.parking) + (block <= count % #d.parking and 1 or 0)
      for i = 1, n do
        result[#result + 1] = { id = string.format('%s-%02d', row.id, i), x = row.x + row.dx * (i - 1),
          y = row.y + row.dy * (i - 1), heading = row.heading, width = 6, length = 30, vehicleClass = 'semi' }
      end
    end
    return result
  end
  for i = 1, count do
    local side = i % 2 == 1 and -1 or 1
    local row = math.floor((i + 1) / 2)
    result[i] = { id = string.format('%s-%02d', side < 0 and 'W' or 'E', row),
      x = side * (M.HALF_WIDTH - 2 - M.BAY_LENGTH / 2),
      y = (row - 0.5 - math.ceil(count / 2) / 2) * M.BAY_WIDTH,
      heading = side < 0 and 90 or 270, length = M.BAY_LENGTH, width = M.BAY_WIDTH }
  end
  return result
end

function M.homeIdentity(property)
  if not property or not property.depot then return nil end
  return string.format('%.7f/%.7f/%s/%d', property.latitude, property.longitude,
    property.depot.identityLayout or property.depot.layout or 'legacy', property.depot.identityVersion or property.depot.version or 2)
end

-- Micro has no assembly lane. Its centre aisle is clear between the workshop
-- fittings. Only reuse a measured solo position wholly inside that corridor.
function M.microResumePads(property, saved)
  if not (saved.heading and saved.rigLength and saved.rigWidth) then return {} end
  local x, y = M.geographicLocal(property, saved)
  local heading = (saved.heading - property.depot.heading) % 360
  local f = M.frame(x, y, 0, heading)
  local half, side = saved.rigLength / 2 + 0.7, saved.rigWidth / 2 + 0.5
  if math.abs(x) + math.abs(f.c)*side + math.abs(f.s)*half > 4.5
      or math.abs(y) + math.abs(f.s)*side + math.abs(f.c)*half > 20 then return {} end
  return {{point = location.copy(saved), x = x, y = y, heading = heading,
    length = half, front = half, width = saved.rigWidth, solo = true}}
end

function M.homePads(property, length, width)
  local d = M.savedDesign(property and property.depot)
  if not d or not d.assembly then return {} end
  local a = d.assembly
  length, width = length or a.length - 14, width or math.min(a.width / 2,a.width-6)
  if width > a.width - 6 or length > a.length - 14 then return {} end
  local front = M.frame(a.x, a.y, 0, a.heading)
  local pads = {}
  local spawn = d.schema and a.spawns and a.spawns[1]
  if spawn then
    local x,y=M.localPoint(front,spawn.x,spawn.y)
    if math.abs(x)+width/2+1<=a.width/2 and y+5<=a.length/2 and y-length>=-a.length/2 then
      pads[1]={x=spawn.x,y=spawn.y,heading=spawn.heading,point=M.geographicPoint(property,spawn.x,spawn.y),length=length,width=width}
    end
  end
  for _, offset in ipairs({ 0, -4, 4 }) do
    local x, y = M.world(front, offset, a.length / 2 - 9)
    if math.abs(offset)+width/2+1<=a.width/2 then
      pads[#pads + 1] = { x = x, y = y, heading = a.heading, point = M.geographicPoint(property, x, y), length = length, width = width }
    end
  end
  return pads
end

function M.deckAt(f, data, x, y, design)
  local d = design or M.savedDesign(data)
  local x0, y0 = M.localPoint(f, x, y)
  local w, h = M.dimensions(data.bays, d)
  if math.abs(x0) <= w and math.abs(y0) <= h then return f.z end
  for side, ramp in ipairs(M.ramps(data.bays, d)) do
    local across, along = M.localPoint(M.rampFrame(ramp), x0, y0)
    if ramp.shift then
      local u=across
      for _=1,6 do
        local t=along/M.reach(ramp,u)
        u=across-ramp.shift*t*t*(3-2*t)
      end
      across,along=u,along*ramp.length/M.reach(ramp,u)
    end
    if math.abs(across) <= ramp.width / 2 and along >= 0 and along <= ramp.length then
      if not d and side == 1 then across = -across end
      return f.z + M.rampZ(data.toes[side], across, along / ramp.length, ramp.width,ramp.profile)
    end
  end
end

local function travel(t)
  -- Feather the first and last sixth of the ramp so both transitions flatten out.
  local edge = 1 / 6
  local scale = 1 - edge
  if t < edge then return t * t / (2 * edge * scale) end
  if t > 1 - edge then return 1 - (1 - t) ^ 2 / (2 * edge * scale) end
  return (t - edge / 2) / scale
end

function M.rampZ(toes, x, t, width, profile)
  width = width or 2 * M.RAMP_HALF
  local u = math.max(0, math.min(M.RAMP_LANES, (x + width / 2) * M.RAMP_LANES / width))
  local i = math.min(math.floor(u), M.RAMP_LANES - 1)
  local lift=0
  if profile then
    local v=math.max(0,math.min(1,t))*(#profile-1)
    local j=math.min(#profile-2,math.floor(v))
    lift=profile[j+1]+(profile[j+2]-profile[j+1])*(v-j)
  end
  return lift+(toes[i + 1] + (toes[i + 2] - toes[i + 1]) * (u - i)) * travel(t)
end

-- Sample both verges at exactly the longitudinal mesh stations.
function M.shoulders(count,d,slab,toes,sample,strict)
  local rows={}
  for i,r in ipairs(M.ramps(count,d)) do
    local f=M.rampFrame(r)
    rows[i]={}
    for _,sign in ipairs({-1,1}) do
      local row={}
      rows[i][sign]=row
      local edge=r.width/2*sign
      local steps=r.profile and #r.profile-1 or 12
      for j=0,steps do
        local x,y=M.world(f,M.path(r,edge+sign*M.SHOULDER,j/steps))
        local z,why=sample(x,y,j==steps and r.roadHeights and r.roadHeights[sign<0 and 0 or 10])
        local inner=M.rampZ(toes[i],not d and i==1 and -edge or edge,j/steps,r.width,r.profile)
        if strict and not z then return nil,why end
        local outer=z and z-slab-0.025 or toes[i][sign<0 and 1 or #toes[i]]
        if r.shift then outer=math.max(outer,inner-M.SHOULDER*0.25) end
        if strict and d and math.abs(outer-inner)>M.SHOULDER*0.25 then return nil,'Driveway shoulder is too steep.' end
        row[j+1]=outer
      end
    end
  end
  return rows
end

-- Only used after the original feathered surface fails. Project shared
-- section lifts onto every lane's grade and change-of-grade bounds. A crest
-- may need its neighbours lifted too. Both end seams remain pinned.
local function smoothLift(r,toe,lift)
  local n=#lift
  local bounds={}
  -- All lanes share one lift. Keep the tightest bound per direction.
  local function constrain(j,a,b,c,limit)
    if j<=3 then a=0 end
    if j==2 then b=0 end
    if j==n then c=0 end
    bounds[#bounds+1]={i=math.max(1,j-2),j=j-1,k=j,a=a,b=b,c=c,
      norm=a*a+b*b+c*c,limit=limit}
  end
  for j=2,n do
    local change=travel((j-1)/(n-1))-travel((j-2)/(n-1))
    local previous=j>2 and travel((j-2)/(n-1))-travel((j-3)/(n-1)) or 0
    local limit=(j==2 or j==n) and M.GRADE_CHANGE or M.ROAD_GRADE
    for sign=-1,1,2 do
      local slope,bend=math.huge,math.huge
      for lane=0,M.RAMP_LANES do
        local x=r.width*(lane/M.RAMP_LANES-0.5)
        local step=M.reach(r,x)/(n-1)
        local z=sign*toe[lane+1]
        slope=math.min(slope,step*(limit-0.0001)-z*change)
        bend=math.min(bend,step*(M.GRADE_CHANGE-0.0001)-z*(change-previous))
      end
      constrain(j,0,-sign,sign,slope)
      if j>2 then constrain(j,sign,-2*sign,sign,bend) end
    end
  end
  local floor={unpack(lift)}
  for pass=1,48 do
    local worst=0
    for _,b in ipairs(bounds) do
      local i,j,k=b.i,b.j,b.k
      local excess=b.a*lift[i]+b.b*lift[j]+b.c*lift[k]-b.limit
      if excess>0 then
        worst=math.max(worst,excess)
        local delta=excess/b.norm
        lift[i]=math.max(floor[i],lift[i]-delta*b.a)
        lift[j]=math.max(floor[j],lift[j]-delta*b.b)
        lift[k]=math.max(floor[k],lift[k]-delta*b.c)
      end
    end
    if worst<0.00001 then break end
  end
end

-- The separate terrain and static-collision readings catch obstructions even when no footprint is mapped.
function M.grade(count, sample, d, preview, fixedSlab, originalOnly)
  local width, half = M.dimensions(count, d)
  local minZ, maxZ = math.huge, -math.huge
  local obstruction,highestHit,lowestGround
  local function inspect(x, y, roadZ, fitting, deck)
    local ground, surface, wet = sample(x, y, fixedSlab and roadZ)
    if wet then
      obstruction={category='water',x=x,y=y,surface=ground}
      return nil,'Water crosses the construction area.'
    end
    if not ground or not surface or surface < ground - M.OBSTRUCTION then return nil, 'Waiting for collision terrain.' end
    if d and d.access then lowestGround=math.min(lowestGround or ground,ground) end
    if d and d.access and math.abs(x)<=width+0.001 and math.abs(y)<=half+0.001 then
      if not highestHit or surface>highestHit.surface then
        highestHit={category='unclassified static collision',x=x,y=y,ground=ground,surface=surface}
      end
      return ground
    end
    if roadZ and math.abs(surface-roadZ)<0.15 and surface-ground<=0.6 then return math.max(ground,surface) end
    if surface - ground > M.OBSTRUCTION then
      -- With an existing slab, fit to terrain first. Revisit every interior
      -- sample against the finished profile before accepting the corridor.
      if fixedSlab and (fitting or deck and surface<=deck-0.045) then return ground end
      obstruction = { category = 'unclassified static collision', x = x, y = y, ground = ground, surface = surface }
      if deck then
        return nil,string.format('Unmatched static hit at local %.2f, %.2f. %.2f m above ground, %+.2f m relative to driveway.',
          x,y,surface-ground,surface-deck)
      end
      return nil, string.format('Static collision above the ground by %.2f m at local %.0f, %.0f. Check the marked object.',surface-ground,x,y)
    end
    return math.max(ground,surface)
  end
  -- The graph locates the edge. Collision supplies its actual finish.
  -- Intersect the feasible height bands before committing either gate.
  local roadToes,preferred,low,high={},nil,-math.huge,math.huge
  for side,r in ipairs(M.ramps(count,d)) do
    if r.shift and not r.standard then
      local f,dx=M.rampFrame(r),r.width/M.RAMP_LANES
      local row,sum={},0
      for i=0,M.RAMP_LANES do
        local across=i*dx-r.width/2
        local x,y=M.world(f,M.path(r,across,1))
        local expected=r.roadHeights and r.roadHeights[2*i+1]
        local z,why=inspect(x,y,expected)
        if not z then return nil,why,nil,obstruction end
        if expected and math.abs(z+0.005-expected)>1 then
          return nil,'Road edge height does not match collision. Check for a bridge or tunnel.'
        end
        local finish=z+0.005
        if i>0 and math.abs(finish-row[i])>dx*M.MAX_CROSS_GRADE then
          return nil,'Road edge cross slope exceeds the driveway limit.'
        end
        row[i+1],sum=finish,sum+finish
        local rise=M.reach(r,across)*M.ROAD_GRADE*5/6
        low,high=math.max(low,finish-rise),math.min(high,finish+rise)
      end
      roadToes[side]=row
      preferred=preferred or sum/#row
    end
  end
  local spacing = M.SAMPLE_SPACING * (preview and 2 or 1)
  local nx, ny = math.ceil(2 * width / spacing), math.ceil(2 * half / spacing)
  if fixedSlab then
    minZ,maxZ=fixedSlab-d.depth+M.SLAB_CLEARANCE,fixedSlab-0.35
  else
    for i = 0, nx do
      for j = 0, ny do
        local z, why = inspect(-width + i * 2 * width / nx, -half + j * 2 * half / ny)
        if not z then return nil, why, nil, obstruction end
        minZ, maxZ = math.min(minZ, z), math.max(maxZ, z)
      end
    end
  end
  if not (d and d.access) and maxZ - minZ > M.MAX_RELIEF then return nil, 'The slab footprint is too uneven.' end
  local clearance = d and d.schema and maxZ-minZ<0.12 and (maxZ-minZ<0.04 and 0.10 or 0.12) or M.SLAB_CLEARANCE
  -- Recover the POC's 35 cm top allowance for newly planned sites only.
  if d and d.access then clearance=0.35 end
  local floor=maxZ+clearance
  if preferred and not fixedSlab then
    if math.max(floor,low)>high then return nil,'Driveway gradient exceeds the limit at the required foundation height.' end
    high=math.min(high,minZ+2*M.DEPTH-M.SLAB_CLEARANCE)
    if math.max(floor,low)>high then return nil,'Insufficient foundation support within the two-layer depth.' end
    floor=math.max(floor,low,math.min(preferred,high))
  end

  local function fit(slab,refine)
    if highestHit and highestHit.surface>slab-0.045 then
      local h=highestHit
      return nil,string.format('Static collision %.2f m above ground at local %.0f, %.0f (%.2f m relative to finished slab).',
        h.surface-h.ground,h.x,h.y,h.surface-slab),nil,h
    end
    if d and d.access then
      d.depth=fixedSlab and d.depth or math.max(M.DEPTH,slab-minZ+M.SLAB_CLEARANCE)
      if d.depth>2*M.DEPTH then return nil,'Low corner exceeds the two-layer foundation depth.' end
    end
    local toes = {}
    for side, ramp in ipairs(M.ramps(count, d)) do
      local rf, halfRamp = M.rampFrame(ramp), ramp.width / 2
      local dx, toe = ramp.width / M.RAMP_LANES, {}
      local function rampGround(x, along, fitting, deck)
        local across = not d and side == 1 and -x or x
        local px, py = M.world(rf, M.path(ramp,across,along/ramp.length))
        local roadZ
        if ramp.roadHeights and math.abs(along-ramp.length)<0.001 then
          local lane=math.floor((across+halfRamp)*2/dx+1.5)
          roadZ=ramp.roadHeights[lane]
        end
        return inspect(px, py,roadZ,fitting,deck)
      end
      for i = 0, M.RAMP_LANES do
        if roadToes[side] then
          toe[i+1]=roadToes[side][i+1]-slab
        else
          local z,why=rampGround(-halfRamp+i*dx,ramp.length)
          if not z then return nil,why,nil,obstruction end
          toe[i+1]=z-slab-0.025
        end
        if math.abs(toe[i + 1]) > M.MAX_GRADE * (ramp.length-math.abs(ramp.skew or 0)*halfRamp) * (5 / 6)
            or i > 0 and math.abs(toe[i + 1] - toe[i]) > dx * M.MAX_CROSS_GRADE then
          return nil, 'Driveway gradient or cross slope exceeds the limit.'
        end
      end
      local rows, intervals = preview and 6 or 12, preview and M.RAMP_LANES or 2 * M.RAMP_LANES
      if ramp.shift and not ramp.standard then
        -- Keep the feathered grade where it works. Raise entire cross sections
        -- over local crests, smoothing the lift without moving either seam.
        rows=math.max(12,math.ceil((ramp.length+(halfRamp+M.SHOULDER)*math.abs(ramp.skew))/3.7))
        local lift={0}
        for j=1,rows-1 do
          local t=j/rows
          local needed=0
          for i=0,intervals do
            local x=-halfRamp+i*ramp.width/intervals
            local z,why=rampGround(x,ramp.length*t,true)
            if not z then return nil,why,nil,obstruction end
            local cover=math.min(0.065,(1-t)*ramp.length*0.014)
            -- Taper extra cover before the seam. On rising ground the
            -- terrain itself may already consume most of the 4.5% exit.
            if j==rows-1 then
              local limit=slab+M.rampZ(toe,x,1,ramp.width)+(M.GRADE_CHANGE-0.001)*M.reach(ramp,x)/rows
              cover=math.min(cover,math.max(0.005,limit-z))
            end
            needed=math.max(needed,z+cover-slab-M.rampZ(toe,x,t,ramp.width))
          end
          lift[j+1]=needed
        end
        lift[rows+1]=0
        if refine then
          -- Include the actual mesh diagonals between stations. Split
          -- missing cover across movable ends, never moving the road.
          for j=1,rows do
            local a,b=(j-1)/rows,j/rows
            local need=0
            for i=0,intervals do
              local u=-halfRamp+(i-i%2)*ramp.width/intervals
              local v=-halfRamp+(i+i%2)*ramp.width/intervals
              local x,y=M.world(rf,M.path(ramp,u,a))
              local xx,yy=M.world(rf,M.path(ramp,v,b))
              local z,why=inspect((x+xx)/2,(y+yy)/2,nil,true)
              if not z then return nil,why,nil,obstruction end
              local h=(M.rampZ(toe,u,a,ramp.width,lift)+M.rampZ(toe,v,b,ramp.width,lift))/2
              need=math.max(need,z+0.005-slab-h)
            end
            if j>1 then lift[j]=lift[j]+need*(j==rows and 2 or 1) end
            if j<rows then lift[j+1]=lift[j+1]+need*(j==1 and 2 or 1) end
          end
          smoothLift(ramp,toe,lift)
        else
          local step=(ramp.length-(halfRamp+M.SHOULDER)*math.abs(ramp.skew))/rows
          for pass=1,rows do
            for j=2,rows do
              lift[j]=math.max(lift[j],(lift[j-1]+lift[j+1]-step*0.025)/2)
            end
          end
        end
        for lane=0,M.RAMP_LANES do
          local x=-halfRamp+lane*dx
          local last,grade=0,0
          for j=1,rows do
            local h=M.rampZ(toe,x,j/rows,ramp.width,lift)
            local g=(h-last)*rows/M.reach(ramp,x)
            if math.abs(g)>M.ROAD_GRADE or math.abs(g-grade)>M.GRADE_CHANGE or j==rows and math.abs(g)>M.GRADE_CHANGE then
              local issue=math.abs(g)>M.ROAD_GRADE and 'grade exceeds 8.5%' or 'transition exceeds 4.5 percentage points'
              return nil,string.format('%s driveway %s at %.1f m from gate.',ramp.id,issue,j*M.reach(ramp,x)/rows),nil,nil,true
            end
            last,grade=h,g
          end
        end
        ramp.profile,d.access[side].profile=lift,lift
        rows=2*rows
      end
      -- At half stations sample the actual triangle edges. On a curved
      -- approach these differ from the analytic path between mesh rows.
      local function vertex(i,j)
        local u=-halfRamp+i*ramp.width/intervals
        local t=j/rows
        local x,y=M.world(rf,M.path(ramp,u,t))
        return x,y,M.rampZ(toe,u,t,ramp.width,ramp.profile)
      end
      for j = 0, rows do
        local t = j / rows
        for i = 0, intervals do
          local x = -halfRamp + i * ramp.width / intervals
          local deck = slab + M.rampZ(toe, x, t, ramp.width,ramp.profile)
          local z,why
          if ramp.profile and j%2==1 then
            local ax,ay,az=vertex(i-i%2,j-1)
            local bx,by,bz=vertex(i+i%2,j+1)
            deck=slab+(az+bz)/2
            z,why=inspect((ax+bx)/2,(ay+by)/2,nil,false,fixedSlab and deck)
          else
            z,why=rampGround(x,ramp.length*t,false,fixedSlab and deck)
          end
          if not z then return nil, why, nil, obstruction end
          local allowance = ramp.profile and 0 or t >= 0.75 and M.EDGE_TOLERANCE or 0.035
          if z > deck + allowance then return nil, 'Terrain would protrude through the driveway.',nil,nil,true end
          if roadToes[side] and not fixedSlab then
            d.depth=math.max(d.depth,deck-z+M.SLAB_CLEARANCE)
          end
          if deck-z > (d and d.depth or M.DEPTH)-0.15 then return nil,'Insufficient driveway support over a drop.' end
          if t == 1 and math.abs(deck - z) > M.EDGE_TOLERANCE then return nil, 'The driveway edge would leave a lip.' end
        end
      end
      if ramp.standard then
        -- Require a truck-width run-out on natural terrain beyond the toe.
        for i=0,M.RAMP_LANES do
          local last=slab+toe[i+1]
          for step=1,4 do
            local z,why=rampGround(-halfRamp+i*dx,ramp.length+step*3)
            if not z then return nil,why,nil,obstruction end
            if math.abs(z-last)>3*M.MAX_GRADE then return nil,'Drop or steep ground beyond the ramp.' end
            last=z
          end
        end
      end
      toes[side] = toe
    end
    local shoulders,why=M.shoulders(count,d,slab,toes,inspect,true)
    if not shoulders then return nil,why,nil,obstruction end
    -- The wall bottoms share the slab datum, even on sloping approaches.
    -- Include bare ground under raised collision and both outer verges.
    if preferred then
      if not fixedSlab then d.depth=math.max(d.depth,slab-lowestGround+M.SLAB_CLEARANCE) end
      if d.depth>2*M.DEPTH or slab-lowestGround>d.depth-0.15 then
        return nil,'Insufficient driveway support within the available foundation depth.'
      end
    end
    return slab, toes, { shoulders=shoulders, groundMin = minZ, groundMax = maxZ, spacing = spacing, clearance = clearance, roadHeight=preferred }
  end

  -- A local crest may be clearable with a higher gate. Refit both
  -- approaches together, with bounded retries and the same slope limits.
  local raises={0.10,0.25,0.50,high-floor}
  for phase=1,2 do
    local height,initial=fixedSlab or floor
    for pass=1,#raises+1 do
      local z,result,terrain,marker,raise=fit(height,phase==2)
      if z or not raise or not preferred then return z,result,terrain,marker end
      initial=initial or result
      if fixedSlab or height>=high or not raises[pass] then
        if originalOnly or phase==2 then return nil,initial,terrain,marker end
        break
      end
      height=math.min(high,floor+raises[pass])
    end
  end
end

return M
