import { earthBackupRoute, inGame, inspectEarthRoute, loadNavigationConfig, nativeCalculate, nativeTelemetry, readSharedRoute } from './navigation-host.js';
import { currentDestination, validPoint } from './destination.js';
import { createGoogle, createLeaflet, createLibre } from './maps.js';
import { calculateBrowserRoute, calculateLocalRoute, routeDiagnostic } from './routing-client.js';
import { distance, maneuverIcon, RerouteGate, RouteTracker } from './navigation.js';
import { VoiceGuidance } from './voice.js';
import { avoidanceKeys, defaultRoutePreferences, drivingProfiles, readTruckOptions, routeTypes, truckLimits } from './route-preferences.js';

const $ = id => document.getElementById(id);
for (const id of ['provider-setting', 'map-type', 'map-capability']) $(id).hidden = inGame;
const popout = $('popout');
popout.hidden = !inGame || window.parent === window;
popout.onclick = event => {
  if (event.button || event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return;
  event.preventDefault();
  window.open(popout.href, '_blank', 'popup,noopener,width=1120,height=760');
};
function text(id, value) {
  if ($(id).textContent !== value) $(id).textContent = value;
}
const pressed = (id, value) => $(id).setAttribute('aria-pressed', String(value));
function paintControl(id, enabled, active, title) {
  $(id).disabled = !enabled;
  pressed(id, active);
  $(id).title = title;
}

const directions = {
  empty: 'M32 9 49 51 32 42 15 51Z',
  straight: 'M32 53V11 M21 22l11-11 11 11',
  right: 'M17 53V34a9 9 0 0 1 9-9h26 M41 14l11 11-11 11',
  'slight-right': 'M20 53V38l25-25 M32 13h13v13',
  'sharp-right': 'M14 49l24-33v33 M27 38l11 11 11-11',
  'keep-right': 'M21 54V35l19-17v-6 M30 21l10-10 10 10 M21 42V13',
  'round-right': 'M31 52V42a13 13 0 1 1 12-13h13 M47 20l9 9-9 9',
  'exit-right': 'M22 53V13 M22 40l25-25 M33 15h14v14',
  'merge-right': 'M39 53V11 M29 21l10-10 10 10 M16 53v-8l23-23',
  merge: 'M32 52V11 M21 22l11-11 11 11 M15 52V44l17-16 M49 52V44L32 28',
  'uturn-right': 'M47 52V24a15 15 0 0 0-30 0v20 M7 34l10 10 10-10',
  arrive: 'M29 57V8 M29 11h25l-8 9 8 9H29 M19 57h20'
};
const fixStatus = {
  connecting: 'Connecting', connected: 'Live GPS', waiting: 'Waiting for GPS',
  disconnected: 'Disconnected'
};
const timeFormat = new Intl.DateTimeFormat(undefined, { hour: 'numeric', minute: '2-digit' });
function travelTime(seconds) {
  const minutes = Math.ceil(seconds / 60);
  const hours = Math.floor(minutes / 60);
  return hours ? hours + ' h ' + (minutes % 60) + ' min' : minutes + ' min';
}

function guidanceIcon(maneuver = '') {
  const key = maneuver.toUpperCase().replaceAll('-', '_');
  if (key === 'MERGE') return 'merge';
  if (/MERGE_(LEFT|RIGHT)$/.test(key)) return 'merge-' + key.split('_').at(-1).toLowerCase();
  if (/(?:EXIT|RAMP)_(LEFT|RIGHT)$/.test(key)) return 'exit-' + key.split('_').at(-1).toLowerCase();
  return maneuverIcon(maneuver);
}
const metres = value => !Number.isFinite(value) ? '—' : value >= 1000
  ? (value / 1000).toFixed(value >= 100000 ? 0 : 1) + ' km' : Math.round(value / 5) * 5 + ' m';

let provider;
let mapStarting = false;
let googleFailed = false;
let googleIssue = '';
let googleReady = false;
let routesConfigured = false;
let freeRouting = false;
let config;
let configRequest;
let configRetryAt = 0;
let navigationProvider;
let mapNote = '';
const modeStorage = 'ww-navigator.destination-mode';
function savedMode() {
  try {
    const saved = JSON.parse(localStorage.getItem(modeStorage));
    if (saved?.type === 'stopped' || (saved?.type === 'manual' && validPoint(saved.point)) ||
        (saved?.type === 'leg' && ['pickup', 'dropoff'].includes(saved.leg))) return saved;
  } catch { /* Use automatic delivery selection. */ }
  return { type: 'auto' };
}
let mode = inGame ? savedMode() : { type: 'auto' };
let job;
let jobsStatus = 'connecting';
let positionStatus = 'connecting';
let positionFailures = 0;
let fix;
let lastSample;
let target;
let targetKey = '';
let routeRevision = 0;
let route;
let sharedNumber;
let tracker;
let guide;
let routeRequest;
let routeRetry;
let backupTimer;
const BACKUP_RETRY_MS = 60_000;
const backupNotice = 'The online route planner is unavailable, so this is the route from the game’s GPS. ' +
  'It has no turn-by-turn directions.';
let attempted = false;
let nextRouteReason = 'destination';
let preferencesTimer;
let rerouteError = false;
let deviationOrigin;
let notice = '';
let headingUp = false;
let satellite = false;
let routeVisible = true;
let mapPicking = false;
let mapCentered = false;
const rerouteGate = new RerouteGate();
const voice = new VoiceGuidance(window.speechSynthesis, window.SpeechSynthesisUtterance, paintVoice);
const navigationStorage = 'ww-navigator.navigation-preferences';
const navigationPreferences = { voice: false, headingUp: false, follow: true, theme: 'light' };
try {
  const saved = JSON.parse(localStorage.getItem(navigationStorage));
  for (const key of Object.keys(navigationPreferences)) {
    if (typeof saved?.[key] === 'boolean') navigationPreferences[key] = saved[key];
  }
  navigationPreferences.theme = saved?.theme === 'dark' ? 'dark' : 'light';
} catch {
  // Keep session defaults if storage is unavailable or unreadable.
}
let follow = navigationPreferences.follow;

function saveNavigationPreference(key, value) {
  navigationPreferences[key] = value;
  try {
    localStorage.setItem(navigationStorage, JSON.stringify(navigationPreferences));
  } catch {
    // The preference still applies to the current session.
  }
}

const preferencesStorage = 'ww-navigator.route-preferences';
const providerStorage = 'ww-navigator.provider';
function preferenceKey() {
  return preferencesStorage + (navigationProvider === 'free' ? '.free' : '');
}
function loadPreferences() {
  preferences = navigationProvider === 'free' ? { ...defaultRoutePreferences, profile: 'truck', truck: {} } : { ...defaultRoutePreferences };
  try {
    const saved = JSON.parse(localStorage.getItem(preferenceKey()));
    if (routeTypes.has(saved?.routeType)) preferences.routeType = saved.routeType;
    if (navigationProvider === 'free') {
      if (drivingProfiles.has(saved?.profile)) preferences.profile = saved.profile;
      preferences.truck = readTruckOptions(saved?.truck) || {};
    }
    for (const key of avoidanceKeys) {
      if (typeof saved?.[key] === 'boolean') preferences[key] = saved[key];
    }
  } catch {
    // Use defaults if browser storage is unavailable or unreadable.
  }
  routeTypeSelect.value = preferences.routeType;
  profileSelect.value = preferences.profile ?? 'truck';
  for (const [key, input] of truckInputs) input.value = preferences.truck?.[key] ?? '';
  for (const input of preferenceInputs) input.checked = preferences[input.name];
}
const preferenceInputs = Array.from($('route-preferences').querySelectorAll('input[type="checkbox"]'));
const profileSelect = $('driving-profile');
const truckInputs = Object.keys(truckLimits).map(key => [key, $('truck-' + key)]);
const routeTypeSelect = $('route-type');
let preferences;
loadPreferences();

function paintVoice() {
  const state = voice.enabled ? (voice.ready ? 'ready' : 'waiting') : 'disabled';
  const title = !voice.available ? 'Speech synthesis is unavailable' : state === 'waiting'
    ? 'Voice guidance is on and waiting for speech to initialise' : voice.enabled ? 'Mute voice guidance' : 'Enable voice guidance';
  for (const id of ['voice', 'voice-setting']) {
    paintControl(id, voice.available, voice.enabled, title);
    $(id).dataset.voice = state;
  }
  $('test-voice').disabled = !voice.enabled;
  $('voice-icon').setAttribute('href', voice.enabled ? '#icon-voice' : '#icon-muted');
}

function paintManeuver() {
  const step = guide?.step;
  const live = positionStatus === 'connected';
  const hasGuidance = live && step && guide.status === 'guiding';
  const joining = live && guide?.status === 'joining';
  const arrived = live && guide?.status === 'arrived';
  const icon = arrived ? 'arrive' : hasGuidance ? guidanceIcon(step.maneuver) : 'empty';
  const mirrored = icon === 'left' || icon.endsWith('-left');
  const path = mirrored ? icon.replace(/left$/, 'right') : icon;
  $('turn-path').setAttribute('d', directions[path] || directions.straight);
  $('turn-path').setAttribute('transform', mirrored ? 'translate(64 0) scale(-1 1)' : '');
  $('guidance').dataset.state = hasGuidance || arrived ? 'active' : 'idle';
  $('next-distance').hidden = !hasGuidance;
  text('next-distance', hasGuidance ? metres(guide.nextMetres) : '');
  let instruction = 'No active destination';
  if (!live) instruction = positionStatus === 'disconnected' ? 'Waiting for GPS to reconnect' : 'Waiting for truck position';
  else if (mode.type === 'stopped') instruction = 'Navigation stopped';
  else if (arrived) instruction = 'End of driving route';
  else if (hasGuidance) instruction = step.instruction || 'Upcoming maneuver';
  else if (joining) instruction = 'Route starts ' + metres(guide.startMetres) + ' away';
  else if (guide) instruction = guide.reason || 'Checking route position';
  else if (target && !routingReady()) instruction = 'Live tracking only';
  else if (target) instruction = attempted && !routeRequest ? 'Route guidance unavailable' : 'Preparing route';
  else if (jobsStatus !== 'connected') instruction = 'Waiting for delivery feed';
  else if (job?.pickup || job?.dropoff) instruction = 'Choose the next delivery leg';
  else if (job) instruction = 'Delivery coordinates unavailable';

  text('instruction', instruction);
  $('instruction').title = instruction;
  const followup = guide?.following?.instruction;
  const routeFailure = live && target && !route && attempted && !routeRequest && !routeRetry && notice;
  const detail = hasGuidance ? (followup ? 'Then ' + followup : step.road || '')
    : joining ? 'Reach the mapped start. Estimates begin there.'
      : routeFailure || (live ? fix?.street || fix?.place || '' : '');
  text('next-detail', detail);
  $('next-detail').title = detail;
  const seconds = guide?.seconds;
  const hasTime = (hasGuidance || joining) && Number.isFinite(seconds) && seconds >= 0;
  text('remaining', arrived ? '0 m' : hasGuidance || joining ? metres(guide.remaining) : '—');
  text('travel-time', arrived ? '0 min' : hasTime ? travelTime(seconds) : '—');
  text('eta', arrived ? 'Arrived' : hasTime ? timeFormat.format(Date.now() + seconds * 1000) : '—');
  const ferry = hasGuidance && guide.hazard?.type === 'ferry' ? guide.hazard : null;
  const warning = $('hazard-warning');
  warning.hidden = !ferry;
  warning.dataset.near = Boolean(ferry && ferry.metres <= 1000);
  text('hazard-message', !ferry ? '' : ferry.metres === 0 ? 'Ferry crossing'
    : 'Ferry crossing ahead — ' + metres(ferry.metres));
}

function paint() {
  const retrying = positionStatus === 'disconnected' && positionFailures <= 1;
  $('connection').dataset.state = retrying ? 'connecting' : positionStatus;
  const gpsStatus = retrying ? 'Reconnecting' : fixStatus[positionStatus];
  text('connection', gpsStatus);
  text('gps-status', gpsStatus);
  text('delivery-status', ({
    connecting: 'Connecting', connected: job ? 'Connected · Active delivery' : 'Connected · No active delivery',
    waiting: 'Waiting for delivery data', disconnected: 'Disconnected'
  })[jobsStatus] || 'Unavailable');
  text('trip-destination', target?.name || '—');
  $('trip-destination').title = target?.name || '';
  const showDelivery = jobsStatus === 'connected' && Boolean(job?.pickup || job?.dropoff);
  $('delivery-details').hidden = !showDelivery;
  text('pickup-location', showDelivery ? job.pickup?.name || 'Unavailable' : '');
  text('dropoff-location', showDelivery ? job.dropoff?.name || 'Unavailable' : '');
  text('mode-tag', { auto: 'Automatic', leg: 'Selected leg', manual: 'Manual override', stopped: 'Stopped' }[mode.type]);
  const knownJob = jobsStatus === 'connected';
  const unclear = knownJob && job && !job.confirmed;
  text('destination-name', target?.name || (mode.type === 'stopped' ? 'Navigation paused'
    : unclear ? 'Delivery detected' : knownJob ? 'No active delivery destination' : 'Waiting for delivery feed'));
  text('destination-detail', target?.source || (unclear
    ? (job.pickup || job.dropoff ? 'WW Trucking did not report which leg is active.' : 'The feed supplied no usable job coordinates.')
    : ''));
  if (!knownJob && target && mode.type !== 'manual') text('destination-detail', target.source + ' · Last known job');
  $('legs').hidden = !knownJob || !(job?.pickup || job?.dropoff) || !['auto', 'leg'].includes(mode.type);
  $('pickup').disabled = !job?.pickup;
  $('dropoff').disabled = !job?.dropoff;
  for (const leg of ['pickup', 'dropoff']) {
    $(leg).setAttribute('aria-pressed', String(mode.type === 'leg' && mode.jobKey === job?.key && mode.leg === leg));
  }
  $('auto').disabled = mode.type === 'auto';
  $('stop').disabled = mode.type === 'stopped';
  $('recalculate').disabled = !canRoute() || Boolean(routeRequest || routeRetry || preferencesTimer);
  $('route-toggle').disabled = $('route-overview').disabled = !route;
  $('recenter').disabled = !fix || !provider;
  pressed('follow', follow);
  $('map-pick').disabled = !provider;
  const canOrient = Boolean(provider?.vector?.()) && Number.isFinite(fix?.heading);
  const orientationTitle = canOrient ? (headingUp ? 'Switch to north-up' : 'Switch to heading-up')
    : 'Heading-up requires a vector map and a truck heading';
  for (const id of ['orientation', 'orientation-setting']) paintControl(id, canOrient, headingUp, orientationTitle);
  text('orientation-indicator', headingUp ? 'H' : 'N');
  if (!inGame) {
    paintControl('map-type', Boolean(provider?.satellite), satellite, !provider?.satellite
      ? 'Satellite imagery is available in Google Maps mode' : satellite ? 'Switch to road map' : 'Switch to satellite view');
    text('map-capability', navigationProvider === 'free' ? 'Satellite imagery is available in Google Maps mode.'
      : satellite && provider && !provider.vector() ? 'Google is using raster satellite imagery. Heading-up resumes on a vector map.' : '');
  }
  $('map-appearance').disabled = !provider?.theme;
  $('map-appearance').value = navigationPreferences.theme;
  $('zoom-in').disabled = $('zoom-out').disabled = !provider;
  if (fix) {
    text('location', fix.street || fix.place || 'Truck position');
    text('coords', fix.latitude.toFixed(5) + ', ' + fix.longitude.toFixed(5));
  }
  text('map-provider', provider?.name || (mapStarting ? 'Loading map' : 'Map unavailable'));
  text('map-rendering', provider?.rendering?.() || '—');
  const mapMessage = mapNote || (mapStarting ? 'Loading map…' : !fix ? 'Waiting for a truck position' : '');
  text('map-note', mapMessage);
  $('map-note').hidden = !mapMessage;
  const free = navigationProvider === 'free';
  $('navigation-provider').disabled = mapStarting || !config;
  $('navigation-provider').value = navigationProvider ?? 'free';
  $('google-provider-option').disabled = !config?.googleKey;
  $('earth-route-check').hidden = !config?.native;
  $('earth-route-check').disabled = !target;
  $('free-routing-credit').hidden = !free || !freeRouting;
  const shortest = routeTypeSelect.value === 'shortest';
  $('profile-setting').hidden = !free;
  $('truck-options').hidden = !free || profileSelect.value !== 'truck';
  for (const input of preferenceInputs) input.disabled = free && shortest;
  text('preference-capabilities', free
    ? shortest ? 'Distance routing suspends toll and highway preferences.'
      : 'Valhalla prefers to avoid selected roads. Ferries generate warnings.'
    : 'Google avoids these features where possible. A route may still include them.');
  const routeUnavailable = config?.routeUnavailable || googleIssue || (free
    ? 'Free turn-by-turn routing requires an authorised Valhalla endpoint.'
    : 'Google route guidance is unavailable.');
  text('route-status', !routingReady() ? routeUnavailable : notice || (free && preferences.profile === 'truck'
    ? 'Truck guidance · Uses mapped heavy-vehicle restrictions.'
    : 'Standard driving guidance · Truck restrictions unverified.'));
  paintManeuver();
}

function showRoute(value, startOffset = 0, resumeAt) {
  route = value;
  sharedNumber = undefined;
  tracker = route ? new RouteTracker(route, startOffset, resumeAt) : null;
  guide = null;
  voice.reset();
  provider?.showRoute?.(route, routeVisible);
}

function applySharedRoute(shared, resume) {
  const path = readSharedRoute(shared);
  const resumeAt = resume && fix && distance(shared.origin, fix) > 50 ? fix : undefined;
  showRoute(path, distance(shared.origin, path.path[0]), resumeAt);
  sharedNumber = shared.number;
  if (positionStatus === 'connected') {
    guide = tracker.update(fix, Date.now());
  }
  const notes = [];
  if (distance(route.path.at(-1), target) > 60) notes.push('This route ends at a nearby road. Check the final approach.');
  if (route.rough) notes.push('Valhalla reports rough sections on this route.');
  notice = notes.join(' ');
}

function selectTarget() {
  const next = currentDestination(mode, job);
  const key = next ? JSON.stringify([next.latitude, next.longitude,
    inGame ? (mode.type === 'manual' ? mode.id : [job?.key, next.source]) : null]) : '';
  if (key !== targetKey) {
    targetKey = key;
    cancelRouteRetry();
    routeRevision++;
    attempted = false;
    nextRouteReason = 'destination';
    rerouteError = false;
    deviationOrigin = null;
    notice = '';
    showRoute(null);
  }
  if (JSON.stringify(next) !== JSON.stringify(target)) provider?.destination(next);
  target = next;
}

function routingReady() {
  return !mapStarting && Boolean(provider) && (navigationProvider === 'free' ? freeRouting : googleReady);
}

function canRoute() {
  return !window.wwtPaused && routingReady() && Boolean(target && fix && positionStatus === 'connected' &&
    (mode.type === 'manual' || jobsStatus === 'connected'));
}
function cancelRouteRetry() {
  clearTimeout(routeRetry);
  routeRetry = undefined;
}

function routeOptions() {
  return navigationProvider === 'free' && preferences.routeType === 'shortest'
    ? { ...preferences, ...Object.fromEntries(avoidanceKeys.map(key => [key, false])) }
    : preferences;
}

function sharedKey() {
  if (!inGame || !targetKey) return undefined;
  const options = routeOptions();
  return JSON.stringify([targetKey, options.profile, options.routeType, ...avoidanceKeys.map(k => options[k]),
    ...Object.keys(truckLimits).map(k => options.truck?.[k])]);
}

async function calculate(reason, retry = false) {
  if (routeRequest || routeRetry || preferencesTimer || !canRoute()) return;
  const revision = routeRevision;
  const maps = provider;
  const selectedProvider = navigationProvider;
  const from = fix;
  const to = target;
  attempted = true;
  rerouteError = false;
  deviationOrigin = reason === 'deviation' ? from : null;
  if (reason !== 'backup-retry') {
    rerouteGate.record(Date.now());
    notice = reason === 'deviation' ? 'Off route · Calculating a new route…' : 'Calculating driving route…';
  }
  routeRequest = true;
  try {
    paint();
    const options = routeOptions();
    const path = config?.native ? await nativeCalculate(from, to, options, reason, sharedKey(), sharedNumber)
      : selectedProvider === 'google' && !routesConfigured
      ? await calculateBrowserRoute(name => google.maps.importLibrary(name), from, to, options)
      : await calculateLocalRoute(selectedProvider, from, to, options, reason);
    if (revision !== routeRevision || maps !== provider) return;
    if (config?.native) {
      applySharedRoute(path, reason === 'destination');
      if (reason === 'deviation' && !window.wwtPaused) voice.notify('Route recalculated.');
      if (reason === 'backup-retry' && !window.wwtPaused) voice.notify('Turn-by-turn directions are back.');
      return;
    }
    showRoute(path, distance(from, path.path[0]));
    if (positionStatus === 'connected') guide = tracker.update(fix, Date.now());
    if (reason === 'deviation' && !window.wwtPaused) voice.notify('Route recalculated.');
    const notes = [];
    if (distance(path.path.at(-1), to) > 60) notes.push('This route ends at a nearby road. Check the final approach.');
    if (path.rough) notes.push('Valhalla reports rough sections on this route.');
    notice = notes.join(' ');
  } catch (error) {
    if (revision !== routeRevision || maps !== provider) return;
    const failure = routeDiagnostic(error);
    if (reason === 'backup-retry' && route?.backup) {
      // Valhalla is still unavailable: keep the game's route and try again later.
      notice = backupNotice;
      scheduleBackupRetry();
      return;
    }
    if (!retry && (reason === 'destination' || reason === 'preferences') &&
        failure.code === 'routing-cooldown' && failure.retryInMs > 0 && failure.retryInMs <= 2000) {
      notice = 'Waiting briefly to calculate the new route…';
      routeRetry = setTimeout(() => {
        routeRetry = undefined;
        if (revision === routeRevision) void calculate(reason, true);
      }, failure.retryInMs + 50);
      return;
    }
    console.warn('WW Navigator routing:', failure.code, reason);
    if (config?.native && selectedProvider === 'free' && failure.code !== 'routing-cooldown') {
      let backup = null;
      try { backup = await earthBackupRoute(to); } catch { /* no backup this time */ }
      if (revision !== routeRevision || maps !== provider) return;
      if (backup) {
        showRoute(backup, distance(from, backup.path[0]));
        if (positionStatus === 'connected') guide = tracker.update(fix, Date.now());
        if (reason === 'deviation' && !window.wwtPaused) voice.notify('Route recalculated.');
        notice = backupNotice;
        scheduleBackupRetry();
        return;
      }
      notice = failure.message + ' To use the game’s GPS route as a backup, set the in-game GPS to this destination.';
    } else notice = failure.message;
    rerouteError = Boolean(route);
  } finally {
    routeRequest = null;
    paint();
    if (revision !== routeRevision) maybeRoute();
  }
}
// While the game's GPS route is standing in, ask Valhalla again every minute, so its route (with turn-by-turn
// directions) takes over as soon as it is back.
function scheduleBackupRetry() {
  clearTimeout(backupTimer);
  backupTimer = setTimeout(() => {
    backupTimer = undefined;
    if (!route?.backup) return;
    if (canRoute() && !routeRequest && !routeRetry && !preferencesTimer) void calculate('backup-retry');
    else scheduleBackupRetry();
  }, BACKUP_RETRY_MS);
}

function maybeRoute() {
  if (!canRoute() || routeRequest || routeRetry || preferencesTimer) return;
  if (!route && !attempted) void calculate(nextRouteReason);
  else if (guide?.status === 'off-route' && !rerouteError && rerouteGate.allowed(Date.now()) &&
      (!deviationOrigin || distance(deviationOrigin, fix) >= 50)) void calculate('deviation');
}

$('route-preferences').addEventListener('change', () => {
  const selected = {
    routeType: routeTypeSelect.value,
    ...Object.fromEntries(preferenceInputs.map(input => [input.name, input.checked]))
  };
  if (navigationProvider === 'free') {
    const truck = readTruckOptions(Object.fromEntries(truckInputs.filter(([, input]) => input.value !== '').map(
      ([key, input]) => [key, Number(input.value)])));
    if (!truck) {
      text('preferences-status', 'Check the dimensions and weights entered. Leave unknown values blank.');
      return;
    }
    selected.profile = profileSelect.value;
    selected.truck = truck;
  }
  try {
    localStorage.setItem(preferenceKey(), JSON.stringify(selected));
    text('preferences-status', '');
  } catch {
    text('preferences-status', 'Preferences apply for this session. The browser could not save them.');
  }
  clearTimeout(preferencesTimer);
  preferencesTimer = setTimeout(() => {
    preferencesTimer = undefined;
    if (JSON.stringify(selected) !== JSON.stringify(preferences)) {
      preferences = selected;
      cancelRouteRetry();
      routeRevision++;
      attempted = false;
      rerouteError = false;
      deviationOrigin = null;
      nextRouteReason = target ? 'preferences' : 'destination';
      notice = '';
      showRoute(null);
    }
    maybeRoute();
    paint();
  }, 400);
  paint();
});

function applyMapOrientation() {
  headingUp = navigationPreferences.headingUp && Boolean(provider?.vector?.()) && Number.isFinite(fix?.heading);
  if (fix) provider?.truck(fix, headingUp);
}

function placeTruck(next) {
  const changed = !fix || fix.latitude !== next.latitude || fix.longitude !== next.longitude;
  const rotated = !fix || fix.heading !== next.heading;
  fix = next;
  if (!provider) return;
  if (changed || rotated || !mapCentered) applyMapOrientation();
  if (!mapCentered || (follow && changed)) provider.center(fix, !mapCentered);
  mapCentered = true;
}

let pollTimer;
let polling = false;
async function poll() {
  if (window.wwtPaused || polling) return;
  polling = true;
  try {
    const key = sharedKey();
    const { position, jobs, sharedRoute } = await nativeTelemetry({ key, number: sharedNumber });
    if (window.wwtPaused) return;
    positionStatus = position.status;
    positionFailures = position.failures;
    jobsStatus = jobs.status;
    if (jobsStatus === 'connected') {
      job = jobs.job;
      if (mode.type === 'leg' && mode.jobKey !== job?.key) mode = { type: 'auto' };
      selectTarget();
    }
    if (positionStatus === 'connected' && position.sample !== lastSample && validPoint(position.fix)) {
      placeTruck(position.fix);
      lastSample = position.sample;
      if (tracker) {
        guide = tracker.update(fix, position.receivedAt);
        voice.update(guide, tracker.progress, position.receivedAt);
      }
    } else if (positionStatus !== 'connected') {
      tracker?.pause();
      voice.pause();
    }
    if (inGame && !config && Date.now() >= configRetryAt && positionStatus !== 'disconnected') {
      void requestConfig().then(maybeRoute).finally(paint);
    }
    if (sharedRoute && canRoute() && !routeRequest && !preferencesTimer && sharedRoute.key === sharedKey()) {
      cancelRouteRetry();
      applySharedRoute(sharedRoute, true);
      rerouteError = false;
      rerouteGate.record(Date.now());
    }
    maybeRoute();
  } catch {
    positionStatus = jobsStatus = 'disconnected';
    positionFailures++;
    tracker?.pause();
    voice.pause();
  } finally {
    paint();
    polling = false;
    if (!window.wwtPaused) pollTimer = setTimeout(poll, 900);
  }
}

const mapEvents = {
  drag() {
    follow = false;
    pressed('follow', false);
  },
  select(p) {
    if (mapPicking && p) manual({ ...p, name: 'Map destination' });
  },
  mapStatus(value) {
    mapNote = value;
    paint();
  },
  capabilities() {
    applyMapOrientation();
    paint();
  },
  authFailed() {
    googleFailed = true;
    if (googleReady) {
      googleIssue = 'Google Maps rejected the key. Check its local origin and API restrictions.';
      void loadMap('free');
    }
  }
};

function requestConfig() {
  if (config) return Promise.resolve();
  configRequest ??= loadNavigationConfig().then(result => {
    config = result;
    routesConfigured = result.routesConfigured;
    freeRouting = result.freeRouting;
    googleIssue = '';
  }).catch(() => {
    configRetryAt = Date.now() + 5000;
    googleIssue = 'Could not load navigation configuration. Live tracking is available.';
  }).finally(() => { configRequest = undefined; });
  return configRequest;
}

async function loadMap(selection) {
  mapStarting = true;
  googleReady = false;
  mapCentered = false;
  headingUp = satellite = false;
  mapNote = '';
  routeRevision++;
  cancelRouteRetry();
  attempted = rerouteError = false;
  deviationOrigin = null;
  nextRouteReason = 'destination';
  notice = '';
  clearTimeout(preferencesTimer);
  preferencesTimer = undefined;
  showRoute(null);
  provider?.destroy();
  provider = null;
  $('place-search').replaceChildren();
  text('search-status', '');
  paint();
  await requestConfig();
  if (!selection) {
    try { selection = localStorage.getItem(providerStorage); } catch { /* use the configured default */ }
  }
  navigationProvider = !inGame && selection === 'google' && config?.googleKey ? 'google' : 'free';
  if (navigationProvider === 'google') {
    try {
      googleFailed = false;
      if (!config?.googleKey) throw new Error('No browser key');
      provider = await createGoogle($('map'), config.googleKey, mapEvents);
      if (googleFailed) throw new Error('Google rejected the browser key');
      googleReady = true;
    } catch {
      googleIssue = 'Google Maps could not start. Check the key, enabled APIs and billing.';
      provider?.destroy();
      provider = null;
      navigationProvider = 'free';
    }
  }
  loadPreferences();
  try {
    if (!provider) {
      try {
        provider = await createLibre($('map'), mapEvents, navigationPreferences.theme);
      } catch {
        $('map').replaceChildren();
        provider = await createLeaflet($('map'), mapEvents, navigationPreferences.theme);
      }
    }
    if (fix) placeTruck(fix);
    provider.destination(target);
  } catch {
    mapNote = 'Map unavailable. Check your internet connection and reload.';
  } finally {
    mapStarting = false;
    paint();
    maybeRoute();
  }
}

$('navigation-provider').onchange = () => {
  const selection = $('navigation-provider').value;
  if (selection === navigationProvider || mapStarting || !['free', 'google'].includes(selection)) return;
  try { localStorage.setItem(providerStorage, selection); } catch { /* session selection still applies */ }
  googleIssue = '';
  void loadMap(selection);
};

function changeMode(next) {
  if (inGame) {
    if (next.type === 'manual') next.id = crypto.randomUUID();
    try { localStorage.setItem(modeStorage, JSON.stringify(next)); } catch { /* Apply in this window. */ }
  }
  mode = next;
  selectTarget();
  maybeRoute();
  paint();
}
if (inGame) window.addEventListener('storage', ({ key }) => {
  if (key === modeStorage) {
    mode = savedMode();
    selectTarget();
  } else if (key === preferenceKey()) {
    clearTimeout(preferencesTimer);
    preferencesTimer = undefined;
    loadPreferences();
    cancelRouteRetry();
    routeRevision++;
    attempted = rerouteError = false;
    deviationOrigin = null;
    nextRouteReason = 'destination';
    notice = '';
    showRoute(null);
  } else return;
  paint();
});
function setMapPicking(value) {
  mapPicking = value;
  $('map-pick').setAttribute('aria-pressed', String(value));
  $('map-instruction').hidden = !value;
}
function manual(p) {
  if (!validPoint(p)) return;
  setMapPicking(false);
  text('search-status', '');
  changeMode({ type: 'manual', point: p });
}
function searchReport(message) { text('search-status', message); }

$('auto').onclick = () => changeMode({ type: 'auto' });
$('stop').onclick = () => changeMode({ type: 'stopped' });
for (const leg of ['pickup', 'dropoff']) {
  $(leg).onclick = () => { if (job?.[leg]) changeMode({ type: 'leg', leg, jobKey: job.key }); };
}
$('recalculate').onclick = () => void calculate('manual');
$('manual').onclick = async () => {
  const panel = $('manual-panel');
  panel.hidden = !panel.hidden;
  $('manual').setAttribute('aria-expanded', String(!panel.hidden));
  if (panel.hidden) {
    setMapPicking(false);
    return;
  }
  if (!googleReady) searchReport(inGame ? 'Enter coordinates or choose a point on the map.'
    : 'Address search requires Google Maps. Use coordinates or choose on the map.');
  else if (!$('place-search').firstChild) {
    const maps = provider;
    try {
      await maps.search($('place-search'), p => { if (provider === maps && !panel.hidden) manual(p); },
        message => { if (provider === maps) searchReport(message); }, () => provider === maps);
    } catch {
      searchReport('Address search is unavailable. Use coordinates or choose on the map.');
    }
  }
};
$('coordinate-form').onsubmit = event => {
  event.preventDefault();
  const parts = $('coordinate').value.split(',').map(value => value.trim());
  const pair = parts.map(value => value === '' ? NaN : Number(value));
  const p = { latitude: pair[0], longitude: pair[1], name: 'Entered coordinates' };
  if (pair.length === 2 && validPoint(p)) manual(p);
  else searchReport('Enter a valid latitude and longitude separated by a comma.');
};
const drawer = $('settings-drawer');
function setSettings(open) {
  drawer.hidden = !open;
  $('settings-toggle').setAttribute('aria-expanded', String(open));
  $('settings-toggle').title = open ? 'Close settings' : 'Open settings';
  $('view-tools').inert = open;
  if (open) $('settings-close').focus({ preventScroll: true });
  else $('settings-toggle').focus({ preventScroll: true });
}

$('settings-toggle').onclick = () => setSettings(drawer.hidden);
$('settings-close').onclick = () => setSettings(false);
document.addEventListener('keydown', event => {
  if (event.key !== 'Escape' || event.defaultPrevented) return;
  if (!drawer.hidden) setSettings(false);
  else if (mapPicking) setMapPicking(false);
  else return;
  event.preventDefault();
});

$('map-pick').onclick = () => {
  setMapPicking(!mapPicking);
  if (mapPicking) setSettings(false);
};
$('recenter').onclick = () => { if (fix) provider?.center(fix); };
$('follow').onclick = () => {
  follow = !follow;
  saveNavigationPreference('follow', follow);
  pressed('follow', follow);
  if (follow && fix) provider?.center(fix);
};
$('orientation').onclick = $('orientation-setting').onclick = () => {
  saveNavigationPreference('headingUp', !headingUp);
  applyMapOrientation();
  paint();
};
$('map-type').onclick = () => {
  satellite = !satellite;
  provider.imagery(satellite);
  applyMapOrientation();
  paint();
};
$('map-appearance').onchange = () => {
  const theme = $('map-appearance').value;
  if (!provider?.theme || !['light', 'dark'].includes(theme)) return;
  saveNavigationPreference('theme', theme);
  provider.theme(theme);
};
$('zoom-in').onclick = () => provider?.zoom(1);
$('zoom-out').onclick = () => provider?.zoom(-1);
function setRouteVisibility(visible) {
  routeVisible = visible;
  provider?.routeVisibility?.(visible);
  pressed('route-toggle', visible);
}
$('route-toggle').onclick = () => setRouteVisibility(!routeVisible);
$('route-overview').onclick = () => {
  if (!route || !provider?.overview) return;
  mapEvents.drag();
  setRouteVisibility(true);
  const tools = $('zoom-in').closest('.map-tools');
  provider.overview(route, Math.ceil(tools.getBoundingClientRect().width) + 24, applyMapOrientation);
};
$('voice').onclick = $('voice-setting').onclick = () => {
  const enabled = !voice.enabled;
  saveNavigationPreference('voice', enabled);
  voice.setEnabled(enabled);
  paintVoice();
};
function resumeVoice(event) {
  if (!event.isTrusted || (event.type === 'keydown' && (event.repeat || ['Escape', 'Tab'].includes(event.key)))) return;
  if (['voice', 'voice-setting', 'test-voice'].includes(event.target?.closest?.('button')?.id)) return;
  if (!voice.waitingForInteraction) return;
  voice.resume(true);
  paintVoice();
}
document.addEventListener('click', resumeVoice, true);
document.addEventListener('keydown', resumeVoice, true);
$('test-voice').onclick = () => { voice.test(); paintVoice(); };
voice.setEnabled(navigationPreferences.voice, { announce: false, needsInteraction: true });
paintVoice();
$('fullscreen').onclick = $('fullscreen-setting').onclick = async () => {
  try {
    if (document.fullscreenElement) await document.exitFullscreen();
    else await document.documentElement.requestFullscreen();
  } catch {
    mapEvents.mapStatus('Full screen is unavailable in this browser window.');
  }
};
document.addEventListener('fullscreenchange', () => {
  const active = Boolean(document.fullscreenElement);
  for (const id of ['fullscreen', 'fullscreen-setting']) {
    paintControl(id, true, active, active ? 'Exit fullscreen' : 'Enter fullscreen');
  }
  $('fullscreen-icon').setAttribute('href', active ? '#icon-exit-fullscreen' : '#icon-fullscreen');
});
if (typeof ResizeObserver === 'function') {
  new ResizeObserver(() => provider?.resize?.()).observe($('map'));
}
window.wwtSuspend = () => {
  clearTimeout(pollTimer);
  cancelRouteRetry();
  tracker?.pause();
  voice.pause();
};
window.wwtResume = () => { clearTimeout(pollTimer); void poll(); };
$('earth-route-check').onclick = async () => {
  try {
    const result = await inspectEarthRoute(target);
    text('earth-route-status', result ? 'BeamNG.Earth route · ' + metres(result.distanceMeters) + ' · ' +
      travelTime(result.durationSeconds) + (result.maneuverCount ? ' · ' + result.maneuverCount + ' manoeuvres' : '')
      : 'BeamNG.Earth has no matching planned route.');
  } catch {
    text('earth-route-status', 'Could not read the BeamNG.Earth route.');
  }
};
void poll();
void loadMap();
