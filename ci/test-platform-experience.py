import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location("platform_receipt", Path(__file__).with_name("verify-platform-experience.py"))
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)


class PlatformReceiptTests(unittest.TestCase):
    def methods(self, platform="ipad11"):
        return {"testNodes": [{"children": [{"nodeType": "Test Case",
            "nodeIdentifier": "PlatformExperienceUITests/" + name + "()",
            "result": "Skipped" if name == "testMacKeyboardDestinationsAndFileReview" and platform != "mac" else "Passed"}
            for name in sorted(gate.METHODS)]}]}

    def problems(self, summary, platform="ipad11", tests=None, os_version="27.0"):
        return gate.problems(summary, platform, tests or self.methods(platform), os_version)

    def receipt(self):
        return {"result": "Passed", "failedTests": 0, "expectedFailures": 0,
                "passedTests": len(gate.METHODS) - 1, "skippedTests": 1, "totalTestCount": len(gate.METHODS),
                "devicesAndConfigurations": [{"device": {"platform": "iOS Simulator",
                    "modelName": "iPad Air 11-inch (M3)", "osVersion": "27.0"}}]}

    def test_valid_ipad_receipt(self):
        self.assertEqual(self.problems(self.receipt()), [])

    def test_batch_csv_review_is_a_required_journey(self):
        # A combined import crashed on Mac only; the gate must not pass without this journey.
        self.assertIn("testBatchCSVReviewOpensAndClosesWithoutImporting", gate.METHODS)
        tests = self.methods()
        tests["testNodes"][0]["children"] = [case for case in tests["testNodes"][0]["children"]
            if "testBatchCSVReview" not in case["nodeIdentifier"]]
        self.assertTrue(self.problems(self.receipt(), tests=tests))

    def test_duo_lane_requires_its_actual_device_and_runtime(self):
        value = self.receipt()
        self.assertTrue(self.problems(value, "duo", os_version="27.1"))
        value["devicesAndConfigurations"][0]["device"].update(
            modelName="iPhone", osVersion="27.1", deviceId="test-duo-id")
        proof = {"udid": "test-duo-id", "runtime": "com.apple.CoreSimulator.SimRuntime.iOS-27-1",
                 "deviceTypeIdentifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo"}
        self.assertTrue(self.problems(value, "duo", os_version="27.1"))
        self.assertEqual(gate.problems(value, "duo", self.methods("duo"), "27.1", proof), [])
        for change in ({"udid": "wrong-id"}, {"runtime": "com.apple.CoreSimulator.SimRuntime.iOS-27-0"},
                       {"deviceTypeIdentifier": "com.apple.CoreSimulator.SimDeviceType.iPad-Air-11-inch-M3"}):
            self.assertTrue(gate.problems(value, "duo", self.methods("duo"), "27.1", proof | change))
        self.assertTrue(self.problems(value, "iphone", os_version="27.1"))

    def test_all_skipped_is_not_a_success(self):
        value = self.receipt() | {"passedTests": 0, "skippedTests": len(gate.METHODS)}
        self.assertTrue(self.problems(value))

    def test_failure_and_missing_test_cannot_pass(self):
        total = len(gate.METHODS)
        for change in ({"failedTests": 1}, {"expectedFailures": 1}, {"totalTestCount": total - 1},
                       {"result": "Failed"}, {"passedTests": total - 2}, {"skippedTests": 2}):
            self.assertTrue(self.problems(self.receipt() | change))

    def test_ipad_cannot_prove_mac_or_iphone_compatibility(self):
        for platform in ("mac", "iphone", "ipad13", "typo"):
            self.assertTrue(self.problems(self.receipt(), platform))

    def test_missing_environment_is_rejected(self):
        for devices in ([], [{"device": {}}], [{}, {}]):
            self.assertTrue(self.problems(self.receipt() | {"devicesAndConfigurations": devices}))

    def test_mac_requires_every_test_to_run_natively(self):
        value = self.receipt() | {"passedTests": len(gate.METHODS), "skippedTests": 0,
            "devicesAndConfigurations": [{"device": {"platform": "macOS", "osVersion": "26.7"}}]}
        self.assertEqual(self.problems(value, "mac", os_version="26.7"), [])
        self.assertTrue(self.problems(value | {"skippedTests": 1}, "mac", os_version="26.7"))

    def test_wrong_os_cannot_stand_in_for_review_os(self):
        self.assertTrue(self.problems(self.receipt(), os_version="26.5"))

    def test_unrelated_duplicate_or_wrongly_skipped_methods_rejected(self):
        for change in ("unrelated", "duplicate", "skipped"):
            tests = self.methods()
            cases = tests["testNodes"][0]["children"]
            if change == "unrelated":
                cases[0]["nodeIdentifier"] = "SomeOtherSuite/testSomething()"
            elif change == "duplicate":
                cases[0] = cases[1].copy()
            else:
                cases[0]["result"] = "Skipped"
            self.assertTrue(self.problems(self.receipt(), tests=tests))


if __name__ == "__main__":
    unittest.main()
