import { validPoint, readJob } from './destination.js';

export function decodePosition(data) {
  if (data?.ok === false) return { status: 'waiting', reason: data.reason ?? 'position_unavailable' };
  if (data?.ok !== true || !validPoint(data)) throw new Error('Invalid position response');
  const fix = { latitude: data.latitude, longitude: data.longitude };
  for (const field of ['heading', 'cameraHeading']) {
    if (Number.isFinite(data[field])) fix[field] = (data[field] % 360 + 360) % 360;
  }
  if (Number.isFinite(data.speed) && data.speed >= 0) fix.speed = data.speed;
  for (const field of ['place', 'street', 'region', 'country']) {
    if (typeof data[field] === 'string') fix[field] = data[field];
  }
  return { status: 'connected', fix };
}

export function decodeBaseMap(data) {
  if (data?.ok === false) return { status: 'waiting', reason: data.reason ?? 'job_unavailable' };
  if (data?.ok !== true) throw new Error('Invalid base map response');
  return { status: 'connected', job: readJob(data.job) };
}

export class Telemetry {
  constructor({ base = 'http://127.0.0.1:47170', request = fetch, timeout = 1700,
    positionInterval = 1000, jobInterval = 3500, jobPath = '/basemap' } = {}) {
    Object.assign(this, { base, request, timeout, positionInterval, jobInterval, jobPath });
    this.position = { status: 'connecting', failures: 0 };
    this.jobs = { status: 'connecting', failures: 0 };
    this.counts = { position: 0, jobs: 0 };
  }

  snapshot() {
    return { position: this.position, jobs: this.jobs };
  }

  async update(feed, path, decode) {
    const previous = this[feed];
    const controller = new AbortController();
    this.controller = controller;
    const timeout = setTimeout(() => controller.abort(), this.timeout);
    this.counts[feed]++;
    try {
      const response = await this.request(this.base + path, { signal: controller.signal, redirect: 'error' });
      if (!response.ok) throw new Error('Upstream HTTP ' + response.status);
      const result = decode(await response.json());
      this[feed] = { ...previous, ...result, receivedAt: Date.now(), failures: 0, sample: this.counts[feed] };
    } catch {
      this[feed] = { ...previous, status: 'disconnected', reason: 'telemetry_request_failed',
        failures: previous.failures + 1 };
    } finally {
      clearTimeout(timeout);
      if (this.controller === controller) this.controller = null;
    }
  }

  start() {
    if (this.running) return;
    const run = this.running = {};
    let nextPosition = 0;
    let nextJob = 0;
    const delay = (feed, interval) => Math.max(interval, Math.min(10000, 1000 * 2 ** this[feed].failures));
    const tick = async () => {
      if (this.running !== run) return;
      if (Date.now() >= nextPosition) {
        const started = Date.now();
        await this.update('position', '/position', decodePosition);
        nextPosition = started + delay('position', this.positionInterval);
      }
      if (this.running !== run) return;
      if (Date.now() >= nextJob && this.position.status !== 'disconnected') {
        const started = Date.now();
        await this.update('jobs', this.jobPath, decodeBaseMap);
        nextJob = started + delay('jobs', this.jobInterval);
      } else if (this.position.status === 'disconnected') {
        this.jobs = { ...this.jobs, status: 'disconnected' };
        nextJob = nextPosition;
      }
      if (this.running === run) this.timer = setTimeout(tick, Math.max(25, Math.min(nextPosition, nextJob) - Date.now()));
    };
    void tick();
  }

  stop() {
    this.running = false;
    clearTimeout(this.timer);
    this.controller?.abort();
  }
}
