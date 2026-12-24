#!/usr/bin/env bash
#
# SSH entrypoint for the DEVICE benchmark lane: building for a real iPhone needs code signing,
# and keychain identities only work in the GUI (Aqua) launchd domain (plain SSH shows
# "0 valid identities"). This installs/kickstarts the com.mapsake.bench LaunchAgent, which runs
# ci/bench.sh inside the logged-in user's GUI session, tails its log here, and exits with the
# run's real exit code.
#
#   ./ci/bench-device-launch.sh --device DEVICE_ID [--suite logic|ui|all] [--tiers ...]
#
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
LABEL="com.mapsake.bench"
AGENT_PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
REQUEST="$HOME/.config/mapsake/bench-request"
LOG="/tmp/mapsake-bench-run.log"
EXIT_FILE="/tmp/mapsake-bench-run.exit"
UID_N="$(id -u)"

# The GUI-domain agent has no TCC access to ~/Documents (unlike sshd, which has Full Disk
# Access), so mirror the repo to an unprotected staging path and run from there.
STAGE="$HOME/ci-bench/Mapsake"
mkdir -p "$STAGE" "$HOME/Library/LaunchAgents" "$HOME/.config/mapsake"
if [ "$REPO" != "$STAGE" ]; then
  echo "==> Staging repo to $STAGE"
  rsync -a --delete \
    --exclude '.git' --exclude 'DerivedData' --exclude 'build' --exclude '.build' \
    --exclude '*.xcuserstate' --exclude 'xcuserdata' \
    "$REPO/" "$STAGE/"
fi

cat > "$AGENT_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array>
    <string>/bin/zsh</string><string>-lc</string>
    <string>rm -f $EXIT_FILE; $STAGE/ci/bench.sh \$(cat $REQUEST 2>/dev/null) > $LOG 2>&1; echo \$? > $EXIT_FILE</string>
  </array>
  <key>RunAtLoad</key><false/>
</dict></plist>
EOF

printf '%s' "$*" > "$REQUEST"
rm -f "$LOG" "$EXIT_FILE"
: > "$LOG"

launchctl bootout "gui/$UID_N/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$UID_N" "$AGENT_PLIST"
launchctl kickstart "gui/$UID_N/$LABEL"

echo "==> Device benchmark running in the GUI session (log: $LOG)"
tail -f "$LOG" &
TAIL_PID=$!
while [ ! -f "$EXIT_FILE" ]; do sleep 5; done
sleep 1
kill "$TAIL_PID" 2>/dev/null || true
CODE="$(cat "$EXIT_FILE")"
echo "==> Device benchmark finished with exit code $CODE"
exit "$CODE"
