import sqlite3
import tempfile
import unittest
from pathlib import Path

from compact_search import compact, verify


class CompactSearchTests(unittest.TestCase):
    def test_preserves_rows_aliases_accents_phrases_and_other_tables(self):
        with tempfile.TemporaryDirectory() as directory:
            source, target = [Path(directory) / name for name in ("source.sqlite", "compact.sqlite")]
            with sqlite3.connect(source) as db:
                db.executescript('''
                    CREATE TABLE city(id TEXT PRIMARY KEY, name TEXT, latitude REAL);
                    INSERT INTO city VALUES ('1', 'München', 48.137);
                    CREATE VIRTUAL TABLE search USING fts5(name, terms, id UNINDEXED,
                      tokenize = "unicode61 remove_diacritics 2");
                    INSERT INTO search(rowid, name, terms, id) VALUES
                      (9, 'München', 'Munich Muenchen', '1'),
                      (42, 'Kyiv', 'Київ Kiev', '2'), (75, 'New York', 'NYC', '3');
                ''')
            before = source.read_bytes()
            compact(source, target)
            counts = verify(source, target)
            self.assertEqual(counts['search'], 3)
            self.assertEqual(before, source.read_bytes(), "source must never be modified")
            with sqlite3.connect(target) as db:
                self.assertIsNone(db.execute("SELECT 1 FROM sqlite_master WHERE name='search_docsize'").fetchone())
            for query in ['mun*', 'mün*', 'Київ', '"New York"', 'NEAR(New York, 1)', 'NYC']:
                with sqlite3.connect(source) as a, sqlite3.connect(target) as b:
                    sql = 'SELECT rowid, * FROM search WHERE search MATCH ? ORDER BY rowid'
                    self.assertEqual(a.execute(sql, (query,)).fetchall(), b.execute(sql, (query,)).fetchall())
            with self.assertRaises(FileExistsError):
                compact(source, target)

    def test_rejects_overwriting_source(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'source.sqlite'
            path.touch()
            with self.assertRaises(FileExistsError):
                compact(path, path)


if __name__ == '__main__':
    unittest.main()
