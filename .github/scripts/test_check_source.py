"""Exercise the same committed snapshots and event payloads the workflow reads."""

import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from check_source import violation


CHECK = Path(__file__).resolve().with_name("check_source.py")


class SourceGuardTests(unittest.TestCase):
    def test_production_settings(self):
        for filename, value in [
            ("project.pbxproj", b"DEVELOPMENT_TEAM = EXAMPLE123;"),
            ("project.pbxproj", b"PRODUCT_BUNDLE_IDENTIFIER = invalid.example.app;"),
            ("App.swift", b"group.sample." + b"LivedVisitedNext"),
            ("Info.plist", b"com.googleusercontent.apps." + b"12345-sample"),
            ("Client.swift", b'static let clientID = ' + b'"sample"'),
            ("bench/run.sh", b'host="sample"'),
            ("notes.txt", b"TEST" + b"1" * 6),
            ("notes.txt", b"a" * 32),
            ("config", b"-----BEGIN " + b"PRIVATE KEY-----"),
            ("example", b"AIza" + b"x" * 35),
        ]:
            with self.subTest(filename=filename):
                self.assertIsNotNone(violation(filename.encode(), value))

    def test_hosted_services_require_private_staging(self):
        path = b"Mapsake/Mapsake/Services/FeedbackService.swift"
        declaration = b"nonisolated enum HostedServices {\n    static let enabled = "
        self.assertIsNone(violation(path, declaration + b"false\n}"))
        self.assertIsNotNone(violation(path, declaration + b"true\n}"))

    def test_public_placeholders(self):
        self.assertIsNone(violation(b"project.pbxproj", b'DEVELOPMENT_TEAM = "";'))
        self.assertIsNone(violation(b"App.swift", b'static let clientID = ""'))
        self.assertIsNone(violation(b"Info.plist", b"com.googleusercontent.apps.example"))

    def test_intermediate_commit_and_ignored_paths(self):
        with tempfile.TemporaryDirectory() as directory:
            repo = Path(directory)

            def git(*args):
                return subprocess.check_output(["git", *args], cwd=repo).decode().strip()

            def scan(event):
                payload = repo / "event.json"
                payload.write_text(json.dumps(event))
                return subprocess.run([sys.executable, "-I", CHECK, payload], cwd=repo,
                                      capture_output=True, text=True)

            git("init", "-q")
            git("config", "user.name", "Test")
            git("config", "user.email", "test@example.org")
            git("config", "commit.gpgsign", "false")
            git("config", "core.hooksPath", str(repo / "no-hooks"))
            (repo / ".gitignore").write_text("/settings.json\n")
            git("add", ".gitignore")
            git("commit", "-qm", "Clean source")
            base = git("rev-parse", "HEAD")

            (repo / "settings.json").write_text("{}")
            (repo / "Client file.swift").write_text('let clientID = ' + '"sensitive-sample"')
            git("add", "-f", "settings.json", "Client file.swift")
            git("commit", "-qm", "Accidental configuration")
            bad = git("rev-parse", "HEAD")
            git("revert", "--no-edit", "HEAD")
            head = git("rev-parse", "HEAD")

            clean = scan({})
            self.assertEqual(clean.returncode, 0, clean.stderr)
            for event in [{"commits": [{"id": bad}, {"id": head}]},
                          {"pull_request": {"base": {"sha": base}}}]:
                result = scan(event)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(bad[:12], result.stdout)
                self.assertIn("settings.json", result.stdout)
                self.assertIn("Client file.swift", result.stdout)
                self.assertNotIn("sensitive-sample", result.stdout + result.stderr)
