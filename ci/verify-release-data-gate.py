#!/usr/bin/env python3
"""Require an exact-source full or verified scoped gate before an archive."""

from datetime import datetime, timezone
from pathlib import Path
import importlib.util
import hashlib
import json
import re
import sqlite3
import sys


REPO = Path(__file__).resolve().parents[1]


def load_module(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def fail(message: str) -> None:
    print(f"ERROR: release data gate: {message}", file=sys.stderr)
    raise SystemExit(1)


def verify_capital_airport_snapshot() -> None:
    snapshot_path = REPO / "tools" / "gazetteer" / "capital-airports.json"
    database_path = (
        REPO / "Mapsake" / "Mapsake" / "Resources" / "gazetteer.sqlite"
    )
    if not snapshot_path.is_file() or not database_path.is_file():
        fail("capital-airport snapshot or bundled gazetteer is missing")
    snapshot = json.loads(snapshot_path.read_text())
    if snapshot.get("schemaVersion") != 2:
        fail("capital-airport snapshot must use the candidate-audit schema")
    entries = snapshot["entries"]
    if len(entries) != 252 or len({entry["iso2"] for entry in entries}) != len(entries):
        fail("capital-airport snapshot must contain exactly one entry for all 252 countries")
    if sum(entry.get("airportIATA") is not None for entry in entries) != 241:
        fail("capital-airport snapshot no longer has the reviewed 241 passenger gateways")
    if sum(entry.get("annualPassengers") is not None for entry in entries) < 195:
        fail("capital-airport annual-passenger coverage regressed below 195 current gateways")

    current_operation_exceptions = {"AO", "FJ", "HN", "SN", "UA"}
    for entry in entries:
        iso2 = entry["iso2"]
        candidates = entry.get("candidateAirports")
        if not isinstance(candidates, list):
            fail(f"capital-airport candidate audit is missing for {iso2}")
        if entry.get("airportIATA") is not None:
            selected = [candidate for candidate in candidates
                        if candidate.get("iata") == entry["airportIATA"]]
            if len(selected) != 1:
                fail(f"selected capital gateway is not represented exactly once for {iso2}")
        basis = entry.get("selectionBasis")
        if basis == "latest-annual-passengers":
            traffic = [candidate for candidate in candidates
                       if candidate.get("annualPassengers") is not None]
            if not traffic:
                fail(f"annual-passenger selection has no traffic evidence for {iso2}")
            winner = max(traffic, key=lambda candidate: candidate["annualPassengers"])
            if winner["iata"] != entry.get("airportIATA"):
                fail(f"capital gateway is not the highest-traffic audited candidate for {iso2}")
        elif basis == "scheduled-gateway-fallback":
            if any(candidate.get("annualPassengers") is not None for candidate in candidates):
                fail(f"fallback used despite available passenger evidence for {iso2}")
        if iso2 in current_operation_exceptions:
            if basis != "reviewed-exception" or not entry.get("selectionReferenceURL"):
                fail(f"current-operation exception lacks an official source for {iso2}")

    with sqlite3.connect(database_path) as database:
        database.row_factory = sqlite3.Row
        countries = {
            row["iso2"]: dict(row)
            for row in database.execute("""
                SELECT iso2, capital, capital_city_id, capital_airport_iata,
                       capital_airport_passengers, capital_airport_passenger_year,
                       capital_airport_distance_km, capital_airport_basis
                FROM country
            """)
        }
        city_ids = {str(row[0]) for row in database.execute("SELECT id FROM city")}
        airport_codes = {row[0] for row in database.execute("SELECT iata FROM airport")}

    if set(countries) != {entry["iso2"] for entry in entries}:
        fail("capital-airport snapshot country coverage does not match the bundled database")
    for entry in entries:
        iso2 = entry["iso2"]
        row = countries[iso2]
        city_id = entry.get("capitalGeoNamesID")
        iata = entry.get("airportIATA")
        if city_id is not None and str(city_id) not in city_ids:
            fail(f"capital-airport snapshot references missing city {city_id} for {iso2}")
        if iata is not None and iata not in airport_codes:
            fail(f"capital-airport snapshot references missing airport {iata} for {iso2}")
        expected = {
            "capital": entry.get("capital"),
            "capital_city_id": city_id,
            "capital_airport_iata": iata,
            "capital_airport_passengers": entry.get("annualPassengers"),
            "capital_airport_passenger_year": entry.get("passengerYear"),
            "capital_airport_distance_km": entry.get("airportDistanceKM"),
            "capital_airport_basis": entry.get("selectionBasis"),
        }
        for key, value in expected.items():
            if row[key] != value:
                fail(f"bundled capital-airport value differs for {iso2}/{key}")

    fixed_gateways = {
        "AD": "BCN", "AE": "AUH", "AO": "NBJ", "CA": "YOW", "CH": "ZRH",
        "CN": "PEK", "DE": "BER", "ES": "MAD", "FJ": "NAN", "FR": "CDG",
        "GB": "LHR", "HN": "XPL", "IT": "FCO", "JP": "HND", "KR": "ICN",
        "LI": "ZRH", "MC": "NCE", "SG": "SIN", "SM": "BLQ", "SN": "DSS",
        "UA": "KBP", "US": "IAD", "VA": "FCO",
    }
    for iso2, iata in fixed_gateways.items():
        if countries[iso2]["capital_airport_iata"] != iata:
            fail(f"reviewed capital gateway regressed for {iso2}: expected {iata}")
    fixed_capitals = {
        "GS": ("King Edward Point", "3426414"),
        "LK": ("Sri Jayewardenepura Kotte", "1238992"),
    }
    for iso2, (capital, city_id) in fixed_capitals.items():
        if (countries[iso2]["capital"], countries[iso2]["capital_city_id"]) != (capital, city_id):
            fail(f"reviewed capital regressed for {iso2}: expected {capital}/{city_id}")


def verify_passport_nfc_dependency() -> None:
    vendor = REPO / "Mapsake" / "Vendor" / "NFCPassportReader"
    logging = vendor / "Sources" / "NFCPassportReader" / "Logging.swift"
    trust = vendor / "Examples" / "Example_SPM" / "NFCPassportReaderApp" / "masterList.pem"
    manifest = vendor / "Package.swift"
    if not all(path.is_file() for path in (logging, trust, vendor / "LICENSE", manifest)):
        fail("vendored passport reader, license, or trust snapshot is missing")
    logging_source = logging.read_text()
    if logging_source.count("Logger(.disabled)") != 7 or "Logger(subsystem:" in logging_source:
        fail("every vendored passport-reader log category must remain disabled at the source")
    if '.exact("3.6.3000")' not in manifest.read_text():
        fail("vendored passport reader must pin OpenSSL exactly to the audited version")
    trust_bytes = trust.read_bytes()
    expected = "31f4c7c556599b96171d8a90d2389f5874ddad15c63fd23e9d17075603918b89"
    if hashlib.sha256(trust_bytes).hexdigest() != expected:
        fail("vendored passport trust snapshot changed without a reviewed pin update")
    if trust_bytes.count(b"BEGIN CERTIFICATE") != 720:
        fail("vendored passport trust snapshot certificate coverage changed")

    project = (REPO / "Mapsake" / "Mapsake.xcodeproj" / "project.pbxproj").read_text()
    if "XCLocalSwiftPackageReference \"NFCPassportReader\"" not in project:
        fail("passport reader must use the audited local package, not an unpatched remote package")
    if "Vendor/NFCPassportReader/Examples/Example_SPM/NFCPassportReaderApp/masterList.pem" not in project:
        fail("passport trust snapshot build input does not point at the audited vendor tree")


def verify_attestation() -> None:
    attestation_path = REPO / "bench" / "results" / "release-gate.json"
    if not attestation_path.exists():
        fail("missing bench/results/release-gate.json; run bench/run.sh --release-gate")
    attestation = json.loads(attestation_path.read_text())

    generated = datetime.fromisoformat(attestation["generatedAt"].replace("Z", "+00:00"))
    age = datetime.now(timezone.utc) - generated
    if age.total_seconds() < 0 or age.total_seconds() > 72 * 60 * 60:
        fail("attestation is older than 72 hours; run a fresh release gate")

    digest_module = load_module("mapsake_source_digest", REPO / "ci" / "source-tree-digest.py")
    actual_digest = digest_module.source_digest(REPO)
    scoped_plan = None
    if attestation.get("sourceDigest") != actual_digest:
        scoped_module = load_module("mapsake_scoped_validation", REPO / "ci" / "release-validation.py")
        scoped_path = REPO / scoped_module.SCOPED_GATE
        try:
            scoped_plan = scoped_module.verify_scoped(REPO, json.loads(scoped_path.read_text()))
        except (ValueError, KeyError, OSError, TypeError) as error:
            fail(f"source changed after the full gate and scoped validation is unavailable: {error}; "
                 "run python3 ci/release-validation.py plan")

    project = (REPO / "Mapsake" / "Mapsake.xcodeproj" / "project.pbxproj").read_text()
    version_match = re.search(r"MARKETING_VERSION = ([0-9.]+);", project)
    build_match = re.search(r"CURRENT_PROJECT_VERSION = ([0-9.]+);", project)
    if not version_match or not build_match:
        fail("could not read version/build from the Xcode project")
    if attestation.get("marketingVersion") != version_match.group(1):
        fail("marketing version changed after the gate")
    if not scoped_plan and attestation.get("build") != build_match.group(1):
        fail("build number changed after the gate")

    result_path = REPO / "bench" / "results" / attestation.get("result", "")
    if not result_path.is_file():
        fail("attested benchmark result is missing")
    run = json.loads(result_path.read_text())
    if not run.get("releaseGatePassed"):
        fail("benchmark result has no successful strict-gate marker")
    tested_digest = attestation["sourceDigest"] if scoped_plan else actual_digest
    if run.get("sourceDigest") != tested_digest:
        fail("benchmark result belongs to a different source tree")
    if set(run.get("tiers") or []) != {"small", "medium", "stress"}:
        fail("release gate must cover small, medium, and stress fixtures")

    compare = load_module("mapsake_compare", REPO / "bench" / "compare.py")
    violations = compare.contract_violations(run, REPO / "bench" / "contracts.json")
    if violations:
        fail("coverage contract failed: " + "; ".join(violations))

    if scoped_plan:
        print(f"scoped release gate passed for {version_match.group(1)} ({build_match.group(1)}), "
              f"digest {actual_digest[:12]}; {len(scoped_plan['lanes'])} fresh lanes; "
              f"unchanged native coverage retained from {tested_digest[:12]}")
    else:
        print(f"release data gate passed for {version_match.group(1)} ({build_match.group(1)}), digest {actual_digest[:12]}")


if __name__ == "__main__":
    verify_capital_airport_snapshot()
    verify_passport_nfc_dependency()
    verify_attestation()
