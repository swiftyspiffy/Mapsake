"""Check the access paths used by importers against the shipped SQLite file."""
import sqlite3
import unittest
from pathlib import Path

from build_gazetteer import DB_PATH


class LookupIndexTests(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(Path(DB_PATH).as_uri() + "?immutable=1", uri=True)
        self.addCleanup(self.db.close)

    def test_city_indexes_fit_the_bundled_reference_budget(self):
        self.assertLessEqual(Path(DB_PATH).stat().st_size, 75_000_000)
        self.assertEqual(self.db.execute("SELECT COUNT(*) FROM city WHERE id != rowid").fetchone()[0], 0)

    def test_city_name_lookup_uses_country_and_name_in_population_order(self):
        plan = self.db.execute("""
            EXPLAIN QUERY PLAN SELECT id, name, country_iso2, region_code, lat, lon FROM city
            WHERE country_iso2 = ? AND name = ? COLLATE NOCASE
            ORDER BY population DESC LIMIT 1
        """, ("US", "springfield")).fetchall()
        self.assertTrue(any("idx_city_country_name" in row[3] for row in plan), plan)
        self.assertFalse(any("TEMP B-TREE" in row[3] for row in plan), plan)

    def test_foreflight_lookup_uses_icao_index(self):
        plan = self.db.execute("""
            EXPLAIN QUERY PLAN SELECT iata, name, city, country_iso2, lat, lon
            FROM airport WHERE icao = ? LIMIT 1
        """, ("PANC",)).fetchall()
        self.assertTrue(any("idx_airport_icao" in row[3] for row in plan), plan)
