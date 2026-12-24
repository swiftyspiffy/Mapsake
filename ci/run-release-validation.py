#!/usr/bin/env python3
"""Execute a scoped plan on the Mac. Never archives, uploads or submits a build."""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import importlib.util
spec = importlib.util.spec_from_file_location("release_validation", Path(__file__).with_name("release-validation.py"))
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)

DEVICES = {"iphone": "iPhone-17e", "ipad11": "iPad-Air-11-inch-M3",
           "ipad13": "iPad-Pro-13-inch-M5-12GB", "tv": "Apple-TV-4K-3rd-generation-4K"}


def checked(command, **kwargs):
    return subprocess.run(command, check=True, **kwargs)


def output(command):
    return subprocess.check_output(command, text=True).strip()


def assert_source(repo, plan):
    if gate.make_plan(repo) != plan:
        raise ValueError("source, full baseline or policy changed after planning")


def inventory(root):
    return {str(path.relative_to(root)): hashlib.sha256(path.read_bytes()).hexdigest()
            for path in sorted(root.rglob("*")) if path.is_file()}


def xcode_command(repo, lane, destination, result, derived, manifest=None):
    command = ["caffeinate", "-i", "xcodebuild"]
    if manifest:
        command += ["test-without-building", "-xctestrun", str(manifest)]
    else:
        command += ["test", "-project", str(repo / "Mapsake/Mapsake.xcodeproj"),
                    "-scheme", lane["scheme"], "-configuration",
                    "Bench" if lane["scheme"] == "MapsakeBench" else "Release",
                    "-derivedDataPath", str(derived),
                    "-clonedSourcePackagesDirPath", "/tmp/mapsake-bench-spm", "ONLY_ACTIVE_ARCH=YES"]
        if lane["scheme"] == "MapsakeReleaseSmoke":
            command += ["SWIFT_ACTIVE_COMPILATION_CONDITIONS=RELEASE_LAUNCH_TEST"]
    command += ["-destination", destination, "-parallel-testing-enabled", "NO",
                "-collect-test-diagnostics", "never", "-enableCodeCoverage", "NO",
                "-enablePerformanceTestsDiagnostics", "NO", "-resultBundlePath", str(result)]
    command += ["-only-testing:" + test for test in lane["tests"]]
    return command


def build_mac(repo, plan, directory):
    """Sign once in UID 501; hand off immutable products and non-secret sources to UID 502."""
    if os.getuid() != 501 or directory.exists() or directory.parent != Path("/Users/Shared"):
        raise ValueError("use the signing GUI account and a new directory directly under /Users/Shared")
    if not any(lane["platform"] == "mac" for lane in plan["lanes"]):
        raise ValueError("this plan has no Mac lane")
    directory.mkdir(mode=0o755)
    shared = directory / "source"
    # Copy only release inputs, not credentials, .git, audit data or unrelated home files.
    files = list(gate.source.source_files(repo))
    baseline = json.loads((repo / gate.FULL_GATE).read_text())
    for relative in [gate.FULL_GATE, "bench/results/" + baseline["result"]]:
        files.append((relative, repo / relative))
    for relative, path in files:
        if path.is_symlink() or path.suffix in {".p8", ".p12", ".key"} or path.name.startswith(".env"):
            raise ValueError("refusing a secret or symlink in the shared source inputs")
        target = shared / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(path, target)
    gate.write_json(shared / gate.PLAN, plan)
    assert_source(shared, plan)
    derived = directory / "derived"
    with (directory / "build.log").open("w") as log:
        checked(["caffeinate", "-i", "xcodebuild", "build-for-testing", "-jobs", "4",
                 "-project", str(shared / "Mapsake/Mapsake.xcodeproj"),
                 "-scheme", "MapsakeReleaseSmoke", "-configuration", "Release",
                 "-destination", "platform=macOS,variant=Mac Catalyst",
                 "-derivedDataPath", str(derived), "-clonedSourcePackagesDirPath", "/tmp/mapsake-bench-spm",
                 "-enableCodeCoverage", "NO", "ONLY_ACTIVE_ARCH=YES",
                 "SWIFT_ACTIVE_COMPILATION_CONDITIONS=RELEASE_LAUNCH_TEST"], stdout=log, stderr=subprocess.STDOUT)
    products = directory / "Products"
    checked(["cp", "-cR", str(derived / "Build/Products"), str(products)])
    assert_source(repo, plan)
    assert_source(shared, plan)
    gate.write_json(directory / "build-receipt.json", {"sourceDigest": plan["sourceDigest"],
        "planDigest": gate.digest_json(plan), "products": inventory(products)})
    checked(["chmod", "-R", "a+rX", str(directory)])
    print(f"Signed Mac products and credential-free test source: {directory}")


def mac_account():
    if os.getuid() != 502 or output(["id", "-un"]) != "mapsake-test":
        raise ValueError("native Mac tests require mapsake-test UID 502 in its GUI session")
    accounts = subprocess.run(["defaults", "export", "MobileMeAccounts", "-"], capture_output=True)
    if accounts.returncode and b"does not exist" not in accounts.stderr:
        raise ValueError("cannot verify that the Mac test account is signed out")
    if accounts.stdout and plistlib.loads(accounts.stdout).get("Accounts"):
        raise ValueError("refusing Mac tests in an account with an Apple ID")
    checked(["launchctl", "print", "gui/502"], stdout=subprocess.DEVNULL)
    return {"name": "mapsake-test", "uid": 502, "signedOut": True}


def run_lane(repo, plan, lane, evidence_dir, mac_products):
    assert_source(repo, plan)
    evidence_dir.mkdir(parents=True, exist_ok=True)
    result_root = evidence_dir / lane["id"]
    result_root.mkdir()  # Preserve failed attempts. A retry gets a new evidence directory.
    result = result_root / "tests.xcresult"
    env = dict(os.environ, TEST_RUNNER_MAPSAKE_TEST_THEME=lane["theme"],
               TEST_RUNNER_SWIFT_DETERMINISTIC_HASHING="1", TEST_RUNNER_TZ="UTC",
               TEST_RUNNER_MAPSAKE_BENCH_TIERS="small,medium,stress")
    if lane["scheme"] == "MapsakeBench":
        env["TEST_RUNNER_MAPSAKE_BENCH_ASSUME_PHOTOS_ACCESS"] = "1"
    simulator = None
    evidence = {"laneId": lane["id"], "sourceDigest": plan["sourceDigest"], "planDigest": gate.digest_json(plan),
                "xcodeVersion": output(["xcodebuild", "-version"])}
    try:
        manifest = None
        if lane["platform"] == "mac":
            evidence["testAccount"] = mac_account()
            if not mac_products:
                raise ValueError("--mac-products must identify exact-source products from build-mac")
            build = json.loads((mac_products / "build-receipt.json").read_text())
            if (build.get("sourceDigest") != plan["sourceDigest"]
                    or build.get("planDigest") != gate.digest_json(plan)
                    or build.get("products") != inventory(mac_products / "Products")):
                raise ValueError("Mac test products are stale or changed after signing")
            # Work on a private clone; don't edit the signed product receipt or the owner's store.
            checked(["cp", "-cR", str(mac_products / "Products"), str(result_root / "Products")])
            manifests = list((result_root / "Products").glob("*.xctestrun"))
            if len(manifests) != 1:
                raise ValueError("expected exactly one native test manifest")
            manifest = manifests[0]
            data = plistlib.loads(manifest.read_bytes())
            for configuration in data["TestConfigurations"]:
                for target in configuration["TestTargets"]:
                    target["UITargetAppPerformanceAntipatternCheckerEnabled"] = False
                    for field in ["EnvironmentVariables", "TestingEnvironmentVariables"]:
                        variables = target.setdefault(field, {})
                        for key in list(variables):
                            if key.startswith("PERFC_"):
                                del variables[key]
                        variables["MAPSAKE_DISPOSABLE_MAC_TEST_ACCOUNT"] = "1"
                        variables["MAPSAKE_TEST_THEME"] = lane["theme"]
            manifest.write_bytes(plistlib.dumps(data))
            env["TEST_RUNNER_MAPSAKE_DISPOSABLE_MAC_TEST_ACCOUNT"] = "1"
            destination = "platform=macOS,variant=Mac Catalyst"
        else:
            runtime = "tvOS-26-5" if lane["platform"] == "tv" else "iOS-27-0"
            if lane["scheme"] == "MapsakeBench":
                runtime = "iOS-26-5"
            simulator = output(["xcrun", "simctl", "create", "Mapsake Scoped " + lane["id"],
                "com.apple.CoreSimulator.SimDeviceType." + DEVICES[lane["platform"]],
                "com.apple.CoreSimulator.SimRuntime." + runtime])
            evidence["simulatorId"] = simulator
            checked(["xcrun", "simctl", "bootstatus", simulator, "-b"])
            checked(["xcrun", "simctl", "ui", simulator, "appearance", lane["theme"]])
            destination = "platform=" + ("tvOS Simulator" if lane["platform"] == "tv" else "iOS Simulator") + ",id=" + simulator
        command = xcode_command(repo, lane, destination, result,
                                Path("/tmp/mapsake-scoped-dd") / lane["scheme"] / lane["platform"], manifest)
        with (result_root / "test.log").open("w") as log:
            checked(command, env=env, stdout=log, stderr=subprocess.STDOUT)
        for name in ["summary", "tests"]:
            text = output(["xcrun", "xcresulttool", "get", "test-results", name, "--path", str(result)])
            (result_root / (name + ".json")).write_text(text + "\n")
            if name == "summary":
                evidence["summary"] = json.loads(text)
            else:
                evidence["cases"] = gate.test_cases(json.loads(text))
        evidence["completedAt"] = datetime.now(timezone.utc).isoformat()
        gate.verify_lane(plan, lane, evidence)
        if lane["scheme"] != "MapsakeBench":
            checked(["xcrun", "xcresulttool", "export", "attachments", "--path", str(result),
                     "--output-path", str(result_root / "attachments")])
        assert_source(repo, plan)
        gate.write_json(evidence_dir / (lane["id"] + ".json"), evidence)
        print(f"{lane['id']}: {evidence['summary']['passedTests']} passed; evidence {result_root}")
    finally:
        if simulator:
            subprocess.run(["xcrun", "simctl", "shutdown", simulator], capture_output=True)
            subprocess.run(["xcrun", "simctl", "delete", simulator], capture_output=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["run", "build-mac"])
    parser.add_argument("--plan", type=Path, default=gate.REPO / gate.PLAN)
    parser.add_argument("--lane", action="append", help="repeat for individual lanes; default runs non-Mac lanes")
    parser.add_argument("--evidence", type=Path, default=gate.REPO / "build/release-validation")
    parser.add_argument("--mac-products", type=Path)
    args = parser.parse_args()
    if sys.platform != "darwin":
        raise ValueError("execute tests on the Mac build host")
    # Match the repo's side-by-side Xcode selection without changing xcode-select.
    shell_env = output(["bash", "-c", 'source "$1" || exit $?; printf "%s" "$DEVELOPER_DIR"',
                        "bash", str(gate.REPO / "ci/xcode-environment.sh")])
    os.environ["DEVELOPER_DIR"] = shell_env
    if subprocess.run(["pgrep", "-x", "xcodebuild"], capture_output=True).returncode == 0:
        raise ValueError("another Xcode operation is running; refusing contended validation")
    plan = json.loads(args.plan.read_text())
    if plan["mode"] != "scoped":
        raise ValueError("this plan requires the existing full release workflow, or has no app changes")
    assert_source(gate.REPO, plan)
    if args.action == "build-mac":
        if not args.mac_products:
            raise ValueError("--mac-products is required")
        build_mac(gate.REPO, plan, args.mac_products.resolve())
        return
    lanes = {lane["id"]: lane for lane in plan["lanes"]}
    requested = args.lane if args.lane is not None else [key for key, lane in lanes.items() if lane["platform"] != "mac"]
    if not requested or len(set(requested)) != len(requested) or set(requested) - lanes.keys():
        raise ValueError("empty, duplicate or unknown lane selection")
    for key in requested:
        run_lane(gate.REPO, plan, lanes[key], args.evidence.resolve(), args.mac_products)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError, TypeError, subprocess.CalledProcessError) as error:
        print(f"ERROR: scoped runner: {error}", file=sys.stderr)
        raise SystemExit(1)
