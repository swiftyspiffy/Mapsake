#!/usr/bin/env bash
# Actual Duo display/hinge transitions with shipping Release startup and persistence.
set -euo pipefail
task_repo="$(cd "$(dirname "$0")/.." && pwd)"
source "$task_repo/ci/xcode-environment.sh"
task_theme="${1:-light}"
[[ "$task_theme" == light || "$task_theme" == dark ]] || exit 2
task_journey="${2:-fold}"
case "$task_journey" in
  fold) task_method=testAtlasAndUnsavedProfileSurviveRealFoldTransitions ;;
  rotation) task_method=testRotationChangesTheVisibleWindowLayout ;;
  profile) task_method=testProfileMenuWorksAcrossRealFoldTransitions ;;
  record) task_method=testRecordNextTripsButtonWorksWhenClosed ;;
  atlas) task_method=testAtlasControlsUseTheClosedTrailingRail ;;
  *) exit 2 ;;
esac
task_result="$(mktemp -d /tmp/mapsake-duo-fold.XXXXXX)"
task_sim="$(xcrun simctl create "Mapsake Duo Fold $(uuidgen)" \
  com.apple.CoreSimulator.SimDeviceType.iPhone-Duo com.apple.CoreSimulator.SimRuntime.iOS-27-1)"
task_driver=""
cleanup() {
  if [[ -n "$task_driver" ]]; then kill "$task_driver" 2>/dev/null || true; fi
  xcrun simctl shutdown "$task_sim" >/dev/null 2>&1 || true
  xcrun simctl delete "$task_sim"
}
trap cleanup EXIT
echo "Duo evidence: $task_result ($task_theme, $task_journey)"
python3 "$task_repo/ci/source-tree-digest.py" "$task_repo" > "$task_result/source-digest.txt"
xcodebuild -version > "$task_result/toolchain.txt"
xcrun simctl bootstatus "$task_sim" -b
xcrun simctl ui "$task_sim" appearance "$task_theme"
# Optional text size, for example extra-extra-extra-large or accessibility-medium. Larger text
# shrinks the closed-display rail, which is where toolbar items fold into the system overflow.
if [[ -n "${MAPSAKE_DUO_CONTENT_SIZE:-}" ]]; then
  xcrun simctl ui "$task_sim" content_size "$MAPSAKE_DUO_CONTENT_SIZE"
  echo "$MAPSAKE_DUO_CONTENT_SIZE" > "$task_result/content-size.txt"
fi
xcrun --sdk iphonesimulator clang -arch arm64 -mios-simulator-version-min=27.1 -O2 \
  "$task_repo/ci/duo-simulator/hinge_helper.c" -framework IOKit -framework CoreFoundation \
  -o "$task_result/hinge_helper"
codesign -f -s - "$task_result/hinge_helper"
python3 "$task_repo/ci/duo-simulator/drive.py" "$task_sim" "$task_result/hinge_helper" \
  > "$task_result/hinge-events.jsonl" 2> "$task_result/hinge-errors.log" &
task_driver=$!
export TEST_RUNNER_MAPSAKE_DUO_HINGE_DRIVER=1
export TEST_RUNNER_MAPSAKE_TEST_THEME="$task_theme"
cd "$task_repo/Mapsake"
caffeinate -i xcodebuild test -scheme MapsakeReleaseSmoke -configuration Release \
  -destination "platform=iOS Simulator,id=$task_sim" -parallel-testing-enabled NO \
  -derivedDataPath /tmp/mapsake-release-smoke-dd \
  -clonedSourcePackagesDirPath /tmp/mapsake-bench-spm -disableAutomaticPackageResolution \
  -only-testing:"MapsakeUITests/DuoFoldUITests/$task_method" \
  -resultBundlePath "$task_result/fold.xcresult" \
  SWIFT_ACTIVE_COMPILATION_CONDITIONS=RELEASE_LAUNCH_TEST ONLY_ACTIVE_ARCH=YES \
  > "$task_result/build-and-test.log" 2>&1 || {
    tail -50 "$task_result/build-and-test.log"; cat "$task_result/hinge-errors.log"; exit 1;
  }
[[ "$(cat "$task_result/source-digest.txt")" == "$(python3 "$task_repo/ci/source-tree-digest.py" "$task_repo")" ]]
xcrun xcresulttool get test-results summary --path "$task_result/fold.xcresult" > "$task_result/summary.json"
python3 - "$task_result" "$task_journey" <<'PY'
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
summary = json.loads((root / "summary.json").read_text())
assert summary["passedTests"] == 1 and summary["failedTests"] == 0 and summary["skippedTests"] == 0, summary
events = [json.loads(line) for line in (root / "hinge-events.jsonl").read_text().splitlines()]
angles = [e["angle"] for e in events if "angle" in e]
if sys.argv[2] == "fold":
    assert angles == [0, 180, 90, 180, 0, 180, 90, 180, 0], events
elif sys.argv[2] == "profile":
    assert angles == [0, 0, 180, 0], events
elif sys.argv[2] in ("record", "atlas"):
    assert angles == [0], events
else:
    assert angles == [180], events
    assert [e["orientation"] for e in events if "orientation" in e] == ["portrait", "landscapeLeft"] * 2, events
print("Duo " + sys.argv[2] + " journey passed with real device events, no skipped tests.")
PY
