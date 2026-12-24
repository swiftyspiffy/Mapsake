#!/usr/bin/env python3
"""Regressions for release selection, evidence reuse and unsafe archive attempts."""
import copy
from contextlib import redirect_stderr
from datetime import datetime, timedelta, timezone
import importlib.util
import json
import io
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("scoped_gate", Path(__file__).with_name("release-validation.py"))
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
spec = importlib.util.spec_from_file_location("scoped_runner", Path(__file__).with_name("run-release-validation.py"))
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)
spec = importlib.util.spec_from_file_location("archive_gate", Path(__file__).with_name("verify-release-data-gate.py"))
archive = importlib.util.module_from_spec(spec)
spec.loader.exec_module(archive)
spec = importlib.util.spec_from_file_location("benchmark_compare", gate.REPO / "bench/compare.py")
compare = importlib.util.module_from_spec(spec)
spec.loader.exec_module(compare)


class ScopedReleaseTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.repo = Path(self.temporary.name)
        self.write(gate.PROJECT, "CURRENT_PROJECT_VERSION = 144;\nMARKETING_VERSION = 1.18.0;\nSETTING = safe;\n")
        self.tip = "Mapsake/Mapsake/Features/Profile/TipCalculatorToolView.swift"
        self.profile = "Mapsake/Mapsake/Features/Profile/ProfileEditView.swift"
        self.sun = "Mapsake/Mapsake/Features/Profile/SunMoonToolView.swift"
        for path in [self.tip, self.profile, self.sun, "ci/gate.sh"]:
            self.write(path, "original\n")
        for target, suites in {
            "MapsakeBenchTests": ["DataEvolutionBench", "ThemeContrastTests", "TravelTools114Tests", "FlightTimeZoneTests"],
            "MapsakeUITests": ["ReleaseLaunchUITests", "PlatformExperienceUITests", "TravelTools114UITests"],
            "MapsakeTVUITests": ["TVTravelToolsTests"],
        }.items():
            for suite in suites:
                relative = f"Mapsake/{target}/{suite}.swift"
                self.write(relative, (gate.REPO / relative).read_text())
        for relative in ["ci/source-tree-digest.py", "ci/release-validation.py", "ci/verify-xctest-summary.py", "bench/compare.py"]:
            self.write(relative, (gate.REPO / relative).read_text())
        self.write("bench/contracts.json", '{"rules": []}')
        self.baseline = {"schema": 1, "generatedAt": (datetime.now(timezone.utc) - timedelta(hours=1)).isoformat(),
                         "marketingVersion": "1.18.0", "build": "144", "result": "full.json",
                         **gate.source.source_state(self.repo)}
        self.result = {"releaseGatePassed": True, "sourceDigest": self.baseline["sourceDigest"],
                       "tiers": ["small", "medium", "stress"], "env": {"xcode": "27.1"}}
        gate.write_json(self.repo / "bench/results/full.json", self.result)
        self.save_baseline()

    def write(self, path, content):
        target = self.repo / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content)

    def save_baseline(self):
        gate.write_json(self.repo / gate.FULL_GATE, self.baseline)

    def change(self, path):
        with (self.repo / path).open("a") as stream:
            stream.write("changed\n")

    def receipt(self, plan):
        now = datetime.now(timezone.utc)
        lanes = {}
        for lane in plan["lanes"]:
            platform = lane["platform"]
            models = {"iphone": "iPhone 17e", "ipad11": "iPad Air 11-inch (M3)",
                      "ipad13": "iPad Pro 13-inch (M5)", "tv": "Apple TV 4K (3rd generation)"}
            device = {"platform": "macOS" if platform == "mac" else (
                "tvOS Simulator" if platform == "tv" else "iOS Simulator"),
                "deviceId": lane["id"], "modelName": models.get(platform, "Mac mini"),
                "osVersion": "26.5" if platform == "tv" or lane["scheme"] == "MapsakeBench" else "27.0"}
            cases = [{"nodeIdentifier": "/".join(test.split("/")[1:]) + "()", "result": "Passed"}
                     for test in lane["tests"]]
            lanes[lane["id"]] = {"laneId": lane["id"], "sourceDigest": plan["sourceDigest"],
                "planDigest": gate.digest_json(plan), "completedAt": now.isoformat(),
                "simulatorId": lane["id"], "xcodeVersion": "Xcode 27.1\nBuild version test",
                "testAccount": {"name": "mapsake-test", "uid": 502, "signedOut": True}, "cases": cases,
                "summary": {"result": "Passed", "passedTests": len(cases), "failedTests": 0, "skippedTests": 0,
                    "startTime": now.timestamp() - 60, "finishTime": now.timestamp() - 30,
                    "devicesAndConfigurations": [{"device": device}]}}
        return {"schema": 1, "plan": plan, "generatedAt": now.isoformat(), "lanes": lanes,
                "visualReview": {"sourceDigest": plan["sourceDigest"], "notes": "Fixture only; no real validation claimed"}}

    def scoped(self):
        self.change(self.tip)
        plan = gate.make_plan(self.repo)
        self.assertEqual(plan["mode"], "scoped")
        return plan, self.receipt(plan)

    def test_tip_change_selects_real_interaction_and_every_consuming_platform(self):
        plan, receipt = self.scoped()
        self.assertEqual({lane["platform"] for lane in plan["lanes"]}, {"iphone", "ipad11", "ipad13", "mac", "tv"})
        phone = next(lane for lane in plan["lanes"] if lane["id"] == "iphone-dark")
        self.assertIn("MapsakeUITests/TravelTools114UITests/testTipCalculatorSplitAndIncludedService", phone["tests"])
        self.assertNotIn("MapsakeUITests/PlatformExperienceUITests/testSettingsImportAndExportCancellation", phone["tests"])
        self.assertEqual(gate.verify_scoped(self.repo, receipt), plan)

    def test_docs_and_store_metadata_do_not_invalidate_app_evidence(self):
        self.write("notes.txt", "notes")
        self.write("fastlane/metadata/en-US/release_notes.txt", "notes")
        self.assertEqual(gate.make_plan(self.repo)["mode"], "unchanged")

    def test_unknown_shared_resource_and_ci_changes_require_full_validation(self):
        for path in ["Mapsake/Mapsake/Models/PlaceMark.swift",
                     "Mapsake/Mapsake/Services/Import.swift",
                     "Mapsake/Localizable.xcstrings", "ci/gate.sh"]:
            with self.subTest(path=path):
                if (self.repo / path).exists():
                    self.change(path)
                else:
                    self.write(path, "new")
                self.assertEqual(gate.make_plan(self.repo)["mode"], "full")
                (self.repo / path).unlink()
                if path in self.baseline["sourceManifest"]:
                    self.write(path, "original\n")

    def test_build_stamp_can_reuse_but_marketing_version_and_settings_cannot(self):
        original = (self.repo / gate.PROJECT).read_text()
        self.write(gate.PROJECT, original.replace("144", "145"))
        plan = gate.make_plan(self.repo)
        self.assertEqual(plan["mode"], "scoped")
        self.assertEqual([lane["id"] for lane in plan["lanes"]], ["native", "startup"])
        for value in [original.replace("1.18.0", "1.19.0"), original.replace("safe", "other")]:
            self.write(gate.PROJECT, value)
            self.assertEqual(gate.make_plan(self.repo)["mode"], "full")

    def test_added_deleted_and_renamed_views_cannot_reuse_old_coverage(self):
        old = (self.repo / self.tip).read_text()
        (self.repo / self.tip).unlink()
        self.write(self.tip.replace("TipCalculator", "NewTipCalculator"), old)
        self.assertEqual(gate.make_plan(self.repo)["mode"], "full")

    def test_cumulative_changes_do_not_reset_after_a_scoped_pass(self):
        plan, receipt = self.scoped()
        gate.write_json(self.repo / gate.SCOPED_GATE, receipt)
        self.change(self.profile)
        plan2 = gate.make_plan(self.repo)
        self.assertEqual(plan2["mode"], "scoped")
        self.assertEqual(set(plan2["changedFiles"]), {self.tip, self.profile})
        self.change(self.sun)
        self.assertEqual(gate.make_plan(self.repo)["mode"], "full")
        self.assertEqual(json.loads((self.repo / gate.FULL_GATE).read_text()), self.baseline)

    def test_old_or_missing_manifest_requires_a_full_pass(self):
        for change in [{"sourceManifest": None}, {"generatedAt": (datetime.now(timezone.utc) - timedelta(hours=73)).isoformat()},
                       {"generatedAt": (datetime.now(timezone.utc) + timedelta(hours=1)).isoformat()}]:
            gate.write_json(self.repo / gate.FULL_GATE, self.baseline | change)
            self.assertEqual(gate.make_plan(self.repo)["mode"], "full")

    def test_native_test_change_runs_that_suite_and_core_without_unrelated_ui(self):
        self.change("Mapsake/MapsakeBenchTests/TravelTools114Tests.swift")
        plan = gate.make_plan(self.repo)
        self.assertEqual([lane["id"] for lane in plan["lanes"]], ["native", "startup"])
        self.assertTrue(any("TravelTools114Tests/" in test for test in plan["lanes"][0]["tests"]))

    def test_source_or_baseline_changes_after_tests_reject_the_receipt(self):
        plan, receipt = self.scoped()
        self.change(self.tip)
        with self.assertRaises(ValueError):
            gate.verify_scoped(self.repo, receipt)
        self.write(self.tip, "original\nchanged\n")
        self.baseline["generatedAt"] = datetime.now(timezone.utc).isoformat()
        self.save_baseline()
        with self.assertRaises(ValueError):
            gate.verify_scoped(self.repo, receipt)

    def test_missing_lane_and_reused_theme_result_are_rejected(self):
        plan, receipt = self.scoped()
        del receipt["lanes"]["mac-dark"]
        with self.assertRaises(ValueError):
            gate.verify_scoped(self.repo, receipt)
        receipt = self.receipt(plan)
        receipt["lanes"]["mac-dark"] = receipt["lanes"]["mac-light"]
        with self.assertRaises(ValueError):
            gate.verify_scoped(self.repo, receipt)

    def test_failed_skipped_duplicate_missing_and_extra_cases_cannot_pass(self):
        plan, receipt = self.scoped()
        for kind in ["failed", "skipped", "duplicate", "missing", "extra"]:
            with self.subTest(kind=kind):
                broken = copy.deepcopy(receipt)
                evidence = broken["lanes"]["native"]
                if kind == "failed":
                    evidence["cases"][0]["result"] = "Failed"
                elif kind == "skipped":
                    evidence["summary"]["skippedTests"] = 1
                elif kind == "missing":
                    evidence["cases"].pop()
                elif kind == "extra":
                    evidence["cases"].append({"nodeIdentifier": "Other/test()", "result": "Passed"})
                else:
                    evidence["cases"][0] = evidence["cases"][1]
                with self.assertRaises(ValueError):
                    gate.verify_scoped(self.repo, broken)

    def test_wrong_platform_device_runtime_toolchain_or_account_cannot_pass(self):
        plan, receipt = self.scoped()
        for change in [{"platform": "macOS"}, {"modelName": "iPhone 17 Pro Max"}, {"osVersion": "26.5"}, {"deviceId": "other"}]:
            broken = copy.deepcopy(receipt)
            broken["lanes"]["startup"]["summary"]["devicesAndConfigurations"][0]["device"].update(change)
            with self.assertRaises(ValueError):
                gate.verify_scoped(self.repo, broken)
        for field, value in [("testAccount", {"name": "developer", "uid": 501, "signedOut": True}), ("xcodeVersion", "Xcode 28.0")]:
            broken = copy.deepcopy(receipt)
            broken["lanes"]["mac-light"][field] = value
            with self.assertRaises(ValueError):
                gate.verify_scoped(self.repo, broken)

    def test_stale_xctest_execution_and_absent_visual_review_cannot_pass(self):
        plan, receipt = self.scoped()
        broken = copy.deepcopy(receipt)
        broken["lanes"]["native"]["summary"]["startTime"] -= 7200
        with self.assertRaises(ValueError):
            gate.verify_scoped(self.repo, broken)
        receipt.pop("visualReview")
        with self.assertRaises(ValueError):
            gate.verify_scoped(self.repo, receipt)

    def test_runner_preserves_release_flags_and_exact_selected_tests(self):
        plan, _ = self.scoped()
        lane = next(lane for lane in plan["lanes"] if lane["id"] == "iphone-light")
        command = runner.xcode_command(self.repo, lane, "platform=iOS Simulator,id=test", Path("result"), Path("derived"))
        self.assertIn("Release", command)
        self.assertIn("SWIFT_ACTIVE_COMPILATION_CONDITIONS=RELEASE_LAUNCH_TEST", command)
        self.assertEqual({arg.removeprefix("-only-testing:") for arg in command if arg.startswith("-only-testing:")}, set(lane["tests"]))

    def test_mac_guard_refuses_owner_account_before_accessing_data(self):
        with patch.object(runner.os, "getuid", return_value=501), patch.object(runner, "checked") as checked:
            with self.assertRaises(ValueError):
                runner.mac_account()
            checked.assert_not_called()

    def test_normal_archive_verifier_accepts_full_and_scoped_then_rejects_missing_lane(self):
        with patch.object(archive, "REPO", self.repo):
            archive.verify_attestation()  # Unchanged complete reference still works.
            plan, receipt = self.scoped()
            gate.write_json(self.repo / gate.SCOPED_GATE, receipt)
            archive.verify_attestation()  # Normal path, no waiver or alternate archive script.
            del receipt["lanes"]["mac-dark"]
            gate.write_json(self.repo / gate.SCOPED_GATE, receipt)
            with self.assertRaises(SystemExit), redirect_stderr(io.StringIO()):
                archive.verify_attestation()

    def test_full_attestation_captures_manifest_only_for_the_actual_tested_source(self):
        import argparse
        digest = gate.source.source_digest(self.repo)
        arguments = argparse.Namespace(run=str(self.repo / "bench/results/full.json"),
            out=str(self.repo / gate.FULL_GATE), source_digest=digest,
            marketing_version="1.18.0", build="144")
        with patch.object(compare, "REPO_ROOT", str(self.repo)):
            compare.cmd_attest(arguments)
            recorded = json.loads((self.repo / gate.FULL_GATE).read_text())
            self.assertEqual(recorded["sourceManifest"], gate.source.source_state(self.repo)["sourceManifest"])
            self.change(self.tip)
            with self.assertRaises(ValueError):
                compare.cmd_attest(arguments)
            self.assertEqual(recorded, json.loads((self.repo / gate.FULL_GATE).read_text()))


if __name__ == "__main__":
    unittest.main()
