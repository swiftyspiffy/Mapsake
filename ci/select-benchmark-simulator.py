#!/usr/bin/env python3
"""Select one exact available simulator from simctl's runtime-filtered listing."""
import re
import sys


def select(listing: str, name: str, identifier: str = "") -> str:
    rows = []
    for line in listing.splitlines():
        match = re.fullmatch(r"\s*(.+?) \(([0-9A-Fa-f-]{36})\) \((Booted|Shutdown)\)\s*", line)
        if match and match[1] == name and (not identifier or match[2].lower() == identifier.lower()):
            rows.append(match[2])
    if len(rows) != 1:
        raise ValueError(f"Expected one available {name!r} simulator, found {len(rows)}. Use --sim-id with duplicate names.")
    return rows[0]


if __name__ == "__main__":
    try:
        print(select(sys.stdin.read(), sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else ""))
    except (ValueError, IndexError) as error:
        print(f"ERROR: {error}", file=sys.stderr)
        raise SystemExit(2)
