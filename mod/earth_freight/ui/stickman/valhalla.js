import { validPoint } from './destination.js';
import { decodePolyline, prepareRoute } from './navigation.js';
import { avoidanceKeys, drivingProfiles, readTruckOptions, routeTypes } from './route-preferences.js';

const maneuvers = [
  'STRAIGHT', 'DEPART', 'DEPART', 'DEPART', 'ARRIVE', 'ARRIVE', 'ARRIVE',
  'STRAIGHT', 'STRAIGHT', 'TURN_SLIGHT_RIGHT', 'TURN_RIGHT', 'TURN_SHARP_RIGHT',
  'UTURN_RIGHT', 'UTURN_LEFT', 'TURN_SHARP_LEFT', 'TURN_LEFT', 'TURN_SLIGHT_LEFT',
  'STRAIGHT', 'RAMP_RIGHT', 'RAMP_LEFT', 'EXIT_RIGHT', 'EXIT_LEFT', 'STRAIGHT',
  'KEEP_RIGHT', 'KEEP_LEFT', 'MERGE', 'ROUNDABOUT', 'ROUNDABOUT_EXIT', 'FERRY', 'STRAIGHT'
];

export function normalizeValhalla({ trip } = {}) {
  if (trip?.units !== 'kilometers' || !Array.isArray(trip.legs) || !trip.legs.length) {
    throw new Error('Missing route or units');
  }
  const { length, time } = trip.summary ?? {};
  if (!Number.isFinite(length) || length <= 0 || !Number.isFinite(time) || time < 0) {
    throw new Error('Invalid route summary');
  }
  const steps = trip.legs.flatMap(leg => {
    const path = decodePolyline(leg.shape, 6);
    let next = 0;
    const legSteps = leg.maneuvers.map(maneuver => {
      const begin = maneuver.begin_shape_index;
      const end = maneuver.end_shape_index;
      if (!Number.isInteger(begin) || !Number.isInteger(end) || begin !== next ||
          end < begin || end >= path.length) throw new Error('Invalid maneuver geometry');
      next = end;
      return {
        path: path.slice(begin, end + 1),
        maneuver: maneuvers[maneuver.type] ?? ({ 37: 'MERGE_RIGHT', 38: 'MERGE_LEFT' })[maneuver.type] ?? 'STRAIGHT',
        instruction: typeof maneuver.instruction === 'string' ? maneuver.instruction : '',
        road: maneuver.street_names?.filter(name => typeof name === 'string').join(' / '),
        exit: Number.isInteger(maneuver.roundabout_exit_count) ? maneuver.roundabout_exit_count : undefined,
        seconds: Number.isFinite(maneuver.time) && maneuver.time >= 0 ? maneuver.time : undefined,
        rough: maneuver.rough === true,
        ferry: maneuver.type !== 29 && (maneuver.ferry === true || maneuver.type === 28)
      };
    });
    if (next !== path.length - 1) throw new Error('Route geometry is incomplete');
    return legSteps;
  });
  const route = { steps, distanceMeters: length * 1000, durationSeconds: time };
  prepareRoute(route);
  return route;
}

const failure = (status, code, message) => ({ status, body: { error: { code, message } } });
const publicHosts = new Set(['valhalla1.openstreetmap.de', 'valhalla.openstreetmap.de']);

export class ValhallaRoutes {
  constructor({ endpoint, clientId, publicEnabled = false, request = fetch, now = Date.now, browser = false } = {}) {
    try {
      const url = new URL(endpoint);
      const loopback = ['127.0.0.1', 'localhost', '[::1]'].includes(url.hostname);
      const secure = url.protocol === 'https:' || (loopback && url.protocol === 'http:');
      const publicDemo = publicHosts.has(url.hostname);
      if (secure && !url.username && !url.password && !url.search && !url.hash &&
          (!publicDemo || (publicEnabled && /^[a-z0-9][a-z0-9.-]{2,127}$/i.test(clientId ?? '')))) {
        this.endpoint = url.href;
      }
    } catch {
      // An absent or malformed endpoint leaves routing disabled.
    }
    this.headers = { 'Content-Type': 'application/json',
      ...(!browser ? { 'User-Agent': 'STICKMAN-WW-Trucking-Navigator/2' + (clientId ? ' (' + clientId + ')' : '') } : {}),
      ...(clientId ? { 'X-Client-Id': clientId } : {}) };
    Object.assign(this, { request, now });
    this.cache = new Map();
    this.pending = new Map();
    this.nextRequest = 0;
    this.failures = 0;
    this.counts = { requests: 0, succeeded: 0, failed: 0 };
  }

  snapshot() { return { ...this.counts, inFlight: this.pending.size }; }

  async calculate(input) {
    const { from, to, preferences, reason } = input ?? {};
    if (!validPoint(from) || !validPoint(to) || !routeTypes.has(preferences?.routeType) ||
        !avoidanceKeys.every(key => typeof preferences?.[key] === 'boolean') ||
        !['destination', 'manual', 'deviation', 'preferences', 'backup-retry'].includes(reason)) {
      return failure(400, 'invalid-request', 'Supply valid route coordinates, reason and preferences.');
    }
    if (!this.endpoint) return failure(503, 'routing-disabled', 'No authorised Valhalla endpoint is configured.');
    const profile = preferences.profile ?? 'truck';
    const truck = readTruckOptions(preferences.truck);
    if (!drivingProfiles.has(profile) || !truck) {
      return failure(400, 'invalid-profile', 'Choose Truck or Standard driving and enter valid vehicle limits.');
    }
    const shortest = preferences.routeType === 'shortest';
    if (shortest && avoidanceKeys.some(key => preferences[key])) {
      return failure(422, 'preferences-unavailable', 'Valhalla cannot apply the selected combination of route preferences.');
    }
    const locations = [from, to].map(p => ({ lat: Number(p.latitude.toFixed(5)),
      lon: Number(p.longitude.toFixed(5)) }));
    const costing = {
      ...(profile === 'truck' ? truck : {}),
      ...(shortest ? { shortest } : {
        ...(preferences.avoidHighways ? { use_highways: 0 } : {}),
        ...(preferences.avoidTolls ? { use_tolls: 0 } : {})
      })
    };
    const body = JSON.stringify({ locations, costing: profile, costing_options: { [profile]: costing },
      units: 'kilometers', language: 'en-AU' });
    if (this.pending.has(body)) return this.pending.get(body);
    const now = this.now();
    const cached = this.cache.get(body);
    if (reason !== 'manual' && cached?.until > now) return cached.result;
    if (this.pending.size || now < this.nextRequest) {
      const seconds = Math.max(1, Math.ceil((this.nextRequest - now) / 1000));
      const result = failure(429, 'routing-cooldown', 'Free routing is cooling down. Recalculate in ' + seconds + ' seconds.');
      if (!this.pending.size && !this.failures) result.body.error.retryInMs = this.nextRequest - now;
      return result;
    }
    this.nextRequest = now + 2000;
    this.counts.requests++;
    const pending = this.compute(body, profile).then(result => {
      const outcome = result.status === 200 ? 'succeeded' : 'failed';
      this.counts[outcome]++;
      if (outcome === 'succeeded') {
        this.cache.delete(body);
        this.cache.set(body, { result, until: this.now() + 5 * 60_000 });
        if (this.cache.size > 16) this.cache.delete(this.cache.keys().next().value);
      }
      return result;
    }).finally(() => this.pending.delete(body));
    this.pending.set(body, pending);
    return pending;
  }

  backoff(retryAfter) {
    this.failures++;
    const now = this.now();
    const specified = /^\d+$/.test(retryAfter ?? '') ? Number(retryAfter) * 1000 : Date.parse(retryAfter) - now;
    this.nextRequest = Math.max(this.nextRequest, now + (specified > 0 ? specified : 0),
      now + Math.min(120_000, 5000 * 2 ** Math.min(this.failures - 1, 5)));
  }

  async compute(body, profile) {
    const signal = AbortSignal.timeout(12_000);
    try {
      const response = await this.request(this.endpoint, { method: 'POST', headers: this.headers,
        body, redirect: 'error', credentials: 'omit', signal });
      if (response.status === 429 || response.status >= 500) {
        this.backoff(response.headers?.get('Retry-After'));
        return failure(503, response.status === 429 ? 'quota' : 'upstream-unavailable',
          response.status === 429 ? 'Valhalla is rate limiting route requests. Wait before recalculating.'
            : 'Valhalla is temporarily unavailable. Wait before recalculating.');
      }
      const data = await response.json();
      this.failures = 0;
      if (!response.ok) {
        const code = Number(data.error_code);
        if ([170, 441, 442].includes(code)) return failure(422, 'no-route',
          profile === 'truck'
            ? 'Valhalla found no truck route. Check vehicle limits and road access, or choose Standard driving.'
            : 'Valhalla could not connect these roads. Check the destination, border access and route preferences.');
        if ([171, 420, 421].includes(code)) return failure(422, 'no-nearby-road',
          profile === 'truck'
            ? 'Valhalla found no truck-accessible road near an endpoint. Try a nearby road or choose Standard driving.'
            : 'Valhalla could not match an endpoint to a routable road. Try a nearby road.');
        if ([154, 155].includes(code)) return failure(422, 'provider-distance-limit',
          'This journey exceeds the configured Valhalla service limit.');
        return failure(502, 'request-rejected', 'Valhalla rejected the routing request (HTTP ' + response.status + ').');
      }
      try {
        return { status: 200, body: { route: normalizeValhalla(data) } };
      } catch {
        return failure(502, 'route-data', 'Valhalla returned route data the navigator could not read.');
      }
    } catch {
      this.backoff();
      return failure(signal.aborted ? 504 : 502, signal.aborted ? 'timeout' : 'request-failed',
        'The Valhalla endpoint did not return a usable response. Wait before recalculating.');
    }
  }
}
