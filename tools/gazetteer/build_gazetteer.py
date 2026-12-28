#!/usr/bin/env python3
"""
Build the bundled, read-only gazetteer for Mapsake.

Inputs (open data, downloaded + cached under ./cache):
  - GeoNames countryInfo.txt        (countries, ISO codes, continent)        CC-BY 4.0
  - Wikidata country facts snapshot (driving, emergency, mains, plugs)       CC0
  - Reviewed capital-airport snapshot (GeoNames + OurAirports + Wikidata)   mixed sources
  - GeoNames admin1CodesASCII.txt   (first-level regions / states)           CC-BY 4.0
  - GeoNames cities500.zip          (~234k populated places > 500 + admin seats)    CC-BY 4.0
  - OurAirports airports.csv        (large, medium and small airports w/ IATA; Public domain
                                     scheduled service, with the reviewed
                                     scheduled-airport-corrections.json, decides
                                     which small ones photos can match)
  - Natural Earth 1:10m countries  (country polygons + label points)        Public domain
    (Douglas-Peucker simplified to ~440m so the coastlines stay sharp when zoomed in
     without bundling the full 13MB source.)

Outputs (committed, bundled into the app):
  - ../../Mapsake/Mapsake/Resources/gazetteer.sqlite
  - ../../Mapsake/Mapsake/Resources/countries-10m.geojson

Run:  python3 build_gazetteer.py
      python3 build_gazetteer.py --add-missing-airports   (additive airport patch only)
      python3 build_gazetteer.py --prefix-results         (rebuild only the short-search table)
"""

import csv
import io
import json
import os
import re
import sqlite3
import unicodedata
import urllib.request
import zipfile
from collections import Counter

HERE = os.path.dirname(os.path.abspath(__file__))
CACHE = os.path.join(HERE, "cache")
RES = os.path.abspath(os.path.join(HERE, "..", "..", "Mapsake", "Mapsake", "Resources"))
DB_PATH = os.path.join(RES, "gazetteer.sqlite")
GEOJSON_PATH = os.path.join(RES, "countries-10m.geojson")
# Douglas-Peucker tolerance in degrees (~0.004 deg ~ 440m). Keeps 10m coastline detail while
# trimming the 13MB source to ~6.5MB; sub-pixel at any reasonable map zoom.
GEOJSON_SIMPLIFY_TOL = 0.004

SOURCES = {
    "countryInfo.txt": "https://download.geonames.org/export/dump/countryInfo.txt",
    "admin1CodesASCII.txt": "https://download.geonames.org/export/dump/admin1CodesASCII.txt",
    "cities500.zip": "https://download.geonames.org/export/dump/cities500.zip",
    "airports.csv": "https://davidmegginson.github.io/ourairports-data/airports.csv",
    "ne_10m_admin_0_countries.geojson":
        "https://raw.githubusercontent.com/nvkelso/natural-earth-vector/master/geojson/ne_10m_admin_0_countries.geojson",
    # World Bank "International tourism, number of arrivals" (ST.INT.ARVL, sourced from UNWTO).
    # mrnev=1 = most recent non-empty value per country. Drives the rarity score (fewer arrivals = rarer).
    "worldbank_arrivals.json":
        "https://api.worldbank.org/v2/country/all/indicator/ST.INT.ARVL?format=json&per_page=400&mrnev=1",
}

CONTINENTS = {
    "AF": "Africa", "AS": "Asia", "EU": "Europe", "NA": "North America",
    "SA": "South America", "OC": "Oceania", "AN": "Antarctica",
}

# Importance tiers so search ranks continents > countries > regions > big cities > airports.
IMP_CONTINENT = 5_000_000_000
IMP_COUNTRY_BASE = 2_000_000_000
IMP_REGION = 1_000_000_000
IMP_AIRPORT_LARGE = 5_000_000
IMP_AIRPORT_MEDIUM = 500_000
IMP_AIRPORT_SMALL = 50_000
IMP_AIRPORT_SMALL_UNSCHEDULED = 5_000
CORRECTIONS_PATH = os.path.join(HERE, "scheduled-airport-corrections.json")


def log(msg):
    print(f"[gazetteer] {msg}", flush=True)


def fetch(name):
    os.makedirs(CACHE, exist_ok=True)
    path = os.path.join(CACHE, name)
    if os.path.exists(path) and os.path.getsize(path) > 0:
        log(f"cached {name} ({os.path.getsize(path):,} bytes)")
        return path
    url = SOURCES[name]
    log(f"downloading {name} ...")
    req = urllib.request.Request(url, headers={"User-Agent": "mapsake-gazetteer/1.0"})
    with urllib.request.urlopen(req, timeout=120) as r, open(path, "wb") as f:
        f.write(r.read())
    log(f"  saved {name} ({os.path.getsize(path):,} bytes)")
    return path


def ascii_terms(*parts, extra_csv=""):
    """Build a clean, ASCII-leaning search-term blob (name variants + codes)."""
    tokens = []
    for p in parts:
        if p:
            tokens.append(str(p))
    if extra_csv:
        # alternatenames is a comma list across many languages; keep short ASCII ones only.
        for alt in extra_csv.split(","):
            alt = alt.strip()
            if alt and alt.isascii() and len(alt) <= 40:
                tokens.append(alt)
    # dedupe preserving order
    seen, out = set(), []
    for t in tokens:
        k = t.lower()
        if k not in seen:
            seen.add(k)
            out.append(t)
    return " ".join(out[:8])


def norm(s):
    """Lowercase, ASCII-folded form of a name, used for match-quality ranking."""
    if not s:
        return ""
    return unicodedata.normalize("NFKD", s).encode("ascii", "ignore").decode("ascii").lower().strip()


def _dp(pts, tol):
    """Douglas-Peucker line simplification (iterative, so huge rings don't blow the stack)."""
    n = len(pts)
    if n < 3:
        return pts
    keep = [False] * n
    keep[0] = keep[-1] = True
    stack = [(0, n - 1)]
    t2 = tol * tol
    while stack:
        i, j = stack.pop()
        ax, ay = pts[i]
        bx, by = pts[j]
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
            stack.append((i, idx))
            stack.append((idx, j))
    return [pts[k] for k in range(n) if keep[k]]


def _simplify_ring(ring, tol):
    r = [(round(x, 5), round(y, 5)) for x, y in ring]
    out = _dp(r, tol)
    return [[x, y] for x, y in (out if len(out) >= 4 else r)]


def simplify_geometry(geom, tol):
    """Simplify a (Multi)Polygon ring-by-ring; rounds coords to 5 decimals (~1m)."""
    if not geom:
        return geom
    t, c = geom["type"], geom["coordinates"]
    if t == "Polygon":
        return {"type": t, "coordinates": [_simplify_ring(r, tol) for r in c]}
    if t == "MultiPolygon":
        return {"type": t, "coordinates": [[_simplify_ring(r, tol) for r in poly] for poly in c]}
    return geom


def reassign_crimea_to_ukraine(fc):
    """Natural Earth's admin-0 layer attributes the Crimean peninsula to Russia. Move that polygon
    from RU to UA so the map fills/tap it as Ukraine (matches countries-110m.geojson + GeoNames
    UA.11). Crimea is the lone RU polygon whose bbox sits within lon 31..37.4, lat 43.5..47."""
    def feat(iso):
        return next((f for f in fc["features"] if f["properties"].get("iso_a2") == iso), None)
    def as_multi(f):
        g = f["geometry"]
        if g["type"] == "Polygon":
            g["type"], g["coordinates"] = "MultiPolygon", [g["coordinates"]]
        return g["coordinates"]
    def bbox(poly):
        xs, ys = [], []
        def walk(c):
            if isinstance(c[0], (int, float)):
                xs.append(c[0]); ys.append(c[1])
            else:
                for x in c: walk(x)
        walk(poly)
        return min(xs), min(ys), max(xs), max(ys)
    def is_crimea(poly):
        lox, loy, hix, hiy = bbox(poly)
        return lox > 31 and hix < 37.4 and loy > 43.5 and hiy < 47
    ru, ua = feat("RU"), feat("UA")
    if not ru or not ua:
        return
    ru_polys, ua_polys = as_multi(ru), as_multi(ua)
    crimea = [p for p in ru_polys if is_crimea(p)]
    if not crimea:
        log("crimea: no RU polygon matched (already moved?)")
        return
    ru["geometry"]["coordinates"] = [p for p in ru_polys if not is_crimea(p)]
    ua["geometry"]["coordinates"] = ua_polys + crimea
    log(f"crimea: moved {len(crimea)} polygon(s) RU -> UA")
    # Merge Crimea into the mainland polygon (with a small land bridge across the Perekop isthmus)
    # so there's no internal stroke seam between Crimea and the rest of Ukraine. Needs shapely; if
    # it's unavailable the polygons stay separate (correct attribution, just a visible seam).
    try:
        from shapely.geometry import shape, mapping, MultiPolygon, LineString
        from shapely.ops import unary_union, nearest_points
        polys = list(shape(ua["geometry"]).geoms)
        def in_crimea_bbox(p):
            x0, y0, x1, y1 = p.bounds
            return x0 > 31 and x1 < 37.4 and y0 > 43.5 and y1 < 47
        cand = [p for p in polys if in_crimea_bbox(p)]
        cr = max(cand, key=lambda p: p.area)
        rest = [p for p in polys if p is not cr]
        mainland = max(rest, key=lambda p: p.area)
        p1, p2 = nearest_points(cr, mainland)
        bridge = LineString([p1, p2]).buffer(0.04, quad_segs=2)
        merged = unary_union([cr, mainland, bridge])
        others = [p for p in rest if p is not mainland]
        def rnd(geo):
            g = mapping(geo)
            def walk(c):
                return [round(c[0], 5), round(c[1], 5)] if isinstance(c[0], (int, float)) else [walk(x) for x in c]
            g["coordinates"] = walk(g["coordinates"]); return g
        ua["geometry"] = rnd(MultiPolygon([merged] + others))
        log("crimea: merged into mainland Ukraine (no seam)")
    except ImportError:
        log("crimea: shapely not available, Crimea kept as a separate polygon (seam will show)")


def compute_rarity(db, iso2_to_iso3):
    """Score how off-the-beaten-path each place is, 0 (common) .. 100 (rarest).

    Countries: rank by World Bank international arrivals (ST.INT.ARVL) ascending — fewest arrivals are
    rarest — over a log scale, mapped to an inverted percentile. Countries with no reported arrivals
    sort below the smallest real value (treated as rarest), which is thematically right for low- or
    unreported-tourism destinations. Cities: the committed top-cities list gets an explicit LOW rarity
    by visitor volume (famous = common); every other city inherits its country's rarity at runtime."""
    import math
    with open(os.path.join(CACHE, "worldbank_arrivals.json"), encoding="utf-8") as f:
        wb = json.load(f)
    arrivals_iso3 = {}
    for r in (wb[1] or []):
        v, code = r.get("value"), r.get("countryiso3code")
        if v is not None and code:
            arrivals_iso3[code] = float(v)
    all_iso2 = [row[0] for row in db.execute("SELECT iso2 FROM country").fetchall()]
    arrivals = {iso2: arrivals_iso3.get(iso2_to_iso3.get(iso2)) for iso2 in all_iso2}
    # ascending = rarest first; missing arrivals sort below the smallest real value.
    ordered = sorted(all_iso2, key=lambda i: math.log1p(arrivals[i]) if arrivals[i] is not None else -1.0)
    n = len(ordered)
    for rank, iso2 in enumerate(ordered):
        rarity = round(100.0 * (1.0 - rank / max(1, n - 1)))
        db.execute("UPDATE country SET rarity=? WHERE iso2=?", (rarity, iso2))
    missing = sum(1 for v in arrivals.values() if v is None)
    log(f"rarity: scored {n} countries ({missing} without arrivals data -> rarest band)")

    matched = 0
    csv_path = os.path.join(HERE, "top_cities.csv")
    if os.path.exists(csv_path):
        with open(csv_path, encoding="utf-8") as f:
            for row in csv.DictReader(f):
                name = (row.get("name") or "").strip()
                iso2 = (row.get("iso2") or "").strip()
                try:
                    vis = float(row.get("visitors_m") or 0)
                except ValueError:
                    vis = 0.0
                if not name or not iso2:
                    continue
                cr = 3 if vis >= 15 else 8 if vis >= 8 else 15 if vis >= 4 else 25 if vis >= 2 else 35
                hit = db.execute(
                    "SELECT id FROM city WHERE country_iso2=? AND lower(name)=lower(?) "
                    "ORDER BY population DESC LIMIT 1", (iso2, name)).fetchone()
                if hit:
                    db.execute("UPDATE city SET rarity=? WHERE id=?", (cr, hit[0]))
                    matched += 1
    log(f"rarity: matched {matched} popular cities")


def add_search(db, *, name, terms, id, kind, subtitle="", iso2="", region_code="",
               continent_code="", lat=None, lon=None, importance=0):
    db.execute(
        "INSERT INTO search(name,terms,id,kind,subtitle,norm,country_iso2,region_code,"
        "continent_code,lat,lon,importance) VALUES (?,?,?,?,?,?,?,?,?,?,?,?)",
        (name, terms, id, kind, subtitle, norm(name), iso2, region_code,
         continent_code, lat, lon, str(importance)))


# Ranking is what makes a short search slow: "s" matches 42,000 rows and every one is read and
# scored to show 40. Prefixes matching at least PREFIX_MIN_MATCHES rows keep their best
# PREFIX_LIMIT rows precomputed. GazetteerService.precomputedSearchLimit must equal PREFIX_LIMIT.
PREFIX_MIN_MATCHES = 500
PREFIX_LIMIT = 120

# Must stay identical to the ORDER BY in GazetteerService.rankedSearch. GazetteerBench compares
# every stored prefix with that query, so a difference fails the app's tests.
PREFIX_RANKING_SQL = """
    SELECT rowid FROM search
    WHERE search MATCH :prefix || '*'
    ORDER BY (CASE WHEN norm = :prefix THEN 4
                   WHEN kind = 'airport' AND :code != '' AND
                        (id = :code OR EXISTS (
                            SELECT 1 FROM airport
                            WHERE airport.iata = search.id AND airport.icao = :code)) THEN 3
                   WHEN norm LIKE :prefix || '%' THEN 2
                   WHEN norm LIKE '%' || :prefix || '%' THEN 1
                   ELSE 0 END) DESC,
             CAST(importance AS INTEGER) DESC, rowid
    LIMIT :limit
"""


def build_prefix_results(db, min_matches=PREFIX_MIN_MATCHES, limit=PREFIX_LIMIT):
    """Precompute the ranked results of the broadest one-word prefix searches. Run after every
    change to `search`: the table stores search rowids (stable across VACUUM)."""
    db.execute("DROP TABLE IF EXISTS prefix_results")
    db.execute("CREATE TABLE prefix_results(prefix TEXT, position INTEGER, search_rowid INTEGER, "
               "PRIMARY KEY(prefix, position)) WITHOUT ROWID")
    matches = Counter()
    db.execute("CREATE VIRTUAL TABLE temp.search_terms USING fts5vocab(main, search, row)")
    for term, rows in db.execute("SELECT term, doc FROM temp.search_terms"):
        for length in range(1, len(term) + 1):
            matches[term[:length]] += rows
    db.execute("DROP TABLE temp.search_terms")
    broad = sorted(prefix for prefix, rows in matches.items() if rows >= min_matches)
    for prefix in broad:
        code = prefix.upper() if re.fullmatch("[a-z]{3,4}", prefix) else ""
        rows = db.execute(PREFIX_RANKING_SQL, {"prefix": prefix, "code": code, "limit": limit}).fetchall()
        db.executemany("INSERT INTO prefix_results VALUES (?,?,?)",
                       [(prefix, position, row[0]) for position, row in enumerate(rows)])
    return len(broad)


def rebuild_prefix_results():
    """Refresh only `prefix_results` in the committed database. Every other row is untouched."""
    db = sqlite3.connect(DB_PATH)
    count = build_prefix_results(db)
    db.commit()
    db.isolation_level = None
    db.execute("VACUUM")
    db.close()
    log(f"prefix results: {count} prefixes; wrote {DB_PATH} ({os.path.getsize(DB_PATH):,} bytes)")


def load_scheduled_corrections(path=CORRECTIONS_PATH):
    """Reviewed airports whose OurAirports `scheduled_service` flag is wrong, keyed by IATA."""
    with open(path, encoding="utf-8") as f:
        document = json.load(f)
    corrections = {}
    for entry in document.get("entries", []):
        iata = entry["iata"].strip().upper()
        if len(iata) != 3 or iata in corrections or not entry.get("sources"):
            raise ValueError(f"invalid scheduled-airport correction: {entry}")
        corrections[iata] = entry
    return corrections


def select_airports(csv_path, corrections):
    """Every large, medium and small airport with an IATA code. Heliports, seaplane bases and
    closed fields stay out.

    `proximity` marks the airports that photos, calendar events and passport stamps may infer from
    a nearby coordinate: large and medium airports, and small ones with scheduled passenger
    service. A small field without scheduled flights can be searched and marked by hand, but a
    photo taken near it never records it. OurAirports' scheduled flag is incomplete for some island
    and commuter fields, so reviewed corrections (with sources) can declare scheduled service. A
    correction whose airport no longer resolves fails the build."""
    selected = {}
    seen_corrections = set()
    with open(csv_path, encoding="utf-8") as f:
        for row in csv.DictReader(f):
            iata = (row.get("iata_code") or "").strip().upper()
            if len(iata) != 3:
                continue
            kind = row.get("type")
            correction = corrections.get(iata)
            icao = (row.get("icao_code") or row.get("gps_code") or row.get("ident") or "").strip()
            if correction and icao != correction["icao"]:
                correction = None  # a reassigned code never inherits another field's correction
            if correction:
                seen_corrections.add(iata)
            scheduled = row.get("scheduled_service") == "yes" or correction is not None
            if kind not in ("large_airport", "medium_airport", "small_airport"):
                continue
            tier = kind
            try:
                lat, lon = float(row["latitude_deg"]), float(row["longitude_deg"])
            except (ValueError, KeyError):
                continue
            proximity = tier != "small_airport" or scheduled
            # A shared code keeps its largest airport, then the one with scheduled service.
            rank = (("small_airport", "medium_airport", "large_airport").index(tier), proximity)
            if iata in selected and selected[iata]["rank"] >= rank:
                continue
            selected[iata] = dict(rank=rank,
                iata=iata, icao=(row.get("gps_code") or row.get("ident") or "").strip(),
                name=row.get("name") or "", city=(row.get("municipality") or "").strip(),
                iso2=(row.get("iso_country") or "").strip(), lat=lat, lon=lon, tier=tier,
                proximity=proximity, aliases=(correction or {}).get("aliases", []))
    missing = sorted(set(corrections) - seen_corrections)
    if missing:
        raise RuntimeError(f"scheduled-airport corrections no longer resolve: {missing}")
    return list(selected.values())


def ensure_airport_proximity_column(db):
    """Databases built before 1.20.0 have no `proximity` column. Every airport they hold is large,
    medium or scheduled small, so the column defaults to 1 and existing rows keep their bytes."""
    columns = {r[1] for r in db.execute("PRAGMA table_info(airport)")}
    if "proximity" not in columns:
        db.execute("ALTER TABLE airport ADD COLUMN proximity INTEGER NOT NULL DEFAULT 1")


def airport_importance(a):
    if a["tier"] == "large_airport":
        return IMP_AIRPORT_LARGE
    if a["tier"] == "medium_airport":
        return IMP_AIRPORT_MEDIUM
    return IMP_AIRPORT_SMALL if a["proximity"] else IMP_AIRPORT_SMALL_UNSCHEDULED


def insert_airports(db, countries, airports, skip_existing=False):
    """Write airport rows and their search rows. With `skip_existing`, only IATA codes that are not
    bundled yet are added; existing airport and search rows are never changed or removed."""
    ensure_airport_proximity_column(db)
    existing = {r[0] for r in db.execute("SELECT iata FROM airport")} if skip_existing else set()
    added = 0
    for a in airports:
        if a["iata"] in existing:
            continue
        db.execute("INSERT OR REPLACE INTO airport(iata, icao, name, city, country_iso2, lat, lon, "
                   "proximity) VALUES (?,?,?,?,?,?,?,?)",
                   (a["iata"], a["icao"], a["name"], a["city"], a["iso2"], a["lat"], a["lon"],
                    1 if a["proximity"] else 0))
        cname = countries.get(a["iso2"], "")
        subtitle = ", ".join(x for x in (a["city"], cname) if x)
        subtitle = f"{subtitle} ({a['iata']})" if subtitle else a["iata"]
        add_search(db, name=a["name"], id=a["iata"], kind="airport", subtitle=subtitle,
                   terms=ascii_terms(a["name"], a["iata"], a["icao"], a["city"],
                                     extra_csv=",".join(a["aliases"])),
                   iso2=a["iso2"], lat=a["lat"], lon=a["lon"], importance=airport_importance(a))
        added += 1
    return added


def add_missing_airports(csv_path=None, tiers=("small_airport",)):
    """Add newly selected airports of `tiers` to the committed database without refreshing other
    sources. Cities, regions, countries and existing airports keep their rows. Large and medium
    airports that changed upstream since the last full build (renames, duplicates, closures) are
    left for a reviewed full refresh."""
    csv_path = csv_path or fetch("airports.csv")
    airports = [a for a in select_airports(csv_path, load_scheduled_corrections())
                if a["tier"] in tiers]
    db = sqlite3.connect(DB_PATH)
    countries = dict(db.execute("SELECT iso2, name FROM country"))
    before = db.execute("SELECT COUNT(*) FROM airport").fetchone()[0]
    added = insert_airports(db, countries, airports, skip_existing=True)
    db.execute("INSERT INTO search(search) VALUES('optimize')")
    build_prefix_results(db)
    db.commit()
    db.isolation_level = None
    db.execute("VACUUM")
    db.isolation_level = ""
    after = db.execute("SELECT COUNT(*) FROM airport").fetchone()[0]
    db.close()
    log(f"airports: {before} -> {after} (+{added}); wrote {DB_PATH} ({os.path.getsize(DB_PATH):,} bytes)")
    return added


def build_clock_catalog(db):
    """Keep the world map and first page independent of the full catalog size."""
    eligible = """
        FROM city c JOIN city_timezone t ON t.id = c.id
        WHERE c.lat IS NOT NULL AND c.lon IS NOT NULL AND t.time_zone != ''
    """
    db.execute("DROP TABLE IF EXISTS clock_first")
    db.execute("CREATE TABLE clock_first(rank INTEGER PRIMARY KEY, city_id TEXT NOT NULL)")
    db.execute(f"""
        INSERT INTO clock_first(city_id)
        SELECT c.id {eligible}
        ORDER BY c.population DESC, c.name COLLATE NOCASE, CAST(c.id AS TEXT) LIMIT 250
    """)
    db.execute("DROP TABLE IF EXISTS clock_counts")
    db.execute(f"""
        CREATE TABLE clock_counts AS
        SELECT c.country_iso2, COUNT(*) AS total {eligible} GROUP BY c.country_iso2
    """)


def build_clock_search(db):
    """Use numeric GeoNames IDs so city candidates survive a table rebuild or VACUUM."""
    db.execute("DROP TABLE IF EXISTS clock_trigram")
    db.execute("""
        CREATE VIRTUAL TABLE clock_trigram USING fts5(
            name, tokenize='trigram', content='', detail=none, columnsize=0)
    """)
    db.execute("""
        INSERT INTO clock_trigram(rowid, name)
        SELECT id, name FROM city ORDER BY id
    """)
    db.execute("INSERT INTO clock_trigram(clock_trigram) VALUES('optimize')")


def build():
    os.makedirs(RES, exist_ok=True)
    for name in SOURCES:
        fetch(name)

    if os.path.exists(DB_PATH):
        os.remove(DB_PATH)
    db = sqlite3.connect(DB_PATH)
    db.executescript("""
        PRAGMA journal_mode = DELETE;
        CREATE TABLE continent(code TEXT PRIMARY KEY, name TEXT);
        CREATE TABLE country(iso2 TEXT PRIMARY KEY, iso3 TEXT, name TEXT,
                             continent_code TEXT, un_m49 TEXT, population INTEGER,
                             area_km2 REAL,
                             lat REAL, lon REAL, rarity INTEGER,
                             capital TEXT, capital_city_id TEXT,
                             capital_airport_iata TEXT,
                             capital_airport_passengers INTEGER,
                             capital_airport_passenger_year INTEGER,
                             capital_airport_distance_km REAL,
                             capital_airport_basis TEXT,
                             tld TEXT, currency_code TEXT,
                             currency_name TEXT, calling_code TEXT, languages TEXT,
                             driving_side TEXT, emergency_json TEXT,
                             voltages_json TEXT, frequencies_json TEXT, plugs_json TEXT);
        CREATE TABLE region(id TEXT PRIMARY KEY, country_iso2 TEXT, admin1_code TEXT,
                            name TEXT, lat REAL, lon REAL);
        -- Use the numeric GeoNames ID as the rowid so name lookups need no separate ID index.
        CREATE TABLE city(id INTEGER PRIMARY KEY, name TEXT, country_iso2 TEXT,
                          region_code TEXT, lat REAL, lon REAL, population INTEGER,
                          rarity INTEGER);
        -- Keep clock-only data out of the hot city rows used by launch, search, and imports.
        -- GeoNames IDs are numeric, so an INTEGER PRIMARY KEY is a compact indexed lookup.
        CREATE TABLE city_timezone(id INTEGER PRIMARY KEY, time_zone TEXT) WITHOUT ROWID;
        -- proximity = 1: photos, calendar events and stamps may infer the airport from nearby
        -- coordinates (large, medium and scheduled small airports); 0: search and marking only.
        CREATE TABLE airport(iata TEXT PRIMARY KEY, icao TEXT, name TEXT, city TEXT,
                             country_iso2 TEXT, lat REAL, lon REAL,
                             proximity INTEGER NOT NULL DEFAULT 1);
        CREATE INDEX idx_region_country ON region(country_iso2);
        -- The leading country column also serves country-only queries.
        CREATE INDEX idx_city_country_name ON city(country_iso2, name COLLATE NOCASE, population DESC);
        CREATE INDEX idx_city_region ON city(region_code);
        CREATE INDEX idx_city_latlon ON city(lat, lon);
        CREATE INDEX idx_airport_country ON airport(country_iso2);
        CREATE INDEX idx_airport_icao ON airport(icao);
        CREATE VIRTUAL TABLE search USING fts5(
            name, terms,
            id UNINDEXED, kind UNINDEXED, subtitle UNINDEXED, norm UNINDEXED,
            country_iso2 UNINDEXED, region_code UNINDEXED, continent_code UNINDEXED,
            lat UNINDEXED, lon UNINDEXED, importance UNINDEXED,
            tokenize = "unicode61 remove_diacritics 2", columnsize = 0
        );
    """)

    # ---- continents ----
    db.executemany("INSERT INTO continent VALUES (?,?)", list(CONTINENTS.items()))

    # ---- Natural Earth: slim + simplified geojson + country label points ----
    label_pt = {}  # iso2 -> (lat, lon)
    with open(os.path.join(CACHE, "ne_10m_admin_0_countries.geojson"), encoding="utf-8") as f:
        ne = json.load(f)
    slim = {"type": "FeatureCollection", "features": []}
    for feat in ne["features"]:
        p = feat.get("properties", {})
        iso2 = p.get("ISO_A2")
        if not iso2 or iso2 == "-99" or len(iso2) != 2:
            iso2 = p.get("ISO_A2_EH") or iso2
        name = p.get("NAME") or p.get("ADMIN") or ""
        cont = p.get("CONTINENT") or ""
        if iso2 and len(iso2) == 2 and iso2 != "-99":
            lx, ly = p.get("LABEL_X"), p.get("LABEL_Y")
            if lx is not None and ly is not None:
                label_pt[iso2] = (float(ly), float(lx))
        slim["features"].append({
            "type": "Feature",
            "properties": {"iso_a2": iso2, "name": name, "continent": cont},
            "geometry": simplify_geometry(feat.get("geometry"), GEOJSON_SIMPLIFY_TOL),
        })
    reassign_crimea_to_ukraine(slim)
    with open(GEOJSON_PATH, "w", encoding="utf-8") as f:
        json.dump(slim, f, separators=(",", ":"))
    log(f"wrote slim geojson: {len(slim['features'])} features ({os.path.getsize(GEOJSON_PATH):,} bytes)")

    # ---- countries ----
    with open(os.path.join(HERE, "wikidata-country-facts.json"), encoding="utf-8") as f:
        country_facts_document = json.load(f)
    country_facts = {
        row["iso"].upper(): row for row in country_facts_document.get("countries", [])
    }
    with open(os.path.join(HERE, "capital-airports.json"), encoding="utf-8") as f:
        capital_airport_document = json.load(f)
    capital_airports = {
        row["iso2"].upper(): row for row in capital_airport_document.get("entries", [])
    }
    countries = {}
    iso2_to_iso3 = {}
    with open(os.path.join(CACHE, "countryInfo.txt"), encoding="utf-8") as f:
        for line in f:
            if line.startswith("#") or not line.strip():
                continue
            c = line.rstrip("\n").split("\t")
            if len(c) < 17:
                continue
            iso2, iso3, m49, name, area, pop, cont = c[0], c[1], c[2], c[4], c[6], c[7], c[8]
            if not iso2:
                continue
            capital, tld = c[5], c[9]
            currency_code, currency_name, calling_code, languages = c[10], c[11], c[12], c[15]
            extra = country_facts.get(iso2, {})
            capital_reference = capital_airports.get(iso2)
            if not capital_reference:
                raise RuntimeError(f"capital-airports.json is missing country {iso2}")
            # Preserve an explicit no-capital result as NULL. Falling back to GeoNames' empty
            # string makes the snapshot and bundled facts disagree and weakens the release gate.
            capital = capital_reference.get("capital")
            lat, lon = label_pt.get(iso2, (None, None))
            try:
                pop = int(pop)
            except ValueError:
                pop = 0
            try:
                area = float(area)
            except ValueError:
                area = 0
            countries[iso2] = name
            iso2_to_iso3[iso2] = iso3
            db.execute("""
                INSERT OR REPLACE INTO country(
                    iso2, iso3, name, continent_code, un_m49, population, area_km2, lat, lon,
                    capital, capital_city_id, capital_airport_iata,
                    capital_airport_passengers, capital_airport_passenger_year,
                    capital_airport_distance_km, capital_airport_basis,
                    tld, currency_code, currency_name, calling_code, languages,
                    driving_side, emergency_json, voltages_json, frequencies_json, plugs_json
                ) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            """, (
                iso2, iso3, name, cont, m49, pop, area, lat, lon,
                capital, capital_reference.get("capitalGeoNamesID"),
                capital_reference.get("airportIATA"),
                capital_reference.get("annualPassengers"),
                capital_reference.get("passengerYear"),
                capital_reference.get("airportDistanceKM"),
                capital_reference.get("selectionBasis"),
                tld, currency_code, currency_name, calling_code, languages,
                extra.get("driving"), json.dumps(extra.get("emergency", []), separators=(",", ":")),
                json.dumps(extra.get("voltages", []), separators=(",", ":")),
                json.dumps(extra.get("frequencies", []), separators=(",", ":")),
                json.dumps(extra.get("plugs", []), separators=(",", ":"))
            ))
            add_search(db, name=name, terms=ascii_terms(name, iso2, iso3), id=iso2,
                       kind="country", subtitle=CONTINENTS.get(cont, ""), iso2=iso2,
                       continent_code=cont, lat=lat, lon=lon,
                       importance=IMP_COUNTRY_BASE + pop)
    log(f"countries: {len(countries)}")

    # ---- regions (admin1) ----
    regions = {}
    with open(os.path.join(CACHE, "admin1CodesASCII.txt"), encoding="utf-8") as f:
        for line in f:
            c = line.rstrip("\n").split("\t")
            if len(c) < 2 or "." not in c[0]:
                continue
            code, name = c[0], c[1]
            iso2 = code.split(".")[0]
            admin1 = code.split(".", 1)[1]
            regions[code] = (name, iso2)
            db.execute("INSERT OR REPLACE INTO region VALUES (?,?,?,?,?,?)",
                       (code, iso2, admin1, name, None, None))
    log(f"regions: {len(regions)}")

    # ---- cities ----
    region_acc = {}  # region_code -> [sum_lat, sum_lon, n]
    n_cities = 0
    with zipfile.ZipFile(os.path.join(CACHE, "cities500.zip")) as z:
        with z.open("cities500.txt") as raw:
            for line in io.TextIOWrapper(raw, encoding="utf-8"):
                c = line.rstrip("\n").split("\t")
                if len(c) < 15:
                    continue
                gid, name, asciiname, alts = c[0], c[1], c[2], c[3]
                lat, lon = float(c[4]), float(c[5])
                iso2, admin1, pop = c[8], c[10], c[14]
                time_zone = c[17] if len(c) > 17 else ""
                try:
                    pop = int(pop)
                except ValueError:
                    pop = 0
                region_code = f"{iso2}.{admin1}" if iso2 and admin1 else ""
                db.execute("INSERT OR REPLACE INTO city(id,name,country_iso2,region_code,lat,lon,population) "
                           "VALUES (?,?,?,?,?,?,?)",
                           (gid, name, iso2, region_code, lat, lon, pop))
                if time_zone:
                    db.execute("INSERT OR REPLACE INTO city_timezone(id,time_zone) VALUES (?,?)",
                               (int(gid), time_zone))
                if region_code in regions:
                    a = region_acc.setdefault(region_code, [0.0, 0.0, 0])
                    a[0] += lat; a[1] += lon; a[2] += 1
                rname = regions.get(region_code, (None, None))[0]
                cname = countries.get(iso2, "")
                subtitle = ", ".join(x for x in (rname, cname) if x)
                # Index foreign-language exonyms (alts) only for major cities; the long tail of small
                # towns indexes name + asciiname only, to keep the FTS index from ballooning ~7x.
                add_search(db, name=name, terms=ascii_terms(name, asciiname, extra_csv=(alts if pop >= 15000 else "")),
                           id=gid, kind="city", subtitle=subtitle, iso2=iso2,
                           region_code=region_code, lat=lat, lon=lon, importance=max(pop, 1))
                n_cities += 1

    # A reviewed administrative capital can fall below GeoNames' cities500 population cutoff.
    # Add only those exact snapshot rows so stable capital lookup never degrades to a name search.
    bundled_city_ids = {str(row[0]) for row in db.execute("SELECT id FROM city")}
    for capital_reference in capital_airports.values():
        gid = capital_reference.get("capitalGeoNamesID")
        if gid is None or str(gid) in bundled_city_ids:
            continue
        iso2 = capital_reference["iso2"]
        name = capital_reference.get("capital")
        lat = capital_reference.get("capitalLatitude")
        lon = capital_reference.get("capitalLongitude")
        time_zone = capital_reference.get("capitalTimeZone")
        population = int(capital_reference.get("capitalPopulation") or 0)
        if not name or lat is None or lon is None or not time_zone:
            raise RuntimeError(f"capital snapshot lacks fields needed to bundle {iso2}/{gid}")
        db.execute(
            "INSERT INTO city(id,name,country_iso2,region_code,lat,lon,population) "
            "VALUES (?,?,?,?,?,?,?)",
            (str(gid), name, iso2, "", lat, lon, population))
        db.execute("INSERT INTO city_timezone(id,time_zone) VALUES (?,?)", (int(gid), time_zone))
        add_search(db, name=name, terms=ascii_terms(name), id=str(gid), kind="city",
                   subtitle=countries.get(iso2, ""), iso2=iso2, lat=lat, lon=lon,
                   importance=max(population, 1))
        bundled_city_ids.add(str(gid))
        n_cities += 1
    log(f"cities: {n_cities}")

    # region centroids from their cities + region search rows
    for code, (name, iso2) in regions.items():
        lat = lon = None
        if code in region_acc:
            a = region_acc[code]
            lat, lon = a[0] / a[2], a[1] / a[2]
            db.execute("UPDATE region SET lat=?, lon=? WHERE id=?", (lat, lon, code))
        cname = countries.get(iso2, "")
        add_search(db, name=name, terms=ascii_terms(name), id=code, kind="region",
                   subtitle=cname, iso2=iso2, region_code=code, lat=lat, lon=lon,
                   importance=IMP_REGION)

    # ---- airports (large + medium, plus small with scheduled passenger service; IATA only) ----
    n_air = insert_airports(db, countries, select_airports(
        os.path.join(CACHE, "airports.csv"), load_scheduled_corrections()))
    log(f"airports: {n_air}")

    # The reviewed snapshot is a release gate, not a best-effort hint. A stale city or airport ID
    # must fail the build instead of silently falling back to the old nearest-airfield behavior.
    missing_capitals = db.execute("""
        SELECT iso2, capital_city_id FROM country
        WHERE capital_city_id IS NOT NULL
          AND NOT EXISTS (SELECT 1 FROM city WHERE city.id = country.capital_city_id)
    """).fetchall()
    missing_airports = db.execute("""
        SELECT iso2, capital_airport_iata FROM country
        WHERE capital_airport_iata IS NOT NULL
          AND NOT EXISTS (SELECT 1 FROM airport WHERE airport.iata = country.capital_airport_iata)
    """).fetchall()
    if missing_capitals or missing_airports:
        raise RuntimeError(
            f"capital-airport snapshot references missing rows: "
            f"capitals={missing_capitals}, airports={missing_airports}")
    mapped_airports = db.execute(
        "SELECT COUNT(*) FROM country WHERE capital_airport_iata IS NOT NULL").fetchone()[0]
    log(f"capital gateways: {mapped_airports}/{len(countries)} reviewed mappings")

    # ---- rarity (off the beaten path) ----
    compute_rarity(db, iso2_to_iso3)

    # continent search rows
    for code, name in CONTINENTS.items():
        add_search(db, name=name, terms=name, id=code, kind="continent",
                   subtitle="Continent", continent_code=code, importance=IMP_CONTINENT)

    db.execute("INSERT INTO search(search) VALUES('optimize')")
    build_prefix_results(db)
    build_clock_catalog(db)
    build_clock_search(db)
    db.commit()
    db.isolation_level = None  # autocommit, so VACUUM is not inside a transaction
    db.execute("VACUUM")
    db.isolation_level = ""

    # quick sanity
    for kind in ("continent", "country", "region", "city", "airport"):
        n = db.execute("SELECT COUNT(*) FROM search WHERE kind=?", (kind,)).fetchone()[0]
        log(f"  search rows [{kind}]: {n}")
    db.close()
    log(f"wrote {DB_PATH} ({os.path.getsize(DB_PATH):,} bytes)")


if __name__ == "__main__":
    import sys
    if sys.argv[1:] == ["--add-missing-airports"]:
        add_missing_airports()
    elif sys.argv[1:] == ["--prefix-results"]:
        rebuild_prefix_results()
    else:
        build()
    log("done.")
