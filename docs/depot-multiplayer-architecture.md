# Future multiplayer depot architecture

POC 7 runs its physical depot changes in the isolated single-player career. Shared depots need BeamMP engine and server feasibility testing before implementation.

## Fleet visibility

- Use a single authoritative stored-fleet manifest per corporation and test whether offline members' equipment can remain visibly parked.
- Allocate one scene representation per asset and reconcile simultaneous joins, streamed depots and player disconnects.
- Investigate BeamMP vehicle ownership, server versus client responsibilities, and whether cross-player trailer couplings replicate reliably.
- Prove an atomic transition between shared parked representations and active networked equipment.

## Asset permissions

- Keep equipment private by default with server-authoritative ownership and usage permissions. Corporation borrowing requires explicit authorization.
- Reserve the vehicle and any coupled equipment atomically before allowing movement. Apply borrower damage and repair liability to the right record.
- Protect inactive parked equipment from persistent damage and settle leases, cargo, and liabilities across player disconnects.

## Access and grief prevention

- Default to corporation-only access. Evaluate locked gates for unauthorized arrivals, temporary visitor invitations and supervised public fleet showcases.
- Expire visitor permissions when the last corporation member leaves. Keep asset permissions enforced independently of physical access.
- Evaluate indestructible perimeter protection and invisible collision extensions above visible fences. Investigate an optional complete invisible collision roof to prevent vehicles entering from above.
- Verify consistent collisions across clients and internal clearance for approved freight and rig movements. Detect unauthorized entry or teleports on the server.

The five-member client limit and individual slot counts do not establish practical simultaneous vehicle capacity. Benchmark networking, physics, memory and collision before setting a shared streaming budget.
