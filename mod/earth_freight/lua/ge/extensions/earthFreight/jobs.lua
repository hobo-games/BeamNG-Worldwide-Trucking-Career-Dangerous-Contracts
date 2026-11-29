-- The job board: what each town offers and what a job pays. Nothing is bought: a job fills every
-- slot the vehicle has with one good, for one total pay, locked in when it is taken. Pay grows
-- faster than distance, varies with the drop-off town's need for the good, and pays more on
-- treacherous roads, in shortages and on the odd jackpot job. Pure maths; the time (wall-clock
-- seconds) and the need record come from the controller. No game globals.
local location = require('earthFreight/location')
local places = require('earthFreight/places')
local goods = require('earthFreight/goods')
local contracts = require('earthFreight/contracts')
local special = require('earthFreight/special')
local M = {}

-- One-line settings. Tune these after testing in game.
-- Pay by weight: a full load of PAY_KG kg (the starter Burnside's 52 slots of parts) pays
-- PAY_DOLLARS over 5 km. Heavier loads pay more, but less a kg: pay grows as (kg / PAY_KG) ^
-- WEIGHT_POWER, so 2,000 kg pays about $3,200, 8,000 kg about $6,400, 16,000 kg about $9,100
-- and 22,400 kg about $10,700. WEIGHT_POWER was 0.63 until big trailers earned $170,000 a run
-- (MadMerick, 12 Nov): a load 20 times the Burnside's now pays 4.5 times its pay, not 6.6. Lighter loads pay a straight share by weight, so 300 kg pays
-- about $770 and a car boot of parts doesn't out-earn a cargo box. PAY_PERCENT
-- scales every job's pay, after all of the above: 120 pays a fifth more, 80 a fifth less. It is 75
-- (MadMerick, 11 Nov: the whole economy a quarter lower, prices kept), so the Burnside's load pays
-- $1,500 over 5 km. Contracts, shortages, jackpots and base commission all follow it. A
-- good's rate (goods.lua) scales its own pay.
M.PAY_PERCENT = 75
M.PAY_DOLLARS, M.PAY_KG, M.WEIGHT_POWER = 2000, 780, 0.5
-- Pay grows as (km / 5) ^ DISTANCE_POWER up to FLAT_KM, so 20 km pays 6 times 5 km; past that it
-- only grows with the square root.
M.BASE_KM, M.FLAT_KM = 5, 20
M.DISTANCE_POWER = math.log(6) / math.log(4)
-- Jobs go at most this far by road (the straight line times places.ROAD_FACTOR).
M.MAX_KM = 20
-- A board shows one job each of parts, bricks and the town's fluid, then the off-road drop. The
-- three town jobs take these road-distance bands in turn, from a seeded start, where the towns allow.
M.BANDS = { { 0, 8 }, { 8, 13 }, { 13, 20 } }
-- Dangerous contracts are switched off for now (MadMerick, 21 Nov: not popular and need more work).
-- Their code stays, so a contract taken before the change still finishes, and true brings them back.
-- While they are off, their place on the board goes to a long haul: parts or bricks to a town
-- LONG_HAUL km away by road, or the farthest town short of that.
M.CONTRACTS = false
M.LONG_HAUL = { 20, 60 }
-- The Distance filter on the Town tab: picking one sends all three town jobs to towns in that band,
-- each to a different town where there are enough. 'any' (or nil) keeps the mix above. Long reaches
-- out to LONG_KM, so a player in a sparse region (a mountain state, the outback) has towns to go to
-- without relocating.
M.LONG_KM = 300
M.FILTERS = { short = M.BANDS[1], medium = M.BANDS[2], long = { M.BANDS[3][1], M.LONG_KM } }
M.DISTANCES = { short = 1, medium = 2, long = 3 }
M.FREIGHT_TARGET, M.FREIGHT_LIMIT, M.FREIGHT_MIN_METRES = 5, 6, 250
-- Town need: a seeded start between NEED_LOW and NEED_HIGH, plus CHARACTER_BONUS for the good the
-- town is known for, less what deliveries took. Always between MIN_NEED and MAX_NEED. The start
-- leans a little above the base, so most towns have something worth carrying and red is rare
-- until you have delivered there.
M.NEED_LOW, M.NEED_HIGH, M.CHARACTER_BONUS = 0.85, 1.25, 0.1
M.MIN_NEED, M.MAX_NEED = 0.7, 1.3
-- Each delivery lowers the town's need for that good by this much, recovering by half every
-- NEED_HALF_LIFE seconds.
M.DELIVERY_DROP, M.NEED_HALF_LIFE = 0.15, 3600
-- The board's colours: a job paying at least HIGH times its base is green, below LOW red.
M.HIGH, M.LOW = 1.1, 0.9
-- Shortages: each town and good has SHORTAGE_CHANCE of one in each SHORTAGE_SECONDS window, paying
-- SHORTAGE_PAY times. With about 30 towns within 20 km, a little over half the boards carry one.
M.SHORTAGE_CHANCE, M.SHORTAGE_SECONDS, M.SHORTAGE_PAY = 0.01, 3600, 2
-- About one job in 20 is a jackpot, paying 1.5 to 2 times.
M.JACKPOT_CHANCE, M.JACKPOT_MIN, M.JACKPOT_MAX = 0.05, 1.5, 2
-- Town need, a shortage and a jackpot together pay at most MAX_BONUS times (MadMerick, 12 Nov: they
-- no longer stack). The road and base bonuses come on top, as before.
M.MAX_BONUS = 2
-- The region pay boost (1 to 3) becomes a road bonus of 1 + (boost - 1) * ROAD_SHARE, at most
-- MAX_ROAD. It was half the boost, at most 2, until MadMerick (16 Nov) wanted the region to count
-- for more: a town job now pays the whole boost, so Death Road pays 3 times flat ground.
M.ROAD_SHARE, M.MAX_ROAD = 1, 3
-- A base of operations' share of the region multiplier is added to the road bonus at this rate, so
-- its bonus stays +10% for visitors and +20% for the owner on flat ground, as before the change above.
M.BASE_SHARE = 0.5
-- A job only delivers once you have driven at least this share of the straight-line distance
-- from where it was taken, so a teleport or a lift never delivers.
M.DRIVEN_SHARE = 0.7
-- The load slider: a job can be taken in shares of SHARE_STEP percent, from SHARE_STEP to 100.
M.SHARE_STEP = 10
-- What abandoning a job costs (or all the player's money, if less).
M.ABANDON_FEE = 1000
-- The off-road drop: one job on every board to a spot a random DROP_MIN to DROP_MAX metres from
-- town, off the roads, with no GPS route. It pays like a DROP_KM job, times the steep-ground
-- bonus: the region boost (1 to 3) as 1 + (boost - 1) * DROP_STEEP_SHARE, at most MAX_ROAD. It is
-- delivered stopped within DROP_RADIUS metres of the spot. The spot is not checked for water or
-- cliffs: reaching it is the player's risk.
M.DROP_MIN, M.DROP_MAX, M.DROP_KM, M.DROP_STEEP_SHARE, M.DROP_RADIUS = 1800, 3200, 5, 1, 100
-- The spot heads for a place within DROP_TOWARD metres, give or take DROP_SPREAD degrees, so it
-- leans inland rather than out to sea.
M.DROP_TOWARD, M.DROP_SPREAD = 15000, 30

-- A number in [0, 1) fixed for this text: a small polynomial hash, mixed so that texts differing
-- only at the end land far apart. The same on every machine.
local function hash01(text)
  local h = 7
  for i = 1, #text do h = (h * 31 + text:byte(i)) % 2147483647 end
  for _ = 1, 4 do h = (h * 48271) % 2147483647 end
  return h / 2147483647
end
M.hash01 = hash01

-- How much more than a 5 km job a job of this many road km pays.
function M.distanceFactor(km)
  km = math.max(0, km or 0)
  if km <= M.FLAT_KM then return (km / M.BASE_KM) ^ M.DISTANCE_POWER end
  return (M.FLAT_KM / M.BASE_KM) ^ M.DISTANCE_POWER * math.sqrt(km / M.FLAT_KM)
end

-- The estimated road km between two places.
function M.roadKm(from, to)
  local metres = places.roadEstimate(from, to)
  return metres and metres / 1000 or 0
end

-- The road bonus for a region pay boost: the boost above 1 times ROAD_SHARE, at most MAX_ROAD.
function M.roadBonusFor(boost)
  return math.min(M.MAX_ROAD, 1 + ((boost or 1) - 1) * M.ROAD_SHARE)
end

-- What bases of operations add to a run's road bonus (magnate.lua): at each end, shareAt's share of the
-- region multiplier there, averaged over the two ends and halved (BASE_SHARE). 0 without shareAt.
function M.baseExtra(shareAt, from, to)
  if not shareAt then return 0 end
  return (shareAt(from) * places.boost(from) + shareAt(to) * places.boost(to)) / 2 * M.BASE_SHARE
end

-- The road bonus of a job: from the region boost at the average of its two ends.
function M.roadBonus(from, to)
  return M.roadBonusFor((places.boost(from) + places.boost(to)) / 2)
end

-- What a town is known for: cities want parts, and other towns are seeded as building towns
-- (bricks), farming towns (water) or neither. Returns the kind and the good, or nil.
function M.character(place)
  if place.type == 'business' then return nil end
  if place.size == 'city' then return 'city', 'parts' end
  local h = hash01(place.id .. ':character')
  if h < 0.3 then return 'building', 'bricks' end
  if h < 0.6 then return 'farming', 'water' end
  return nil
end

local function clampNeed(n) return math.max(M.MIN_NEED, math.min(M.MAX_NEED, n)) end

-- The town's need for a good before any deliveries.
function M.baseNeed(place, good)
  if not place then return 1 end
  local _, known = M.character(place)
  return clampNeed(M.NEED_LOW + (M.NEED_HIGH - M.NEED_LOW) * hash01(place.id .. ':' .. good.id .. ':need')
    + (known == good.id and M.CHARACTER_BONUS or 0))
end

local function needKey(place, good) return place.id .. ':' .. good.id end

-- How much of a town's need for a good recent deliveries still take away, now.
function M.saturation(needs, place, good, now)
  local entry = place and needs and needs[needKey(place, good)]
  if not entry then return 0 end
  local age = math.max(0, (now or 0) - entry.at)
  return entry.drop * 0.5 ^ (age / M.NEED_HALF_LIFE)
end

-- The town's need for a good now, from MIN_NEED to MAX_NEED.
function M.need(place, good, needs, now)
  return clampNeed(M.baseNeed(place, good) - M.saturation(needs, place, good, now))
end

-- Records a delivery: the town's need for that good drops, then recovers over time. Entries
-- that have all but recovered are cleared, so the save only keeps recent deliveries.
function M.delivered(needs, place, good, now)
  needs[needKey(place, good)] = { drop = M.saturation(needs, place, good, now) + M.DELIVERY_DROP, at = now }
  for key, entry in pairs(needs) do
    if entry.drop * 0.5 ^ (math.max(0, now - entry.at) / M.NEED_HALF_LIFE) < 0.005 then needs[key] = nil end
  end
end

-- Whether a town is short of a good now, and the seconds the shortage has left.
function M.shortage(place, good, now)
  if not place then return false end
  local window = math.floor((now or 0) / M.SHORTAGE_SECONDS)
  if hash01(place.id .. ':' .. good.id .. ':short:' .. window) >= M.SHORTAGE_CHANCE then return false end
  return true, (window + 1) * M.SHORTAGE_SECONDS - now
end

-- Dollars a load of this many kg pays over 5 km at the base rate, before PAY_PERCENT.
function M.weightPay(kg)
  kg = math.max(0, kg or 0)
  if kg <= M.PAY_KG then return M.PAY_DOLLARS * kg / M.PAY_KG end
  return M.PAY_DOLLARS * (kg / M.PAY_KG) ^ M.WEIGHT_POWER
end

-- Dollars a job pays at the base rate: this many units of the good, by their weight, over this many km.
function M.basePay(good, units, km)
  return M.weightPay(units * (good.payKg or good.kg)) * (good.rate or 1) * M.PAY_PERCENT / 100 * M.distanceFactor(km)
end

-- 'high', 'normal' or 'low': a job's pay compared with its base, for the board's colours.
function M.level(factor)
  if factor >= M.HIGH then return 'high' end
  if factor < M.LOW then return 'low' end
  return 'normal'
end

local function round10(n) return math.floor(n / 10 + 0.5) * 10 end

-- The steep-ground bonus of an off-road drop from this place.
function M.steepBonus(place)
  return math.min(M.MAX_ROAD, 1 + (places.boost(place) - 1) * M.DROP_STEEP_SHARE)
end

-- What a job pays for this many units, now. Returns { pay, base, factor, need, road, shortage,
-- jackpot, level }: factor is the need, shortage and jackpot together, which the colour is from.
-- An off-road drop goes to no town, so it has no need or shortage: road is its steep-ground bonus.
-- A dangerous contract pays its section's pay times a 5 km job at the base rate, and nothing else.
-- shareAt, when given, is the base of operations' share of the region multiplier at a point (see
-- magnate.lua): that share of each end's multiplier is added on top of the usual capped bonus, and
-- the quote's baseBonus is how much it added to road.
function M.quote(job, units, needs, now, shareAt)
  local good, from, to = goods.get(job.good), job.origin or places.get(job.from), job.destination or places.get(job.to)
  -- The special delivery pays special.PAY_TIMES what its load cost (special.lua).
  if job.contract and contracts.get(job.contract).special then
    local cost = special.cost(good, units)
    return { pay = special.pay(cost), cost = cost, base = special.pay(cost), factor = special.PAY_TIMES, need = 1, road = 1,
      shortage = false, level = 'sweet' }
  end
  if job.contract then
    local base, times = M.basePay(good, units, M.BASE_KM), contracts.get(job.contract).pay
    return { pay = units > 0 and math.max(10, round10(base * times)) or 0, base = round10(base),
      factor = times, need = 1, road = 1, shortage = false, level = 'sweet' }
  end
  if job.drop then
    local factor, road = job.jackpot or 1, M.steepBonus(from)
    -- Halved like a town job's (BASE_SHARE), so a base's bonus is the same +20% on a drop in its turf.
    local extra = shareAt and shareAt(job.drop) * places.boost(from) * M.BASE_SHARE or 0
    road = road + extra
    local base = M.basePay(good, units, M.DROP_KM)
    return { pay = units > 0 and math.max(10, round10(base * factor * road)) or 0, base = round10(base),
      factor = factor, need = 1, road = road, baseBonus = extra > 0 and extra or nil, shortage = false, jackpot = job.jackpot,
      level = job.jackpot and 'sweet' or 'normal' }
  end
  local town = places.economicTown(to)
  local need = M.need(town, good, needs, now)
  if job.decent then need = math.max(1, need) end
  local short = M.shortage(town, good, now)
  local factor = math.min(M.MAX_BONUS, need * (short and M.SHORTAGE_PAY or 1) * (job.jackpot or 1))
  local extra = M.baseExtra(shareAt, from, to)
  local road = M.roadBonus(from, to) + extra
  local base = M.basePay(good, units, job.km)
  return { pay = units > 0 and math.max(10, round10(base * factor * road)) or 0, base = round10(base),
    factor = factor, need = need, road = road, baseBonus = extra > 0 and extra or nil, shortage = short, jackpot = job.jackpot,
    level = (short or job.jackpot) and 'sweet' or M.level(factor) }
end

-- The towns a board can send jobs to: every loaded place within maxKm by road (MAX_KM when not
-- given), as { place, km }, nearest first; with none that close, the three nearest. Kept until more
-- places load, since the HUD asks for the same board many times a second.
local destinationCache, destinationCount = {}, -1

function M.destinations(from, maxKm)
  maxKm = maxKm or M.MAX_KM
  if destinationCount ~= #places.list then destinationCache, destinationCount = {}, #places.list end
  local key = table.concat({ tostring(from.id), from.latitude, from.longitude, maxKm }, ':')
  if destinationCache[key] then return destinationCache[key] end
  local out = {}
  for _, place in ipairs(places.within(from, maxKm * 1000 / places.ROAD_FACTOR)) do
    local km = M.roadKm(from, place)
    if place.id ~= from.id and km <= maxKm then out[#out + 1] = { place = place, km = km } end
  end
  if #out == 0 then
    for _, n in ipairs(places.nearest(from, 3, from.id)) do out[#out + 1] = { place = n.place, km = n.metres * places.ROAD_FACTOR / 1000 } end
  end
  table.sort(out, function(a, b) if a.km ~= b.km then return a.km < b.km end return a.place.id < b.place.id end)
  local n = 0
  for _ in pairs(destinationCache) do n = n + 1 end
  if n >= 16 then destinationCache = {} end
  destinationCache[key] = out
  return out
end

local function jackpotFor(key)
  local h = hash01(key .. ':jackpot')
  if h >= M.JACKPOT_CHANCE then return nil end
  return math.floor((M.JACKPOT_MIN + (M.JACKPOT_MAX - M.JACKPOT_MIN) * h / M.JACKPOT_CHANCE) * 10 + 0.5) / 10
end

local function job(from, d, good, seed)
  local jackpot = jackpotFor(from.id .. ':' .. seed .. ':' .. d.place.id .. ':' .. good.id)
  return { id = good.id .. '_' .. d.place.id, good = good.id, from = from.id, to = d.place.id, km = d.km, jackpot = jackpot }
end

-- The fluid a town's board posts: water or fuel, fixed for the town.
function M.fluid(place)
  local fluids = goods.ofKind('fluid')
  return fluids[math.floor(hash01(place.id .. ':fluid') * #fluids) + 1]
end

-- The goods a town's board posts jobs for: the parcels (parts and bricks), then its fluid.
function M.boardGoods(place)
  local out = goods.ofKind('parcel')
  out[#out + 1] = M.fluid(place)
  return out
end

-- The board of a town: one job each for its goods, then (with contracts off) a long haul, then the
-- off-road drop and (with them on) the dangerous contract, fixed for a seed (the
-- controller's count of jobs done), so it changes after every delivery or abandoned job. A good
-- short in a town within MAX_KM goes there; otherwise each job goes to a town in its distance band. At
-- least one job is decent: if none pays its base rate, the best one is raised to it. distance is
-- the Distance filter (see DISTANCES): its band holds every town job, and a job that had to go
-- outside it, for want of towns that far, is marked outside.
function M.freightDistanceAllowed(from, to, estimatedMetres)
  if from.type ~= 'business' and to.type ~= 'business' then return true end
  local metres = estimatedMetres and estimatedMetres / places.ROAD_FACTOR or location.distance(from, to)
  -- Leave room for the rounding error of a point projected exactly to the threshold.
  return metres and metres + 1e-6 >= M.FREIGHT_MIN_METRES
end

function M.board(from, seed, needs, now, distance, candidates)
  if candidates then
    local out, cargo = {}, goods.carried()
    local bands = M.FILTERS[distance] and { distance } or { 'short', 'medium', 'long' }
    seed = tostring(seed or 0)
    for _, name in ipairs(bands) do
      local band = M.FILTERS[name]
      local picked, seen = {}, {}
      for _, d in ipairs(candidates(from, band)) do
        if d.place.id ~= from.id and not seen[d.place.id] and d.km > band[1] and d.km <= band[2]
            and M.freightDistanceAllowed(from, d.place) then
          seen[d.place.id] = true
          picked[#picked + 1] = d
          if #picked == M.FREIGHT_LIMIT then break end
        end
      end
      local offset = math.floor(hash01(from.id .. ':' .. seed .. ':' .. name) * #cargo)
      local best, factor
      for i, d in ipairs(picked) do
        for n = 1, #picked == 1 and #cargo or 2 do
          local index = #picked == 1 and n or ((offset + i - 1) % 2) + (n - 1) * 2 + 1
          local good = cargo[index]
          local offer = job(from, d, good, seed)
          offer.id = 'route_' .. from.id .. '_' .. offer.id
          offer.origin, offer.destination = from, d.place
          out[#out + 1] = offer
          local f = M.quote(offer, 1, needs, now).factor
          if not factor or f > factor then best, factor = offer, f end
        end
      end
      if best and factor < 1 then best.decent = true end
    end
    return out
  end
  local only = M.FILTERS[distance]
  local reach = only and only[2] or (not M.CONTRACTS and M.LONG_HAUL[2]) or M.MAX_KM
  local list = M.destinations(from, math.max(M.MAX_KM, reach))
  local wanted = M.boardGoods(from)
  if #list == 0 or #wanted == 0 then return {} end
  seed = tostring(seed or 0)
  -- The towns within MAX_KM, for the usual jobs: with none, any town on the list.
  local near = {}
  for _, x in ipairs(list) do if x.km <= M.MAX_KM then near[#near + 1] = x end end
  if #near == 0 then near = list end
  -- With contracts off, one more job: a long haul of parts or bricks.
  local long = #wanted + 1
  if not M.CONTRACTS then
    local carried = goods.ofKind('parcel')
    wanted[long] = carried[math.floor(hash01(from.id .. ':' .. seed .. ':long:good') * #carried) + 1]
  end
  local start = math.floor(hash01(from.id .. ':' .. seed .. ':band') * #M.BANDS)
  local function inBand(x, band) return x.km > band[1] and x.km <= band[2] end
  local out, used = {}, {}
  for i, good in ipairs(wanted) do
    local d, outside
    local isLong = i == long
    for _, x in ipairs(list) do
      local fits
      if only then fits = inBand(x, only) and not used[x.place.id]
      elseif isLong then fits = inBand(x, M.LONG_HAUL) and not used[x.place.id]
      else fits = x.km <= M.MAX_KM end
      if not d and fits and M.shortage(x.place, good, now) then d = x end
    end
    if not d and isLong and not only then
      -- The long haul: a seeded distance across LONG_HAUL and the unused town nearest it, so it is
      -- as likely to be 25 km as 55 km. With no town that far, the farthest unused town there is.
      local target = M.LONG_HAUL[1] + (M.LONG_HAUL[2] - M.LONG_HAUL[1]) * hash01(from.id .. ':' .. seed .. ':long:to')
      for _, x in ipairs(list) do
        local better = not d or (used[d.place.id] and not used[x.place.id])
          or (not used[x.place.id] == not used[d.place.id] and math.abs(x.km - target) < math.abs(d.km - target))
        if better then d = x end
      end
    elseif not d then
      local band = only or M.BANDS[(start + i - 1) % #M.BANDS + 1]
      local pool = {}
      for _, x in ipairs(only and list or near) do if inBand(x, band) then pool[#pool + 1] = x end end
      outside = only and #pool == 0 or nil
      if outside then
        -- No town that far: the town closest to the band, a different one for each job where it can.
        local function gap(x) return x.km <= band[1] and band[1] - x.km or x.km - band[2] end
        for _, x in ipairs(list) do
          local better = not d or (used[d.place.id] and not used[x.place.id])
            or (not used[x.place.id] == not used[d.place.id] and gap(x) < gap(d))
          if better then d = x end
        end
      else
        if #pool == 0 then pool = near end
        local h = hash01(from.id .. ':' .. seed .. ':' .. good.id .. ':to')
        if only then
          -- A seeded distance across the band, and the unused town nearest it, so a long run is as
          -- likely to be 50 km as 250 km, however many more towns there are farther out.
          local target = band[1] + (band[2] - band[1]) * h
          for _, x in ipairs(pool) do
            local better = not d or (used[d.place.id] and not used[x.place.id])
              or (not used[x.place.id] == not used[d.place.id] and math.abs(x.km - target) < math.abs(d.km - target))
            if better then d = x end
          end
        else
          d = pool[math.floor(h * #pool) + 1]
        end
      end
    end
    used[d.place.id] = true
    local j = job(from, d, good, seed)
    if isLong then j.id, j.long = 'long_' .. j.id, true end
    j.outside = outside
    out[#out + 1] = j
  end
  local best, bestFactor
  for _, j in ipairs(out) do
    local f = M.quote(j, 1, needs, now).factor
    if not bestFactor or f > bestFactor then best, bestFactor = j, f end
  end
  if bestFactor < 1 then best.decent = true end
  out[#out + 1] = M.dropJob(from, seed)
  if M.CONTRACTS then out[#out + 1] = M.contractJob(from, seed) end
  return out
end

-- A board's dangerous contract: parts or bricks over a treacherous section far from town. It is
-- taken here, then the player is relocated to its start and delivers at its finish, like a drop.
-- Roads already delivered stay in rotation and come round again.
function M.contractJob(from, seed)
  seed = tostring(seed or 0)
  local section = contracts.pick(hash01(from.id .. ':contract'), seed)
  if not section then return nil end
  local carried = goods.ofKind('parcel')
  local good = carried[math.floor(hash01(from.id .. ':' .. seed .. ':contract:good') * #carried) + 1]
  return { id = 'contract_' .. good.id .. '_' .. section.id, good = good.id, from = from.id, to = from.id,
    km = section.km, contract = section.id, drop = location.copy(section.finish) }
end

-- Where a board's off-road drop is, for a seed: DROP_MIN to DROP_MAX metres out, heading for a
-- place nearby (give or take DROP_SPREAD degrees), or any way when there is none.
function M.dropPoint(from, seed)
  local key = from.id .. ':' .. tostring(seed or 0) .. ':drop'
  local toward = {}
  for _, p in ipairs(places.within(from, M.DROP_TOWARD)) do if p.id ~= from.id then toward[#toward + 1] = p end end
  table.sort(toward, function(a, b) return a.id < b.id end)
  local bearing
  if #toward > 0 then
    local p = toward[math.floor(hash01(key .. ':toward') * #toward) + 1]
    bearing = location.bearing(from, p) + (hash01(key .. ':spread') * 2 - 1) * M.DROP_SPREAD
  else
    bearing = hash01(key .. ':bearing') * 360
  end
  return location.destination(from, bearing % 360, M.DROP_MIN + (M.DROP_MAX - M.DROP_MIN) * hash01(key .. ':metres'))
end

-- A board's off-road drop job: parts or bricks, taken and paid like any job, delivered at the spot.
function M.dropJob(from, seed)
  seed = tostring(seed or 0)
  local carried = goods.ofKind('parcel')
  local good = carried[math.floor(hash01(from.id .. ':' .. seed .. ':drop:good') * #carried) + 1]
  local drop = M.dropPoint(from, seed)
  return { id = 'drop_' .. good.id .. '_' .. from.id, good = good.id, from = from.id, to = from.id,
    km = location.distance(from, drop) / 1000, drop = drop, jackpot = jackpotFor(from.id .. ':' .. seed .. ':drop:' .. good.id) }
end

-- A share of a job: the whole units it comes to (at least one) and their pay, a straight share
-- of the full load's pay in tens of dollars. share is a percentage.
function M.share(units, pay, share)
  if units <= 0 then return 0, 0 end
  local taken = math.max(1, math.min(units, math.floor(units * share / 100 + 0.5)))
  if taken == units then return units, pay end
  return taken, math.max(10, round10(pay * taken / units))
end

-- The distance a job must have been driven before it delivers, in metres.
function M.drivenNeeded(from, to)
  local d = location.distance(from, to)
  return d and d * M.DRIVEN_SHARE or math.huge
end

return M
