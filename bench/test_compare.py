#!/usr/bin/env python3

import argparse
import importlib.util
import json
import io
from pathlib import Path
import tempfile
import unittest
from contextlib import redirect_stdout


MODULE_PATH = Path(__file__).with_name("compare.py")
SPEC = importlib.util.spec_from_file_location("mapsake_compare", MODULE_PATH)
compare = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(compare)


def scenario(sid, median, p95=None, unit="ms", stddev=0):
    return {
        "id": sid, "op": None, "tier": "medium", "iterations": 5, "warmup": 0,
        "unit": unit, "median": median, "p95": median if p95 is None else p95,
        "min": median, "max": median, "mean": median, "stddev": stddev, "memDeltaMB": 0,
    }


def launch_snapshot(offset=0, include_content=True):
    names = {
        "appInit": 500, "containerReady": 550, "bootstrapStart": 900,
        "marksConfigured": 950, "geometryLoaded": 970, "monitorStart": 980,
        "firstInteractive": 990, "splashAnimationStart": 1000,
        "splashAnimationSettled": 1750, "atlasRenderRequested": 1750,
        "atlasReady": 1800, "atlasFirstRender": 1900, "atlasOverlaysApplied": 1920,
        "splashFadeStarted": 2370, "splashAnimationFinished": 2820,
    }
    if include_content:
        names["atlasContentRendered"] = 1970
    launch = [{"name": key, "ms": value + offset} for key, value in names.items()]
    snapshot = {
        "schema": 3,
        "generatedAt": "2026-08-01T00:00:04Z",
        "processStart": "2026-08-01T00:00:00Z",
        "device": {"osVersion": "Version 26.3.1", "model": "iPhone18,2"},
        "live": {"residentMB": 210, "thermal": "nominal"},
        "launch": launch,
        "samples": [{"t": 1.0, "residentMB": 80, "thermal": "nominal"},
                    {"t": 3.0, "residentMB": 205, "thermal": "nominal"}],
        "frames": {
            "totalHitches": 2,
            "byContext": {"launch": {"count": 1, "totalMS": 20, "worstMS": 20},
                          "atlas": {"count": 1, "totalMS": 45, "worstMS": 45}},
            "recent": [{"t": 1.2, "ms": 20, "context": "launch"},
                       {"t": 1.8, "ms": 45, "context": "atlas"}],
        },
        "recentOps": [{"t": 1.85, "name": "AtlasInitialContentToRender", "ms": 50}],
    }
    return snapshot


class CompareTests(unittest.TestCase):
    def test_benchmark_coverage_is_explicitly_opt_in(self):
        import xml.etree.ElementTree as ET
        scheme = Path(__file__).resolve().parents[1] / "Mapsake" / "Mapsake.xcodeproj" / "xcshareddata" / "xcschemes" / "MapsakeBench.xcscheme"
        self.assertEqual(ET.parse(scheme).find("TestAction").get("codeCoverageEnabled"), "NO")

    def test_benchmark_runner_disables_coverage_for_build_and_every_test_lane(self):
        import re
        runner = (Path(__file__).resolve().parents[1] / "ci" / "bench.sh").read_text()
        commands = re.findall(r'caffeinate -i xcodebuild (?:build-for-testing|test-without-building) \\\n(?:.*\\\n)*.*', runner)
        self.assertEqual(len(commands), 5)
        for command in commands:
            self.assertIn("-enableCodeCoverage NO", command)

    def test_storage_consent_is_mandatory_in_ui_coverage(self):
        self.assertEqual(compare.UI_CONTEXTS.get("feedback.storageConsent"), "settings")
        self.assertEqual(compare.UI_SNAPSHOT_CONTRACT.get("feedback.storageConsent"), 3)
        errors = compare.ui_snapshot_coverage_errors({}, requested_tier="medium")
        self.assertTrue(any("feedback.storageConsent@medium" in error for error in errors))

    def test_release1122_journeys_cannot_disappear_from_ui_coverage(self):
        for journey, context in [("settings.restore", "settings"), ("atlas.timeZoneOptions", "atlas"),
                                 ("atlas.timeZoneProjection", "atlas"), ("trips.coverSelection", None),
                                 ("navigation.firstInteraction", None)]:
            self.assertEqual(compare.UI_CONTEXTS[journey], context)
            self.assertEqual(compare.UI_SNAPSHOT_CONTRACT[journey], 3)
            errors = compare.ui_snapshot_coverage_errors({}, requested_tier="medium")
            self.assertTrue(any(f"{journey}@medium" in error for error in errors))

    def test_repeated_passport_journey_is_mandatory_and_covers_all_contexts(self):
        self.assertIn("passport.revisits", compare.UI_CONTEXTS)
        self.assertIsNone(compare.UI_CONTEXTS["passport.revisits"])
        self.assertEqual(compare.UI_SNAPSHOT_CONTRACT["passport.revisits"], 3)
        errors = compare.ui_snapshot_coverage_errors({}, requested_tier="medium")
        self.assertTrue(any("passport.revisits@medium" in error for error in errors))

    def test_removed_pdf_shortcut_requires_equivalent_replacement_coverage(self):
        for suffix in ["", ".hitchMS", ".worstHitchMS", ".peakResidentMB", ".residentGrowthMB"]:
            old = f"passport.pdfShortcut{suffix}@medium"
            new = f"passport.pdfSettings{suffix}@medium"
            self.assertEqual(compare.replaced_ui_journey(old, {new: {}}, "ui"), new)
            self.assertIsNone(compare.replaced_ui_journey(old, {}, "ui"))
            self.assertIsNone(compare.replaced_ui_journey(old, {new: {}}, "logic"))
            self.assertIsNone(compare.replaced_ui_journey(old.replace("@medium", "@stress"), {new: {}}, "ui"))
        self.assertIsNone(compare.replaced_ui_journey(
            "passport.pdfShortcutTypo@medium", {"passport.pdfSettingsTypo@medium": {}}, "ui"))
        self.assertIsNone(compare.replaced_ui_journey("atlas.panzoom@medium", {}, "ui"))

    def test_removed_atlas_cues_require_actual_filter_coverage_at_the_same_tier(self):
        for suffix in ["", ".hitchMS", ".worstHitchMS", ".peakResidentMB", ".residentGrowthMB"]:
            old = f"atlas.directionalCues{suffix}@medium"
            new = f"atlas.filters{suffix}@medium"
            self.assertEqual(compare.replaced_ui_journey(old, {new: {}}, "ui"), new)
            self.assertIsNone(compare.replaced_ui_journey(old, {}, "ui"))
            self.assertIsNone(compare.replaced_ui_journey(old, {new: {}}, "logic"))
            self.assertIsNone(compare.replaced_ui_journey(old.replace("@medium", "@stress"), {new: {}}, "ui"))
        self.assertIsNone(compare.replaced_ui_journey(
            "atlas.directionalCuesTypo@medium", {"atlas.filtersTypo@medium": {}}, "ui"))

    def test_p95_regression_is_detected_when_median_is_flat(self):
        base = scenario("x", 10, p95=12)
        current = scenario("x", 10, p95=20)
        label, _, _ = compare.verdict(base, current, stat="p95")
        self.assertEqual(label, "REGRESSION")

    def test_general_relative_p95_requires_fifteen_observations(self):
        self.assertFalse(compare.should_compare_relative_p95(5))
        self.assertFalse(compare.should_compare_relative_p95(14))
        self.assertTrue(compare.should_compare_relative_p95(15))

    def test_dedicated_tail_scenario_can_compare_five_observations(self):
        self.assertFalse(compare.should_compare_relative_p95(4, tail_only=True))
        self.assertTrue(compare.should_compare_relative_p95(5, tail_only=True))

    def test_zero_baseline_first_hitch_is_detected(self):
        label, _, _ = compare.verdict(
            scenario("x", 0, unit="count"), scenario("x", 3, unit="count"))
        self.assertEqual(label, "REGRESSION")

    def test_sparse_zero_median_hitches_are_treated_as_noisy(self):
        base = scenario("x", 0, p95=25.4, stddev=14.2)
        base["mean"] = 6.3
        current = scenario("x", 0, p95=29.9, stddev=15.7)
        current["mean"] = 11.4

        self.assertTrue(compare.is_unstable(base))
        self.assertTrue(compare.is_unstable(current))
        label, _, _ = compare.verdict(base, current, stat="p95")
        self.assertEqual(label, "unstable")

    def test_one_shot_remains_diagnostic_even_for_a_large_change(self):
        base = scenario("x", 20)
        current = scenario("x", 27)
        base["iterations"] = current["iterations"] = 1
        label, _, _ = compare.verdict(base, current)
        self.assertEqual(label, "unstable")
        current["median"] = current["p95"] = 40
        label, _, _ = compare.verdict(base, current)
        self.assertEqual(label, "unstable")

    def test_budget_gates_a_new_scenario_without_a_baseline(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "budgets.json"
            path.write_text(json.dumps({"rules": [{"pattern": "launch.*", "max": 100,
                                                     "unit": "ms", "stat": "p95"}]}))
            run = {"suite": "ui", "env": {"envKey": "sim-phone-ios26"},
                   "scenarios": [scenario("launch.new@medium", 90, p95=120)]}
            _, failures = compare.budget_violations(run, path)
            self.assertEqual(len(failures), 1)

    def test_logic_contract_catches_silently_skipped_scenarios(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "contracts.json"
            path.write_text(json.dumps({"rules": [{
                "suite": "logic", "kind": "sim", "tiers": ["medium", "small"],
                "minimumScenarios": 115,
            }]}))
            run = {"suite": "logic", "tiers": ["small", "medium"],
                   "env": {"kind": "sim"},
                   "scenarios": [scenario(f"engine.{index}@medium", 10)
                                 for index in range(114)]}
            self.assertEqual(len(compare.contract_violations(run, path)), 1)

    def test_contract_catches_duplicate_and_invalid_results(self):
        duplicate = scenario("duplicate@medium", 10)
        invalid = scenario("duplicate@medium", 10)
        invalid["p95"] = float("nan")
        invalid["iterations"] = 0
        run = {"suite": "logic", "tiers": ["medium"], "env": {"kind": "sim"},
               "scenarios": [duplicate, invalid]}
        failures = compare.contract_violations(run, None)
        self.assertTrue(any("duplicate scenario id" in item for item in failures))
        self.assertTrue(any("no measured iterations" in item for item in failures))
        self.assertTrue(any("non-finite p95" in item for item in failures))

    def test_contract_accepts_sustained_energy_units(self):
        units = ("s", "%", "core-s", "pp", "rank")
        run = {"suite": "ui", "tiers": ["stress"], "env": {"kind": "sim"},
               "scenarios": [scenario(f"energy.{unit}@stress", 1, unit=unit)
                             for unit in units]}
        self.assertEqual(compare.contract_violations(run, None), [])

    def test_contract_requires_named_data_integrity_scenarios(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "contracts.json"
            path.write_text(json.dumps({"requiredPatterns": [{
                "suite": "logic", "kind": "*", "whenTier": "medium",
                "pattern": "dataIntegrity.noOpReload@medium",
            }]}))
            run = {"suite": "logic", "tiers": ["medium"], "env": {"kind": "sim"},
                   "scenarios": [scenario("unrelated@medium", 10)]}
            failures = compare.contract_violations(run, path)
            self.assertTrue(any("dataIntegrity.noOpReload" in item for item in failures))
            run["scenarios"].append(scenario("dataIntegrity.noOpReload@medium", 10))
            self.assertEqual(compare.contract_violations(run, path), [])

    def test_large_preference_fixtures_are_required_only_on_simulators(self):
        contracts = json.loads(MODULE_PATH.with_name("contracts.json").read_text())
        patterns = [rule for rule in contracts["requiredPatterns"]
                    if rule["pattern"].startswith("atlas.photoProjectionIdentity@")]
        self.assertEqual({rule["whenTier"] for rule in patterns}, {"small", "medium", "stress"})
        self.assertTrue(all(rule["kind"] == "sim" for rule in patterns))
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "contracts.json"
            path.write_text(json.dumps({"requiredPatterns": patterns}))
            run = {"suite": "logic", "tiers": ["small", "medium", "stress"],
                   "env": {"kind": "device"}, "scenarios": [scenario("readOnly@medium", 1)]}
            self.assertEqual(compare.contract_violations(run, path), [])
            run["env"]["kind"] = "sim"
            self.assertEqual(len(compare.contract_violations(run, path)), 3)

    def test_removed_scenario_is_coverage_regression_across_suite_versions(self):
        # A harness version bump must not make a disappeared measurement silently acceptable.
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            base = {"suite": "logic", "suiteVersion": "old", "tiers": ["medium"],
                    "date": "2026-08-01T00:00:00Z", "git": {},
                    "env": {"envKey": "sim-phone-ios26"},
                    "scenarios": [scenario("engine.required@medium", 10)]}
            run = {**base, "suiteVersion": "new", "date": "2026-08-02T00:00:00Z",
                   "scenarios": []}
            base_path, run_path = directory / "base.json", directory / "run.json"
            base_path.write_text(json.dumps(base)); run_path.write_text(json.dumps(run))
            args = argparse.Namespace(
                run=str(run_path), baseline=str(base_path), strict=True, budgets=None,
                no_budgets=True, contracts=None, no_contracts=True, allow_env_drift=False)
            with redirect_stdout(io.StringIO()):
                self.assertEqual(compare.cmd_compare(args), 1)

    def test_operation_namespace_migration_preserves_coverage_across_suite_versions(self):
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            base = {"suite": "ui", "suiteVersion": "old", "tiers": ["medium"],
                    "date": "2026-08-01T00:00:00Z", "git": {},
                    "env": {"envKey": "sim-phone-ios26"},
                    "scenarios": [scenario("atlas.panzoom.AtlasOverlaysRebuild@medium", 10)]}
            run = {**base, "suiteVersion": "new", "date": "2026-08-02T00:00:00Z",
                   "scenarios": [scenario("atlas.panzoom.op.AtlasOverlaysRebuild@medium", 9)]}
            base_path, run_path = directory / "base.json", directory / "run.json"
            base_path.write_text(json.dumps(base)); run_path.write_text(json.dumps(run))
            args = argparse.Namespace(
                run=str(run_path), baseline=str(base_path), strict=True, budgets=None,
                no_budgets=True, contracts=None, no_contracts=True, allow_env_drift=False)
            output = io.StringIO()
            with redirect_stdout(output):
                self.assertEqual(compare.cmd_compare(args), 0)
            self.assertIn("renamed to atlas.panzoom.op.AtlasOverlaysRebuild@medium",
                          output.getvalue())

    def test_unobserved_ui_operation_is_zero_not_lost_journey_coverage(self):
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            base = {"suite": "ui", "suiteVersion": "2026.08", "tiers": ["medium"],
                    "date": "2026-08-01T00:00:00Z", "git": {},
                    "env": {"envKey": "sim-phone-ios26"},
                    "scenarios": [
                        scenario("atlas.panzoom@medium", 10),
                        scenario("atlas.panzoom.op.AtlasOverlaysRebuild@medium", 2),
                    ]}
            run = {**base, "date": "2026-08-02T00:00:00Z",
                   "scenarios": [scenario("atlas.panzoom@medium", 9)]}
            base_path, run_path = directory / "base.json", directory / "run.json"
            base_path.write_text(json.dumps(base)); run_path.write_text(json.dumps(run))
            args = argparse.Namespace(
                run=str(run_path), baseline=str(base_path), strict=True, budgets=None,
                no_budgets=True, contracts=None, no_contracts=True, allow_env_drift=False)
            output = io.StringIO()
            with redirect_stdout(output):
                self.assertEqual(compare.cmd_compare(args), 0)
            self.assertIn("diagnostic not observed", output.getvalue())

    def test_legacy_unobserved_ui_operation_is_zero_across_suite_versions(self):
        self.assertTrue(compare.optional_ui_diagnostic(
            "atlas.panzoom.AtlasAnnotationsRebuild@medium", "ui"))
        self.assertFalse(compare.optional_ui_diagnostic("engine.required@medium", "logic"))

    def test_common_metric_does_not_compare_across_measurement_versions(self):
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            base = {"suite": "logic", "suiteVersion": "old", "tiers": ["medium"],
                    "date": "2026-08-01T00:00:00Z", "git": {},
                    "env": {"envKey": "sim-phone-ios26"},
                    "scenarios": [scenario("engine@medium", 10)]}
            run = {**base, "suiteVersion": "new", "date": "2026-08-02T00:00:00Z",
                   "scenarios": [scenario("engine@medium", 100)]}
            base_path, run_path = directory / "base.json", directory / "run.json"
            base_path.write_text(json.dumps(base)); run_path.write_text(json.dumps(run))
            args = argparse.Namespace(
                run=str(run_path), baseline=str(base_path), strict=True, budgets=None,
                no_budgets=True, contracts=None, no_contracts=True, allow_env_drift=False)
            with redirect_stdout(io.StringIO()):
                self.assertEqual(compare.cmd_compare(args), 0)

    def test_ui_fold_derives_launch_phases_hitches_memory_and_ops(self):
        with tempfile.TemporaryDirectory() as temp:
            raw = Path(temp) / "raw"
            raw.mkdir()
            for seq in range(6):
                wrapper = {"scenario": "launch.cold@medium", "seq": seq,
                           "snapshot": json.dumps(launch_snapshot(offset=seq))}
                (raw / f"launch-{seq}.json").write_text(json.dumps(wrapper))
            out = Path(temp) / "ui.json"
            args = argparse.Namespace(raw_dir=str(raw), out=str(out), sim_name="iPhone 17 Pro Max",
                                      kind="sim", run_id="test", allow_partial=True)
            self.assertEqual(compare.cmd_ui_fold(args), 0)
            self.assertEqual(json.loads(out.read_text())["suiteVersion"], "2026.09.1")
            ids = {item["id"] for item in json.loads(out.read_text())["scenarios"]}
            self.assertIn("launch.cold.phase.atlasVisualReady@medium", ids)
            self.assertIn("launch.cold.splashMotion.worstHitchMS@medium", ids)
            self.assertIn("launch.cold.peakResidentMB@medium", ids)
            self.assertIn("launch.cold.op.AtlasInitialContentToRender@medium", ids)

    def test_ui_fold_fails_when_a_required_launch_marker_is_missing(self):
        with tempfile.TemporaryDirectory() as temp:
            raw = Path(temp) / "raw"
            raw.mkdir()
            for seq in range(6):
                wrapper = {"scenario": "launch.cold@medium", "seq": seq,
                           "snapshot": json.dumps(launch_snapshot(include_content=False))}
                (raw / f"launch-{seq}.json").write_text(json.dumps(wrapper))
            args = argparse.Namespace(raw_dir=str(raw), out=str(Path(temp) / "ui.json"),
                                      sim_name="iPhone 17 Pro Max", kind="sim", run_id="test",
                                      allow_partial=True)
            self.assertEqual(compare.cmd_ui_fold(args), 2)

    def test_ui_fold_fails_when_launch_markers_are_out_of_order(self):
        with tempfile.TemporaryDirectory() as temp:
            raw = Path(temp) / "raw"
            raw.mkdir()
            for seq in range(6):
                snapshot = launch_snapshot()
                for marker in snapshot["launch"]:
                    if marker["name"] == "atlasContentRendered":
                        marker["ms"] = 1850  # before overlays were applied at 1920
                wrapper = {"scenario": "launch.cold@medium", "seq": seq,
                           "snapshot": json.dumps(snapshot)}
                (raw / f"launch-{seq}.json").write_text(json.dumps(wrapper))
            args = argparse.Namespace(raw_dir=str(raw), out=str(Path(temp) / "ui.json"),
                                      sim_name="iPhone 17 Pro Max", kind="sim", run_id="test",
                                      allow_partial=True)
            self.assertEqual(compare.cmd_ui_fold(args), 2)

    def test_ui_fold_keeps_zero_hitches_and_attributes_window_ops(self):
        with tempfile.TemporaryDirectory() as temp:
            raw = Path(temp) / "raw"
            raw.mkdir()
            settle = launch_snapshot()
            settle["generatedAt"] = "2026-08-01T00:00:02Z"
            pre = launch_snapshot()
            pre["generatedAt"] = "2026-08-01T00:00:04Z"
            pre["frames"]["byContext"]["atlas"] = {"count": 1, "totalMS": 45, "worstMS": 45}
            pre["frames"]["totalHitches"] = 1
            post = launch_snapshot()
            post["generatedAt"] = "2026-08-01T00:00:08Z"
            post["frames"]["byContext"]["atlas"] = {"count": 1, "totalMS": 45, "worstMS": 45}
            post["frames"]["totalHitches"] = 1
            post["recentOps"].append({"t": 6.0, "name": "AtlasMutationToRender", "ms": 40})
            for seq, snapshot in enumerate((settle, pre, post)):
                wrapper = {"scenario": "atlas.granularity@medium", "seq": seq,
                           "snapshot": json.dumps(snapshot)}
                (raw / f"atlas-{seq}.json").write_text(json.dumps(wrapper))
            out = Path(temp) / "ui.json"
            args = argparse.Namespace(raw_dir=str(raw), out=str(out), sim_name="iPhone 17 Pro Max",
                                      kind="sim", run_id="test", allow_partial=True)
            self.assertEqual(compare.cmd_ui_fold(args), 0)
            rows = {item["id"]: item for item in json.loads(out.read_text())["scenarios"]}
            self.assertEqual(rows["atlas.granularity.hitchMS@medium"]["median"], 0)
            self.assertEqual(rows["atlas.granularity.worstHitchMS@medium"]["median"], 0)
            self.assertEqual(rows["atlas.granularity.op.AtlasMutationToRender@medium"]["median"], 40)

    def test_ui_fold_contract_catches_a_silently_missing_journey(self):
        with tempfile.TemporaryDirectory() as temp:
            raw = Path(temp) / "raw"
            raw.mkdir()
            for seq in range(6):
                wrapper = {"scenario": "launch.cold@medium", "seq": seq,
                           "snapshot": json.dumps(launch_snapshot(offset=seq))}
                (raw / f"launch-{seq}.json").write_text(json.dumps(wrapper))
            args = argparse.Namespace(raw_dir=str(raw), out=str(Path(temp) / "ui.json"),
                                      sim_name="iPhone 17 Pro Max", kind="sim", run_id="test",
                                      allow_partial=False)
            output = io.StringIO()
            with redirect_stdout(output):
                code = compare.cmd_ui_fold(args)
            self.assertEqual(code, 2)
            self.assertIn("atlas.panzoom@medium: coverage contract", output.getvalue())

    def test_ui_contract_registers_import_and_sync_journeys(self):
        expected = {
            "import.batchSources": "record",
            "import.templateExamples": "record",
            "sync.healthy": "atlas",
            "sync.warning": "atlas",
            "security.pinUnlock": "atlas",
            "security.biometricAuto": "atlas",
            "security.exportPIN": "settings",
            "settings.remoteMCP": "settings",
            "settings.importLiveActivity": "settings",
            "record.photoScopePrimaryAction": "record",
            "memories.notificationSettings": "memories",
            "passport.worldClockMovedToAtlas": "passport",
            "passport.favoriteClock": "worldClock",
            "passport.chipConsent": "profile",
            "passport.immediateLockGuard": "profile",
            "travelGames.open": "travelGames",
            "manualOnly.games": "travelGames",
            "country.weatherPrompt": "places",
            "feedback.thermalReport": "settings",
            "widgets.clockCatalog": "settings",
            "settings.photoRoutes": "settings",
            "qualityOfLife.dataTools": "settings",
            "qualityOfLife.settingsSearch": "settings",
            "qualityOfLife.globalSearch": "profile",
            "qualityOfLife.settingsCategories": "settings",
            "profile.tools": "profile",
            "profile.heroLayout": "profile",
            "profile.bannerEditor": "profile",
            "settings.storageConsumption": "settings",
            "tour.safeArea": "settings",
            "friends.activityTimeline": "friends",
            "passport.stampsToolbar": "passport",
            "atlas.boundaryFlags": "atlas",
            "atlas.photoBubbles": "atlas",
            "memories.hub": "memories",
            "settings.boundaryFlags": "settings",
            "passport.pdfSettings": "passport",
            "atlas.photoExclusionAcknowledgement": "atlas",
            "atlas.photoExclusionAcknowledgement.relaunch": "atlas",
            "atlas.photoExclusionAcknowledgement.newOutside": "atlas",
            "atlas.photoExclusionAcknowledgement.newExcluded": "atlas",
        }
        for journey, context in expected.items():
            self.assertEqual(compare.UI_CONTEXTS[journey], context)
            self.assertEqual(compare.UI_SNAPSHOT_CONTRACT[journey], 3)
        self.assertEqual(compare.UI_CONTEXTS["atlas.photoRoutes"], "atlas")
        self.assertEqual(compare.UI_SNAPSHOT_CONTRACT["atlas.photoRoutes"], 3)
        self.assertEqual(compare.UI_CONTEXTS["atlas.photoExclusion"], "atlas")
        self.assertEqual(compare.UI_SNAPSHOT_CONTRACT["atlas.photoExclusion"], 3)
        self.assertEqual(compare.UI_CONTEXTS["atlas.searchAndReset"], "atlas")
        self.assertEqual(compare.UI_SNAPSHOT_CONTRACT["atlas.searchAndReset"], 3)
        self.assertEqual(compare.UI_CONTEXTS["atlas.radiusToolHandoff"], "atlas")
        self.assertEqual(compare.UI_SNAPSHOT_CONTRACT["atlas.radiusToolHandoff"], 3)
        self.assertNotIn("atlas.directionalCues", compare.UI_CONTEXTS)
        self.assertNotIn("atlas.directionalCues", compare.UI_SNAPSHOT_CONTRACT)
        self.assertEqual(compare.UI_CONTEXTS["atlas.globeProjection"], "atlas")
        self.assertEqual(compare.UI_SNAPSHOT_CONTRACT["atlas.globeProjection"], 9)

    def test_ui_coverage_accepts_required_stress_journey_in_medium_lane(self):
        snapshots = {
            f"{base}@{'stress' if base == 'atlas.pressureGlobe' else 'medium'}": [None] * count
            for base, count in compare.UI_SNAPSHOT_CONTRACT.items()
        }
        self.assertEqual(compare.ui_snapshot_coverage_errors(snapshots, "medium"), [])
        self.assertEqual(compare.ui_snapshot_coverage_errors(snapshots), [])

    def test_ui_coverage_still_requires_complete_requested_lane(self):
        snapshots = {"atlas.pressureGlobe@stress": [None] * 3}
        errors = compare.ui_snapshot_coverage_errors(snapshots, "medium")
        self.assertTrue(any("launch.cold@medium: coverage contract" in item for item in errors))
        self.assertTrue(any("tabs.cycle@medium: coverage contract" in item for item in errors))
        self.assertFalse(any("launch.cold@stress" in item for item in errors))

    def test_ui_coverage_rejects_missing_or_undersized_pressure_case(self):
        snapshots = {
            f"{base}@medium": [None] * count
            for base, count in compare.UI_SNAPSHOT_CONTRACT.items()
            if base != "atlas.pressureGlobe"
        }
        for count in (0, 1, 2):
            snapshots["atlas.pressureGlobe@stress"] = [None] * count
            errors = compare.ui_snapshot_coverage_errors(snapshots, "medium")
            self.assertEqual(len(errors), 1)
            self.assertIn("atlas.pressureGlobe@stress: coverage contract requires 3", errors[0])

    def test_ui_coverage_rejects_wrong_tier_unknown_and_empty_runs(self):
        errors = compare.ui_snapshot_coverage_errors({"atlas.pressureGlobe@medium": [None] * 3}, "medium")
        self.assertTrue(any("atlas.pressureGlobe@medium: missing from" in item for item in errors))
        errors = compare.ui_snapshot_coverage_errors({"unknown@medium": [None] * 3}, "medium")
        self.assertTrue(any("unknown@medium: missing from" in item for item in errors))
        self.assertTrue(compare.ui_snapshot_coverage_errors({}))

    def test_photo_route_settings_memory_is_a_release_budget(self):
        policy = compare.load(Path(__file__).with_name("budgets.json"))
        rules = {rule["pattern"]: rule for rule in policy["rules"]}
        self.assertEqual(rules["settings.photoRoutes.peakResidentMB@*"]["max"], 400)
        self.assertEqual(rules["settings.photoRoutes.residentGrowthMB@*"]["max"], 100)

    def test_release1120_projection_engines_have_absolute_budgets(self):
        policy = compare.load(Path(__file__).with_name("budgets.json"))
        required = {
            "atlas.photoBubbles@medium",
            "atlas.flagPopulation@medium",
            "parks.photoProjection@medium",
            "memories.travelCalendar@medium",
            "memories.elevationSpeed@medium",
            "countryCount.itemized@medium",
            "pdf.travelReport@small",
            "diagnostics.performanceSnapshotPackage@medium",
        }
        for environment in ("sim-*", "device-*"):
            actual = {
                rule["pattern"] for rule in policy["rules"]
                if rule.get("environment") == environment
            }
            self.assertTrue(required.issubset(actual), (environment, required - actual))

    def test_trip_cover_fold_requires_active_trip_frame_context_samples(self):
        with tempfile.TemporaryDirectory() as temp:
            raw = Path(temp) / "raw"
            raw.mkdir()
            out = Path(temp) / "ui.json"
            args = argparse.Namespace(raw_dir=str(raw), out=str(out), sim_name="iPhone 17 Pro Max",
                                      kind="sim", run_id="test", allow_partial=True)
            for contexts, phase, expected in [
                ([], "active", 2), (["other", "other"], "active", 2),
                (["trips", "trips.editor"], "background", 2),
                (["trips.editor"], "active", 2),
                (["trips.editor", "trips.cover"], "active", 0),
            ]:
                for seq, elapsed in enumerate((2, 4, 12)):
                    snapshot = launch_snapshot()
                    snapshot["generatedAt"] = f"2026-08-01T00:00:{elapsed:02d}Z"
                    snapshot["samples"] = [
                        {"t": 6 + index * 2, "context": context, "phase": phase, "residentMB": 200}
                        for index, context in enumerate(contexts)
                    ] if seq == 2 else []
                    (raw / f"cover-{seq}.json").write_text(json.dumps({
                        "scenario": "trips.coverSelection@small", "seq": seq,
                        "snapshot": json.dumps(snapshot)}))
                with self.subTest(contexts=contexts, phase=phase), redirect_stdout(io.StringIO()):
                    self.assertEqual(compare.cmd_ui_fold(args), expected)

    def test_ui_filter_menu_requires_a_complete_atlas_window(self):
        self.assertEqual(compare.UI_CONTEXTS["atlas.filters"], "atlas")
        self.assertEqual(compare.UI_SNAPSHOT_CONTRACT["atlas.filters"], 3)
        errors = compare.ui_snapshot_coverage_errors({}, requested_tier="medium")
        self.assertTrue(any("atlas.filters@medium" in error for error in errors))

    def test_preview_telemetry_cannot_supply_missing_benchmark_windows(self):
        with tempfile.TemporaryDirectory() as temp:
            raw = Path(temp) / "raw"
            raw.mkdir()
            (raw / "preview.json").write_text(json.dumps({
                "scenario": "app-preview", "seq": 0,
                "snapshot": json.dumps(launch_snapshot())}))
            args = argparse.Namespace(raw_dir=str(raw), out=str(Path(temp) / "ui.json"),
                                      sim_name="iPhone 17 Pro Max", kind="sim", run_id="test",
                                      allow_partial=True, ui_tier="medium")
            for seq in range(6):
                (raw / f"launch-{seq}.json").write_text(json.dumps({
                    "scenario": "launch.cold@medium", "seq": seq,
                    "snapshot": json.dumps(launch_snapshot())}))
            with redirect_stdout(io.StringIO()):
                self.assertEqual(compare.cmd_ui_fold(args), 0)
                result = json.loads(Path(args.out).read_text())
                self.assertFalse(any(row["id"].startswith("app-preview") for row in result["scenarios"]))
                args.allow_partial = False
                self.assertEqual(compare.cmd_ui_fold(args), 2)
                args.allow_partial = True
                (raw / "launch-5.json").unlink()
                self.assertEqual(compare.cmd_ui_fold(args), 2)

    def test_ui_fold_builds_atlas_distributions_from_three_windows(self):
        with tempfile.TemporaryDirectory() as temp:
            raw = Path(temp) / "raw"
            raw.mkdir()
            for repetition, hitch_count in enumerate((1, 3, 6)):
                settle = launch_snapshot()
                settle["generatedAt"] = "2026-08-01T00:00:02Z"
                pre = launch_snapshot()
                pre["generatedAt"] = "2026-08-01T00:00:04Z"
                pre["frames"]["byContext"]["atlas"] = {
                    "count": 0, "totalMS": 0, "worstMS": 0}
                pre["frames"]["totalHitches"] = 0
                post = launch_snapshot()
                post["generatedAt"] = "2026-08-01T00:00:08Z"
                post["frames"]["byContext"]["atlas"] = {
                    "count": hitch_count, "totalMS": hitch_count * 20, "worstMS": 20}
                post["frames"]["totalHitches"] = hitch_count
                post["frames"]["recent"] = [
                    {"t": 6.0 + index / 10, "ms": 20 + index, "context": "atlas"}
                    for index in range(hitch_count)
                ]
                for offset, snapshot in enumerate((settle, pre, post)):
                    seq = repetition * 3 + offset
                    wrapper = {"scenario": "atlas.panzoom@medium", "seq": seq,
                               "snapshot": json.dumps(snapshot)}
                    (raw / f"atlas-{seq}.json").write_text(json.dumps(wrapper))
            out = Path(temp) / "ui.json"
            args = argparse.Namespace(raw_dir=str(raw), out=str(out), sim_name="iPhone 17 Pro Max",
                                      kind="sim", run_id="test", allow_partial=True)
            self.assertEqual(compare.cmd_ui_fold(args), 0)
            rows = {item["id"]: item for item in json.loads(out.read_text())["scenarios"]}
            self.assertEqual(rows["atlas.panzoom@medium"]["iterations"], 3)
            self.assertEqual(rows["atlas.panzoom@medium"]["median"], 3)
            self.assertGreater(rows["atlas.panzoom@medium"]["p95"], 5)

    def test_ui_fold_builds_sustained_energy_metrics_and_requires_real_dwell(self):
        with tempfile.TemporaryDirectory() as temp:
            raw = Path(temp) / "raw"
            raw.mkdir()
            for repetition, cpu in enumerate((18.0, 24.0, 30.0)):
                settle = launch_snapshot()
                settle["generatedAt"] = "2026-08-01T00:00:02Z"
                pre = launch_snapshot()
                pre["generatedAt"] = "2026-08-01T00:00:04Z"
                pre["live"]["thermal"] = "nominal"
                pre["data"] = {"atlasSpinTicks": 10}
                pre["samples"] = [{"t": 4.0, "residentMB": 200, "cpuPct": 3,
                                   "battery": 0.80, "thermal": "nominal", "phase": "active"}]
                post = launch_snapshot()
                post["data"] = {"atlasSpinTicks": 70}
                post["generatedAt"] = "2026-08-01T00:00:44Z"
                post["samples"] = [
                    {"t": float(t), "residentMB": 205,
                     "cpuPct": 90 if t <= 14 else cpu,
                     "battery": 0.80 if t <= 14 else 0.79,
                     "thermal": "fair" if t == 44 else "nominal",
                     "phase": "active"}
                    for t in range(6, 45, 2)
                ]
                for offset, snapshot in enumerate((settle, pre, post)):
                    seq = repetition * 3 + offset
                    wrapper = {"scenario": "atlas.sustainedEnergy@medium", "seq": seq,
                               "snapshot": json.dumps(snapshot)}
                    (raw / f"energy-{seq}.json").write_text(json.dumps(wrapper))
            out = Path(temp) / "ui.json"
            args = argparse.Namespace(raw_dir=str(raw), out=str(out), sim_name="iPhone 17 Pro Max",
                                      kind="sim", run_id="test", allow_partial=True)
            self.assertEqual(compare.cmd_ui_fold(args), 0)
            rows = {item["id"]: item for item in json.loads(out.read_text())["scenarios"]}
            self.assertEqual(rows["atlas.sustainedEnergy.averageCPU@medium"]["median"], 24)
            self.assertEqual(rows["atlas.sustainedEnergy.cpuCoreSeconds@medium"]["median"], 7.2)
            self.assertEqual(rows["atlas.sustainedEnergy.batteryDrop@medium"]["median"], 1)
            self.assertEqual(rows["atlas.sustainedEnergy.thermalRise@medium"]["median"], 1)
            self.assertEqual(rows["atlas.sustainedEnergy.cameraTicks@medium"]["median"], 60)
            self.assertEqual(compare.UI_SNAPSHOT_CONTRACT["atlas.sustainedEnergy"], 9)

    def test_ui_fold_rejects_a_short_energy_window(self):
        with tempfile.TemporaryDirectory() as temp:
            raw = Path(temp) / "raw"
            raw.mkdir()
            settle = launch_snapshot()
            settle["generatedAt"] = "2026-08-01T00:00:02Z"
            pre = launch_snapshot()
            pre["generatedAt"] = "2026-08-01T00:00:04Z"
            post = launch_snapshot()
            post["generatedAt"] = "2026-08-01T00:00:08Z"
            post["samples"] = [{"t": 6.0, "residentMB": 205, "cpuPct": 20,
                                "battery": -1, "thermal": "nominal", "phase": "active"}]
            for seq, snapshot in enumerate((settle, pre, post)):
                wrapper = {"scenario": "atlas.sustainedEnergy@medium", "seq": seq,
                           "snapshot": json.dumps(snapshot)}
                (raw / f"energy-{seq}.json").write_text(json.dumps(wrapper))
            args = argparse.Namespace(raw_dir=str(raw), out=str(Path(temp) / "ui.json"),
                                      sim_name="iPhone 17 Pro Max", kind="sim", run_id="test",
                                      allow_partial=True)
            self.assertEqual(compare.cmd_ui_fold(args), 2)

    def test_latest_reference_prefers_same_suite_version(self):
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            current = {
                "suite": "ui", "suiteVersion": "2026.08", "date": "2026-08-03T00:00:00Z",
                "tiers": ["medium"], "env": {"envKey": "sim-phone-ios26", "runtime": "26.3",
                                                    "xcode": "26.6", "deviceModel": "phone"},
                "scenarios": [],
            }
            current_path = directory / "current.json"
            current_path.write_text(json.dumps(current))
            old = dict(current, suiteVersion="2026.07", date="2026-08-02T00:00:00Z")
            same = dict(current, date="2026-08-01T00:00:00Z")
            (directory / "old.json").write_text(json.dumps(old))
            same_path = directory / "same.json"
            same_path.write_text(json.dumps(same))
            output = io.StringIO()
            with redirect_stdout(output):
                code = compare.cmd_latest_reference(
                    argparse.Namespace(run=str(current_path), results_dir=str(directory)))
            self.assertEqual(code, 0)
            self.assertEqual(output.getvalue().strip(), str(same_path))

    def test_strict_compare_rejects_environment_drift(self):
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            base = {"suite": "logic", "tiers": ["medium"], "git": {},
                    "env": {"envKey": "sim-phone-ios26", "kind": "sim",
                            "runtime": "26.3", "xcode": "26.5", "deviceModel": "phone"},
                    "scenarios": [scenario("engine@medium", 10)]}
            run = json.loads(json.dumps(base))
            run["env"]["xcode"] = "26.6"
            base_path, run_path = directory / "base.json", directory / "run.json"
            base_path.write_text(json.dumps(base)); run_path.write_text(json.dumps(run))
            args = argparse.Namespace(
                run=str(run_path), baseline=str(base_path), strict=True, budgets=None,
                no_budgets=True, contracts=None, no_contracts=True, allow_env_drift=False)
            with redirect_stdout(io.StringIO()):
                self.assertEqual(compare.cmd_compare(args), 2)


if __name__ == "__main__":
    unittest.main()
