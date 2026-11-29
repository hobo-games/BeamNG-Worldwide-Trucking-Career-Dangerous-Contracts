-- From Time Trials for BeamNG.Earth by logicbox (WillTheConker), MIT licence, included with the author's
-- permission: https://github.com/logicbox/time-trials-for-beamng-earth (commit 2991a93). Only the require paths are
-- changed, so it does not clash with the original mod. Its licence is LICENSE-time-trials.txt at the top of the mod.
--
-- turnHint: which way to go after the next checkpoint, for the player
-- approaching it. Pure Lua, game coordinates ({x, y} tables, z ignored).
--
-- The turn is measured against the line the car is approaching the next
-- checkpoint on (car -> next checkpoint), so it reads the same whichever way
-- the checkpoint is approached; within NEAR metres, where that line swings
-- about, the car's own forward direction is used instead.
--
--   angle  degrees from straight on, -180..180, positive to the right
--   kind   'ahead' (within AHEAD of straight on), 'left' / 'right', or
--          'back' (more than BACK either way: a hairpin or going back)

local M = {}

M.SHOW_WITHIN = 250 -- m from the next checkpoint before the hint shows
M.NEAR = 15         -- m: closer than this, use the car's own direction
M.AHEAD = 30        -- degrees either side that count as straight on
M.BACK = 135        -- degrees either side beyond which it's back

local function unit(x, y)
  local l = math.sqrt(x * x + y * y)
  if l < 1e-6 then return nil end
  return x / l, y / l
end

-- The kind of turn for an angle (degrees, positive right).
function M.kind(angle)
  local a = math.abs(angle)
  if a <= M.AHEAD then return 'ahead' end
  if a > M.BACK then return 'back' end
  return angle > 0 and 'right' or 'left'
end

-- car: the car's position; carDir: its forward direction (unit, or nil);
-- nextPos: the next checkpoint; afterPos: the one after it.
-- Returns { angle, kind }, or nil if there's no direction to give.
function M.hint(car, carDir, nextPos, afterPos)
  local tx, ty = unit(afterPos.x - nextPos.x, afterPos.y - nextPos.y)
  if not tx then return nil end
  local dx, dy = nextPos.x - car.x, nextPos.y - car.y
  local fx, fy
  if math.sqrt(dx * dx + dy * dy) > M.NEAR then fx, fy = unit(dx, dy) end
  if not fx and carDir then fx, fy = unit(carDir.x, carDir.y) end
  if not fx then fx, fy = unit(dx, dy) end
  if not fx then return nil end
  -- right of forward (fx, fy) in a z-up frame is (fy, -fx)
  local angle = math.deg(math.atan2(tx * fy - ty * fx, tx * fx + ty * fy))
  return { angle = angle, kind = M.kind(angle) }
end

return M
