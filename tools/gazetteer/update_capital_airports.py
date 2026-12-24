#!/usr/bin/env python3
"""Refresh Mapsake's reviewed capital-to-passenger-airport snapshot.

The app never ranks airports at runtime. This tool combines the committed GeoNames and
OurAirports inputs with annual passenger statements from Wikidata, then writes a deterministic
snapshot for review and bundling. Monthly patronage statements are deliberately excluded.

Selection policy:
  * Resolve each GeoNames country capital to a GeoNames PPLC city.
  * Consider scheduled large/medium airports in the same country within 110 km.
  * Pick the candidate with the greatest latest annual passenger count.
  * If traffic is unavailable for every candidate, prefer a large scheduled airport, then distance.
  * Keep explicit, documented exceptions for microstates, parent-territory airports, historical
    ISO codes, and places without a public passenger airport.

Run from the repository root:
    python3 tools/gazetteer/update_capital_airports.py
"""

from __future__ import annotations

import csv
import datetime as dt
import io
import json
import math
import os
import re
import time
import unicodedata
import urllib.parse
import urllib.request
import zipfile
from collections import defaultdict


HERE = os.path.dirname(os.path.abspath(__file__))
CACHE = os.path.join(HERE, "cache")
OUTPUT = os.path.join(HERE, "capital-airports.json")
CAPITAL_RADIUS_KM = 110.0
USER_AGENT = "MapsakeCapitalAirportAudit/1.0 (https://mapsake.app)"

# GeoNames countryInfo retains two dissolved ISO codes for compatibility. Palau's entry still
# names Melekeok State instead of the current capital, Ngerulmud. Resolve all three explicitly to
# the correct committed GeoNames city row so existing users keep useful reference information.
CAPITAL_CITY_ID_OVERRIDES = {
    "AN": "3513090",  # Willemstad, now CW
    "CS": "792680",   # Belgrade, now RS
    "LK": "1238992",  # Sri Jayewardenepura Kotte, administrative capital
    "PW": "8063361",  # Ngerulmud
}

# King Edward Point is the administrative centre of South Georgia and the South Sandwich Islands,
# but its population is below the cities500 cutoff. Keep the official GeoNames record in the
# reviewed snapshot and let build_gazetteer.py add that one missing capital to the bundled database.
MANUAL_CAPITALS = {
    "GS": {
        "id": "3426414",
        "name": "King Edward Point",
        "asciiName": "King Edward Point",
        "alternateNames": "",
        "latitude": -54.28298,
        "longitude": -36.49398,
        "countryISO2": "GS",
        "featureCode": "PPLA",
        "population": 22,
        "timeZone": "Atlantic/South_Georgia",
        "capitalReferenceURL": "https://gov.gs/south-georgia-heritage-stamp-release/",
    },
}

# Prefer current or locally standard spellings when the GeoNames canonical city label is a legacy
# English variant, while retaining the stable GeoNames ID and coordinate underneath.
CAPITAL_DISPLAY_NAME_OVERRIDES = {
    "IO": "Diego Garcia",
    "KZ": "Astana",
    "MN": "Ulaanbaatar",
    "PW": "Ngerulmud",
}

# These places do not have a same-country scheduled gateway that represents how passengers reach
# the capital. Values were reviewed individually. The two historical codes preserve compatibility.
AIRPORT_OVERRIDES = {
    "AD": {"iata": "BCN", "note": "cross-border passenger gateway for airport-free Andorra"},
    "AN": {"iata": "CUR", "note": "historical-code gateway for Willemstad"},
    "AO": {
        "iata": "NBJ",
        "note": "current Luanda international gateway after TAAG transferred international service",
        "referenceURL": "https://mintrans.gov.ao/web/noticias/taag-inaugura-operacao-de-voo-intercontinental-de-passageiros-no-aiaan",
    },
    "AX": {"iata": "MHQ", "note": "parent-country airport serving Mariehamn"},
    "CS": {"iata": "BEG", "note": "historical-code gateway for Belgrade"},
    "FJ": {
        "iata": "NAN",
        "note": "Fiji's principal international passenger gateway serving Suva",
        "referenceURL": "https://parliament.gov.fj/wp-content/uploads/2026/03/15Fiji-Airports-Annual-Report-2024.pdf",
    },
    "GQ": {"iata": "GEM", "note": "scheduled gateway nearest the new 2026 capital, Ciudad de la Paz"},
    "HN": {
        "iata": "XPL",
        "note": "current international passenger gateway serving Tegucigalpa",
        "referenceURL": "https://palmerolaairport.com/en/about-us/",
    },
    "LI": {"iata": "ZRH", "note": "cross-border passenger gateway for airport-free Liechtenstein"},
    "MC": {"iata": "NCE", "note": "cross-border passenger gateway for airport-free Monaco"},
    "SJ": {"iata": "LYR", "note": "parent-country airport serving Longyearbyen"},
    "SM": {"iata": "BLQ", "note": "highest-volume regional gateway for airport-free San Marino"},
    "SN": {
        "iata": "DSS",
        "note": "current Dakar passenger gateway after the former airport became military",
        "referenceURL": "https://aim.asecna.aero/html/eAIP/FR-_13GEN-1.6-01-fr-FR.html",
    },
    "UA": {
        "iata": "KBP",
        "note": "principal Kyiv passenger gateway by the latest full pre-closure annual traffic",
        "referenceURL": "https://kbp.aero/en/news/passenger-flow-boryspil-international-airport-amounted-9-4-million-results-2021/",
    },
    "VA": {"iata": "FCO", "note": "cross-border passenger gateway for airport-free Vatican City"},
}

# An official total takes precedence when the open knowledge graph has a newer value for a smaller
# competing airport but has not yet imported the corresponding year for the larger one.
REVIEWED_TRAFFIC_OVERRIDES = {
    "PEK": {
        "wikidataID": "Q32190",
        "passengers": 70_742_712,
        "year": 2025,
        "referenceURL": "https://www.caac.gov.cn/PHONE/XXGK_17/XXGK/TJSJ/202602/P020260226360830390937.xlsx",
    },
}

# Do not invent a gateway where public passenger access does not exist or is politically
# conditional. In particular, Diego Garcia's airfield is military, and the Palestinian territories
# have no operating airport whose use Mapsake can safely characterize as their capital airport.
NO_PUBLIC_PASSENGER_AIRPORT = {
    "GS": "no public passenger airport",
    "IO": "military airfield only, no public passenger airport",
    "PN": "no airport",
    "PS": "no operating domestic passenger airport",
    "TF": "no public passenger airport near Port-aux-Francais",
}

HISTORICAL_CODES = {"AN", "CS"}


def normalized(value: str | None) -> str:
    folded = unicodedata.normalize("NFKD", value or "")
    ascii_value = folded.encode("ascii", "ignore").decode("ascii")
    return (
        ascii_value.casefold()
        .replace(".", "")
        .replace("-", " ")
        .replace("'", "")
        .strip()
    )


def distance_km(a: tuple[float, float], b: tuple[float, float]) -> float:
    lat1, lon1 = map(math.radians, a)
    lat2, lon2 = map(math.radians, b)
    dlat, dlon = lat2 - lat1, lon2 - lon1
    value = (
        math.sin(dlat / 2) ** 2
        + math.cos(lat1) * math.cos(lat2) * math.sin(dlon / 2) ** 2
    )
    return 6371.0 * 2 * math.asin(math.sqrt(value))


def load_countries() -> list[dict]:
    rows = []
    with open(os.path.join(CACHE, "countryInfo.txt"), encoding="utf-8") as source:
        for line in source:
            if line.startswith("#") or not line.strip():
                continue
            columns = line.rstrip("\n").split("\t")
            if len(columns) >= 17:
                rows.append(
                    {
                        "iso2": columns[0],
                        "country": columns[4],
                        "sourceCapital": columns[5].strip(),
                    }
                )
    return rows


def load_cities() -> tuple[dict[str, list[dict]], dict[str, dict]]:
    by_country: dict[str, list[dict]] = defaultdict(list)
    by_id: dict[str, dict] = {}
    with zipfile.ZipFile(os.path.join(CACHE, "cities500.zip")) as archive:
        with archive.open("cities500.txt") as raw:
            for line in io.TextIOWrapper(raw, encoding="utf-8"):
                columns = line.rstrip("\n").split("\t")
                if len(columns) < 18:
                    continue
                city = {
                    "id": columns[0],
                    "name": columns[1],
                    "asciiName": columns[2],
                    "alternateNames": columns[3],
                    "latitude": float(columns[4]),
                    "longitude": float(columns[5]),
                    "countryISO2": columns[8],
                    "featureCode": columns[7],
                    "population": int(columns[14] or 0),
                    "timeZone": columns[17],
                }
                by_country[city["countryISO2"]].append(city)
                by_id[city["id"]] = city
    return by_country, by_id


def resolve_capital(
    country: dict, cities_by_country: dict[str, list[dict]], cities_by_id: dict[str, dict]
) -> dict | None:
    iso2 = country["iso2"]
    source_name = country["sourceCapital"]
    if iso2 in MANUAL_CAPITALS:
        return MANUAL_CAPITALS[iso2]
    if not source_name:
        return None
    if iso2 in CAPITAL_CITY_ID_OVERRIDES:
        return cities_by_id[CAPITAL_CITY_ID_OVERRIDES[iso2]]

    target = normalized(source_name)
    matches = []
    for city in cities_by_country.get(iso2, []):
        variants = {normalized(city["name"]), normalized(city["asciiName"])}
        variants.update(normalized(value) for value in city["alternateNames"].split(","))
        if target in variants:
            matches.append(city)
    if not matches:
        raise RuntimeError(f"No GeoNames capital match for {iso2} {source_name!r}")
    return max(
        matches,
        key=lambda city: (city["featureCode"] == "PPLC", city["population"], city["id"]),
    )


def load_airports() -> tuple[list[dict], dict[str, dict]]:
    airports = []
    with open(os.path.join(CACHE, "airports.csv"), encoding="utf-8") as source:
        for row in csv.DictReader(source):
            iata = (row.get("iata_code") or "").strip()
            if row.get("type") not in {"large_airport", "medium_airport"} or len(iata) != 3:
                continue
            try:
                latitude = float(row["latitude_deg"])
                longitude = float(row["longitude_deg"])
            except (KeyError, ValueError):
                continue
            airports.append(
                {
                    "iata": iata,
                    "name": row.get("name") or "",
                    "countryISO2": (row.get("iso_country") or "").strip(),
                    "municipality": (row.get("municipality") or "").strip(),
                    "type": row["type"],
                    "scheduledService": row.get("scheduled_service") == "yes",
                    "latitude": latitude,
                    "longitude": longitude,
                }
            )
    return airports, {airport["iata"]: airport for airport in airports}


def wikidata(query: str) -> dict:
    url = "https://query.wikidata.org/sparql?" + urllib.parse.urlencode(
        {"query": query, "format": "json"}
    )
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    for attempt in range(5):
        try:
            with urllib.request.urlopen(request, timeout=120) as response:
                return json.load(response)
        except Exception:
            if attempt == 4:
                raise
            time.sleep(2**attempt)
    raise AssertionError("unreachable")


def latest_annual_traffic(iata_codes: set[str]) -> dict[str, dict]:
    results: dict[str, list[dict]] = defaultdict(list)
    codes = sorted(iata_codes)
    for offset in range(0, len(codes), 30):
        batch = codes[offset : offset + 30]
        values = " ".join(json.dumps(code) for code in batch)
        query = f"""
        SELECT ?iata ?airport ?airportLabel ?passengers ?date ?sourceURL WHERE {{
          {{ SELECT ?iata (MAX(?dateInner) AS ?latest) WHERE {{
            VALUES ?iata {{ {values} }}
            ?airportInner wdt:P238 ?iata; p:P3872 ?statementInner.
            ?statementInner pqv:P585 ?dateValueInner.
            ?dateValueInner wikibase:timeValue ?dateInner;
                            wikibase:timePrecision ?precisionInner.
            FILTER(?precisionInner = 9)
          }} GROUP BY ?iata }}
          ?airport wdt:P238 ?iata; p:P3872 ?statement.
          ?statement ps:P3872 ?passengers; pqv:P585 ?dateValue.
          ?dateValue wikibase:timeValue ?date; wikibase:timePrecision ?precision.
          FILTER(?precision = 9 && ?date = ?latest)
          OPTIONAL {{ ?statement prov:wasDerivedFrom/pr:P854 ?sourceURL. }}
          SERVICE wikibase:label {{ bd:serviceParam wikibase:language "en". }}
        }}
        """
        for binding in wikidata(query)["results"]["bindings"]:
            item = {key: value["value"] for key, value in binding.items()}
            item["passengers"] = int(float(item["passengers"]))
            item["year"] = int(item["date"][:4])
            results[item["iata"]].append(item)
        print(f"traffic {min(offset + 30, len(codes))}/{len(codes)}", flush=True)
        time.sleep(0.2)

    best = {}
    for iata, rows in results.items():
        # Duplicate same-year statements sometimes differ by whether transfer passengers are
        # counted. The largest referenced total best matches the requested annual passenger volume.
        row = max(rows, key=lambda value: (value["passengers"], bool(value.get("sourceURL"))))
        best[iata] = {
            "wikidataID": row["airport"].rsplit("/", 1)[-1],
            "passengers": row["passengers"],
            "year": row["year"],
            "referenceURL": row.get("sourceURL"),
        }
    return best


def candidate_airports(capital: dict, iso2: str, airports: list[dict]) -> list[dict]:
    origin = (capital["latitude"], capital["longitude"])
    candidates = []
    for airport in airports:
        if airport["countryISO2"] != iso2 or not airport["scheduledService"]:
            continue
        distance = distance_km(origin, (airport["latitude"], airport["longitude"]))
        if distance <= CAPITAL_RADIUS_KM:
            candidates.append({**airport, "distanceKM": round(distance, 1)})
    return candidates


def audited_candidate(airport: dict, traffic: dict[str, dict], reviewed: bool = False) -> dict:
    passenger = traffic.get(airport["iata"])
    return {
        "iata": airport["iata"],
        "name": airport["name"],
        "type": airport["type"],
        "countryISO2": airport["countryISO2"],
        "distanceKM": airport["distanceKM"],
        "annualPassengers": passenger["passengers"] if passenger else None,
        "passengerYear": passenger["year"] if passenger else None,
        "passengerWikidataID": passenger["wikidataID"] if passenger else None,
        "passengerReferenceURL": passenger["referenceURL"] if passenger else None,
        "reviewedSelection": reviewed,
    }


def build_snapshot() -> dict:
    countries = load_countries()
    cities_by_country, cities_by_id = load_cities()
    airports, airports_by_iata = load_airports()

    resolved = []
    considered_codes: set[str] = set()
    for country in countries:
        capital = resolve_capital(country, cities_by_country, cities_by_id)
        candidates = candidate_airports(capital, country["iso2"], airports) if capital else []
        considered_codes.update(airport["iata"] for airport in candidates)
        if country["iso2"] in AIRPORT_OVERRIDES:
            considered_codes.add(AIRPORT_OVERRIDES[country["iso2"]]["iata"])
        resolved.append((country, capital, candidates))

    traffic = latest_annual_traffic(considered_codes)
    traffic.update(REVIEWED_TRAFFIC_OVERRIDES)
    entries = []
    for country, capital, candidates in resolved:
        iso2 = country["iso2"]
        base = {
            "iso2": iso2,
            "country": country["country"],
            "historicalCode": iso2 in HISTORICAL_CODES,
            "candidateAirports": [],
        }
        if not capital:
            entries.append(
                {
                    **base,
                    "capital": None,
                    "capitalGeoNamesID": None,
                    "airportIATA": None,
                    "selectionBasis": "no-capital",
                    "selectionNote": "GeoNames does not define a capital for this territory",
                }
            )
            continue

        base.update(
            {
                "capital": CAPITAL_DISPLAY_NAME_OVERRIDES.get(iso2, capital["name"]),
                "capitalGeoNamesID": capital["id"],
                "capitalLatitude": capital["latitude"],
                "capitalLongitude": capital["longitude"],
                "capitalPopulation": capital["population"],
                "capitalTimeZone": capital["timeZone"],
                "capitalReferenceURL": capital.get("capitalReferenceURL"),
            }
        )
        audited_candidates = [audited_candidate(candidate, traffic) for candidate in candidates]
        base["candidateAirports"] = sorted(
            audited_candidates, key=lambda candidate: (candidate["distanceKM"], candidate["iata"])
        )
        if iso2 in NO_PUBLIC_PASSENGER_AIRPORT:
            entries.append(
                {
                    **base,
                    "airportIATA": None,
                    "selectionBasis": "no-public-passenger-airport",
                    "selectionNote": NO_PUBLIC_PASSENGER_AIRPORT[iso2],
                }
            )
            continue

        note = None
        selection_reference = None
        if iso2 in AIRPORT_OVERRIDES:
            override = AIRPORT_OVERRIDES[iso2]
            iata, note = override["iata"], override["note"]
            selection_reference = override.get("referenceURL")
            selected = airports_by_iata[iata]
            distance = distance_km(
                (capital["latitude"], capital["longitude"]),
                (selected["latitude"], selected["longitude"]),
            )
            selected = {**selected, "distanceKM": round(distance, 1)}
            base["candidateAirports"] = [
                candidate for candidate in base["candidateAirports"] if candidate["iata"] != iata
            ]
            base["candidateAirports"].append(audited_candidate(selected, traffic, reviewed=True))
            base["candidateAirports"].sort(
                key=lambda candidate: (candidate["distanceKM"], candidate["iata"])
            )
            basis = "reviewed-exception"
        else:
            if not candidates:
                raise RuntimeError(f"No scheduled capital-area airport for {iso2} {capital['name']}")
            candidates.sort(
                key=lambda airport: (
                    traffic.get(airport["iata"], {}).get("passengers", -1),
                    airport["type"] == "large_airport",
                    -airport["distanceKM"],
                    airport["iata"],
                ),
                reverse=True,
            )
            selected = candidates[0]
            basis = (
                "latest-annual-passengers"
                if selected["iata"] in traffic
                else "scheduled-gateway-fallback"
            )
            if basis == "scheduled-gateway-fallback":
                note = "annual passenger data unavailable for all capital-area candidates"

        passenger = traffic.get(selected["iata"])
        entries.append(
            {
                **base,
                "airportIATA": selected["iata"],
                "airportName": selected["name"],
                "airportCountryISO2": selected["countryISO2"],
                "airportDistanceKM": selected["distanceKM"],
                "annualPassengers": passenger["passengers"] if passenger else None,
                "passengerYear": passenger["year"] if passenger else None,
                "passengerWikidataID": passenger["wikidataID"] if passenger else None,
                "passengerReferenceURL": passenger["referenceURL"] if passenger else None,
                "selectionBasis": basis,
                "selectionNote": note,
                "selectionReferenceURL": selection_reference,
            }
        )

    return {
        "schemaVersion": 2,
        "generatedAt": dt.date.today().isoformat(),
        "capitalAreaRadiusKM": CAPITAL_RADIUS_KM,
        "sources": {
            "capitals": "GeoNames countryInfo.txt and cities500.zip, CC BY 4.0",
            "airports": "OurAirports airports.csv scheduled-service field, public domain",
            "passengers": "Wikidata P3872 annual statements (time precision 9), CC0, plus documented official corrections",
        },
        "policy": (
            "Highest latest annual passenger count among scheduled large/medium same-country "
            "airports within 110 km, with reviewed exceptions and an explicit no-airport result"
        ),
        "entries": sorted(entries, key=lambda entry: entry["iso2"]),
    }


def main() -> None:
    snapshot = build_snapshot()
    with open(OUTPUT, "w", encoding="utf-8") as output:
        json.dump(snapshot, output, ensure_ascii=False, indent=2)
        output.write("\n")
    mapped = sum(entry["airportIATA"] is not None for entry in snapshot["entries"])
    with_traffic = sum(entry.get("annualPassengers") is not None for entry in snapshot["entries"])
    print(
        f"wrote {OUTPUT}: {len(snapshot['entries'])} countries, "
        f"{mapped} passenger gateways, {with_traffic} with annual traffic",
        flush=True,
    )


if __name__ == "__main__":
    main()
