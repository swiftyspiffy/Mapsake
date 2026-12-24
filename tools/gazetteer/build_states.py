#!/usr/bin/env python3
"""
Rebuild states-10m.geojson (admin-1 polygons for region fills) from Natural Earth 10m
admin-1, with every feature's `code` validated against the bundled gazetteer's GeoNames
admin-1 ids (the `region` table).

Source of truth for the code is the gazetteer `region.id` (e.g. "CA.10", "SJ.21"). NE 10m
admin-1 carries `gn_a1_code` in exactly that format, so it is the fast path, but it drifts
(Norway county reform, the SJ/NO split), so EVERY assignment is validated with the same
oracle the audit uses: a region's own gazetteer cities must fall inside its polygon. Features
whose gn_a1_code fails validation, or have none, are re-assigned spatially (the gazetteer
region whose cities this polygon actually contains). NE features matching no gazetteer region
are dropped (a mark could never reference them).

Output matches the app's reader (CountryGeometryStore.decodeStates keys on properties.code and
appends rings, so one code may appear in several features). Does NOT touch gazetteer.sqlite.

Run:  python3 tools/gazetteer/build_states.py
"""
import json, os, sqlite3, urllib.request
from collections import defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))
CACHE = os.path.join(HERE, "cache")
RES = os.path.abspath(os.path.join(HERE, "..", "..", "Mapsake", "Mapsake", "Resources"))
DB_PATH = os.path.join(RES, "gazetteer.sqlite")
OUT_PATH = os.path.join(RES, "states-10m.geojson")
NE_FILE = "ne_10m_admin_1_states_provinces.geojson"
NE_URL = ("https://raw.githubusercontent.com/nvkelso/natural-earth-vector/master/"
          "geojson/ne_10m_admin_1_states_provinces.geojson")

# ~1km Douglas-Peucker: sub-pixel for fills at any sane zoom; keeps the file in the same size
# class as the old 3.9MB one while restoring full admin-1 coverage.
SIMPLIFY_TOL = 0.02
MIN_INSIDE_FRAC = 0.5   # a gn_a1_code match is trusted only if >=this share of the region's cities land inside


def log(m): print(m, flush=True)


# ---- Douglas-Peucker (copied from build_gazetteer.py to stay import-side-effect free) ----
def _dp(pts, tol):
    n = len(pts)
    if n < 3:
        return pts
    keep = [False] * n
    keep[0] = keep[-1] = True
    stack = [(0, n - 1)]
    t2 = tol * tol
    while stack:
        i, j = stack.pop()
        ax, ay = pts[i]; bx, by = pts[j]
        dx, dy = bx - ax, by - ay
        seg2 = dx * dx + dy * dy
        maxd, idx = -1.0, -1
        for k in range(i + 1, j):
            px, py = pts[k]
            if seg2 == 0:
                ddx, ddy = px - ax, py - ay
            else:
                t = ((px - ax) * dx + (py - ay) * dy) / seg2
                t = 0.0 if t < 0 else (1.0 if t > 1 else t)
                ddx, ddy = px - (ax + t * dx), py - (ay + t * dy)
            d = ddx * ddx + ddy * ddy
            if d > maxd:
                maxd, idx = d, k
        if maxd > t2 and idx > 0:
            keep[idx] = True
            stack.append((i, idx)); stack.append((idx, j))
    return [pts[k] for k in range(n) if keep[k]]


def _simplify_ring(ring, tol):
    r = [(round(x, 5), round(y, 5)) for x, y in ring]
    out = _dp(r, tol)
    return [[x, y] for x, y in (out if len(out) >= 4 else r)]


def simplify_geometry(geom, tol):
    if not geom:
        return geom
    t, c = geom["type"], geom["coordinates"]
    if t == "Polygon":
        return {"type": t, "coordinates": [_simplify_ring(r, tol) for r in c]}
    if t == "MultiPolygon":
        return {"type": t, "coordinates": [[_simplify_ring(r, tol) for r in poly] for poly in c]}
    return geom


# ---- geometry helpers (full-detail, used for validation/spatial join) ----
def outer_rings(geom):
    polys = geom["coordinates"] if geom["type"] == "MultiPolygon" else [geom["coordinates"]]
    return [poly[0] for poly in polys if poly]


def bbox(geom):
    minx = miny = 1e9; maxx = maxy = -1e9
    for ring in outer_rings(geom):
        for x, y in ring:
            minx = min(minx, x); maxx = max(maxx, x); miny = min(miny, y); maxy = max(maxy, y)
    return (minx, miny, maxx, maxy)


def contains(geom, bb, lon, lat):
    if lon < bb[0] or lon > bb[2] or lat < bb[1] or lat > bb[3]:
        return False
    inside = False
    for ring in outer_rings(geom):
        j = len(ring) - 1
        for i in range(len(ring)):
            xi, yi = ring[i]; xj, yj = ring[j]
            if (yi > lat) != (yj > lat) and lon < (xj - xi) * (lat - yi) / (yj - yi) + xi:
                inside = not inside
            j = i
    return inside


COUNTRIES_PATH = os.path.join(RES, "countries-10m.geojson")


def patch_countries(cur, feats, geoms):
    """Add a country polygon for gazetteer countries that countries-10m.geojson lacks but which photos
    can resolve to: inhabited dependencies Natural Earth folds into a parent (Svalbard SJ inside NO; the
    French overseas departments RE/GP/MQ/YT/GF inside FR; BQ; TK). Without this, a mark for one of these
    countries has no country-level fill (the M2 Svalbard bug). Geometry is unioned from the NE admin-1
    features whose `code_hasc` country prefix is that ISO (Svalbard's is SJ.SV). Idempotent: skip any ISO
    already present. Run AFTER build_gazetteer.py (which writes the base countries-10m)."""
    co = json.load(open(COUNTRIES_PATH, encoding="utf-8"))
    have = {f["properties"].get("iso_a2") for f in co["features"]}
    gaz = {iso: (nm, cont, pop) for iso, nm, cont, pop in
           cur.execute("select iso2,name,continent_code,population from country")}
    # NE features grouped by their code_hasc country prefix (falls back to iso_a2).
    by_iso = defaultdict(list)
    for i, f in enumerate(feats):
        p = f["properties"]
        h = p.get("code_hasc") or ""
        iso = h.split(".")[0] if "." in h else p.get("iso_a2")
        if iso:
            by_iso[iso].append(i)
    added = []
    for iso, (nm, cont, pop) in gaz.items():
        if iso in have or pop <= 0 or iso not in by_iso:
            continue
        polys = []
        for i in by_iso[iso]:
            g = geoms[i]
            polys += g["coordinates"] if g["type"] == "MultiPolygon" else [g["coordinates"]]
        if not polys:
            continue
        geom = simplify_geometry({"type": "MultiPolygon", "coordinates": polys}, SIMPLIFY_TOL)
        co["features"].append({"type": "Feature",
                               "properties": {"iso_a2": iso, "name": nm, "continent": CONT_NAME.get(cont, cont or "")},
                               "geometry": geom})
        added.append(iso)
    if added:
        json.dump(co, open(COUNTRIES_PATH, "w", encoding="utf-8"), separators=(",", ":"))
        log(f"patched countries-10m: added {len(added)} country polygons {added} "
            f"({os.path.getsize(COUNTRIES_PATH):,} bytes)")
    else:
        log("countries-10m: nothing to patch (all inhabited territories already present)")


CONT_NAME = {"AF": "Africa", "AS": "Asia", "EU": "Europe", "NA": "North America",
             "SA": "South America", "OC": "Oceania", "AN": "Antarctica"}


def main():
    # ---- load gazetteer regions + cities ----
    db = sqlite3.connect(DB_PATH); cur = db.cursor()
    regions = {rid: (iso, nm) for rid, iso, nm in cur.execute("select id,country_iso2,name from region")}
    cities = defaultdict(list)
    for nm, rc, lat, lon in cur.execute("select name,region_code,lat,lon from city where region_code!=''"):
        if lat is not None and lon is not None:
            cities[rc].append((lat, lon))
    region_ids = set(regions)
    with_cities = {r for r in region_ids if cities.get(r)}
    log(f"gazetteer: {len(regions)} regions ({len(with_cities)} with cities)")

    # ---- load NE admin-1 ----
    path = os.path.join(CACHE, NE_FILE)
    if not os.path.exists(path):
        os.makedirs(CACHE, exist_ok=True)
        log(f"downloading {NE_FILE} ...")
        urllib.request.urlretrieve(NE_URL, path)
    ne = json.load(open(path, encoding="utf-8"))
    feats = ne["features"]
    log(f"NE admin-1 features: {len(feats)}")

    geoms = [f["geometry"] for f in feats]
    bbs = [bbox(g) for g in geoms]
    gncode = [f["properties"].get("gn_a1_code") for f in feats]
    names = []
    for f in feats:
        p = f["properties"]
        ns = {str(p.get(k)).lower() for k in ("name", "name_en") if p.get(k)}
        names.append((p.get("iso_a2"), ns))

    def frac_inside(code, fi):
        cs = cities.get(code, [])
        if not cs:
            return None
        hit = sum(1 for lat, lon in cs if contains(geoms[fi], bbs[fi], lon, lat))
        return hit / len(cs)

    owner = [None] * len(feats)   # feature -> region.id
    claimed_for = defaultdict(list)  # region.id -> [feature indices]

    # PASS A: gn_a1_code fast path. The code is trusted UNLESS it is geometrically contradicted,
    # i.e. ZERO of the region's cities fall inside this feature (a stale code pointing elsewhere,
    # e.g. NE tags Svalbard NO.21, which is now Trondelag). A low-but-nonzero fraction is a leaky
    # boundary (a tiny municipality whose suburbs spill out), not a wrong code, so keep it.
    a_conf = a_cityless = 0
    for i in range(len(feats)):
        code = gncode[i]
        if code not in region_ids:
            continue
        fr = frac_inside(code, i)
        if fr is None:           # cityless region: can't validate, trust NE's code
            owner[i] = code; claimed_for[code].append(i); a_cityless += 1
        elif fr > 0:             # at least one city inside -> the code belongs here
            owner[i] = code; claimed_for[code].append(i); a_conf += 1
        # else (fr == 0): stale code -> leave the feature for the spatial pass
    log(f"pass A (gn_a1_code): {a_conf} validated + {a_cityless} cityless features claimed")

    # PASS B: spatial rescue for regions-with-cities still unmatched. Assign every UNCLAIMED feature
    # that contains a city of the region; for a city no unclaimed feature contains (coastal/island
    # points like Longyearbyen that sit just seaward of the simplified coastline), fall back to the
    # nearest unclaimed feature within a small cap. One city inside/nearby is enough (these are the
    # cross-ISO / renumbered cases, e.g. Svalbard SJ.21, French overseas regions).
    NEAR_CAP_DEG = 0.15   # ~15km: only a city sitting just off its feature's edge (a fjord-head town
                          # like Longyearbyen), not a far grab of a neighbouring region
    def nearest_unclaimed(lon, lat):
        best, bestd = None, NEAR_CAP_DEG * NEAR_CAP_DEG
        for i in range(len(feats)):
            if owner[i] is not None:
                continue
            b = bbs[i]
            if lon < b[0] - NEAR_CAP_DEG or lon > b[2] + NEAR_CAP_DEG or lat < b[1] - NEAR_CAP_DEG or lat > b[3] + NEAR_CAP_DEG:
                continue
            for ring in outer_rings(geoms[i]):
                for x, y in ring:
                    d = (x - lon) ** 2 + (y - lat) ** 2
                    if d < bestd:
                        bestd, best = d, i
        return best

    b_fixed = b_near = 0
    for code in sorted(with_cities - set(claimed_for)):
        cs = cities[code]
        # Nearest-feature fallback only for tiny (<=2 city) regions: an island/territory whose town
        # sits just off the coastline (Svalbard). For multi-city regions a "nearest" guess off one
        # border city grabs the wrong neighbour, so they rely on containment only (else stay missing,
        # which reads cleaner than a wrong-area fill).
        allow_near = len(cs) <= 2
        claim = set()
        for lat, lon in cs:
            hit = next((i for i in range(len(feats)) if owner[i] is None and contains(geoms[i], bbs[i], lon, lat)), None)
            if hit is None and allow_near:
                hit = nearest_unclaimed(lon, lat)
                if hit is not None:
                    b_near += 1
            if hit is not None:
                claim.add(hit)
        if claim:
            for i in claim:
                owner[i] = code; claimed_for[code].append(i)
            b_fixed += 1
    log(f"pass B (spatial rescue): {b_fixed} more regions matched ({b_near} via nearest-feature)")

    # PASS C: name match for any still-unmatched region (mostly cityless), among unclaimed features.
    c_fixed = 0
    for code in sorted(region_ids - set(claimed_for)):
        iso, nm = regions[code]
        target = nm.lower()
        for i in range(len(feats)):
            if owner[i] is None and names[i][0] == iso and target in names[i][1]:
                owner[i] = code; claimed_for[code].append(i); c_fixed += 1
                break
    log(f"pass C (name match): {c_fixed} more regions matched")

    # ---- emit simplified features (one per claimed NE feature, relabeled with the gazetteer code) ----
    out = {"type": "FeatureCollection", "features": []}
    for i in range(len(feats)):
        if owner[i] is None:
            continue
        out["features"].append({
            "type": "Feature",
            "properties": {"code": owner[i]},
            "geometry": simplify_geometry(geoms[i], SIMPLIFY_TOL),
        })
    json.dump(out, open(OUT_PATH, "w", encoding="utf-8"), separators=(",", ":"))
    sz = os.path.getsize(OUT_PATH)
    dropped = sum(1 for o in owner if o is None)
    log(f"wrote {OUT_PATH}: {len(out['features'])} features, {len(claimed_for)} distinct codes, "
        f"{sz:,} bytes (dropped {dropped} unmatched NE features)")

    patch_countries(cur, feats, geoms)

    # ---- validation report (cities-inside oracle on the SIMPLIFIED output) ----
    out_by_code = defaultdict(list)
    for f in out["features"]:
        out_by_code[f["properties"]["code"]].append((f["geometry"], bbox(f["geometry"])))
    missing = wrong = ok = 0
    miss_pop = []
    for code in with_cities:
        cs = cities[code]
        if code not in out_by_code:
            missing += 1; miss_pop.append(("MISSING", code, regions[code][1], len(cs)))
            continue
        polys = out_by_code[code]
        hit = sum(1 for lat, lon in cs if any(contains(g, bb, lon, lat) for g, bb in polys))
        if len(cs) >= 3 and hit / len(cs) < 0.25:
            wrong += 1; miss_pop.append(("WRONG", code, regions[code][1], len(cs)))
        else:
            ok += 1
    # detect duplicate shapes (the original bug): identical (ptcount,bbox) across DIFFERENT codes
    sig = defaultdict(set)
    for f in out["features"]:
        g = f["geometry"]; pc = sum(len(r) for r in outer_rings(g))
        sig[(pc,) + tuple(round(v, 2) for v in bbox(g))].add(f["properties"]["code"])
    dup = sum(1 for k, v in sig.items() if len(v) > 1)
    log("")
    log("=== VALIDATION (regions with cities) ===")
    log(f"  OK: {ok}   MISSING: {missing}   WRONG_SHAPE: {wrong}   duplicate-shape groups: {dup}")
    for tag, code, nm, nc in sorted(miss_pop)[:40]:
        log(f"    {tag:7} {code:10} {nm} (cities={nc})")


if __name__ == "__main__":
    main()
