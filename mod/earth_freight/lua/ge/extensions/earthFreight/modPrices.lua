-- Fixed prices for parts and cars from add-on mods whose own prices don't fit the game's. The game's
-- price for a part is its jbeam value and for a car its config's Value; a few mods typed in
-- placeholder prices (a $36,003 set of fuel injectors) or none at all, which would turn a parts
-- bill or a car bill into nonsense. Each price here is checked against BeamNG's own cars and parts
-- of the same kind. Pure maths; no game globals.
local M = {}

-- Part prices: the first rule whose Lua pattern matches the part's internal name wins.
-- The Duramax Diesel Engine Addon (mnp_duramax), meant for D-Series hotshot and light-duty hauling.
-- Its engine ($6,700), turbos, long blocks and gearboxes are kept; the rest are put in line with the
-- D-Series' own parts (radiators $400 to $1,100, a whole D35 diesel dually is $72,000).
M.PARTS = {
  -- Emissions controls and the EGR delete: $36,003 each in the mod.
  { '^66_%a+lbz_emissions_', 1200 },
  -- Fuel injectors: $36,020 each in the mod.
  { '^66_%a+lbz_injectors_stock', 1800 },
  { '^66_%a+lbz_injectors_aftermarket', 2800 },
  { '^66_%a+lbz_injectors_adjustable', 3600 },
  -- Engine wear is a setting, not a part ($36,003 each in the mod). Going back to no wear is an
  -- engine rebuild; choosing wear costs nothing.
  { '^duramax_engine_damage_none$', 2500 },
  { '^duramax_engine_damage_', 0 },
  -- The engine computer ($3,600 in the mod), its tunes ($3,600 each, stock included) and the
  -- speed limiter setting ($3,600 each).
  { '^66_%a+lbz_ecu_', 900 },
  { '^duramax_ecu_.*tune_stock$', 0 },
  { '^duramax_ecu_.*tune_tow$', 600 },
  { '^duramax_ecu_.*tune_performance$', 900 },
  { '^duramax_ecu_.*tune_custom$', 1200 },
  { '^duramax_ecu_speed_limit_', 0 },
  -- The radiator: $9,999 in the mod, against $400 to $1,100 for the D-Series' own.
  { '^pickup_radiator_duramax$', 650 },
  { '^roamer_radiator_duramax$', 650 },
  -- Bigger turbos: every stage was $720 in the mod, the same as the stock turbo.
  { '^66_%a+lbz_turbo_s1', 1800 },
  { '^66_%a+lbz_turbo_s2', 2800 },
  { '^66_%a+lbz_turbo_s3', 4200 },
}

-- Car prices, by model and config (the .pc file's name).
M.CARS = {
  -- Duramax D-Series: the mod sold three of them for $18,000, a quarter of BeamNG's own D35 diesel
  -- dually ($72,000), and its pre-runners for under half of BeamNG's ($224,000 and $230,000).
  ['pickup/beatup_worktruck'] = 32000,
  ['pickup/oldmanspecial'] = 78000,
  ['pickup/modernbrodozer'] = 82000,
  ['pickup/prerunner_short_duramax'] = 224000,
  ['pickup/prerunner_duramax'] = 230000,
  -- Duramax swaps outside the D-Series: the Roamer CopHD has no price ($0), and the Hopper LXT-8D's
  -- $5,800 leaves out the engine swap it comes with.
  ['roamer/cophd_dmax'] = 35000,
  ['hopper/street_duramax'] = 19800,
}

-- The price of a part, given its internal name and the price its mod gives it (nil when none).
function M.part(name, value)
  if type(name) == 'string' then
    for _, rule in ipairs(M.PARTS) do
      if name:find(rule[1]) then return rule[2] end
    end
  end
  return value
end

-- The price of a car config, given its model, its config's name and the Value its mod gives it.
-- A Value of $0 or less is no price at all, so the dealer's flat price applies instead.
function M.car(model, key, value)
  local fixed = type(model) == 'string' and type(key) == 'string' and M.CARS[model .. '/' .. key]
  if fixed then return fixed end
  if type(value) ~= 'number' or value ~= value or value <= 0 or value == math.huge then return nil end
  return value
end

return M
