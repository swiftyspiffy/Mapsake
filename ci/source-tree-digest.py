#!/usr/bin/env python3
"""Print a stable digest of every release-relevant source, test, and gate file."""

from pathlib import Path
import hashlib
import sys


def source_files(repo: Path):
    roots = [
        repo / "Mapsake", repo / "bench", repo / "ci",
        repo / "tools" / "gazetteer", repo / "tools" / "resources",
    ]
    files = []
    for root in roots:
        for path in root.rglob("*"):
            if not path.is_file():
                continue
            relative = path.relative_to(repo)
            if relative.parts[:2] in (("bench", "results"), ("bench", "baselines")):
                continue
            if any(part in {"DerivedData", "build", ".build", "xcuserdata", "__pycache__", "cache"}
                   for part in relative.parts):
                continue
            # Finder resource forks and directory metadata are ignored by Git and are not part of
            # a clean archive. Letting them into the digest makes an otherwise identical checkout
            # fail the release gate merely because it was copied from a Mac at some point.
            if path.name.startswith("._") or path.name == ".DS_Store":
                continue
            if path.name.endswith(".xcuserstate"):
                continue
            files.append((relative.as_posix(), path))
    return sorted(files)


def source_state(repo: Path) -> dict:
    """Keep the original byte-level digest, plus per-file evidence for scoped checks."""
    digest = hashlib.sha256()
    manifest = {}
    project_hash = None
    for relative, path in source_files(repo):
        content = path.read_bytes()
        digest.update(relative.encode("utf-8"))
        digest.update(b"\0")
        digest.update(content)
        digest.update(b"\0")
        manifest[relative] = hashlib.sha256(content).hexdigest()
        if relative == "Mapsake/Mapsake.xcodeproj/project.pbxproj":
            # Only a build-number bump is eligible for reuse. Marketing versions,
            # dependencies, membership and every other build setting still invalidate it.
            import re
            normalized = re.sub(rb"\bCURRENT_PROJECT_VERSION = [0-9]+;",
                                b"CURRENT_PROJECT_VERSION = BUILD;", content)
            project_hash = hashlib.sha256(normalized).hexdigest()
    return {"sourceDigest": digest.hexdigest(), "sourceManifest": manifest,
            "projectContentHash": project_hash}


def source_digest(repo: Path) -> str:
    return source_state(repo)["sourceDigest"]


if __name__ == "__main__":
    root = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else Path(__file__).resolve().parents[1]
    print(source_digest(root))
