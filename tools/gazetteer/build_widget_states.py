#!/usr/bin/env python3
"""Build the compact country and admin-1 geometry bundled with the widget extension.

The app's source-of-truth states file is intentionally detailed for interactive MapKit
zooming. A widget is much smaller and has a tighter memory budget, so it uses the same validated
region codes with a coarser coastline. Run this after rebuilding states-10m.geojson.
"""

import json
import hashlib
import os

from build_states import simplify_geometry


HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
STATE_SOURCE = os.path.join(
    ROOT, "Mapsake", "Mapsake", "Resources", "states-10m.geojson"
)
STATE_OUTPUT = os.path.join(
    ROOT, "Mapsake", "MapsakeWidgetsExtension", "states-widget.geojson"
)
COUNTRY_SOURCE = os.path.join(
    ROOT, "Mapsake", "Mapsake", "Resources", "countries-10m.geojson"
)
COUNTRY_OUTPUT = os.path.join(
    ROOT, "Mapsake", "MapsakeWidgetsExtension", "countries-widget.geojson"
)
MANIFEST_OUTPUT = os.path.join(
    ROOT, "Mapsake", "MapsakeBenchTests", "Fixtures", "widget-geometry-manifest.json"
)

# Roughly 11 km at the equator. At widget size this is below one pixel while keeping the extension
# comfortably below its memory and bundle-size budgets.
SIMPLIFY_TOLERANCE = 0.10


def main():
    with open(STATE_SOURCE, encoding="utf-8") as source_file:
        source = json.load(source_file)

    state_features = []
    for feature in source.get("features", []):
        code = feature.get("properties", {}).get("code")
        geometry = feature.get("geometry")
        if not code or not geometry:
            continue
        state_features.append({
            "type": "Feature",
            "properties": {"code": code},
            "geometry": simplify_geometry(geometry, SIMPLIFY_TOLERANCE),
        })

    result = {"type": "FeatureCollection", "features": state_features}
    with open(STATE_OUTPUT, "w", encoding="utf-8") as output_file:
        json.dump(result, output_file, separators=(",", ":"))
    print(
        f"wrote {STATE_OUTPUT}: {len(state_features)} features, "
        f"{os.path.getsize(STATE_OUTPUT):,} bytes"
    )

    with open(COUNTRY_SOURCE, encoding="utf-8") as source_file:
        source = json.load(source_file)
    country_features = []
    for feature in source.get("features", []):
        properties = feature.get("properties", {})
        iso2 = properties.get("iso_a2")
        geometry = feature.get("geometry")
        if not iso2 or len(iso2) != 2 or not geometry:
            continue
        country_features.append({
            "type": "Feature",
            "properties": {
                "iso_a2": iso2,
                "continent": properties.get("continent"),
            },
            "geometry": simplify_geometry(geometry, SIMPLIFY_TOLERANCE),
        })
    result = {"type": "FeatureCollection", "features": country_features}
    with open(COUNTRY_OUTPUT, "w", encoding="utf-8") as output_file:
        json.dump(result, output_file, separators=(",", ":"))
    print(
        f"wrote {COUNTRY_OUTPUT}: {len(country_features)} features, "
        f"{os.path.getsize(COUNTRY_OUTPUT):,} bytes"
    )

    def resource_manifest(path, resource_features, property_name):
        with open(path, "rb") as resource_file:
            contents = resource_file.read()
        return {
            "featureCount": len(resource_features),
            "codes": sorted({
                feature["properties"][property_name] for feature in resource_features
            }),
            "bytes": len(contents),
            "sha256": hashlib.sha256(contents).hexdigest(),
        }

    manifest = {
        "schema": 1,
        "states": resource_manifest(STATE_OUTPUT, state_features, "code"),
        "countries": resource_manifest(COUNTRY_OUTPUT, country_features, "iso_a2"),
    }
    with open(MANIFEST_OUTPUT, "w", encoding="utf-8") as output_file:
        json.dump(manifest, output_file, separators=(",", ":"), sort_keys=True)
    print(f"wrote {MANIFEST_OUTPUT}: {os.path.getsize(MANIFEST_OUTPUT):,} bytes")


if __name__ == "__main__":
    main()
