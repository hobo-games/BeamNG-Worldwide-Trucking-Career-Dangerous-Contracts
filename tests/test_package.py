"""Validate the distributed layout/assets, not just the development checkout."""
import hashlib
import json
import re
import struct
import subprocess
import sys
import tempfile
import unittest
import zlib
from pathlib import Path
from zipfile import ZipFile

from lupa.luajit21 import LuaRuntime

from tools.package import build

ROOT = Path(__file__).resolve().parents[1]


class PackageTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.output = build(Path(self.temp.name) / 'freight.zip')

    def test_archive_layout_is_standalone_and_excludes_user_data(self):
        with ZipFile(self.output) as archive:
            names = set(archive.namelist())
            for name in ('scripts/earthFreight/modScript.lua', 'lua/ge/extensions/earthFreight/core.lua',
                         'lua/ge/extensions/earthFreight/placesIndex.lua', 'lua/ge/extensions/earthFreight/tiles/s35e150.lua',
                         'lua/ge/extensions/earthFreight/freightCatalogTiles/index.lua',
                         'lua/ge/extensions/earthFreight/freightCatalogTiles/s35e150.lua', 'freight-catalog/NOTICE.txt',
                         'ui/modules/apps/TruckingCareerDC/app.json',
                         'README.md', 'CHANGELOG.md', 'LICENSE', 'docs/DESIGN.md', 'config.example.json'):
                self.assertIn(name, names)
            self.assertFalse(any(n.startswith(('settings/', 'tests/', 'tools/', 'earth_freight/', 'docs/beamng-api/')) for n in names))
            self.assertFalse(any('save-a.json' in n or 'save-b.json' in n or n.endswith('.pyc') for n in names))
            self.assertIsNone(archive.testzip())

    def test_stickman_runtime_is_in_the_mod_archive(self):
        with ZipFile(self.output) as archive:
            names = set(archive.namelist())
            loader = archive.read('lua/ge/extensions/earthFreight/navigationPage.lua').decode()
            served = re.findall(r"'([^']+\.(?:html|css|js|svg))'", loader)
            self.assertGreater(len(served), 15)
            for asset in served:
                self.assertIn('ui/stickman/' + asset, names)
            for entry in (
                'index.html', 'app.js', 'navigation-host.js', 'navigation-worker.js', 'telemetry.js',
                'valhalla.js', 'assets/stickman-cropped.svg', 'vendor/maplibre/maplibre-gl.js',
                'vendor/maplibre/maplibre-gl.css', 'vendor/maplibre/LICENSE.txt', 'vendor/leaflet/LICENSE',
            ):
                self.assertIn('ui/stickman/' + entry, names)
            self.assertFalse(any(n.endswith(('package.json', 'server.js', '.bat')) for n in names if n.startswith('ui/stickman/')))

    def test_stickman_routing_is_on_in_the_release(self):
        with ZipFile(self.output) as archive:
            lua = LuaRuntime()
            modules = ('navigationPage', 'navigationConfig')
            lua.globals().zipModules = lua.table_from({
                'earthFreight/' + name: archive.read('lua/ge/extensions/earthFreight/' + name + '.lua').decode()
                for name in modules
            })
            config = lua.execute('''
              package.path = ''
              table.insert(package.loaders, 2, function(name)
                return assert(loadstring(zipModules[name]))
              end)
              return require('earthFreight/navigationPage').config()
            ''')
            self.assertTrue(config.freeRouting)
            self.assertTrue(config.publicEnabled)
            self.assertIsNone(config.googleKey)
            self.assertEqual(config.endpoint, 'https://valhalla1.openstreetmap.de/route')
            self.assertEqual(config.clientId, 'ww-trucking-stickman')

    def test_manifest_configuration_and_app_assets_are_consistent(self):
        prefix = 'ui/modules/apps/TruckingCareerDC/'
        with ZipFile(self.output) as archive:
            manifest = json.loads(archive.read(prefix + 'app.json'))
            config = json.loads(archive.read('config.example.json'))
            self.assertEqual(manifest['appName'], 'TruckingCareerDC')
            # The name players pick in the HUD Apps menu, the one every set of steps uses.
            self.assertEqual(manifest['name'], 'Worldwide Trucking HUD')
            core = archive.read('lua/ge/extensions/earthFreight/core.lua').decode('utf-8')
            self.assertIn("M.HUD_APP_NAME = 'Worldwide Trucking HUD'", core)
            self.assertIn("M.HUD_APP = '" + manifest['appName'] + "'", core)
            # Add the HUD puts it where + Add to layout does: app.json's css.
            css = manifest['css']
            self.assertIn("M.HUD_PLACEMENT = { top = '%s', left = '%s', width = '%s', height = '%s' }"
                          % (css['top'], css['left'], css['width'], css['height']), core)
            self.assertEqual(manifest['directive'], 'earthFreightHud')
            self.assertIn('earth-freight-hud', manifest['domElement'])
            self.assertEqual(config['base'], {'latitude': -33.75, 'longitude': 150.7})
            self.assertIn(b'/ui/modules/apps/TruckingCareerDC/app.html', archive.read(prefix + 'app.js'))
            self.assertIn(b'earthFreight_core', archive.read('scripts/earthFreight/modScript.lua'))

    def test_starter_car_config_is_packaged(self):
        prefix = 'vehicles/burnside/'
        with ZipFile(self.output) as archive:
            config = json.loads(archive.read(prefix + 'earth_freight_starter.pc'))
            info = json.loads(archive.read(prefix + 'info_earth_freight_starter.json'))
            thumbnail = archive.read(prefix + 'earth_freight_starter.jpg')
            workshop = archive.read('lua/ge/extensions/earthFreight/workshop.lua')
        self.assertEqual(config['model'], 'burnside')
        self.assertIsInstance(config['parts'], dict)
        self.assertEqual(info['Configuration'], 'Rusty')
        self.assertEqual(thumbnail[:3], b'\xff\xd8\xff')
        self.assertIn(b"'" + (prefix + 'earth_freight_starter.pc').encode() + b"'", workshop)

    def test_race_car_configs_are_packaged(self):
        prefix = 'vehicles/etki/'
        with ZipFile(self.output) as archive:
            trials = archive.read('lua/ge/extensions/earthFreight/trials.lua').decode()
            configs = {}
            for key in ('earth_freight_racecar_road', 'earth_freight_racecar_rally'):
                self.assertIn("'" + prefix + key + ".pc'", trials)
                configs[key] = json.loads(archive.read(prefix + key + '.pc'))
                info = json.loads(archive.read(prefix + 'info_' + key + '.json'))
                self.assertEqual(configs[key]['model'], 'etki')
                self.assertGreater(info['Value'], 0)
                self.assertEqual(archive.read(prefix + key + '.jpg')[:3], b'\xff\xd8\xff')
        road, rally = configs['earth_freight_racecar_road']['parts'], configs['earth_freight_racecar_rally']['parts']
        self.assertIn('sport', road['tire_F_15x7']); self.assertIn('rally', rally['tire_F_15x7'])
        # The same engine in both kits.
        self.assertEqual(road['etki_engine'], rally['etki_engine'])

    def test_trailers_for_sale_are_packaged(self):
        with ZipFile(self.output) as archive:
            trailers = archive.read('lua/ge/extensions/earthFreight/trailers.lua').decode()
            ours = re.findall(r"id = '([a-z_]+)/(earth_freight_[a-z0-9_]+)'", trailers)
            self.assertEqual(len(ours), 13)
            for model, key in ours:
                prefix = 'vehicles/' + model + '/'
                config = json.loads(archive.read(prefix + key + '.pc'))
                info = json.loads(archive.read(prefix + 'info_' + key + '.json'))
                thumbnail = archive.read(prefix + key + '.jpg')
                self.assertEqual(config['model'], model)
                self.assertIsInstance(config['parts'], dict)
                self.assertTrue(info['Configuration'])
                self.assertGreater(info['Value'], 0)
                self.assertEqual(thumbnail[:3], b'\xff\xd8\xff')
                # A tank setup fits tanks, a box setup leaves the game's own boxes in.
                tanks = [part for part in config['parts'].values() if 'cargo_load_tank' in part]
                self.assertEqual(bool(tanks), 'Tanks' in info['Configuration'] or 'Fluid' in info['Configuration'], key)

    def test_png_is_complete_with_valid_checksums(self):
        with ZipFile(self.output) as archive:
            data = archive.read('ui/modules/apps/TruckingCareerDC/app.png')
        self.assertEqual(data[:8], b'\x89PNG\r\n\x1a\n')
        offset, ended = 8, False
        while offset < len(data):
            size, = struct.unpack('>I', data[offset:offset + 4])
            kind = data[offset + 4:offset + 8]
            body = data[offset + 8:offset + 8 + size]
            checksum, = struct.unpack('>I', data[offset + 8 + size:offset + 12 + size])
            self.assertEqual(checksum, zlib.crc32(kind + body))
            if kind == b'IEND':
                ended = True
            offset += 12 + size
        self.assertTrue(ended)
        self.assertEqual(offset, len(data))

    def test_packaged_lua_loads_on_its_own(self):
        prefix = 'lua/ge/extensions/'
        with ZipFile(self.output) as archive:
            sources = {name[len(prefix):-4]: archive.read(name).decode('utf-8')
                       for name in archive.namelist() if name.startswith(prefix) and name.endswith('.lua')}
        lua = LuaRuntime()
        lua.globals().zipModules = lua.table_from(sources)
        lua.execute('''
          package.path = '' -- Do not allow fallback to the development checkout.
          table.insert(package.loaders, 2, function(name)
            local code = zipModules[name]
            if not code then return '\\nmodule absent from ZIP: ' .. name end
            return assert(loadstring(code, '@ZIP/' .. name .. '.lua'))
          end)
          packagedDefaults = require('earthFreight/config').load({
            exists = function() return false end,
            read = function() error('missing configuration must not be read') end,
          })
          packagedCore = require('earthFreight/core')
          packagedPlaces = #require('earthFreight/places').list
          local catalog = assert(require('earthFreight/freightCatalog').new())
          assert(catalog:cacheStats().tiles == 0)
          assert(#catalog:within({latitude = -33.75, longitude = 150.7}, 0, 300, 6) > 0)
          assert(catalog:cacheStats().tiles > 0)
        ''')
        g = lua.globals()
        self.assertIsNone(g.packagedDefaults['base'])
        self.assertEqual(g.packagedDefaults['resumeRadiusMetres'], 50)
        self.assertTrue(g.packagedDefaults['autoGps'])
        self.assertGreater(g.packagedPlaces, 30)

    def test_package_is_reproducible(self):
        second = build(Path(self.temp.name) / 'second.zip')
        self.assertEqual(hashlib.sha256(self.output.read_bytes()).digest(),
                         hashlib.sha256(second.read_bytes()).digest())

    def test_build_number_is_stamped_into_the_download(self):
        mod = build(Path(self.temp.name) / 'numbered.zip', 160)
        with ZipFile(mod) as archive:
            self.assertEqual(archive.read('lua/ge/extensions/earthFreight/build.lua'), b'return 160\n')
        with ZipFile(self.output) as archive:
            self.assertNotIn('lua/ge/extensions/earthFreight/build.lua', archive.namelist(), 'no number, no build file')

    def test_place_list_matches_its_generator(self):
        result = subprocess.run([sys.executable, str(ROOT / 'tools' / 'make_places.py'), '--check'],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == '__main__':
    unittest.main()
