-- From Time Trials for BeamNG.Earth by logicbox (WillTheConker), MIT licence, included with the author's
-- permission: https://github.com/logicbox/time-trials-for-beamng-earth (commit 2991a93). Unchanged. Its licence is
-- LICENSE-time-trials.txt at the top of the mod.
--
-- geo: the only file that talks to BeamNG.Earth (beamngEarth_api >= 1.7).
--
-- Route coordinates: WGS84 lat/lon (degrees), alt (m over the ellipsoid).
-- Game coordinates: plain {x, y, z} tables in the current floating-origin
-- frame. They go stale at every rebase, so never keep them across one
-- (see originEpoch).
--
-- The pure-math helpers at the top need no game and are unit tested.

local M = {}

M.MIN_MAJOR, M.MIN_MINOR = 1, 7

-- ---------------------------------------------------------------------------
-- Pure math
-- ---------------------------------------------------------------------------

local R = 6371008.8 -- mean Earth radius, m
local rad, deg = math.rad, math.deg
local sin, cos, atan2, sqrt, asin = math.sin, math.cos, math.atan2, math.sqrt, math.asin

M.EARTH_RADIUS = R

-- Great-circle distance in metres.
function M.distance(lat1, lon1, lat2, lon2)
  local p1, p2 = rad(lat1), rad(lat2)
  local dp, dl = p2 - p1, rad(lon2 - lon1)
  local a = sin(dp / 2) ^ 2 + cos(p1) * cos(p2) * sin(dl / 2) ^ 2
  return 2 * R * asin(math.min(1, sqrt(a)))
end

-- Initial bearing from point 1 to point 2, degrees clockwise from north, [0, 360).
function M.bearing(lat1, lon1, lat2, lon2)
  local p1, p2 = rad(lat1), rad(lat2)
  local dl = rad(lon2 - lon1)
  local y = sin(dl) * cos(p2)
  local x = cos(p1) * sin(p2) - sin(p1) * cos(p2) * cos(dl)
  return (deg(atan2(y, x)) + 360) % 360
end

-- The point `dist` metres from (lat, lon) along `bearingDeg`.
function M.destination(lat, lon, bearingDeg, dist)
  local p1, l1, b = rad(lat), rad(lon), rad(bearingDeg)
  local d = dist / R
  local p2 = asin(sin(p1) * cos(d) + cos(p1) * sin(d) * cos(b))
  local l2 = l1 + atan2(sin(b) * sin(d) * cos(p1), cos(d) - sin(p1) * sin(p2))
  return deg(p2), ((deg(l2) + 540) % 360) - 180
end

local COMPASS = { 'N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW' }
-- 'N', 'NE', ... for a bearing in degrees.
function M.compass(bearingDeg)
  local i = math.floor(((bearingDeg % 360) + 22.5) / 45) % 8
  return COMPASS[i + 1]
end

-- A flat local frame (x east, y north, z up) around (lat0, lon0): what the
-- tests use in place of BeamNG.Earth, and a start for a future adapter for
-- ordinary maps. Good to well under a metre within a few km of the origin.
function M.flatFrame(lat0, lon0, alt0)
  alt0 = alt0 or 0
  local kLat = rad(1) * R
  local kLon = rad(1) * R * cos(rad(lat0))
  local f = {}
  function f.toGame(lat, lon, h)
    return (lon - lon0) * kLon, (lat - lat0) * kLat, (h or 0) - alt0
  end
  function f.toGeo(x, y, z)
    return lat0 + y / kLat, lon0 + x / kLon, (z or 0) + alt0
  end
  return f
end

-- ---------------------------------------------------------------------------
-- Adapter over beamngEarth_api
-- ---------------------------------------------------------------------------

local apiOverride -- set by tests
local epoch = 0

-- Tests (and nothing else) pass a fake API here.
function M.setApi(api) apiOverride = api end

local function api()
  if apiOverride then return apiOverride end
  return rawget(_G, 'beamngEarth_api')
end

-- API present, major version 1, minor >= 7. Returns ok, reason.
function M.isAvailable()
  local a = api()
  if not a then return false, 'BeamNG.Earth is not installed or not loaded' end
  local ok, major, minor = pcall(a.version)
  if not ok or type(major) ~= 'number' then return false, 'BeamNG.Earth API did not report a version' end
  minor = minor or 0
  if major ~= M.MIN_MAJOR then
    return false, string.format('BeamNG.Earth API %d.%d is not supported (need %d.x)', major, minor, M.MIN_MAJOR)
  end
  if minor < M.MIN_MINOR then
    return false, string.format('BeamNG.Earth API %d.%d is too old (need %d.%d or later)', major, minor, M.MIN_MAJOR, M.MIN_MINOR)
  end
  return true
end

function M.apiVersion()
  local a = api()
  if not a then return nil end
  local ok, major, minor = pcall(a.version)
  if ok then return major, minor end
end

function M.inWorld()
  local a = api()
  return a ~= nil and a.inWorld() == true
end

function M.rebasing()
  local a = api()
  return a ~= nil and a.rebasing() == true
end

-- World loaded round the player, no teleport under way, and not between a
-- rebase's two frames.
function M.ready()
  local a = api()
  return a ~= nil and a.ready() == true and a.rebasing() ~= true
end

-- Route coordinates -> game coordinates ({x, y, z}), or nil before the world is there.
function M.toGame(lat, lon, alt)
  local a = api()
  if not a then return nil end
  local x, y, z = a.toGame(lat, lon, alt or 0)
  if x == nil then return nil end
  return { x = x, y = y, z = z }
end

-- Game coordinates (anything with x, y, z) -> lat, lon, alt, or nil.
function M.toGeo(p)
  local a = api()
  if not a or not p then return nil end
  return a.toGeo(p.x, p.y, p.z)
end

-- Bumped at every rebase, so callers can cache game positions per epoch.
function M.originEpoch() return epoch end

-- Called by the extension from onBeamNGEarthRebased.
function M.onRebased(_info) epoch = epoch + 1 end

-- Unit horizontal direction in game space for a compass heading at a point
-- (for turning the car). Converts the point and a point 10 m along the
-- heading, so it allows for the small angle between true north and the
-- game's north away from the origin. nil before the world is there.
function M.headingToGame(lat, lon, alt, headingDeg)
  local a = M.toGame(lat, lon, alt)
  local lat2, lon2 = M.destination(lat, lon, headingDeg or 0, 10)
  local b = M.toGame(lat2, lon2, alt)
  if not a or not b then return nil end
  local dx, dy = b.x - a.x, b.y - a.y
  local len = sqrt(dx * dx + dy * dy)
  if len < 1e-6 then return nil end
  return { x = dx / len, y = dy / len, z = 0 }
end

-- Pass-throughs, each nil-safe.
function M.pose() local a = api(); return a and a.pose() end
function M.gps() local a = api(); return a and a.gps() end
function M.gpsRoute() local a = api(); return a and a.gpsRoute and a.gpsRoute() end
function M.gpsSet(lat, lon, name) local a = api(); if not a then return false, 'no API' end; return a.gpsSet(lat, lon, name) end
function M.gpsClear() local a = api(); if a and a.gpsClear then a.gpsClear() end end
function M.teleport(lat, lon, name) local a = api(); if not a then return false, 'no API' end; return a.teleport(lat, lon, name) end
function M.earthVersion() local a = api(); return a and a.earthVersion and a.earthVersion() end

function M.notify(text, seconds)
  local a = api()
  if a and a.notify then a.notify(text, seconds or 3) end
end

-- Ground altitude (m over the ellipsoid) at a point, searching down from game
-- height `fromZ`, else nil. Start just above the car (see heights.lua): a
-- search that starts underground finds nothing, or the flat game floor, which
-- reads as an altitude near 0. Callers check the result is plausible.
function M.groundAlt(lat, lon, fromZ)
  if type(fromZ) ~= 'number' then return nil end
  local p = M.toGame(lat, lon, 0)
  if not p then return nil end
  local be_, vec3_ = rawget(_G, 'be'), rawget(_G, 'vec3')
  if not be_ or not vec3_ then return nil end
  local ok, h = pcall(function()
    return be_:getSurfaceHeightBelow(vec3_(p.x, p.y, fromZ))
  end)
  if not ok or type(h) ~= 'number' or h < -1e6 then return nil end
  local _, _, alt = M.toGeo({ x = p.x, y = p.y, z = h })
  return alt
end

return M
