#!/usr/bin/env python3
"""Inventory first-party Swift files and summarize exported Xcode coverage reports.

Read-only with respect to app data and source. Outputs are audit artifacts, not release
gate receipts. Merge coverage with xccov first; percentages must never be averaged.
"""

from __future__ import annotations

import argparse
import collections
import csv
import hashlib
import json
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[2]
APP_ROOT = "Mapsake/Mapsake/"
PRODUCTS = {
    "Mapsake.app": "iOS main app",
    "MapsakeMessages.appex": "iMessage",
    "MapsakeShare.appex": "Share extension",
    "MapsakeWatch.app": "Watch app",
    "MapsakeWatchComplicationExtension.appex": "Watch complication",
    "MapsakeWidgetsExtension.appex": "Widgets",
}
APP_DIRS = (
    APP_ROOT, "Mapsake/MapsakeMessages/", "Mapsake/MapsakeShare/",
    "Mapsake/MapsakeTV/", "Mapsake/MapsakeWatch/",
    "Mapsake/MapsakeWatchComplication/", "Mapsake/MapsakeWidgetsExtension/",
)
TEST_DIRS = ("Mapsake/MapsakeBenchTests/", "Mapsake/MapsakeUITests/")


def source_path(path: str) -> str | None:
    # The checkout, project folder and main target can all be called Mapsake.
    # Match the actual source file so vendor and test paths stay excluded.
    parts = Path(path).parts
    for i in reversed(range(len(parts))):
        if parts[i] == "Mapsake":
            candidate = "/".join(parts[i:])
            if candidate.startswith(APP_DIRS) and (ROOT / candidate).is_file():
                return candidate
    return None


def harness(path: str) -> bool:
    return path.startswith(APP_ROOT + "Bench/") or "/Constellations/Debug/" in path


def subsystem(path: str) -> str:
    if path.startswith(APP_ROOT):
        tail = path[len(APP_ROOT):].split("/")
        return "/".join(tail[:2]) if tail[0] == "Features" else (
            tail[0] if len(tail) > 1 else "App entry")
    return path.split("/")[1]


def report_rows(report: dict) -> list[dict]:
    rows = []
    for target in report["targets"]:
        if target["name"] not in PRODUCTS:
            continue  # Never count XCTest bundles, OpenSSL, NFC vendor code, or ZIPFoundation.
        for file in target["files"]:
            path = source_path(file["path"])
            if path is not None:
                rows.append({"target": target["name"], "path": path,
                             "covered": file["coveredLines"],
                             "executable": file["executableLines"]})
    return rows


def ratio(covered: int, executable: int) -> float | None:
    return round(100 * covered / executable, 4) if executable else None


def write_csv(path: Path, rows: list[dict]) -> None:
    if not rows:
        raise ValueError(f"No rows for {path.name}")
    with path.open("w", newline="") as output:
        writer = csv.DictWriter(output, fieldnames=rows[0].keys())
        writer.writeheader()
        writer.writerows(rows)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("logic", "ui", "combined"):
        parser.add_argument(f"--{name}", type=Path, required=True)
    parser.add_argument("--output-dir", type=Path, required=True)
    args = parser.parse_args()
    reports = {name: report_rows(json.loads(getattr(args, name).read_text()))
               for name in ("logic", "ui", "combined")}
    indexes = {name: collections.defaultdict(list) for name in reports}
    for name, rows in reports.items():
        for row in rows:
            indexes[name][row["path"]].append(row)
    tracked = subprocess.check_output(["git", "ls-files", "-z"], cwd=ROOT).decode().split("\0")
    app_paths = sorted(p for p in tracked if p.startswith(APP_DIRS) and p.endswith(".swift")
                       and not Path(p).name.startswith("._"))
    files = []
    for path in app_paths:
        data = (ROOT / path).read_bytes()
        row = {"path": path, "subsystem": subsystem(path),
               "role": "test-support" if harness(path) else "app",
               "physical_lines": len(data.splitlines()), "sha256": hashlib.sha256(data).hexdigest()}
        for name in reports:
            values = indexes[name].get(path, [])
            covered = sum(value["covered"] for value in values)
            executable = sum(value["executable"] for value in values)
            row[f"{name}_covered"] = covered if values else ""
            row[f"{name}_executable"] = executable if values else ""
            row[f"{name}_percent"] = ratio(covered, executable) if values else ""
        values = indexes["combined"].get(path, [])
        row["targets"] = ";".join(value["target"] for value in values)
        row["measurement"] = ("no coverage entry" if not values else
                              "zero hits" if not any(v["covered"] for v in values) else "measured")
        row["review_scope"] = "source inventory/static screen; not line-by-line sign-off"
        files.append(row)

    targets = []
    for name in PRODUCTS:
        values = [r for r in reports["combined"] if r["target"] == name]
        if not values:
            continue
        production = [r for r in values if not harness(r["path"])]
        covered = sum(r["covered"] for r in values)
        executable = sum(r["executable"] for r in values)
        app_covered = sum(r["covered"] for r in production)
        app_executable = sum(r["executable"] for r in production)
        targets.append({"target": name, "product": PRODUCTS[name],
                        "xccov_covered": covered, "xccov_executable": executable,
                        "xccov_percent": ratio(covered, executable),
                        "excluding_test_support_covered": app_covered,
                        "excluding_test_support_executable": app_executable,
                        "excluding_test_support_percent": ratio(app_covered, app_executable)})

    groups = collections.defaultdict(list)
    for row in reports["combined"]:
        if not harness(row["path"]):
            groups[(row["target"], subsystem(row["path"]))].append(row)
    subsystems = []
    for (target, group), values in sorted(groups.items()):
        covered, executable = (sum(r[key] for r in values) for key in ("covered", "executable"))
        subsystems.append({"target": target, "subsystem": group, "files": len(values),
                           "covered": covered, "executable": executable,
                           "percent": ratio(covered, executable)})

    tests = []
    for path in sorted(p for p in tracked if p.startswith(TEST_DIRS) and p.endswith(".swift")
                       and not Path(p).name.startswith("._")):
        text = (ROOT / path).read_text()
        tests.append({"path": path, "physical_lines": len(text.splitlines()),
                      "declared_test_methods": len(re.findall(r"\bfunc\s+test\w*\s*\(", text)),
                      "note": "Declaration count is not executed-test or behavioral coverage"})
    summary = {
        "baseline_commit": subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT).decode().strip(),
        "scope": "First-party Swift app code; no third-party/library/tooling coverage",
        "app_swift_files_including_test_support": len(files),
        "app_physical_lines_including_test_support": sum(r["physical_lines"] for r in files),
        "test_swift_files": len(tests),
        "test_physical_lines": sum(r["physical_lines"] for r in tests),
        "targets": targets,
        "files_without_coverage_entry": [r["path"] for r in files if not r["targets"]],
        "caveats": ["xccov counters are not physical source-line counts or branch coverage.",
                    "A zero-hit companion target was not exercised in its own process.",
                    "Absent Mac/tvOS builds and conditional branches have unknown coverage.",
                    "BENCH-only branches inside production files remain in the compiled denominator.",
                    "Raw report hashes identify inputs; source equivalence must be verified before merging."],
        "input_sha256": {name: hashlib.sha256(getattr(args, name).read_bytes()).hexdigest()
                         for name in reports},
    }
    args.output_dir.mkdir(parents=True, exist_ok=True)
    write_csv(args.output_dir / "app-files.csv", files)
    write_csv(args.output_dir / "subsystem-coverage.csv", subsystems)
    write_csv(args.output_dir / "test-files.csv", tests)
    (args.output_dir / "coverage-summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(json.dumps({"app_files": len(files), "test_files": len(tests), "targets": targets}, indent=2))


if __name__ == "__main__":
    main()
