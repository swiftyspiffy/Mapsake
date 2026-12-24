#!/bin/bash
# Run on the Mac. Both arguments are already built Release .xctestrun manifests
# containing ReleaseUpgradeUITests. The previous app seeds data through real UI;
# the current app is then installed onto the SAME newly-created simulator.
set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/xcode-environment.sh" || exit $?
[[ "$(uname -s)" == Darwin ]] || { echo "Run on the Mac build host" >&2; exit 2; }
[[ $# -ge 2 && $# -le 4 && -f "$1" && -f "$2" ]] || {
  echo "Usage: bash ci/release-upgrade-smoke.sh previous.xctestrun current.xctestrun [runtime] [feature|maintenance]" >&2
  exit 2
}
task_previous="$1"
task_current="$2"
task_runtime="${3:-com.apple.CoreSimulator.SimRuntime.iOS-26-5}"
case "${4:-feature}" in
  feature) task_updated=testExistingInstallSurvivesUpdateRotationAndRelaunch ;;
  maintenance) task_updated=testMaintenanceUpdatePreservesProfileWithoutRepeatingAnnouncement ;;
  *) echo "Expected feature or maintenance" >&2; exit 2 ;;
esac
task_result="$(mktemp -d /tmp/mapsake-release-upgrade.XXXXXX)"
task_sim="$(xcrun simctl create "Mapsake Release Upgrade $(uuidgen)" \
  com.apple.CoreSimulator.SimDeviceType.iPad-Air-11-inch-M3 "$task_runtime")"
[[ "$task_sim" =~ ^[0-9A-Fa-f-]{36}$ ]] || { echo "Invalid new simulator identifier" >&2; exit 2; }
cleanup() {
  xcrun simctl shutdown "$task_sim" >/dev/null 2>&1 || true
  # Only this invocation's disposable test device; never an existing user device.
  xcrun simctl delete "$task_sim"
}
trap cleanup EXIT
echo "Release in-place upgrade evidence: $task_result"
xcodebuild -version > "$task_result/toolchain.txt"
xcrun simctl list runtimes > "$task_result/runtimes.txt"
xcrun simctl bootstatus "$task_sim" -b
run_phase() {
  local task_manifest="$1" task_method="$2" task_phase="$3"
  caffeinate -i xcodebuild test-without-building -xctestrun "$task_manifest" \
    -destination "platform=iOS Simulator,id=$task_sim" \
    -parallel-testing-enabled NO \
    -only-testing:"MapsakeUITests/ReleaseUpgradeUITests/$task_method" \
    -collect-test-diagnostics never -enableCodeCoverage NO -enablePerformanceTestsDiagnostics NO \
    -resultBundlePath "$task_result/$task_phase.xcresult" \
    > "$task_result/$task_phase.log" 2>&1 || {
      tail -50 "$task_result/$task_phase.log"
      return 1
    }
  local summary="$task_result/$task_phase.json"
  xcrun xcresulttool get test-results summary --path "$task_result/$task_phase.xcresult" > "$summary"
  python3 "$(dirname "$0")/verify-xctest-summary.py" "$summary"
  python3 - "$summary" <<'CHECK'
import json, sys
with open(sys.argv[1]) as f:
    result = json.load(f)
if result["passedTests"] != 1 or result["skippedTests"]:
    raise SystemExit("Expected exactly one passing upgrade test per phase")
CHECK
  grep -E 'Test Case|Executed|TEST SUCCEEDED' "$task_result/$task_phase.log" || true
}
run_phase "$task_previous" testPreparePreviousReleaseThroughRealUI previous
# No uninstall, erase, defaults replacement, or persistent-store mutation here.
run_phase "$task_current" "$task_updated" updated
