#!/usr/bin/env python3
"""Build the display-only Parks & Heritage boundary bundle from OpenStreetMap.

The app never calls Overpass at runtime. This release tool matches the existing catalog's
Wikidata IDs, keeps only closed outer rings, simplifies them to a bounded vertex budget, and
writes a deterministic JSON resource. Entries without an unambiguous polygon remain map pins.

Source data: © OpenStreetMap contributors, ODbL 1.0.
https://www.openstreetmap.org/copyright
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import re
import time
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DEFAULT_CATALOG = ROOT / "Mapsake/Mapsake/Resources/featured-destinations.json"
DEFAULT_OUTPUT = ROOT / "Mapsake/Mapsake/Resources/featured-destination-boundaries.json"
WIKIDATA_API = "https://www.wikidata.org/w/api.php"
OSM_API = "https://api.openstreetmap.org/api/0.6"


def fetch_url(url: str, attempts: int = 3) -> dict:
    error: Exception | None = None
    for attempt in range(attempts):
        try:
            request = urllib.request.Request(url, headers={"User-Agent": "Mapsake-boundary-builder/1.0"})
            with urllib.request.urlopen(request, timeout=180) as response:
                return json.load(response)
        except Exception as exc:  # network/build tool only
            error = exc
            time.sleep(2 ** attempt)
    raise RuntimeError(f"Request failed after {attempts} attempts: {url}: {error}")


def cached_fetch(url: str, cache_dir: Path) -> dict:
    cache_path = cache_dir / (hashlib.sha256(url.encode()).hexdigest() + ".json")
    if cache_path.exists():
        return json.loads(cache_path.read_text())
    response = fetch_url(url)
    cache_path.write_text(json.dumps(response, separators=(",", ":")))
    return response


def same_point(a: list[float], b: list[float]) -> bool:
    return abs(a[0] - b[0]) < 1e-7 and abs(a[1] - b[1]) < 1e-7


def stitch(parts: list[list[list[float]]]) -> list[list[list[float]]]:
    """Join relation member ways by matching endpoints; discard incomplete rings."""
    remaining = [part for part in parts if len(part) >= 2]
    rings: list[list[list[float]]] = []
    while remaining:
        ring = remaining.pop(0)
        changed = True
        while changed and not same_point(ring[0], ring[-1]):
            changed = False
            for index, part in enumerate(remaining):
                if same_point(ring[-1], part[0]):
                    ring.extend(part[1:])
                elif same_point(ring[-1], part[-1]):
                    ring.extend(reversed(part[:-1]))
                elif same_point(ring[0], part[-1]):
                    ring = part[:-1] + ring
                elif same_point(ring[0], part[0]):
                    ring = list(reversed(part[1:])) + ring
                else:
                    continue
                remaining.pop(index)
                changed = True
                break
        if len(ring) >= 4 and same_point(ring[0], ring[-1]):
            rings.append(ring)
    return rings


def perpendicular_distance(point: list[float], start: list[float], end: list[float]) -> float:
    dx, dy = end[0] - start[0], end[1] - start[1]
    if dx == 0 and dy == 0:
        return math.hypot(point[0] - start[0], point[1] - start[1])
    t = max(0.0, min(1.0, ((point[0] - start[0]) * dx + (point[1] - start[1]) * dy) / (dx * dx + dy * dy)))
    return math.hypot(point[0] - (start[0] + t * dx), point[1] - (start[1] + t * dy))


def simplify_open(points: list[list[float]], tolerance: float) -> list[list[float]]:
    if len(points) <= 2:
        return points
    best_distance, best_index = 0.0, 0
    for index in range(1, len(points) - 1):
        distance = perpendicular_distance(points[index], points[0], points[-1])
        if distance > best_distance:
            best_distance, best_index = distance, index
    if best_distance <= tolerance:
        return [points[0], points[-1]]
    left = simplify_open(points[: best_index + 1], tolerance)
    right = simplify_open(points[best_index:], tolerance)
    return left[:-1] + right


def simplify_ring(ring: list[list[float]], max_points: int = 300) -> list[list[float]]:
    open_ring = ring[:-1]
    if len(open_ring) <= max_points:
        return ring
    # Split at the point farthest from the first so Douglas-Peucker does not see identical ends.
    pivot = max(range(1, len(open_ring)), key=lambda i: math.hypot(open_ring[i][0] - open_ring[0][0], open_ring[i][1] - open_ring[0][1]))
    tolerance = 0.00005
    result = ring
    while len(result) > max_points and tolerance <= 1.0:
        first = simplify_open(open_ring[: pivot + 1], tolerance)
        second = simplify_open(open_ring[pivot:] + [open_ring[0]], tolerance)
        result = first[:-1] + second
        if not same_point(result[0], result[-1]):
            result.append(result[0])
        tolerance *= 1.6
    return result


def approximate_area(ring: list[list[float]]) -> float:
    """Rank polygon components without using them for authoritative area calculations."""
    if len(ring) < 4:
        return 0
    return abs(sum(
        first[0] * second[1] - second[0] * first[1]
        for first, second in zip(ring, ring[1:])
    )) / 2


def coordinates(geometry: list[dict]) -> list[list[float]]:
    return [[round(point["lon"], 5), round(point["lat"], 5)] for point in geometry]


def score(element: dict) -> tuple[int, int]:
    tags = element.get("tags", {})
    boundary = tags.get("boundary") in {"protected_area", "national_park"}
    heritage = "heritage" in tags or "whc:inscription_date" in tags or "ref:whc" in tags
    relation = element.get("type") == "relation"
    return (int(boundary or heritage) * 2 + int(relation), int(element.get("id", 0)))


def rings_for(element: dict) -> list[list[list[float]]]:
    if element.get("type") == "way":
        ring = coordinates(element.get("geometry", []))
        return [ring] if len(ring) >= 4 and same_point(ring[0], ring[-1]) else []
    parts = []
    for member in element.get("members", []):
        if member.get("type") != "way" or member.get("role", "") not in {"", "outer"}:
            continue
        part = coordinates(member.get("geometry", []))
        if part:
            parts.append(part)
    return stitch(parts)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--catalog", type=Path, default=DEFAULT_CATALOG)
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--chunk-size", type=int, default=12)
    parser.add_argument("--cache-dir", type=Path, default=ROOT / ".cache/park-boundaries")
    args = parser.parse_args()

    catalog = json.loads(args.catalog.read_text())
    args.cache_dir.mkdir(parents=True, exist_ok=True)
    by_qid = {entry.get("wikidataID"): entry for entry in catalog if entry.get("wikidataID")}
    qids = sorted(by_qid)
    relation_by_qid: dict[str, str] = {}
    for start in range(0, len(qids), 50):
        chunk = qids[start : start + 50]
        url = WIKIDATA_API + "?" + urllib.parse.urlencode({
            "action": "wbgetentities", "ids": "|".join(chunk), "props": "claims", "format": "json"
        })
        response = cached_fetch(url, args.cache_dir)
        for qid, entity in response.get("entities", {}).items():
            claims = entity.get("claims", {}).get("P402", [])
            if claims:
                value = claims[0].get("mainsnak", {}).get("datavalue", {}).get("value")
                if value:
                    relation_by_qid[qid] = str(value)

    elements_by_qid: dict[str, list[dict]] = {qid: [] for qid in by_qid}
    relation_items = sorted(relation_by_qid.items())
    for index, (qid, relation_id) in enumerate(relation_items, start=1):
        url = f"{OSM_API}/relation/{relation_id}/full.json"
        try:
            response = cached_fetch(url, args.cache_dir)
        except RuntimeError as error:
            print(f"Skipping {qid} relation {relation_id}: {error}", flush=True)
            continue
        elements = response.get("elements", [])
        nodes = {element["id"]: element for element in elements if element.get("type") == "node"}
        ways = {element["id"]: element for element in elements if element.get("type") == "way"}
        relation = next((element for element in elements
                         if element.get("type") == "relation" and str(element.get("id")) == relation_id), None)
        if relation:
            enriched = dict(relation)
            enriched["members"] = []
            for member in relation.get("members", []):
                copied = dict(member)
                if member.get("type") == "way" and member.get("ref") in ways:
                    way = ways[member["ref"]]
                    copied["geometry"] = [
                        {"lat": nodes[node_id]["lat"], "lon": nodes[node_id]["lon"]}
                        for node_id in way.get("nodes", []) if node_id in nodes
                    ]
                enriched["members"].append(copied)
            elements_by_qid[qid].append(enriched)
        print(f"Fetched {index}/{len(relation_items)} OpenStreetMap relations", flush=True)

    features = []
    for qid, destination in sorted(by_qid.items(), key=lambda item: item[1]["id"]):
        candidates = sorted(elements_by_qid[qid], key=score, reverse=True)
        selected_rings: list[list[list[float]]] = []
        source = None
        for candidate in candidates:
            found = rings_for(candidate)
            if found:
                selected_rings = found
                source = f'{candidate["type"]}/{candidate["id"]}'
                break
        # MapKit creates one renderer per ring. Retain the largest components so island-heavy
        # relations cannot turn Atlas mode changes into thousands of overlay renderers.
        selected_rings = sorted(
            (ring for ring in selected_rings if len(ring) >= 4),
            key=approximate_area,
            reverse=True,
        )[:8]
        selected_rings = [simplify_ring(ring) for ring in selected_rings]
        # A map polygon spanning the antimeridian needs explicit splitting. Keep the truthful pin
        # until the builder learns that transformation instead of drawing a world-crossing shape.
        selected_rings = [ring for ring in selected_rings if max(p[0] for p in ring) - min(p[0] for p in ring) < 180]
        if not selected_rings:
            continue
        features.append({"id": destination["id"], "source": source, "rings": selected_rings})

    payload = {
        "schemaVersion": 1,
        "attribution": "© OpenStreetMap contributors",
        "license": "ODbL 1.0",
        "licenseURL": "https://www.openstreetmap.org/copyright",
        "features": features,
    }
    args.output.write_text(json.dumps(payload, ensure_ascii=False, separators=(",", ":")) + "\n")
    vertices = sum(len(ring) for feature in features for ring in feature["rings"])
    print(f"Wrote {len(features)} boundaries / {vertices} vertices to {args.output}")


if __name__ == "__main__":
    main()
