#!/usr/bin/env python3
"""Plan and verify scoped release checks against the last complete native gate.

Unknown inputs require the existing full release workflow. Scoped results never
replace or refresh the complete gate, so cumulative changes and its 72h expiry remain.
"""
import argparse
from datetime import datetime, timezone
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import sys


REPO = Path(__file__).resolve().parents[1]
FULL_GATE = "bench/results/release-gate.json"
SCOPED_GATE = "bench/results/scoped-release-gate.json"
PLAN = "bench/results/scoped-release-plan.json"
PROJECT = "Mapsake/Mapsake.xcodeproj/project.pbxproj"
MAX_AGE = 72 * 3600


def module(name, filename):
    spec = importlib.util.spec_from_file_location(name, Path(__file__).with_name(filename))
    value = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(value)
    return value


source = module("release_source", "source-tree-digest.py")
xctest = module("release_xctest", "verify-xctest-summary.py")

# Exact reviewed inputs, not a blanket Features/** shortcut. Changes to models,
# engines, localization, helpers, target membership, CI or new/deleted files go full.
# Tests for each rule must exercise the actual changed interaction on every consumer.
TOOLS_TESTS = ["MapsakeBenchTests/TravelTools114Tests"]
RULES = {
    "TipCalculatorToolView.swift": ("tip", TOOLS_TESTS,
        ["MapsakeUITests/TravelTools114UITests/testTipCalculatorSplitAndIncludedService"]),
    "SunMoonToolView.swift": ("sunmoon", TOOLS_TESTS,
        ["MapsakeUITests/TravelTools114UITests/testSunMoonPinnedTimeAndDayControlsUpdatePreview"]),
    "TravelClockToolsView.swift": ("clocks", TOOLS_TESTS + ["MapsakeBenchTests/FlightTimeZoneTests"],
        ["MapsakeUITests/TravelTools114UITests/testToolsAndTimeControlsRemainReachableInBothThemes",
         "MapsakeUITests/TravelTools114UITests/testClockDetailsCollapseWithoutRemovingCities"]),
    "ProfileEditView.swift": ("profile", [],
        ["MapsakeUITests/PlatformExperienceUITests/testProfileSaveCancelAndColdRelaunchPreserveInput"]),
}
CORE = ["MapsakeBenchTests/DataEvolutionBench", "MapsakeBenchTests/ThemeContrastTests"]
STARTUP = "MapsakeUITests/ReleaseLaunchUITests/testRealFirstLaunchExploreBackgroundAndRelaunch"
COLD_LAUNCH = "MapsakeUITests/PlatformExperienceUITests/testColdLaunchResponsiveness"
TV_TOOLS = "MapsakeTVUITests/TVTravelToolsTests/testToolsReachableWithRemoteAndBackRestoresCatalog"


def digest_json(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


def write_json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(json.dumps(value, indent=2, sort_keys=True) + "\n")
    temporary.replace(path)


def check_age(value):
    timestamp = datetime.fromisoformat(value.replace("Z", "+00:00"))
    age = (datetime.now(timezone.utc) - timestamp).total_seconds()
    if not 0 <= age <= MAX_AGE:
        raise ValueError("full validation is required: evidence is older than 72 hours or in the future")


def version(repo):
    project = (repo / PROJECT).read_text()
    values = {}
    for key in ["MARKETING_VERSION", "CURRENT_PROJECT_VERSION"]:
        matches = set(re.findall(r"\b" + key + r" = ([^;]+);", project))
        if len(matches) != 1:
            raise ValueError(f"inconsistent or missing {key}")
        values[key] = matches.pop()
    return {"marketingVersion": values["MARKETING_VERSION"], "build": values["CURRENT_PROJECT_VERSION"]}


def expand(repo, selectors):
    """Expand classes to exact test IDs; no empty or misspelled selector can pass."""
    tests = set()
    for selector in selectors:
        parts = selector.split("/")
        if len(parts) not in (2, 3) or any(not re.fullmatch(r"\w+", part) for part in parts):
            raise ValueError(f"invalid XCTest selector: {selector}")
        target, suite = parts[:2]
        text = (repo / "Mapsake" / target / (suite + ".swift")).read_text()
        methods = set(re.findall(r"\bfunc (test\w+)\s*\(\s*\)", text))
        if len(parts) == 3:
            if parts[2] not in methods:
                raise ValueError(f"missing XCTest method: {selector}")
            methods = {parts[2]}
        if not methods:
            raise ValueError(f"empty XCTest suite: {selector}")
        tests.update(f"{target}/{suite}/{method}" for method in methods)
    return sorted(tests)


def make_plan(repo):
    state = source.source_state(repo)
    plan = {"schema": 1, **version(repo), "sourceDigest": state["sourceDigest"],
            "mode": "full", "reasons": [], "changedFiles": [], "lanes": []}
    baseline_path = repo / FULL_GATE
    if not baseline_path.is_file():
        plan["reasons"] = ["No complete native gate exists."]
        return plan
    baseline = json.loads(baseline_path.read_text())
    plan["baselineDigest"] = digest_json(baseline)
    plan["baselineSourceDigest"] = baseline.get("sourceDigest")
    try:
        check_age(baseline["generatedAt"])
    except (ValueError, KeyError) as error:
        plan["reasons"] = [str(error)]
        return plan
    result_name = baseline.get("result", "")
    if not result_name or Path(result_name).name != result_name:
        plan["reasons"] = ["Invalid full-gate result path."]
        return plan
    result_path = repo / "bench/results" / result_name
    if not result_path.is_file():
        plan["reasons"] = ["The full-gate benchmark result is missing."]
        return plan
    result = json.loads(result_path.read_text())
    if (result.get("releaseGatePassed") is not True
            or result.get("sourceDigest") != baseline.get("sourceDigest")
            or set(result.get("tiers", [])) != {"small", "medium", "stress"}):
        plan["reasons"] = ["The full-gate result is not a complete passing reference."]
        return plan
    plan["baselineResultDigest"] = digest_json(result)
    plan["baselineXcode"] = result.get("env", {}).get("xcode")
    if not plan["baselineXcode"]:
        plan["reasons"] = ["The full-gate result has no toolchain provenance."]
        return plan
    previous = baseline.get("sourceManifest")
    if not previous or not baseline.get("projectContentHash"):
        plan["reasons"] = ["The next full native gate must capture a per-file source manifest before scoped reuse."]
        return plan
    changed = sorted(path for path in previous.keys() | state["sourceManifest"].keys()
                     if previous.get(path) != state["sourceManifest"].get(path))
    plan["changedFiles"] = changed
    groups, native, ui, tv = set(), set(CORE), set(), False
    for path in changed:
        if path == PROJECT and state["projectContentHash"] == baseline["projectContentHash"]:
            continue  # Build stamp only. All other project settings remain covered by the hash.
        if path not in previous or path not in state["sourceManifest"]:
            plan["reasons"].append(f"Added or deleted release input: {path}")
            continue
        prefix = "Mapsake/Mapsake/Features/Profile/"
        rule = RULES.get(path.removeprefix(prefix)) if path.startswith(prefix) else None
        if rule:
            group, native_selectors, ui_selectors = rule
            groups.add(group)
            native.update(native_selectors)
            ui.update(ui_selectors)
            # The three tool views are explicitly shared with the TV target.
            tv |= group != "profile"
        elif path.startswith("Mapsake/MapsakeBenchTests/") and path.endswith("Tests.swift"):
            suite = Path(path).stem
            groups.add("native-tests")
            native.add("MapsakeBenchTests/" + suite)
        else:
            plan["reasons"].append(f"Shared, high-risk or unmapped release input: {path}")
    if len(groups) > 2:
        plan["reasons"].append("More than two feature areas changed since the last complete gate.")
    if plan["reasons"]:
        return plan
    if baseline.get("marketingVersion") != plan["marketingVersion"]:
        plan["reasons"] = ["Marketing version changed; establish a full release baseline."]
        return plan
    plan["mode"] = "scoped" if changed else "unchanged"
    plan["areas"] = sorted(groups)
    if not changed:
        return plan
    plan["lanes"] = [{"id": "native", "platform": "iphone", "scheme": "MapsakeBench",
                      "tests": expand(repo, native), "theme": "light"},
                     {"id": "startup", "platform": "iphone", "scheme": "MapsakeReleaseSmoke",
                      "tests": expand(repo, [STARTUP]), "theme": "light"}]
    if ui:
        for platform in ["iphone", "ipad11", "ipad13", "mac"]:
            for theme in ["light", "dark"]:
                plan["lanes"].append({"id": platform + "-" + theme, "platform": platform,
                    "scheme": "MapsakeReleaseSmoke", "theme": theme,
                    "tests": expand(repo, ui | {COLD_LAUNCH})})
    if tv:
        plan["lanes"].append({"id": "tv-tools", "platform": "tv", "scheme": "MapsakeTV",
                              "theme": "light", "tests": expand(repo, [TV_TOOLS])})
    return plan


def test_cases(tests):
    found = []
    def visit(nodes):
        for node in nodes:
            if node.get("nodeType") == "Test Case":
                found.append(node)
            visit(node.get("children", []))
    visit(tests.get("testNodes", []))
    return found


def verify_lane(plan, lane, evidence):
    if (evidence.get("laneId") != lane["id"] or evidence.get("sourceDigest") != plan["sourceDigest"]
            or evidence.get("planDigest") != digest_json(plan)):
        raise ValueError(f"{lane['id']}: evidence belongs to a different source or selection")
    summary = evidence["summary"]
    xctest.verify(summary)
    if summary.get("skippedTests") or summary.get("expectedFailures", 0):
        raise ValueError(f"{lane['id']}: skipped/expected-failure tests cannot satisfy the selection")
    cases = evidence["cases"]
    expected = {"/".join(test.split("/")[1:]) + "()" for test in lane["tests"]}
    if (summary["passedTests"] != len(expected) or len(cases) != len(expected)
            or {case.get("nodeIdentifier") for case in cases} != expected
            or any(case.get("result") != "Passed" for case in cases)):
        raise ValueError(f"{lane['id']}: missing, duplicate, extra or failed XCTest methods")
    devices = summary.get("devicesAndConfigurations", [])
    platform = "macOS" if lane["platform"] == "mac" else (
        "tvOS Simulator" if lane["platform"] == "tv" else "iOS Simulator")
    models = {"iphone": "iPhone 17e", "ipad11": "iPad Air 11-inch (M3)",
              "ipad13": "iPad Pro 13-inch (M5)", "tv": "Apple TV 4K (3rd generation)"}
    if len(devices) != 1 or devices[0].get("device", {}).get("platform") != platform:
        raise ValueError(f"{lane['id']}: wrong or missing execution platform")
    if lane["platform"] != "mac":
        device = devices[0]["device"]
        if device.get("deviceId") != evidence.get("simulatorId"):
            raise ValueError(f"{lane['id']}: simulator provenance mismatch")
        if device.get("modelName") != models[lane["platform"]]:
            raise ValueError(f"{lane['id']}: wrong device model")
    elif evidence.get("testAccount") != {"name": "mapsake-test", "uid": 502, "signedOut": True}:
        raise ValueError("Mac tests require the signed-out synthetic account")
    if (not evidence.get("xcodeVersion") or not devices[0]["device"].get("osVersion")
            or evidence["xcodeVersion"].splitlines()[0] != "Xcode " + plan["baselineXcode"]):
        raise ValueError(f"{lane['id']}: missing toolchain/runtime provenance")
    expected_os = "26.5" if lane["scheme"] == "MapsakeBench" or lane["platform"] == "tv" else "27.0"
    if lane["platform"] != "mac" and devices[0]["device"]["osVersion"] != expected_os:
        raise ValueError(f"{lane['id']}: wrong Simulator runtime")
    check_age(evidence["completedAt"])
    completed = datetime.fromisoformat(evidence["completedAt"].replace("Z", "+00:00")).timestamp()
    if not 0 < summary.get("startTime", 0) <= summary.get("finishTime", 0) <= completed:
        raise ValueError(f"{lane['id']}: invalid XCTest execution timestamps")
    return evidence


def verify_scoped(repo, receipt):
    plan = make_plan(repo)
    if plan["mode"] != "scoped" or receipt.get("plan") != plan:
        raise ValueError("scoped receipt does not match the cumulative source diff and current policy")
    check_age(receipt["generatedAt"])
    if set(receipt.get("lanes", {})) != {lane["id"] for lane in plan["lanes"]}:
        raise ValueError("scoped receipt is missing required lanes")
    baseline = json.loads((repo / FULL_GATE).read_text())
    baseline_time = datetime.fromisoformat(baseline["generatedAt"].replace("Z", "+00:00")).timestamp()
    for lane in plan["lanes"]:
        verify_lane(plan, lane, receipt["lanes"][lane["id"]])
        if receipt["lanes"][lane["id"]]["summary"]["startTime"] < baseline_time:
            raise ValueError("fresh scoped checks must execute after the full reference was recorded")
    if any(lane["platform"] != "iphone" for lane in plan["lanes"]):
        review = receipt.get("visualReview", {})
        if review.get("sourceDigest") != plan["sourceDigest"] or not review.get("notes", "").strip():
            raise ValueError("record the actual light/dark/layout screenshot review before archiving")
    return plan


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["plan", "finish", "verify"])
    parser.add_argument("--repo", type=Path, default=REPO)
    parser.add_argument("--plan", type=Path)
    parser.add_argument("--evidence", type=Path, help="directory containing <lane>.json from the runner")
    parser.add_argument("--review-notes", help="actual screenshot review results, after inspecting attachments")
    args = parser.parse_args()
    repo = args.repo.resolve()
    plan_path = args.plan or repo / PLAN
    if args.action == "plan":
        plan = make_plan(repo)
        write_json(plan_path, plan)
        print(json.dumps(plan, indent=2))
    elif args.action == "verify":
        verify_scoped(repo, json.loads((repo / SCOPED_GATE).read_text()))
        print("Verified exact-source scoped release validation")
    else:
        plan = make_plan(repo)
        if plan != json.loads(plan_path.read_text()) or plan["mode"] != "scoped":
            raise ValueError("plan is stale or requires full validation; regenerate it")
        if not args.evidence:
            raise ValueError("--evidence is required")
        receipt = {"schema": 1, "plan": plan, "generatedAt": datetime.now(timezone.utc).isoformat(),
                   "lanes": {lane["id"]: json.loads((args.evidence / (lane["id"] + ".json")).read_text())
                             for lane in plan["lanes"]}}
        if args.review_notes:
            receipt["visualReview"] = {"sourceDigest": plan["sourceDigest"], "notes": args.review_notes}
        verify_scoped(repo, receipt)
        write_json(repo / SCOPED_GATE, receipt)
        print(f"Scoped checks passed; full baseline retained at {plan['baselineSourceDigest']}")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError, TypeError) as error:
        print(f"ERROR: scoped validation: {error}", file=sys.stderr)
        raise SystemExit(1)
