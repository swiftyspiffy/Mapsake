#!/bin/bash
# Real UI, real persisted data, no BENCH substitutions. Run on the Mac build host.
set -euo pipefail
[[ "$(uname -s)" == Darwin ]] || { echo "Run on the Mac build host" >&2; exit 2; }
task_repo="$(cd "$(dirname "$0")/.." && pwd)"
source "$task_repo/ci/xcode-environment.sh" || exit $?
task_platform="${1:-ipad11}"
task_runtime="${2:-com.apple.CoreSimulator.SimRuntime.iOS-27-0}"
task_theme="${3:-light}"
[[ "$task_theme" == light || "$task_theme" == dark ]] || { echo "Theme must be light or dark" >&2; exit 2; }
task_action=test
task_sim=""
task_build_settings=(ONLY_ACTIVE_ARCH=YES)
case "$task_platform" in
  ipad11) task_type=com.apple.CoreSimulator.SimDeviceType.iPad-Air-11-inch-M3 ;;
  ipad13) task_type=com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB ;;
  iphone) task_type=com.apple.CoreSimulator.SimDeviceType.iPhone-17e ;;
  duo)
    task_type=com.apple.CoreSimulator.SimDeviceType.iPhone-Duo
    task_runtime="${2:-com.apple.CoreSimulator.SimRuntime.iOS-27-1}"
    ;;
  mac|mac-build)
    if [[ "$task_platform" == mac ]]; then
      # Never reset a Mac store. This opt-in is meaningful only in an account created
      # specifically for these tests; also independently refuse configured Apple IDs.
      [[ "${MAPSAKE_DISPOSABLE_MAC_TEST_ACCOUNT:-}" == 1 &&
         "${MAPSAKE_MAC_TEST_USER:-}" == "$(id -un)" ]] || {
        echo "Use a dedicated signed-out Mac account and set both test-account variables." >&2; exit 2;
      }
      /usr/bin/python3 -c '
import plistlib, subprocess
result = subprocess.run(["defaults", "export", "MobileMeAccounts", "-"], capture_output=True)
if result.returncode and b"does not exist" not in result.stderr:
    raise SystemExit("Cannot verify Apple account state")
if result.stdout and plistlib.loads(result.stdout).get("Accounts"):
    raise SystemExit("Refusing UI mutations in an account with an Apple ID")
' || { echo "Could not verify a signed-out test account" >&2; exit 2; }
      export TEST_RUNNER_MAPSAKE_DISPOSABLE_MAC_TEST_ACCOUNT=1
    else
      task_action=build-for-testing
      task_build_settings+=(CODE_SIGNING_ALLOWED=NO)
    fi
    ;;
  *) echo "Use ipad11, ipad13, iphone, duo, mac-build, or mac" >&2; exit 2 ;;
esac
task_result="$(mktemp -d /tmp/mapsake-platform-experience.XXXXXX)"
if [[ "$task_platform" == mac* ]]; then
  task_destination='platform=macOS,variant=Mac Catalyst'
  task_derived=/tmp/mapsake-platform-experience-dd-mac
else
  task_derived=/tmp/mapsake-release-smoke-dd
  task_sim="$(xcrun simctl create "Mapsake Platform Experience $(uuidgen)" "$task_type" "$task_runtime")"
  [[ "$task_sim" =~ ^[0-9A-Fa-f-]{36}$ ]] || exit 2
  cleanup() {
    xcrun simctl shutdown "$task_sim" >/dev/null 2>&1 || true
    xcrun simctl delete "$task_sim"  # Only this invocation's disposable simulator.
  }
  trap cleanup EXIT
  xcrun simctl bootstatus "$task_sim" -b
  xcrun simctl ui "$task_sim" appearance "$task_theme"
  xcrun simctl list devices --json | python3 -c '
import json, sys
items = [dict(udid=d["udid"], deviceTypeIdentifier=d["deviceTypeIdentifier"], runtime=runtime)
         for runtime, devices in json.load(sys.stdin)["devices"].items()
         for d in devices if d["udid"] == sys.argv[1]]
assert len(items) == 1
print(json.dumps(items[0]))
' "$task_sim" > "$task_result/simulator.json"
  task_destination="platform=iOS Simulator,id=$task_sim"
fi
echo "Platform experience evidence: $task_result ($task_platform, $task_theme)"
xcodebuild -version > "$task_result/toolchain.txt"
python3 "$task_repo/ci/source-tree-digest.py" "$task_repo" > "$task_result/source-digest.txt"
if [[ "$task_platform" == mac* ]]; then
  task_os="$(sw_vers -productVersion)"
else
  task_os="${task_runtime##*.iOS-}"
  task_os="${task_os//-/.}"
fi
cd "$task_repo/Mapsake"
caffeinate -i xcodebuild "$task_action" -scheme MapsakeReleaseSmoke -configuration Release \
  -destination "$task_destination" -parallel-testing-enabled NO \
  -derivedDataPath "$task_derived" \
  -clonedSourcePackagesDirPath /tmp/mapsake-bench-spm -disableAutomaticPackageResolution \
  -only-testing:MapsakeUITests/PlatformExperienceUITests \
  -collect-test-diagnostics never -enableCodeCoverage NO -enablePerformanceTestsDiagnostics NO \
  -resultBundlePath "$task_result/experience.xcresult" \
  SWIFT_ACTIVE_COMPILATION_CONDITIONS=RELEASE_LAUNCH_TEST \
  "${task_build_settings[@]}" \
  > "$task_result/build-and-test.log" 2>&1 || {
    tail -60 "$task_result/build-and-test.log"; exit 1;
  }
grep -E 'Test Case|Executed|TEST SUCCEEDED|TEST BUILD SUCCEEDED' "$task_result/build-and-test.log" || true
if [[ "$task_action" == test ]]; then
  [[ "$(cat "$task_result/source-digest.txt")" == "$(python3 "$task_repo/ci/source-tree-digest.py" "$task_repo")" ]] || {
    echo "Source changed during platform testing; refusing mixed-source receipt" >&2; exit 1;
  }
  xcrun xcresulttool get test-results summary --path "$task_result/experience.xcresult" \
    > "$task_result/summary.json"
  xcrun xcresulttool get test-results tests --path "$task_result/experience.xcresult" \
    > "$task_result/tests.json"
  task_receipt_args=("$task_result/summary.json" "$task_platform" "$task_result/tests.json" "$task_os")
  [[ -z "$task_sim" ]] || task_receipt_args+=("$task_result/simulator.json")
  python3 "$task_repo/ci/verify-platform-experience.py" "${task_receipt_args[@]}"
fi
