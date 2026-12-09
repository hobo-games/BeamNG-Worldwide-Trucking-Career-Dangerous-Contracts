import { distance, prepareRoute } from './navigation.js';
import { validPoint } from './destination.js';
import { RouteError } from './routing-client.js';
import { Telemetry } from './telemetry.js';

export const inGame = new URL(import.meta.url).pathname.startsWith('/navigation/');
let worker;
let serial = 0;
const pending = new Map();
let localTelemetry;

function connect() {
  if (!worker) {
    worker = new SharedWorker(new URL('./navigation-worker.js', import.meta.url), { type: 'module' });
    worker.port.onmessage = ({ data }) => {
      const resolve = pending.get(data.id);
      if (resolve) resolve(data.result);
    };
  }
  return worker.port;
}

async function json(url, timeout) {
  const response = await fetch(url, { signal: AbortSignal.timeout(timeout) });
  if (!response.ok) throw new Error('Navigation service did not respond');
  return response.json();
}

function ask(type, input, timeout) {
  const port = connect();
  const id = ++serial;
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      pending.delete(id);
      reject(new Error('Navigation worker timed out'));
    }, timeout);
    pending.set(id, result => {
      clearTimeout(timer);
      pending.delete(id);
      resolve(result);
    });
    port.postMessage({ id, type, input });
  });
}

export async function loadNavigationConfig() {
  const config = await json(inGame ? '/navigation/config' : '/api/config', 2000);
  if (!inGame) return config;
  const workerAvailable = typeof SharedWorker === 'function';
  return { ...config, native: true, freeRouting: config.freeRouting && workerAvailable,
    ...(workerAvailable ? {} : { routeUnavailable: 'Use a browser with SharedWorker support for free turn-by-turn routing.' }) };
}

export async function nativeTelemetry(routeKey) {
  if (!inGame) return json('/api/telemetry', 2500);
  if (typeof SharedWorker === 'function') return ask('telemetry', routeKey, 2000);
  if (!localTelemetry) {
    localTelemetry = new Telemetry({ base: location.origin, request: window.fetch.bind(window), jobPath: '/navigation/job' });
    localTelemetry.start();
  }
  return localTelemetry.snapshot();
}

export async function nativeCalculate(from, to, preferences, reason, routeKey, routeNumber) {
  let result;
  try {
    result = await ask('route', { from, to, preferences, reason, routeKey, routeNumber }, 15000);
  } catch {
    throw new RouteError('local-request', 'The in-game routing worker did not respond. Recalculate to try again.');
  }
  if (result.status !== 200) {
    const { code, message, retryInMs } = result.body.error;
    throw new RouteError(code, message, retryInMs);
  }
  return result.body.sharedRoute;
}

export function readSharedRoute(sharedRoute) { return prepareRoute(sharedRoute.route); }

export async function inspectEarthRoute(target) {
  if (!validPoint(target)) return null;
  const route = await json('/navigation/earth-route', 3000);
  if (!route?.ok || !validPoint(route.target) || distance(route.target, target) > 100 ||
      !Array.isArray(route.points) || route.points.length < 2 || !route.points.every(validPoint) ||
      !Number.isFinite(route.distanceMeters) || !Number.isFinite(route.durationSeconds)) return null;
  return route;
}

// The backup when Valhalla can't give a route: the route BeamNG.Earth's own GPS has planned to the same place,
// shown as one long step (Earth's route has no turn instructions). Returns null when Earth has none there.
export async function earthBackupRoute(target) {
  const earth = await inspectEarthRoute(target);
  if (!earth) return null;
  const route = prepareRoute({ distanceMeters: earth.distanceMeters, durationSeconds: earth.durationSeconds,
    steps: [{ path: earth.points.map(p => ({ latitude: p.latitude, longitude: p.longitude })),
      maneuver: 'DEPART', instruction: 'Follow the route from the game’s GPS' }] });
  route.backup = true;
  return route;
}
