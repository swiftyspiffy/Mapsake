#!/bin/bash
# Shipping startup, not BenchMode. Run on the Mac against the staged source.
# Optional arguments: CoreSimulator device type, runtime, and first-use journey.
set -euo pipefail
[[ "$(uname -s)" == Darwin ]] || { echo "Run on the Mac build host" >&2; exit 2; }
task_repo="$(cd "$(dirname "$0")/.." && pwd)"
source "$task_repo/ci/xcode-environment.sh" || exit $?
task_device_type="${1:-com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max}"
task_runtime="${2:-com.apple.CoreSimulator.SimRuntime.iOS-26-5}"
task_theme="${4:-light}"
task_landscape="${5:-0}"
[[ "$task_theme" == light || "$task_theme" == dark ]] || exit 2
[[ "$task_landscape" == 0 || "$task_landscape" == 1 ]] || exit 2
case "${3:-explore}" in
  movement-saver) task_test=testSaverReceivesSimulatedMovementWhileAppIsBackgrounded ;;
  movement) task_test=testMovementDiscoveryAndRecordingRemainOptIn ;;
  movement-preview) task_test=testMovementPopulatedTimelineMapInsightsAndCorrection ;;
  movement-dashboard) task_test=testMovementDashboardAppearanceDataNavigationAndFeedbackRemainExplicit ;;
  movement-delete) task_test=testMovementFullDataDeletionClearsHistoryAndConsent ;;
  explore) task_test=testRealFirstLaunchExploreBackgroundAndRelaunch ;;
  denied) task_test=testRealFirstLaunchPhotosDenied ;;
  photos) task_test=testRealFirstLaunchPhotosAllowedSampleLibrary ;;
  limited) task_test=testRealFirstLaunchPhotosLimitedSampleLibrary ;;
  manual) task_test=testManualMapAndWebsiteHandoffWithoutPhotos ;;
  *) echo "Journey must be explore, denied, photos, limited, manual, movement, movement-preview, movement-dashboard, or movement-delete" >&2; exit 2 ;;
esac
task_result="$(mktemp -d /tmp/mapsake-release-launch.XXXXXX)"
task_sim="$(xcrun simctl create "Mapsake Release Launch $(uuidgen)" "$task_device_type" "$task_runtime")"
[[ "$task_sim" =~ ^[0-9A-Fa-f-]{36}$ ]] || { echo "Invalid new simulator identifier" >&2; exit 2; }
cleanup() {
  # Only the disposable simulator created by this invocation, never a personal device.
  xcrun simctl shutdown "$task_sim" >/dev/null 2>&1 || true
  xcrun simctl delete "$task_sim"
}
trap cleanup EXIT
echo "Release first-launch evidence: $task_result ($task_test)"
xcrun simctl bootstatus "$task_sim" -b
xcrun simctl ui "$task_sim" appearance "$task_theme"
export TEST_RUNNER_MAPSAKE_MOVEMENT_LANDSCAPE="$task_landscape"
cd "$task_repo/Mapsake"
# Ad-hoc Simulator signing must stay enabled for CloudKit entitlement checks.
# Only the UI runner, not app-hosted Bench tests; no DEBUG/BENCH flags or fixtures.
caffeinate -i xcodebuild test -scheme MapsakeReleaseSmoke -configuration Release \
  -destination "platform=iOS Simulator,id=$task_sim" \
  -derivedDataPath /tmp/mapsake-release-smoke-dd \
  -clonedSourcePackagesDirPath /tmp/mapsake-bench-spm \
  -only-testing:"MapsakeUITests/ReleaseLaunchUITests/$task_test" \
  -collect-test-diagnostics never -enableCodeCoverage NO -enablePerformanceTestsDiagnostics NO \
  -resultBundlePath "$task_result/launch.xcresult" \
  ONLY_ACTIVE_ARCH=YES SWIFT_ACTIVE_COMPILATION_CONDITIONS=RELEASE_LAUNCH_TEST \
  > "$task_result/build-and-test.log" 2>&1 || {
    tail -50 "$task_result/build-and-test.log"
    exit 1
  }
xcrun xcresulttool get test-results summary --path "$task_result/launch.xcresult" > "$task_result/summary.json"
python3 "$task_repo/ci/verify-xctest-summary.py" "$task_result/summary.json"
grep -E 'Test Case|Executed|TEST SUCCEEDED' "$task_result/build-and-test.log" || true
python3 "$task_repo/ci/verify-startup-storage-cleanup.py" "$task_sim" \
  | tee "$task_result/storage-cleanup.log"
