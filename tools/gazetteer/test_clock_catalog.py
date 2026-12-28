import sqlite3
import unittest

import build_gazetteer as gazetteer


class ClockCatalogTests(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(":memory:")
        self.addCleanup(self.db.close)
        self.db.executescript("""
            CREATE TABLE city(id INTEGER PRIMARY KEY, name TEXT, country_iso2 TEXT,
                              population INTEGER, lat REAL, lon REAL);
            CREATE TABLE city_timezone(id INTEGER PRIMARY KEY, time_zone TEXT);
            INSERT INTO city VALUES
                ('1', 'York', 'GB', 50, 1, 1), ('2', 'berlin', 'DE', 50, 1, 1),
                ('3', 'Berlin', 'DE', 50, 1, 1), ('4', 'Paris', 'FR', 100, 1, 1),
                ('5', 'Missing', 'GB', 200, NULL, 1), ('6', 'No zone', 'FR', 300, 1, 1),
                ('7', 'Empty zone', 'FR', 400, 1, 1);
            INSERT INTO city_timezone SELECT id, 'UTC' FROM city WHERE id < 6;
            INSERT INTO city_timezone VALUES (7, '');
        """)

    def test_trigram_matches_stable_city_ids_after_compaction(self):
        self.db.execute("INSERT INTO city VALUES ('1234', 'München', 'DE', 1, 1, 1)")
        gazetteer.build_clock_search(self.db)
        self.db.commit()
        self.db.execute("VACUUM")
        hits = self.db.execute("SELECT rowid FROM clock_trigram WHERE clock_trigram MATCH ?",
                               ('"ünc" AND "nch"',))
        self.assertEqual(hits.fetchall(), [(1234,)])

    def test_rank_counts_and_eligibility(self):
        gazetteer.build_clock_catalog(self.db)
        self.assertEqual(self.db.execute("SELECT city_id FROM clock_first ORDER BY rank").fetchall(),
                         [('4',), ('2',), ('3',), ('1',)])
        self.assertEqual(dict(self.db.execute("SELECT * FROM clock_counts")), {"GB": 1, "DE": 2, "FR": 1})

    def test_clock_ties_keep_the_original_text_id_order(self):
        self.db.execute("INSERT INTO city VALUES (12, 'Berlin', 'DE', 50, 1, 1)")
        self.db.execute("INSERT INTO city_timezone VALUES (12, 'UTC')")
        gazetteer.build_clock_catalog(self.db)
        ids = self.db.execute("SELECT city_id FROM clock_first ORDER BY rank")
        self.assertEqual([row[0] for row in ids], ["4", "12", "2", "3", "1"])

    def test_first_page_does_not_truncate_counts(self):
        gazetteer.build_clock_catalog(self.db)
        self.db.executemany("INSERT INTO city VALUES (?, 'Town', 'GB', 1, 1, 1)",
                            [(i,) for i in range(100, 400)])
        self.db.execute("INSERT INTO city_timezone SELECT id, 'UTC' FROM city WHERE length(id) = 3")
        gazetteer.build_clock_catalog(self.db)
        self.assertEqual(self.db.execute("SELECT COUNT(*) FROM clock_first").fetchone(), (250,))
        self.assertEqual(self.db.execute("SELECT SUM(total) FROM clock_counts").fetchone(), (304,))
