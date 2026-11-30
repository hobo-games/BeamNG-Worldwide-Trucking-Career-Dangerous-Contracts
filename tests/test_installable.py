"""Filesystem/JSON and exported game-hook tests. BeamNG engine APIs are stubs."""
import json
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

from lupa.luajit21 import LuaRuntime

ROOT = Path(__file__).resolve().parents[1]
MOD = ROOT / 'mod' / 'earth_freight'
SETTINGS = '/settings/earthFreight/'


class InstalledHooksTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.user = Path(self.temp.name)
        self.lua = LuaRuntime(unpack_returned_tuples=True)
        g = self.lua.globals()
        g.sourceRoot, g.testsRoot = str(MOD / 'lua' / 'ge' / 'extensions'), str(ROOT / 'tests')
        g.pyRead, g.pyWrite = self.read_json, self.write_json
        g.pyExists = lambda p: self.path(p).is_file()
        g.pyDirExists = lambda p: self.path(p).is_dir()
        g.pyMkdir = lambda p: self.path(p).mkdir(parents=True, exist_ok=True)
        g.bootScript = str(MOD / 'scripts' / 'earthFreight' / 'modScript.lua')
        self.lua.execute('''
          package.path = sourceRoot .. '/?.lua;' .. testsRoot .. '/?.lua;' .. package.path
          local F = require('fixtures')
          fakeEarth = F.adapter()
          package.loaded['earthFreight/earthAdapter'] = { new = function() return fakeEarth end }
          FS = {
            fileExists = function(_, p) return pyExists(p) end,
            directoryExists = function(_, p) return pyDirExists(p) end,
            directoryCreate = function(_, p) pyMkdir(p); return true end,
          }
          jsonReadFile = function(p) return pyRead(p) end
          jsonWriteFile = function(p, data) return pyWrite(p, data) end
          log = function() end
          notifications = 0
          guihooks = { trigger = function() notifications = notifications + 1 end }
          setExtensionUnloadMode = function(name, mode) registeredName, registeredMode = name, mode end
          getPlayerVehicle = function() return nil end
          dofile(bootScript)
          earthFreight_core = require('earthFreight/core')
        ''')
        self.core = g.earthFreight_core
        self.partial_write = False

    def path(self, virtual):
        self.assertTrue(virtual.startswith(SETTINGS))
        result = (self.user / virtual.lstrip('/')).resolve()
        self.assertTrue(result.is_relative_to(self.user))
        return result

    def to_lua(self, value):
        if isinstance(value, dict):
            return self.lua.table_from({k: self.to_lua(v) for k, v in value.items()})
        return value

    def from_lua(self, value):
        if hasattr(value, 'items'):
            return {k: self.from_lua(v) for k, v in value.items()}
        return value

    def read_json(self, path):
        file = self.path(path)
        if not file.exists():
            return None
        return self.to_lua(json.loads(file.read_text()))

    def write_json(self, path, value):
        if self.partial_write:
            self.path(path).write_text('{"schemaVersion":')
            return False
        self.path(path).write_text(json.dumps(self.from_lua(value), allow_nan=False))
        return None  # Exercise the engine's potentially nil success return plus read-back verification.

    def arrive(self):
        self.core.onPreRender(0.1)
        state = self.core.getState()
        self.assertEqual(state['state'], 'READY')
        # A new game starts wherever the player presses Start here.
        if state['mode'] == 'start' and not state['arrived']:
            self.assertTrue(self.core.startHere())
            self.core.onPreRender(0.1)

    def test_loader_starts_where_the_player_chooses_without_configuration_or_writes(self):
        self.assertEqual(self.lua.globals().registeredName, 'earthFreight_core')
        self.assertEqual(self.lua.globals().registeredMode, 'manual')
        self.core.onExtensionLoaded()
        state = self.core.getState()
        self.assertEqual(state['state'], 'EARTH_UNAVAILABLE')
        self.assertIsNone(state['base'])
        self.assertFalse(self.core.save())
        self.core.onPreRender(0.1)
        state = self.core.getState()
        self.assertEqual(state['stateLabel'], 'CHOOSE WHERE YOU START')
        self.assertIsNone(state['resume'])
        self.assertTrue(state['startHereAllowed'])
        self.arrive()
        state = self.core.getState()
        self.assertTrue(state['arrived'])
        self.assertEqual(state['here']['name'], 'Penrith')
        self.assertEqual(state['base']['latitude'], -33.75)
        self.assertFalse(list(self.user.rglob('save-*.json')))

    def test_every_hud_button_reaches_the_game(self):
        # Each command the HUD sends must exist in the game, and take what the HUD passes it.
        app = (MOD / 'ui' / 'modules' / 'apps' / 'TruckingCareerDC' / 'app.js').read_text()
        lua = (MOD / 'lua' / 'ge' / 'extensions' / 'earthFreight' / 'core.lua').read_text()
        calls = re.findall(r"""core\((['"])([A-Za-z_]+)\((.?)""", app)
        self.assertGreater(len(calls), 20)
        for _, name, first in calls:
            self.assertEqual(self.lua.eval('type')(self.core[name]), 'function', name)
            if first and first != ')':
                params = re.search(r'^function M\.' + name + r'\(([^)]*)\)', lua, re.M)
                self.assertTrue(params and params.group(1).strip(), name + ' drops what the HUD sends it')

    def test_save_restart_and_a_delivery_load_survive_on_disk(self):
        self.core.onExtensionLoaded()
        self.arrive()
        self.core.onPreRender(0.6)
        self.core.onPreRender(0.6)
        state = self.core.getState()
        job = next(j for j in state['town']['jobs'].values() if j['allowed'])
        self.assertTrue(self.core.takeJob(job['id']))
        self.assertFalse(self.core.takeJob("food') os.exit() --"), 'odd ids refused')
        self.assertFalse(self.core.takeJob(job['id'], 50), 'one job at a time, whatever the share')
        self.assertTrue(self.core.save())
        saved = max((json.loads(p.read_text()) for p in self.user.rglob('save-*.json')),
                    key=lambda snapshot: snapshot['generation'])
        self.assertEqual(saved['load']['good'], job['goodId'])
        self.assertEqual(saved['load']['to'], job['toId'])
        self.assertEqual(saved['load']['pay'], job['pay'])
        self.core.onExtensionUnloaded()
        self.core.onExtensionLoaded()
        self.arrive()
        for _ in range(12):
            self.core.onPreRender(0.5)
        state = self.core.getState()
        self.assertEqual(state['mode'], 'resume')
        self.assertTrue(state['arrived'])
        self.assertEqual(state['load']['goodId'], job['goodId'])
        self.assertIsNone(state['fuelRuns'], 'a resumed load suppresses dedicated fuel offers')
        self.assertIsNone(state['town']['pickup'], 'a resumed load suppresses the town pickup')
        self.assertTrue(self.core.gpsToDelivery())
        self.assertEqual(self.lua.eval('fakeEarth.gps[#fakeEarth.gps].name'), state['load']['to'])
        self.lua.execute("""
          local places = require('earthFreight/places')
          require('fixtures').drive({ tick = function(_, dt) earthFreight_core.onPreRender(dt) end },
            fakeEarth, places.get(...))
        """, job['toId'])
        self.assertTrue(self.core.deliverJob(), self.core.getState()['tradeFeedback'])
        state = self.core.getState()
        self.assertIsNone(state['load'])
        self.assertIsNotNone(state['fuelRuns'], 'native fuel discovery resumes after delivery')
        self.assertIsNotNone(state['town']['pickup'], 'native town pickup returns after delivery')
        next_job = next(j for j in state['town']['jobs'].values() if j['allowed'])
        self.assertTrue(self.core.takeJob(next_job['id']))
        self.assertFalse(self.core.abandonJob(), 'confirmation preserves the load')
        self.assertIsNotNone(self.core.getState()['load'])
        self.assertTrue(self.core.abandonJob())
        state = self.core.getState()
        self.assertIsNone(state['load'])
        self.assertIsNotNone(state['fuelRuns'], 'native fuel discovery resumes after abandonment')
        self.assertIsNotNone(state['town']['pickup'], 'native town pickup returns after abandonment')

    def take_business_job_through_hud(self, on_foot):
        self.lua.globals().walkToAccept = on_foot
        self.lua.execute(r"""
          local F = require('fixtures')
          local loc = require('earthFreight/location')
          local function row(id, p, label)
            return string.format('%s\t%.8f\t%.8f\t1\t%s\n', id, p.latitude, p.longitude, label)
          end
          origin = loc.destination(F.PENRITH, 90, 21)
          neighbour = loc.destination(origin, 90, 30)
          local destination = loc.destination(origin, 0, 1700)
          originId, neighbourId = string.rep('a', 32), string.rep('b', 32)
          local catalog = F.freightCatalog({ s35e150 = row(originId, origin, 'Click Freight')
            .. row(neighbourId, neighbour, 'Next Door Freight')
            .. row(string.rep('c', 32), destination, 'Destination Freight') })
          require('earthFreight/freightCatalog').new = function() return catalog end
          fakeGarage = F.garage()
          fakeGarage.fitted.box = 'pickup_cargo_load_box_m'
          require('earthFreight/garage').new = function() return fakeGarage end
          local scene = require('earthFreight/freightEntrance')
          scene.signSite = nil
          function scene.resolve(_, stop)
            return { pos = { x = stop.id == originId and 0 or 2.8, y = 0, z = 0 } }
          end
          function scene.spawn() return { delete = function() end } end
          live = { x = 0, y = 0, z = 0 }
          function fakeEarth:entrancePose() return live end
          function fakeEarth:entranceFrame() return 0, 0, live end
          function fakeEarth:watchEntranceFrame() return function() end end
          function fakeEarth:freightFootprints(_, done) done({ complete = true, buildings = {{}} }); return true end
          function fakeEarth:setRoute() return true end
          function fakeEarth:gpsRouteLength() return measuredRoad, 'planning' end
        """)
        self.core.onExtensionLoaded()
        self.arrive()
        for _ in range(25):
            self.core.onPreRender(0.1)
        self.assertTrue(self.core.save())
        self.core.onExtensionUnloaded()
        self.core.onExtensionLoaded()
        self.arrive()
        for _ in range(25):
            self.core.onPreRender(0.1)
        if on_foot:
            self.lua.execute('fakeGarage.walking = true; live.x = 1')
            self.core.onPreRender(0.1)
        state = self.core.getState()
        origin = self.lua.globals().originId
        self.assertEqual(state['town']['id'], origin)
        self.assertTrue(state['town']['pickup']['inZone'])
        self.assertEqual(state['town']['pickup']['distanceMetres'], 1 if on_foot else 21)
        self.assertTrue(any(job['fluid'] and not job['allowed'] for job in state['town']['jobs'].values()))
        self.assertEqual(state['onFoot'], on_foot)
        row = next(job for job in state['town']['jobs'].values() if job['allowed'])
        payload = {k: self.from_lua(state[k]) for k in ('state', 'arrived', 'onFoot', 'stopped')}
        if on_foot:
            payload['insurance'] = {'allowed': False, 'pending': False}
        payload['town'] = self.from_lua(state['town'])
        payload['town']['jobs'] = [self.from_lua(job) for job in state['town']['jobs'].values()]
        # The template's actual click bindings run against the real app and produce GE Lua.
        script = r"""
          import { app, html } from './tests/hud_fixture.mjs'
          import { readFileSync } from 'node:fs'
          import vm from 'node:vm'
          const state = JSON.parse(readFileSync(0, 'utf8'))
          const a = app(undefined, [{ querySelector: s => s === '.ef-board' ? { parentNode: null } : null }])
          a.state(state)
          const row = state.town.jobs.find(job => job.allowed)
          const click = (area, pattern, env) => {
            const button = area.match(pattern)?.[0]
            if (!button) throw Error('missing click binding')
            const run = binding => vm.runInNewContext(button.match(binding)[1], { ...a.scope, ...env })
            if (button.includes('ng-if=') && !run(/ng-if="([^"]+)"/)) throw Error('hidden')
            if (button.includes('ng-disabled=') && run(/ng-disabled="([^"]+)"/)) throw Error('disabled')
            run(/ng-click="([^"]+)"/)
          }
          const board = html.slice(html.indexOf('class="ef-jobsboard"'), html.indexOf("tab === 'garage'"))
          if (!a.scope.boardButton(state) || !a.scope.desk.open || a.scope.tab !== 'town' ||
              a.scope.boardName(state) !== state.town.name) throw Error(JSON.stringify({
                problem: state.town.takeProblem, open: a.scope.desk.open, tab: a.scope.tab, pickup: state.town.pickup
              }))
          click(board, /<button[^>]*ng-click="takeJob\(j\)"[^>]*>/, { j: row })
          process.stdout.write(JSON.stringify(a.commands.filter(s => /\.(takeJob|freightBoardOpened)\(/.test(s))))
        """
        run = subprocess.run(['node', '--input-type=module', '-e', script], cwd=ROOT,
                             input=json.dumps(payload), capture_output=True, text=True)
        self.assertEqual(run.returncode, 0, run.stderr)
        *opened, take = json.loads(run.stdout)
        self.assertEqual(len(opened), 1)
        self.assertIn(origin, opened[0])
        self.lua.execute(opened[0])
        # The HUD gets a new terminal before the old click reaches Lua. Both stops are in range.
        self.lua.execute('if walkToAccept then live.x = 2.8 else fakeEarth.pose = neighbour end')
        for _ in range(15):
            self.core.onPreRender(0.1)
        self.assertEqual(self.core.getState()['town']['id'], self.lua.globals().neighbourId)
        self.lua.execute(take)
        self.assertIn('Checking the road distance', self.core.getState()['tradeFeedback'])
        self.lua.execute('measuredRoad = 3900')
        for _ in range(15):
            self.core.onPreRender(0.1)
        state = self.core.getState()
        self.assertEqual(state['load']['from'], 'Click Freight')
        self.assertEqual(state['load']['goodId'], row['goodId'])
        self.assertGreaterEqual(state['load']['pay'], row['pay'])

    def test_hud_accepts_the_clicked_business_from_the_cab(self):
        self.take_business_job_through_hud(False)

    def test_hud_accepts_the_clicked_business_from_the_door(self):
        self.take_business_job_through_hud(True)

    def test_an_error_pauses_and_logs_where_it_happened(self):
        self.lua.execute('''
          logged = {}
          log = function(level, tag, message) if level == 'E' then logged[#logged + 1] = message end end
        ''')
        self.core.onExtensionLoaded()
        self.arrive()
        self.lua.execute('function fakeEarth:sample() local broken = nil; return broken.latitude end')
        self.assertFalse(self.core.onPreRender(0.1))
        state = self.core.getState()
        self.assertEqual(state['state'], 'ERROR')
        self.assertIn('search it for internal_error', state['sessionStatus'])
        logged = [m for m in self.lua.globals().logged.values() if m.startswith('internal_error: ')]
        self.assertEqual(len(logged), 1)
        self.assertIn("attempt to index local 'broken'", logged[0])
        self.assertIn("in function 'tick'", logged[0], 'the log shows how the failing line was reached')

    def test_fuel_answers_reach_the_controller(self):
        self.core.onExtensionLoaded()
        self.arrive()
        self.core.fuelReading(1, 20.5, 50)
        self.core.onPreRender(0.1)
        self.assertEqual(self.core.getState()['fuel']['litres'], 20.5)

    def test_partial_disk_write_recovers_previous_generation(self):
        self.core.onExtensionLoaded()
        self.arrive()
        self.assertTrue(self.core.save())
        original = self.path(SETTINGS + 'save-a.json').read_bytes()
        self.partial_write = True
        self.assertFalse(self.core.save())
        self.assertIn('try again', self.core.getState()['saveFeedback'])
        self.assertEqual(original, self.path(SETTINGS + 'save-a.json').read_bytes())
        self.core.onExtensionUnloaded()
        self.core.onExtensionLoaded()
        self.assertEqual(self.core.getState()['mode'], 'resume')

    def test_mission_end_locks_saving_without_implicit_writes(self):
        self.core.onExtensionLoaded()
        self.arrive()
        self.core.uiMounted(True)
        self.core.onPreRender(0.1)
        self.assertGreater(self.lua.globals().notifications, 0)
        self.core.onClientEndMission()
        self.assertEqual(self.core.getState()['state'], 'EARTH_UNAVAILABLE')
        self.assertFalse(self.core.save())
        self.assertFalse(list(self.user.rglob('save-*.json')))


if __name__ == '__main__':
    unittest.main()
