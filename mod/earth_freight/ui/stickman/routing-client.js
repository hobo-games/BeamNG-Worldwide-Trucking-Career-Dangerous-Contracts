import { decodePolyline, prepareRoute } from './navigation.js';
import { pointFromLatLng as point, validPoint } from './destination.js';
import { shorterDistanceLabel, shortestUnavailable } from './route-preferences.js';

const latLng = p => ({ lat: p.latitude, lng: p.longitude });

export class RouteError extends Error {
  constructor(code, message, retryInMs) {
    super(message);
    this.code = code;
    this.retryInMs = retryInMs;
  }
}

export function routeDiagnostic(error) {
  return error instanceof RouteError
    ? { code: error.code, message: error.message, ...(error.retryInMs ? { retryInMs: error.retryInMs } : {}) }
    : { code: 'route-display', message: 'The route could not be displayed. Recalculate to try again.' };
}

function browserRequestError(error) {
  const details = [error?.code, error?.name, error?.message].join(' ');
  if (/invalid fields|invalid[_ ]argument|invalidvalueerror/i.test(details)) {
    return new RouteError('request-format', 'Google Maps rejected the browser route request format.');
  }
  if (/billing/i.test(details)) {
    return new RouteError('billing', 'Enable billing on the Google Cloud project for the browser key.');
  }
  if (/permission.denied|request.denied|unauth|api.key|not.enabled|forbidden|\b403\b/i.test(details)) {
    return new RouteError('browser-access', 'Google denied browser routing access. Enable Routes API and allow it on the Maps browser key.');
  }
  if (/quota|resource.exhausted|over.query.limit|\b429\b/i.test(details)) {
    return new RouteError('quota', 'Google Routes quota was exceeded. Try again later.');
  }
  if (/zero.results|not.found|no.route/i.test(details)) {
    return new RouteError('no-route', 'Google found no driving route. Check the endpoints, border access and route preferences.');
  }
  return new RouteError('request-failed', 'Google browser routing failed. Check connectivity and Routes API access, then recalculate.');
}

export async function calculateBrowserRoute(importLibrary, from, to, preferences) {
  const { avoidTolls, avoidHighways } = preferences;
  const shortest = preferences.routeType === 'shortest';
  let Route;
  try {
    ({ Route } = await importLibrary('routes'));
    if (typeof Route?.computeRoutes !== 'function') throw new Error('Missing Routes library');
  } catch {
    throw new RouteError('sdk-load', 'The Google Routes library could not load. Check connectivity and Maps JavaScript API access.');
  }
  let result;
  const fields = ['legs', 'path', 'distanceMeters', 'durationMillis'];
  if (shortest) fields.push('routeLabels');
  try {
    result = await Route.computeRoutes({
      origin: latLng(from), destination: latLng(to), travelMode: 'DRIVING',
      routingPreference: 'TRAFFIC_UNAWARE', polylineQuality: 'HIGH_QUALITY',
      routeModifiers: { avoidTolls, avoidHighways },
      fields,
      ...(shortest ? { requestedReferenceRoutes: [shorterDistanceLabel] } : {})
    });
  } catch (error) {
    throw browserRequestError(error);
  }
  const { routes, fallbackInfo } = result;
  if (!routes?.length) {
    throw new RouteError('no-route', 'Google found no driving route. Check the endpoints, border access and route preferences.');
  }
  if ((avoidTolls || avoidHighways) && fallbackInfo) {
    throw new RouteError('preferences-unavailable', 'Google could not calculate a route using the selected preferences.');
  }
  const route = shortest ? routes.find(option => option.routeLabels?.includes(shorterDistanceLabel)) : routes[0];
  if (!route) throw new RouteError('shortest-unavailable', shortestUnavailable);
  try {
    const steps = route.legs.flatMap(leg => leg.steps ?? []).map(step => {
      const path = (step.path ?? []).map(point).filter(Boolean);
      return {
        path: path.length >= 2 ? path : [point(step.startLocation), point(step.endLocation)].filter(Boolean),
        instruction: step.instructions || '', maneuver: step.maneuver || 'STRAIGHT',
        seconds: step.staticDurationMillis / 1000
      };
    });
    return prepareRoute({ steps, distanceMeters: route.distanceMeters, durationSeconds: route.durationMillis / 1000 });
  } catch {
    throw new RouteError('route-data', 'Google returned a route without usable turn-by-turn geometry.');
  }
}

export function calculateGoogleRoute(from, to, preferences, reason, request = fetch) {
  return calculateLocalRoute('google', from, to, preferences, reason, request);
}

export async function calculateLocalRoute(provider, from, to, preferences, reason, request = fetch) {
  let response;
  let result;
  try {
    response = await request('/api/route', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ from: latLngToCoordinates(from), to: latLngToCoordinates(to), preferences, reason,
        ...(provider === 'free' ? { provider } : {}) }),
      signal: AbortSignal.timeout(15000)
    });
    result = await response.json();
  } catch {
    throw new RouteError('local-request', 'The local routing service did not respond. Recalculate to try again.');
  }
  if (!response.ok) {
    if (typeof result?.error?.code === 'string' && typeof result?.error?.message === 'string') {
      throw new RouteError(result.error.code, result.error.message, result.error.retryInMs);
    }
    throw new RouteError('local-request', 'The local routing service returned an unexpected response. Recalculate to try again.');
  }
  try {
    return provider === 'free' ? prepareRoute(result.route) : normalizeGoogleRoute(result.route);
  } catch {
    throw new RouteError('route-data', 'The routing provider returned unusable turn-by-turn geometry.');
  }
}

function latLngToCoordinates({ latitude, longitude }) {
  return { latitude, longitude };
}

const seconds = value => typeof value === 'string' && /^\d+(\.\d+)?s$/.test(value) ? Number(value.slice(0, -1)) : undefined;

export function normalizeGoogleRoute(route) {
  if (!Array.isArray(route?.legs) || !route.legs.length) throw new Error('No driving route found');
  const steps = route.legs.flatMap(leg => leg.steps ?? []).map(step => {
    const path = decodePolyline(step.polyline?.encodedPolyline);
    const fallback = [step.startLocation?.latLng, step.endLocation?.latLng].filter(validPoint);
    return {
      path: path.length >= 2 ? path : fallback,
      instruction: step.navigationInstruction?.instructions || '',
      maneuver: step.navigationInstruction?.maneuver || 'STRAIGHT',
      seconds: seconds(step.staticDuration)
    };
  });
  return prepareRoute({ steps, distanceMeters: route.distanceMeters, durationSeconds: seconds(route.duration) });
}
