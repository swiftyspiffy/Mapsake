#!/bin/bash
# bench/run.sh — run the Mapsake performance benchmark suite from the Linux box.
#
# Usage: bench/run.sh [--suite logic|ui|all] [--tiers small,medium|small,medium,stress]
#                     [--ui-tier small|medium|stress]
#                     [--sim-name "iPhone 17e"] [--sim-runtime "iOS 26.5"] [--sim-id UUID] [--strict]
#                     [--reference recent|baseline|FILE] [--release-gate]
#
# Flow: rsync repo -> mini, run ci/bench.sh there (build-for-testing + Simulator run), pull the
# results JSON back, stamp it with git/host metadata, and compare against the blessed baseline
# in bench/baselines/. Report-only by default; --strict exits 1 on regressions.

set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MINI="${MAPSAKE_MAC_HOST:?Set MAPSAKE_MAC_HOST to the SSH host for the benchmark Mac}"
REMOTE_REPO="~/ci-bench/Mapsake"

SUITE="logic"
TIERS="small,medium"
STRICT=""
REMOTE_STRICT=""
DEVICE=""
SIM_NAME=""
SIM_RUNTIME=""
SIM_ID=""
UI_TIER="medium"
REFERENCE_MODE="recent"
RELEASE_GATE=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --suite) SUITE="$2"; shift 2 ;;
    --tiers) TIERS="$2"; shift 2 ;;
    --strict) STRICT="--strict"; REMOTE_STRICT="--strict-environment"; shift ;;
    --device) DEVICE="$2"; shift 2 ;;
    --sim-name) SIM_NAME="$2"; shift 2 ;;
    --sim-runtime) SIM_RUNTIME="$2"; shift 2 ;;
    --sim-id) SIM_ID="$2"; shift 2 ;;
    --ui-tier) UI_TIER="$2"; shift 2 ;;
    --reference) REFERENCE_MODE="$2"; shift 2 ;;
    --release-gate) RELEASE_GATE=1; shift ;;
    *) echo "unknown arg: $1"; exit 2 ;;
  esac
done

if [[ $RELEASE_GATE -eq 1 ]]; then
  SUITE="logic"
  TIERS="small,medium,stress"
  STRICT="--strict"
  REMOTE_STRICT="--strict-environment"
fi

if [[ -n "$DEVICE" && ( -n "$SIM_NAME" || -n "$SIM_RUNTIME" || -n "$SIM_ID" ) ]]; then
  echo "--device cannot be used with simulator selectors"
  exit 2
fi
if [[ "$SUITE" != "logic" && "$SUITE" != "ui" && "$SUITE" != "all" ]]; then
  echo "--suite must be logic, ui, or all"
  exit 2
fi
if [[ "$UI_TIER" != "small" && "$UI_TIER" != "medium" && "$UI_TIER" != "stress" ]]; then
  echo "--ui-tier must be small, medium, or stress"
  exit 2
fi
IFS=',' read -r -a REQUESTED_TIERS <<< "$TIERS"
for tier in "${REQUESTED_TIERS[@]}"; do
  if [[ "$tier" != "small" && "$tier" != "medium" && "$tier" != "stress" ]]; then
    echo "--tiers contains invalid tier '$tier'"
    exit 2
  fi
done
if [[ "$REFERENCE_MODE" != "recent" && "$REFERENCE_MODE" != "baseline" && ! -f "$REFERENCE_MODE" ]]; then
  echo "--reference must be recent, baseline, or a result JSON file"
  exit 2
fi

# Bind results to the source actually staged, not a working tree edited while tests run.
SHA=$(git -C "$REPO" rev-parse --short HEAD)
BRANCH=$(git -C "$REPO" rev-parse --abbrev-ref HEAD)
DIRTY_FLAG=""
[ -z "$(git -C "$REPO" status --porcelain)" ] || DIRTY_FLAG="--dirty"
SOURCE_DIGEST=$(python3 "$REPO/ci/source-tree-digest.py" "$REPO")
PBXPROJ="$REPO/Mapsake/Mapsake.xcodeproj/project.pbxproj"
VERSION=$(grep -m1 'MARKETING_VERSION' "$PBXPROJ" | grep -oE '[0-9][0-9.]*')
BUILD=$(grep -m1 'CURRENT_PROJECT_VERSION' "$PBXPROJ" | grep -oE '[0-9.]+')
echo "[bench] rsync -> mini"
ssh "$MINI" "mkdir -p $REMOTE_REPO"
rsync -az --delete \
  --exclude '.git' --exclude '.cache' --exclude '__pycache__' \
  --exclude 'DerivedData' --exclude 'build' --exclude '.build' \
  --exclude '*.xcuserstate' --exclude 'xcuserdata' \
  "$REPO/" "$MINI:$REMOTE_REPO/"
STAGED_DIGEST=$(ssh "$MINI" "python3 $REMOTE_REPO/ci/source-tree-digest.py $REMOTE_REPO")
[[ "$STAGED_DIGEST" == "$SOURCE_DIGEST" ]] || {
  echo "[bench] source changed during staging; refusing an unbound benchmark run"; exit 1;
}

RUN_EXIT=0
REMOTE_STATUS="/tmp/mapsake-bench-status-$$"
if [[ -n "$DEVICE" ]]; then
  # Device lane: signing needs the GUI launchd domain, so route through the LaunchAgent wrapper.
  echo "[bench] running suite '$SUITE' on DEVICE $DEVICE (tiers: $TIERS) via the GUI agent..."
  REMOTE_COMMAND="$REMOTE_REPO/ci/bench-device-launch.sh --device $DEVICE --suite $SUITE --tiers $TIERS --ui-tier $UI_TIER $REMOTE_STRICT"
else
  SIM_ARGS=""
  if [[ -n "$SIM_NAME" ]]; then
    printf -v QUOTED_SIM_NAME '%q' "$SIM_NAME"
    SIM_ARGS+=" --sim-name $QUOTED_SIM_NAME"
  fi
  if [[ -n "$SIM_RUNTIME" ]]; then
    printf -v QUOTED_SIM_RUNTIME '%q' "$SIM_RUNTIME"
    SIM_ARGS+=" --sim-runtime $QUOTED_SIM_RUNTIME"
  fi
  if [[ -n "$SIM_ID" ]]; then
    [[ "$SIM_ID" =~ ^[0-9A-Fa-f-]{36}$ ]] || { echo "Invalid simulator UUID"; exit 2; }
    SIM_ARGS+=" --sim-id $SIM_ID"
  fi
  echo "[bench] running suite '$SUITE' (tiers: $TIERS) on the mini${SIM_NAME:+ using $SIM_NAME}${SIM_RUNTIME:+ on $SIM_RUNTIME}..."
  REMOTE_COMMAND="$REMOTE_REPO/ci/bench.sh --suite $SUITE --tiers $TIERS --ui-tier $UI_TIER $REMOTE_STRICT$SIM_ARGS"
fi

# The mini's login-shell completion setup currently masks remote non-zero statuses. Capture the
# inner runner status in a dedicated file so a failed XCTest lane can never create an attestation.
ssh "$MINI" "bash --noprofile --norc -c '$REMOTE_COMMAND; code=\$?; printf \"%s\\n\" \"\$code\" > \"$REMOTE_STATUS\"'"
RUN_EXIT=$(ssh "$MINI" "bash --noprofile --norc -c 'cat \"$REMOTE_STATUS\"'")
ssh "$MINI" "bash --noprofile --norc -c 'rm -f \"$REMOTE_STATUS\"'"
if [[ ! "$RUN_EXIT" =~ ^[0-9]+$ ]]; then
  echo "[bench] could not read remote runner status"
  RUN_EXIT=1
fi
if [[ "$RUN_EXIT" -ne 0 ]]; then
  echo "[bench] remote runner failed ($RUN_EXIT); refusing cached results"
  exit "$RUN_EXIT"
fi

echo "[bench] pulling results"
TESTED_DIGEST=$(ssh "$MINI" "python3 $REMOTE_REPO/ci/source-tree-digest.py $REMOTE_REPO")
[[ "$TESTED_DIGEST" == "$SOURCE_DIGEST" ]] || {
  echo "[bench] staged source changed during testing; refusing source attribution"; exit 1;
}
mkdir -p "$REPO/bench/results"
TMP=$(mktemp -d)
scp -q "$MINI:/tmp/mapsake-bench/out/*.json" "$TMP/" || { echo "[bench] no results to pull"; exit 1; }

XCODE=$(ssh "$MINI" "source $REMOTE_REPO/ci/xcode-environment.sh || exit 2; xcodebuild -version | head -1 | awk '{print \$2}'")

FINAL_EXIT=$RUN_EXIT
LOGIC_DEST=""
for f in "$TMP"/*.json; do
  python3 "$REPO/bench/compare.py" stamp "$f" --sha "$SHA" --branch "$BRANCH" $DIRTY_FLAG \
    --host mini --xcode "$XCODE" --source-digest "$SOURCE_DIGEST"
  ENVKEY=$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['env']['envKey'])" "$f")
  SUITE_NAME=$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['suite'])" "$f")
  DEST="$REPO/bench/results/$(date +%Y-%m-%d)-$SHA-$ENVKEY-$SUITE_NAME.json"
  if [[ -e "$DEST" ]]; then
    DEST="${DEST%.json}-$(date +%H%M%S).json"
  fi
  cp "$f" "$DEST"
  if [[ "$SUITE_NAME" == "logic" ]]; then LOGIC_DEST="$DEST"; fi
  echo "[bench] saved $DEST"
  BASELINE_ARGS=()
  if [[ "$REFERENCE_MODE" == "recent" ]]; then
    RECENT=$(python3 "$REPO/bench/compare.py" latest-reference "$DEST" 2>/dev/null || true)
    if [[ -n "$RECENT" ]]; then
      BASELINE_ARGS=(--baseline "$RECENT")
      echo "[bench] active reference $RECENT"
    else
      echo "[bench] no compatible recent run; using the blessed baseline"
    fi
  elif [[ "$REFERENCE_MODE" != "baseline" ]]; then
    BASELINE_ARGS=(--baseline "$REFERENCE_MODE")
  fi
  python3 "$REPO/bench/compare.py" compare "$DEST" "${BASELINE_ARGS[@]}" $STRICT || FINAL_EXIT=$?
done
rm -rf "$TMP"

if [[ $RELEASE_GATE -eq 1 && $FINAL_EXIT -eq 0 ]]; then
  [[ -n "$LOGIC_DEST" ]] || { echo "[bench] release gate produced no logic result"; exit 1; }
  CURRENT_DIGEST=$(python3 "$REPO/ci/source-tree-digest.py" "$REPO")
  [[ "$CURRENT_DIGEST" == "$SOURCE_DIGEST" ]] || {
    echo "[bench] results describe the staged source; local edits require a fresh release gate"; exit 1;
  }
  python3 "$REPO/bench/compare.py" attest "$LOGIC_DEST" \
    "$REPO/bench/results/release-gate.json" \
    --source-digest "$SOURCE_DIGEST" --marketing-version "$VERSION" --build "$BUILD"
  echo "[bench] release compatibility gate attested"
fi

exit $FINAL_EXIT
