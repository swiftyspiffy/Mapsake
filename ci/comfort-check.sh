#!/usr/bin/env bash
# Focused comfort regressions on an explicitly selected, already open QA simulator.
set -euo pipefail
task_repo="$(cd "$(dirname "$0")/.." && pwd)"
source "$task_repo/ci/xcode-environment.sh"
task_device="${1:?Pass the dedicated QA simulator UDID}"
if [[ -n "${IOS_REMOTE_OUTPUT:-}" ]]; then
    task_result="$IOS_REMOTE_OUTPUT/comfort"
    mkdir -p "$task_result"
else
    task_result="$(mktemp -d /tmp/mapsake-comfort.XXXXXX)"
fi
printf 'Comfort evidence: %s\n' "$task_result"
cd "$task_repo/Mapsake"
export TEST_RUNNER_MAPSAKE_BENCH_TIERS=small
export TEST_RUNNER_MAPSAKE_BENCH_UI_TIER=small
export TEST_RUNNER_MAPSAKE_BENCH_RUN_ID="comfort-$(date +%Y%m%d-%H%M%S)"
export TEST_RUNNER_MAPSAKE_BENCH_ASSUME_PHOTOS_ACCESS=1
export TEST_RUNNER_SWIFT_DETERMINISTIC_HASHING=1
export TEST_RUNNER_TZ=UTC
if ! caffeinate -i xcodebuild test -scheme MapsakeBench -configuration Bench \
    -destination "platform=iOS Simulator,id=$task_device" \
    -derivedDataPath /tmp/mapsake-bench-dd -clonedSourcePackagesDirPath /tmp/mapsake-bench-spm \
    -parallel-testing-enabled NO -collect-test-diagnostics never \
    -enableCodeCoverage NO -enablePerformanceTestsDiagnostics NO \
    -only-testing:MapsakeBenchTests/ComfortImprovementsTests \
    -only-testing:MapsakeBenchTests/ZAtlasPolishTests \
    -only-testing:MapsakeBenchTests/Release1111Tests \
    -only-testing:MapsakeBenchTests/Release11110Tests/testEveryProminentButtonAndOpaqueNeutralControlHasReadableForeground \
    -only-testing:MapsakeBenchTests/ZComfortPhotoFilterTests \
    -only-testing:MapsakeBenchTests/Polish117RecoveryTests \
    -only-testing:MapsakeBenchTests/Polish117PassportTests \
    -only-testing:MapsakeBenchTests/PhotoDeriveEquivalence \
    -only-testing:MapsakeUITests/ComfortImprovementsUITests \
    -only-testing:MapsakeUITests/AtlasPolishUITests \
    -only-testing:MapsakeUITests/AtlasMovement138UITests \
    -resultBundlePath "$task_result/tests.xcresult" \
    ONLY_ACTIVE_ARCH=YES > "$task_result/build-and-test.log" 2>&1; then
    rg 'error:|failed|Executed' "$task_result/build-and-test.log" | tail -30 || true
    exit 1
fi
xcrun xcresulttool get test-results summary --path "$task_result/tests.xcresult" > "$task_result/summary.json"
python3 "$task_repo/ci/verify-xctest-summary.py" "$task_result/summary.json"
xcrun xcresulttool export attachments --path "$task_result/tests.xcresult" --output-path "$task_result/attachments" >/dev/null
rg 'Executed|TEST SUCCEEDED' "$task_result/build-and-test.log" | tail -6
