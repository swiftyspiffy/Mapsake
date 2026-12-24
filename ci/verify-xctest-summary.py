#!/usr/bin/env python3
"""Fail closed on XCTest's actual result, independently of the command's exit status."""
import json
import pathlib
import sys


def verify(summary: dict) -> None:
    counts = [summary.get(key) for key in ("passedTests", "failedTests", "skippedTests")]
    if any(type(value) is not int or value < 0 for value in counts):
        raise ValueError("XCTest result is missing valid pass/fail/skip counts")
    passed, failed, skipped = counts
    if summary.get("result") != "Passed" or failed or passed == 0:
        raise ValueError(f"XCTest did not pass: result={summary.get('result')}, passed={passed}, failed={failed}, skipped={skipped}")


if __name__ == "__main__":
    try:
        summary = json.loads(pathlib.Path(sys.argv[1]).read_text())
        verify(summary)
    except (ValueError, OSError, IndexError) as error:
        print(f"ERROR: {error}", file=sys.stderr)
        raise SystemExit(1)
    print(f"Verified XCTest verdict: {summary['passedTests']} passed, {summary['skippedTests']} skipped")
