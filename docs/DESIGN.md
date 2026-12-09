# Earth Freight Sim — Design

Status: **layer 1 built**, with the trading replaced by a **job board** on 25 Oct 2026 (see [Job board](#job-board-decided-25-oct) and [Layer 1 as built](#layer-1-as-built)). This doc collects the decisions made so far and marks what is still open. Open questions are tagged **❓ OPEN** inline and gathered in [Open questions](#open-questions) at the end.

## The pitch

A single-player freight economy across the whole real world, played on [BeamNG.Earth](https://github.com/TecnaGamer/BeamNG.Earth). You start with a rust-bucket sedan and a few dollars, run small parcels between nearby towns, and work your way up through a ute and a small truck to a semi hauling trailers through the world's most treacherous regions.

It sits alongside Earth Enduro (rally stages, CarKov) as a separate mod. It reuses Enduro's plumbing by copying it, and changes the game on top: Enduro is about reaching a finish line, Earth Freight is about choosing what to carry where for profit.

## Core loop

Decided by MadMerick on 25 Oct 2026: buying and selling cargo is replaced by a **job board**. See [Job board](#job-board-decided-25-oct).

1. **Look.** Stop in a town. Its Town tab lists 3 to 5 jobs, each with one total pay.
2. **Take a job.** It fills every slot your vehicle has with that good, so bigger vehicles earn more.
3. **Drive.** 5 to 20 km by road. Rough driving damages your car.
4. **Deliver.** Stop in the drop-off town and get the pay shown on the board, in full.
5. **Spend.** Fuel, repairs, parts, and saving towards a bigger vehicle or a ticket to a better-paying region.

A run takes roughly 10–20 minutes of driving, which is the engagement target MadMerick set.

## Job board (decided 25 Oct)

MadMerick's call after playing layer 1: the per-tonne-km freight pay never showed in the profit, profits were very low, and many towns had nothing worth carrying (all red dots). The trading model (buy goods, sell them elsewhere) is replaced by a simple job board that is appealing to drive and pays well. The old [Economy](#economy) sections below describe the system it replaces.

**The board.** Each town posts 3 to 5 jobs. A job names a good, a drop-off town and **one total pay**. There is nothing to buy and no timer. The board is reshuffled after every delivery or abandoned job, so a town you come back to has new work.

- Every board has **at least one decent job** (paying at or above the base rate), so any drop-off town has a useful onward job.
- Jobs go at most **20 km** by road (the usual estimate, straight line × 1.3). Driving further between towns is too far and boring, so remote places get no extra bonus. A town with nothing within 20 km offers its nearest towns, paid on the flattened curve.
- Boards mix distances: a short job (up to about 8 km), a middle one (8–13 km) and a long one (13–20 km) where the towns allow.

**Goods.** Parts and bricks in cargo boxes, and one fluid per town (water or fuel) in a tank. **Every job fills all the slots (or litres) the vehicle has**, so a bigger vehicle earns more. Food is retired.

**Pay by weight (MadMerick, 26 Oct).** Boxes stay, but goods are heavy for their slots, so weight is the real limit and pay goes by the load's weight. The starter Burnside easily gets to 52 slots of boxes before its first run, so that full load sets the scale: **52 slots of parts (780 kg) pays $2,000 over 5 km**. Heavier loads pay more but less a kg, as $2,000 × (kg ÷ 780)^0.63. Lighter loads pay a straight share by weight ($770 for 300 kg), so a car boot never out-earns a cargo box.

| Load over 5 km | Pay |
|---|---|
| 30 kg (2 parts in a car boot) | about $77 |
| 300 kg (the Burnside's own 20 slots of parts) | about $770 |
| 600 kg (800 L of fuel) | about $1,540 |
| 780 kg (52 slots of parts) | $2,000 |
| 800 kg (800 L of water) | about $2,030 |
| 1,200 kg (52 slots of bricks, 3 L boxes and an M) | about $2,620 |
| 8,000 kg | about $8,700 |
| 10,000 kg | about $10,000 |
| 12,000 kg (a truck) | about $11,200 |

The truck earns about 5 times more a run but far less a kg, so fuel, repairs and its price matter more. The box weight limits are ours (S 50, M 130, L 400, XL 2,500 kg). L was 600 kg and M 200 kg, which let a 52-slot Burnside carry 2 to 2.6 t of bricks for close to a small truck's pay; now 52 slots take 1,330 kg (3 L and an M) to 1,690 kg (13 M). A brick (150 kg) no longer fits in a single box M, and the Burnside's own 5 M boxes take 650 kg. Tuning, in `jobs.lua`: `PAY_PERCENT` scales every job (100 as is, 120 a fifth more), `PAY_DOLLARS` and `PAY_KG` set the 780 kg point and `WEIGHT_POWER` the curve; each good's `rate` in `goods.lua` scales that good. A unit of parts is 1 slot and 15 kg, bricks 3 slots and 150 kg (50 kg a slot), fluids 1 kg a litre (fuel 0.75). **Lighter goods (MadMerick, 3 Nov):** every good now really weighs 85% of that (`goods.WEIGHT_PERCENT`), but pay still goes by the full weight above, so a unit pays what it did. The load slider takes a straight share of the job's posted pay.

**Distance.** Pay grows faster than distance, to reward the longer drive: pay is the 5 km pay × (km / 5)^1.29, so 10 km pays 2.4×, 15 km 4.1× and **20 km 6×** (52 slots of parts on the starter car: $2,000 at 5 km, $12,000 at 20 km). Past 20 km the curve flattens: it only grows with the square root of the distance.

**Town need (±30%).** Each job's pay varies around the base by the drop-off town's need for that good, from ×0.7 to ×1.3:

- A fixed starting need per town and good (a seeded hash, ×0.85 to ×1.25, leaning a little above the base so red is rare until you have delivered somewhere), plus a small character bonus (+0.1): cities want parts, and other towns are seeded as building towns (bricks), farming towns (food) or neither.
- Each delivery lowers that town's need for that good by 0.15, so the second run of the same job pays noticeably less and the third clearly worse. The drop recovers by half every hour (real time, so it also recovers while the game is off). Only towns that have been delivered to are kept in the save.
- The board colours each job against its base: green above, grey around it, red below.

**Treacherous roads.** The region pay boost (1× to 3×, see [Region pay boost as built](#region-pay-boost-as-built)) becomes the road bonus at the average of the two towns, in full, so it tops out at **3×**. Flat Sydney pays ×1, the Blue Mountains about ×1.5, Death Road ×3. Until 16 Nov it was half the boost above 1, at most 2× (MadMerick, 16 Nov: the region should count for more).

**Sweet jobs.** Some jobs pay far more, and the bonuses stack:

- **Shortages:** now and then a town runs short of a good and pays **2×** for it until the end of the clock hour. It is a gold dot on the Nearby list and an alert on the Route tab with the time left, and boards within 20 km offer a job to it (one shortage job per board). Each town and good has a 1% chance of a shortage in each clock hour; with about 30 towns within 20 km, a little over half the boards carry one.
- **Jackpot jobs:** about 1 job in 20 pays **1.5× to 2×**, marked on the board. Town need, a shortage and a jackpot together pay at most 2× (MadMerick, 12 Nov).

**Pay is locked when you take the job.** A delivery pays what the board showed, in full, however rough the drive. Deliveries still have to be driven (70% of the straight-line distance) and only count at the job's drop-off.

**Abandoning a job costs $1,000** (or all your money, if you have less). So does a teleport without a shipping booking while on a job.

**Insurance.** A serious crash (BeamNG damage of 15,000 or more, half of what BeamNG calls major) offers **Claim insurance** on the Garage tab next to the normal repair. A claim costs a share of the real repair that grows with your wealth (cash, truck, trailers and base, as for a base's circle): 25% × wealth ÷ $300,000, so from $300,000 it is a quarter of the repair (MadMerick, 12 Nov; first set to the whole repair from $500,000). It is never less than $1,000 unless the repair itself is less. Whatever your money doesn't cover becomes an insurance debt (MadMerick, 12 Nov: nothing is let off): half of each delivery's pay goes to it, it can be paid off on the Garage tab, and parts and cars can't be bought until it is paid. Either way the car is put back on the nearest road (BeamNG's own "teleport to last road", guarded, and skipped where Earth has no road graph) and fixed, but the job and its cargo are lost. The normal paid repair stays as it was and keeps the job. Fuel and repair prices are unchanged.

**Old saves.** A save made while carrying bought cargo loads fine: the cargo is taken off and the money paid for it is refunded, with a message.

## World: places

### Towns

Towns come from an **offline GeoNames list** (every place over 500 people, about 237,000 worldwide) bundled with the mod, built by a generator script in `tools/`. It is not read from BeamNG.Earth at runtime. Reasons, from the town-detection research:

- Earth's own town name (its status bar, via `require('beamngEarth/statusbar').location()`) comes from an online Photon lookup. It is online only, blank when "Place names" is off, lags up to ~1.5 km, and names the nearest village or county even out in the bush.
- Earth bundles only ~6,770 big towns (Katoomba is in, Penrith is not).
- A bundled list works offline, fires in the same place every time, and can be tested. Estimated size: 2–4 MB.

Earth's status bar name can still be shown on the HUD as flavour when it is available.

**Thinning.** Raw GeoNames is mostly suburbs (899 places within 150 km of Sydney). The generator keeps the best-known places and spaces them about **3 km apart** (4 km until the list went down to 500 people), which gives road runs from about 4 km. Around Penrith that is 223 places in a 150 km circle.

Known data problems to handle in the generator:

- Some well-known towns drop out because their GeoNames entries are thin (Penrith, Bowral, Kiama). Rank by importance instead of raw population, using Wikipedia or OpenStreetMap `place=town/city` tags, and keep a small **hand-edited override list** for towns that must be in or out.
- Some populations are wrong (Campbelltown shows ~13k against a real ~170k). Pay and demand should lean on the importance rank, not population.

GeoNames is CC BY 4.0, so the mod needs a credit line (README and the foot of the HUD's start page).

### Rural pickup points

Out in the country towns alone are too far apart (Goulburn's nearest town is 27 km away). The gaps are filled with **rural pickup points**: farms, mines, quarries, brickworks, dams, grain silos and roadhouses, taken from GeoNames feature classes and OpenStreetMap. A rural point sells or buys only one or two goods and has no full board. It means there is a 10–15 km job from almost anywhere, and it feels right for the genre: grain from a farm to the town silo, gravel from a quarry to a building site.

### What each place makes and needs

There is no worldwide database of what towns produce, so the generator **guesses from real geography**, once, and stores the result as a small type tag per place (a place can have two, like `farm+port`). Nothing heavy runs in game.

| Signal | Source | Tag |
|---|---|---|
| Land cover around it: cropland, grassland, desert | ESA WorldCover | farm (cropland, grassland); dry (desert: needs water) |
| A mine, quarry or oil field within a few km | GeoNames / OSM | mining, quarry, fuel |
| A harbour, or on the coast | GeoNames / OSM, coastline | port |
| Big city | importance rank | city: makes parts and fuel, needs food and raw goods |
| Nothing stands out | seeded random pick fitting the region | fallback |

Each tag maps to goods it **supplies** and goods it **demands**. That gives trade both ways: raw goods flow into cities, fuel and parts flow back out to farms, mines and remote towns.

**❓ OPEN — Q1:** Is ESA WorldCover (10 m rasters, very large) practical to sample for 150k places in the generator, or is a coarser land-cover set (e.g. Copernicus 100 m, or MODIS) good enough? The CarKov land mask used Natural Earth at 0.1°; that is likely too coarse for "farm vs forest".

### Region

There is no hand-built region. Your region is simply the places around you, so it moves with you: drive far enough and you are among new towns. The HUD covers the nearest 5–6, and the planning map covers about 50 km.

**Decided (Q2): a new game starts in Penrith, NSW.** It sits on the edge of Sydney, so the first runs mix city and country driving, and the Blue Mountains next door give better-paying, more interesting hill deliveries early on. Penrith is one of the towns GeoNames thins out, so it goes on the generator's hand-edited "always include" list. A choice of start towns can come later.

**Changed: the player chooses their start.** A new game has no fixed start. The player teleports anywhere with the BeamNG.Earth map and presses **Start here**, which makes that spot the save's `base` and starts there. A later New game starts at that `base` again (a Teleport to button), or wherever Start here is pressed next. Older saves keep Penrith as their `base`. A `base` in config.json still fixes the start, which the tests use.

## Goods and cargo sizes

Seven goods, few enough that the dots stay readable. Each maps onto one of BeamNG's built-in cargo types (see below), so the vanilla Cargo Load parts carry them. Livestock and timber were dropped because BeamNG has no cargo type for them; water and bricks replace them (decided, Q3).

| Good | BeamNG type | Feel | Typical flow |
|---|---|---|---|
| **Parts / machinery** | parcel | light, valuable | cities → farms and mines |
| **Food** | parcel | everyday, always wanted | farms → towns and cities |
| **Bricks** | parcel | heaviest parcel (25 kg a slot), so in the biggest box weight runs out before space | brickworks and quarries → towns and building sites |
| **Grain** | dry bulk | bulky | farms and silos → towns, cities and ports |
| **Gravel / ore** | dry bulk | very heavy | quarries and mines → cities |
| **Water** | fluid | heavy, sloshes | towns and dams → remote places, mines, dry farms |
| **Fuel** | fluid | dangerous, pays well | cities → remote places |

| Size | Carried by | Notes |
|---|---|---|
| **Parcels** | any car with a box; Cargo Load Box S/M holds 1–4 slots | low pay, always available (parts, food, a few bricks) |
| **Pallets** | ute or pickup with an L box (16 slots) or a small tank | where fuel and water start |
| **Bulk** | tray truck or bigger with an XL box (128 slots), aggregate box or fluid tank | grain, gravel, bricks by the pallet; where the money is |
| **Trailers** | semi | containers and tankers on the long, high-paying runs into dangerous regions |

A green bulk dot you can't carry yet is meant to be visible early on; it is what keeps you saving.

**❓ OPEN — Q4:** Vehicle capacity. BeamNG's own career mode puts cargo slots on vehicles for its delivery jobs. If we can read those outside career mode (Earth Freeroam does not load career modules, which is why Enduro's garage uses base-game calls only), each vehicle's capacity comes free and stays right when the car is modded. Otherwise we set capacity per vehicle class ourselves. Needs a check against the API dump (`docs/beamng-api/` in the Enduro repo) and in game.

**Decided (Q5): cargo is a number, but space comes from the cargo boxes on the vehicle, and weight matters.**

- A vehicle's cargo space is the number and size of the cargo boxes (or trays, racks, tanks) fitted to it. Fit more or bigger boxes in the garage and you can carry more. A bare car with no boxes still takes a couple of parcels in the boot.
- Every load also has a **weight**, and weight is a big part of the game: each vehicle has a payload limit, and a heavy load should make the vehicle slower, brake later and handle worse, so overloading a rust bucket is a real risk. Gravel and ore fill a vehicle's weight limit long before its space; parcels and parts fill space first.
- The load itself is still a number in the save, not objects in the tray, so it never falls through Earth's ground.

**What BeamNG has built in.** Since 0.31, vanilla vehicles can carry `cargoStorage` parts for career deliveries, sold in the parts menu as "Cargo Load …" (internal names contain `cargo_load_`). The `cargoStorage` jbeam section also says how stored cargo adds weight to the vehicle's nodes. Cargo types are `parcel`, `fluid`, `dryBulk` and `passenger`. Parcel capacity is counted in slots: Cargo Load Box S holds 1, M holds 4, L holds 16, XL holds 128, and 20 ft and 40 ft containers hold far more. Fluid and dry bulk are counted in litres (e.g. Fluid Tank XL and Aggregate Box XL, 800). From BeamNG's [Cargo Storage docs](https://documentation.beamng.com/modding/vehicle/sections/cargostorage/), via search; not yet checked against the 0.39 game files.

**❓ OPEN — Q5a:** How the load's weight reaches the physics. Options: change the vehicle's mass through a weight-adjusting part or jbeam variable, the way BeamNG's own career cargo does, or apply it as a game-side mass change. Needs a look at how career cargo adds mass, alongside Q4.

**❓ OPEN — Q5b:** Which parts count as cargo boxes and how much each holds. If BeamNG's career cargo slots (Q4) can be read, they answer this. Otherwise we keep our own table of box parts with their space and weight limit.

## Economy

_Replaced by the [Job board](#job-board-decided-25-oct) on 25 Oct 2026. Kept for the record: fuel and the region boost still apply, and the decaying offset lives on as the town need._

### Prices are always visible

Hidden prices were considered and rejected: the distances are too large to make scouting fun. Every place's buy and sell prices show on the HUD and the map.

### Base prices, computed on the fly

A place's base price for each good comes from its type tags, its importance and a fixed seed. Nothing is stored for places you have never traded at. Big cities need a lot and pay less per load; small villages pay more but want small amounts.

### Supply and demand: a decaying offset

When you buy or sell at a place, the save records one small offset for that good there (for example "grain −30%"). The offset fades back towards zero as in-game time passes. A price you see is:

```
price = basePrice(place, good) × (1 + offset × decay(elapsed))
```

Nothing ticks in the background, and the save only holds places you have actually traded at. This stops one route being farmed forever without simulating the world.

The HUD's green and red dots come from the current price relative to the good's world baseline: green means stocked and cheap to buy, red means short and pays well to deliver.

**Decided (Q6):** the offset decays exponentially and **halves every 2 in-game hours**. Its size scales with the load: one delivery's offset is the load's size relative to how much the place wants, so a semi load can flood a village in one drop while a parcel barely moves a city's price.

### Fuel (decided, Q15)

Fuel costs money. BeamNG already simulates fuel use, so the mod reads the tank level and the player refuels at towns, paying per litre. Weight matters here too: a heavy load burns more fuel, so it is part of the cost of every run.

**Decided (Q15a):** a **Refuel** button on the HUD when stopped inside a town's arrival circle or at a roadhouse, paid per litre, filling the tank through the vehicle's fuel storage. (The exact vehicle-side fuel call still needs checking in game.)

**Real petrol stations and prices (MadMerick, 14 Nov).** BeamNG.Earth builds real stations (Overture places and OSM `amenity=fuel`) and lists their pumps in the game's own gas station POIs, so the stock Refuel prompt works there, in BeamMP too. `fuel.lua` finds the pump within `PUMP_METRES` (10 m) from `gameplay_rawPois` and turns on the game's `enableGasStationsInFreeroam` setting once (Earth lists its stations only with it on). Prices are one row per continent in `fuel.PRICES`, petrol and diesel apart, refreshed by hand about monthly from GlobalPetrolPrices.com; the continent comes from the nearest town's country (`fuel.CONTINENT_OF`; Mexico, Central America and the Caribbean are North America, the Middle East Asia, Russia and Turkey Europe), anywhere else pays `fuel.WORLD`. `PRICE_PERCENT` scales them all. At a pump, Refuel and the stock prompt are charged at the pump price; a stock fill the money does not cover is set back to what was paid for. The town Refuel stays as a backup at `TOWN_PRICE_TIMES` (5) the pump price, with a warning to use a pump.

**No free fill on a reset (MadMerick, 14 Nov).** The game fills the tank whenever it resets the car: Earth's teleport on a relocation, Tow car here (`safeTeleport`), Insert and the recovery menu. A reading that rises by more than `PUMP_MARGIN_LITRES` away from a pump, with no Refuel pending and no car on trial, is set back to the last reading, free and without a message, as the damage owed is kept. Repairs, part changes, claims and car swaps already put the fuel back through `beforeRespawn` and `afterRespawn`.

### Pay modifiers

The generator scores every place once for how hard it is to get to:

- **Ruggedness:** how steep and broken the terrain is, from elevation data.
- **Remoteness:** distance to the nearest big city (long hauls with nowhere to repair).
- **Climate:** snow, desert or monsoon zones.
- **Danger:** not for now (Q16). CarKov-style hostiles could be added later.

Pay is a multiplier on that score. Norway's fjords, the Andes, the Australian outback and Himalayan passes pay several times more than flat European highways. Katoomba → Lithgow is a good local example of a climb that should pay more.

**Decided (Q7): the multiplier is capped at 3×.** Flat highways pay 1×, the Blue Mountains around 1.5×, the Andes or Himalayas near 3×. Any higher and nobody would deliver anywhere else.

**Decided (Q7a):** the free Mapzen terrain tiles on AWS (SRTM, with other sources where SRTM has none), at about 600 m a pixel. See [Region pay boost as built](#region-pay-boost-as-built).

### Cargo damage

**Decided (MadMerick, 25 Oct): no cargo damage.** It was built in layer 1 and removed: losing pay on top of the repair bill was too harsh and disheartening. A delivery always pays in full; rough driving costs the car's repair and punctures.

### Living world (later)

Random events (a mine strike, a harvest boom, a flood closing a road) push prices around a region and appear as news on the board. Layer 3, see [Build plan](#build-plan).

## Progression: rust to rig

The same arc as Rust to Race Car, ending in a truck.

1. **Rust-bucket sedan.** Parcels only. It breaks down, punctures, and rough roads can cost you the load. Early game is earning enough to keep it going.
2. **Ute / pickup.** Pallets.
3. **Small (tray) truck.** Bulk.
4. **Semi.** Trailers and the best-paying long runs.

Vehicles are bought through the garage as in Enduro: a car's game Value sets its price, the old car is traded in, and repair prices scale with the car's Value.

**Decided (Q8): the semi tier stays.** BeamNG.Earth builds solid road out to at least 150 m around the car, which is plenty for a trailer. Which vanilla vehicles suit each tier is left to the player (Q9); the HUD tips can suggest some, such as a D-Series or Roamer for the ute stage and a Gavril T-Series for trucks.

**Decided (Q9): there is no forced ladder.** The player can buy any vanilla BeamNG vehicle they can afford. The sedan → ute → truck → semi tiers above describe the usual path, not a rule; money does the gating.

**Decided (MadMerick, 1 Nov): trailers.** The player owns as many trailers as they have car slots (MadMerick, 17 Nov: 2, 3 with a base or corp, 4 with the bought slot; `trailers.lua`: `trailer`, the one in use, and `spareTrailers`, the parked ones listed on **Your trailers**, always stored). **Buy new trailer** on the Garage tab lists only the configs in `trailers.FOR_SALE` (MadMerick, 11 Nov: 16 trailers, 13 of them our own empty setups in `mod/earth_freight/vehicles/<model>/` with XL boxes or tanks fitted, plus three vanilla tankers whose tank starts empty; one card per trailer, with a button for boxes and for tanks where both are sold; tanks only where the tank parts are known to fit) at their Value, paid straight away; the trailer is spawned behind the car and both are asked to couple (the player may need to back up or press the couple key). Each card names the hitch the trailer needs (ball, gooseneck or fifth wheel) and says whether the car's part names show one; buying is not blocked, the player fits the hitch in the parts menu. Each trailer has `maxKg`, BeamNG's own payload for it (its heaviest vanilla loaded setup less the empty one): no job puts more on it (MadMerick, 11 Nov). Trailer parts paid for add to `paid`, which counts in wealth (the game's base circle and the server leaderboard's `trailerValue`). While hitched (the game's coupler hooks), the trailer's containers (`cargoStorage`: parcel slots at 20 kg each, fluid litres) add to the car's space. A load is split between them so each carries the same share of its own room (`trailers.split`, MadMerick, 12 Nov: the trailer used to fill first, which left a part load heavy behind an empty car and made it jackknife; filling the car first could overload it). On the trailer the load is centred just ahead of the axles, close to the 60/40 rule, so 12% of it rests on a ball hitch and 20% on a gooseneck or fifth wheel (`trailers.HITCH_SHARE`): inside the trailer, the axles are the middle of the wheel hubs and the hitch the coupler node, and the weight rises smoothly toward the hitch (`exp(k*t)`, the heaviest node at most 20 times the lightest), with no weight on the wheels or coupler (`cargo.lua` BALANCE). A tank's fluid stays where its tank is. The load records `trailerUnits` and Deliver needs the trailer hitched. A stored trailer is `at` the base or the depot (MadMerick, 11 Nov: no more garage that travels with the player). The base (or corp yard) keeps every trailer parked there. Within 200 m of the base, **Park at base**, **Hitch from base**, **Hitch** on Your trailers and **Swap** on Your trailers (the one out parks, the chosen one comes out) are free; away from it, **Send to base** and **Have it delivered** cost the haulier's fee, $100 plus $0.02 a km from the base (`haulFee`). **Store at depot** and **Bring out** from the depot cost $250 each way, anywhere, for players with no base. **Hitch** on Your trailers makes a parked trailer the one in use and brings it out, while none is out; **Sell** there sells a parked one; selling the one in use makes the first parked one the one in use. Trailers over the limit (after leaving a corp) are kept, but no more can be bought. An older save's stored trailer goes to the base if its spot is free, else the depot; a trailer lost or teleported away goes there too, free. Storing with part of the job in the trailer warns first, then drops the job for the abandon fee. A stored trailer keeps its damage; **Repair trailer** pays for it (half price at the base, as for cars), and **Sell** (stored only) pays 75% of the price less the repair. Save keeps `trailer = { model, config, name, paid, maxKg, damage, stored, at }` and `spareTrailers` as a list the same way (an older save's `spareTrailer` joins the list) and refuses while it is out but unhitched; a hitched trailer is respawned behind the car on load. Teleports store it. Both trailers count in wealth. **Changed (MadMerick, 3 Dec): trailers are bought from the game's vehicle menu, like cars.** Picking a trailer (any model whose Type is Trailer, or a dolly) puts the truck back where it stood and brings the trailer out behind it once the truck stands still, with a trailer bill (Buy or Undo; driving off undoes it). Its price is the config's Value (a flat $5,000 without one), less any load it came with (logs, coils), which comes off. Its `maxKg` is the list's own for a trailer we tuned, else 8 t an axle. Props are refused. Buy new trailer is gone; `FOR_SALE` stays for the limits and hitches of our own trailers and older saves. Trailer parts are changed in the parts menu and billed like car parts.

**Decided (MadMerick, 12 Nov): trailer parts are fixed** (replacing Buy trailer parts, 3 Nov). Trailers are only bought and sold, with the cargo boxes or tanks they are sold with; other parts made them handle and load wrongly. There is no Buy trailer parts button. The game's own parts menu can still respawn the trailer (the player can switch into it), so the parts it came out with are kept (`trailerOut.parts`), and after any respawn we did not ask for (`trailerOut.respawned`, set in `vehicleSpawned`) `watchTrailerParts` compares them and respawns it from its .pc file (`garage:repair(config, trailerId)`), puts the player back in the car and asks it to hitch. It tries twice, then leaves it. An older save's trailer with parts fitted (its full config) loads as the .pc setup that config names (`trailers.clean`), keeping what was paid. A trailer's space is its containers, or, when they give none, its fitted cargo boxes and tanks as for a car.

**Decided (MadMerick, 27 Oct): second-hand cars.** Buy second hand on the Garage tab lists two cars for sale in the town the player is in, or the nearest town (`usedCars.lua`). They are picked from the game's whole config list (official BeamNG configs with a Value, no trailers or props) by a hash of the town's id, so each town always has the same two and the player drives on to see others. The price is 70% to 105% of the config's Value; cheaper cars have more kilometres (20,000 to 300,000). Buying spawns the car in place of the player's and opens the normal car bill at that price. The car is made to look worn through the game's part condition (mileage and faded paint) and is otherwise like new. Its value is the price paid, kept through part changes and in the save, so it cannot be traded in for more than it cost. The idea comes from RLS Career Overhaul's dealerships; none of its code is used.

## Teleporting: book shipping (decided, Q10 and Q11)

The point of the game is to take your vehicle all over the world, so moving it should be **cheap**. What you cannot do is teleport with goods.

1. **Book shipping.** A small, minimal screen: pick a destination (a place from the list, or coordinates), see the price, pay. The price is low, scaling a little with distance and vehicle size. You can only book with an **empty** vehicle; sell or drop your load first.
2. **Teleport.** Once paid, the HUD gives the destination coordinates with a Copy button, to paste into the BeamNG.Earth map, as Enduro does. The mod never teleports the player for shipping. Its one teleport is **Teleport to last save** (or to the player's start in a new game, once they have one), before arrival, through BeamNG.Earth's own `beamngEarth_core.teleport`: nothing is driven, carried or paid until the player is within 50 m of the save, so it is the same as pasting the save's coordinates.
3. **Arrive.** A jump that lands near the booked destination is accepted and the booking is used up.

**A teleport without a booking.** The mod detects the jump (Enduro treats movement faster than 150 m/s between two readings as a teleport). Any cargo on board is cancelled and the money paid for it is lost. A message tells the player where they left from, with the coordinates to return to, and no driving pay or deliveries count until they are back there (or book shipping from where they are).

**Short hops** under about 2 km, to get past a cliff or river, are free, need no booking and keep the cargo.

Every delivery still has to be driven: teleport-sized jumps never count as driving.

## HUD

A UI app in the same shell as Enduro's (one state payload at ≤4 Hz, tabs, an always-visible header).

**While driving (always in view):** money, the current load and its destination, and distance to it.

**Nearby list:** the nearest 5–6 places with:

- the place name and type icon,
- a coloured dot per good (green stocked, red short, grey not traded there),
- road distance.

One helper line suggests the best run for a new player, e.g. *"Best run: grain, Richmond → Katoomba, $$$"*.

**At a place (stopped):** what it sells and buys, at what price, how much your vehicle can take, and Buy / Sell.

**Planning map:** opened when stopped, showing the same dots for everything within about 50 km, so players can string together two- or three-leg routes without cluttering the HUD while driving.

**Arrival:** a place's "you've arrived" circle is sized from its importance (a city depot is bigger than a village store). Trading only works inside it and when stopped.

**Decided (Q12):** the nearby list shows **straight-line distance × 1.3, marked "≈"**, because Earth's road graph only covers the roads close to the car. The current delivery shows the true road distance from Earth's GPS route once it is set (see the planning map section).

### Planning map: our own screen, not Earth's (decided)

The planning map is **separate from BeamNG.Earth's map**: a panel in our own HUD app. Checked against BeamNG.Earth `main` (c6032e2, 2026-10-24):

- **BeamNG's big map is not available.** In Earth's level, Earth replaces it: the M key and the pause menu's Map open Earth's own world map instead (`settings.lua` `redirectBigMap` swaps out `freeroam_bigMapMode.toggleBigMap` / `enterBigMap`). The stock big map is a 3D overhead view of a stock level and would show nothing useful on Earth anyway.
- **Earth's map has no way for another mod to add markers.** `EarthMap.vue` draws only its own lists: the player's saved places (from `/settings/beamngEarth_places.json`), other BeamMP players, the GPS destination and the player. There is no marker or layer API. The only way in would be writing our towns into the player's saved places file, which would clutter their bookmarks and break the rule that we never write Earth's state. Patching Earth's Vue file is ruled out for the same reason and would break on every Earth update.
- **Earth's GPS is reachable, though.** `require('beamngEarth/gps').setDestination(lat, lon, name)` is a plain Lua function. It plans a road route on Earth's companion server (OSRM on OpenStreetMap), draws it on Earth's map, and puts the game's own route arrows on the road. So the player plans on our map, and once a load is bought we could set the delivery place as Earth's GPS destination, giving turn-by-turn arrows and a route on Earth's map for free.

**Decided (Q13, MadMerick 2026-10-25): yes.** When a load is bought, the mod sets Earth's GPS destination to the delivery place, so the route and road arrows appear without the player doing anything. It is the one place we write to Earth, so the call is guarded like the adapter's reads: if `beamngEarth/gps` or `setDestination` is missing or changed, it is skipped quietly and the delivery still works from our HUD. It only fires on buying a load, never while driving, so a GPS destination the player sets afterwards is left alone. A setting can turn it off.

## Anti-cheat

Money rides on distance and destination, so this matters more than in Enduro:

- **Teleport detection** (copied from Enduro): jumps never count as driving, and they cancel cargo.
- **Delivery must be driven:** a load is only sellable at a place if the counted driving distance since loading is at least, say, 70% of the straight-line distance between the two places.
- **No buy-sell loops:** buying and selling the same good at the same place is blocked or priced at a loss, and the decaying offset kills repeated short loops.
- **Saves:** two alternating save slots and validation as in Enduro, so a corrupt or edited save is refused rather than silently fixed.

## Reuse from Enduro

Copy from [`earth-enduro---rust-to-race-car`](https://github.com/MadMerick01/earth-enduro---rust-to-race-car) under `mod/beamng_earth_enduro/`, renamed to a new namespace (proposed `earthFreight`). **Copy, don't depend:** BeamNG does not handle one mod depending on another well, and the two games will drift.

| Enduro module | Lines | Reuse | Changes |
|---|---|---|---|
| `earthAdapter.lua` | ~100 | as is | rename only; keep the rule that it is the only module that touches BeamNG.Earth |
| `location.lua` | ~55 | as is | distance, bearing, destination maths |
| `config.lua` | ~30 | as is | new settings path |
| `diagnostics.lua`, `hud.lua` | ~50 | as is | |
| `persistence.lua` | ~260 | adapt | two-slot JSON saves and the vehicle config copy carry over; the schema (stages, CarKov, perks) is replaced by money, vehicle, current load, and the price offsets |
| `garage.lua` | ~300 | as is | repair quotes, parts, buying and spawning vehicles; base-game calls only |
| repair and car pricing in `core.lua` | — | extract | `repairCost` scaled by car Value, parts bills, trade-ins |
| mileage and teleport checks in `core.lua` | — | extract | `addMileage` and the 150 m/s teleport rule |
| arrival logic in `core.lua` | — | extract | "within radius of a point" from resume / finish |
| `punctures.lua` | ~95 | as is | |
| `roadEvents.lua` | ~60 | adapt | **friendly village free-part offer only** (decided, Q16); bandits left out |
| `hostile.lua` | ~330 | not now | no hostiles for now (Q16) |
| `landmask.lua` + `tools/make_land_mask.py` | | pattern | the town-list generator follows the same "build data offline, ship a Lua table" approach |
| `tools/package.py`, `tools/check_earth_versions.py`, `tests/` harness | | as is | LuaJIT/Lupa test runner and mocked game APIs |

`core.lua` is ~2,000 lines and mixes all of these with stage, clock, perk and CarKov logic. The mileage, teleport, arrival and pricing pieces should be lifted into their own small modules (`odometer.lua`, `pricing.lua`, …) as part of the copy, rather than copying `core.lua` whole.

## New modules

| Module | Job |
|---|---|
| `tools/make_places.py` | generator: GeoNames + OSM + land cover + elevation → thinned places with type tags and difficulty score → `places.lua` (or a compact data file) |
| `places.lua` | generated data plus lookup: nearest N places to a point (needs a spatial index, e.g. a lat/lon grid of cells, to stay fast over ~150k+ entries) |
| `goods.lua` | the goods, sizes, base prices and type → supply/demand tables |
| `market.lua` | base price, decaying offsets, buy/sell, green/red classification |
| `cargo.lua` | current load, capacity per vehicle, payout |
| `shipping.lua` | teleport quotes, charging, cargo cancel |
| `core.lua` | the controller tying it together, much smaller than Enduro's |

**❓ OPEN — Q14:** Data format and size for the place list. A Lua table of 150k+ towns plus rural points could be well over the 2–4 MB estimate once rural points are added. A packed per-cell file loaded on demand may be needed.

## Build plan

Layered, so each layer is playable before the next starts. Estimates are from the design discussion and assume the Enduro copy goes cleanly.

1. **Fixed prices (≈2–3 days, plus ≈1 day for type tagging).** Copy Enduro's modules, the place generator (towns first), nearest-places HUD, buy, drive, sell, get paid. Starter sedan with parcels only. This alone is a playable loop.
2. **Supply and demand (≈1 day).** Decaying offsets, green/red dots that react to your trades.
3. **Progression and teleporting.** Vehicle tiers and capacity, rural pickup points, shipping cost and cargo cancel, difficulty pay multiplier.
4. **Living world (≈1–2 days).** Regional events and news.

The real work is **balance**, not code: pay per km against repairs and fuel, how fast offsets recover, what a teleport costs. That needs playtesting on BeamNG.Earth.

## Layer 1 as built

The first playable loop, in `mod/earth_freight/`:

- **Copied from Enduro** under the `earthFreight` namespace: `earthAdapter.lua` (plus a guarded `setDestination` for Earth's GPS), `location.lua`, `config.lua`, `diagnostics.lua`, `hud.lua`, `garage.lua`, `punctures.lua`, and `persistence.lua` with the new schema (money, distance, car with its damage and fuel, the load). From `core.lua`: repair and parts pricing into `pricing.lua`, the 150 m/s teleport rule into `odometer.lua`, and the garage bills (repair, parts, buying cars, the car on arrival) into `workshop.lua`.
- **Places:** `tools/make_places.py` thins a GeoNames extract (`tools/data/geonames_sydney.tsv`, cut from `cities1000`) to places 4 km apart within 150 km of Penrith, with a hand-edited override list (`tools/data/place_overrides.json`) that keeps Penrith, Katoomba, Lithgow and other well-known towns in. That gave 223 places in `placesData.lua`, now part of the worldwide tiles (see below) (it was 8 km and 104 places; MadMerick asked for runs as short as 5 km). GeoNames has no importance rank, so suburbs (`PPLX`) are weighted down instead; Wikipedia/OSM ranking can come with the worldwide list.
- **Goods and prices:** all seven goods are defined, but only parcels (parts, food, bricks) can be carried. Prices are fixed: base price × a seeded factor (0.7–1.3) per place and good × a size factor (city 0.9, village 1.1).
- **Cargo space:** our own table of box parts (Q5b), matched on the part name or its parts-menu name: Cargo Load Box S/M/L/XL give 1/4/16/128 slots and 50/200/600/2,500 kg. No box means 2 parcels and 60 kg in the boot.
- **Weight (Q5a):** a game-side mass change. The load's kg are spread over the nodes of the box parts (each jbeam node's `partOrigin`), or over the whole car with no box, through the car's `obj:setNodeMass`. It is put back after every respawn.
- **Fuel (Q15a):** the car's fuel tanks are read and set through its `energyStorage` (litres from each tank's `remainingVolume` and `capacity`), every 2 s and on Refuel. A repair or part change respawns the car full, so the tank is put back to what it had; the save keeps it too.
- **Buying a load** (replaced by the [job board](#job-board-decided-25-oct) on 25 Oct) filled the space as far as the money went and set the drop-off. Earth's GPS is set to it (Q13), with `autoGps: false` in config.json to turn that off.
- **Anti-cheat:** a load sells only after 70% of the straight-line distance has been driven with it, never where it was bought; a teleport over 2 km cancels it, a shorter hop keeps it.
- **Cargo damage:** built, then removed at MadMerick's request. A delivery pays in full; the car's repair is the cost of rough driving.

Needs checking in game: whether the vanilla Cargo Load part names match (and which fit the starter Burnside), `obj:setNodeMass` and `partOrigin` on vehicle nodes, the fuel tanks' `remainingVolume`/`setRemainingRatio`, and Earth's `gps.setDestination`.

Not in layer 1: supply and demand, rural pickup points, the planning map, roadside events.

## Job board as built

- `jobs.lua` holds the maths of the [job board](#job-board-decided-25-oct): pay, town need, shortages, jackpots, the road bonus and each town's board. It replaces `market.lua`. `goods.lua` gives each good its slots, kg and pay per unit; `cargo.fits` counts whole units by slots and by weight.
- Boards are seeded by the place and the player's count of jobs done (`progression.jobsDone` in the save), so a board stays put while you look at it and is new after each delivery or abandoned job. Shortages and need recovery run on the wall clock (`os.time`), like the paid-shipping offers.
- The save keeps the job (`load` with `pay` and `units`), the jobs done and the recent deliveries (`needs`: place, good, drop and time). All are optional fields, so the save format (schema 1) is unchanged and old saves load. An old save's bought cargo is refunded on load.
- Insurance: `garage.toRoad` calls `spawn.teleportToLastRoad` (in the 0.39 dump), guarded. The car is fixed 1.5 s later where it lands, through the same respawn as a repair. Jumps in the 10 s after a claim are not treated as teleports. Needs checking in game: whether Earth's roads give BeamNG a road to go back to; without one the car is fixed where it stands.
- Tow: on foot (`garage.onFoot`: `gameplay_walk.isWalking`, or the player in the unicycle), within 50 m (`workshop.TOW_RANGE`) of the car, `garage.towHere` puts the car down upright 4 m in front of the player with `spawn.safeTeleport`, then puts them back in with `gameplay_walk.getInVehicle` (or `be:enterVehicle`). $500 (`workshop.TOW_FEE`, 0 for now, so towing is free) is paid, or owed in `progression.towOwed` when short; while owed, parts, new and second-hand cars cannot be paid for. Nothing is repaired: `watchParts` keeps its last damage reading while the player is on foot, so if `safeTeleport` resets the car, `watchResets` sees the drop once they are back in and keeps it owed, as after Insert.
- On foot: the unicycle's spawn is ignored by `vehicleSpawned`, and the garage, fuel, cargo weight, driving distance, punctures, saving, jobs, relocation and repairs wait, as for a heli hire. Needs checking in game: that `isWalking` is true from the frame the unicycle spawns, and whether `safeTeleport` resets the car.

## Worldwide places as built

- **The list:** `tools/make_places.py` merges GeoNames' `cities1000` (`tools/data/geonames_world.tsv.gz`, 135,000 places) with the Sydney extract, which replaces it within 150 km of Penrith. The overrides apply only there, so Liverpool and Richmond in England are not forced in. Places are thinned to 4 km apart worldwide (suburbs weighted down as before), which keeps **100,125 places**. All but one of the 223 Sydney places are unchanged (St. Georges Basin, on the edge, gives way to a place just outside the old circle).
- **More places (500 people, 3 km):** the world extract is now cut from `cities500` (237,000 places, plus the 430 rows of the older `cities1000` cut that it no longer has), and places are thinned to 3 km apart, which keeps **178,689 places** in 12 MB of tiles (it was 100,125 in 6.6 MB). Before, about one place in five had no other within 15 km in a straight line, so its board had few towns to send jobs to. The ids of the 100,125 earlier places are in `tools/data/previous_places.txt.gz` and are kept first, so saved jobs still find their town: all but 40 are kept (GeoNames moved those closer to another kept place). Remoteness still counts only the places `cities1000` has (1,000 people or a seat of government), so the new small places do not make anywhere less remote. The newer GeoNames populations move a few boosts a little (Coroico 3.0x to 2.9x).
- **Distance filter:** the Town tab has Any, Short, Medium and Long. A band other than Any sends all three town jobs into that band (`jobs.DISTANCES`), each to a different town where there are enough. Long reaches out to 300 km by road (`jobs.LONG_KM`; MadMerick, 5 Nov, so sparse regions such as Himachal have towns to go to without relocating), and each Long job aims at a seeded distance across 13–300 km, so they are not all at the far edge where most towns are. Shortage jobs still only go to towns within 20 km. With no town in the band, the town nearest the band is used and the job is marked `outside` ("nearest" on the board). The choice is kept by the HUD in browser storage and sent to Lua whenever the board it gets was built for another one, so takeJob always finds the job on the same board.
- **Tiles:** the places are split into 5° tiles (841 of them, 4.5 MB in all, 2.3 MB in the mod zip), one compact text line per place in `tiles/<tile>.lua`, with `placesIndex.lua` listing which tiles have places. `places.lua` loads the tile the player is in and the eight around it as they drive, plus the tiles around the start and around the last save. Lookups go through a 0.25° grid, so only the places close by are looked at.
- **Ids** stay GeoNames ids (`gn…`), so saves keep working.

## Region pay boost as built

Each place gets a boost from 1× to 3× when the list is built; nothing is worked out in game.

- **Steepness** (the biggest part, up to +1.6): `tools/sample_terrain.py` reads the terrain tiles around each place and takes the relief within 10 km (the 95th percentile of the ground height less the 5th; the sea counts as 0 m). From 200 m of relief (nothing) to 2,000 m (full).
- **Remoteness** (up to +0.4): the people living within 50 km, from the whole GeoNames list, on a log scale from a million (nothing) to 5,000 (full).
- **Altitude** (up to +0.3): from 2,000 m to 4,500 m.
- **Famous roads** (hand-made, `tools/data/regions.json`): Death Road +0.6, the Stelvio Pass +0.6, the Karakoram Highway +0.5, for places within 12–15 km of the road. The same file names a few areas (Blue Mountains, Yungas) without a bonus; every other place is named after its country.

The total is capped at 3×. With these settings: Sydney, Parramatta and Penrith 1.0×, Springwood 1.2×, Katoomba 1.5×, Lithgow 1.4×, La Paz 1.9×, Zermatt 2.5×, Leh 2.7×, and Coroico (Death Road), Bormio (Stelvio) and Gilgit (Karakoram) 3.0×. Worldwide the median is 1.13×, and 138 places are at the cap. `python tools/make_places.py --report` prints the breakdown.

**In game:** the boost multiplies every price at a place (what you pay to buy and what a delivery pays) and a run's freight pay at the average of its two ends. A run within a steep region pays that much more, a run up into one pays more again, and a run back down to the flat loses money. The HUD shows the region and its boost next to the town name, like "Death Road ×3.0", and each drop-off's boost on the Town tab.
## Shipping as built

- **Book shipping** on the Relocate tab: a list of eight destinations in `shipping.lua` (Penrith, Katoomba, La Paz at the top of Death Road, Coroico at the bottom, Bormio for the Stelvio, Zermatt, Gilgit on the Karakoram Highway, Leh). The fee is $100 plus 2 cents a km, so Sydney to Bolivia is about $360. You can only book with no load on board and no garage bill open. Booking shows the coordinates with a Copy button and a Teleport button, which asks Earth to take the car there (resting 30 seconds while Earth loads, as Teleport there does). Cancel refunds the fee.
- **Anywhere:** below the list, a search box finds any of the 100,125 towns by the start of its name (case and accents ignored, so "zurich" finds Zürich; exact names and bigger towns first), and a coordinates box books any latitude, longitude. The search reads `placesNames.lua` (2.2 MB, one folded name, id and tile a line, sorted) the first time, and loads the tiles of the towns it shows.
- **Paid-shipping offer:** a card above the list reads "The town of Coroico (Death Road, pays ×3.0) will pay your shipping if you come and deliver in its difficult region", with a Book button and the time left. Every 5 minutes (wall clock, a hash of the 5-minute window) it picks another of the 403 places paying 2.3× or more that have another place within 7 km by road (the delivery list's estimate, 1.3× the straight line), so the offer never sends you somewhere with nothing close to deliver to. `make_places.py` lists in `placesIndex.lua`. The fee is paid when booking, as usual; arriving on that booking sets up the refund, and the first delivery within 50 km of the town pays it back. The pending refund is kept in the save (an optional `offer` field), and it still counts after the card has moved on.
- **Arriving:** a teleport (a jump over 2 km) that lands within 5 km of the booked destination uses the booking up. The mod also catches a teleport made while Earth paused (the last place driven to is kept across the pause).
- **Without a booking:** any load on board is lost, as before, and the player is stranded. Deliveries, trading and driving distance stop, and the Route tab shows the coordinates to go back to. Coming back within 1 km of them, or booking shipping from where they are and landing there, frees them.
- **Save** waits while a booking is open or the player is stranded. Neither is kept in the save, so the save format is unchanged.

## Off-road drop as built

Decided by MadMerick on 25 Oct: one job on every board goes to a spot off the roads instead of a town.

- **The spot:** a random 1.8 to 3.2 km from the town, heading for a random place within 15 km, give or take 30°, so it leans inland rather than out to sea. It is fixed for a board and changes after every job. It is not snapped to a road.
- **Pay:** like a 5 km job (`goods.lua` pay a unit), times the steep-ground bonus: the whole region boost, at most 2×, where town jobs get half of it. There is no town need or shortage; the odd jackpot still turns up. Any of the three goods, bricks included. The Load slider works as usual.
- **Finding it:** no GPS. The Route tab shows the distance, the compass direction and an arrow turned by the spot's bearing less the way the car points (`getDirectionVector`; the way it last moved when that is missing).
- **Delivering:** stopped within 100 m of the spot, from the Route tab, once 70% of the straight line from town has been driven. Teleports, insurance and abandoning work as on any job.
- **Water and cliffs:** not checked (MadMerick, 25 Oct). With a 100 m zone the spot is usually reachable; when it is not, that is the risk the player takes, and they can abandon the job.
- **Needs checking in game:** that the arrow turns the right way (`getDirectionVector` in Earth's world frame, where +y is north).

## Dangerous contracts as built

Decided by MadMerick on 26 Oct: a big-pay job over about 2 km of a treacherous Earth Enduro stage, always on the board.

- **The sections** (`contracts.lua`): Death Road below Chuspipata, the last Sani Pass hairpins, the Zoji La shelf above Baltal, the Carhuaz hairpins in the Cordillera Blanca, Grimsel Pass from the Hospiz over the top to Gletsch, all with start and finish checked in game (MadMerick, 27 Oct), the Ravin de Piquet down to Cauterets in the French Pyrenees (MadMerick, 28 Oct), and the Anta and Marcará hairpins near Carhuaz in the Cordillera Blanca, Peru (MadMerick, 30 Oct). Only checked roads are offered. Left out for now: Fairy Meadows Road (no dangerous 2 km found), Skippers Canyon (not dangerous enough), Atigun Pass and Transfăgărășan (not checked).
- **On the board:** every town's board ends with one contract, after the off-road drop. Which section is fixed for the town and moves on after every job, so the next town usually offers a different one. The good is parts or bricks, and the Load slider works as usual.
- **Always in rotation** (MadMerick, 4 Nov, replacing once per game from 27 Oct): every road stays in the pool after it is delivered, so boards always carry a contract and the pool grows as roads are added. A delivered road is still kept in the save (`progression.contractsDone`), only to count roads driven on the career page. A new game starts with none done.
- **Pay:** a multiple, set per road, of what the same load pays at the base rate over a 5 km job: Death Road 8 times, Carhuaz, Anta and Marcará 6 times (MadMerick, 30 Oct), Zoji La and Ravin de Piquet 4 times, Sani Pass 3 times, Grimsel Pass 2.5 times (MadMerick, 27 Oct). No town need, shortage, jackpot or road bonus.
- **Least distance driven:** 70% of the straight line from start to finish. A section can also set `driveKm`, the least distance driven before its load delivers, for a road whose finish is close to its start as the crow flies; no road sets it now. Carhuaz used to (its old finish was 50 m from its start), until MadMerick moved it to the points checked in game on 30 Oct: start -9.348192, -77.608967, finish -9.346662, -77.624370, about 1.7 km apart.
- **Relocation:** taking it costs a flat $200, and Earth is asked to teleport the car to the start (or the player pastes the start coordinates from the Route tab). A teleport landing within 1 km of the start starts the contract and does not lose the load; driving distance counts from there. Any other teleport cancels it as on any job. Abandoning before the start pays the $200 back; the $1,000 abandon fee still applies.
- **GPS:** set to the finish when the contract starts. The Route tab's arrow shows the way too.
- **Delivering:** stopped within 100 m of the finish, once 70% of the straight line from the start has been driven, from the Route tab as for an off-road drop.
- **Insurance:** a claim on a contract costs the same as on any other job (MadMerick, 12 Nov; it used to be $4,000), and as on any job the contract and its cargo are lost.
- **Saves:** the load keeps the section id, whether it has started and the fee paid. Older saves load unchanged.

## Fluids as built

Decided by MadMerick on 25 Oct: the board is four jobs, parts (light), bricks (heavy), one fluid and the off-road drop (parts or bricks). Food is no longer posted.

- **Goods:** water (1 kg a litre) and fuel (0.75 kg a litre), counted in units of 10 L. They pay $3.30 and $3.60 a litre over 5 km, about a quarter more than bricks for the weight: a full 800 L tank pays $2,640 of water or $2,880 of fuel. Each town posts one fluid, fixed for the town. Farming towns now want water.
- **Tanks:** BeamNG's Cargo Load fluid tank parts, matched on a part that mentions cargo and a fluid tank, never the car's own fuel tank. They are bought like boxes: fitted in the parts menu and paid for on the Garage tab. XL holds 800 L (BeamNG's docs); L 400, M 200 and S 100 are guesses until the car answers. Once arrived, the car is asked once (and again after each respawn) how many litres its fluid containers hold, through `tanksRead`; a real answer replaces the guess. A tank holds as many kg as litres of water.
- **Slosh:** a fluid load is poured into the tank's own container. Each Cargo Load part lists its containers in its jbeam `cargoStorage` (group id, cargo types, capacity in litres), and the container's nodes and beams (same `cargoGroup` and `partPath`) carry expressions in `$volume`, `$density` and `$load`: `nodeWeightFunction` for the mass, and spring, damping, limit, bound, strength, deform and precompression functions for the beams. The slosh is a load node on bounded beams whose limits follow the load. Our vehicle command (`cargo.lua`, written for this mod) finds the containers whose cargo types include fluid or that sit on a fitted tank part, works out each expression with BeamNG's `jbeam/expressionParser` and applies it, every container to the same share of full. Every load first empties them, so a box load after a fluid load leaves the tank empty. The approach was learned from BeamNG's stock cargo container module and the RLS career mod; no code was copied. Legacy containers that only list `weightNodes` share the fluid's weight over those nodes. Water is 1.0 kg a litre, fuel 0.75.
- **Tankers (MadMerick, 7 Nov):** BeamNG's own tanker trucks have their tank in the body, with no Cargo Load tank part to match on. So the car is asked about its fluid containers whether or not a tank part is fitted, and when it reports some with no tank part, they are the car's fluid space, shown as "Built-in tank". A tanker whose tank carries no fluid container still has no fluid space.
- **Fallback:** without the expression parser, without a fluid container, or for litres past the container's capacity, the weight goes on the tank part's nodes like a box, as before.
- **Old saves:** food stays a known good, so a food job in an older save still loads and delivers.
- **Needs checking in game:** the fluid tank part names, that the stock tanks carry a fluid container, and how the slosh feels. `tools/probe_fluid_tank.lua`, run once in the game console with a tank fitted, prints the car's cargo containers.

## Fuel runs as built

Decided by MadMerick on 15 Nov: long fuel hauls, 60 km and more, as the reason to leave the big cities (which BeamNG.Earth draws roughly) for the countryside. Code in `fuelruns.lua`.

- **Where they load:** a depot in a quiet regional town: a town of 5,000 to 50,000 people (`town` size) with at most one other town or city within 10 km, so never a city or one of its suburbs. Katoomba or Richmond for Sydney, Stockerau or Tulln for Vienna, Las Flores for Los Angeles. The HUD looks up a real fuel terminal, depot or truck stop there in OpenStreetMap (as for business drop-offs, key `town:fuelhub`), within 4 km of the town; without one the run loads anywhere in the town. Loading is stopped within 40 m of the depot's spot.
- **Where they go:** a quiet village or town 60 to 200 km away by road, never a city. The card offers one run in each of two bands, 60 to 120 km and 120 to 200 km, each picked from the six towns in the band with the highest region boost, so runs lean into steep, remote country. They change after every job.
- **Real stations (BeamNG.Earth 1.10, MadMerick 15 Nov):** with Earth's modding API `places` (1.4 and later), each candidate town is asked for `gas_station` places within 3 km of its middle, two towns at a time. The nearest open, named one is remembered as the town's fuel drop-off (key `town:fuel`, shared with town fuel jobs); a complete answer with none marks the town as having none, and runs are only offered to towns with a station. Without `places`, every town in the pool is offered, the HUD's OpenStreetMap lookup finds a station once loaded, and the town centre is the fallback.
- **The card:** a Fuel runs section on the Route tab, hidden while on a job. It names the nearest depot within 100 km of the truck (kept while the truck is within 8 km of it), its distance and direction, and GPS and Teleport buttons for it. Teleport is a free relocation to the depot, like Go to port, so it never strands the player. Each run shows its station, distance, region and pay for this truck, a GPS button and Load, allowed only stopped at the depot. Without a tank, the runs say it needs a tanker.
- **GPS:** a run's GPS shows the whole run, depot then station, as one route with Earth's `gpsSetRoute` (API 1.2); on an older Earth it goes straight to the station (or its town). After loading, the GPS goes to the station.
- **Pay:** the town job curve up to 20 km, then each km pays 90% of an average km of a 20 km job, in a straight line (a town job only grows with the square root). Then times 1.2, the fuel run bonus, and the region road bonus and base bonus of a town job. No town need, shortage or jackpot. The 34,000 L long tanker of fuel pays about $51,500 over 20 km as a town job and about $284,000 over 100 km as a fuel run in flat country. The turf toll applies as on a town job. Crashes don't change the pay, and there is no wait between runs (MadMerick, 15 Nov).
- **Saves:** the load keeps `fuelRun`. Older saves load unchanged.
- **Needs checking in game:** how long the runs take, the pay per hour against town jobs, that the depots found are sensible, and that Earth's `gpsSetRoute` takes its points as sent (`{ lat, lon, name }`, by position and by name).

## Heli flights as built

Decided by MadMerick on 28 Oct: a fun, hire-anytime way to fly over the world, never a rival to the trucks. First built with loads on the tow hook (Build 90); MadMerick found the sling load far too hard to fly, so on 28 Oct it became a sightseeing hire with "don't ask questions" jobs.

- **The helicopter:** stefan750's Revamped Bell 407, a mod the player installs; it is not bundled (MadMerick, 28 Oct). It is found in the game's config list by a model or name with "Bell" and "407" (`heli.lua`), preferring a config without weapons, one with a hook first, then the cheapest. Without it the Heli tab names the mod and opens its page.
- **Hire:** $1,000 on the Heli tab, asked twice, in the player's own car, stopped, with no garage bill, booking or tow going on. It lasts, unlimited, until Back to my car; hiring again costs $1,000 again. A job on board is allowed: it waits in the car. The hire earns nothing by itself.
- **The swap:** the helicopter takes the car's place where it stands (`replaceVehicle`, as a car from the vehicle selector). The car's parts, damage owed, fuel and second-hand value are kept in memory. While hired, the garage leaves the helicopter alone (no car bill, repairs, insurance or tow), the load's weight stays off, and nothing counts as driving or as a teleport. Save, jobs, refuelling and relocation wait for the car.
- **Scouting:** the Heli tab shows the nearest town (its region and rough-road pay boost), the height above the ground, the car's distance with an arrow, the 5 nearest towns, and the nearest town's job board as it would pay the car, read-only (MadMerick, 28 Oct).
- **Back to my car:** only when pressed and confirmed, never by landing (MadMerick, 28 Oct: an accidental hop must not end the hire). Within 150 m of the car's spot and landed (under 3 m up), the car takes the helicopter's place there. Farther away, Earth teleports the helicopter to the spot first and the swap follows 2 s after landing there. With no teleport, the player flies back. The car looks new after the respawn, but its repair is still owed, as with a reverted car.
- **Crash:** 15,000 damage on the helicopter, as for a car. It costs $1,000 insurance (or all the money, if less), the hire is lost, and the player goes back to their car as above.
- **Saves:** nothing about a hire is saved.

## Don't ask questions jobs as built

Decided by MadMerick on 28 Oct (`beacons.lua`).

- **Finding one:** every 5 minutes of flying at least 30 m above the ground there is a 50% chance of a signal beacon, unless one is waiting or on board (one at a time). The pickup is 0.5 to 3 km from the helicopter, and must be within 15 km of the car so it can be driven to (8 directions are tried; otherwise nothing this time). A centre-screen box, like the parts bill's, says so and closes by itself after 10 s or on a click, since a click is awkward on the flight controls.
- **What it is:** one of 19 lines (what is at the pickup), random and never the same twice running; MadMerick cut the school bag. A package of no weight (`goods.lua` "package", never posted on a board).
- **Waiting:** shown on the Route tab with its distance, an arrow, coordinates and Copy, on the Town tab's job list, and on the Heli tab. It goes quiet after 1 hour of play, counted while the game runs. Ignoring it is free (asked twice). It is kept by Save (`beacon` in the save: pickup, drop, line, seconds left); older saves load unchanged.
- **The run:** stop within 100 m of the pickup in the car, with no other job, and press Pick it up. It is then a job like an off-road drop: no GPS, the arrow on the Route tab, delivered stopped within 100 m of a drop 2 to 5 km away, once 70% of the straight line from the pickup has been driven. It pays $12,000 (MadMerick, 28 Oct, down from $25,000). An insurance claim costs at least $4,000 (otherwise as on any job) and loses it; a teleport without a booking cancels it, and abandoning costs the usual $1,000.
- **Needs checking in game:** the beacon rate and pay against trucking, and the 15 km reach.

## Open questions

| # | Question | Working assumption |
|---|---|---|
| Q1 | Land-cover source the generator can actually sample | try a coarser set than ESA WorldCover first |
| Q2 | Where a new game starts | **Decided:** Penrith, NSW |
| Q3 | Which goods, at which sizes | **Decided:** parts, food, bricks (parcel); grain, gravel/ore (dry bulk); water, fuel (fluid) |
| Q3a | How should the type of business affect available cargo? | **Future exploration:** Give different pickups and recipients suitable cargo, such as linens for hotels and supplies for community venues and places of worship. Keep general cargo available at freight depots. |
| Q4 | Can we read career-mode cargo slots in Earth Freeroam? | capacity per vehicle class, set by us |
| Q5 | Physical or abstract cargo | **Decided:** a number; space from the cargo boxes fitted, weight matters |
| Q5a | How the load's weight reaches the physics | use the `cargoStorage` weight from the Cargo Load parts, if it works outside career |
| Q5b | Which parts are cargo boxes and what each holds | the vanilla Cargo Load parts (Box S/M/L/XL, tanks, aggregate boxes) |
| Q6 | Offset size and decay rate | **Decided:** halves every 2 in-game hours; offset scales with load size |
| Q7 | Pay multiplier cap | **Decided:** 3× |
| Q7a | Elevation source for ruggedness | **Decided:** Mapzen terrain tiles (SRTM and others), sampled offline per place |
| Q8 | Is a semi usable on Earth's streaming? | **Decided:** yes, Earth's road reaches at least 150 m, plenty for a trailer |
| Q9 | Strict tier ladder or buy anything affordable | **Decided:** any vanilla vehicle you can afford |
| Q10 | How a teleport gets paid for | **Decided:** cheap "Book shipping" with an empty vehicle, then coordinates to paste |
| Q11 | Free short hops | **Decided:** yes, under ~2 km and cargo-safe |
| Q12 | Road distance on the HUD | **Decided:** straight-line × 1.3 marked ≈; true road distance for the current delivery from Earth's GPS |
| Q13 | ~~Set Earth's GPS destination when a load is bought?~~ | **Decided: yes**, guarded, with a setting to turn it off |
| Q14 | Place-data format and size | per-cell files if a single table is too big |
| Q15 | Fuel as a running cost | **Decided:** yes, refuel at towns; heavy loads burn more |
| Q15a | How refuelling works | **Decided:** Refuel button in towns and at roadhouses, paid per litre |
| Q16 | What carries over from Enduro's extras | **Decided:** punctures and the friendly village part offer; no bandits, hostiles or CarKov for now |

## Credits

Place data © [GeoNames](https://www.geonames.org/), CC BY 4.0. Elevation: Mapzen terrain tiles (SRTM, GMTED and others; see the [AWS terrain tiles attribution](https://github.com/tilezen/joerd/blob/master/docs/attribution.md)). Further sources (OpenStreetMap ODbL, ESA WorldCover CC BY 4.0) to be credited as they are added.
