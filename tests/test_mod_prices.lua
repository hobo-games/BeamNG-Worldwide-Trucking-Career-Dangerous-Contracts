local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
local P = require('earthFreight/modPrices')

-- Duramax Diesel Engine Addon parts.
T.eq(P.part('66_postlbz_injectors_stock', 36020), 1800, 'stock injectors no longer $36,020')
T.eq(P.part('66_prelbz_injectors_adjustable', 36020), 3600, 'adjustable injectors')
T.eq(P.part('66_postlbz_emissions_noepa_van', 36003), 1200, 'emissions delete')
T.eq(P.part('66_prelbz_emissions_stock', 36003), 1200, 'stock emissions')
T.eq(P.part('duramax_engine_damage_none', 36003), 2500, 'no wear is a rebuild')
T.eq(P.part('duramax_engine_damage_200k', 36003), 0, 'wear costs nothing')
T.eq(P.part('66_postlbz_ecu_late', 3600), 900, 'engine computer')
T.eq(P.part('66_prelbz_ecu_prelbz_mid_burnside', 3600), 900, 'engine computer for another model')
T.eq(P.part('duramax_ecu_tune_stock', 3600), 0, 'stock tune is free')
T.eq(P.part('duramax_ecu_prelbz_tune_tow', 3600), 600, 'tow tune')
T.eq(P.part('duramax_ecu_tune_performance', 3600), 900, 'performance tune')
T.eq(P.part('duramax_ecu_tune_custom', 3600), 1200, 'custom tune')
T.eq(P.part('duramax_ecu_speed_limit_off', 3600), 0, 'speed limiter is a setting')
T.eq(P.part('pickup_radiator_duramax', 9999), 650, 'radiator')
T.eq(P.part('66_postlbz_turbo_s3_burnside', 720), 4200, 'stage 3 turbo')
T.eq(P.part('66_postlbz_turbo_late', 720), 720, 'stock turbo kept')
T.eq(P.part('66_postlbz_engine', 6700), 6700, 'engine kept')
-- Everything else keeps its own price, or none.
T.eq(P.part('pickup_radiator', 400), 400, 'vanilla part kept')
T.eq(P.part('us_semi_engine_c15', 11000), 11000, 'semi pack part kept')
T.eq(P.part('some_part', nil), nil, 'no price stays no price')
T.eq(P.part(nil, 5), 5, 'no name keeps the price')

-- The whole Duramax package in a D35, from the Modern Brodozer's parts: about $128,500 before.
local brodozer = { ['66_postlbz_injectors_stock'] = 36020, duramax_engine_damage_none = 36003, ['66_postlbz_emissions_stock'] = 36003,
  ['66_postlbz_engine'] = 6700, duramax_ecu_tune_stock = 3600, duramax_ecu_speed_limit_95mph = 3600, ['66_postlbz_ecu_late'] = 3600,
  duramax_transmission_10L1000 = 1350, ['66_postlbz_turbo_late'] = 720, ['66_postlbz_muffler_stock'] = 350, ['66_postlbz_blocks_stock'] = 300 }
local total = 0
for name, value in pairs(brodozer) do total = total + P.part(name, value) end
T.eq(total, 15820, 'a Duramax swap costs about as much as a D-Series engine swap should')

-- Cars.
T.eq(P.car('pickup', 'oldmanspecial', 18000), 78000, 'Old Man Special priced as a D35')
T.eq(P.car('pickup', 'prerunner_duramax', 112000), 230000, 'pre-runner priced as the game\'s')
T.eq(P.car('roamer', 'cophd_dmax', 0), 35000, 'the free Roamer has a price')
T.eq(P.car('us_semi', 'T83_show_truck', 1259000), 1259000, 'other cars keep their Value')
T.eq(P.car('pickup', 'd15_M', 0), nil, 'a $0 car has no price')
T.eq(P.car('pickup', 'd15_M', -5), nil, 'nor a negative one')
T.eq(P.car('pickup', 'd15_M', nil), nil, 'nor a missing one')
T.eq(P.car(nil, nil, 30000), 30000, 'unknown config keeps its Value')
T.done('mod prices')
