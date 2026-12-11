# Depot feature status

Live results below were reported from the isolated POC 9 package. The MVP carries the same mod tree under the production namespace and balance. The production wrap has automated source and ZIP replay coverage and awaits its own BeamNG smoke test.

| Feature | Private live result | Automated or source evidence | Outstanding |
| --- | --- | --- | --- |
| Town, business and owned-depot freight | Owned-depot job availability, acceptance, 50 m radius and offers suited to the connected trailers verified in POC 9 | Rural pickup at 49 m versus 51 m, flag and compass, acceptance, loading and delivery | Production-identity smoke test for pickup, delivery and routing |
| Construction, compact layouts and placement | Earlier prototype construction and compact panel verified. POC 9 spawned and reloaded inside the depot | Five layouts and swept paths, preview locking, collision and protected buildings, Dispatch and purchase | Wider terrain and vegetation checks |
| Fixed base and territory | Live enforcement outstanding | Purchase gate blocks an established owner. Confirmation clears the adjustable preview. Territory calculations remain upstream | Verify after saving and reloading a purchased base |
| Parked fleet and bay alignment | Owned trailers spawn in their assigned bays. A trailer parked facing forwards rotated and aligned in its bay on reload | Bounds, settling, assignment and streaming-budget replay | Wider truck and trailer configurations and streaming performance |
| Automatic storage and notification | Eligible disconnected trailer stored. One centre-screen confirmation verified | Dwell, departure across the boundary, same physical object, capacity and save eligibility | Wider bay and trailer configurations |
| Storage during an active delivery | Manual storage warned about losing the job. Automatic storage blocked the required trailer with a clear centre-screen warning. Explicit abandonment allowed the already parked trailer to store | Cargo guard, retained contract and reward, temporary uncoupling | Loaded-rig restoration |
| Single trailer registration and switching | Automatic recognition and commercial registration, physical switching without Garage and correct trailer capacities verified | Single tanker and dry van switch and capacity replay | Wider configuration compatibility |
| A-double commercial registration | Complete physical assembly without Garage or HUD registration verified. Dolly and second trailer both registered | Fully assembled and incremental A-double, duplicate events, repair debt and ownership guards | Loaded-rig restoration and complete recovery |
| Lead eligibility and extra equipment | Dolly as the lead correctly triggered the incompatible-trailer warning | Expected lead rejection, supported limits and protection against extra cargo capacity | Wider hitch and trailer configurations |
| B-double assembly and restoration | Live verification outstanding | Direct coupling behind a compatible fifth-wheel lead is covered by the registration suite | Exercise assembly and reload in BeamNG |
| Save and reload | Inside-depot reload worked with a single trailer and a complete A-double | Assembly envelope, ownership and cargo preservation, cancellation and reload paths | Restore a loaded rig during an active delivery |
| On-foot switching and Recover Rig | Live verification outstanding | Existing switching and recovery tests pass | Verify natural on-foot switching and complete rig recovery |
| Garage and retrieval | Improved Garage presentation verified | Wrapping, bay recall, physical ownership and standard delivery fallback | Wider retrieval and fleet edge cases |
| Land Race and online integration | Multiplayer compatibility outstanding | Production multiplayer entry preserved. Physical depots remain single-player. Territory formula remains upstream | Follow the [deferred multiplayer architecture](depot-multiplayer-architecture.md) |

POC 9 and the production MVP preserve ordinary player relocation. Moving the player to a destination leaves the established depot coordinates intact.
