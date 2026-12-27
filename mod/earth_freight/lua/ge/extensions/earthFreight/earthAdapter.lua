-- The only Earth Freight module permitted to touch BeamNG.Earth. It never loads/enables Earth or
-- replaces any upstream function. It asks where the player vehicle is geographically and which way
-- it points. Its writes are setting Earth's GPS destination when a job is taken and, when the player
-- presses the button, teleporting back to where they last saved (Earth's own teleport, as its map's Go).
-- Not tied to an Earth version: BeamNG.Earth's modding API (beamngEarth_api, version 1, from
-- BeamNG.Earth 1.9.0), whose names its authors keep stable, is asked first. Older Earths, or an API
-- call that fails, fall back to reading Earth's internals: each source is tried in turn and any
-- missing or changed one is skipped, so Earth updates only break Earth Freight if every way changes.
local location = require('earthFreight/location')
local M = {}
-- Earth's GPS destination counts as the one asked for within this many metres.
M.GPS_MATCH_METRES = 100
-- The most points of the GPS route the jobs map is sent: plenty for a line on a small map.
M.MAP_ROUTE_POINTS = 300
-- Earth's rock groups, which its Rocks setting turns off (its settings.lua and trees.lua).
M.ROCK_GROUPS = { 'rock', 'desert_rock' }
-- The jobs board map's satellite tiles: the most asked for at once, and Earth's folder for them (its settings.lua).
M.MAP_TILES_MAX = 64
M.MAP_TILES_DIR = '/temp/beamngEarth/maptiles2/'

local function findCore()
  local core = rawget(_G, 'beamngEarth_core')
  if type(core) == 'table' then return core end
  -- A renamed core extension is still found by its read-only state getter.
  for name, value in pairs(_G) do
    if type(name) == 'string' and name:find('^beamngEarth') and type(value) == 'table'
        and type(value._state) == 'function' then return value end
  end
end

-- BeamNG.Earth's modding API, version 1 only (a new major version may change its names).
local function findApi()
  local api = rawget(_G, 'beamngEarth_api')
  if type(api) ~= 'table' or type(api.version) ~= 'function' then return nil end
  local ok, major = pcall(api.version)
  if ok and major == 1 then return api end
end
M.findApi = findApi

local function defaults()
  return {
    core = findCore,
    api = findApi,
    module = function(name) return package.loaded['beamngEarth/' .. name] end,
    -- Loads one of Earth's modules that is not loaded yet; only asked once Earth's core is found.
    load = function(name) return require('beamngEarth/' .. name) end,
    vehicle = function() return getPlayerVehicle(0) end,
    -- Earth's settings extension, which hands its big map its satellite tiles (mapTiles); not in the modding API.
    settings = function() return rawget(_G, 'beamngEarth_settings') end,
    -- Which way the game's camera looks, for the Street View page; nil if the game cannot say.
    cameraForward = function()
      local f = rawget(_G, 'getCameraForward')
      if type(f) == 'function' then return f() end
    end,
  }
end

local function failed(reason, detail)
  return { valid = false, available = false, reason = reason, detail = detail }
end

local function position(lat, lon)
  local p = { latitude = lat, longitude = lon }
  if location.valid(p) then return p end
end

function M.new(environment)
  local env = environment or defaults()
  local a = {}
  function a:invalidate() end

  -- Each source returns a position or nil; errors from a changed interface are contained.
  local function try(f, ...)
    local ok, lat, lon = pcall(f, ...)
    if ok then return position(lat, lon) end
  end
  -- The API, or nil (none, the wrong version, or the environment cannot say).
  local function api()
    if not env.api then return nil end
    local ok, value = pcall(env.api)
    if ok and type(value) == 'table' then return value end
  end
  -- Calls the API's function name; ok is false when it is missing or raised an error.
  local function call(name, ...)
    local x = api()
    if not x or type(x[name]) ~= 'function' then return false end
    return pcall(x[name], ...)
  end
  -- Resolve the local API on every probe. Earth can load after this adapter.
  function a:placement()
    local ok, st = pcall(function()
      local core = env.core and env.core()
      return core and core._state and core._state()
    end)
    if ok and st and st.pending and st.pending.purpose == 'teleport' then return 'pending' end
    local earth = api()
    if earth and type(earth.ready) == 'function' then
      local available, ready = pcall(earth.ready)
      if not available or not ready then return 'loading' end
    end
    return 'ready'
  end
  function a:colliders(id)
    local earth = api()
    if not earth or type(earth.collisionReady) ~= 'function' then return true end
    local ok, value = pcall(function()
      local p = getObjectByID(id):getPosition()
      return earth.collisionReady(p.x, p.y, 10)
    end)
    return ok and value == true
  end

  local sources = {
    -- BeamNG.Earth's modding API: the player's position now, in its stable form.
    { name = 'api', read = function()
      local ok, pose = call('pose')
      if ok and type(pose) == 'table' and pose.camera ~= true then
        local p = position(pose.lat, pose.lon)
        if p then p.heading, p.speed = pose.heading, pose.speed end
        return p
      end
    end },
    -- Live vehicle position through Earth's current anchor (most accurate, every release so far).
    { name = 'anchor', read = function(st, pos)
      if type(st) == 'table' and type(st.anchor) == 'table' and type(st.anchor.enuToGeodetic) == 'function' and pos then
        return try(st.anchor.enuToGeodetic, st.anchor, pos.x, pos.y, pos.z)
      end
    end },
    -- Earth's own last recorded player position.
    { name = 'player', read = function(st)
      if type(st) == 'table' and type(st.player) == 'table' then
        return position(st.player.lat or st.player.latitude, st.player.lon or st.player.longitude)
      end
    end },
    -- Earth's places helper, used by its settings page.
    { name = 'places', read = function()
      local places = env.module and env.module('places')
      if type(places) == 'table' and type(places.here) == 'function' then return try(places.here) end
    end },
  }

  local function sample()
    local core = env.core()
    if type(core) ~= 'table' and not api() then return failed('earth_missing') end
    local vehicle = env.vehicle()
    if not vehicle then return failed('vehicle_required') end
    local st
    if type(core) == 'table' and type(core._state) == 'function' then
      local ok, value = pcall(core._state)
      if ok then st = value end
    end
    local posOK, pos = pcall(function() return vehicle:getPosition() end)
    if not posOK then pos = nil end
    local current, source
    for _, s in ipairs(sources) do
      current = s.read(st, pos)
      if current then source = s.name; break end
    end
    if not current then return failed('earth_starting') end
    local model
    local pathOK, path = pcall(function() return vehicle:getPath() end)
    if pathOK and type(path) == 'string' then model = path:match('^/?vehicles/([^/\\]+)/?') end
    local idOK, id = pcall(function() return vehicle:getID() end)
    -- Which way the car points, in degrees from north: Earth's world is its anchor's east-north-up
    -- frame, so +y is north (within a fraction of a degree near the anchor).
    local heading
    local dirOK, dir = pcall(function() return vehicle:getDirectionVector() end)
    if location.finite(current.heading) then
      -- The API's heading is already measured from true north.
      heading = (current.heading % 360 + 360) % 360
    elseif dirOK and type(dir) ~= 'nil' and location.finite(dir.x) and location.finite(dir.y) and (dir.x ~= 0 or dir.y ~= 0) then
      heading = (math.deg(math.atan2(dir.x, dir.y)) + 360) % 360
    end
    -- Which way the camera looks, the same way: the orbit camera can look anywhere around the car.
    -- Nil when looking straight up or down, or when the game cannot say.
    local cameraHeading
    local camOK, cam = pcall(function() return env.cameraForward and env.cameraForward() end)
    if camOK and type(cam) ~= 'nil' and location.finite(cam.x) and location.finite(cam.y) and math.abs(cam.x) + math.abs(cam.y) > 0.05 then
      cameraHeading = (math.deg(math.atan2(cam.x, cam.y)) + 360) % 360
    end
    return {
      valid = true, available = true, latitude = current.latitude, longitude = current.longitude,
      source = source, vehicle = { id = idOK and id or nil, model = model }, heading = heading, cameraHeading = cameraHeading,
      speed = location.finite(current.speed) and current.speed >= 0 and current.speed or nil,
    }
  end

  function a:sample()
    local ok, result = pcall(sample)
    if not ok then return failed('earth_interface_error', tostring(result)) end
    return result
  end

  -- Where the car is, by name, as Earth's own status bar at the top of the screen shows it: the
  -- street from Earth's road data, and the town, state and country Earth looks up online. Read
  -- only, from what Earth already has, so it asks nothing new of Earth or the internet. Each part is
  -- a short string or nil; the whole is nil when Earth has none of them (its status bar or online
  -- place names are off, an older Earth, or nothing found yet after a teleport).
  local function clean(value)
    if type(value) ~= 'string' then return nil end
    value = value:gsub('[%c]', ' '):gsub('%s+', ' '):match('^%s*(.-)%s*$')
    if value == '' then return nil end
    if #value > 60 then value = value:sub(1, 60):gsub('[\128-\191]*$', ''):gsub('[\192-\255]$', '') end
    return value
  end
  function a:placeNames()
    local ok, l = call('place')
    if not ok or type(l) ~= 'table' then
      local okCore, core = pcall(env.core)
      if not okCore or type(core) ~= 'table' then return nil end
      local bar = env.module and env.module('statusbar')
      if type(bar) ~= 'table' or type(bar.location) ~= 'function' then return nil end
      ok, l = pcall(bar.location)
      if not ok or type(l) ~= 'table' then return nil end
    end
    local names = { street = clean(l.street), place = clean(l.place), region = clean(l.region), country = clean(l.country) }
    if not (names.street or names.place or names.region or names.country) then return nil end
    return names
  end

  -- Sets Earth's GPS destination: Earth plans a road route there, draws it on its map and puts
  -- the game's route arrows on the road. Guarded like the reads: with no Earth, no GPS module or
  -- a changed setDestination it does nothing and returns false and why. Returns true once called.
  -- Do not overwrite a destination the driver picked after setting the detour.
  function a:destinationMatches(point)
    local ok, g = call('gps')
    return ok and type(g) == 'table' and g.lat and g.lon
      and (location.distance(point, {latitude=g.lat, longitude=g.lon}) or math.huge) < 1
  end

  function a:clearJobDestination(point)
    if self:destinationMatches(point) then
      call('gpsClear')
    end
  end

  -- Satellite tiles for the jobs board's map, the way Earth's own big map gets them. The game's UI can't fetch
  -- anything from the internet, so Earth's server downloads each tile into the game's temp folder and the map shows
  -- the file. list is { { z, x, y }, ... }, most wanted first; Earth asks its server for the missing ones and says
  -- which are there now. Returns { dir = the tiles' folder, ready = { 'sat/z/x/y' or 'satp/z/x/y', ... } }, or nil
  -- when this Earth can't (not running, its server not connected, or changed): the map then stays dark.
  function a:mapTiles(list)
    if type(list) ~= 'table' or not env.settings then return nil end
    local okS, settings = pcall(env.settings)
    if not okS or type(settings) ~= 'table' or type(settings.mapTiles) ~= 'function' then return nil end
    local asked = {}
    for _, t in ipairs(list) do
      local z, x, y = tonumber(type(t) == 'table' and t[1]), tonumber(type(t) == 'table' and t[2]), tonumber(type(t) == 'table' and t[3])
      if z and x and y and z >= 0 and z <= 19 and z == math.floor(z) and x == math.floor(x) and y == math.floor(y) then
        asked[#asked + 1] = { z, x, y, 'sat' }
        if #asked >= M.MAP_TILES_MAX then break end
      end
    end
    local ok, ready = pcall(settings.mapTiles, asked)
    if not ok or type(ready) ~= 'table' then return nil end
    local keys = {}
    for _, k in ipairs(ready) do
      if type(k) == 'string' and (k:find('^sat/%d+/%d+/%d+$') or k:find('^satp/%d+/%d+/%d+$')) then keys[#keys + 1] = k end
    end
    local dir = type(settings.MAP_TILES_DIR) == 'string' and settings.MAP_TILES_DIR:find('^/temp/') and settings.MAP_TILES_DIR or M.MAP_TILES_DIR
    return { dir = dir, ready = keys }
  end

  function a:setDestination(point, name)
    if not location.valid(point) then return false, 'invalid_destination' end
    local label = type(name) == 'string' and name or nil
    local okApi, set = call('gpsSet', point.latitude, point.longitude, label)
    if okApi and set == true then return true end
    local okCore, core = pcall(env.core)
    if not okCore or type(core) ~= 'table' then return false, 'earth_missing' end
    local gps = env.module and env.module('gps')
    if type(gps) ~= 'table' and env.load then
      local okLoad, loaded = pcall(env.load, 'gps')
      if okLoad then gps = loaded end
    end
    if type(gps) ~= 'table' or type(gps.setDestination) ~= 'function' then return false, 'gps_missing' end
    local ok, why = pcall(gps.setDestination, point.latitude, point.longitude, label)
    if not ok then return false, 'gps_failed', tostring(why) end
    return true
  end

  -- Whether Earth's modding API has a feature (api.has, from API 1.1).
  local function has(name)
    local ok, yes = call('has', name)
    return ok and yes == true
  end

  -- Read the route Earth already holds. Never requests a plan or changes the game's destination.
  function a:navigationRoute()
    local ok, gps = call('gps')
    if not ok or type(gps) ~= 'table' or gps.planning == true then return { ok = false, reason = 'no_route' } end
    local target = position(gps.lat, gps.lon)
    if not target or not has('routeGeometry') then return { ok = false, reason = 'unavailable' } end
    local got, route = call('gpsRoute')
    if not got or type(route) ~= 'table' or not location.finite(route.version) or route.version ~= gps.routeVersion
        or type(route.points) ~= 'table' or #route.points < 2 or #route.points > 12000
        or not location.finite(route.dist) or not location.finite(route.dur) then
      return { ok = false, reason = 'no_route' }
    end
    local points = {}
    for i, p in ipairs(route.points) do
      local point = type(p) == 'table' and position(p[1], p[2])
      if not point then return { ok = false, reason = 'invalid_route' } end
      points[i] = point
    end
    return { ok = true, version = route.version, target = target, points = points,
      distanceMeters = route.dist, durationSeconds = route.dur,
      maneuverCount = type(route.steps) == 'table' and #route.steps or nil }
  end

  -- The length in metres of the road route Earth's GPS has planned to point (within GPS_MATCH_METRES
  -- of it), read from what Earth already has: its planned route's length (API 1.6, routeGeometry), or
  -- else the distance left on a planned route. Returns metres, or nil and why: 'none' (no GPS
  -- destination, or no API), 'other' (the GPS goes somewhere else now), 'planning' (no road route
  -- yet: still planning, or Earth's app is offline and it only points the way).
  function a:gpsRouteLength(point, origin)
    if not location.valid(point) then return nil, 'none' end
    local ok, g = call('gps')
    if not ok or type(g) ~= 'table' then return nil, 'none' end
    local target = position(tonumber(g.lat), tonumber(g.lon))
    if not target or (location.distance(target, point) or math.huge) > M.GPS_MATCH_METRES then return nil, 'other' end
    if g.planning == true or not location.finite(g.routeVersion) or g.routeVersion <= 0 then return nil, 'planning' end
    if origin then
      local waypoint = g.waypoints and g.waypoints[1]
      if waypoint then
        local start = position(tonumber(waypoint.lat), tonumber(waypoint.lon))
        if not start or location.distance(start, origin) > M.GPS_MATCH_METRES then return nil, 'other' end
      end
      local leg = type(g.legs) == 'table' and #g.legs == 2 and g.legs[2]
      if type(leg) == 'table' and location.finite(leg[1]) and leg[1] > 0 then return leg[1] end
      return nil, 'planning'
    end
    if has('routeGeometry') then
      local okRoute, r = call('gpsRoute')
      if okRoute and type(r) == 'table' and location.finite(r.dist) and r.dist > 0
          and (r.version == nil or r.version == g.routeVersion) then return r.dist end
    end
    if location.finite(g.remaining) and g.remaining > 0 then return g.remaining end
    return nil, 'planning'
  end

  -- The road route Earth's GPS has planned, for the jobs map: { version, points = { { lat, lon }, ... } } with at most
  -- M.MAP_ROUTE_POINTS points (every nth kept, and the last), or nil while there is none (API 1.6, routeGeometry).
  function a:gpsRoutePoints()
    if not has('routeGeometry') then return nil end
    local ok, g = call('gps')
    if not ok or type(g) ~= 'table' or g.planning == true or not location.finite(g.routeVersion) or g.routeVersion <= 0 then return nil end
    local good, route = call('gpsRoute')
    if not good or type(route) ~= 'table' or type(route.points) ~= 'table' or #route.points < 2 then return nil end
    if route.version ~= nil and route.version ~= g.routeVersion then return nil end
    local n = #route.points
    local step = math.max(1, math.ceil(n / M.MAP_ROUTE_POINTS))
    local out = {}
    for i = 1, n, step do
      local p = route.points[i]
      local lat, lon = type(p) == 'table' and tonumber(p[1] or p.lat), type(p) == 'table' and tonumber(p[2] or p.lon)
      if location.finite(lat) and location.finite(lon) then out[#out + 1] = { lat, lon } end
    end
    local last = route.points[n]
    local lat, lon = type(last) == 'table' and tonumber(last[1] or last.lat), type(last) == 'table' and tonumber(last[2] or last.lon)
    if (n - 1) % step ~= 0 and location.finite(lat) and location.finite(lon) then out[#out + 1] = { lat, lon } end
    if #out < 2 then return nil end
    return { version = g.routeVersion, points = out }
  end

  local endpointVersion, gpsEndpoint
  function a:gpsRoadEndpoint(point)
    if not location.valid(point) then return nil end
    local ok, gps = call('gps')
    if not ok or type(gps) ~= 'table' or gps.planning or not gps.routeVersion
        or (location.distance(position(gps.lat, gps.lon), point) or math.huge) > 5 then return nil end
    if endpointVersion ~= gps.routeVersion then
      local good, route = call('gpsRoute')
      if not good or not route or route.version ~= gps.routeVersion or not route.points or #route.points < 2 then return nil end
      local last = route.points[#route.points]
      endpointVersion, gpsEndpoint = gps.routeVersion, position(last[1], last[2])
    end
    return gpsEndpoint
  end

  -- GPS through several stops (API 1.2, gpsSetRoute): stops is a list of { point, name }, the last one
  -- the destination. Each is sent as { lat, lon, name } by position and by name. Returns true, or
  -- false and why; on an older Earth, false and 'route_missing', so the caller sets one destination.
  function a:setRoute(stops)
    if type(stops) ~= 'table' or #stops < 2 or #stops > 11 then return false, 'invalid_route' end
    if not has('gpsRoute') then return false, 'route_missing' end
    local points = {}
    for i, stop in ipairs(stops) do
      if type(stop) ~= 'table' or not location.valid(stop.point) then return false, 'invalid_route' end
      local name = type(stop.name) == 'string' and stop.name or nil
      local lat, lon = stop.point.latitude, stop.point.longitude
      points[i] = { lat, lon, name, lat = lat, lon = lon, name = name }
    end
    local ok, set, why = call('gpsSetRoute', points)
    if ok and set == true then return true end
    return false, 'route_refused', why ~= nil and tostring(why) or nil
  end

  -- Whether Earth can be asked for the places round a point (API 1.4, places).
  function a:canFindStations() return has('places') end

  local commercialFreight = { 'industrial_facility_or_service', 'manufacturer', 'supplier_or_distributor',
    'building_supply_store', 'hardware_home_and_garden_store', 'car_parts_and_accessories',
    'hotel', 'group:lodging', 'group:shop', 'group:food', 'place_of_worship', 'buddhist_place_of_worship',
    'christian_place_of_worship', 'hindu_place_of_worship', 'jewish_place_of_worship',
    'muslim_place_of_worship', 'sikh_place_of_worship' }

  function a:findFreightDepots(point, done)
    if not has('places') or not location.valid(point) then return false end
    local options = { radius = 3000, limit = 30, categories = {
      'freight_and_cargo_service', 'motor_freight_trucking', 'freight_forwarding_agency',
      'distribution_service', 'warehouse',
    } }
    local ok, request = call('places', point.latitude, point.longitude, options, done)
    return ok and request ~= nil and request ~= false
  end

  function a:findCommercialFreight(point, done, metres)
    if not location.valid(point) or not has('places') or (metres > 3000 and not has('cachedPlaces')) then return false end
    local options = { radius = metres, limit = 30, categories = commercialFreight, cachedOnly = metres > 3000 or nil }
    local ok, request = call('places', point.latitude, point.longitude, options, done)
    return ok and request ~= nil and request ~= false
  end

  function a:freightFootprints(point, done, radius)
    if not has('buildings') then return false end
    local ok, request = call('buildings', point.latitude, point.longitude, { radius = radius or 150, limit = 100 }, done)
    return ok and request ~= nil and request ~= false
  end

  function a:entrancePoint(lat, lon)
    local ok, x, y = call('toGame', lat, lon)
    if ok then return x, y end
  end

  function a:entranceGeo(point)
    local ok, rebasing = call('rebasing')
    if not ok or rebasing then return nil end
    local converted, lat, lon = call('toGeo', point.x, point.y, point.z)
    if converted then return position(lat, lon) end
  end

  function a:entrancePose()
    local ok, live = pcall(function()
      local vehicle = env.vehicle()
      return vehicle and vehicle:getPosition()
    end)
    return ok and live or nil
  end

  function a:entranceFrame(point)
    local readyOK, ready = call('ready')
    local rebaseOK, rebasing = call('rebasing')
    local poseOK, pose = call('pose')
    if not (readyOK and ready and rebaseOK and not rebasing and poseOK and pose) then return nil end
    local x, y = self:entrancePoint(point.latitude, point.longitude)
    return x, y, self:entrancePose() or pose
  end

  -- A tall coloured light beam standing on the ground at point, drawn for this frame only (like CarKov's markers):
  -- call it every frame to keep it. It stands on the ground found from well above, or, where that hasn't loaded yet,
  -- runs a long way up and down from the car's height so it still shows. False when it can't be drawn now.
  -- Yellow for the World Tour, blue, amber and gold for roadside opportunities (lootDrops.lua).
  local BEAM_COLORS = { yellow = { 1, 0.8, 0.2 }, blue = { 0.3, 0.6, 1 }, amber = { 1, 0.4, 0.05 }, gold = { 1, 0.87, 0.12 } }
  function a:drawBeam(point, color)
    local drawer = rawget(_G, 'debugDrawer')
    if not drawer or not location.valid(point) then return false end
    local okR, rebasing = call('rebasing')
    if okR and rebasing then return false end
    local x, y = self:entrancePoint(point.latitude, point.longitude)
    local car = self:entrancePose()
    if not (location.finite(x) and location.finite(y) and car) then return false end
    local c = BEAM_COLORS[color] or BEAM_COLORS.yellow
    return pcall(function()
      local z, ground = car.z, nil
      local be = rawget(_G, 'be')
      if be and type(be.getSurfaceHeightBelow) == 'function' then
        local h = be:getSurfaceHeightBelow(vec3(x, y, z + 3000))
        if type(h) == 'number' and h == h and h > -1e5 and math.abs(h - z) < 3000 then ground = h end
      end
      local bottom, top = (ground or z - 600) - 5, (ground or z + 300) + 300
      drawer:drawCylinder(vec3(x, y, bottom), vec3(x, y, top), 1.5, ColorF(c[1], c[2], c[3], 0.45))
    end) == true
  end

  -- Prove the whole nearest-road search lies inside collision terrain, with
  -- room for Earth's graph clipping at the edge. Future versions can omit
  -- these internals and still resolve access from the matched GPS endpoint.
  function a:roadSearchRadius(x, y)
    local core = env.core and env.core()
    local lattice = env.module and env.module('lattice')
    if not (core and core._state and lattice and lattice.groundBox) then return nil end
    local ok, state = pcall(core._state)
    local b = ok and state and state.block
    if not (b and b.cx and b.cy) then return nil end
    local x0, y0, x1, y1 = lattice.groundBox(b.cx, b.cy)
    return math.min(x - x0, y - y0, x1 - x, y1 - y) - 90
  end

  -- A physical base uses the same Earth frame as freight doors. Use ellipsoid height when saving
  -- the slab so a terrain tile rebuild or a world rebase does not move it vertically.
  function a:depotFrame(point, height)
    local x, y, pose = self:entranceFrame(point)
    if not x or not pose then return end
    if height ~= nil then
      local ok, px, py, pz = call('toGame', point.latitude, point.longitude, height)
      if ok and location.finite(px) and location.finite(py) and location.finite(pz) then return px, py, pz end
      return
    end
    return x, y, pose.z
  end

  function a:depotHeading(point, heading)
    local ahead = location.destination(point, heading, 25)
    local x, y = self:entrancePoint(point.latitude, point.longitude)
    local ax, ay = self:entrancePoint(ahead.latitude, ahead.longitude)
    if not (location.finite(x) and location.finite(y) and location.finite(ax) and location.finite(ay)) then return heading end
    return math.deg(math.atan2(ax - x, ay - y))
  end

  function a:depotAnchor(x, y, z)
    local ok, lat, lon, height = call('toGeo', x, y, z)
    if ok and location.finite(height) then return position(lat, lon), height end
  end

  function a:depotSite()
    return require('earthFreight/depotSite').new(function()
      local core = env.core and env.core()
      return env.module and env.module('trees'), core and core._state and core._state(), env.module and env.module('geotile')
    end)
  end

  function a:depotTerrainReady(x, y, margin, frame,rects)
    local core = env.core and env.core()
    local lattice = env.module and env.module('lattice')
    local patch = env.module and env.module('terrainpatch')
    local state = core and core._state and core._state()
    local b = state and state.block
    if not (b and b.cx and b.cy and lattice and lattice.groundBox) then return nil end
    local x0, y0, x1, y1 = lattice.groundBox(b.cx, b.cy)
    if math.min(x - x0, y - y0, x1 - x, y1 - y) >= margin + 5 then return true end
    -- Test rotated corners instead of reserving a whole circumscribed square.
    if frame and rects then
      local layout=require('earthFreight/depotLayout')
      local covered=true
      for _,r in ipairs(rects) do
        for _,u in ipairs({r[1],r[3]}) do for _,v in ipairs({r[2],r[4]}) do
          local px,py=layout.world(frame,u,v)
          if math.min(px-x0,py-y0,x1-px,y1-py)<5 then covered=false end
        end end
      end
      if covered then return true end
    end
    if not (patch and patch.ENABLED and patch.groundReady) then return false end
    for _, dx in ipairs({ -margin, 0, margin }) do
      for _, dy in ipairs({ -margin, 0, margin }) do
        if not patch.groundReady(x + dx, y + dy) then return false end
      end
    end
    return true
  end

  function a:depotSupport(x, y, z, lift)
    if not (castRayStatic and vec3) then return false,'ray unavailable' end
    local ground = self:depotGround(x, y)
    if ground and ground > z - 0.045 then return false,'terrain too close',nil,ground end
    lift=lift or 0.6
    local hit = castRayStatic(vec3(x, y, z + lift), vec3(0, 0, -1), lift+0.25)
    if not location.finite(hit) or hit<0 or hit>=lift+0.25 then return false,ground and 'missing collision' or 'terrain unavailable',nil,ground end
    local measured=z+lift-hit
    -- Where Earth has no terrain height to read (its ground can be a mesh), a hit right at deck height is the deck.
    if math.abs(hit-lift)<=0.035 then return true,nil,measured,ground end
    if not ground then return false,'terrain unavailable',measured end
    return false,math.abs(measured-ground)<0.01 and 'terrain hit' or 'height mismatch',measured,ground
  end

  function a:depotVehiclePose()
    local car = env.vehicle()
    if not car then return end
    local ok, p = pcall(car.getPosition, car)
    if not ok or not p then return end
    local geo, height = self:depotAnchor(p.x, p.y, p.z)
    return geo, height, p
  end

  function a:depotRestoreVehicle(point, z)
    local x, y = self:depotFrame(point)
    local car = env.vehicle()
    if not x or not car or not quatFromDir or not vec3 then return false, 'vehicle placement API unavailable' end
    local angle = math.rad(self:depotHeading(point, point.heading))
    -- Direct BeamNGVehicle placement uses the opposite reference-node direction from spawn options.
    local q = quatFromDir(vec3(-math.sin(angle), -math.cos(angle), 0), vec3(0, 0, 1))
    local ok, why = pcall(car.setPositionRotation, car, x, y, z, q.x, q.y, q.z, q.w)
    return ok and why ~= false, 'the vehicle could not be moved to the saved pose'
  end

  function a:depotRestoredPose(point, expectedZ)
    local geo, _, world = self:depotVehiclePose()
    local car = env.vehicle()
    if not geo or not world or not car or math.abs(world.z - expectedZ) > 0.45 then return false end
    local ok, direction = pcall(car.getDirectionVector, car)
    if not ok or not direction then return false end
    local heading = math.deg(math.atan2(direction.x, direction.y))
    local error = (heading - self:depotHeading(point, point.heading) + 180) % 360 - 180
    return math.abs(error) < 5 and location.distance(geo, point) < 1
  end

  function a:depotPoseClear(x, y, deck, vehicleZ)
    if not castRayStatic or not vec3 then return false end
    local hit = castRayStatic(vec3(x, y, deck + math.max(0.9, vehicleZ - deck + 0.3)), vec3(0, 0, -1), 6)
    return location.finite(hit) and math.abs(hit - math.max(0.9, vehicleZ - deck + 0.3)) < 0.12
  end

  function a:depotHomePad(frame, pad)
    local angle = pad.heading + math.deg(math.atan2(frame.s, frame.c))
    local x, y, z = require('earthFreight/depotLayout').world(frame, pad.x, pad.y)
    local layout = require('earthFreight/depotLayout')
    local rig = layout.frame(x, y, z, angle)
    local function clear(across, behind)
      local px, py = layout.world(rig, across, behind)
      return self:depotPoseClear(px, py, z, z + 4.2)
    end
    local front = pad.front or 5
    local steps = math.ceil((pad.length + front) / 5)
    for i = 0, steps do
      local yOffset = -pad.length + (pad.length + front) * i / steps
      for _, dx in ipairs({ -pad.width / 2 - 0.5, 0, pad.width / 2 + 0.5 }) do
        if not clear(dx, yOffset) then return nil, 'The assembly lane has unverified or obstructed collision.' end
      end
    end
    for _, v in ipairs(self:depotVehicles()) do
      local vx, vy = layout.localPoint(rig, v.x, v.y)
      if math.abs(vx) < pad.width / 2 + 5 and vy > -pad.length - 5 and vy < 10 then
        return nil, 'A vehicle is in the assembly lane.'
      end
    end
    return z + 0.8
  end

  -- Vertical terrain probes can miss a thin wall, fence or tree trunk
  -- between samples. Sweep from both sides for one-sided static faces.
  function a:depotArrivalClear(x,y,high,r)
    if not castRayStatic or not vec3 then return false end
    for _,height in ipairs({0.45,1.8,3.5}) do
      for offset=-r,r do
        for sign=-1,1,2 do
          local hit=castRayStatic(vec3(x-sign*r,y+offset,high+height),vec3(sign,0,0),2*r)
          if location.finite(hit) and hit>=0 and hit<2*r then return false end
          hit=castRayStatic(vec3(x+offset,y-sign*r,high+height),vec3(0,sign,0),2*r)
          if location.finite(hit) and hit>=0 and hit<2*r then return false end
        end
      end
    end
    return true
  end

  -- Check the live stand-in independently of the depot terrain patch.
  function a:depotVehicleSettled()
    local car = env.vehicle()
    if not car then return false end
    local ok, v = pcall(car.getVelocity, car)
    return ok and v and location.finite(v.x) and location.finite(v.y) and location.finite(v.z)
      and v.x*v.x + v.y*v.y + v.z*v.z <= 0.25
  end

  function a:depotSafeApproach(point)
    local x, y = self:depotFrame(point)
    if not x or not self:depotTerrainReady(x, y, 10) then return nil end
    local low, high = math.huge, -math.huge
    for _, dx in ipairs({ -8, 0, 8 }) do
      for _, dy in ipairs({ -8, 0, 8 }) do
        local ground, top = self:depotSurface(x + dx, y + dy)
        if not ground or not top then return nil end
        if math.abs(top - ground) > 0.25 then return false end
        low, high = math.min(low, ground), math.max(high, ground)
      end
    end
    return high - low <= 0.95
  end

  function a:depotGround(x, y)
    if not (core_terrain and core_terrain.getTerrainHeight and vec3) then return end
    local z = core_terrain.getTerrainHeight(vec3(x, y, 0))
    if location.finite(z) then return z end
  end

  function a:depotSurface(x, y)
    local ground = self:depotGround(x, y)
    if not ground or not castRayStatic then return end
    local top, length = ground + 100, 103
    local hit = castRayStatic(vec3(x, y, top), vec3(0, 0, -1), length)
    if location.finite(hit) and hit >= 0 and hit < length then return ground, top - hit end
  end

  -- Read-only broad phase for loaded Earth water volumes. Use river
  -- centreline widths rather than the bounding box of a winding river.
  function a:depotWater(frame)
    local zones={}
    if scenetree and scenetree.findClassObjects then
      for _,name in ipairs(scenetree.findClassObjects('WaterBlock') or {}) do
        local obj=scenetree.findObject(name)
        if obj and obj.getWorldBox then
          local box=obj:getWorldBox()
          local lo,hi=box.minExtents,box.maxExtents
          if lo and hi and lo.x<frame.x+360 and hi.x>frame.x-360 and lo.y<frame.y+360 and hi.y>frame.y-360 then
            zones[#zones+1]={lo.x,lo.y,hi.x,hi.y,obj:getPosition().z}
          end
        end
      end
    end
    local sea=env.module and env.module('sea')
    local rivers=sea and sea.rivers and sea.rivers()
    for _,river in pairs(rivers or {}) do
      for i=2,#(river.nodes or {}) do
        local u,v=river.nodes[i-1],river.nodes[i]
        local pad=math.max(u[4] or 0,v[4] or 0)/2
        if math.min(u[1],v[1])-pad<frame.x+360 and math.max(u[1],v[1])+pad>frame.x-360
          and math.min(u[2],v[2])-pad<frame.y+360 and math.max(u[2],v[2])+pad>frame.y-360 then
          zones[#zones+1]={u[1],u[2],v[1],v[2],math.max(u[3],v[3]),pad}
        end
      end
    end
    return function(x,y,z)
      for _,b in ipairs(zones) do
        if z<b[5] then
          if b[6] then
            local dx,dy=b[3]-b[1],b[4]-b[2]
            local t=math.max(0,math.min(1,((x-b[1])*dx+(y-b[2])*dy)/math.max(0.01,dx*dx+dy*dy)))
            if (x-b[1]-t*dx)^2+(y-b[2]-t*dy)^2<b[6]^2 then return true end
          elseif x>=b[1] and x<=b[3] and y>=b[2] and y<=b[4] then return true end
        end
      end
    end
  end

  a.planDepotAccess=true
  function a:depotRoads()
    local graph = map and map.getMap and map.getMap()
    return graph and graph.nodes
  end

  function a:depotVehicleRadius(id)
    local ok,r=pcall(function()
      local obj=be:getObjectByID(id)
      local box=obj:getSpawnWorldOOBB()
      return (box:getCenter()-obj:getPosition()):length()+box:getHalfExtents():length()+1
    end)
    return ok and math.max(6,r) or 15
  end

  function a:depotVehicles()
    local result = {}
    if be and be.getObjectCount and be.getObject then
      for i = 0, be:getObjectCount() - 1 do
        local vehicle = be:getObject(i)
        if vehicle and (not vehicle.getActive or vehicle:getActive()) then
          local p = vehicle:getPosition()
          result[#result + 1] = { x = p.x, y = p.y, z = p.z, id = vehicle:getID() }
        end
      end
    end
    return result
  end

  function a:watchEntranceFrame(reset)
    local handles = {}
    local owner = api()
    if not owner or type(owner.on) ~= 'function' or type(owner.off) ~= 'function' then return nil end
    for _, event in ipairs({ 'rebased', 'teleported' }) do
      local ok, handle = pcall(owner.on, event, reset)
      if ok and handle then handles[#handles + 1] = handle end
    end
    if #handles == 0 then return nil end
    return function()
      for _, handle in ipairs(handles) do pcall(owner.off, handle) end
    end
  end

  -- Asks Earth for the car parks within metres of a point, as findStations does for petrol stations:
  -- done(list, finished, failed), each { name, category, lat, lon, ... }, nearest first. Earth's map
  -- data has car parks as points, so multi-storey and underground ones are left out by their kind.
  function a:findParking(point, metres, done)
    if not location.valid(point) or type(done) ~= 'function' or not has('places') then return false end
    local opts = { radius = math.min(3000, metres or 1000), categories = { 'parking*' }, limit = 20 }
    local ok, sent = call('places', point.latitude, point.longitude, opts, function(result)
      if type(result) ~= 'table' then return done({}, false, 'no_answer') end
      if result.error ~= nil and result.error ~= false and result.error ~= '' then return done({}, false, tostring(result.error)) end
      local list = {}
      for _, p in ipairs(type(result.places) == 'table' and result.places or {}) do
        local kind = string.lower(tostring(p.category or '') .. ' ' .. tostring(p.name or ''))
        if not (kind:find('garage') or kind:find('structure') or kind:find('underground') or kind:find('multi')
            or kind:find('storey') or kind:find('story') or kind:find('rooftop')) then
          list[#list + 1] = p
        end
      end
      done(list, result.pending ~= true, nil)
    end)
    return ok and sent ~= nil and sent ~= false
  end

  -- Asks Earth for the petrol stations within metres of a point. done(list, finished, failed) is
  -- called with the stations as Earth gives them ({ name, lat, lon, open, ... }, nearest first),
  -- whether Earth has all it will find (more may come in a second answer while its map cells
  -- download), and why it failed, if it did. Returns whether the question was sent.
  function a:findStations(point, metres, done)
    if not location.valid(point) or type(done) ~= 'function' or not has('places') then return false end
    local opts = { radius = math.min(3000, metres or 3000), categories = { 'gas_station' }, limit = 20 }
    local ok, sent = call('places', point.latitude, point.longitude, opts, function(result)
      if type(result) ~= 'table' then return done({}, false, 'no_answer') end
      if result.error ~= nil and result.error ~= false and result.error ~= '' then return done({}, false, tostring(result.error)) end
      done(type(result.places) == 'table' and result.places or {}, result.pending ~= true, nil)
    end)
    return ok and sent ~= nil and sent ~= false
  end

  -- Earth's power plants (BeamNG.Earth 1.11 and later): the world list its map's Power plants layer reads. Not part
  -- of its modding API yet, so read from its core, as its own settings page does (requestPlants, then takePlants by
  -- the same id). Whether Earth has them:
  local function plantCore()
    local okCore, core = pcall(env.core)
    if okCore and type(core) == 'table' and type(core.requestPlants) == 'function' and type(core.takePlants) == 'function' then
      return core
    end
  end
  function a:canAskPlants() return plantCore() ~= nil end
  -- Asks for the biggest plants within rKm of a point. Returns the question's id, or nil when it was not sent.
  local plantAsk = 0
  function a:askPlants(point, rKm)
    local core = plantCore()
    if not core or not location.valid(point) then return nil end
    -- Ids from 9,000,000 up, clear of the ones Earth's own map layer uses.
    plantAsk = plantAsk + 1
    local id = 9000000 + plantAsk
    local ok, sent = pcall(core.requestPlants, id, point.latitude, point.longitude, rKm)
    if ok and sent then return id end
  end
  -- Earth's answer to a question: nil while it is still coming, else { items = { { id, lat, lon, name, fuel ('C' coal,
  -- 'N' nuclear, 'G' gas, 'O' oil, 'B' biomass, 'T' geothermal), mw, closed, km }... }, error }.
  function a:takePlants(id)
    local core = plantCore()
    if not core then return { items = {}, error = 'earth_missing' } end
    local ok, answer = pcall(core.takePlants, id)
    if not ok then return { items = {}, error = tostring(answer) } end
    if type(answer) ~= 'table' then return nil end
    return { items = type(answer.items) == 'table' and answer.items or {},
      error = answer.error ~= nil and answer.error ~= '' and tostring(answer.error) or nil }
  end

  -- Asks Earth to teleport the player to this point, exactly as its map's Go button does, so the
  -- place also shows in Earth's recent places under this name. Guarded like the reads. True only
  -- means Earth took the request: the terrain loads and the car is placed some seconds later, and
  -- arriving is seen from the position.
  function a:teleport(point, name)
    if not location.valid(point) then return false, 'invalid_destination' end
    local label = type(name) == 'string' and name or nil
    local x = api()
    if x and type(x.teleport) == 'function' then
      -- The API answers true once Earth took it, or false and why (no level loaded, no companion server).
      local ok, sent, why = pcall(x.teleport, point.latitude, point.longitude, label)
      if ok and sent == true then return true end
      if ok and sent == false then return false, 'teleport_refused', why ~= nil and tostring(why) or nil end
    end
    local okCore, core = pcall(env.core)
    if not okCore or type(core) ~= 'table' then return false, 'earth_missing' end
    if type(core.teleport) ~= 'function' then return false, 'teleport_missing' end
    local ok, sent, why = pcall(core.teleport, point.latitude, point.longitude, label)
    if not ok then return false, 'teleport_failed', tostring(sent) end
    -- Earth answers false when it cannot, such as with its companion server not connected.
    if sent == false then return false, 'teleport_refused', why ~= nil and tostring(why) or nil end
    return true
  end
  -- Shows or hides Earth's rocks and boulders, as its own Rocks switch in its settings does (its trees module's
  -- setGroupEnabled on the rock groups), without changing the player's saved setting. Used for the Shed in the
  -- Desert (MadMerick, 28 Nov): the Raiders' driving can't see rocks and crashed into them. Returns true when it was
  -- done, and whether the rocks were showing before; false when Earth or its trees module is missing or changed.
  function a:setRocks(on)
    if not env.module then return false end
    local okModule, trees = pcall(env.module, 'trees')
    if not okModule or type(trees) ~= 'table' or type(trees.setGroupEnabled) ~= 'function' then return false end
    local off = type(trees.groupOff) == 'table' and trees.groupOff or {}
    local wasOn = not off[M.ROCK_GROUPS[1]]
    local ok = pcall(trees.setGroupEnabled, M.ROCK_GROUPS, on == true)
    return ok, wasOn
  end

  return a
end

return M
