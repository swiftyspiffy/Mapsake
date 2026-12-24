#!/usr/bin/env bash
# Source from Mac build entrypoints. Select the project's Duo-capable toolchain without changing
# the machine-wide xcode-select setting; an explicit DEVELOPER_DIR remains authoritative.
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode-27.1.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode-27.1.app/Contents/Developer
fi

mapsake_sdk_version="$(xcrun --sdk iphonesimulator --show-sdk-version)" || return 2
IFS=. read -r mapsake_sdk_major mapsake_sdk_minor mapsake_sdk_patch <<< "$mapsake_sdk_version"
if [[ ! "$mapsake_sdk_major" =~ ^[0-9]+$ || ! "${mapsake_sdk_minor:-}" =~ ^[0-9]+$ ]] ||
   (( mapsake_sdk_major < 27 || (mapsake_sdk_major == 27 && mapsake_sdk_minor < 1) )); then
  echo "Mapsake requires Xcode 27.1 or newer for iPhone Duo (found iOS SDK $mapsake_sdk_version)." >&2
  return 2
fi
unset mapsake_sdk_version mapsake_sdk_major mapsake_sdk_minor mapsake_sdk_patch
