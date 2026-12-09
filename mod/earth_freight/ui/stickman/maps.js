import { pointFromLatLng as point } from './destination.js';

const latLng = p => ({ lat: p.latitude, lng: p.longitude });
const mapStyle = theme => 'https://tiles.openfreemap.org/styles/' + (theme === 'dark' ? 'dark' : 'liberty');
const truckArrowUrl = new URL('./favicon.svg', import.meta.url).href;
const routeId = 'stickman-route';
const routeLayers = [
  { id: routeId + '-casing', source: routeId, type: 'line',
    layout: { 'line-join': 'round', 'line-cap': 'round' }, paint: { 'line-color': '#091c37', 'line-width': 9 } },
  { id: routeId, source: routeId, type: 'line',
    layout: { 'line-join': 'round', 'line-cap': 'round' }, paint: { 'line-color': '#3685ff', 'line-width': 6 } }
];

function script(src, options = {}) {
  return new Promise((resolve, reject) => {
    const el = document.createElement('script');
    Object.assign(el, { src, async: true, ...options });
    el.onload = () => { clearTimeout(timer); resolve(); };
    el.onerror = fail;
    const timer = setTimeout(fail, 12000);
    function fail() {
      clearTimeout(timer);
      el.remove();
      reject(new Error('Map scripts unavailable'));
    }
    document.head.append(el);
  });
}

const leafletAsset = new URL('./vendor/leaflet/leaflet.', import.meta.url).href;
function stylesheet(href, options = {}) {
  const css = document.querySelector('link[href="' + href + '"]') || document.createElement('link');
  if (css.sheet) return Promise.resolve();
  Object.assign(css, { rel: 'stylesheet', href, ...options });
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('Map styles unavailable')), 12000);
    css.onload = () => { clearTimeout(timer); resolve(); };
    css.onerror = () => { clearTimeout(timer); css.remove(); reject(new Error('Map styles unavailable')); };
    if (!css.isConnected) document.head.append(css);
  });
}

export async function createLibre(el, events, theme = 'light') {
  const bundled = new URL(import.meta.url).pathname.startsWith('/navigation/');
  const asset = bundled ? '/navigation/vendor/maplibre/maplibre-gl.' : 'https://cdn.jsdelivr.net/npm/maplibre-gl@5.6.1/dist/maplibre-gl.';
  await Promise.all([
    stylesheet(asset + 'css', { crossOrigin: 'anonymous',
      integrity: 'sha384-Nq6PQ+9vJPvw7U/VfDELyrWoGQMsy0gi6QShhaSrGzkpF5KkM40csg2leky+YMTd' }),
    window.maplibregl ? null : script(asset + 'js', { crossOrigin: 'anonymous',
      integrity: 'sha384-/L1njH4bbgNt9Uk3HwJ272N9fxJzRBQCxhtwGkZiqgl+Nxpq2ETUNZhNMNV1RgyW' })
  ]);
  const { Map, Marker, AttributionControl, LngLatBounds } = window.maplibregl;
  const map = new Map({ container: el, style: mapStyle(theme),
    center: [0, 0], zoom: 2, pitch: 0, dragRotate: false, touchPitch: false,
    pitchWithRotate: false, attributionControl: false });
  map.touchZoomRotate.disableRotation();
  map.addControl(new AttributionControl({ compact: true }), 'bottom-right');
  const coordinates = p => [p.longitude, p.latitude];
  let truck;
  let destination;
  let route;
  let routeVisible;
  let styleLoaded = false;
  function routeData() {
    const features = route && routeVisible ? [{ type: 'Feature', properties: {},
      geometry: { type: 'LineString', coordinates: worldPath(route) } }] : [];
    return { type: 'FeatureCollection', features };
  }
  function draw() {
    const data = routeData();
    const source = map.getSource(routeId);
    if (source) source.setData(data);
    else if (styleLoaded) {
      map.addSource(routeId, { type: 'geojson', data });
      for (const layer of routeLayers) map.addLayer(layer);
    }
  }
  let tileTimer;
  map.on('style.load', () => { tuneRoadStyle(map, theme); styleLoaded = true; draw(); });
  map.on('error', () => {
    clearTimeout(tileTimer);
    events.mapStatus('Some OpenFreeMap data could not load.');
    tileTimer = setTimeout(() => events.mapStatus(''), 5000);
  });
  map.on('dragstart', events.drag);
  map.on('click', event => events.select(point(event.lngLat.wrap())));
  return {
    name: 'MapLibre · OpenFreeMap', satellite: false, vector: () => true,
    rendering: () => 'VECTOR / road map / ' + (Math.round(map.getBearing() + 360) % 360) + '°',
    zoom: delta => map.jumpTo({ zoom: map.getZoom() + delta }),
    center: (p, first) => map.jumpTo({ center: coordinates(p), ...(first ? { zoom: 15 } : {}) }),
    resize: () => map.resize(),
    theme(next) {
      if (next === theme) return;
      theme = next;
      map.setStyle(mapStyle(next), {
        transformStyle: (_, style) => {
          const layers = new globalThis.Map(style.layers.map(layer => [layer.id, { ...layer }]));
          tuneRoadStyle({
            getLayer: id => layers.get(id),
            setPaintProperty(id, key, value) {
              const layer = layers.get(id);
              layer.paint = { ...layer.paint, [key]: value };
            }
          }, next);
          // Keep the navigation source in the next style so MapLibre's diff can retain it.
          return { ...style, sources: { ...style.sources, [routeId]: { type: 'geojson', data: routeData() } },
            layers: [...layers.values(), ...routeLayers] };
        }
      });
    },
    truck(p, headingUp) {
      const heading = Number.isFinite(p.heading) ? p.heading : 0;
      const bearing = headingUp ? heading : 0;
      if (Math.abs(((map.getBearing() - bearing + 540) % 360) - 180) > 0.01) map.setBearing(bearing);
      if (!truck) {
        const element = document.createElement('img');
        element.src = truckArrowUrl;
        element.alt = 'Your truck';
        element.className = 'truck-symbol libre-truck';
        truck = new Marker({ element, rotationAlignment: 'viewport' }).setLngLat(coordinates(p)).addTo(map);
      }
      truck.setLngLat(coordinates(p)).setRotation(headingUp ? 0 : heading);
    },
    destination(p) {
      destination?.remove();
      if (p) destination = new Marker({ color: '#f5b85a' }).setLngLat(coordinates(p)).addTo(map);
    },
    showRoute(value, visible) { route = value; routeVisible = visible; draw(); },
    routeVisibility(visible) { routeVisible = visible; draw(); },
    overview(value, edge) {
      const bounds = new LngLatBounds();
      for (const p of worldPath(value)) bounds.extend(p);
      const side = Math.min(edge, Math.floor(el.clientWidth / 4));
      const vertical = Math.min(36, Math.floor(el.clientHeight / 5));
      map.fitBounds(bounds, { padding: { left: side, right: side, top: vertical, bottom: vertical },
        bearing: map.getBearing(), maxZoom: 16, duration: 0 });
    },
    destroy() { clearTimeout(tileTimer); map.remove(); }
  };
}

export function tuneRoadStyle(map, theme = 'dark') {
  const dark = theme === 'dark';
  const colors = dark ? {
    highway_path: '#ab926c',
    highway_major_inner: '#939080',
    highway_major_subtle: '#777a73',
    highway_motorway_inner: '#d3aa72',
    highway_motorway_subtle: '#ae926b'
  } : {
    road_path_pedestrian: '#b4a18d', road_secondary_tertiary: '#e4bd82',
    road_trunk_primary: '#e5ae69', road_motorway: '#eab173',
    road_minor_casing: '#b3afa5', road_service_track_casing: '#c4baa9'
  };
  for (const [id, color] of Object.entries(colors)) {
    if (map.getLayer(id)) map.setPaintProperty(id, 'line-color', color);
  }
  for (const id of dark ? ['highway_minor'] : ['road_minor', 'road_service_track', 'bridge_service_track']) {
    if (!map.getLayer(id)) continue;
    const rough = ['any', ['==', ['get', 'class'], 'track'], ['==', ['get', 'surface'], 'unpaved']];
    map.setPaintProperty(id, 'line-color', ['case', rough, dark ? '#c1a477' : '#9c754e', dark ? '#818b83' : '#d1cabe']);
    map.setPaintProperty(id, 'line-width', ['interpolate', ['linear'], ['zoom'], 11, 0.65, 14, 1.9, 16, 3, 19, 6]);
    map.setPaintProperty(id, 'line-opacity', 1);
  }
  for (const id of dark ? ['highway_name_other', 'highway_name_motorway']
    : ['highway-name-path', 'highway-name-minor', 'highway-name-major']) {
    if (!map.getLayer(id)) continue;
    map.setPaintProperty(id, 'text-color', dark ? '#e4e6de' : '#34342e');
    map.setPaintProperty(id, 'text-halo-color', dark ? '#202524' : '#fffdf6');
    map.setPaintProperty(id, 'text-halo-width', 1.5);
  }
}

function worldPath(route) {
  let previous = route.path[0].longitude;
  return route.path.map(p => {
    const longitude = p.longitude + 360 * Math.round((previous - p.longitude) / 360);
    previous = longitude;
    return [longitude, p.latitude];
  });
}

export async function createLeaflet(el, events, theme = 'light') {
  await Promise.all([stylesheet(leafletAsset + 'css'), window.L ? null : script(leafletAsset + 'js')]);
  const L = window.L;
  const map = L.map(el, { zoomControl: false, preferCanvas: true, worldCopyJump: true }).setView([0, 0], 2);
  const applyTheme = next => { el.dataset.rasterTheme = next; };
  applyTheme(theme);
  let tileTimer;
  const tiles = L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png', {
    maxZoom: 19, attribution: '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap contributors</a>'
  }).on('tileerror', () => {
    clearTimeout(tileTimer);
    events.mapStatus('Some map tiles could not load.');
    tileTimer = setTimeout(() => events.mapStatus(''), 5000);
  }).addTo(map);
  let truck;
  let destination;
  const line = L.polyline([], { color: '#66aaff', weight: 6, interactive: false }).addTo(map);
  map.on('dragstart', events.drag);
  map.on('click', event => events.select(point(event.latlng)));
  const truckIcon = L.divIcon({ className: 'truck-symbol', iconSize: [32, 32], iconAnchor: [16, 16],
    html: '<img alt="" src="' + truckArrowUrl + '">' });
  return {
    name: 'Leaflet · OpenStreetMap', satellite: false, theme: applyTheme,
    zoom: delta => map.setZoom(map.getZoom() + delta),
    center: (p, first) => first ? map.setView(latLng(p), 15) : map.panTo(latLng(p), { animate: false }),
    resize: () => map.invalidateSize(),
    truck(p) {
      if (!truck) truck = L.marker(latLng(p), { icon: truckIcon, zIndexOffset: 1000, title: 'Your truck' }).addTo(map);
      truck.setLatLng(latLng(p));
      const image = truck.getElement()?.querySelector('img');
      if (image) image.style.transform = 'rotate(' + (p.heading ?? 0) + 'deg)';
    },
    destination(p) {
      if (destination) destination.remove();
      destination = null;
      if (p) {
        const label = document.createElement('span');
        label.textContent = p.name || 'Destination';
        destination = L.circleMarker(latLng(p), { radius: 9, color: '#fff', weight: 2, fillColor: '#f5b85a', fillOpacity: 1 })
          .addTo(map).bindTooltip(label);
      }
    },
    showRoute(route, visible) {
      line.setLatLngs(route ? worldPath(route).map(([lon, lat]) => [lat, lon]) : []);
      line.setStyle({ opacity: visible ? 1 : 0 });
    },
    routeVisibility: visible => line.setStyle({ opacity: visible ? 1 : 0 }),
    overview(route, edge) {
      const side = Math.min(edge, Math.floor(el.clientWidth / 4));
      map.fitBounds(line.getBounds(), { padding: [side, 30], maxZoom: 16 });
    },
    destroy() { clearTimeout(tileTimer); map.remove(); delete el.dataset.rasterTheme; }
  };
}

async function loadGoogle(key, events) {
  const params = new URLSearchParams({ key, v: 'weekly', loading: 'async', callback: 'wwNavigatorGoogleReady' });
  let authenticated = true;
  let readyTimer;
  const ready = new Promise((resolve, reject) => {
    window.wwNavigatorGoogleReady = resolve;
    window.gm_authFailure = () => {
      authenticated = false;
      reject(new Error('Google Maps rejected the browser key'));
      events.authFailed();
    };
    readyTimer = setTimeout(() => reject(new Error('Google Maps took too long to start')), 14000);
  });
  try {
    await Promise.all([ready, script('https://maps.googleapis.com/maps/api/js?' + params)]);
  } finally {
    clearTimeout(readyTimer);
  }
  if (!authenticated) throw new Error('Google Maps rejected the browser key');
}

export async function createGoogle(el, key, events) {
  if (!window.google?.maps?.importLibrary) await loadGoogle(key, events);
  const { Map, Polyline, RenderingType } = await google.maps.importLibrary('maps');
  const { Marker } = await google.maps.importLibrary('marker');
  const map = new Map(el, {
    center: { lat: 0, lng: 0 }, zoom: 2, renderingType: RenderingType.VECTOR, colorScheme: 'DARK',
    headingInteractionEnabled: false, tiltInteractionEnabled: false, tilt: 0,
    disableDefaultUI: true, gestureHandling: 'greedy', clickableIcons: false
  });
  const truck = new Marker({ map, title: 'Your truck', zIndex: 2 });
  const destination = new Marker({ map });
  const line = new Polyline({ map, strokeColor: '#66aaff', strokeWeight: 7, strokeOpacity: 1, clickable: false });
  const vector = () => map.getRenderingType() === RenderingType.VECTOR;
  map.addListener('renderingtype_changed', events.capabilities);
  map.addListener('maptypeid_changed', events.capabilities);
  map.addListener('dragstart', events.drag);
  map.addListener('click', event => events.select(point(event.latLng)));
  return {
    name: 'Google Maps', satellite: true, vector,
    rendering: () => [map.getRenderingType(), map.getMapTypeId(), Math.round(map.getHeading() || 0) + '°'].join(' / '),
    zoom: delta => map.setZoom(Math.max(1, Math.min(21, map.getZoom() + delta))),
    center(p, first) { map.setCenter(latLng(p)); if (first) map.setZoom(15); },
    // The Google map fills its container and resizes with it.
    overview(route, edge, onFit) {
      const bounds = new google.maps.LatLngBounds();
      for (const p of route.path) bounds.extend(latLng(p));
      const side = Math.min(edge, Math.floor(el.clientWidth / 4));
      const vertical = Math.min(36, Math.floor(el.clientHeight / 5));
      // Fitting bounds can reset the heading of a vector map.
      google.maps.event.addListenerOnce(map, 'idle', onFit);
      map.fitBounds(bounds, { left: side, right: side, top: vertical, bottom: vertical });
    },
    imagery(satellite) {
      google.maps.event.addListenerOnce(map, 'idle', events.capabilities);
      map.setMapTypeId(satellite ? 'hybrid' : 'roadmap');
    },
    truck(p, headingUp) {
      const heading = Number.isFinite(p.heading) ? p.heading : 0;
      const mapHeading = headingUp ? heading : 0;
      if (vector() && map.getHeading() !== mapHeading) map.setHeading(mapHeading);
      truck.setPosition(latLng(p));
      truck.setIcon({ path: google.maps.SymbolPath.FORWARD_CLOSED_ARROW, rotation: headingUp ? 0 : heading,
        fillColor: '#78baff', fillOpacity: 1, strokeColor: '#fff', strokeWeight: 2, scale: 6 });
    },
    destination(p) {
      destination.setVisible(Boolean(p));
      if (p) { destination.setPosition(latLng(p)); destination.setTitle(p.name); }
    },
    showRoute(route, visible) {
      line.setPath(route ? route.path.map(latLng) : []);
      line.setVisible(Boolean(route && visible));
    },
    routeVisibility: visible => line.setVisible(visible),
    async search(container, onSelect, report, isCurrent) {
      const { PlaceAutocompleteElement } = await google.maps.importLibrary('places');
      if (!isCurrent()) return;
      const widget = new PlaceAutocompleteElement();
      widget.setAttribute('placeholder', 'Search for a place or address');
      widget.setAttribute('aria-label', 'Search for a place or address');
      container.replaceChildren(widget);
      let selection = 0;
      widget.addEventListener('gmp-select', async ({ placePrediction }) => {
        const id = ++selection;
        try {
          const place = placePrediction.toPlace();
          await place.fetchFields({ fields: ['location'] });
          const p = point(place.location);
          if (id !== selection) return;
          if (!p) throw new Error('The place has no map coordinates');
          report('');
          onSelect({ ...p, name: placePrediction.text?.toString() || 'Selected place' });
        } catch {
          if (id === selection) report('Could not locate that place. Try coordinates or choose on the map.');
        }
      });
      widget.addEventListener('gmp-error', () => report('Google search is unavailable. Check Places API settings.'));
    },
    destroy() {
      truck.setMap(null);
      destination.setMap(null);
      line.setMap(null);
      google.maps.event.clearInstanceListeners(map);
      el.replaceChildren();
    }
  };
}
