#!/usr/bin/env python3
"""Airport selection rule and additive airport patch for the bundled gazetteer.

Run: python3 -m unittest discover -s tools/gazetteer -p 'test_build_airports.py'
"""
import csv
import json
import os
import sqlite3
import tempfile
import unittest

import build_gazetteer as gazetteer

FIELDS = ["ident", "type", "name", "latitude_deg", "longitude_deg", "iso_country",
          "municipality", "scheduled_service", "icao_code", "iata_code", "gps_code"]


def row(iata, kind, scheduled, icao, name, iso2="TW", lat="22.67", lon="121.46", city=""):
    return dict(ident=icao, type=kind, name=name, latitude_deg=lat, longitude_deg=lon,
                iso_country=iso2, municipality=city, scheduled_service=scheduled,
                icao_code=icao, iata_code=iata, gps_code=icao)


class AirportSelectionTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.csv_path = os.path.join(self.directory.name, "airports.csv")

    def tearDown(self):
        self.directory.cleanup()

    def write(self, rows):
        with open(self.csv_path, "w", encoding="utf-8", newline="") as f:
            writer = csv.DictWriter(f, fieldnames=FIELDS)
            writer.writeheader()
            writer.writerows(rows)

    def select(self, rows, corrections=None):
        self.write(rows)
        return {a["iata"]: a for a in gazetteer.select_airports(self.csv_path, corrections or {})}

    def test_every_coded_small_airport_joins_but_only_scheduled_ones_match_nearby_photos(self):
        corrections = {"GNI": {"iata": "GNI", "icao": "RCGI", "aliases": ["Green Island"],
                               "sources": ["https://example.org"]}}
        selected = self.select([
            row("TTT", "medium_airport", "yes", "RCFN", "Taitung Airport"),
            row("HCN", "medium_airport", "no", "RCKW", "Hengchun Airport"),
            row("KHH", "large_airport", "yes", "RCKH", "Kaohsiung International Airport"),
            # Reported: Lüdao (Green Island) has scheduled flights, but the source says "no".
            row("GNI", "small_airport", "no", "RCGI", "Lüdao Airport", city="Lüdao"),
            # Small fields with scheduled passenger service.
            row("HAA", "small_airport", "yes", "ENHK", "Hasvik Airport", iso2="NO"),
            row("LPS", "small_airport", "yes", "S31", "Lopez Island Airport", iso2="US"),
            # An unscheduled small field is searchable, but photos never infer it.
            row("XXA", "small_airport", "no", "ZZZA", "Private Strip", iso2="US"),
            # Boundary: heliports, seaplane bases, closed fields and code-less strips stay out.
            row("XXH", "heliport", "yes", "ZZZH", "Harbour Heliport", iso2="US"),
            row("XXS", "seaplane_base", "yes", "ZZZS", "Harbour Seaplane Base", iso2="US"),
            row("XXC", "closed", "no", "ZZZC", "Former Airfield", iso2="US"),
            row("", "small_airport", "yes", "ZZZN", "No Code Airfield", iso2="US"),
        ], corrections)
        self.assertEqual(set(selected), {"TTT", "HCN", "KHH", "GNI", "HAA", "LPS", "XXA"})
        self.assertEqual(selected["GNI"]["tier"], "small_airport")
        self.assertEqual(selected["GNI"]["aliases"], ["Green Island"])
        self.assertEqual(selected["HAA"]["aliases"], [])
        self.assertEqual({code for code, a in selected.items() if not a["proximity"]}, {"XXA"},
                         "Large and medium airports keep photo matching even without scheduled flights")

    def test_a_correction_never_applies_to_a_reassigned_code_and_a_stale_one_fails(self):
        corrections = {"GNI": {"iata": "GNI", "icao": "RCGI", "sources": ["https://example.org"]}}
        with self.assertRaises(RuntimeError):
            self.select([row("GNI", "small_airport", "no", "XXXX", "Other Field")], corrections)
        with self.assertRaises(RuntimeError):
            self.select([], corrections)

    def test_a_shared_code_keeps_its_largest_airport_then_the_scheduled_one(self):
        selected = self.select([
            row("ABC", "large_airport", "yes", "AAAA", "City International"),
            row("ABC", "small_airport", "yes", "BBBB", "City Old Field"),
            row("DEF", "small_airport", "no", "DDDA", "Disused Strip"),
            row("DEF", "small_airport", "yes", "DDDB", "Island Airfield"),
            row("DEF", "small_airport", "no", "DDDC", "Farm Strip"),
        ])
        self.assertEqual(selected["ABC"]["name"], "City International")
        self.assertEqual(selected["DEF"]["name"], "Island Airfield")
        self.assertTrue(selected["DEF"]["proximity"])

    def test_committed_corrections_are_sourced_and_cover_the_reported_airport(self):
        corrections = gazetteer.load_scheduled_corrections()
        self.assertIn("GNI", corrections)
        self.assertEqual(corrections["GNI"]["icao"], "RCGI")
        self.assertIn("Green Island", corrections["GNI"]["aliases"])
        for entry in corrections.values():
            self.assertTrue(all(s.startswith("https://") for s in entry["sources"]))

    def test_rejects_unsourced_or_duplicate_corrections(self):
        path = os.path.join(self.directory.name, "corrections.json")
        for entries in ([{"iata": "GNI", "icao": "RCGI", "sources": []}],
                        [{"iata": "GNI", "icao": "RCGI", "sources": ["https://a"]},
                         {"iata": "GNI", "icao": "RCGI", "sources": ["https://a"]}]):
            with open(path, "w", encoding="utf-8") as f:
                json.dump({"entries": entries}, f)
            with self.assertRaises(ValueError):
                gazetteer.load_scheduled_corrections(path)


class AdditiveAirportPatchTests(unittest.TestCase):
    def test_skip_existing_adds_new_codes_and_leaves_bundled_rows_alone(self):
        db = sqlite3.connect(":memory:")
        # The pre-1.20.0 airport table, without the proximity column.
        db.executescript("""
            CREATE TABLE airport(iata TEXT PRIMARY KEY, icao TEXT, name TEXT, city TEXT,
                                 country_iso2 TEXT, lat REAL, lon REAL);
            CREATE VIRTUAL TABLE search USING fts5(
                name, terms, id UNINDEXED, kind UNINDEXED, subtitle UNINDEXED, norm UNINDEXED,
                country_iso2 UNINDEXED, region_code UNINDEXED, continent_code UNINDEXED,
                lat UNINDEXED, lon UNINDEXED, importance UNINDEXED,
                tokenize = "unicode61 remove_diacritics 2", columnsize = 0);
        """)
        db.execute("INSERT INTO airport VALUES ('TTT','RCFN','Taitung Airport','Taitung City','TW',22.75,121.10)")
        airports = [
            dict(iata="TTT", icao="RCFN", name="Renamed Upstream", city="", iso2="TW",
                 lat=0.0, lon=0.0, tier="medium_airport", proximity=True, aliases=[]),
            dict(iata="GNI", icao="RCGI", name="Lüdao Airport", city="Lüdao", iso2="TW",
                 lat=22.673901, lon=121.466003, tier="small_airport", proximity=True,
                 aliases=["Green Island"]),
            dict(iata="XXA", icao="ZZZA", name="Lüdao Farm Strip", city="Lüdao", iso2="TW",
                 lat=22.66, lon=121.47, tier="small_airport", proximity=False, aliases=[]),
        ]
        added = gazetteer.insert_airports(db, {"TW": "Taiwan"}, airports, skip_existing=True)
        self.assertEqual(added, 2)
        self.assertEqual(db.execute("SELECT name, proximity FROM airport WHERE iata='TTT'").fetchone(),
                         ("Taitung Airport", 1), "A bundled airport keeps its row and photo matching")
        self.assertEqual(db.execute("SELECT iata FROM airport WHERE proximity = 1 ORDER BY iata").fetchall(),
                         [("GNI",), ("TTT",)])
        hits = db.execute("SELECT id, subtitle, importance FROM search WHERE search MATCH ?",
                          ('"green island"',)).fetchall()
        self.assertEqual(hits, [("GNI", "Lüdao, Taiwan (GNI)", str(gazetteer.IMP_AIRPORT_SMALL))])
        self.assertEqual(sorted(db.execute("SELECT id, importance FROM search WHERE search MATCH 'ludao'")),
                         [("GNI", str(gazetteer.IMP_AIRPORT_SMALL)),
                          ("XXA", str(gazetteer.IMP_AIRPORT_SMALL_UNSCHEDULED))])
        self.assertLess(gazetteer.IMP_AIRPORT_SMALL_UNSCHEDULED, gazetteer.IMP_AIRPORT_SMALL)
        gazetteer.ensure_airport_proximity_column(db)  # idempotent


if __name__ == "__main__":
    unittest.main()
