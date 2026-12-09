import { validPoint } from './destination.js';

const RAD = Math.PI / 180;
const EARTH = 6371008;
const wrapped = value => ((value + 540) % 360) - 180;
const clamp = (x, lo, hi) => Math.max(lo, Math.min(x, hi));

export function distance(a, b) {
  const y = (b.latitude - a.latitude) * RAD;
  const x = wrapped(b.longitude - a.longitude) * RAD;
  const h = Math.sin(y / 2) ** 2 + Math.cos(a.latitude * RAD) * Math.cos(b.latitude * RAD) * Math.sin(x / 2) ** 2;
  return 2 * EARTH * Math.asin(Math.sqrt(clamp(h, 0, 1)));
}

function relative(a, b) {
  return {
    x: wrapped(b.longitude - a.longitude) * RAD * EARTH * Math.cos((a.latitude + b.latitude) * RAD / 2),
    y: (b.latitude - a.latitude) * RAD * EARTH
  };
}

export function prepareRoute({ steps, durationSeconds, distanceMeters }) {
  const segments = [];
  const cues = [];
  const path = [];
  const hazards = [];
  let crossing;
  let total = 0;
  let previous;
  for (const step of steps) {
    const points = step.path;
    if (points.length < 2) continue;
    const first = points[0];
    const ferry = step.ferry || ['FERRY', 'FERRY_TRAIN'].includes(step.maneuver?.toUpperCase());
    if (ferry && !crossing) {
      crossing = { type: 'ferry', id: hazards.length, at: total, end: total };
      hazards.push(crossing);
    } else if (!ferry) crossing = null;
    if (previous && distance(previous, first) > 30) throw new Error('Route has a gap');
    cues.push({ at: total, instruction: step.instruction, maneuver: step.maneuver, road: step.road,
      seconds: step.seconds, meters: step.meters, exit: step.exit });
    for (const point of points) {
      const length = previous ? distance(previous, point) : 0;
      if (length > 0.05) {
        const { x, y } = relative(previous, point);
        segments.push({ a: previous, b: point, start: total, length, x, y, bearing: Math.atan2(x, y) / RAD });
        total += length;
      }
      if (!previous || length > 0.05) {
        path.push(point);
        previous = point;
      }
    }
    if (crossing) crossing.end = total;
  }
  if (!segments.length || !cues.length) throw new Error('No usable maneuver geometry');
  cues.push({ at: total, instruction: 'Arrive at destination', maneuver: 'ARRIVE' });
  return { segments, cues, hazards, total, path, durationSeconds, distanceMeters, rough: steps.some(step => step.rough) };
}

function nearest(route, fix, progress, back, ahead, course) {
  let low = 0;
  let high = route.segments.length;
  while (low < high) {
    const middle = (low + high) >>> 1;
    const segment = route.segments[middle];
    if (segment.start + segment.length < progress - back) low = middle + 1;
    else high = middle;
  }
  let best;
  for (let i = low; i < route.segments.length; i++) {
    const segment = route.segments[i];
    if (segment.start > progress + ahead) break;
    const { x, y } = relative(segment.a, fix);
    const t = clamp((x * segment.x + y * segment.y) / (segment.x ** 2 + segment.y ** 2), 0, 1);
    const at = segment.start + t * segment.length;
    if (at < progress - back || at > progress + ahead) continue;
    const offset = Math.hypot(x - t * segment.x, y - t * segment.y);
    const headingPenalty = course == null ? 0 : Math.abs(wrapped(course - segment.bearing)) / 180 * 20;
    const continuity = Math.min(25, Math.abs(at - progress) * 0.045);
    const score = offset + headingPenalty + continuity;
    if (!best || score < best.score) best = { at, offset, score };
  }
  return best;
}

export class RouteTracker {
  constructor(route, startOffset = 0, resumeAt) {
    this.route = route;
    this.awaitingStart = startOffset > 100;
    this.progress = 0;
    const first = route.cues[0].maneuver;
    this.next = !first || ['DEPART', 'STRAIGHT', 'MANEUVER_UNSPECIFIED'].includes(first) ? 1 : 0;
    this.offCount = 0;
    this.offSince = null;
    this.offConfirmed = false;
    this.reverseFrom = null;
    this.jump = null;
    if (resumeAt) {
      const heading = Number.isFinite(resumeAt.heading) ? resumeAt.heading : null;
      const match = nearest(route, resumeAt, 0, 0, route.total, heading);
      if (match?.offset <= 45) {
        this.awaitingStart = false;
        this.progress = match.at;
      } else if (distance(resumeAt, route.path[0]) > 300) {
        this.awaitingStart = false;
      }
    }
  }

  update(fix, now) {
    if (this.awaitingStart) {
      const match = nearest(this.route, fix, 0, 0, 300, null);
      if (!match || match.offset > 32) {
        return { status: 'joining', startMetres: distance(fix, this.route.path[0]),
          remaining: this.route.distanceMeters, seconds: this.route.durationSeconds };
      }
      this.awaitingStart = false;
      this.progress = match.at;
    }
    const previous = this.previous;
    const elapsed = previous ? Math.max(0, (now - previous.now) / 1000) : 1;
    const move = previous ? distance(previous.fix, fix) : 0;
    if (move > Math.max(250, elapsed * 75 + 45) || (this.jump && move > 120)) {
      const agrees = this.jump && distance(this.jump.fix, fix) <= Math.max(120, (now - this.jump.now) * 0.075);
      this.jump = { fix, now };
      this.offCount = 0;
      this.offSince = null;
      this.offConfirmed = false;
      return agrees
        ? { status: 'off-route', reason: 'Position jumped' }
        : { status: 'checking', reason: 'Large position jump' };
    }
    this.jump = null;
    this.previous = { fix, now };
    const vector = previous && move > 6 ? relative(previous.fix, fix) : null;
    const course = vector ? Math.atan2(vector.x, vector.y) / RAD : null;
    const match = nearest(this.route, fix, this.progress, Math.max(90, move + 35),
      previous ? Math.max(60, move * 1.8 + 28) : 90, course);
    if (!match || match.offset > (this.offConfirmed ? 32 : 45)) {
      this.offSince ??= now;
      this.offCount++;
      this.offConfirmed ||= this.offCount >= 3 && now - this.offSince >= 1500;
      return { status: this.offConfirmed ? 'off-route' : 'checking', reason: 'Away from route' };
    }
    this.offCount = 0;
    this.offSince = null;
    this.offConfirmed = false;
    const delta = match.at - this.progress;
    if (delta < -4 && move > 6) this.reverseFrom ??= this.progress;
    if (delta > 7) this.reverseFrom = null;
    if (Math.abs(delta) > 3) this.progress = match.at;
    if (this.reverseFrom != null && this.reverseFrom - this.progress > 75) {
      return { status: 'off-route', reason: 'Travelling back along the route' };
    }

    const { cues, total, durationSeconds, distanceMeters } = this.route;
    while (this.next < cues.length - 1 && this.progress > cues[this.next].at + 9) this.next++;
    while (this.next > 1 && this.progress < cues[this.next - 1].at - 20 && this.reverseFrom != null) this.next--;
    const step = cues[this.next];
    const remainingGeometry = Math.max(0, total - this.progress);
    const remaining = remainingGeometry * (distanceMeters > 0 ? distanceMeters / total : 1);
    let seconds = durationSeconds * remainingGeometry / total;
    const activeIndex = Math.max(0, this.next - 1);
    if (cues.slice(activeIndex, -1).every(cue => Number.isFinite(cue.seconds))) {
      const active = cues[activeIndex];
      const end = cues[activeIndex + 1].at;
      const fraction = end > active.at ? clamp((end - this.progress) / (end - active.at), 0, 1) : 0;
      seconds = active.seconds * fraction + cues.slice(activeIndex + 1, -1).reduce((sum, cue) => sum + cue.seconds, 0);
    }
    return {
      status: remainingGeometry < 18 && distance(fix, this.route.path.at(-1)) < 24 ? 'arrived' : 'guiding',
      step, nextMetres: Math.max(0, step.at - this.progress), remaining, seconds,
      current: cues[activeIndex], hazard: nextHazard(this.route, this.progress),
      following: cues[this.next + 1] || null
    };
  }

  pause() {
    this.previous = null;
    this.offCount = 0;
    this.offSince = null;
    this.offConfirmed = false;
    this.reverseFrom = null;
    this.jump = null;
  }
}

export function nextHazard(route, progress) {
  const hazard = route.hazards.find(item => item.end > progress);
  return hazard ? { ...hazard, metres: Math.max(0, hazard.at - progress) } : null;
}

export class RerouteGate {
  constructor(cooldown = 20000) {
    this.cooldown = cooldown;
    this.lastAttempt = -Infinity;
  }

  allowed(now) {
    return now - this.lastAttempt >= this.cooldown;
  }

  record(now) {
    this.lastAttempt = now;
  }
}

export function maneuverIcon(maneuver = '') {
  const key = maneuver.toUpperCase().replaceAll('-', '_');
  const left = key.endsWith('LEFT') || key.includes('COUNTERCLOCKWISE');
  const side = left ? 'left' : 'right';
  if (key === 'ARRIVE') return 'arrive';
  if (key.includes('ROUNDABOUT')) return 'round-' + side;
  if (key.includes('UTURN') || key.includes('U_TURN')) return 'uturn-' + side;
  if (key.includes('SHARP')) return 'sharp-' + side;
  if (key.includes('SLIGHT')) return 'slight-' + side;
  if (/KEEP|FORK|RAMP/.test(key)) return 'keep-' + side;
  if (/TURN_(LEFT|RIGHT)/.test(key)) return side;
  return 'straight';
}

export function decodePolyline(encoded = '', precision = 5) {
  let index = 0;
  let latitude = 0;
  let longitude = 0;
  const path = [];
  function delta() {
    let value = 0;
    for (let shift = 0; shift <= 25 && index < encoded.length; shift += 5) {
      const chunk = encoded.charCodeAt(index++) - 63;
      if (chunk < 0 || chunk > 63) break;
      value |= (chunk & 31) << shift;
      if (chunk < 32) return value & 1 ? ~(value >> 1) : value >> 1;
    }
    throw new Error('Invalid route polyline');
  }
  while (index < encoded.length) {
    latitude += delta();
    longitude += delta();
    const p = { latitude: latitude / 10 ** precision, longitude: longitude / 10 ** precision };
    if (!validPoint(p)) throw new Error('Invalid route coordinates');
    path.push(p);
  }
  return path;
}
