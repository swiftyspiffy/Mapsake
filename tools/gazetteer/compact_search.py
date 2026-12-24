#!/usr/bin/env python3
"""Rebuild ONLY a bundled reference search index without unused FTS token-count storage.

No network refresh, place removal, migration of user data, or runtime dependency.
Source is read-only; output must not exist. All table rows, search rowids and indexed
token positions must match before an output may replace the bundled reference file.
"""
import argparse
import hashlib
import json
import re
import sqlite3
from pathlib import Path


def readonly(path):
    return sqlite3.connect(path.resolve().as_uri() + '?mode=ro', uri=True)


def quote(name):
    return '"' + name.replace('"', '""') + '"'


def compact(source, target):
    source, target = Path(source), Path(target)
    if target.exists() or source.resolve() == target.resolve():
        raise FileExistsError(target)
    with readonly(source) as original:
        row = original.execute("SELECT sql FROM sqlite_master WHERE name='search'").fetchone()
        if not row or 'fts5' not in row[0].lower() or 'columnsize' in row[0].lower():
            raise ValueError('Expected an unoptimized FTS5 reference search table')
        schema = re.sub(r'\)\s*$', ', columnsize=0)', row[0])
        # Backup preserves every non-search object exactly, including future reference tables.
        with sqlite3.connect(target) as output:
            original.backup(output)
            output.execute('ATTACH DATABASE ? AS original', (source.resolve().as_uri() + '?mode=ro',))
            output.execute('DROP TABLE search')
            output.execute(schema)
            columns = [row[1] for row in original.execute('PRAGMA table_info(search)')]
            output.execute('INSERT INTO search(rowid, ' + ','.join(map(quote, columns))
                           + ') SELECT rowid, * FROM original.search ORDER BY rowid')
            output.commit()
            output.execute("INSERT INTO search(search) VALUES ('optimize')")
            output.commit()
            output.execute('VACUUM')


def digest(rows):
    result = hashlib.sha256()
    count = 0
    for row in rows:
        result.update(json.dumps(row, ensure_ascii=False, separators=(',', ':'), default=repr).encode())
        result.update(b'\n')
        count += 1
    return count, result.hexdigest()


def verify(source, target):
    counts = {}
    with readonly(Path(source)) as a, readonly(Path(target)) as b:
        for db in [a, b]:
            if db.execute('PRAGMA integrity_check').fetchone()[0] != 'ok':
                raise ValueError('Reference integrity check failed')
        schema_sql = "SELECT name, sql FROM sqlite_master WHERE type='table' AND name NOT LIKE 'search_%' AND name NOT LIKE 'sqlite_%' ORDER BY name"
        original_schema = a.execute(schema_sql).fetchall()
        current_schema = b.execute(schema_sql).fetchall()
        if [x[0] for x in original_schema] != [x[0] for x in current_schema]:
            raise ValueError('Reference table list changed')
        for (name, old_sql), (_, new_sql) in zip(original_schema, current_schema):
            if name != 'search' and old_sql != new_sql:
                raise ValueError('Non-search schema changed: ' + name)
            columns = [row[1] for row in a.execute('PRAGMA table_info(' + quote(name) + ')')]
            selected = ('rowid, *' if name == 'search' else '*')
            ordering = 'rowid' if name == 'search' else ','.join(map(quote, columns))
            sql = 'SELECT ' + selected + ' FROM ' + quote(name) + ' ORDER BY ' + ordering
            before, after = digest(a.execute(sql)), digest(b.execute(sql))
            if before != after:
                raise ValueError('Reference rows changed: ' + name)
            counts[name] = before[0]
        # Full indexed token/row/column/offset equivalence preserves phrase and prefix semantics.
        for db in [a, b]:
            db.execute("CREATE VIRTUAL TABLE temp.tokens USING fts5vocab(main, search, instance)")
        sql = 'SELECT term, doc, col, offset FROM temp.tokens ORDER BY term, doc, col, offset'
        if digest(a.execute(sql)) != digest(b.execute(sql)):
            raise ValueError('Search tokens or positions changed')
    return counts


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    compact(args.source, args.output)
    counts = verify(args.source, args.output)
    print(json.dumps({'tables': counts, 'beforeBytes': args.source.stat().st_size,
                      'afterBytes': args.output.stat().st_size,
                      'savedBytes': args.source.stat().st_size - args.output.stat().st_size}, indent=2))
