#!/usr/bin/env python3
"""Remove invalid generated units so the checkpointing translator can rebuild only those units."""

from __future__ import annotations

import json
from pathlib import Path

from validate_catalog import (
    CATALOGS,
    ENGLISH_WORD,
    LOCALES,
    PLACEHOLDER,
    SLAVIC_COUNT_KEYS,
    placeholders_match,
    unit_value,
    units,
)

HUMAN_REVIEWED_SIMPLE = {
    (
        "Only the checked places are added. Existing places and their details are left unchanged.",
        "it",
    ): "Aggiungiamo soltanto i luoghi spuntati. I luoghi già presenti e i loro dettagli non vengono modificati.",
}

HUMAN_REVIEWED_PLURALS = {
    ("%lld continents", "uk"): {
        "one": "%lld континент", "few": "%lld континенти",
        "many": "%lld континентів", "other": "%lld континента",
    },
    ("%lld places recorded", "ru"): {
        "one": "Записано %lld место", "few": "Записано %lld места",
        "many": "Записано %lld мест", "other": "Записано %lld места",
    },
    ("%lld places recorded", "uk"): {
        "one": "Записано %lld місце", "few": "Записано %lld місця",
        "many": "Записано %lld місць", "other": "Записано %lld місця",
    },
    ("%lld time zones crossed", "ru"): {
        "one": "Пересечён %lld часовой пояс", "few": "Пересечено %lld часовых пояса",
        "many": "Пересечено %lld часовых поясов", "other": "Пересечено %lld часового пояса",
    },
    ("%lld time zones crossed", "uk"): {
        "one": "Перетнуто %lld часовий пояс", "few": "Перетнуто %lld часові пояси",
        "many": "Перетнуто %lld часових поясів", "other": "Перетнуто %lld часового поясу",
    },
}


def suspicious(source: str, value: str) -> bool:
    return (
        not value.strip()
        or "{{PH_" in value
        or "<ph" in value
        or "MAPSAKE_" in value
        or not placeholders_match(PLACEHOLDER.findall(source), PLACEHOLDER.findall(value))
        or (
            value.strip() == source.strip()
            and len(source) >= 32
            and len(ENGLISH_WORD.findall(source)) >= 5
        )
        or len(value) > max(len(source) * 5, len(source) + 120)
    )


def main() -> None:
    seen = {locale: {} for locale in LOCALES}
    dropped = []
    normalized_dashes = 0

    for path in CATALOGS:
        data = json.loads(path.read_text())
        for key, entry in data["strings"].items():
            if not key and not entry:
                continue
            english_localization = entry.get("localizations", {}).get("en", {})
            english = english_localization.get("stringUnit", {}).get("value", key)
            english_units = units(english_localization) if english_localization else {
                "unit": {"value": english, "state": "translated"}
            }
            localizations = entry.get("localizations", {})
            for locale in LOCALES:
                localization = localizations.get(locale)
                if localization is None:
                    continue
                localized_units = units(localization)
                drop = False
                values = {}
                long_values = []
                for category, raw in localized_units.items():
                    source_raw = english_units.get(
                        category, english_units.get("other", english_units.get("unit", {}))
                    )
                    source, _ = unit_value(source_raw)
                    source = source or english
                    value, state = unit_value(raw)
                    if "—" in value:
                        raw.get("stringUnit", raw)["value"] = value.replace("—", "-")
                        value = value.replace("—", "-")
                        normalized_dashes += 1
                    values[category] = value.strip().casefold()
                    if state != "translated" or suspicious(source, value):
                        drop = True
                    if len(value) >= 40:
                        long_values.append(value)
                if (
                    key in SLAVIC_COUNT_KEYS
                    and locale in {"ru", "uk"}
                    and values.get("few") == values.get("many")
                ):
                    drop = True
                if not drop:
                    for value in long_values:
                        prior = seen[locale].get(value)
                        if prior is not None and prior != key:
                            drop = True
                            break
                if not drop:
                    for value in long_values:
                        seen[locale][value] = key
                if drop:
                    del localizations[locale]
                    dropped.append((path.name, key, locale))

        if path.name == "Localizable.xcstrings":
            for (key, locale), value in HUMAN_REVIEWED_SIMPLE.items():
                data["strings"][key].setdefault("localizations", {})[locale] = {
                    "stringUnit": {"state": "translated", "value": value}
                }
            for (key, locale), forms in HUMAN_REVIEWED_PLURALS.items():
                data["strings"][key].setdefault("localizations", {})[locale] = {
                    "variations": {"plural": {
                        category: {"stringUnit": {"state": "translated", "value": value}}
                        for category, value in forms.items()
                    }}
                }
        path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n")

    print(f"Normalized {normalized_dashes} em dashes and removed {len(dropped)} invalid units.")
    for path, key, locale in dropped:
        print(f"{path}: {locale}: {key}")


if __name__ == "__main__":
    main()
