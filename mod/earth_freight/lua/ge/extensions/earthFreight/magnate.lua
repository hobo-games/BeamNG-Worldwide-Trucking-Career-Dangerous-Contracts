-- The Magnate update: a base of operations has a circle of influence around its town, sized by the
-- owner's wealth (cash, truck and base) and the region's steepness. Jobs with an end in the owner's own
-- turf pay them OWNER_SHARE more of the region multiplier there. A delivery whose drop-off is in someone
-- else's turf pays TOLL of its pay to that turf's owner (Magnate 2). Where circles overlap, the bigger
-- one pushes the border towards the smaller one, and every base keeps a CORE_KM core. Pure Lua: no game
-- globals. Design: docs/baseofoperations.md.
local location = require('earthFreight/location')
local M = {}

-- A base worth START_WEALTH in a flat region (×1.0) reaches START_KM; its area grows with the square
-- root of wealth × the region multiplier (4× the wealth doubles it), up to full size, MAX_KM, at
-- $4,000,000 on flat ground (Magnate 4). On a server, once a corp's newest circle is full size it can
-- open another base (the server sizes those).
M.START_WEALTH, M.START_KM, M.MAX_KM = 250000, 800, 1600
M.OWNER_SHARE = 0.4
-- On a server, the members of a base's corp get this much in its turf, and pay no toll there (Magnate 3).
M.MEMBER_SHARE = 0.2

-- What a share adds to a job's pay, in percent, with both ends in the turf on flat ground (jobs.lua halves the
-- share like the region boost: +0.4 is +20%, +0.2 is +10%; one end in the turf is half that, steep ground a little
-- more). This is the figure players see.
-- 0 while the turf bonus is off (BONUS_ON).
function M.percent(share)
  if not M.BONUS_ON then return 0 end
  return math.floor((share or 0) * 50 + 0.5)
end
-- Whether jobs in your own or your corp's turf pay more at all. Switched off (MadMerick, 7 Dec 2026), so no part of
-- Earth pays better just because your base is there and players drive everywhere: true brings it back.
M.BONUS_ON = false
-- The share of a delivery's pay that goes to the owner of the turf its drop-off is in, when that's not you.
M.TOLL = 0.2
-- Whether the turf toll is taken at all. Switched off for now (MadMerick, 5 Dec 2026), so players can deliver all
-- over Earth without paying a rival: true brings it back, with the server's W.TOLL_ON.
M.TOLL_ON = false
M.CORE_KM = 100
-- On a server, bases are at least this far apart, town centre to town centre, so cores never overlap.
M.MIN_APART_KM = 300

-- The circle's radius in km for this much wealth, at a base whose region multiplier is boost.
function M.radiusKm(wealth, boost)
  wealth = math.max(0, tonumber(wealth) or 0)
  boost = math.max(1, tonumber(boost) or 1)
  return math.min(M.MAX_KM, M.START_KM * (wealth * boost / M.START_WEALTH) ^ 0.25)
end

-- The wealth a base at this multiplier needs to reach this radius (for "grows to N km at $X").
function M.wealthFor(radiusKm, boost)
  boost = math.max(1, tonumber(boost) or 1)
  return M.START_WEALTH * (radiusKm / M.START_KM) ^ 4 / boost
end

-- Whether a circle this big is full size.
function M.isFull(radiusKm) return (tonumber(radiusKm) or 0) >= M.MAX_KM - 0.5 end

-- Whose turf a point is: among the circles it is inside, a base's own core first, else the one with
-- the smallest distance ÷ radius, which puts each border in proportion to the two circles' sizes.
-- circles: { latitude, longitude, radiusKm, mine }. Returns the circle, or nil outside them all.
function M.turf(circles, point)
  if not point or not location.valid(point) then return nil end
  local best, bestScore
  for _, c in ipairs(circles or {}) do
    local km = location.distance(c, point) / 1000
    if km <= M.CORE_KM then return c end
    if km <= c.radiusKm then
      local score = km / c.radiusKm
      if not bestScore or score < bestScore then best, bestScore = c, score end
    end
  end
  return best
end

-- The share of the region multiplier a point adds for this player: OWNER_SHARE in their own turf,
-- MEMBER_SHARE in their corp's (a circle marked corp), 0 anywhere else. Always 0 while BONUS_ON is off.
function M.shareAt(circles, point)
  if not M.BONUS_ON then return 0 end
  local owner = M.turf(circles, point)
  if owner and owner.mine then return M.OWNER_SHARE end
  if owner and owner.corp then return M.MEMBER_SHARE end
  return 0
end

-- The circle a delivery to this point pays the toll to: someone else's turf, or nil (your own, your
-- corp's, or none).
function M.tollAt(circles, point)
  if not M.TOLL_ON then return nil end
  local owner = M.turf(circles, point)
  if owner and not owner.mine and not owner.corp then return owner end
  return nil
end

-- What a delivery paying this much leaves the driver, and the toll, when its drop-off is in someone else's turf.
function M.afterToll(pay)
  local toll = math.floor(pay * M.TOLL / 10 + 0.5) * 10
  return pay - toll, toll
end

return M
