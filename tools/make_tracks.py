#!/usr/bin/env python3
"""Build the Time Trials tab's tracks (mod/.../earthFreight/timeTrial/tracks.lua) from the routes in
tools/data/time-trials: one exported route from Time Trials for BeamNG.Earth (by logicbox) per file, named after the
track's id (bosch.json is the track 'bosch'). To add a track, make it in that mod, drive it once so it has its route
map, export it with the map, save the JSON here under a short id and run this script. Then add the track to the
server's list too (TRIAL_TRACKS in the server plugin)."""
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / 'tools' / 'data' / 'time-trials'
OUTPUT = ROOT / 'mod' / 'earth_freight' / 'lua' / 'ge' / 'extensions' / 'earthFreight' / 'timeTrial' / 'tracks.lua'

HEADER = '''-- The Time Trials tab's tracks: made with Time Trials for BeamNG.Earth by logicbox (WillTheConker) and exported
-- from it (https://github.com/logicbox/time-trials-for-beamng-earth). Built by tools/make_tracks.py from
-- tools/data/time-trials: edit those files and run it, never this file.
-- Each: id, name, type ('sprint' or 'circuit'), length (m, one lap of a circuit, measured by a run) and checkpoints
-- (the first is the start; a sprint's last is the finish, a circuit finishes back at the start) with lat, lon, alt (m),
-- heading (degrees from north) and width (m across).
'''


def lua_string(text: str) -> str:
    return "'" + text.replace('\\', '\\\\').replace("'", "\\'") + "'"


def number(value: float) -> str:
    text = repr(float(value))
    return text[:-2] if text.endswith('.0') else text


def main() -> None:
    tracks = []
    for path in sorted(SOURCE.glob('*.json')):
        track_id = path.stem
        if not re.fullmatch(r'[a-z0-9_]{1,24}', track_id):
            raise SystemExit(f'{path.name}: name the file after a short id of lowercase letters and digits')
        route = json.loads(path.read_text(encoding='utf-8'))
        trace = route.get('trace')
        if not trace or not trace.get('length'):
            raise SystemExit(f'{path.name}: export the route with its map (drive it once first)')
        if any(c.get('needsAlt') for c in route['checkpoints']):
            raise SystemExit(f'{path.name}: drive through every checkpoint once so each has its height')
        lines = [f"  {{ id = {lua_string(track_id)}, name = {lua_string(route['name'])}, type = {lua_string(route['type'])},",
                 f"    length = {round(trace['length'])}, checkpoints = {{"]
        for c in route['checkpoints']:
            lines.append(f"      {{ lat = {number(c['lat'])}, lon = {number(c['lon'])}, alt = {number(c['alt'])}, "
                         f"heading = {number(c.get('heading', 0))}, width = {number(c.get('width', 8))} }},")
        lines.append('    } },')
        tracks.append('\n'.join(lines))
    OUTPUT.write_text(HEADER + 'return {\n' + '\n'.join(tracks) + '\n}\n', encoding='utf-8')
    print(OUTPUT)


if __name__ == '__main__':
    main()
