#!/usr/bin/env python3
"""Focused regressions for the reproducible release-source digest."""

from pathlib import Path
import importlib.util
import tempfile
import unittest


SCRIPT = Path(__file__).with_name("source-tree-digest.py")
SPEC = importlib.util.spec_from_file_location("mapsake_source_digest", SCRIPT)
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class SourceTreeDigestTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory()
        self.repo = Path(self.temporary.name)
        for root in ("Mapsake", "bench", "ci"):
            (self.repo / root).mkdir()
        (self.repo / "Mapsake" / "Feature.swift").write_text("one")

    def tearDown(self) -> None:
        self.temporary.cleanup()

    def test_relevant_source_change_changes_digest(self) -> None:
        before = MODULE.source_digest(self.repo)
        (self.repo / "Mapsake" / "Feature.swift").write_text("two")
        self.assertNotEqual(before, MODULE.source_digest(self.repo))

    def test_resource_packer_changes_are_bound_to_release_evidence(self) -> None:
        before = MODULE.source_digest(self.repo)
        tools = self.repo / "tools" / "resources"
        tools.mkdir(parents=True)
        packer = tools / "pack_maps.swift"
        packer.write_text("lossless packer v1")
        after = MODULE.source_digest(self.repo)
        self.assertNotEqual(before, after)
        packer.write_text("lossless packer v2")
        self.assertNotEqual(after, MODULE.source_digest(self.repo))

    def test_appledouble_and_finder_metadata_do_not_change_digest(self) -> None:
        before = MODULE.source_digest(self.repo)
        (self.repo / "Mapsake" / "._Feature.swift").write_bytes(b"resource fork")
        (self.repo / "Mapsake" / ".DS_Store").write_bytes(b"finder metadata")
        self.assertEqual(before, MODULE.source_digest(self.repo))

    def test_benchmark_results_do_not_change_digest(self) -> None:
        before = MODULE.source_digest(self.repo)
        results = self.repo / "bench" / "results"
        results.mkdir()
        (results / "run.json").write_text("{}")
        self.assertEqual(before, MODULE.source_digest(self.repo))

    def test_benchmark_runner_binds_staged_source_before_test_execution(self) -> None:
        runner = SCRIPT.parent.parent.joinpath("bench/run.sh").read_text()
        fingerprint = runner.index('SOURCE_DIGEST=$(python3')
        staging = runner.index('rsync -az --delete')
        execution = runner.index('RUN_EXIT=0')
        self.assertLess(fingerprint, staging)
        self.assertLess(runner.index('"$STAGED_DIGEST" == "$SOURCE_DIGEST"'), execution)
        self.assertEqual(runner.count('SOURCE_DIGEST=$(python3'), 1)
        self.assertLess(runner.index('"$TESTED_DIGEST" == "$SOURCE_DIGEST"'),
                        runner.index('compare.py" stamp'))

    def test_release_attestation_rejects_local_edits_after_staging(self) -> None:
        runner = SCRIPT.parent.parent.joinpath("bench/run.sh").read_text()
        self.assertLess(runner.index('"$CURRENT_DIGEST" == "$SOURCE_DIGEST"'),
                        runner.index('compare.py" attest'))


if __name__ == "__main__":
    unittest.main()
