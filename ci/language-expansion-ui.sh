#!/usr/bin/env bash
# Exercise both new languages on an already-open dedicated QA Simulator.
set -euo pipefail
task_root="$(cd "$(dirname "$0")/.." && pwd)"
source "$task_root/ci/xcode-environment.sh"
task_device="${1:?Pass an already-open QA Simulator UDID}"
task_theme="${2:-light}"
[[ "$task_theme" == light || "$task_theme" == dark ]] || exit 2
task_result="${IOS_REMOTE_OUTPUT:?Run through ios-remote}/languages-$task_theme"
mkdir -p "$task_result"
python3 "$task_root/ci/source-tree-digest.py" "$task_root" > "$task_result/source-digest.txt"
export TEST_RUNNER_MAPSAKE_TEST_APPEARANCE="$task_theme"
export TEST_RUNNER_MAPSAKE_BENCH_UI_TIER=small
export TEST_RUNNER_MAPSAKE_BENCH_ASSUME_PHOTOS_ACCESS=1
cd "$task_root/Mapsake"
if ! caffeinate -i xcodebuild test -scheme MapsakeBench -configuration Bench \
  -destination "platform=iOS Simulator,id=$task_device" \
  -derivedDataPath /tmp/mapsake-bench-dd -clonedSourcePackagesDirPath /tmp/mapsake-bench-spm \
  -parallel-testing-enabled NO -collect-test-diagnostics never -enableCodeCoverage NO \
  -enablePerformanceTestsDiagnostics NO -only-testing:MapsakeUITests/LanguageExpansionUITests \
  -resultBundlePath "$task_result/tests.xcresult" ONLY_ACTIVE_ARCH=YES \
  > "$task_result/build-and-test.log" 2>&1; then
  rg 'error:|failed|Executed' "$task_result/build-and-test.log" | tail -25 || true
  exit 1
fi
xcrun xcresulttool get test-results summary --path "$task_result/tests.xcresult" > "$task_result/summary.json"
python3 "$task_root/ci/verify-xctest-summary.py" "$task_result/summary.json"
python3 - "$task_result/summary.json" <<'PY'
import json,sys
s=json.load(open(sys.argv[1]));assert s['passedTests']==1 and s['skippedTests']==0,s
PY
xcrun xcresulttool export attachments --path "$task_result/tests.xcresult" --output-path "$task_result/attachments" >/dev/null
[[ "$(cat "$task_result/source-digest.txt")" == "$(python3 "$task_root/ci/source-tree-digest.py" "$task_root")" ]]
