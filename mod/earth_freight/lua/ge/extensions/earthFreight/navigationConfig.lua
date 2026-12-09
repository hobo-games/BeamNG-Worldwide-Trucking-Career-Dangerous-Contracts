-- Where Stickman GPS asks for routes: FOSSGIS's public Valhalla server, which allows one request a second per
-- player and asks apps to name themselves in X-Client-Id. The browser waits at least 2 seconds between requests.
return {
  endpoint = 'https://valhalla1.openstreetmap.de/route', -- Full /route URL of the Valhalla service.
  clientId = 'ww-trucking-stickman', -- Names the mod to the routing service.
  publicEnabled = true, -- Required for the FOSSGIS public server.
}
