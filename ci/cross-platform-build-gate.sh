#!/usr/bin/env bash
# Compile every Mapsake shipping surface before a release archive. Run on the Mac build host.

set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/xcode-environment.sh" || exit $?
PROJECT_DIR="$(cd "$HERE/../Mapsake" && pwd)"
PROJECT="$PROJECT_DIR/Mapsake.xcodeproj"
DERIVED_ROOT="${MAPSAKE_DERIVED_ROOT:-/tmp/mapsake-cross-platform-gate}"
PBXPROJ="$PROJECT/project.pbxproj"

python3 "$HERE/../tools/localization/validate_catalog.py"
python3 -m unittest discover -s "$HERE/../tools/localization" -p 'test_*.py'
python3 -m unittest discover -s "$HERE/../tools/gazetteer" -p 'test_compact_search.py'
python3 "$HERE/test-mac-capabilities.py"
python3 "$HERE/test-platform-experience.py"
python3 "$HERE/test-xctest-summary.py"
python3 "$HERE/test-territory-inventory.py"
python3 "$HERE/verify-mac-capabilities.py"
xcrun swift "$HERE/../tools/resources/pack_maps.swift" --verify

python3 - "$PBXPROJ" <<'PYVERSION'
import pathlib, re, sys
project = pathlib.Path(sys.argv[1]).read_text()
for key, pattern in [("MARKETING_VERSION", r"\d+\.\d+\.\d+"), ("CURRENT_PROJECT_VERSION", r"\d+")]:
    values = re.findall(r"\b" + key + r" = ([^;]+);", project)
    assert len(values) == 30 and len(set(values)) == 1 and re.fullmatch(pattern, values[0]), \
        f"All 30 target configurations must have the same valid {key}: {sorted(set(values))}"
PYVERSION
grep -q 'PassportStamp.self' "$PROJECT_DIR/MapsakeTV/MapsakeTVApp.swift"
grep -q 'PassportBook.self' "$PROJECT_DIR/MapsakeTV/MapsakeTVApp.swift"
grep -Fq 'encoder.outputFormatting = [.sortedKeys]' \
  "$PROJECT_DIR/MapsakeMessages/MessagesViewController.swift"
if grep -Fq 'var hasher = Hasher()' "$PROJECT_DIR/MapsakeMessages/MessagesViewController.swift"; then
  echo "Messages sticker cache must remain stable across extension processes." >&2
  exit 1
fi

build() {
  local label="$1" scheme="$2" destination="$3"
  local derived="$DERIVED_ROOT/$label"
  local log="/tmp/mapsake-cross-platform-$label.log"
  echo "[$label] $scheme -> $destination"
  if ! xcodebuild -quiet -project "$PROJECT" -scheme "$scheme" \
      -destination "$destination" -derivedDataPath "$derived" \
      CODE_SIGNING_ALLOWED=NO build >"$log" 2>&1; then
    echo "[$label] failed; last lines of $log" >&2
    tail -40 "$log" >&2
    return 1
  fi
}

assert_locales() {
  local label="$1" product="$2"
  local resources="$product"
  [[ ! -d "$product/Contents/Resources" ]] || resources="$product/Contents/Resources"
  [[ -d "$resources/en.lproj" ]] || {
    echo "[$label] is missing en.lproj at $resources" >&2; return 1;
  }
  for locale in de es fr it ja ko pt ru uk zh-Hans fi bg; do
    [[ -d "$resources/$locale.lproj" ]] || {
      echo "[$label] is missing $locale.lproj at $resources" >&2; return 1;
    }
  done
  echo "[$label] contains all thirteen compiled localizations"
}

assert_purposes() {
  python3 - "$@" <<'PY'
import json,pathlib,plistlib,subprocess,sys
label,product,*keys=sys.argv[1:]
root=pathlib.Path(product)
resources=root/'Contents/Resources' if (root/'Contents/Resources').is_dir() else root
info=plistlib.loads(((root/'Contents' if (root/'Contents').is_dir() else root)/'Info.plist').read_bytes())
for locale in ['fi','bg']:
    table=resources/(locale+'.lproj')/'InfoPlist.strings'
    assert table.is_file(),f'{label}: missing {locale} permission text'
    values=json.loads(subprocess.check_output(['plutil','-convert','json','-o','-',str(table)]))
    for key in keys:
        assert key in info and values.get(key,'').strip(),(label,locale,key)
        assert values[key]!=info[key],f'{label}/{locale}/{key} fell back to English'
print(f'[{label}] Finnish and Bulgarian permission text is compiled')
PY
}

# The universal app build compiles iPhone, iPad, widgets, Watch, Messages, Share, and App Intents.
build ios Mapsake "generic/platform=iOS Simulator"
assert_locales ios "$DERIVED_ROOT/ios/Build/Products/Debug-iphonesimulator/Mapsake.app"
assert_purposes ios "$DERIVED_ROOT/ios/Build/Products/Debug-iphonesimulator/Mapsake.app" \
  NSPhotoLibraryUsageDescription NSPhotoLibraryAddUsageDescription NSCameraUsageDescription
python3 "$HERE/verify-mac-capabilities.py" --platform ios \
  --product "$DERIVED_ROOT/ios/Build/Products/Debug-iphonesimulator/Mapsake.app"
assert_locales widgets "$DERIVED_ROOT/ios/Build/Products/Debug-iphonesimulator/MapsakeWidgetsExtension.appex"
build mac Mapsake "platform=macOS,variant=Mac Catalyst"
assert_locales mac "$DERIVED_ROOT/mac/Build/Products/Debug-maccatalyst/Mapsake.app"
assert_purposes mac "$DERIVED_ROOT/mac/Build/Products/Debug-maccatalyst/Mapsake.app" \
  NSPhotoLibraryUsageDescription NSPhotoLibraryAddUsageDescription NSCameraUsageDescription
python3 "$HERE/verify-mac-capabilities.py" --platform mac \
  --product "$DERIVED_ROOT/mac/Build/Products/Debug-maccatalyst/Mapsake.app"
build tvos MapsakeTV "generic/platform=tvOS Simulator"
assert_locales tvos "$DERIVED_ROOT/tvos/Build/Products/Debug-appletvsimulator/MapsakeTV.app"
assert_purposes tvos "$DERIVED_ROOT/tvos/Build/Products/Debug-appletvsimulator/MapsakeTV.app" NSPhotoLibraryUsageDescription
build watch "MapsakeWatch" "generic/platform=watchOS Simulator"
assert_locales watch "$DERIVED_ROOT/watch/Build/Products/Debug-watchsimulator/MapsakeWatch.app"
assert_purposes watch "$DERIVED_ROOT/watch/Build/Products/Debug-watchsimulator/MapsakeWatch.app" \
  NSMotionUsageDescription NSLocationWhenInUseUsageDescription NSLocationAlwaysAndWhenInUseUsageDescription
assert_locales complication "$DERIVED_ROOT/watch/Build/Products/Debug-watchsimulator/MapsakeWatchComplicationExtension.appex"
build messages MapsakeMessages "generic/platform=iOS Simulator"
assert_locales messages "$DERIVED_ROOT/messages/Build/Products/Debug-iphonesimulator/MapsakeMessages.appex"
build share MapsakeShare "generic/platform=iOS Simulator"
assert_locales share "$DERIVED_ROOT/share/Build/Products/Debug-iphonesimulator/MapsakeShare.appex"

echo "Cross-platform build gate passed."
