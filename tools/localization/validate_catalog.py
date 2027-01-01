#!/usr/bin/env python3
"""Exhaustive, deterministic release gate for Mapsake string catalogs."""

from __future__ import annotations

import json
import re
import sys
import time
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
CATALOGS = (
    ROOT / "Mapsake/Mapsake/Localizable.xcstrings",
    ROOT / "Mapsake/Mapsake/InfoPlist.xcstrings",
    ROOT / "Mapsake/MapsakeTV/InfoPlist.xcstrings",
)
LOCALES = ("de", "es", "fr", "it", "ja", "ko", "pt", "ru", "uk", "zh-Hans", "fi", "bg")
PLURALS = {
    "de": {"one", "other"}, "es": {"one", "other"}, "fr": {"one", "other"},
    "it": {"one", "other"}, "ja": {"other"}, "ko": {"other"},
    "pt": {"one", "other"}, "ru": {"one", "few", "many", "other"},
    "uk": {"one", "few", "many", "other"}, "zh-Hans": {"other"},
    "fi": {"one", "other"}, "bg": {"one", "other"},
}
PLACEHOLDER = re.compile(r"%(?:\d+\$)?(?:[-+#0]*)(?:\d+|\*)?(?:\.\d+)?(?:hh|h|ll|l|L|z|j|t)?[diuoxXfFeEgGaAcCsSp@]")
INTENT_PARAMETER = re.compile(r"\$\{[^{}]+\}")
ENGLISH_WORD = re.compile(r"[A-Za-z]+")
SCRIPTS = {
    "ja": re.compile(r"[\u3040-\u30ff\u3400-\u9fff]"),
    "ru": re.compile(r"[А-Яа-яЁё]"),
    "zh-Hans": re.compile(r"[\u3400-\u9fff]"),
    "uk": re.compile(r"[А-Яа-яІіЇїЄєҐґ]"),
    "ko": re.compile(r"[\uac00-\ud7af]"),
    "bg": re.compile(r"[А-Яа-я]"),
}
SLAVIC_COUNT_KEYS = {
    "%lld cities", "%lld continents", "%lld countries", "%lld days", "%lld hours",
    "%lld hours away", "%lld places", "%lld places recorded", "%lld screenshots",
    "%lld time zones crossed", "%lld years apart",
}
RAW_TEXT_FALLBACK = re.compile(
    r"(?:Text|Label)\([^\n]*?\?\?\s*\"([^\"]*)\""
)
RAW_ERROR_FALLBACK = re.compile(
    r"(?:errorText|self\.error|result)\s*=\s*[^\n]*?\?\?\s*\"([^\"]*)\""
)


def units(localization: dict) -> dict[str, dict]:
    if "stringUnit" in localization:
        return {"unit": localization["stringUnit"]}
    return localization.get("variations", {}).get("plural", {})


def unit_value(raw: dict) -> tuple[str, str]:
    unit = raw.get("stringUnit", raw)
    return unit.get("value", ""), unit.get("state", "")


def placeholders_match(source: list[str], translated: list[str]) -> bool:
    def signature(values: list[str]) -> list[tuple[int, str]]:
        output = []
        next_position = 1
        for value in values:
            positioned = re.match(r"%(\d+)\$(.*)", value)
            if positioned:
                output.append((int(positioned.group(1)), "%" + positioned.group(2)))
            else:
                output.append((next_position, value))
                next_position += 1
        return sorted(output)

    return signature(source) == signature(translated)


def raw_presentation_fallbacks(source: str) -> list[str]:
    """Find computed UI/error fallbacks Swift cannot extract into a string catalog."""
    values = []
    for pattern in (RAW_TEXT_FALLBACK, RAW_ERROR_FALLBACK):
        values.extend(
            match.group(1) for match in pattern.finditer(source)
            if any(character.isalpha() for character in match.group(1))
        )
    return values


def escaped_percents_match(source: str, value: str) -> bool:
    if "%%" not in source:
        return True
    count = value.count("%%") + value.count("％")
    remainder = PLACEHOLDER.sub("", value.replace("%%", "").replace("％", ""))
    return count == source.count("%%") and "%" not in remainder


def main() -> None:
    started = time.perf_counter()
    errors = []
    native_counts = {locale: [0, 0] for locale in SCRIPTS}
    long_translations = {locale: {} for locale in LOCALES}
    checked = 0
    swift_root = ROOT / "Mapsake/Mapsake"
    for path in swift_root.rglob("*.swift"):
        for value in raw_presentation_fallbacks(path.read_text()):
            errors.append(
                f"{path.relative_to(ROOT)} has a raw computed presentation fallback {value!r}; "
                "wrap it in String(localized:)"
            )
    for path in CATALOGS:
        data = json.loads(path.read_text())
        if data.get("sourceLanguage") != "en":
            errors.append(f"{path.name}: source language is not en")
        for key, entry in data["strings"].items():
            if not key and not entry:
                continue
            if "—" in key:
                errors.append(f"{path.name}: {key!r} contains a user-facing em dash")
            localizations = entry.get("localizations", {})
            english_localization = localizations.get("en", {})
            english = english_localization.get("stringUnit", {}).get("value", key)
            english_units = units(english_localization) if english_localization else {
                "unit": {"value": english, "state": "translated"}
            }
            plural = any("variations" in value for value in localizations.values())
            for locale in LOCALES:
                localization = localizations.get(locale)
                if not localization:
                    errors.append(f"{path.name}: {key!r} missing {locale}")
                    continue
                localized_units = units(localization)
                if plural and set(localized_units) != PLURALS[locale]:
                    errors.append(f"{path.name}: {key!r} has {sorted(localized_units)} plural forms for {locale}")
                if plural and locale in {"ru", "uk"} and key in SLAVIC_COUNT_KEYS:
                    values = {
                        category: unit_value(raw)[0].strip().casefold()
                        for category, raw in localized_units.items()
                    }
                    if values.get("few") == values.get("many"):
                        errors.append(
                            f"{path.name}: {key!r} does not inflect few/many in {locale}"
                        )
                for category, raw in localized_units.items():
                    source_raw = english_units.get(category, english_units.get("other", english_units.get("unit", {})))
                    source_value_for_category, _ = unit_value(source_raw)
                    if not source_value_for_category:
                        source_value_for_category = english
                    source_placeholders = PLACEHOLDER.findall(source_value_for_category)
                    value, state = unit_value(raw)
                    checked += 1
                    if state != "translated" or not value.strip():
                        errors.append(f"{path.name}: {key!r} is not final for {locale}/{category}")
                    if "—" in value:
                        errors.append(f"{path.name}: {key!r} contains an em dash for {locale}/{category}")
                    if not placeholders_match(source_placeholders, PLACEHOLDER.findall(value)):
                        errors.append(f"{path.name}: {key!r} changed placeholders for {locale}/{category}")
                    if sorted(INTENT_PARAMETER.findall(source_value_for_category)) != sorted(INTENT_PARAMETER.findall(value)):
                        errors.append(f"{path.name}: {key!r} changed shortcut parameters for {locale}/{category}")
                    if not escaped_percents_match(source_value_for_category, value):
                        errors.append(f"{path.name}: {key!r} changed escaped percent signs for {locale}/{category}")
                    if any(marker in value for marker in ("{{PH_", "<ph", "MAPSAKE_ITEM_", "MAPSAKE_ARGUMENT_")):
                        errors.append(f"{path.name}: {key!r} leaked a placeholder marker for {locale}")
                    if (
                        value.strip() == source_value_for_category.strip()
                        and len(source_value_for_category) >= 32
                        and len(ENGLISH_WORD.findall(source_value_for_category)) >= 5
                    ):
                        errors.append(f"{path.name}: {key!r} remained a long English copy in {locale}")
                    if len(value) > max(len(source_value_for_category) * 5, len(source_value_for_category) + 120):
                        errors.append(f"{path.name}: {key!r} suspiciously expanded in {locale}")
                    if len(value) >= 40:
                        prior = long_translations[locale].get(value)
                        source_identity = (key, category)
                        if prior is not None and prior[0] != key:
                            errors.append(
                                f"{path.name}: {key!r} duplicates a long {locale} translation from {prior[0]!r}")
                        else:
                            long_translations[locale][value] = source_identity
                    if locale in SCRIPTS and any(character.isalpha() for character in value):
                        native_counts[locale][1] += 1
                        native_counts[locale][0] += bool(SCRIPTS[locale].search(value))
    for locale, (native, total) in native_counts.items():
        if not total or native / total < 0.82:
            errors.append(f"{locale}: native-script coverage is {native}/{total}")
    if errors:
        print("\n".join(f"ERROR: {error}" for error in errors[:200]), file=sys.stderr)
        if len(errors) > 200:
            print(f"ERROR: plus {len(errors) - 200} more", file=sys.stderr)
        raise SystemExit(1)
    elapsed = (time.perf_counter() - started) * 1000
    if elapsed > 2_000:
        raise SystemExit(f"ERROR: catalog validation took {elapsed:.1f} ms, budget is 2000 ms")
    print(f"Validated {checked:,} finalized localized units across {len(LOCALES) + 1} languages in {elapsed:.1f} ms")


if __name__ == "__main__":
    main()
