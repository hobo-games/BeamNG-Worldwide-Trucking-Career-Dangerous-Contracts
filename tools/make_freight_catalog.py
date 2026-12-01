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
INDUSTRIAL = {'industrial_facility_or_service', 'manufacturer'}
FALLBACK = {'building_supply_store', 'hotel', 'place_of_worship', 'buddhist_place_of_worship'}
CATEGORIES = sorted(KINDS | INDUSTRIAL | FALLBACK)
CATEGORY_CODES = {kind: i for i, kind in enumerate(CATEGORIES, 1)}


def records(source: Path, kinds: set[str]):
    with source.open(encoding='utf-8-sig', newline='') as stream:
        for row in csv.DictReader(stream):
            key = row['id'].lower().replace('-', '')
            kind = row['taxonomy_primary'] or row['category']
            if kind not in kinds:
                kind = next((c for c in row.get('matched_categories', '').split(';') if c in kinds), None)
            name = ' '.join(row['name'].split())
            if kind not in kinds or not name or not re.fullmatch('[0-9a-f]{32}', key):
                continue
            lat, lon = float(row['latitude']), float(row['longitude'])
            if -90 <= lat <= 90 and -180 <= lon <= 180:
                yield key, round(lat, 5), round(lon, 5), kind, name


def tile_key(lat, lon):
    south = min(85, math.floor(lat / TILE_DEGREES) * TILE_DEGREES)
    west = (math.floor(lon / TILE_DEGREES) * TILE_DEGREES + 180) % 360 - 180
    return f'{"s" if south < 0 else "n"}{abs(south)}{"w" if west < 0 else "e"}{abs(west)}'


def local_cell(lat, lon):
    return math.floor(lat * 10), math.floor(lon * 10) % 3600


def build(source: Path, output: Path, release: str, commercial: list[Path] | None = None):
    tiles = defaultdict(list)
    known = set()
    counts = defaultdict(int)

    def add(record):
        key, lat, lon, kind, name = record
        if key in known:
            return
        known.add(key)
        counts[kind] += 1
        tiles[tile_key(lat, lon)].append(f'{key}\t{lat:.5f}\t{lon:.5f}\t{CATEGORY_CODES[kind]}\t{name}')

    for record in records(source, KINDS):
        add(record)
    samples = defaultdict(list)
    for csv_file in commercial or []:
        for record in records(csv_file, INDUSTRIAL | FALLBACK):
            key, lat, lon, kind, _ = record
            if key in known:
                continue
            if kind in {'industrial_facility_or_service', 'hotel', 'place_of_worship', 'buddhist_place_of_worship'}:
                add(record)
                continue
            # A small, deterministic sample adds choices without importing whole retail/manufacturing categories.
            bucket = samples[(local_cell(lat, lon), kind)]
            if len(bucket) < 3 or record < bucket[-1]:
                if record not in bucket:
                    bucket.append(record)
                    bucket.sort()
                    del bucket[3:]
    for bucket in samples.values():
        for record in bucket:
            add(record)

    if not tiles:
        raise ValueError(f'No valid freight businesses in {source}')
    if not re.fullmatch(r'\d{4}-\d{2}-\d{2}\.\d+', release):
        raise ValueError('Supply the exact Overture release, for example 2026-10-21.0.')
    output.mkdir(parents=True, exist_ok=True)
    header = '-- Generated from Overture Maps Places. See freight-catalog/NOTICE.txt.\n'
    for old in output.glob('*.lua'):
        if re.fullmatch(r'[ns]\d+[ew]\d+', old.stem) and old.stem not in tiles:
            old.unlink()
    for key, rows in sorted(tiles.items()):
        data = '\n'.join(sorted(rows))
        equal = '='
        while f']{equal}]' in data:
            equal += '='
        (output / f'{key}.lua').write_text(f'{header}return [{equal}[\n{data}\n]{equal}]\n', encoding='utf-8', newline='\n')
    categories = ', '.join(f'"{kind}"' for kind in CATEGORIES)
    entries = ''.join(f'    {key} = {len(rows)},\n' for key, rows in sorted(tiles.items()))
    (output / 'index.lua').write_text(
        f'{header}return {{\n  release = "{release}",\n  count = {len(known)},\n'
        f'  categories = {{ {categories} }},\n  tiles = {{\n{entries}  }},\n}}\n', encoding='utf-8', newline='\n')
    print(f'Catalog: {len(known):,} businesses in {len(tiles)} tiles. {dict(sorted(counts.items()))}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--release', required=True)
    parser.add_argument('--commercial', type=Path, nargs='+')
    arguments = parser.parse_args()
    build(arguments.source, arguments.output, arguments.release, arguments.commercial)
