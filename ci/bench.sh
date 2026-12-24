#!/bin/bash
# ci/bench.sh — run the Mapsake performance benchmark suite on this Mac (the mini).
#
# Usage: ci/bench.sh [--suite logic|ui|all] [--tiers small,medium|...]
#                    [--ui-tier small|medium|stress]
#                    [--sim-name "iPhone 17e"] [--sim-runtime "iOS 26.5"]
# Runs headlessly over plain SSH (no GUI agent needed for the Simulator lane).
# Results land in /tmp/mapsake-bench/out/*.json for bench/run.sh to pull back.
#

set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/xcode-environment.sh" || exit $?
REPO="$(cd "$HERE/.." && pwd)"
PROJECT_DIR="$REPO/Mapsake"
SCHEME="MapsakeBench"
BUNDLE_ID="org.example.Mapsake"
DD="/tmp/mapsake-bench-dd"
SPM_CACHE="/tmp/mapsake-bench-spm"
OUT="/tmp/mapsake-bench/out"
SIM_NAME="iPhone 17 Pro Max"
SIM_RUNTIME=""
SIM_ID=""

SUITE="logic"
TIERS="small,medium"
UI_TIER="medium"
DEVICE_ID=""   # xcodebuild destination id; empty = Simulator lane
RUN_ID="$(date +%Y%m%d-%H%M%S)-$$"
STRICT_ENV=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --suite) SUITE="$2"; shift 2 ;;
    --tiers) TIERS="$2"; shift 2 ;;
    --device) DEVICE_ID="$2"; shift 2 ;;
    --sim-name) SIM_NAME="$2"; shift 2 ;;
    --sim-runtime) SIM_RUNTIME="$2"; shift 2 ;;
    --sim-id) SIM_ID="$2"; shift 2 ;;
    --ui-tier) UI_TIER="$2"; shift 2 ;;
    --strict-environment) STRICT_ENV=1; shift ;;
    *) echo "unknown arg: $1"; exit 2 ;;
  esac
done

log() { echo "[bench] $*"; }

# A build from the Documents checkout can wake Spotlight/iCloud File Provider after the initial
# contention check. Those background jobs have consumed more than a full core during launch and
# produced false 15-50ms regressions. Strict release runs require six quiet samples after building
# so the UI lane measures Mapsake, not delayed indexing work.
wait_for_quiet_host() {
  [[ $STRICT_ENV -eq 1 ]] || return 0
  local max_attempts="${1:-36}"
  local quiet_samples=0 attempts=0 background_cpu
  while [[ $attempts -lt $max_attempts ]]; do
    background_cpu=$(ps -axo %cpu=,command= | awk '
      /\/fileproviderd( |$)|\/cloudd( |$)|\/bird( |$)|\/mds( |$)|\/mds_stores( |$)|CloudDocs.*FileProvider/ {
        total += $1
      }
      /\/spotlightknowledged (-u|-x)( |$)/ {
        total += $1
      }
      END { printf "%.0f", total + 0 }
    ')
    if [[ $background_cpu -le 15 ]] && python3 "$HERE/xcode_idle.py" "${UDID:-}"; then
      quiet_samples=$((quiet_samples + 1))
      if [[ $quiet_samples -ge 6 ]]; then
        log "post-build host quiet (background indexing ${background_cpu}% CPU)"
        return 0
      fi
    else
      if [[ $quiet_samples -gt 0 || $((attempts % 6)) -eq 0 ]]; then
        log "waiting for a quiet build host (indexing ${background_cpu}% CPU)"
      fi
      quiet_samples=0
    fi
    attempts=$((attempts + 1))
    sleep 5
  done
  log "ERROR: strict benchmark refused persistent post-build contention"
  return 2
}

# Some Xcode/runtime combinations return success even when a UI assertion failed.
# Use the closed xcresult as the verdict, while keeping raw performance snapshots separate.
verify_test_result() {
  local bundle="$1" summary="${1}-summary.json"
  xcrun xcresulttool get test-results summary --path "$bundle" > "$summary" || return 1
  python3 "$REPO/ci/verify-xctest-summary.py" "$summary"
}

if [[ "$SUITE" != "logic" && "$SUITE" != "ui" && "$SUITE" != "all" ]]; then
  log "ERROR: --suite must be logic, ui, or all"; exit 2
fi
if [[ "$UI_TIER" != "small" && "$UI_TIER" != "medium" && "$UI_TIER" != "stress" ]]; then
  log "ERROR: --ui-tier must be small, medium, or stress"; exit 2
fi
IFS=',' read -r -a REQUESTED_TIERS <<< "$TIERS"
for tier in "${REQUESTED_TIERS[@]}"; do
  if [[ "$tier" != "small" && "$tier" != "medium" && "$tier" != "stress" ]]; then
    log "ERROR: --tiers contains invalid tier '$tier'"; exit 2
  fi
done

# Keep the box honest: warn when another build is competing for the CPU.
if ! python3 "$HERE/xcode_idle.py" "$SIM_ID"; then
  log "WARNING: another xcodebuild is running; benchmark numbers will be noisy."
  if [[ $STRICT_ENV -eq 1 ]]; then
    log "ERROR: strict benchmark refused a contended host"
    exit 2
  fi
fi

mkdir -p "$OUT"
rm -f "$OUT"/*.json

if [[ -n "$DEVICE_ID" ]]; then
  # Device lane: signing requires the GUI launchd domain (run via ci/bench-device-launch.sh).
  # The app container is the USER'S REAL DATA: store-mutating logic scenarios self-skip
  # (Bench.allowsPersistentStores) and UI fixture seeding is Simulator-only by construction.
  DEST="platform=iOS,id=$DEVICE_ID"
  log "device: $DEVICE_ID (store-mutating scenarios will self-skip)"
  # Output is isolated by RUN_ID in code. Current devicectl has no remove-file command, and
  # uninstalling here would destroy the user's app data.
else
  # Resolve the simulator UDID (never hardcode; names survive Xcode upgrades better than UDIDs).
  if [[ -n "$SIM_RUNTIME" ]]; then
    DEVICE_LIST=$(xcrun simctl list devices "$SIM_RUNTIME")
  else
    DEVICE_LIST=$(xcrun simctl list devices)
  fi
  # Names are not unique. Refuse ambiguity instead of uninstalling a different app container.
  UDID=$(printf '%s\n' "$DEVICE_LIST" | python3 "$REPO/ci/select-benchmark-simulator.py" "$SIM_NAME" "$SIM_ID") || exit 2
  if [[ "$UDID" != "$SIM_ID" && $STRICT_ENV -eq 1 ]] && ! python3 "$HERE/xcode_idle.py" "$UDID"; then
    log "ERROR: strict benchmark refused a busy simulator"
    exit 2
  fi
  DEST="platform=iOS Simulator,id=$UDID"
  log "simulator: $SIM_NAME${SIM_RUNTIME:+, $SIM_RUNTIME} ($UDID)"

  # Every operation below uses this explicit UDID. Leave other simulators alone:
  # they may belong to an interactive session or another independent test lane.
  xcrun simctl bootstatus "$UDID" -b

  # Fresh app container so stale bench files never leak into this run.
  xcrun simctl uninstall "$UDID" "$BUNDLE_ID" 2>/dev/null || true
fi

# Pull a file (or directory) out of the app's data container, sim or device.
pull_bench_path() {
  local src="$1" dst="$2"
  if [[ -n "$DEVICE_ID" ]]; then
    xcrun devicectl device copy from --device "$DEVICE_ID" \
      --domain-type appDataContainer --domain-identifier "$BUNDLE_ID" \
      --source "$src" --destination "$dst" > /dev/null 2>&1
  else
    local container
    container=$(xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" data 2>/dev/null) || return 1
    [[ -e "$container/$src" ]] || return 1
    cp -R "$container/$src" "$dst"
  fi
}

cd "$PROJECT_DIR"

log "build-for-testing (Bench configuration)..."
caffeinate -i xcodebuild build-for-testing \
  -enableCodeCoverage NO \
  -scheme "$SCHEME" \
  -destination "$DEST" \
  -clonedSourcePackagesDirPath "$SPM_CACHE" \
  -derivedDataPath "$DD" > /tmp/mapsake-bench-build.log 2>&1
BUILD_EXIT=$?
if [[ $BUILD_EXIT -ne 0 ]]; then
  log "BUILD FAILED (exit $BUILD_EXIT); errors:"
  grep -E "error:" /tmp/mapsake-bench-build.log | head -20
  exit $BUILD_EXIT
fi
# Stress fixtures may leave Core Spotlight processing tens of thousands of imported locations.
# A strict lane waits up to 20 minutes for that real prerequisite instead of accepting contention.
wait_for_quiet_host 240 || exit $?

RESULT=0
if [[ "$SUITE" == "logic" || "$SUITE" == "all" ]]; then
  log "logic lane (tiers: $TIERS)..."
  TS=$(date +%Y%m%d-%H%M%S)
  # Deterministic hashing pins Swift Dictionary iteration order (the geometry hit-test work
  # depends on it: without this, same-commit runs differ by up to ~30% on polygon scenarios).
  # TZ pins Calendar.current day-bucketing in the fixtures regardless of the sim's timezone.
  TEST_RUNNER_MAPSAKE_BENCH_EXPORT_LOG="$([[ -z "$DEVICE_ID" ]] && echo 1 || echo 0)" \
  TEST_RUNNER_MAPSAKE_BENCH_TIERS="$TIERS" \
  TEST_RUNNER_MAPSAKE_BENCH_RUN_ID="$RUN_ID" \
  TEST_RUNNER_MAPSAKE_BENCH_ASSUME_PHOTOS_ACCESS="$([[ -z "$DEVICE_ID" ]] && echo 1 || echo 0)" \
  TEST_RUNNER_SWIFT_DETERMINISTIC_HASHING=1 \
  TEST_RUNNER_TZ=UTC \
  caffeinate -i xcodebuild test-without-building \
    -enableCodeCoverage NO \
    -collect-test-diagnostics never \
    -enablePerformanceTestsDiagnostics NO \
    -scheme "$SCHEME" \
    -destination "$DEST" \
    -clonedSourcePackagesDirPath "$SPM_CACHE" \
    -derivedDataPath "$DD" \
    -only-testing:MapsakeBenchTests \
    -resultBundlePath "/tmp/mapsake-bench/xcresult-logic-$TS" \
    > /tmp/mapsake-bench-logic.log 2>&1
  RESULT=$?
  verify_test_result "/tmp/mapsake-bench/xcresult-logic-$TS" || RESULT=1
  if grep -q 'Restarting after unexpected exit' /tmp/mapsake-bench-logic.log; then
    log "ERROR: logic host restarted after a crash or timeout; partial results cannot pass"
    RESULT=1
  fi
  if [[ $RESULT -ne 0 ]]; then
    log "logic lane exited $RESULT; last failures:"
    grep -E "error:|failed" /tmp/mapsake-bench-logic.log | head -10
  fi
  if pull_bench_path "Documents/bench/logic.json" "$OUT/logic.json"; then
    log "collected $OUT/logic.json ($(grep -c '"id"' "$OUT/logic.json") scenarios)"
  else
    if [[ -z "$DEVICE_ID" ]] && python3 - "$RUN_ID" "$OUT/logic.json" <<'PYRESULT'
import base64, json, pathlib, sys
data = bytearray()
with open("/tmp/mapsake-bench-logic.log", errors="replace") as log:
    for line in log:
        if line.startswith("MAPSAKE_RESULT "):
            _, offset, chunk = line.split()
            if int(offset) != len(data):
                sys.exit("Out-of-order benchmark output")
            data.extend(base64.b64decode(chunk, validate=True))
        elif line.startswith("MAPSAKE_RESULT_END "):
            if int(line.split()[1]) != len(data):
                sys.exit("Incomplete benchmark output")
            break
    else:
        sys.exit("Missing benchmark output")
if json.loads(data)["runID"] != sys.argv[1]:
    sys.exit("Stale benchmark output")
pathlib.Path(sys.argv[2]).write_bytes(data)
PYRESULT
    then
      log "collected $OUT/logic.json from XCTest output"
    else
      log "ERROR: no complete logic.json in the app container or XCTest output"; RESULT=1
    fi
  fi
fi

if [[ "$SUITE" == "ui" || "$SUITE" == "all" ]]; then
  log "ui lane (fixture: $UI_TIER)..."
  RAW="/tmp/mapsake-bench/ui-raw"
  PULLED="/tmp/mapsake-bench/ui-pulled"
  rm -rf "$RAW" "$PULLED"; mkdir -p "$RAW" "$PULLED"
  if [[ -z "$DEVICE_ID" ]]; then
    # Fresh container: LaunchBench runs first and its first launch seeds the fixture world;
    # interaction scenarios then reuse the same deterministic container.
    # On a device there is no uninstall and no seeding: the UI lane measures the real library.
    xcrun simctl uninstall "$UDID" "$BUNDLE_ID" 2>/dev/null || true
    # A newly created simulator has no TCC decision yet. Install the just-built host after the
    # reset and pre-authorize Photos so its system sheet cannot cover the first UI test.
    BENCH_APP="$DD/Build/Products/Bench-iphonesimulator/Mapsake.app"
    xcrun simctl install "$UDID" "$BENCH_APP"
    xcrun simctl privacy "$UDID" grant photos "$BUNDLE_ID"
  fi
  # Launch runs first, immediately after the clean install. ui-fold retains the provisioning pass
  # as first-touch evidence and folds the remaining five comparable warm-system cold processes.
  TS=$(date +%Y%m%d-%H%M%S)
  TEST_RUNNER_MAPSAKE_BENCH_RUN_ID="$RUN_ID" \
  TEST_RUNNER_MAPSAKE_BENCH_UI_TIER="$UI_TIER" \
  caffeinate -i xcodebuild test-without-building \
    -enableCodeCoverage NO \
    -scheme "$SCHEME" \
    -destination "$DEST" \
    -clonedSourcePackagesDirPath "$SPM_CACHE" \
    -derivedDataPath "$DD" \
    -only-testing:MapsakeUITests/LaunchBench \
    -collect-test-diagnostics never -enablePerformanceTestsDiagnostics NO \
    -resultBundlePath "/tmp/mapsake-bench/xcresult-ui-launch-$TS" \
    > /tmp/mapsake-bench-ui-launch.log 2>&1
  LAUNCH_EXIT=$?
  verify_test_result "/tmp/mapsake-bench/xcresult-ui-launch-$TS" || LAUNCH_EXIT=1
  if [[ $LAUNCH_EXIT -ne 0 ]]; then
    log "launch lane exited $LAUNCH_EXIT; last failures:"
    grep -E "error:|failed" /tmp/mapsake-bench-ui-launch.log | head -10
    RESULT=$LAUNCH_EXIT
  fi

  # Atlas is the most rendering-sensitive surface. Run each independent journey three times so
  # ui-fold can gate a real distribution (median and p95), not one aggregate interaction sample.
  TS=$(date +%Y%m%d-%H%M%S)
  TEST_RUNNER_MAPSAKE_BENCH_RUN_ID="$RUN_ID" \
  TEST_RUNNER_MAPSAKE_BENCH_UI_TIER="$UI_TIER" \
  caffeinate -i xcodebuild test-without-building \
    -enableCodeCoverage NO \
    -scheme "$SCHEME" \
    -destination "$DEST" \
    -clonedSourcePackagesDirPath "$SPM_CACHE" \
    -derivedDataPath "$DD" \
    -only-testing:MapsakeUITests/AtlasBench \
    -collect-test-diagnostics never -enablePerformanceTestsDiagnostics NO \
    -only-testing:MapsakeUITests/LensSwitchBench \
    -test-iterations 3 \
    -resultBundlePath "/tmp/mapsake-bench/xcresult-ui-atlas-$TS" \
    > /tmp/mapsake-bench-ui-atlas.log 2>&1
  ATLAS_EXIT=$?
  verify_test_result "/tmp/mapsake-bench/xcresult-ui-atlas-$TS" || ATLAS_EXIT=1
  if [[ $ATLAS_EXIT -ne 0 ]]; then
    log "Atlas lane exited $ATLAS_EXIT; last failures:"
    grep -E "error:|failed" /tmp/mapsake-bench-ui-atlas.log | head -10
    RESULT=$ATLAS_EXIT
  fi

  TS=$(date +%Y%m%d-%H%M%S)
  TEST_RUNNER_MAPSAKE_BENCH_RUN_ID="$RUN_ID" \
  TEST_RUNNER_MAPSAKE_BENCH_UI_TIER="$UI_TIER" \
  caffeinate -i xcodebuild test-without-building \
    -enableCodeCoverage NO \
    -scheme "$SCHEME" \
    -destination "$DEST" \
    -clonedSourcePackagesDirPath "$SPM_CACHE" \
    -derivedDataPath "$DD" \
    -only-testing:MapsakeUITests \
    -collect-test-diagnostics never -enablePerformanceTestsDiagnostics NO \
    -skip-testing:MapsakeUITests/LaunchBench \
    -skip-testing:MapsakeUITests/AtlasBench \
    -skip-testing:MapsakeUITests/LensSwitchBench \
    -skip-testing:MapsakeUITests/AppPreviewUITest \
    -skip-testing:MapsakeUITests/AcquisitionScreenshotUITests \
    -skip-testing:MapsakeUITests/WebsiteScreenshotUITest \
    -skip-testing:MapsakeUITests/iPadAppStoreScreenshotUITest \
    -resultBundlePath "/tmp/mapsake-bench/xcresult-ui-$TS" \
    > /tmp/mapsake-bench-ui.log 2>&1
  UI_EXIT=$?
  verify_test_result "/tmp/mapsake-bench/xcresult-ui-$TS" || UI_EXIT=1
  if [[ $UI_EXIT -ne 0 ]]; then
    log "ui lane exited $UI_EXIT; last failures:"
    grep -E "error:|failed" /tmp/mapsake-bench-ui.log | head -10
    RESULT=$UI_EXIT
  fi
  pull_bench_path "Documents/bench/ui/$RUN_ID" "$PULLED" || true
  find "$PULLED" -type f -name '*.json' -exec cp {} "$RAW/" \;
  if compgen -G "$RAW/*.json" >/dev/null; then
    UI_KIND="sim"; UI_NAME="$SIM_NAME"
    if [[ -n "$DEVICE_ID" ]]; then
      UI_KIND="device"
      # Match the logic lane's envKey slug: prefer the model from the pulled logic.json
      # (hardwareModel, e.g. iPhone18,2), else ask devicectl, else a generic literal.
      UI_NAME=$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['env']['deviceModel'])" "$OUT/logic.json" 2>/dev/null)
      if [[ -z "$UI_NAME" ]]; then
        # devicectl refuses /dev/stdout for --json-output; use a real temp file.
        xcrun devicectl device info details --device "$DEVICE_ID" --json-output /tmp/mapsake-bench-devicectl.json > /dev/null 2>&1
        UI_NAME=$(python3 -c "import json; print(json.load(open('/tmp/mapsake-bench-devicectl.json'))['result']['hardwareProperties']['productType'])" 2>/dev/null)
      fi
      [[ -z "$UI_NAME" ]] && UI_NAME="iphone-device"
    fi
    python3 "$REPO/bench/compare.py" ui-fold "$OUT/ui.json" "$RAW" --sim-name "$UI_NAME" --kind "$UI_KIND" \
      --run-id "$RUN_ID" --ui-tier "$UI_TIER" \
      || { log "ERROR: ui-fold failed"; RESULT=1; }
    log "collected $OUT/ui.json"
  else
    log "ERROR: no raw UI snapshots in the app container"; RESULT=1
  fi
fi

log "done (exit $RESULT)"
exit $RESULT
