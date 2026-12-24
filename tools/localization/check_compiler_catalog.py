#!/usr/bin/env python3
"""Check compiler-extracted UI strings without rewriting the shipping catalog."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--stringsdata-root", type=Path, required=True)
    parser.add_argument("--catalog", type=Path, default=Path(__file__).resolve().parents[2]
        / "Mapsake/Mapsake/Localizable.xcstrings")
    args = parser.parse_args()
    files = sorted(args.stringsdata_root.rglob("*.stringsdata"))
    if not files:
        raise SystemExit("No compiler string data found")
    before = json.loads(args.catalog.read_text())
    with tempfile.TemporaryDirectory(prefix="mapsake-localization-") as temporary:
        copied = Path(temporary) / args.catalog.name
        shutil.copyfile(args.catalog, copied)
        subprocess.run(["xcrun", "xcstringstool", "sync", str(copied), "--stringsdata",
            *map(str, files), "--skip-marking-strings-stale"], check=True, capture_output=True)
        after = json.loads(copied.read_text())
    missing = sorted(set(after["strings"]) - set(before["strings"]))
    print(json.dumps({"compilerFiles": len(files), "missingKeys": missing}, indent=2))
    if missing:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
