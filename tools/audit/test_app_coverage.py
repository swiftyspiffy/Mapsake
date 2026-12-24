import unittest

from app_coverage import harness, ratio, report_rows, source_path


class AppCoverageTests(unittest.TestCase):
    def test_mirror_names_and_relative_paths(self):
        relative = "Mapsake/Mapsake/App/RootView.swift"
        self.assertEqual(source_path("/tmp/another-checkout/" + relative), relative)
        self.assertEqual(source_path(relative), relative)

    def test_checkout_named_mapsake(self):
        checkout = "/tmp/Mapsake/"
        for path in ("Mapsake/Mapsake/App/RootView.swift", "Mapsake/MapsakeTV/MapsakeTVApp.swift"):
            self.assertEqual(source_path(checkout + path), path)
        self.assertIsNone(source_path(checkout + "Mapsake/Vendor/NFC/Reader.swift"))
        self.assertIsNone(source_path(checkout + "Mapsake/MapsakeBenchTests/SnapshotBench.swift"))

    def test_vendor_and_test_code_are_excluded(self):
        self.assertIsNone(source_path("/tmp/repo/Mapsake/Vendor/NFC/Reader.swift"))
        file = {"path": "/tmp/repo/Mapsake/Mapsake/App/RootView.swift",
                "coveredLines": 5, "executableLines": 20}
        rows = report_rows({"targets": [
            {"name": "Mapsake.app", "files": [file]},
            {"name": "MapsakeBenchTests.xctest", "files": [file]},
            {"name": "OpenSSL", "files": [file]},
        ]})
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]["covered"], 5)

    def test_harness_identification_does_not_remove_runtime_diagnostics(self):
        prefix = "Mapsake/Mapsake/"
        self.assertTrue(harness(prefix + "Bench/BenchFixtures.swift"))
        self.assertTrue(harness(prefix + "Features/Constellations/Debug/ConstellationFixtures.swift"))
        self.assertFalse(harness(prefix + "Services/PerformanceMonitor.swift"))

    def test_zero_denominator_is_unknown_not_full_coverage(self):
        self.assertIsNone(ratio(0, 0))
        self.assertEqual(ratio(0, 20), 0)
        self.assertEqual(ratio(5, 20), 25)


if __name__ == "__main__":
    unittest.main()
