#!/usr/bin/env python3
"""Do not let an all-skipped or wrong-device XCTest run pass a platform release gate."""
import json
import sys

METHODS = {
    "testAllFiveDestinationsAcrossLayouts", "testBatchCSVReviewOpensAndClosesWithoutImporting",
    "testColdLaunchResponsiveness", "testTripItHelpAndJSONReviewWithoutSaving",
    "testMacKeyboardDestinationsAndFileReview", "testProfileSaveCancelAndColdRelaunchPreserveInput",
    "testSettingsImportAndExportCancellation", "testToolsRepeatedPresentationAndDismissal",
}


def problems(summary, platform, tests, os_version, simulator=None):
    total = len(METHODS)
    expected = {"ipad11": (total - 1, 1, "iPad Air 11-inch (M3)"),
                "ipad13": (total - 1, 1, "iPad Pro 13-inch (M5)"),
                "iphone": (total - 1, 1, "iPhone 17e"), "duo": (total - 1, 1, "iPhone Duo"),
                "mac": (total, 0, None)}
    if platform not in expected:
        return ["Unknown runtime lane"]
    passed, skipped, model = expected[platform]
    errors = []
    if (summary.get("result") != "Passed" or summary.get("failedTests") != 0
            or summary.get("expectedFailures") != 0 or summary.get("passedTests") != passed
            or summary.get("skippedTests") != skipped or summary.get("totalTestCount") != total):
        errors.append("Require every platform method: all but the Mac-only skip pass on iOS; all pass on Mac")
    devices = summary.get("devicesAndConfigurations", [])
    if len(devices) != 1:
        errors.append("Require exactly one recorded platform/device")
    else:
        device = devices[0].get("device", {})
        if not device.get("osVersion"):
            errors.append("Missing tested OS version")
        elif device["osVersion"] != os_version:
            errors.append("Result OS does not match the requested runtime")
        reported_model = device.get("modelName")
        if platform == "duo":
            # Xcode 27.1 RC records "iPhone" for Duo. Bind that generic label to the
            # actual CoreSimulator device type and the very same xcresult UDID.
            if (not simulator or not device.get("deviceId")
                    or simulator.get("udid") != device["deviceId"]
                    or simulator.get("deviceTypeIdentifier") != "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo"
                    or simulator.get("runtime") != "com.apple.CoreSimulator.SimRuntime.iOS-27-1"):
                errors.append("Duo requires matching CoreSimulator type, runtime and xcresult device ID")
            if reported_model == "iPhone":
                reported_model = model
        if model and (reported_model != model or device.get("platform") != "iOS Simulator"):
            errors.append("Result does not describe the requested disposable device")
        if platform == "mac" and device.get("platform") not in ("macOS", "Mac Catalyst"):
            errors.append("Mac runtime verification cannot use an iOS Simulator result")
    cases = []
    def visit(nodes):
        for node in nodes:
            if node.get("nodeType") == "Test Case":
                cases.append(node)
            visit(node.get("children", []))
    visit(tests.get("testNodes", []))
    expected_ids = {"PlatformExperienceUITests/" + name + "()" for name in METHODS}
    if len(cases) != total or {node.get("nodeIdentifier") for node in cases} != expected_ids:
        errors.append("Require the exact platform journeys, not arbitrary or duplicate tests")
    for node in cases:
        mac_only = node.get("nodeIdentifier") == "PlatformExperienceUITests/testMacKeyboardDestinationsAndFileReview()"
        required = "Skipped" if mac_only and platform != "mac" else "Passed"
        if node.get("result") != required:
            errors.append("Unexpected journey outcome: " + str(node.get("nodeIdentifier")))
    return errors


if __name__ == "__main__":
    simulator = None
    if len(sys.argv) > 5:
        with open(sys.argv[5]) as stream:
            simulator = json.load(stream)
    with open(sys.argv[1]) as stream:
        summary = json.load(stream)
    with open(sys.argv[3]) as stream:
        errors = problems(summary, sys.argv[2], json.load(stream), sys.argv[4], simulator)
    if errors:
        raise SystemExit("Platform experience gate failed: " + "; ".join(errors))
    print("Platform runtime receipt verified")
