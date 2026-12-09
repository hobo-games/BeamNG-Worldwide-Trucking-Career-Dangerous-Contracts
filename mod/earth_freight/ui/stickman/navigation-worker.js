import { Telemetry } from './telemetry.js';
import { ValhallaRoutes } from './valhalla.js';

const telemetry = new Telemetry({ base: self.location.origin, request: self.fetch.bind(self), jobPath: '/navigation/job' });
let service;
let telemetryLease;
const activeRoutes = new Map();
const pendingRoutes = new Map();
let routeNumber = 0;

async function makeService() {
  const response = await fetch('/navigation/config', { signal: AbortSignal.timeout(2000) });
  if (!response.ok) throw new Error('Configuration unavailable');
  const { freeRouting, endpoint, clientId, publicEnabled } = await response.json();
  return new ValhallaRoutes({ endpoint: freeRouting ? endpoint : undefined, clientId, publicEnabled, browser: true, request: self.fetch.bind(self) });
}

async function calculate(input) {
  const router = await (service ??= makeService().catch(error => { service = undefined; throw error; }));
  const result = await router.calculate(input);
  if (result.status !== 200) return result;
  const { route } = result.body;
  const sharedRoute = { number: ++routeNumber, key: input.routeKey, route, origin: input.from };
  activeRoutes.delete(input.routeKey);
  activeRoutes.set(input.routeKey, sharedRoute);
  if (activeRoutes.size > 8) activeRoutes.delete(activeRoutes.keys().next().value);
  return { status: 200, body: { sharedRoute } };
}

function requestRoute(input) {
  const key = input.routeKey;
  if (pendingRoutes.has(key)) return pendingRoutes.get(key);
  const sharedRoute = activeRoutes.get(key);
  if (sharedRoute && input.reason !== 'manual' &&
      (input.reason !== 'deviation' || input.routeNumber !== sharedRoute.number)) {
    return { status: 200, body: { sharedRoute } };
  }
  const request = calculate(input).finally(() => pendingRoutes.delete(key));
  pendingRoutes.set(key, request);
  return request;
}

self.onconnect = ({ ports: [port] }) => {
  port.onmessage = async ({ data: { id, type, input } }) => {
    let result;
    if (type === 'telemetry') {
      telemetry.start();
      clearTimeout(telemetryLease);
      telemetryLease = setTimeout(() => telemetry.stop(), 15_000);
      result = { ...telemetry.snapshot(), sharedNumber: activeRoutes.get(input?.key)?.number };
      if (result.sharedNumber !== input?.number) result.sharedRoute = activeRoutes.get(input?.key);
    } else if (type === 'route') {
      try {
        result = await requestRoute(input);
      } catch {
        result = { status: 502, body: { error: { code: 'configuration-failed',
          message: 'The WW Trucking routing configuration did not respond.' } } };
      }
    } else return;
    port.postMessage({ id, result });
  };
};
