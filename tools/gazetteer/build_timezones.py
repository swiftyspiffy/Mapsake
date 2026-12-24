#!/usr/bin/env python3
"""Build Mapsake's display-only time-zone geometry from Timezone Boundary Builder GeoJSON."""

import argparse
import json
from pathlib import Path

from shapely.affinity import translate
from shapely.geometry import MultiPolygon, Polygon, box, mapping, shape


WORLD = box(-180, -90, 180, 90)


def unwrap_ring(coordinates):
    """Keep consecutive longitudes within 180 degrees so date-line rings take the short path."""
    result = [coordinates[0]]
    for coordinate in coordinates[1:]:
        longitude, *rest = coordinate
        previous = result[-1][0]
        while longitude - previous > 180:
            longitude -= 360
        while longitude - previous < -180:
            longitude += 360
        result.append((longitude, *rest))
    return result


def normalized_polygons(polygon):
    exterior = unwrap_ring(list(polygon.exterior.coords))
    center = sum(point[0] for point in exterior) / len(exterior)
    holes = []
    for interior in polygon.interiors:
        ring = unwrap_ring(list(interior.coords))
        hole_center = sum(point[0] for point in ring) / len(ring)
        shift = round((center - hole_center) / 360) * 360
        holes.append([(point[0] + shift, *point[1:]) for point in ring])
    unwrapped = Polygon(exterior, holes)
    pieces = []
    for offset in (-360, 0, 360):
        clipped = translate(unwrapped, xoff=offset).intersection(WORLD)
        if isinstance(clipped, Polygon) and not clipped.is_empty:
            pieces.append(clipped)
        elif isinstance(clipped, MultiPolygon):
            pieces.extend(piece for piece in clipped.geoms if not piece.is_empty)
    return pieces


def normalize_antimeridian(geometry):
    polygons = [geometry] if isinstance(geometry, Polygon) else list(geometry.geoms)
    pieces = [piece for polygon in polygons for piece in normalized_polygons(polygon)]
    if len(pieces) == 1:
        return pieces[0]
    return MultiPolygon(pieces)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "source", type=Path,
        help="combined-with-oceans-1970.json from the upstream release",
    )
    parser.add_argument("output", type=Path)
    parser.add_argument("--tolerance", type=float, default=0.03)
    args = parser.parse_args()

    source = json.loads(args.source.read_text())
    features = []
    for feature in source["features"]:
        geometry = normalize_antimeridian(shape(feature["geometry"])).simplify(
            args.tolerance, preserve_topology=True
        )
        features.append({
            "type": "Feature",
            "properties": {"tzid": feature["properties"]["tzid"]},
            "geometry": mapping(geometry),
        })

    output = {"type": "FeatureCollection", "features": features}
    args.output.write_text(json.dumps(output, separators=(",", ":")) + "\n")


if __name__ == "__main__":
    main()
