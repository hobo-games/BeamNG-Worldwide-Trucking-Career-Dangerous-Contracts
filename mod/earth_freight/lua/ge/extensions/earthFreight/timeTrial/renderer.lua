-- From Time Trials for BeamNG.Earth by logicbox (WillTheConker), MIT licence, included with the author's
-- permission: https://github.com/logicbox/time-trials-for-beamng-earth (commit 2991a93). Only the require paths are
-- changed, so it does not clash with the original mod. Its licence is LICENSE-time-trials.txt at the top of the mod.
--
-- renderer: draws checkpoints as tall translucent cylinders with the GE
-- debugDrawer, every frame. Redrawing each frame means origin shifts and
-- streaming never leave stale objects behind.

local checkpointDetector = require('earthFreight/timeTrial/checkpointDetector')
local turnHintMod = require('earthFreight/timeTrial/turnHint')

local M = {}

M.MAX_DRAW_DISTANCE = 2000 -- m; beyond this the HUD is enough
M.HEIGHT = 100             -- m; the shortest a column is (close by, on the level)
-- Taller with distance, so it still pokes up over hills and the horizon: its
-- top is at least SIGHT_ABOVE m above the car or its own base, whichever is
-- higher, plus SIGHT_GRADE of the distance (so a car on a ridge sees it rise
-- out of the valley, and one in a valley sees it over the slope up to it),
-- never more than MAX_HEIGHT tall. The terrain between isn't known (it only streams in
-- near the car), so this goes by the car and the distance alone.
-- Fading as the car closes in, so a column (and its which-way arrow) doesn't
-- fill the view: its usual opacity until NEAR_FADE_START m from its edge,
-- down to NEAR_MIN_ALPHA at NEAR_FADE_END m and closer; never gone. A
-- sprint's finish doesn't fade.
M.NEAR_FADE_START = 100    -- m from the column's edge
M.NEAR_FADE_END = 10       -- m
M.NEAR_MIN_ALPHA = 0.1    -- the opacity from there in
M.SIGHT_ABOVE = 20         -- m
M.SIGHT_GRADE = 0.08       -- of the horizontal distance
M.MAX_HEIGHT = 1500        -- m
M.SINK = 2                 -- m below the base, so it doesn't float on a slope
M.LABEL_HEIGHT = 6         -- m; at eye level, not at the top

-- Translucent, so the road stays visible through the next checkpoint.
local STYLES = {
  next     = { r = 0.2, g = 0.9, b = 0.3, a = 0.35 },  -- green, like the start (orange was murky)
  after    = { r = 1.0, g = 1.0, b = 1.0, a = 0.12 },
  start    = { r = 0.2, g = 0.9, b = 0.3, a = 0.35 },
  recorded = { r = 0.3, g = 0.7, b = 1.0, a = 0.3 },
}

local function v3(x, y, z) return vec3(x, y, z) end

-- The column's top (game z) for a checkpoint whose base is at `base`, seen
-- from the car at carPos (or just base + HEIGHT without a car).
function M.columnTop(base, pos, carPos)
  local top = base + M.HEIGHT
  if not carPos then return top end
  local d = checkpointDetector.horizontalDistance(pos, carPos)
  top = math.max(top, math.max(carPos.z, base) + M.SIGHT_ABOVE + d * M.SIGHT_GRADE)
  return math.min(top, base + M.MAX_HEIGHT)
end

-- The column's opacity with the car at carPos: alpha (its style's) far off,
-- fading to NEAR_MIN_ALPHA close by (never more than alpha).
function M.nearAlpha(alpha, checkpoint, carPos)
  if not carPos then return alpha end
  local edge = math.max(0, checkpointDetector.horizontalDistance(checkpoint.pos, carPos) - checkpoint.width / 2)
  local lo = math.min(alpha, M.NEAR_MIN_ALPHA)
  local span = M.NEAR_FADE_START - M.NEAR_FADE_END
  local k = span > 0 and math.max(0, math.min(1, (edge - M.NEAR_FADE_END) / span)) or (edge > M.NEAR_FADE_END and 1 or 0)
  return lo + (alpha - lo) * k
end

-- checkpoint: a game-space frame from session:checkpointFrame. style: a key of STYLES.
-- noNearFade: draw it at full opacity however close (a sprint's finish).
function M.drawCheckpoint(checkpoint, style, label, carPos, fade, noNearFade)
  local dd = rawget(_G, 'debugDrawer')
  if not dd or not checkpoint then return end
  fade = fade or 1
  if fade <= 0 then return end
  if carPos and checkpointDetector.horizontalDistance(checkpoint.pos, carPos) > M.MAX_DRAW_DISTANCE then return end
  local c = STYLES[style] or STYLES.next
  local p = checkpoint.pos
  -- a checkpoint still waiting for its altitude sits at height 0: draw it
  -- from the car's height instead, which is near enough to see
  local base = (checkpoint.needsAlt and carPos) and carPos.z or p.z
  pcall(function()
    dd:drawCylinder(v3(p.x, p.y, base - M.SINK), v3(p.x, p.y, M.columnTop(base, p, carPos)),
      checkpoint.width / 2, ColorF(c.r, c.g, c.b, (noNearFade and c.a or M.nearAlpha(c.a, checkpoint, carPos)) * fade))
    if label then
      dd:drawTextAdvanced(v3(p.x, p.y, base + M.LABEL_HEIGHT), String(label),
        ColorF(1, 1, 1, fade), true, false, ColorI(0, 0, 0, math.floor(160 * fade + 0.5)))
    end
  end)
end

-- Which way next: a sign inside the next checkpoint's column, about cockpit
-- height, pointing one of four ways for the turn after the checkpoint
-- (turnHint.lua): up for ahead, left, right, or down for back. It's an arrow
-- of a cube (the square) and a pyramid tapering to a point (the triangle),
-- both drawSquarePrism, the call the columns and the finish barrier use; seen
-- from the car it's a square with a triangle on it, from any angle. Its
-- "up" and "right" are as the driver sees them (the plane facing the car).
-- It goes with its checkpoint.
M.SIGN_HEIGHT = 2.3      -- m above the checkpoint's altitude, the arrow's centre
                         -- (its lowest point 0.8 m up, pointing up or down)
M.SIGN_BODY = 1.4        -- m, the cube's side
M.SIGN_HEAD_WIDTH = 2.8  -- m, the pyramid's base
M.SIGN_HEAD_LENGTH = 1.6 -- m, the pyramid's height
M.SIGN_COLOUR = { r = 1.0, g = 1.0, b = 1.0, a = 0.9 }   -- white

-- the four ways the arrow points, as a rotation from up (degrees, + right)
local SIGN_TURN = { ahead = 0, right = 90, back = 180, left = -90 }

local signFailed = false   -- log the first drawing error only

function M.drawTurnSign(frame, turn, carPos, carDir)
  local dd = rawget(_G, 'debugDrawer')
  if not dd or not frame or not turn or not carPos then return end
  local rot = SIGN_TURN[turn.kind]
  if not rot then return end   -- (the finish: its label already says so)
  local p = frame.pos
  -- the direction the car looks at the sign from (car -> checkpoint); right
  -- on top of it, the car's own direction
  local fx, fy = p.x - carPos.x, p.y - carPos.y
  local l = math.sqrt(fx * fx + fy * fy)
  if l < 0.5 and carDir then fx, fy, l = carDir.x, carDir.y, math.sqrt(carDir.x ^ 2 + carDir.y ^ 2) end
  if l < 1e-6 then return end
  fx, fy = fx / l, fy / l
  local rx, ry = fy, -fx   -- the sign's right, as the driver sees it
  local a = math.rad(rot)
  local dx, dy, dz = rx * math.sin(a), ry * math.sin(a), math.cos(a)   -- the way it points
  -- (one still waiting for its altitude: from the car's height, as its column)
  local cz = ((frame.needsAlt and carPos.z) or p.z) + M.SIGN_HEIGHT
  local total = M.SIGN_BODY + M.SIGN_HEAD_LENGTH
  local function at(k) return vec3(p.x + dx * k, p.y + dy * k, cz + dz * k) end
  local y0 = -total / 2              -- the cube's back
  local y1 = y0 + M.SIGN_BODY        -- the cube's front, the pyramid's base
  local y2 = total / 2               -- the tip
  local c = M.SIGN_COLOUR
  local ok, err = pcall(function()
    local col = ColorF(c.r, c.g, c.b, M.nearAlpha(c.a, frame, carPos))   -- fading close up with its column
    local body = Point2F(M.SIGN_BODY, M.SIGN_BODY)
    dd:drawSquarePrism(at(y0), at(y1), body, body, col)
    dd:drawSquarePrism(at(y1), at(y2), Point2F(M.SIGN_HEAD_WIDTH, M.SIGN_HEAD_WIDTH), Point2F(0.01, 0.01), col)
  end)
  if not ok and not signFailed then
    signFailed = true
    if rawget(_G, 'log') then log('W', 'earthTimeTrial', 'Could not draw the which-way-next sign: ' .. tostring(err)) end
  end
end

-- The finish of a sprint: its column, with a chequered flag inside it in
-- place of the which-way sign, at the same height, turned to face the car as
-- the sign is.
--
-- debugDrawer draws immediately and has no objects to parent, so the flag is
-- done as a parent transform by hand: its chequer of boxes is laid out once,
-- in the flag's own frame (across, up from its centre), and each frame only
-- the frame itself (its centre and across direction) is worked out; each box
-- is then a couple of multiply-adds.
M.FLAG_COLS = 8           -- boxes across
M.FLAG_ROWS = 6           -- boxes up
M.FLAG_CELL = 0.5         -- m, each box's side: 4 x 3 m
M.FLAG_THICKNESS = 0.1    -- m
M.FLAG_WHITE = { r = 1.0, g = 1.0, b = 1.0, a = 0.9 }
M.FLAG_BLACK = { r = 0.05, g = 0.05, b = 0.05, a = 0.9 }
M.FLAG_FAINT = 0.3        -- alpha factor when it's the checkpoint after next

local flagCells   -- the laid-out boxes: { across, up, black }, from the flag's centre

-- The chequer in the flag's frame: `across` (right +) and `up` from its
-- centre, each box FLAG_CELL square; the top left box is black.
function M.flagLayout()
  if flagCells then return flagCells end
  local s = M.FLAG_CELL
  local w, h = M.FLAG_COLS * s, M.FLAG_ROWS * s
  flagCells = {}
  for i = 1, M.FLAG_COLS do
    for j = 1, M.FLAG_ROWS do
      flagCells[#flagCells + 1] = { across = -w / 2 + (i - 0.5) * s, up = h / 2 - (j - 0.5) * s,
                                    black = (i + j) % 2 == 0 }
    end
  end
  return flagCells
end

-- The flag's frame: its centre at sign height in the middle of the finish,
-- across the line of sight from the car (right on top of it, square to the
-- car's own direction). nil without a direction.
function M.flagFrame(finish, carPos, carDir)
  local p = finish.pos
  local fx, fy = p.x - carPos.x, p.y - carPos.y
  local l = math.sqrt(fx * fx + fy * fy)
  if l < 0.5 and carDir then fx, fy, l = carDir.x, carDir.y, math.sqrt(carDir.x ^ 2 + carDir.y ^ 2) end
  if l < 1e-6 then return nil end
  fx, fy = fx / l, fy / l
  return { x = p.x, y = p.y, z = p.z + M.SIGN_HEIGHT, rx = fy, ry = -fx }   -- across: the driver's right
end

function M.drawFinishFlag(finish, carPos, carDir, faint)
  local dd = rawget(_G, 'debugDrawer')
  if not dd or not finish or not carPos then return end
  if checkpointDetector.horizontalDistance(finish.pos, carPos) > M.MAX_DRAW_DISTANCE then return end
  local f = M.flagFrame(finish, carPos, carDir)
  if not f then return end
  local k = faint and M.FLAG_FAINT or 1
  local half = M.FLAG_CELL / 2
  pcall(function()
    local white = ColorF(M.FLAG_WHITE.r, M.FLAG_WHITE.g, M.FLAG_WHITE.b, M.FLAG_WHITE.a * k)
    local black = ColorF(M.FLAG_BLACK.r, M.FLAG_BLACK.g, M.FLAG_BLACK.b, M.FLAG_BLACK.a * k)
    -- a box along the flag: cross-section (height, thickness)
    local size = Point2F(M.FLAG_CELL, M.FLAG_THICKNESS)
    for _, c in ipairs(M.flagLayout()) do
      local a0, a1 = c.across - half, c.across + half
      local z = f.z + c.up
      dd:drawSquarePrism(v3(f.x + f.rx * a0, f.y + f.ry * a0, z), v3(f.x + f.rx * a1, f.y + f.ry * a1, z),
        size, size, c.black and black or white)
    end
  end)
end

-- Draw the next checkpoint and a faint one for the checkpoint after (the
-- start itself is hidden once Start is pressed). carDir: the car's forward
-- direction, for the which-way-next sign.
-- noLabels: draw the columns without their labels (the showLabels setting).
function M.drawSession(session, carPos, showAfter, carDir, noLabels)
  -- which way after the next checkpoint, once it's coming up: the start's
  -- before Start, the way out of it, until the car is in it (it would block
  -- the view); not during the countdown. On a circuit it's back at the
  -- start/finish each lap.
  if session.state == 'running' or (session.state == 'approach' and not session.inStart) then
    local nextIdx = session:upcoming(1)[1]
    M.drawTurnSign(nextIdx and session:checkpointFrame(nextIdx), session:turnHint(carPos, carDir), carPos, carDir)
  end
  local n = #session.route.checkpoints
  -- the route's page (approach): every checkpoint in range, as while making
  -- a route, so the course can be seen before Start: the start as the next
  -- one, the others in the route's colour, labelled as in a run (n/N,
  -- FINISH) unless labels are off, a sprint's finish with its flag
  if session.state == 'approach' then
    for ci = 1, n do
      local frame = session:checkpointFrame(ci)
      local isFinish = session.route.type ~= 'circuit' and ci == n and ci ~= 1
      local label
      if not noLabels then
        if ci == 1 then label = 'START'
        elseif isFinish then label = 'FINISH'
        else label = string.format('%d/%d', ci - 1, session.route.type == 'circuit' and n or n - 1) end
      end
      M.drawCheckpoint(frame, ci == 1 and 'start' or 'recorded', label, carPos, nil, isFinish)
      if isFinish then M.drawFinishFlag(frame, carPos, carDir, true) end
    end
    return
  end
  local idx = session:upcoming(2)
  for k, ci in ipairs(idx) do
    if k == 1 or showAfter then
      local style = (k == 1) and ((ci == 1 and session.state ~= 'running') and 'start' or 'next') or 'after'
      local label
      if k == 1 then
        if ci == 1 and session.state ~= 'running' then label = 'START'
        elseif session.route.type ~= 'circuit' and session.step == #session.seq then label = 'FINISH'
        elseif ci == 1 then label = string.format('LAP %d', session:lap() + 1)
        -- matches the HUD: a circuit's lap has one more sector than it has
        -- checkpoints after the start (the run back to the line)
        else label = string.format('%d/%d', ci - 1, session.route.type == 'circuit' and n or n - 1) end
      end
      if noLabels then label = nil end
      local isFinish = session.route.type ~= 'circuit' and ci == n and ci ~= 1
      M.drawCheckpoint(session:checkpointFrame(ci), style, label, carPos, nil, isFinish)
      if isFinish then
        -- a sprint's finish: a chequered flag in its column
        M.drawFinishFlag(session:checkpointFrame(ci), carPos, carDir, k ~= 1)
      end
    end
  end
end

-- Checkpoints placed so far while making a route. frames: list of game-space frames.
-- Each has its which-way sign, as a run would show it from where the car is:
-- the turn to the checkpoint after it (a circuit's last: back to the start;
-- a sprint's last, the finish, has none). carDir: the car's forward
-- direction; circuit: the route is ticked as a circuit. preview: a frame
-- (start: it's the start) for where a checkpoint being edited would move to,
-- drawn as a temporary column, unlabelled and at full opacity however close.
function M.drawRecorder(frames, carPos, carDir, circuit, preview)
  if preview then M.drawCheckpoint(preview, preview.start and 'start' or 'recorded', nil, carPos, nil, true) end
  for i, f in ipairs(frames) do
    M.drawCheckpoint(f, i == 1 and 'start' or 'recorded', i == 1 and 'START' or tostring(i - 1), carPos)
    local after = frames[i + 1] or (circuit and frames[1]) or nil
    if after and carPos and checkpointDetector.horizontalDistance(f.pos, carPos) <= M.MAX_DRAW_DISTANCE then
      M.drawTurnSign(f, turnHintMod.hint(carPos, carDir, f.pos, after.pos), carPos, carDir)
    end
  end
end

return M
