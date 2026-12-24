#!/usr/bin/env python3
"""Refresh Mapsake's bundled Parks & Heritage facts from Wikidata's CC0 API.

Legacy source entries keep their shipped IDs and coordinates so an update can never orphan a
user's manual mark. New entries use the Wikidata entity ID as their stable catalog identity.
"""

from __future__ import annotations

import json
import re
import sys
import time
import urllib.parse
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SWIFT = ROOT / "Mapsake/Mapsake/Features/Add/FeaturedDestinationsView.swift"
OUTPUT = ROOT / "Mapsake/Mapsake/Resources/featured-destinations.json"
CACHE = Path(__file__).with_name("wikidata-cache.json")
API = "https://www.wikidata.org/w/api.php"
USER_AGENT = "MapsakeDestinationRefresh/1.0 (https://mapsake.app)"

# Search labels are not globally unique. Keep explicit reviewed disambiguations close to the
# source list so a refresh cannot silently attach a destination to the wrong country.
QID_OVERRIDES = {
    ("Volcanoes National Park", "RW"): "Q932736",
}

# Reviewed authoritative facts for legacy entries whose catalog labels do not resolve cleanly in
# Wikidata search. Applying these before network/cache lookup keeps offline refreshes deterministic.
FACT_OVERRIDES = {
    "ch-jungfrau": {
        "continentCode": "EU", "establishedYear": 2001, "areaSquareKilometers": 824,
        "website": "https://whc.unesco.org/en/list/1037/", "websiteKind": "unesco",
    },
    "de-museum-island": {
        "continentCode": "EU", "establishedYear": 1999,
        "website": "https://whc.unesco.org/en/list/896/", "websiteKind": "unesco",
    },
}

# Deliberately deeper in North America, Europe, East Asia, and Oceania. Existing entries are read
# from Swift below; this list supplements them without changing any already-shipped identifier.
ADDITIONS = [
    # North America
    ("Sequoia National Park", "US", "nationalPark"), ("Redwood National and State Parks", "US", "nationalPark"),
    ("Death Valley National Park", "US", "nationalPark"), ("Canyonlands National Park", "US", "nationalPark"),
    ("Capitol Reef National Park", "US", "nationalPark"), ("Mount Rainier National Park", "US", "nationalPark"),
    ("North Cascades National Park", "US", "nationalPark"), ("Shenandoah National Park", "US", "nationalPark"),
    ("Badlands National Park", "US", "nationalPark"), ("Mesa Verde National Park", "US", "nationalPark"),
    ("Yoho National Park", "CA", "nationalPark"), ("Waterton Lakes National Park", "CA", "nationalPark"),
    ("Prince Albert National Park", "CA", "nationalPark"), ("Riding Mountain National Park", "CA", "nationalPark"),
    ("Gwaii Haanas National Park Reserve and Haida Heritage Site", "CA", "nationalPark"),
    ("Sian Ka'an", "MX", "worldHeritage"), ("Palenque", "MX", "worldHeritage"),
    ("Chichen Itza", "MX", "worldHeritage"), ("Tikal National Park", "GT", "nationalPark"),
    ("Cocos Island National Park", "CR", "nationalPark"),
    # Europe
    ("Saxon Switzerland National Park", "DE", "nationalPark"), ("Berchtesgaden National Park", "DE", "nationalPark"),
    ("Black Forest National Park", "DE", "nationalPark"), ("Wadden Sea", "DE", "worldHeritage"),
    ("Ecrins National Park", "FR", "nationalPark"), ("Calanques National Park", "FR", "nationalPark"),
    ("Vanoise National Park", "FR", "nationalPark"), ("Eryri National Park", "GB", "nationalPark"),
    ("Cairngorms National Park", "GB", "nationalPark"), ("Peak District National Park", "GB", "nationalPark"),
    ("Jotunheimen National Park", "NO", "nationalPark"), ("Rondane National Park", "NO", "nationalPark"),
    ("Abisko National Park", "SE", "nationalPark"), ("Oulanka National Park", "FI", "nationalPark"),
    ("Gran Paradiso National Park", "IT", "nationalPark"), ("Cinque Terre National Park", "IT", "nationalPark"),
    ("Stelvio National Park", "IT", "nationalPark"), ("Picos de Europa National Park", "ES", "nationalPark"),
    ("Ordesa y Monte Perdido National Park", "ES", "nationalPark"), ("Donana National Park", "ES", "nationalPark"),
    ("Triglav National Park", "SI", "nationalPark"), ("Durmitor", "ME", "worldHeritage"),
    ("Rila National Park", "BG", "nationalPark"), ("Pirin National Park", "BG", "nationalPark"),
    ("Retezat National Park", "RO", "nationalPark"), ("Samaria Gorge", "GR", "nationalPark"),
    ("Tatra National Park, Poland", "PL", "nationalPark"), ("Bohemian Switzerland National Park", "CZ", "nationalPark"),
    ("Hoge Veluwe National Park", "NL", "nationalPark"), ("Killarney National Park", "IE", "nationalPark"),
    # East Asia
    ("Jiuzhaigou Valley", "CN", "worldHeritage"), ("Huangshan", "CN", "worldHeritage"),
    ("Great Wall of China", "CN", "worldHeritage"), ("Forbidden City", "CN", "worldHeritage"),
    ("Potala Palace", "CN", "worldHeritage"), ("Mount Emei", "CN", "worldHeritage"),
    ("Three Parallel Rivers of Yunnan Protected Areas", "CN", "worldHeritage"),
    ("Sanjiangyuan National Park", "CN", "nationalPark"),
    ("Fuji-Hakone-Izu National Park", "JP", "nationalPark"), ("Daisetsuzan National Park", "JP", "nationalPark"),
    ("Shiretoko National Park", "JP", "nationalPark"), ("Nikko National Park", "JP", "nationalPark"),
    ("Yakushima National Park", "JP", "nationalPark"), ("Setonaikai National Park", "JP", "nationalPark"),
    ("Ogasawara National Park", "JP", "nationalPark"), ("Aso Kuju National Park", "JP", "nationalPark"),
    ("Seoraksan National Park", "KR", "nationalPark"), ("Hallasan National Park", "KR", "nationalPark"),
    ("Jirisan National Park", "KR", "nationalPark"), ("Gyeongju Historic Areas", "KR", "worldHeritage"),
    ("Jeju Volcanic Island and Lava Tubes", "KR", "worldHeritage"),
    ("Gorkhi-Terelj National Park", "MN", "nationalPark"), ("Altai Tavan Bogd National Park", "MN", "nationalPark"),
    ("Taroko National Park", "TW", "nationalPark"), ("Yushan National Park", "TW", "nationalPark"),
    # Oceania
    ("Kakadu National Park", "AU", "nationalPark"), ("Daintree National Park", "AU", "nationalPark"),
    ("Blue Mountains National Park", "AU", "nationalPark"), ("Kosciuszko National Park", "AU", "nationalPark"),
    ("Cradle Mountain-Lake St Clair National Park", "AU", "nationalPark"),
    ("Purnululu National Park", "AU", "nationalPark"), ("Ningaloo Coast", "AU", "worldHeritage"),
    ("K'gari", "AU", "worldHeritage"), ("Royal National Park", "AU", "nationalPark"),
    ("Grampians National Park", "AU", "nationalPark"), ("Tongariro National Park", "NZ", "nationalPark"),
    ("Abel Tasman National Park", "NZ", "nationalPark"), ("Aoraki / Mount Cook National Park", "NZ", "nationalPark"),
    ("Fiordland National Park", "NZ", "nationalPark"), ("Mount Aspiring National Park", "NZ", "nationalPark"),
    ("Rakiura National Park", "NZ", "nationalPark"), ("Egmont National Park", "NZ", "nationalPark"),
    ("Arthur's Pass National Park", "NZ", "nationalPark"), ("Kahurangi National Park", "NZ", "nationalPark"),
    ("Hawaii Volcanoes National Park", "US", "nationalPark"), ("Haleakala National Park", "US", "nationalPark"),
    ("Rock Islands Southern Lagoon", "PW", "worldHeritage"), ("Lorentz National Park", "ID", "nationalPark"),
    ("Kuk Early Agricultural Site", "PG", "worldHeritage"), ("Nan Madol", "FM", "worldHeritage"),
    # Notable coverage elsewhere
    ("Kruger National Park", "ZA", "nationalPark"), ("Table Mountain National Park", "ZA", "nationalPark"),
    ("Etosha National Park", "NA", "nationalPark"), ("Chobe National Park", "BW", "nationalPark"),
    ("Bwindi Impenetrable National Park", "UG", "nationalPark"), ("Volcanoes National Park", "RW", "nationalPark"),
    ("Simien Mountains National Park", "ET", "nationalPark"), ("Virunga National Park", "CD", "nationalPark"),
    ("Torres del Paine National Park", "CL", "nationalPark"), ("Los Glaciares National Park", "AR", "nationalPark"),
    ("Manu National Park", "PE", "nationalPark"), ("Tayrona National Natural Park", "CO", "nationalPark"),
    ("Canaima National Park", "VE", "nationalPark"), ("Chapada Diamantina National Park", "BR", "nationalPark"),
    ("Kaziranga National Park", "IN", "nationalPark"), ("Sundarbans National Park", "IN", "nationalPark"),
    ("Khao Sok National Park", "TH", "nationalPark"), ("Gunung Mulu National Park", "MY", "nationalPark"),
    ("Tubbataha Reefs Natural Park", "PH", "nationalPark"), ("Göreme National Park", "TR", "nationalPark"),
]

CONTINENT = {
    "US": "NA", "CA": "NA", "MX": "NA", "GT": "NA", "CR": "NA",
    "DE": "EU", "FR": "EU", "GB": "EU", "NO": "EU", "SE": "EU", "FI": "EU", "IT": "EU",
    "ES": "EU", "SI": "EU", "ME": "EU", "BG": "EU", "RO": "EU", "GR": "EU", "PL": "EU",
    "CZ": "EU", "NL": "EU", "IE": "EU", "HR": "EU", "IS": "EU", "CH": "EU", "PT": "EU",
    "CN": "AS", "JP": "AS", "KR": "AS", "MN": "AS", "TW": "AS", "IN": "AS", "TH": "AS",
    "MY": "AS", "PH": "AS", "TR": "AS", "ID": "AS", "KH": "AS", "VN": "AS", "NP": "AS", "JO": "AS",
    "AU": "OC", "NZ": "OC", "PW": "OC", "PG": "OC", "FM": "OC",
    "ZA": "AF", "NA": "AF", "BW": "AF", "UG": "AF", "RW": "AF", "ET": "AF", "CD": "AF", "TZ": "AF",
    "CL": "SA", "AR": "SA", "PE": "SA", "CO": "SA", "VE": "SA", "BR": "SA", "EC": "SA",
}


def request(params: dict[str, str]) -> dict:
    url = API + "?" + urllib.parse.urlencode({"format": "json", "origin": "*", **params})
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    for attempt in range(5):
        try:
            with urllib.request.urlopen(req, timeout=30) as response:
                result = json.load(response)
            time.sleep(0.35)
            return result
        except urllib.error.HTTPError as error:
            if error.code != 429 or attempt == 4:
                raise
            time.sleep(2 ** attempt)
    raise RuntimeError("unreachable")


def legacy_entries() -> list[dict]:
    pattern = re.compile(
        r'\.init\(id: "([^"]+)", name: "([^"]+)", countryISO2: "([A-Z]{2})", '
        r'latitude: (-?[0-9.]+), longitude: (-?[0-9.]+), kind: \.([A-Za-z]+)\)')
    return [{"id": m.group(1), "name": m.group(2), "countryISO2": m.group(3),
             "latitude": float(m.group(4)), "longitude": float(m.group(5)), "kind": m.group(6)}
            for m in pattern.finditer(SWIFT.read_text())]


def value(claim: dict):
    return claim.get("mainsnak", {}).get("datavalue", {}).get("value")


def first_claim(entity: dict, prop: str):
    claims = entity.get("claims", {}).get(prop, [])
    preferred = [c for c in claims if c.get("rank") == "preferred"] or claims
    return value(preferred[0]) if preferred else None


def area_km2(entity: dict) -> float | None:
    units = {
        "http://www.wikidata.org/entity/Q712226": 1.0,
        "http://www.wikidata.org/entity/Q35852": 0.01,
        "http://www.wikidata.org/entity/Q25343": 0.000001,
        "http://www.wikidata.org/entity/Q81292": 0.0040468564224,
    }
    candidates = []
    for claim in entity.get("claims", {}).get("P2046", []):
        raw = value(claim)
        if not isinstance(raw, dict) or raw.get("unit") not in units:
            continue
        try:
            candidates.append(float(raw["amount"]) * units[raw["unit"]])
        except (KeyError, ValueError):
            pass
    return min((x for x in candidates if x > 0), default=None)


def resolve(seed: dict, cache: dict) -> dict | None:
    if seed.get("id") in FACT_OVERRIDES:
        return {**seed, **FACT_OVERRIDES[seed["id"]]}
    key = f'{seed["name"]}|{seed["countryISO2"]}'
    cached = cache.get(key)
    if cached:
        return {**seed, **cached}
    search = request({"action": "wbsearchentities", "language": "en", "type": "item",
                      "limit": "5", "search": seed["name"]}).get("search", [])
    if not search:
        print(f"warning: no Wikidata result for {key}", file=sys.stderr)
        return None if "latitude" not in seed else seed
    qid = QID_OVERRIDES.get((seed["name"], seed["countryISO2"]), search[0]["id"])
    entity = request({"action": "wbgetentities", "ids": qid, "languages": "en",
                      "props": "claims|labels"})["entities"][qid]
    coordinate = first_claim(entity, "P625")
    if isinstance(coordinate, dict):
        latitude, longitude = coordinate.get("latitude"), coordinate.get("longitude")
    else:
        latitude = longitude = None
    inception = first_claim(entity, "P571")
    year = None
    if isinstance(inception, dict):
        match = re.match(r"\+?(\d{1,4})-", inception.get("time", ""))
        if match and int(match.group(1)) > 0:
            year = int(match.group(1))
    official = first_claim(entity, "P856")
    unesco = first_claim(entity, "P757")
    if official:
        website, website_kind = official, "official"
    elif unesco:
        website, website_kind = f"https://whc.unesco.org/en/list/{unesco}", "unesco"
    else:
        website, website_kind = f"https://www.wikidata.org/wiki/{qid}", "reference"
    facts = {
        "id": seed.get("id", f"wd-{qid}"), "wikidataID": qid,
        "latitude": seed.get("latitude", latitude), "longitude": seed.get("longitude", longitude),
        "establishedYear": year, "areaSquareKilometers": area_km2(entity),
        "website": website, "websiteKind": website_kind,
        "continentCode": CONTINENT.get(seed["countryISO2"]),
    }
    facts = {k: v for k, v in facts.items() if v is not None}
    cache[key] = facts
    return {**seed, **facts}


def main() -> None:
    cache = json.loads(CACHE.read_text()) if CACHE.exists() else {}
    legacy = legacy_entries()
    seeds = legacy + [{"name": name, "countryISO2": country, "kind": kind}
                      for name, country, kind in ADDITIONS]
    seen = set()
    output = []
    for seed in seeds:
        logical = (seed["name"].casefold(), seed["countryISO2"])
        if logical in seen:
            continue
        seen.add(logical)
        try:
            item = resolve(seed, cache)
        except Exception as error:
            print(f"warning: {logical}: {error}", file=sys.stderr)
            item = seed if "latitude" in seed else None
        if item and item.get("latitude") is not None and item.get("longitude") is not None:
            item["continentCode"] = item.get("continentCode") or CONTINENT.get(item["countryISO2"])
            if item.get("website", "").startswith("http://"):
                item["website"] = "https://" + item["website"][7:]
            output.append(item)
        CACHE.write_text(json.dumps(cache, indent=2, sort_keys=True) + "\n")
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_text(json.dumps(output, ensure_ascii=False, indent=2, sort_keys=True) + "\n")
    print(f"wrote {len(output)} destinations to {OUTPUT}")


if __name__ == "__main__":
    main()
