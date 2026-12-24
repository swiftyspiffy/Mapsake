"""Check committed source snapshots without access to distribution settings."""

import json
import os
from pathlib import Path
import re
import subprocess
import sys


def git(*args):
    return subprocess.check_output(["git", *args])


def revisions(event):
    head = git("rev-parse", "HEAD").decode().strip()
    if "pull_request" in event:
        base = event["pull_request"]["base"]["sha"]
        return git("rev-list", f"{base}..{head}").decode().splitlines() or [head]

    commits = event.get("commits") or []
    if len(commits) >= 2048:
        sys.exit("Push may exceed the event commit limit. Check smaller batches.")
    return list(dict.fromkeys([head, *(commit["id"] for commit in commits)]))


def violation(path, data):
    # Check identifiers wherever they occur, including comments and test fixtures.
    lower = data.lower()
    if re.search(rb"\.(?:livedvisitednext|ts\.net)\b", lower):
        return "private bundle identifier or host"
    if b"googleusercontent" in lower and re.search(
        rb"[a-z0-9-]\.apps\.googleusercontent\.com|com\.googleusercontent\.apps\.(?!example\b)[a-z0-9_-]+",
        lower,
    ):
        return "OAuth client or redirect"
    if b"-----begin " in lower and re.search(rb"-----begin [a-z0-9 ]*private key-----", lower):
        return "private key"
    if b"clientid" in lower and re.search(rb'\b(?:let|var)\s+clientid(?:\s*:\s*string)?\s*=\s*"[^"]+', lower):
        return "OAuth client"
    if b"AIza" in data and re.search(rb"AIza[\w-]{35}", data):
        return "Google API key"
    # Also catch IDs copied as standalone values outside their usual files.
    if b"\0" not in data and re.search(
        rb"""(?m)(?:^|["'])(?:(?=[A-Z0-9]{0,9}\d)(?=[A-Z0-9]{0,9}[A-Z])[A-Z0-9]{10}"""
        rb"""|\d{6,}-[a-z0-9]{32}|[a-f0-9]{32})(?=$|["'])""", data
    ):
        return "possible signing or OAuth identifier"
    if path.endswith((b".pbxproj", b".xcconfig")):
        for key, value in re.findall(
            rb"(?m)^[ \t]*(DEVELOPMENT_TEAM|PRODUCT_BUNDLE_IDENTIFIER|INFOPLIST_KEY_WKCompanionAppBundleIdentifier)"
            rb"(?:\[[^\]]+\])?\s*=\s*([^;\n]*)", data
        ):
            value = value.strip().strip(b'"')
            if key == b"DEVELOPMENT_TEAM":
                if value:
                    return "signing team"
            elif not re.fullmatch(rb"org\.example\.Mapsake(?:\.[\w-]+)*", value):
                return "bundle identifier"
    if path.endswith(b"/FeedbackService.swift") and re.search(
        rb"enum\s+HostedServices\s*\{[^}]*\benabled\s*(?::\s*Bool\s*)?=\s*true\b", data
    ):
        return "hosted services enabled in source"
    if path == b"bench/run.sh" and (
        b"MAPSAKE_MAC_HOST:?" not in data or b".mapsake-revision" in data
    ):
        return "private benchmark configuration"


def check(commits):
    # A file can change and then be restored within a single push. Read each
    # distinct version once, straight from Git, without following symlinks.
    versions = {}
    paths = {}
    for commit in commits:
        for entry in git("ls-tree", "-rz", commit).split(b"\0")[:-1]:
            meta, path = entry.split(b"\t", 1)
            _, kind, oid = meta.split()
            paths.setdefault(path, commit)
            if kind == b"blob":
                versions.setdefault((path, oid), commit)

    if not paths:
        return []
    ignored = subprocess.run(
        ["git", "check-ignore", "--no-index", "--stdin", "-z"],
        input=b"\0".join(paths) + b"\0", stdout=subprocess.PIPE,
    )
    if ignored.returncode not in (0, 1):
        sys.exit("Unable to check distribution file exclusions.")
    excluded = set(ignored.stdout.split(b"\0")[:-1])
    findings = [(paths[p], p, "ignored file committed") for p in sorted(excluded)]
    with subprocess.Popen(
        ["git", "cat-file", "--batch"], stdin=subprocess.PIPE, stdout=subprocess.PIPE
    ) as blobs:
        for (path, oid), commit in versions.items():
            if path in excluded:
                continue
            blobs.stdin.write(oid + b"\n")
            blobs.stdin.flush()
            _, kind, size = blobs.stdout.readline().split()
            if kind != b"blob":
                sys.exit("Expected a source file.")
            data = blobs.stdout.read(int(size))
            if blobs.stdout.read(1) != b"\n":
                sys.exit("Incomplete file read.")
            problem = violation(path, data)
            if problem:
                findings.append((commit, path, problem))
        blobs.stdin.close()
        if blobs.wait():
            sys.exit("Unable to read committed files.")
    return findings


if __name__ == "__main__":
    event = json.loads(Path(sys.argv[1]).read_text()) if len(sys.argv) > 1 else {}
    commits = revisions(event)
    problems = check(commits)
    for commit, path, reason in problems[:50]:
        location = "[private filename]" if violation(b"", path) else json.dumps(os.fsdecode(path))
        print(f"{commit[:12]} {reason} in {location}")
    if problems:
        sys.exit(f"Found {len(problems)} private configuration or file issue(s). Review the affected commits.")
    print(f"Source guard passed for {len(commits)} commit(s).")
