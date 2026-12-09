import assert from 'node:assert/strict'
import { copyFileSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'
import vm from 'node:vm'
import test from 'node:test'

const source = new URL('../mod/earth_freight/ui/stickman/', import.meta.url)
const hub = new URL('../mod/earth_freight/lua/ge/extensions/earthFreight/hubPage.lua', import.meta.url)
const dedicated = '/navigation/'
const hubPath = '/window/stickman_gps'

function stickmanModules(t) {
  const folder = mkdtempSync(join(process.cwd(), '.stickman-test-'))
  t.after(() => rmSync(folder, { recursive: true, force: true }))
  for (const name of ['navigation-worker', 'navigation-host', 'routing-client', 'navigation', 'destination',
    'telemetry', 'valhalla', 'route-preferences']) {
    copyFileSync(new URL(name + '.js', source), join(folder, name + '.js'))
  }
  writeFileSync(join(folder, 'package.json'), JSON.stringify({ type: 'module' }))
  return name => import(pathToFileURL(join(folder, name + '.js')))
}

test('the hub keeps Radio playing, switches STICKMAN on HUD request and links to the full map', async () => {
  const element = () => ({
    children: [], contentWindow: {}, appendChild(child) { this.children.push(child) },
    setAttribute() {}, addEventListener() {}
  })
  const nodes = new Map()
  const document = { createElement: element, createTextNode: textContent => ({ textContent }), getElementById(id) {
    if (!nodes.has(id)) nodes.set(id, element())
    return nodes.get(id)
  } }
  const location = { pathname: '/window/radio', search: '' }
  const history = { replaceState(_state, _title, path) {
    const url = new URL(path, 'http://127.0.0.1:47170')
    location.pathname = url.pathname
    location.search = url.search
  } }
  let info = { ok: true, n: 0, radio: 'Test station', tracks: true }
  let refresh
  const script = readFileSync(hub, 'utf8').match(/<script>([\s\S]*)<\/script>/)[1]
  function mount() {
    vm.runInNewContext(script, { document, location, history, URLSearchParams,
      fetch: async () => Response.json(info), setInterval(fn) { refresh = fn }, setTimeout() {}, clearTimeout() {} })
  }
  mount()
  const flush = () => new Promise(resolve => setImmediate(resolve))
  await flush()
  const radio = nodes.get('main').children[0]
  assert.equal(radio.src, '/radio?in=window')
  info = { ...info, n: 1, show: 'stickman_gps' }
  refresh()
  await flush()
  const stickman = nodes.get('main').children[1]
  assert.equal(stickman.title, 'Stickman GPS')
  assert.equal(stickman.src, dedicated + '?in=window')
  assert.equal(nodes.get('alone').href, dedicated)
  assert.equal(nodes.get('alone').textContent, 'Open expanded map')
  assert.equal(location.pathname + location.search, hubPath)
  assert.equal(radio.className, 'away')
  assert.equal(radio.contentWindow.wwtPaused, undefined)
  assert.equal(stickman.contentWindow.wwtPaused, false)
  const tab = nodes.get('tabs').children.find(button => button.children[0].textContent === 'Base map')
  tab.onclick()
  assert.equal(stickman.contentWindow.wwtPaused, true)
  assert.equal(nodes.get('main').children[2].src, '/bases?in=window')
  for (const [pathname, search] of [[hubPath, ''], ['/window', '?tab=stickman_gps']]) {
    location.pathname = pathname
    location.search = search
    nodes.clear()
    mount()
    assert.equal(location.pathname + location.search, hubPath)
    assert.equal(nodes.get('main').children[0].src, dedicated + '?in=window')
  }
})

test('a single worker routes different starting fixes for the same delivery and shares geometry with a new window', async t => {
  const loadModule = stickmanModules(t)
  const { RouteTracker, prepareRoute } = await loadModule('navigation')
  const originalFetch = globalThis.fetch
  const originalSetTimeout = globalThis.setTimeout
  t.after(() => { globalThis.fetch = originalFetch; globalThis.setTimeout = originalSetTimeout; delete globalThis.self })
  globalThis.setTimeout = (fn, delay, ...args) => originalSetTimeout(fn, delay, ...args).unref()
  let calls = 0
  const from = { latitude: 0, longitude: 0 }
  const to = { latitude: 0, longitude: 0.02 }
  const request = async (url, options) => {
    if (url === '/navigation/config') return Response.json({ freeRouting: true, endpoint: 'https://test.invalid/route', clientId: 'fixture' })
    if (url.endsWith('/position')) return Response.json({ ...from, ok: true, heading: 90, speed: 12 })
    if (url.endsWith('/navigation/job')) return Response.json({ ok: true, job: { dropoff: to, activeLeg: 'dropoff' } })
    assert.equal(url, 'https://test.invalid/route')
    assert.equal(options.headers['X-Client-Id'], 'fixture')
    assert.deepEqual(JSON.parse(options.body).costing_options, { truck: { height: 4, weight: 18 } })
    assert.equal(JSON.parse(options.body).costing, 'truck')
    calls++
    return Response.json({ trip: { units: 'kilometers', summary: { time: 120, length: 2.22 },
      legs: [{ shape: '???_af@', maneuvers: [{ type: 1, begin_shape_index: 0, end_shape_index: 1, instruction: 'Head east' }] }] } })
  }
  globalThis.fetch = request
  globalThis.self = { location: { origin: 'http://127.0.0.1:47170' }, fetch: request }
  await loadModule('navigation-worker')
  function windowPort() {
    const port = {}
    self.onconnect({ ports: [port] })
    return async (type, input) => new Promise((resolve, reject) => {
      port.postMessage = ({ result }) => resolve(result)
      port.onmessage({ data: { id: 1, type, input } }).catch(reject)
    })
  }
  const hubWindow = windowPort()
  const popout = windowPort()
  const input = { routeKey: 'delivery', from, to, reason: 'destination',
    preferences: { routeType: 'fastest', profile: 'truck', truck: { height: 4, weight: 18 }, avoidTolls: false, avoidHighways: false } }
  const [a, b] = await Promise.all([hubWindow('route', input),
    popout('route', { ...input, from: { latitude: 0, longitude: 0.0001 } })])
  assert.equal(a.status, 200, JSON.stringify(a))
  assert.deepEqual(a, b)
  assert.equal(calls, 1)
  const refreshed = windowPort()
  await refreshed('telemetry', { key: input.routeKey })
  await new Promise(resolve => originalSetTimeout(resolve, 25))
  const snapshot = await refreshed('telemetry', { key: input.routeKey })
  assert.equal(snapshot.position.fix.speed, 12)
  assert.equal(snapshot.jobs.job.confirmed, 'dropoff')
  assert.deepEqual(snapshot.sharedRoute, a.body.sharedRoute)
  assert.equal((await refreshed('telemetry', { key: input.routeKey, number: snapshot.sharedRoute.number })).sharedRoute, undefined)
  assert.equal((await refreshed('telemetry', { key: 'other-delivery' })).sharedRoute, undefined)
  const midway = { latitude: 0, longitude: 0.01, heading: 90 }
  const tracker = new RouteTracker(prepareRoute(snapshot.sharedRoute.route), 0, midway)
  assert.ok(tracker.update(midway, Date.now()).remaining < 1200)
  assert.equal(calls, 1)
})

test('the packaged view provides a compact pop-out and both map appearances', () => {
  const index = readFileSync(new URL('index.html', source), 'utf8')
  const app = readFileSync(new URL('app.js', source), 'utf8')
  const maps = readFileSync(new URL('maps.js', source), 'utf8')
  assert.match(index, /id="popout"[^>]+href="\/navigation\/"/)
  assert.match(app, /window\.open\(popout\.href, '_blank', 'popup,noopener,/)
  assert.match(index, /id="map-appearance"[\s\S]*?value="light"[\s\S]*?value="dark"/)
  assert.match(app, /theme: 'light'/)
  assert.match(app, /saveNavigationPreference\('theme'/)
  assert.match(maps, /theme === 'dark' \? 'dark' : 'liberty'/)
})

test('both map engines load the truck arrow relative to the module, including from the dedicated window', () => {
  const maps = readFileSync(new URL('maps.js', source), 'utf8')
  assert.match(maps, /truckArrowUrl = new URL\('\.\/favicon\.svg', import\.meta\.url\)\.href/)
  assert.match(maps, /element\.src = truckArrowUrl/)
  assert.match(maps, /html:.*truckArrowUrl/)
  assert.doesNotMatch(maps, /src="\.\/favicon\.svg"/)
})

test('when Valhalla fails, the game GPS route to the same place becomes the backup route', async t => {
  const original = globalThis.fetch
  t.after(() => { globalThis.fetch = original })
  const { earthBackupRoute } = await stickmanModules(t)('navigation-host')
  const target = { latitude: -33.8, longitude: 151.2 }
  const points = [[-33.79, 151.19], [-33.795, 151.195], [-33.8, 151.2]].map(([latitude, longitude]) => ({ latitude, longitude }))
  let earth = { ok: true, version: 3, target, points, distanceMeters: 1400, durationSeconds: 120 }
  globalThis.fetch = async url => {
    assert.equal(url, '/navigation/earth-route')
    return Response.json(earth)
  }
  const route = await earthBackupRoute(target)
  assert.equal(route.backup, true)
  assert.equal(route.path.length, 3)
  assert.equal(route.distanceMeters, 1400)
  assert.equal(route.cues.at(-1).maneuver, 'ARRIVE')
  assert.equal(await earthBackupRoute({ latitude: -34, longitude: 151 }), null, 'Earth is routing somewhere else')
  earth = { ok: false, reason: 'no_route' }
  assert.equal(await earthBackupRoute(target), null, 'Earth has no route')
})

test('Valhalla accepts the minute-by-minute retry made while the backup route is showing', async t => {
  const loadModule = stickmanModules(t)
  const { ValhallaRoutes } = await loadModule('valhalla')
  const { defaultRoutePreferences } = await loadModule('route-preferences')
  let asked = 0
  const routes = new ValhallaRoutes({ endpoint: 'https://test.invalid/route', clientId: 'fixture', browser: true,
    request: async () => { asked++; return new Response('busy', { status: 503 }) } })
  const result = await routes.calculate({ from: { latitude: -33.79, longitude: 151.19 }, to: { latitude: -33.8, longitude: 151.2 },
    preferences: defaultRoutePreferences, reason: 'backup-retry' })
  assert.notEqual(result.body?.error?.code, 'invalid-request')
  assert.equal(asked, 1, 'the retry reaches Valhalla')
})
