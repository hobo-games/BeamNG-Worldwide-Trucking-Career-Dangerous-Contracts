# Developer review for MadMerick

This review branch places the live-tested POC 9 implementation on the integrated Build 381 business-freight lineage. Both feature groups are intentional.

## Business freight

Businesses can originate freight as well as receive it. Dispatch lists eligible jobs from town, business and owned-depot pickup points. Physical freight doors, roadside flags and compatible vehicle or walk-up interactions show where to collect or deliver. The standard job action accepts and loads the cargo, with capacity checks, route quotes, shortages, demand and payouts handled through the existing freight flow. The marked owned-depot point uses the original 50 m radius. Town, fuel and power jobs remain available. Saved business endpoints are passed to the upstream Stickman GPS integration.

## Physical depots

In single player, choose one of five compact layouts and confirm placement for a permanent base. Owned vehicles and trailers can stream into marked bays. Park and disconnect an eligible empty trailer, then drive clear to store it. Physically coupled owned trailers register through the existing commercial rules. A supported road train can be assembled without registration menus, and the save system can restore the full rig when resuming inside the depot. Active deliveries protect their equipment and cargo. Garage storage, retrieval, delivery and switching remain available as fallbacks.

## Review limits

The private POC 9 game session verified a single-trailer reload and complete A-double assembly and reload, along with storage, coupling, switching and active-delivery storage guards. The production-facing branch has source and package regression evidence. Live work remains for on-foot vehicle switching, complete rig recovery, B-double and loaded-rig restoration, permanent-base enforcement and wider configurations. Multiplayer depot work is deferred.

The standard source and production package start a new career at $6,000. The $6 million balance and isolated identity were applied only to the separate private archive. The branch retains the tested Build 381 base. Build 382 has been fetched for comparison and remains a later integration step. This branch is for early developer review. [Feature status](depot-status.md) · [Build and recovery handover](../HANDOVER.md)
