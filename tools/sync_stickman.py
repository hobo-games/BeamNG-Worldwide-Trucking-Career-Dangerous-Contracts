#!/usr/bin/env python3
"""Copy the reviewed STICKMAN frontend into the normal WW Trucking mod source tree."""
import argparse
from pathlib import Path
from shutil import copyfile

FILES = """
index.html style.css app.js maps.js navigation.js navigation-host.js navigation-worker.js
routing-client.js route-preferences.js telemetry.js valhalla.js voice.js destination.js favicon.svg
assets/stickman-cropped.svg vendor/leaflet/leaflet.js vendor/leaflet/leaflet.css vendor/leaflet/LICENSE
""".split()


def sync(source: Path):
    target = Path(__file__).resolve().parents[1] / "mod" / "earth_freight" / "ui" / "stickman"
    for entry in FILES:
        asset = source / "public" / entry
        destination = target / entry
        destination.parent.mkdir(parents=True, exist_ok=True)
        if entry.startswith("vendor/"):
            copyfile(asset, destination)
        else:
            destination.write_bytes(asset.read_bytes().rstrip(b"\r\n") + b"\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("navigator", type=Path, help="Path to the standalone STICKMAN checkout")
    sync(parser.parse_args().navigator.resolve())
