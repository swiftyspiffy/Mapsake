#!/usr/bin/env python3
"""Precomputed short-search results for the bundled gazetteer.

Run: python3 -m unittest discover -s tools/gazetteer -p 'test_prefix_results.py'
"""
import sqlite3
import unittest

import build_gazetteer as gazetteer


class PrefixResultsTests(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(":memory:")
        self.db.executescript("""
            CREATE TABLE airport(iata TEXT PRIMARY KEY, icao TEXT);
            CREATE VIRTUAL TABLE search USING fts5(
                name, terms, id UNINDEXED, kind UNINDEXED, subtitle UNINDEXED, norm UNINDEXED,
                country_iso2 UNINDEXED, region_code UNINDEXED, continent_code UNINDEXED,
                lat UNINDEXED, lon UNINDEXED, importance UNINDEXED,
                tokenize = "unicode61 remove_diacritics 2", columnsize = 0);
        """)

    def tearDown(self):
        self.db.close()

    def add(self, id, name, importance, kind="city", terms=""):
        gazetteer.add_search(self.db, name=name, terms=terms, id=id, kind=kind, importance=importance)

    def stored(self, prefix):
        return [row[0] for row in self.db.execute(
            "SELECT s.id FROM prefix_results p JOIN search s ON s.rowid = p.search_rowid "
            "WHERE p.prefix = ? ORDER BY p.position", (prefix,))]

    def test_ranks_like_the_app_and_skips_narrow_prefixes(self):
        self.add("small", "Laxey", 10)
        self.add("big", "Laxou", 900)
        self.add("inside", "Port Lax", 5_000)
        self.add("alias", "Somewhere", 9_000, terms="laxton")
        self.add("LAX", "Los Angeles International Airport", 50, kind="airport", terms="LAX KLAX")
        self.db.execute("INSERT INTO airport VALUES ('LAX', 'KLAX')")
        gazetteer.build_prefix_results(self.db, min_matches=5)
        # Airport code, then names starting with the prefix, then containing it, then aliases.
        self.assertEqual(self.stored("lax"), ["LAX", "big", "small", "inside", "alias"])
        self.assertEqual(self.stored("laxe"), [], "A narrow prefix is ranked live by the app")

    def test_accents_fold_ties_keep_row_order_and_the_limit_applies(self):
        for id in ("first", "second", "third"):
            self.add(id, "Örebro", 7)
        gazetteer.build_prefix_results(self.db, min_matches=3, limit=2)
        self.assertEqual(self.stored("ore"), ["first", "second"])

    def test_rebuilding_replaces_stale_rows(self):
        self.add("old", "Quito", 1)
        gazetteer.build_prefix_results(self.db, min_matches=1)
        self.add("new", "Quimper", 2)
        gazetteer.build_prefix_results(self.db, min_matches=1)
        self.assertEqual(self.stored("qui"), ["new", "old"])


if __name__ == "__main__":
    unittest.main()
