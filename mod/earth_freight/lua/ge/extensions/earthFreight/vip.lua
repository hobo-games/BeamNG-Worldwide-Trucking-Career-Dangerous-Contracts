-- VIP Race Transit (MadMerick, 5 Dec): get a VIP between an airport and a famous racetrack against the clock, in any
-- car the player has bought and built. Airport to track gets them there before first practice; track to airport gets
-- them to their flight. The VIPs are star drivers, team bosses, chief mechanics and drivers' families, every name
-- made up. Two jobs are on offer at a time: online the server keeps them, the same two for everyone, and when one is
-- done another takes its place REPLACE_SECONDS later (anyone already on the old one can still finish it); in single
-- player the game keeps its own two the same way.
--
-- The clock starts when the passenger gets in (Pick up passenger). The time to beat is START_SECONDS to get going
-- (out of the airport or the paddock, onto the main road) plus the road km at the pace, one average speed for every
-- job: AVERAGE_KMH in single player and to start with online. Online the server learns it from the runs players
-- finish (the learning pace, between MIN_KMH and MAX_KMH) and sends it, and its START_SECONDS, with the board.
-- MadMerick, 6 Dec: 70 km/h and no start allowance was far too easy. Two real runs on the server: Indianapolis
-- airport to the Speedway (22.4 km) in 13:43 against 19:12, and Buriram circuit to the airport (42 km) in 21:16
-- against 36:00, both early with minutes to spare (98 and 118 km/h). At 105 km/h plus 1:30 they get 14:18 and 25:30:
-- the Indianapolis run is on time but misses the bonus, and Buriram's 118 km/h only just makes it. Arrive in EARLY_SHARE of the time or less for BONUS_SHARE more pay; late by up to
-- LATE_SHARE of the time pays LATE_PAY_SHARE; later than that the VIP has missed their flight or the session and
-- nothing is paid. The pay is PAY_PER_KM of road, whatever the pace (set when the pace was 70 km/h: about $4,000 a
-- minute then, what the best big-truck fuel runs earn).
--
-- ROUTES: every airport with airline flights within 50 km of a well-known circuit (OurAirports, F1DB and Wikipedia
-- for where they are; OpenStreetMap routing for km, the road distance). Each point is on the road nearest the airport's
-- reference point or the circuit's middle (OpenStreetMap routing again), so it can be driven to; not checked in game. Pure data and maths; the controller's side is vipRuns.lua.
-- The server (the private trucking-server repo) keeps a copy of each route's id and km, and the same maths: a test
-- there checks they agree.
local location = require('earthFreight/location')
local M = {}

-- One-line settings. Tune these after testing in game.
M.AVERAGE_KMH, M.MIN_KMH, M.MAX_KMH, M.START_SECONDS = 105, 90, 150, 90
M.EARLY_SHARE, M.BONUS_SHARE, M.LATE_SHARE, M.LATE_PAY_SHARE = 0.9, 0.2, 1.1, 0.5
M.PAY_PER_KM = 3400
-- Jobs on offer at a time, and how long after one is done another takes its place.
M.BOARD_SIZE, M.REPLACE_SECONDS = 2, 180
-- Teleport to pickup lands this far from the pickup spot, in a random direction, so two players picking up the same
-- VIP don't land on top of each other.
M.LAND_MIN_METRES, M.LAND_MAX_METRES = 12, 40
-- Pick up within PICKUP_METRES of the pickup spot, and arrive by stopping within ARRIVE_METRES of the drop spot
-- (MadMerick, 5 Dec: a 150 m circle). Each spot is on the road nearest the airport's or circuit's middle.
M.PICKUP_METRES, M.ARRIVE_METRES = 150, 150
-- A run faster than this on average over the road km isn't believed (the server's check).
M.BELIEVE_KMH = 250

-- Which way a job goes.
M.TO_TRACK, M.TO_AIRPORT = 'to_track', 'to_airport'

M.ROUTES = {
  { id = 'daytona_international_speedway_dab', track = 'Daytona International Speedway', airport = 'Daytona Beach International Airport', iata = 'DAB', country = 'USA', km = 2.9,
    air = { latitude = 29.18372, longitude = -81.05920 }, circuit = { latitude = 29.18541, longitude = -81.06906 } },
  { id = 'autodromo_hermanos_rodriguez_mex', track = 'Autódromo Hermanos Rodríguez', airport = 'Mexico City Benito Juárez International Airport', iata = 'MEX', country = 'Mexico', km = 4.4,
    air = { latitude = 19.43070, longitude = -99.06835 }, circuit = { latitude = 19.40352, longitude = -99.08813 } },
  { id = 'madring_mad', track = 'Madring (Madrid street circuit)', airport = 'Adolfo Suárez Madrid–Barajas Airport', iata = 'MAD', country = 'Spain', km = 7.0,
    air = { latitude = 40.49189, longitude = -3.57062 }, circuit = { latitude = 40.46536, longitude = -3.61530 } },
  { id = 'charlotte_motor_speedway_usa', track = 'Charlotte Motor Speedway', airport = 'Concord-Padgett Regional Airport', iata = 'USA', country = 'USA', km = 7.7,
    air = { latitude = 35.38584, longitude = -80.71257 }, circuit = { latitude = 35.35249, longitude = -80.68244 } },
  { id = 'donington_park_ema', track = 'Donington Park', airport = 'East Midlands Airport', iata = 'EMA', country = 'UK', km = 9.0,
    air = { latitude = 52.82936, longitude = -1.32493 }, circuit = { latitude = 52.83023, longitude = -1.37958 } },
  { id = 'circuito_de_jerez_xry', track = 'Circuito de Jerez', airport = 'Jerez Airport', iata = 'XRY', country = 'Spain', km = 9.9,
    air = { latitude = 36.74300, longitude = -6.05755 }, circuit = { latitude = 36.70818, longitude = -6.03427 } },
  { id = 'long_beach_street_circuit_lgb', track = 'Long Beach Street Circuit', airport = 'Long Beach International Airport', iata = 'LGB', country = 'USA', km = 10.5,
    air = { latitude = 33.81759, longitude = -118.14444 }, circuit = { latitude = 33.76640, longitude = -118.19236 } },
  { id = 'norisring_nue', track = 'Norisring', airport = 'Nuremberg Airport', iata = 'NUE', country = 'Germany', km = 10.8,
    air = { latitude = 49.49427, longitude = 11.07892 }, circuit = { latitude = 49.43191, longitude = 11.12549 } },
  { id = 'sepang_international_circuit_kul', track = 'Sepang International Circuit', airport = 'Kuala Lumpur International Airport', iata = 'KUL', country = 'Malaysia', km = 10.9,
    air = { latitude = 2.74544, longitude = 101.70979 }, circuit = { latitude = 2.76337, longitude = 101.73907 } },
  { id = 'sochi_autodrom_aer', track = 'Sochi Autodrom', airport = 'Sochi International Airport', iata = 'AER', country = 'Russia', km = 10.9,
    air = { latitude = 43.45229, longitude = 39.95435 }, circuit = { latitude = 43.41023, longitude = 39.96760 } },
  { id = 'hidden_valley_raceway_drw', track = 'Hidden Valley Raceway (Darwin)', airport = 'Darwin International Airport / RAAF Darwin', iata = 'DRW', country = 'Australia', km = 11.9,
    air = { latitude = -12.41375, longitude = 130.88228 }, circuit = { latitude = -12.44950, longitude = 130.90710 } },
  { id = 'adelaide_street_circuit_adl', track = 'Adelaide Street Circuit', airport = 'Adelaide International Airport', iata = 'ADL', country = 'Australia', km = 12.1,
    air = { latitude = -34.94780, longitude = 138.53015 }, circuit = { latitude = -34.92776, longitude = 138.61727 } },
  { id = 'mount_panorama_bhs', track = 'Mount Panorama (Bathurst)', airport = 'Bathurst Airport', iata = 'BHS', country = 'Australia', km = 12.6,
    air = { latitude = -33.41250, longitude = 149.65544 }, circuit = { latitude = -33.44850, longitude = 149.55433 } },
  { id = 'sandown_raceway_mbw', track = 'Sandown Raceway', airport = 'Melbourne Moorabbin Airport', iata = 'MBW', country = 'Australia', km = 13.7,
    air = { latitude = -37.97677, longitude = 145.09505 }, circuit = { latitude = -37.95007, longitude = 145.16407 } },
  { id = 'guia_circuit_mfm', track = 'Guia Circuit (Macau)', airport = 'Macau International Airport', iata = 'MFM', country = 'Macau', km = 14.2,
    air = { latitude = 22.14690, longitude = 113.58746 }, circuit = { latitude = 22.19749, longitude = 113.55048 } },
  { id = 'laguna_seca_mry', track = 'Laguna Seca', airport = 'Monterey Regional Airport', iata = 'MRY', country = 'USA', km = 14.4,
    air = { latitude = 36.58677, longitude = -121.84690 }, circuit = { latitude = 36.58459, longitude = -121.75348 } },
  { id = 'autodromo_internacional_de_curitiba_cwb', track = 'Autódromo Internacional de Curitiba', airport = 'Curitiba-Afonso Pena International Airport', iata = 'CWB', country = 'Brazil', km = 15.0,
    air = { latitude = -25.53141, longitude = -49.17756 }, circuit = { latitude = -25.44478, longitude = -49.19603 } },
  { id = 'interlagos_cgh', track = 'Interlagos', airport = 'Congonhas–Deputado Freitas Nobre Airport', iata = 'CGH', country = 'Brazil', km = 15.4,
    air = { latitude = -23.62683, longitude = -46.65221 }, circuit = { latitude = -23.70088, longitude = -46.69664 } },
  { id = 'circuit_ricardo_tormo_vlc', track = 'Circuit Ricardo Tormo', airport = 'Valencia Airport', iata = 'VLC', country = 'Spain', km = 16.5,
    air = { latitude = 39.49359, longitude = -0.48151 }, circuit = { latitude = 39.48517, longitude = -0.62654 } },
  { id = 'misano_world_circuit_rmi', track = 'Misano World Circuit', airport = 'Federico Fellini International Airport', iata = 'RMI', country = 'Italy', km = 16.9,
    air = { latitude = 44.01908, longitude = 12.60922 }, circuit = { latitude = 43.96160, longitude = 12.68291 } },
  { id = 'algarve_international_circuit_prm', track = 'Algarve International Circuit (Portimão)', airport = 'Portimão Airport', iata = 'PRM', country = 'Portugal', km = 17.0,
    air = { latitude = 37.14904, longitude = -8.58315 }, circuit = { latitude = 37.22191, longitude = -8.62965 } },
  { id = 'circuit_of_the_americas_aus', track = 'Circuit of the Americas', airport = 'Austin Bergstrom International Airport', iata = 'AUS', country = 'USA', km = 17.7,
    air = { latitude = 30.20276, longitude = -97.66508 }, circuit = { latitude = 30.13293, longitude = -97.64096 } },
  { id = 'jeddah_corniche_circuit_jed', track = 'Jeddah Corniche Circuit', airport = 'King Abdulaziz International Airport', iata = 'JED', country = 'Saudi Arabia', km = 18.1,
    air = { latitude = 21.67926, longitude = 39.16145 }, circuit = { latitude = 21.54329, longitude = 39.17257 } },
  { id = 'bristol_motor_speedway_tri', track = 'Bristol Motor Speedway', airport = 'Tri-Cities Regional TN/VA Airport', iata = 'TRI', country = 'USA', km = 19.0,
    air = { latitude = 36.47601, longitude = -82.41059 }, circuit = { latitude = 36.51471, longitude = -82.25688 } },
  { id = 'yas_marina_circuit_auh', track = 'Yas Marina Circuit', airport = 'Zayed International Airport', iata = 'AUH', country = 'UAE', km = 19.6,
    air = { latitude = 24.43838, longitude = 54.65235 }, circuit = { latitude = 24.46719, longitude = 54.60307 } },
  { id = 'sportsland_sugo_sdj', track = 'Sportsland Sugo', airport = 'Sendai Airport', iata = 'SDJ', country = 'Japan', km = 20.6,
    air = { latitude = 38.14218, longitude = 140.91572 }, circuit = { latitude = 38.13854, longitude = 140.77672 } },
  { id = 'charade_circuit_cfe', track = 'Charade Circuit', airport = 'Clermont-Ferrand Auvergne airport', iata = 'CFE', country = 'France', km = 21.7,
    air = { latitude = 45.78504, longitude = 3.17008 }, circuit = { latitude = 45.74783, longitude = 3.03922 } },
  { id = 'miami_international_autodrome_fll', track = 'Miami International Autodrome', airport = 'Fort Lauderdale Hollywood International Airport', iata = 'FLL', country = 'USA', km = 21.7,
    air = { latitude = 26.07085, longitude = -80.15500 }, circuit = { latitude = 25.95849, longitude = -80.24012 } },
  { id = 'hockenheimring_mhg', track = 'Hockenheimring', airport = 'Mannheim-City Airport', iata = 'MHG', country = 'Germany', km = 21.8,
    air = { latitude = 49.47182, longitude = 8.51407 }, circuit = { latitude = 49.32761, longitude = 8.56595 } },
  { id = 'marina_bay_street_circuit_sin', track = 'Marina Bay Street Circuit', airport = 'Singapore Changi Airport', iata = 'SIN', country = 'Singapore', km = 22.1,
    air = { latitude = 1.34919, longitude = 103.99727 }, circuit = { latitude = 1.29152, longitude = 103.86375 } },
  { id = 'istanbul_park_saw', track = 'Istanbul Park', airport = 'Istanbul Sabiha Gökçen International Airport', iata = 'SAW', country = 'Turkey', km = 22.3,
    air = { latitude = 40.89528, longitude = 29.31095 }, circuit = { latitude = 40.95076, longitude = 29.40523 } },
  { id = 'indianapolis_ind', track = 'Indianapolis Motor Speedway', airport = 'Indianapolis International Airport', iata = 'IND', country = 'USA', km = 22.4,
    air = { latitude = 39.71401, longitude = -86.29665 }, circuit = { latitude = 39.79846, longitude = -86.23251 } },
  { id = 'barber_motorsports_park_bhm', track = 'Barber Motorsports Park', airport = 'Birmingham-Shuttlesworth International Airport', iata = 'BHM', country = 'USA', km = 23.2,
    air = { latitude = 33.56223, longitude = -86.75073 }, circuit = { latitude = 33.53328, longitude = -86.61979 } },
  { id = 'jarama_mad', track = 'Jarama', airport = 'Adolfo Suárez Madrid–Barajas Airport', iata = 'MAD', country = 'Spain', km = 23.3,
    air = { latitude = 40.49189, longitude = -3.57062 }, circuit = { latitude = 40.61715, longitude = -3.58539 } },
  { id = 'las_vegas_strip_circuit_las', track = 'Las Vegas Strip Circuit', airport = 'Harry Reid International Airport', iata = 'LAS', country = 'USA', km = 23.5,
    air = { latitude = 36.08222, longitude = -115.15180 }, circuit = { latitude = 36.17495, longitude = -115.13632 } },
  { id = 'monza_lin', track = 'Monza', airport = 'Milano Linate Airport', iata = 'LIN', country = 'Italy', km = 25.2,
    air = { latitude = 45.44470, longitude = 9.27497 }, circuit = { latitude = 45.62096, longitude = 9.28987 } },
  { id = 'circuit_gilles_villeneuve_yul', track = 'Circuit Gilles Villeneuve', airport = 'Montreal / Pierre Elliott Trudeau International Airport', iata = 'YUL', country = 'Canada', km = 26.0,
    air = { latitude = 45.46776, longitude = -73.74329 }, circuit = { latitude = 45.50052, longitude = -73.52289 } },
  { id = 'mandalika_international_street_circuit_lop', track = 'Mandalika International Street Circuit', airport = 'Lombok International Airport', iata = 'LOP', country = 'Indonesia', km = 26.2,
    air = { latitude = -8.75702, longitude = 116.27881 }, circuit = { latitude = -8.89526, longitude = 116.30582 } },
  { id = 'zandvoort_ams', track = 'Zandvoort', airport = 'Amsterdam Airport Schiphol', iata = 'AMS', country = 'Netherlands', km = 26.7,
    air = { latitude = 52.30861, longitude = 4.76346 }, circuit = { latitude = 52.38875, longitude = 4.54109 } },
  { id = 'tt_circuit_assen_grq', track = 'TT Circuit Assen', airport = 'Groningen Airport Eelde', iata = 'GRQ', country = 'Netherlands', km = 26.7,
    air = { latitude = 53.11799, longitude = 6.58029 }, circuit = { latitude = 52.96126, longitude = 6.52377 } },
  { id = 'aintree_lpl', track = 'Aintree', airport = 'Liverpool John Lennon Airport', iata = 'LPL', country = 'UK', km = 26.8,
    air = { latitude = 53.33574, longitude = -2.84906 }, circuit = { latitude = 53.47711, longitude = -2.94096 } },
  { id = 'brno_circuit_brq', track = 'Brno Circuit', airport = 'Brno-Tuřany Airport', iata = 'BRQ', country = 'Czechia', km = 28.0,
    air = { latitude = 49.14915, longitude = 16.69299 }, circuit = { latitude = 49.20396, longitude = 16.45059 } },
  { id = 'shanghai_international_circuit_sha', track = 'Shanghai International Circuit', airport = 'Shanghai Hongqiao International Airport', iata = 'SHA', country = 'China', km = 29.0,
    air = { latitude = 31.19650, longitude = 121.34217 }, circuit = { latitude = 31.33889, longitude = 121.21972 } },
  { id = 'buddh_international_circuit_dxn', track = 'Buddh International Circuit', airport = 'Noida International Airport', iata = 'DXN', country = 'India', km = 29.0,
    air = { latitude = 28.17575, longitude = 77.61026 }, circuit = { latitude = 28.35049, longitude = 77.53478 } },
  { id = 'world_wide_technology_raceway_stl', track = 'World Wide Technology Raceway (Gateway)', airport = 'St. Louis Lambert International Airport', iata = 'STL', country = 'USA', km = 29.8,
    air = { latitude = 38.74445, longitude = -90.37038 }, circuit = { latitude = 38.65074, longitude = -90.13564 } },
  { id = 'albert_park_mel', track = 'Albert Park', airport = 'Melbourne Airport', iata = 'MEL', country = 'Australia', km = 29.9,
    air = { latitude = -37.67170, longitude = 144.83428 }, circuit = { latitude = -37.84963, longitude = 144.96845 } },
  { id = 'autodromo_de_buenos_aires_aep', track = 'Autódromo de Buenos Aires', airport = 'Aeroparque Jorge Newbery', iata = 'AEP', country = 'Argentina', km = 30.1,
    air = { latitude = -34.56100, longitude = -58.41776 }, circuit = { latitude = -34.69673, longitude = -58.46017 } },
  { id = 'kyalami_hla', track = 'Kyalami', airport = 'Lanseria International Airport', iata = 'HLA', country = 'South Africa', km = 30.3,
    air = { latitude = -25.93825, longitude = 27.92430 }, circuit = { latitude = -25.99873, longitude = 28.06904 } },
  { id = 'dubai_autodrome_dwc', track = 'Dubai Autodrome', airport = 'Al Maktoum International Airport', iata = 'DWC', country = 'UAE', km = 30.9,
    air = { latitude = 24.89983, longitude = 55.16481 }, circuit = { latitude = 25.04951, longitude = 55.23935 } },
  { id = 'madras_international_circuit_maa', track = 'Madras International Circuit', airport = 'Chennai International Airport', iata = 'MAA', country = 'India', km = 31.3,
    air = { latitude = 12.98978, longitude = 80.16710 }, circuit = { latitude = 13.00253, longitude = 79.98584 } },
  { id = 'circuit_de_monaco_nce', track = 'Circuit de Monaco', airport = 'Nice-Côte d\'Azur Airport', iata = 'NCE', country = 'Monaco', km = 32.1,
    air = { latitude = 43.65840, longitude = 7.21587 }, circuit = { latitude = 43.73472, longitude = 7.42055 } },
  { id = 'sydney_motorsport_park_wsi', track = 'Sydney Motorsport Park', airport = 'Western Sydney International (Nancy-Bird Walton) Airport', iata = 'WSI', country = 'Australia', km = 32.3,
    air = { latitude = -33.88273, longitude = 150.70940 }, circuit = { latitude = -33.80430, longitude = 150.87069 } },
  { id = 'baku_city_circuit_gyd', track = 'Baku City Circuit', airport = 'Heydar Aliyev International Airport', iata = 'GYD', country = 'Azerbaijan', km = 32.8,
    air = { latitude = 40.47999, longitude = 50.04718 }, circuit = { latitude = 40.37269, longitude = 49.85323 } },
  { id = 'knockhill_edi', track = 'Knockhill', airport = 'Edinburgh Airport', iata = 'EDI', country = 'UK', km = 33.0,
    air = { latitude = 55.95184, longitude = -3.37290 }, circuit = { latitude = 56.12730, longitude = -3.50402 } },
  { id = 'estoril_lis', track = 'Estoril', airport = 'Lisbon Humberto Delgado Airport', iata = 'LIS', country = 'Portugal', km = 33.0,
    air = { latitude = 38.78067, longitude = -9.13813 }, circuit = { latitude = 38.75082, longitude = -9.39417 } },
  { id = 'brands_hatch_lcy', track = 'Brands Hatch', airport = 'London City Airport', iata = 'LCY', country = 'UK', km = 33.2,
    air = { latitude = 51.50294, longitude = 0.05491 }, circuit = { latitude = 51.35656, longitude = 0.26242 } },
  { id = 'hungaroring_bud', track = 'Hungaroring', airport = 'Budapest Liszt Ferenc International Airport', iata = 'BUD', country = 'Hungary', km = 34.6,
    air = { latitude = 47.43003, longitude = 19.26261 }, circuit = { latitude = 47.58222, longitude = 19.25120 } },
  { id = 'atlanta_motor_speedway_atl', track = 'Atlanta Motor Speedway', airport = 'Hartsfield Jackson Atlanta International Airport', iata = 'ATL', country = 'USA', km = 35.0,
    air = { latitude = 33.64034, longitude = -84.42708 }, circuit = { latitude = 33.38354, longitude = -84.31803 } },
  { id = 'texas_motor_speedway_ftw', track = 'Texas Motor Speedway', airport = 'Fort Worth Meacham International Airport', iata = 'FTW', country = 'USA', km = 35.3,
    air = { latitude = 32.81691, longitude = -97.36269 }, circuit = { latitude = 33.03752, longitude = -97.28535 } },
  { id = 'korea_international_circuit_mwx', track = 'Korea International Circuit', airport = 'Muan International Airport', iata = 'MWX', country = 'South Korea', km = 35.7,
    air = { latitude = 34.99139, longitude = 126.38079 }, circuit = { latitude = 34.73407, longitude = 126.41563 } },
  { id = 'lusail_international_circuit_doh', track = 'Lusail International Circuit', airport = 'Hamad International Airport', iata = 'DOH', country = 'Qatar', km = 35.9,
    air = { latitude = 25.27336, longitude = 51.60793 }, circuit = { latitude = 25.48952, longitude = 51.45392 } },
  { id = 'watkins_glen_elm', track = 'Watkins Glen', airport = 'Elmira Corning Regional Airport', iata = 'ELM', country = 'USA', km = 36.4,
    air = { latitude = 42.16009, longitude = -76.88996 }, circuit = { latitude = 42.33691, longitude = -76.92754 } },
  { id = 'sentul_international_circuit_hlp', track = 'Sentul International Circuit', airport = 'Halim Perdanakusuma International Airport', iata = 'HLP', country = 'Indonesia', km = 36.7,
    air = { latitude = -6.26441, longitude = 106.88703 }, circuit = { latitude = -6.53582, longitude = 106.85688 } },
  { id = 'snetterton_circuit_nwi', track = 'Snetterton Circuit', airport = 'Norwich Airport', iata = 'NWI', country = 'UK', km = 38.2,
    air = { latitude = 52.67878, longitude = 1.27755 }, circuit = { latitude = 52.46660, longitude = 0.94835 } },
  { id = 'bahrain_international_circuit_bah', track = 'Bahrain International Circuit', airport = 'Bahrain International Airport', iata = 'BAH', country = 'Bahrain', km = 38.3,
    air = { latitude = 26.26415, longitude = 50.63574 }, circuit = { latitude = 26.03248, longitude = 50.51108 } },
  { id = 'canadian_tire_motorsport_park_ypq', track = 'Canadian Tire Motorsport Park (Mosport)', airport = 'Peterborough Regional Airport', iata = 'YPQ', country = 'Canada', km = 38.3,
    air = { latitude = 44.23335, longitude = -78.36174 }, circuit = { latitude = 44.05021, longitude = -78.67782 } },
  { id = 'autopolis_kmj', track = 'Autopolis', airport = 'Kumamoto Airport', iata = 'KMJ', country = 'Japan', km = 38.9,
    air = { latitude = 32.83760, longitude = 130.85490 }, circuit = { latitude = 33.03703, longitude = 130.97307 } },
  { id = 'las_vegas_motor_speedway_las', track = 'Las Vegas Motor Speedway', airport = 'Harry Reid International Airport', iata = 'LAS', country = 'USA', km = 40.4,
    air = { latitude = 36.08222, longitude = -115.15180 }, circuit = { latitude = 36.27159, longitude = -115.01138 } },
  { id = 'oulton_park_lpl', track = 'Oulton Park', airport = 'Liverpool John Lennon Airport', iata = 'LPL', country = 'UK', km = 40.7,
    air = { latitude = 53.33574, longitude = -2.84906 }, circuit = { latitude = 53.17766, longitude = -2.61444 } },
  { id = 'circuit_de_barcelona_catalunya_bcn', track = 'Circuit de Barcelona-Catalunya', airport = 'Josep Tarradellas Barcelona-El Prat Airport', iata = 'BCN', country = 'Spain', km = 41.5,
    air = { latitude = 41.29537, longitude = 2.07608 }, circuit = { latitude = 41.56954, longitude = 2.26209 } },
  { id = 'buriram_international_circuit_bfv', track = 'Buriram International Circuit', airport = 'Buri Ram Airport', iata = 'BFV', country = 'Thailand', km = 42.0,
    air = { latitude = 15.22793, longitude = 103.25534 }, circuit = { latitude = 14.96284, longitude = 103.08499 } },
  { id = 'zhuhai_international_circuit_mfm', track = 'Zhuhai International Circuit', airport = 'Macau International Airport', iata = 'MFM', country = 'China', km = 42.2,
    air = { latitude = 22.14690, longitude = 113.58746 }, circuit = { latitude = 22.36728, longitude = 113.55656 } },
  { id = 'mugello_flr', track = 'Mugello', airport = 'Florence Airport, Peretola', iata = 'FLR', country = 'Italy', km = 44.2,
    air = { latitude = 43.80734, longitude = 11.20437 }, circuit = { latitude = 43.99740, longitude = 11.37227 } },
  { id = 'kuwait_motor_town_kwi', track = 'Kuwait Motor Town', airport = 'Kuwait International Airport', iata = 'KWI', country = 'Kuwait', km = 45.2,
    air = { latitude = 29.22281, longitude = 47.97650 }, circuit = { latitude = 28.92951, longitude = 48.14548 } },
  { id = 'imola_frl', track = 'Imola', airport = 'Forlì-Luigi Ridolfi International Airport', iata = 'FRL', country = 'Italy', km = 46.0,
    air = { latitude = 44.19360, longitude = 12.06760 }, circuit = { latitude = 44.34126, longitude = 11.71348 } },
  { id = 'sonoma_raceway_ccr', track = 'Sonoma Raceway', airport = 'Buchanan Field', iata = 'CCR', country = 'USA', km = 47.4,
    air = { latitude = 37.99077, longitude = -122.06007 }, circuit = { latitude = 38.16071, longitude = -122.45512 } },
  { id = 'circuit_paul_ricard_tln', track = 'Circuit Paul Ricard', airport = 'Toulon-Hyères Airport', iata = 'TLN', country = 'France', km = 47.5,
    air = { latitude = 43.09795, longitude = 6.14068 }, circuit = { latitude = 43.25016, longitude = 5.79126 } },
  { id = 'zolder_mst', track = 'Zolder', airport = 'Maastricht Aachen Airport', iata = 'MST', country = 'Belgium', km = 47.8,
    air = { latitude = 50.91213, longitude = 5.76664 }, circuit = { latitude = 50.98871, longitude = 5.25643 } },
  { id = 'okayama_international_circuit_okj', track = 'Okayama International Circuit', airport = 'Okayama Momotaro Airport', iata = 'OKJ', country = 'Japan', km = 48.7,
    air = { latitude = 34.75592, longitude = 133.85857 }, circuit = { latitude = 34.91524, longitude = 134.22096 } },
  { id = 'slovakia_ring_bts', track = 'Slovakia Ring', airport = 'M. R. Štefánik Airport', iata = 'BTS', country = 'Slovakia', km = 49.5,
    air = { latitude = 48.17283, longitude = 17.21252 }, circuit = { latitude = 48.05390, longitude = 17.57080 } },
  { id = 'homesteadmiami_speedway_mia', track = 'Homestead–Miami Speedway', airport = 'Miami International Airport', iata = 'MIA', country = 'USA', km = 50.5,
    air = { latitude = 25.79681, longitude = -80.29153 }, circuit = { latitude = 25.45236, longitude = -80.40884 } },
  { id = 'highlands_motorsport_park_zqn', track = 'Highlands Motorsport Park', airport = 'Queenstown Airport', iata = 'ZQN', country = 'New Zealand', km = 51.2,
    air = { latitude = -45.02134, longitude = 168.74706 }, circuit = { latitude = -45.05722, longitude = 169.16396 } },
  { id = 'thruxton_circuit_sou', track = 'Thruxton Circuit', airport = 'Southampton Airport', iata = 'SOU', country = 'UK', km = 56.3,
    air = { latitude = 50.95107, longitude = -1.36038 }, circuit = { latitude = 51.21089, longitude = -1.60493 } },
  { id = 'hampton_downs_motorsport_park_akl', track = 'Hampton Downs Motorsport Park', airport = 'Auckland International Airport', iata = 'AKL', country = 'New Zealand', km = 57.0,
    air = { latitude = -37.00645, longitude = 174.78747 }, circuit = { latitude = -37.35499, longitude = 175.07498 } },
  { id = 'goodwood_circuit_sou', track = 'Goodwood Circuit', airport = 'Southampton Airport', iata = 'SOU', country = 'UK', km = 57.6,
    air = { latitude = 50.95107, longitude = -1.36038 }, circuit = { latitude = 50.86008, longitude = -0.75530 } },
  { id = 'pocono_raceway_avp', track = 'Pocono Raceway', airport = 'Wilkes-Barre/Scranton International Airport', iata = 'AVP', country = 'USA', km = 59.4,
    air = { latitude = 41.33812, longitude = -75.72670 }, circuit = { latitude = 41.06112, longitude = -75.50857 } },
  { id = 'mobility_resort_motegi_ibr', track = 'Mobility Resort Motegi', airport = 'Ibaraki Airport', iata = 'IBR', country = 'Japan', km = 60.4,
    air = { latitude = 36.18239, longitude = 140.41208 }, circuit = { latitude = 36.53320, longitude = 140.22805 } },
  { id = 'lausitzring_drs', track = 'Lausitzring', airport = 'Dresden Airport', iata = 'DRS', country = 'Germany', km = 62.0,
    air = { latitude = 51.13547, longitude = 13.76722 }, circuit = { latitude = 51.53286, longitude = 13.92117 } },
  { id = 'spa_francorchamps_lgg', track = 'Spa-Francorchamps', airport = 'Liège Airport', iata = 'LGG', country = 'Belgium', km = 64.1,
    air = { latitude = 50.64137, longitude = 5.44330 }, circuit = { latitude = 50.43728, longitude = 5.97216 } },
  { id = 'tsukuba_circuit_ibr', track = 'Tsukuba Circuit', airport = 'Ibaraki Airport', iata = 'IBR', country = 'Japan', km = 68.5,
    air = { latitude = 36.18239, longitude = 140.41208 }, circuit = { latitude = 36.15169, longitude = 139.92102 } },
  { id = 'vallelunga_circuit_fco', track = 'Vallelunga Circuit', airport = 'Rome–Fiumicino Leonardo da Vinci International Airport', iata = 'FCO', country = 'Italy', km = 68.9,
    air = { latitude = 41.80356, longitude = 12.25247 }, circuit = { latitude = 42.16044, longitude = 12.36700 } },
  { id = 'silverstone_ltn', track = 'Silverstone', airport = 'London Luton Airport', iata = 'LTN', country = 'UK', km = 71.8,
    air = { latitude = 51.87401, longitude = -0.36321 }, circuit = { latitude = 52.07856, longitude = -1.01733 } },
  { id = 'nurburgring_hhn', track = 'Nürburgring', airport = 'Frankfurt-Hahn Airport', iata = 'HHN', country = 'Germany', km = 75.1,
    air = { latitude = 49.94759, longitude = 7.25869 }, circuit = { latitude = 50.33559, longitude = 6.94745 } },
  { id = 'suzuka_ngo', track = 'Suzuka', airport = 'Chubu Centrair International Airport', iata = 'NGO', country = 'Japan', km = 78.7,
    air = { latitude = 34.85834, longitude = 136.80500 }, circuit = { latitude = 34.84291, longitude = 136.54106 } },
}
M.BY_ID = {}
for _, r in ipairs(M.ROUTES) do M.BY_ID[r.id] = r end

-- The VIPs. A job names its kind and a number (who) that picks the name and, for some kinds, a title.
M.KINDS = { 'driver', 'boss', 'mechanic', 'family' }
M.NAMES = {
  driver = {
    'Marco Valenti', 'Elias Brandt', 'Tomas Rehnquist', 'Rafael Ostrander', 'Kenji Arakawa', 'Luca Ferraro',
    'Dmitri Volkonsky', 'Jonah Whitcombe', 'Sebastien Laroque', 'Matteo Calvaresi', 'Nils Engstrand', 'Callum Dunmore',
    'Diego Sarmiento', 'Henrik Falkstad', 'Oscar Penhaligon', 'Yuto Hayashida', 'Andre Montclair', 'Felipe Cardoso',
    'Jasper Vandermolen', 'Ruben Aldana', 'Theo Marchetti', 'Kai Lindqvist', 'Ewan McCrindle', 'Pablo Etxeberria',
    'Stefan Kowalczyk', 'Arjun Mehrotra', 'Bastian Kohler', 'Gael Fontaine', 'Mikael Haarvik', 'Leon Achterberg',
    'Ivo Petrakis', 'Dante Moretti', 'Hugo Delacroix', 'Ryo Takamine', 'Emil Sandborg', 'Wesley Carrington',
    'Joaquin Ibarrola', 'Viktor Szalai', 'Fraser Galbraith', 'Nico Albrecht', 'Tobias Rennert', 'Santiago Varela',
    'Ayrton Quill', 'Lars Brekke', 'Mateus Fonseca', 'Kofi Asante', 'Zane Holloway', 'Pietro Lanzani',
    'Ines Valcourt', 'Sofia Brandolini', 'Mia Kestrel', 'Hana Morimoto', 'Clara Westerhout', 'Ava Lindgren',
    'Elena Varga', 'Jade Okonkwo', 'Freya Halvorsen', 'Lucia Bellandi', 'Nadia Rostova', 'Tess Calloway',
  },
  boss = {
    'Gerhard Vollmer', 'Antonio Bellucci', 'Reginald Ashcombe', 'Claude Marchand', 'Hiroshi Tanabe', 'Franco Santangelo',
    'Ulrich Brenner', 'Desmond Pryce', 'Rolf Eckhart', 'Victor Lamartine', 'Margaret Thorne', 'Giulia Benedetti',
    'Howard Kingsley', 'Patrice Duvalier', 'Bernd Hollmann', 'Renata Costa', 'Ingrid Solberg', 'Alastair Fenwick',
    'Silvio Mancuso', 'Yolanda Prieto', 'Konrad Weissmann', 'Celeste Armitage', 'Takeshi Ogura', 'Bram de Waal',
    'Oliver Strathmore',
  },
  mechanic = {
    'Gus Pemberton', 'Rocco Tedeschi', 'Benny Albrighton', 'Sven Gudmundsson', 'Paco Herrero', 'Dieter Schalk',
    'Mick Rafferty', 'Taro Kinoshita', 'Jules Perrault', 'Wade Brannigan', 'Enzo Galimberti', 'Hamish Lockhart',
    'Kurt Wendling', 'Rosa Medeiros', 'Abby Tranter', 'Lukas Novotny', 'Mo Haddad', 'Fergus Doyle', 'Nina Haugland',
    'Pedro Quintana', 'Shane Whitlock', 'Otto Rasmussen', 'Bea Castellanos', 'Ray Chilcott', 'Yannick Morel',
  },
  family = {
    'Isabella Valenti', 'Greta Brandt', 'Anna Rehnquist', 'Lena Arakawa', 'Chiara Ferraro', 'Olga Volkonsky',
    'Martha Whitcombe', 'Camille Laroque', 'Paola Calvaresi', 'Astrid Engstrand', 'Fiona Dunmore', 'Lucia Sarmiento',
    'Maja Falkstad', 'Rose Penhaligon', 'Aiko Hayashida', 'Celine Montclair', 'Beatriz Cardoso', 'Femke Vandermolen',
    'Carmen Aldana', 'Sara Marchetti', 'Linnea Lindqvist', 'Moira McCrindle', 'Ane Etxeberria', 'Zofia Kowalczyk',
    'Priya Mehrotra',
  },
}
local DRIVER_TITLES = { 'Three-time champion', 'Championship leader', 'Rookie sensation', 'Veteran racer',
  'Endurance ace', 'Pole-sitter', 'Reigning champion', 'Rally legend' }

-- A job's VIP: { kind, name, title, label } from its kind and who (any whole number). label starts the job's line.
-- A family member is family of the driver with the same surname.
function M.vip(kind, who)
  if not M.NAMES[kind] then kind = 'driver' end
  who = math.abs(math.floor(tonumber(who) or 0))
  local names = M.NAMES[kind]
  local name = names[who % #names + 1]
  local n = math.floor(who / #names)
  local title
  if kind == 'driver' then title = DRIVER_TITLES[n % #DRIVER_TITLES + 1]
  elseif kind == 'boss' then title = 'Team boss'
  elseif kind == 'mechanic' then title = 'Chief mechanic' end
  if title then return { kind = kind, name = name, title = title, label = title .. ' ' .. name } end
  local surname = name:match('(%S+)$')
  local racer
  for _, d in ipairs(M.NAMES.driver) do if d:match('(%S+)$') == surname then racer = d end end
  title = racer and ('Family of ' .. racer) or 'A driver\'s family'
  return { kind = kind, name = name, title = title,
    label = name .. (racer and (', family of racer ' .. racer .. ',') or ', from a driver\'s family,') }
end

-- The pace, km/h: kmh when it is a number, kept between MIN_KMH and MAX_KMH, or AVERAGE_KMH.
function M.pace(kmh)
  if not location.finite(kmh) then return M.AVERAGE_KMH end
  return math.max(M.MIN_KMH, math.min(M.MAX_KMH, kmh))
end

-- The seconds to get going: start when it is a sensible number (the server's), or START_SECONDS.
function M.startAllowance(start)
  if not location.finite(start) then return M.START_SECONDS end
  return math.max(0, math.min(600, start))
end

-- The target time in seconds for a run of km road km at kmh (AVERAGE_KMH when not given; the server's pace as it
-- comes, since the server keeps it to its own limits), with start seconds to get going (START_SECONDS when not
-- given). No road, no time.
function M.targetSeconds(km, kmh, start)
  km = math.max(0, tonumber(km) or 0)
  if km <= 0 then return 0 end
  if not (location.finite(kmh) and kmh > 0) then kmh = M.AVERAGE_KMH end
  return math.floor(M.startAllowance(start) + km / kmh * 3600 + 0.5)
end

-- What a run of km road km pays on time: PAY_PER_KM a km, to the $100.
function M.pay(km)
  return math.floor(math.max(0, tonumber(km) or 0) * M.PAY_PER_KM / 100 + 0.5) * 100
end

-- How a time went against the target on a run of km road km: 'early' (pays the bonus), 'on_time', 'late' (half pay)
-- or 'failed', with what it pays.
function M.grade(time, target, km)
  if not (location.finite(time) and location.finite(target)) or target <= 0 or time < 0 then return 'failed', 0 end
  local pay = M.pay(km)
  if time <= target * M.EARLY_SHARE then return 'early', math.floor(pay * (1 + M.BONUS_SHARE) + 0.5) end
  if time <= target then return 'on_time', pay end
  if time <= target * M.LATE_SHARE then return 'late', math.floor(pay * M.LATE_PAY_SHARE + 0.5) end
  return 'failed', 0
end

-- The times that matter for a target: the bonus by, and the last moment that still pays.
function M.limits(target) return math.floor(target * M.EARLY_SHARE), math.floor(target * M.LATE_SHARE) end

-- A job's two ends: from and to, as { name, point, airport }.
function M.ends(route, dir)
  local airport = { name = route.airport, short = route.iata, point = route.air, airport = true }
  local track = { name = route.track, short = route.track, point = route.circuit }
  if dir == M.TO_AIRPORT then return track, airport end
  return airport, track
end

-- A job as the game shows it, or nil when its route is unknown: { id, route, dir, vip, from, to, km, target, pay,
-- early, last, line, done, left }. d is the server's (or the single-player board's) { id, route, dir, kind, who,
-- state, left }; kmh the pace and start the seconds to get going.
function M.job(d, kmh, start)
  if type(d) ~= 'table' then return nil end
  local route = M.BY_ID[d.route]
  if not route or (d.dir ~= M.TO_TRACK and d.dir ~= M.TO_AIRPORT) then return nil end
  local from, to = M.ends(route, d.dir)
  local target = M.targetSeconds(route.km, kmh, start)
  local early, last = M.limits(target)
  local vip = M.vip(d.kind, d.who)
  local line
  if d.dir == M.TO_TRACK then
    line = vip.label .. ' has just landed at ' .. route.airport .. ' and must reach ' .. route.track
      .. ' before first practice.'
  else
    line = vip.label .. ' is leaving ' .. route.track .. ' and must not miss their flight from '
      .. route.airport .. '.'
  end
  return { id = d.id, route = route.id, dir = d.dir, vip = vip, from = from, to = to, km = route.km,
    country = route.country, target = target, pay = M.pay(route.km), bonusPay = select(2, M.grade(0, target, route.km)),
    early = early, last = last, line = line, done = d.state == 'done' or nil,
    left = location.finite(d.left) and math.max(0, d.left) or nil }
end

-- The server's board (wwtcVip), checked: { kmh, start, jobs = { { id, route, dir, kind, who, state, left } } }. Jobs
-- with an unknown route (a newer server) are left out. The server's pace and start are taken as they come (within
-- reason), not kept to this game's MIN_KMH and MAX_KMH, so the times shown are the ones the server grades by; a server
-- that sends no start gives none (older servers had no start allowance).
function M.clean(d)
  if type(d) ~= 'table' or type(d.jobs) ~= 'table' then return nil end
  local out = {}
  for _, j in ipairs(d.jobs) do
    if type(j) == 'table' and type(j.id) == 'number' and j.id == math.floor(j.id) and M.job(j) then
      out[#out + 1] = { id = j.id, route = j.route, dir = j.dir, kind = M.NAMES[j.kind] and j.kind or 'driver',
        who = math.floor(tonumber(j.who) or 0), state = j.state == 'done' and 'done' or 'open',
        left = location.finite(j.left) and j.left or nil }
    end
    if #out >= 8 then break end
  end
  local kmh = location.finite(d.kmh) and d.kmh >= 30 and d.kmh <= M.BELIEVE_KMH and d.kmh or M.AVERAGE_KMH
  return { jobs = out, kmh = kmh, start = location.finite(d.start) and M.startAllowance(d.start) or 0 }
end

-- A new job for the board: a random route, way, VIP kind and name, not one of the routes in taken. random(n) gives
-- 1..n, random() 0..1 (math.random by default).
function M.newJob(id, taken, random)
  random = random or math.random
  local free = {}
  for _, r in ipairs(M.ROUTES) do if not (taken and taken[r.id]) then free[#free + 1] = r end end
  if #free == 0 then free = M.ROUTES end
  local route = free[random(#free)]
  return { id = id, route = route.id, dir = random(2) == 1 and M.TO_TRACK or M.TO_AIRPORT,
    kind = M.KINDS[random(#M.KINDS)], who = random(100000) - 1, state = 'open' }
end

-- Where a teleport to a pickup lands: LAND_MIN_METRES to LAND_MAX_METRES from it, in a random direction.
function M.landing(spot, random)
  random = random or math.random
  local metres = M.LAND_MIN_METRES + (M.LAND_MAX_METRES - M.LAND_MIN_METRES) * random()
  return location.destination(spot, random() * 360, metres)
end

-- Minutes and seconds: 23:39, or 1:03:46 past the hour.
function M.clock(seconds)
  seconds = math.max(0, math.floor((tonumber(seconds) or 0) + 0.5))
  local h, m, s = math.floor(seconds / 3600), math.floor(seconds / 60) % 60, seconds % 60
  if h > 0 then return string.format('%d:%02d:%02d', h, m, s) end
  return string.format('%d:%02d', m, s)
end

return M
