"""Build a compact game catalog from the Overture freight POI CSV export."""

import argparse
from collections import defaultdict
import csv
import math
from pathlib import Path
import re


KINDS = {
    'freight_and_cargo_service', 'motor_freight_trucking', 'freight_forwarding_agency',
    'warehouse', 'distribution_service', 'railroad_freight', 'b2b_transportation_and_storage_service',
}
TILE_DEGREES = 5


def build(source: Path, output: Path):
    tiles = defaultdict(list)
    known = set()
    with source.open(encoding='utf-8-sig', newline='') as stream:
        for row in csv.DictReader(stream):
            key = row['id'].lower().replace('-', '')
            kind = row['taxonomy_primary'] or row['category']
            name = ' '.join(row['name'].split())
            if kind not in KINDS or not name or not re.fullmatch('[0-9a-f]{32}', key) or key in known:
                continue
            lat, lon = float(row['latitude']), float(row['longitude'])
            if not (-90 <= lat <= 90 and -180 <= lon <= 180):
                continue
            known.add(key)
            # Use the rounding written to the tile when computing its bounds.
            lat, lon = round(lat, 5), round(lon, 5)
            south = min(85, math.floor(lat / TILE_DEGREES) * TILE_DEGREES)
            west = (math.floor(lon / TILE_DEGREES) * TILE_DEGREES + 180) % 360 - 180
            tiles[south, west].append(f'{key}\t{lat:.5f}\t{lon:.5f}\t{name}')

    if not tiles:
        raise ValueError(f'No valid freight businesses in {source}')
    output.parent.mkdir(parents=True, exist_ok=True)
    with output.open('w', encoding='utf-8', newline='\n') as stream:
        stream.write('-- Generated from Overture Maps Places. See freight-catalog/NOTICE.txt.\nreturn {\n')
        for (south, west), rows in sorted(tiles.items()):
            data = '\n'.join(sorted(rows))
            equal = '='
            while f']{equal}]' in data:
                equal += '='
            stream.write(f'  ["{south},{west}"] = [{equal}[\n{data}\n]{equal}],\n')
        stream.write('}\n')
    print(f'Catalog: {len(known):,} freight businesses in {len(tiles)} tiles.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('output', type=Path)
    arguments = parser.parse_args()
    build(arguments.source, arguments.output)
