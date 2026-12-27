# Insurance 2.1.1 review

Build 510 (42d43d0a) was the feature base. This candidate ports the insurance changes through 812e63ac to Build 520 (449aac87). Builds 511–520 include aircraft and rocket work, parts menu changes and Garage repair and fuel controls. The HUD and its tests conflicted. The merged Condition control opens the shared invoice where active, retaining the original panel otherwise. Fuel, parts undo and rocket navigation stay upstream. There was no competing new ledger, licence, storage or damage formula. The pricing.lua blob is 3e54c8fb3771671bd94ce3a302c7ada0a9ea9207, identical to fbb189278e24e6c54bcfa6a6eb2cb4f4253a3c0c.

## File guide

- core, policy and policyStartup control single-player lifecycle, actions, job transitions and HUD state. Multiplayer and mod-swap sessions retain the upstream path. Failed policy startup or observation pauses writes. Reporting that fault tolerates broken logging.
- workshop, trailers, fleet, garage, home, licence and crashCover route repair, resale, resets and progression to one active system. Trial and loot paths respect the same guards. earthAdapter checks streaming. rigSurvey tracks owned truck and trailer keys, current IDs and load. Component polling runs at one-second intervals. repairAssessment reuses a same-tick workshop reading and values increases synchronously. Existing save points and eligible dirty exits persist bills without an invoice or a write per frame.
- repairRequest checkpoints before reset. policy verifies membership, cargo, orientation, motion and fresh component and physical readings. policyLedger checks the quote again, rejects repeat IDs and accounts for delivery or abandonment. A failed final write restores progression. The retired developer-only balance command and finance reset hooks are excluded.
- persistence validates policy records and checks readback including the complete damage table. Config and example JSON expose point and excess settings. HUD, help, changes and tests cover the player paths.

## Migration

Use a backed-up single-player profile. An absent policy is created on demand. Version 1 numeric bills become legacy records. Existing priced invoices survive, with a correction for recognizable earlier half-price records. Point totals scale from the saved maximum (legacy default 100). Invalid slots can fall back to an earlier valid generation. No private namespace import occurs. Restore the matching pre-upgrade save when rolling back. Older builds may discard new fields.

## Reload and repair availability

The two restrictions had separate causes. In policy.lua, policyTick previously asked policyLock to freeze a physically restored rig with a retained invoice. Only insufficient licence class now triggers that lock. policyView and the HUD dashAlert no longer issue a mandatory repair warning. The red Repair indicator still reflects the bill. The survey is transient and reload recreates it. In repairAssessment.lua, observe resumes normal assessment when new damage rises after restoration.

On reload, watchTrain waits for the lead trailer to hitch before bringing back queued equipment. The policy check previously treated the waiting queue as active assembly. It now allows truck-only repairs when the owned lead is loose and the whole tail is still queued. Active assembly, relocation, Garage bills, vehicle readings and transaction verification retain their checks. In trailers.lua, saveRig keeps the lead available for queued equipment in repair checkpoints, even when empty. Normal save restrictions, pricing and settlement rules are unchanged.
