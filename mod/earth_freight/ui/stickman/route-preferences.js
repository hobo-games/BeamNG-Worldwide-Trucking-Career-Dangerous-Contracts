export const defaultRoutePreferences = Object.freeze({
  routeType: 'fastest',
  avoidTolls: false,
  avoidHighways: false
});

export const avoidanceKeys = ['avoidTolls', 'avoidHighways'];
export const routeTypes = new Set(['fastest', 'shortest']);
export const drivingProfiles = new Set(['truck', 'auto']);
// Bound user input before passing dimensions in metres and masses in metric tonnes to Valhalla.
export const truckLimits = Object.freeze({ height: 10, width: 10, length: 50, weight: 100, axle_load: 40 });
export function readTruckOptions(values) {
  if (values == null) return {};
  if (typeof values !== 'object' || Array.isArray(values)) return null;
  const options = {};
  for (const [key, value] of Object.entries(values)) {
    if (!Object.hasOwn(truckLimits, key) || !Number.isFinite(value) || value <= 0 || value > truckLimits[key]) return null;
    options[key] = value;
  }
  return options;
}

export const shorterDistanceLabel = 'SHORTER_DISTANCE';
export const shortestUnavailable = 'Google did not return a distance-optimised route. Select Fastest to use the standard route.';
