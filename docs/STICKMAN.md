# Stickman GPS in Worldwide Trucking

## Browser and game

The integration is based on upstream build 344 (5fc7e69). STICKMAN uses the
existing loopback HTTP server on port 47170. The HUD starts it in the same way
as Radio. The HUD opens the browser hub at http://127.0.0.1:47170/window/stickman_gps.
If the hub is already open, it switches to Stickman GPS and the Radio frame
keeps playing. Choose Open expanded map in the sidebar or use the pop-out button
for the full-map view at http://127.0.0.1:47170/navigation/. Refreshing the hub while on STICKMAN retains the
hub layout and selected tab.

The server provides the bundled browser assets and the read-only position and
delivery feeds. Routes use the delivery's current pickup or drop-off, including
contract starts and finishes, fuel stations and off-road drops. Manual choices
and vehicle preferences are stored in the browser. STICKMAN does not write
career saves, set the game's GPS or affect job completion. The optional Earth
route check in Settings reads the versioned route BeamNG.Earth already holds.

Use a current browser with SharedWorker support for routing. The worker is
shared by the hub and all STICKMAN windows on the same browser profile and
origin. It polls the game once, coalesces route requests for the same trip and
profile even if the truck moves between requests, and shares the route geometry.
Reopening while the worker is alive resumes from the current fix. After the
worker exits, the next browser session plans from the current fix and restores
the saved destination mode and settings. A browser without SharedWorker
support can still display live tracking. BeamNG.Earth and the normal mod are the
only game-side requirements. STICKMAN needs internet access for map data and
routes. Players need no Node.js, standalone navigator, Google credentials or
routing environment variables.

## Routing providers and dependencies

Every build uses FOSSGIS's public Valhalla server
(`https://valhalla1.openstreetmap.de/route`), set in `navigationConfig.lua`,
with the identifier `ww-trucking-stickman` in `X-Client-Id`. FOSSGIS limits it
to one request a second per user and 100 a second in total, and its service
limits are a little stricter than Valhalla's defaults. Each player's browser
asks for its own routes, so each player counts as one user. To use another
service, put its `/route` address in `navigationConfig.lua`. It must accept a
browser POST with `Content-Type` and `X-Client-Id` from the loopback origin.
When Valhalla can't give a route (the service is down, busy or refuses the
trip), the page reads the route BeamNG.Earth's GPS has planned. If that route
ends within 100 metres of the same destination, it is shown as the backup
route, with distance, time and arrival but no turn instructions. It never
changes the game's GPS. While the backup shows, the page asks Valhalla again
every minute (within the worker's backoff), and any reroute tries Valhalla
first, so Valhalla's route takes over as soon as it answers.

stickman has given MadMerick permission to include Stickman GPS in the mod,
and the bottom of its page credits them. MadMerick maintains the bundled copy.

The default Valhalla profile is Truck. Optional dimensions and weights become
truck costing options. Blank fields use Valhalla defaults. Standard driving is
available separately. The browser sends the start and destination with the
selected costing options. The worker allows one provider request at a time,
with a two-second spacing between requests. It keeps up to 16 recent successful
requests for five minutes and shares a bounded set of active routes. Rerouting
also observes the navigator's movement and cooldown rules. Provider rate limits,
network errors and server errors trigger backoff, with `Retry-After` respected.
Map and routing credits and the OpenStreetMap correction link are shown in the
app.

The package bundles MapLibre GL JS (BSD-3-Clause) and Leaflet (BSD-2-Clause)
with their licence notices. MapLibre uses OpenFreeMap and OpenStreetMap data.
The Leaflet fallback uses the attribution shown on the map. Valhalla
(MIT) is used as a remote service and its engine is not bundled.
[Valhalla usage information](https://github.com/valhalla/valhalla#demo-server).

## Development and multiplayer

The standalone checkout remains the regression reference. The bundled
frontend started from its Phase 2.1 version, with integration-specific changes
for the hub, pop-out and shared route state. Use `tools/sync_stickman.py` on a
clean development branch to compare future standalone assets, then merge the
desired changes while preserving the integration hooks. Run `npm test` in the
standalone checkout and `python tests/run.py` here. Node is a test dependency.

The integration uses the client's existing delivery state and BeamNG.Earth's
GPS APIs. No multiplayer server changes are required by this implementation.
Stickman GPS runs in each player's own browser, so it works the same online.
