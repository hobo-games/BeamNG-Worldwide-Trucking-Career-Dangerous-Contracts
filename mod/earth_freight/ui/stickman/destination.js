export function pointFromLatLng(value) {
  if (!value) return null;
  const point = { latitude: typeof value.lat === 'function' ? value.lat() : value.lat,
    longitude: typeof value.lng === 'function' ? value.lng() : value.lng };
  return validPoint(point) ? point : null;
}

export function validPoint(point) {
  return point && Number.isFinite(point.latitude) && Math.abs(point.latitude) <= 90 &&
    Number.isFinite(point.longitude) && Math.abs(point.longitude) <= 180;
}

function jobPin(value, fallback) {
  if (!validPoint(value)) return null;
  return {
    latitude: value.latitude, longitude: value.longitude,
    name: typeof value.name === 'string' && value.name.trim() ? value.name.trim() : fallback
  };
}

export function readJob(value) {
  if (value == null || (Array.isArray(value) && !value.length)) return null;
  if (typeof value !== 'object' || Array.isArray(value)) throw new Error('Unexpected job format');
  const pickup = jobPin(value.pickup, 'Pickup');
  const dropoff = jobPin(value.dropoff, 'Drop-off');
  // home.lua builds these pins from self.load. Named road jobs are loaded when accepted.
  // Generic or unnamed off-road destinations do not expose the Dangerous Contract start state.
  const roadDelivery = dropoff && typeof value.dropoff.name === 'string' &&
    value.dropoff.name.trim() && value.dropoff.name.trim() !== 'Off-road drop';
  const suppliedLeg = value.activeLeg === 'pickup' && pickup ? 'pickup'
    : value.activeLeg === 'dropoff' && dropoff ? 'dropoff' : null;
  const confirmed = suppliedLeg ?? (dropoff && !pickup ? 'dropoff' : !dropoff && pickup ? 'pickup' : roadDelivery ? 'dropoff' : null);
  const key = JSON.stringify([pickup, dropoff, value.id ?? null]);
  return { pickup, dropoff, confirmed, key };
}

export function currentDestination(mode, job) {
  if (mode.type === 'stopped') return null;
  if (mode.type === 'manual') return { ...mode.point, source: 'Manual destination' };
  const chosen = mode.type === 'leg' && mode.jobKey === job?.key ? mode.leg : null;
  const leg = chosen || job?.confirmed;
  if (!leg || !job?.[leg]) return null;
  const label = leg === 'pickup' ? 'Pickup' : 'Drop-off';
  return { ...job[leg], source: label + (chosen ? ' · Selected leg' : ' · Automatic') };
}
