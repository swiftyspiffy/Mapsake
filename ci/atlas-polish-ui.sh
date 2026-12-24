#!/usr/bin/env bash
# Focused Atlas presentation/workflow checks on an already-open dedicated QA simulator.
set -euo pipefail
task_repo="$(cd "$(dirname "$0")/.." && pwd)"
source "$task_repo/ci/xcode-environment.sh"
task_device="${1:?Pass an already-open QA simulator UDID}"
task_theme="${2:-light}"
task_scope="${3:-all}"
[[ "$task_theme" == light || "$task_theme" == dark ]] || exit 2
task_result="${IOS_REMOTE_OUTPUT:?Run through ios-remote}/atlas-$task_theme"
mkdir -p "$task_result"
python3 "$task_repo/ci/source-tree-digest.py" "$task_repo" > "$task_result/source-digest.txt"
export TEST_RUNNER_MAPSAKE_TEST_APPEARANCE="$task_theme"
export TEST_RUNNER_MAPSAKE_EXPECT_ATLAS_SINGLE_ROW="${MAPSAKE_EXPECT_ATLAS_SINGLE_ROW:-0}"
export TEST_RUNNER_MAPSAKE_BENCH_TIERS=small
export TEST_RUNNER_MAPSAKE_BENCH_UI_TIER=small
export TEST_RUNNER_MAPSAKE_BENCH_ASSUME_PHOTOS_ACCESS=1
export TEST_RUNNER_SWIFT_DETERMINISTIC_HASHING=1
export TEST_RUNNER_TZ=UTC
case "$task_scope" in
  all) task_tests=(-only-testing:MapsakeUITests/AtlasPolishUITests -only-testing:MapsakeUITests/ComfortImprovementsUITests
      -only-testing:MapsakeUITests/AtlasBench/test_atlas_mapModes
      -only-testing:MapsakeUITests/AtlasBench/test_atlas_globeProjection
      -only-testing:MapsakeUITests/AtlasBench/test_atlas_timeZones
      -only-testing:MapsakeUITests/AtlasBench/test_atlas_parks) ;;
  layout) task_tests=(-only-testing:MapsakeUITests/AtlasPolishUITests/testAtlasControlRowFitsTheCurrentDisplay
      -only-testing:MapsakeUITests/AtlasPolishUITests/testTravelLensesAndEveryMapModeAreReachableFromOneFiltersSheet
      -only-testing:MapsakeUITests/AtlasPolishUITests/testCountryContextMapsForAirportCityAndRegion) ;;
  controls) task_tests=(-only-testing:MapsakeUITests/AtlasPolishUITests/testAtlasControlRowFitsTheCurrentDisplay) ;;
  filters) task_tests=(-only-testing:MapsakeUITests/AtlasPolishUITests/testTravelLensesAndEveryMapModeAreReachableFromOneFiltersSheet) ;;
  recovery) task_tests=(-only-testing:MapsakeUITests/AtlasPolishUITests/testProfileAndPlaceDraftsPreserveTheSavedVersionAcrossRelaunch
      -only-testing:MapsakeUITests/AtlasPolishUITests/testSavedViewRestoresLensGranularityLayersAndCameraAfterRelaunch) ;;
  legacy) task_tests=(-only-testing:MapsakeUITests/AtlasBench/test_atlas_mapModes
      -only-testing:MapsakeUITests/AtlasBench/test_atlas_globeProjection
      -only-testing:MapsakeUITests/AtlasBench/test_atlas_timeZones
      -only-testing:MapsakeUITests/AtlasBench/test_atlas_parks) ;;
  *) exit 2 ;;
esac
cd "$task_repo/Mapsake"
if ! caffeinate -i xcodebuild test -scheme MapsakeBench -configuration Bench \
  -destination "platform=iOS Simulator,id=$task_device" \
  -derivedDataPath /tmp/mapsake-bench-dd -clonedSourcePackagesDirPath /tmp/mapsake-bench-spm \
  -parallel-testing-enabled NO -collect-test-diagnostics never -enableCodeCoverage NO \
  -enablePerformanceTestsDiagnostics NO "${task_tests[@]}" \
  -resultBundlePath "$task_result/tests.xcresult" ONLY_ACTIVE_ARCH=YES \
  > "$task_result/build-and-test.log" 2>&1; then
    rg 'error:|failed|Executed' "$task_result/build-and-test.log" | tail -25 || true
    exit 1
fi
xcrun xcresulttool get test-results summary --path "$task_result/tests.xcresult" > "$task_result/summary.json"
python3 "$task_repo/ci/verify-xctest-summary.py" "$task_result/summary.json"
xcrun xcresulttool export attachments --path "$task_result/tests.xcresult" --output-path "$task_result/attachments" >/dev/null
[[ "$(cat "$task_result/source-digest.txt")" == "$(python3 "$task_repo/ci/source-tree-digest.py" "$task_repo")" ]]
