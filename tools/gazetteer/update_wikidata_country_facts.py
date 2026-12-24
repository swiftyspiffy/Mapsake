#!/usr/bin/env python3
"""Refresh the dated, normalized Wikidata CC0 country-facts snapshot.

The query deliberately reads statement nodes instead of `wdt:` shortcuts for facts that may
change over time. Ended and deprecated driving, emergency, voltage, frequency, and plug statements
are excluded so historical guidance cannot be presented as current.
"""

from __future__ import annotations

import datetime as dt
import json
import pathlib
import urllib.parse
import urllib.request


HERE = pathlib.Path(__file__).resolve().parent
OUTPUT = HERE / "wikidata-country-facts.json"
ENDPOINT = "https://query.wikidata.org/sparql"

QUERY = r"""
SELECT ?iso ?driving ?drivingLabel
       ?emergencyNumber ?emergencyUseLabel
       ?voltage ?frequency ?plug ?plugLabel
WHERE {
  ?country wdt:P297 ?iso .
  FILTER(STRLEN(?iso) = 2)

  OPTIONAL {
    ?country p:P1622 ?drivingStatement .
    ?drivingStatement ps:P1622 ?driving ; wikibase:rank ?drivingRank .
    FILTER(?drivingRank != wikibase:DeprecatedRank)
    FILTER NOT EXISTS {
      ?drivingStatement pq:P582 ?drivingEnd .
      FILTER(?drivingEnd < NOW())
    }
  }

  OPTIONAL {
    ?country p:P2852 ?emergencyStatement .
    ?emergencyStatement ps:P2852 ?emergency ; wikibase:rank ?emergencyRank .
    FILTER(?emergencyRank != wikibase:DeprecatedRank)
    FILTER NOT EXISTS {
      ?emergencyStatement pq:P582 ?emergencyEnd .
      FILTER(?emergencyEnd < NOW())
    }
    ?emergency wdt:P1329 ?emergencyNumber .
    OPTIONAL { ?emergencyStatement pq:P366 ?emergencyUse . }
  }

  OPTIONAL {
    ?country p:P2884 ?voltageStatement .
    ?voltageStatement ps:P2884 ?voltage ; wikibase:rank ?voltageRank .
    FILTER(?voltageRank != wikibase:DeprecatedRank)
    FILTER NOT EXISTS {
      ?voltageStatement pq:P582 ?voltageEnd .
      FILTER(?voltageEnd < NOW())
    }
    OPTIONAL { ?voltageStatement pq:P2144 ?frequency . }
  }

  OPTIONAL {
    ?country p:P2853 ?plugStatement .
    ?plugStatement ps:P2853 ?plug ; wikibase:rank ?plugRank .
    FILTER(?plugRank != wikibase:DeprecatedRank)
    FILTER NOT EXISTS {
      ?plugStatement pq:P582 ?plugEnd .
      FILTER(?plugEnd < NOW())
    }
  }

  SERVICE wikibase:label {
    bd:serviceParam wikibase:language "en" .
    ?driving rdfs:label ?drivingLabel .
    ?emergencyUse rdfs:label ?emergencyUseLabel .
    ?plug rdfs:label ?plugLabel .
  }
}
"""


def value(binding: dict, name: str) -> str | None:
    item = binding.get(name)
    return item.get("value") if item else None


def qid(uri: str) -> str:
    return uri.rsplit("/", 1)[-1]


def integer(raw: str | None) -> int | None:
    if raw is None:
        return None
    number = float(raw)
    if not number.is_integer():
        raise ValueError(f"expected an integer electrical value, got {raw}")
    return int(number)


def fetch() -> list[dict]:
    request = urllib.request.Request(
        ENDPOINT,
        data=urllib.parse.urlencode({"query": QUERY, "format": "json"}).encode(),
        headers={
            "Accept": "application/sparql-results+json",
            "Content-Type": "application/x-www-form-urlencoded",
            "User-Agent": "Mapsake/1.11.2 country-facts refresh (mapsake.app)",
        },
    )
    with urllib.request.urlopen(request, timeout=180) as response:
        document = json.load(response)
    return document["results"]["bindings"]


def normalize(bindings: list[dict]) -> dict:
    accumulated: dict[str, dict[str, set]] = {}
    for binding in bindings:
        iso = value(binding, "iso")
        if iso is None or len(iso) != 2:
            continue
        iso = iso.upper()
        country = accumulated.setdefault(
            iso,
            {
                "driving": set(),
                "emergency": set(),
                "voltages": set(),
                "frequencies": set(),
                "plugs": set(),
            },
        )
        if driving := value(binding, "drivingLabel"):
            country["driving"].add(driving.lower())
        if number := value(binding, "emergencyNumber"):
            country["emergency"].add(
                (number, value(binding, "emergencyUseLabel") or "emergency")
            )
        if (voltage := integer(value(binding, "voltage"))) is not None:
            country["voltages"].add(voltage)
        if (frequency := integer(value(binding, "frequency"))) is not None:
            country["frequencies"].add(frequency)
        if plug := value(binding, "plug"):
            country["plugs"].add((qid(plug), value(binding, "plugLabel") or qid(plug)))

    countries = []
    for iso, facts in sorted(accumulated.items()):
        driving_values = facts["driving"]
        if len(driving_values) > 1:
            raise ValueError(f"ambiguous current driving-side statements for {iso}: {driving_values}")
        countries.append(
            {
                "iso": iso,
                "driving": next(iter(driving_values), None),
                "emergency": [
                    {"number": number, "use": use}
                    for number, use in sorted(facts["emergency"])
                ],
                "voltages": sorted(facts["voltages"]),
                "frequencies": sorted(facts["frequencies"]),
                "plugs": [
                    {"id": plug_id, "name": name}
                    for plug_id, name in sorted(facts["plugs"])
                ],
            }
        )
    return {
        "generated": dt.date.today().isoformat(),
        "source": "Wikidata CC0",
        "countries": countries,
    }


def main() -> None:
    document = normalize(fetch())
    OUTPUT.write_text(
        json.dumps(document, ensure_ascii=False, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    print(f"wrote {OUTPUT} ({len(document['countries'])} ISO records)")


if __name__ == "__main__":
    main()
