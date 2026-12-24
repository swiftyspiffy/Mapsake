#!/usr/bin/env bash
set -euo pipefail

# Rebuild the compact SVG country-flag asset catalog used by Atlas boundary fills.
# Source: flag-icons v7.5.0 (MIT), pinned to keep release builds reproducible.

repo_root="$(cd "$(dirname "$0")/../.." && pwd)"
source_dir="${1:?pass a flag-icons checkout}"
catalog="$repo_root/Mapsake/Mapsake/Resources/CountryFlags.xcassets"

mkdir -p "$catalog"
printf '%s\n' '{"info":{"author":"xcode","version":1}}' > "$catalog/Contents.json"

find "$catalog" -mindepth 1 -maxdepth 1 -type d -name '*.imageset' -exec rm -rf {} +
for source in "$source_dir"/flags/4x3/*.svg; do
    code="$(basename "$source" .svg | tr '[:lower:]' '[:upper:]')"
    imageset="$catalog/country-flag-$code.imageset"
    mkdir -p "$imageset"
    cp "$source" "$imageset/country-flag-$code.svg"
    printf '%s\n' \
        "{\"images\":[{\"filename\":\"country-flag-$code.svg\",\"idiom\":\"universal\"}],\"info\":{\"author\":\"xcode\",\"version\":1},\"properties\":{\"preserves-vector-representation\":true}}" \
        > "$imageset/Contents.json"
done

printf 'Imported %s country flags.\n' "$(find "$catalog" -mindepth 1 -maxdepth 1 -type d -name '*.imageset' | wc -l | tr -d ' ')"
