#!/usr/bin/env python3
"""Fill missing Mapsake string-catalog translations with a local Ollama model.

This is deliberately a release tool, not an app runtime dependency. It checkpoints
after every successful batch, preserves printf placeholders, and never replaces an
existing translation unless --replace is supplied.
"""

from __future__ import annotations

import argparse
import json
import re
import time
import urllib.request
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
CATALOGS = (
    ROOT / "Mapsake/Mapsake/Localizable.xcstrings",
    ROOT / "Mapsake/Mapsake/InfoPlist.xcstrings",
    ROOT / "Mapsake/MapsakeTV/InfoPlist.xcstrings",
)
LOCALES = {
    "de": "German",
    "es": "Spanish",
    "fr": "French",
    "it": "Italian",
    "ja": "Japanese",
    "ko": "Korean",
    "pt": "Brazilian Portuguese",
    "ru": "Russian",
    "zh-Hans": "Simplified Chinese",
    "uk": "Ukrainian",
    "fi": "Finnish",
    "bg": "Bulgarian",
}
PLURAL_CATEGORIES = {
    "de": ("one", "other"),
    "es": ("one", "other"),
    "fr": ("one", "other"),
    "it": ("one", "other"),
    "ja": ("other",),
    "ko": ("other",),
    "pt": ("one", "other"),
    "ru": ("one", "few", "many", "other"),
    "zh-Hans": ("other",),
    "uk": ("one", "few", "many", "other"),
    "fi": ("one", "other"),
    "bg": ("one", "other"),
}
PLACEHOLDER_RE = re.compile(
    r"%(?:\d+\$)?(?:[-+#0]*)(?:\d+|\*)?(?:\.\d+)?(?:hh|h|ll|l|L|z|j|t)?[diuoxXfFeEgGaAcCsSp@]"
)
WORD_RE = re.compile(r"[A-Za-z]+")


def arguments() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--model", default="translategemma:12b")
    parser.add_argument("--locales", nargs="+", choices=sorted(LOCALES), default=list(LOCALES))
    parser.add_argument("--batch-size", type=int, default=64)
    parser.add_argument(
        "--start-offset", type=int, default=0,
        help="resume the simple-string pass at this checkpoint offset",
    )
    parser.add_argument("--replace", action="store_true")
    parser.add_argument(
        "--repair-copies", action="store_true",
        help="replace implausible long translations that still exactly match English",
    )
    parser.add_argument("--key-regex", help="translate only source strings matching this regex")
    parser.add_argument(
        "--placeholder-mode", choices=("any", "without", "only"), default="any",
        help="limit work by whether the English source contains printf placeholders",
    )
    parser.add_argument(
        "--plurals-only", action="store_true",
        help="skip ordinary strings and rebuild only plural variations",
    )
    return parser.parse_args()


def source_value(key: str, entry: dict) -> str:
    english = entry.get("localizations", {}).get("en", {}).get("stringUnit", {}).get("value")
    return english if english else key


def protect(text: str) -> tuple[str, list[str]]:
    # TranslateGemma understands printf placeholders and produces better grammar when it can see
    # their value type. Keep them visible, then enforce exact ordered preservation below.
    return text, PLACEHOLDER_RE.findall(text)


def placeholders_match(source: list[str], translated: list[str]) -> bool:
    # Xcode often rewrites unindexed source arguments as indexed target arguments so a translation
    # can change word order. Compare argument position and exact printf type, not spelling order.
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


def indexed_reordered_translation(source: list[str], value: str) -> str | None:
    """Add positional indexes when a translation reorders otherwise identical arguments."""
    translated = PLACEHOLDER_RE.findall(value)

    def bare(token: str) -> str:
        positioned = re.match(r"%\d+\$(.*)", token)
        return "%" + positioned.group(1) if positioned else token

    source_types = [bare(token) for token in source]
    translated_types = [bare(token) for token in translated]
    if sorted(source_types) != sorted(translated_types):
        return None

    positions: dict[str, list[int]] = {}
    next_position = 1
    for original, token in zip(source, source_types):
        positioned = re.match(r"%(\d+)\$", original)
        position = int(positioned.group(1)) if positioned else next_position
        if positioned is None:
            next_position += 1
        positions.setdefault(token, []).append(position)

    def replace(match: re.Match[str]) -> str:
        token = bare(match.group(0))
        position = positions[token].pop(0)
        return f"%{position}${token[1:]}"

    normalized = PLACEHOLDER_RE.sub(replace, value)
    if placeholders_match(source, PLACEHOLDER_RE.findall(normalized)):
        return normalized
    return None


def escaped_percents_match(source: str, value: str) -> bool:
    if "%%" not in source:
        return True
    count = value.count("%%") + value.count("％")
    remainder = PLACEHOLDER_RE.sub("", value.replace("%%", "").replace("％", ""))
    return count == source.count("%%") and "%" not in remainder


def restore(text: str, placeholders: list[str], *, source: str | None = None) -> str:
    translated_placeholders = PLACEHOLDER_RE.findall(text)
    if not placeholders_match(placeholders, translated_placeholders):
        reordered = indexed_reordered_translation(placeholders, text)
        if reordered is None:
            raise ValueError(
                f"translation changed placeholders {placeholders!r} to {translated_placeholders!r}: {text!r}")
        text = reordered
    if any(marker in text for marker in ("{{PH_", "<ph", "MAPSAKE_ITEM_", "MAPSAKE_ARGUMENT_")):
        raise ValueError("translation returned an unknown placeholder marker")
    if source is not None and not escaped_percents_match(source, text):
        raise ValueError("translation changed escaped percent signs")
    return text.strip().replace("—", "-")


def restore_dropped_edge_arguments(source: str, translated: str, placeholders: list[str]) -> str | None:
    """Recover a count/name argument a model dropped from the edge of a short UI phrase."""
    if not placeholders or PLACEHOLDER_RE.findall(translated) or "%%" in source:
        return None
    stripped = source.strip()
    if stripped.startswith(placeholders[0]):
        return restore(" ".join(placeholders) + " " + translated.strip(), placeholders, source=source)
    if stripped.endswith(placeholders[-1]):
        return restore(translated.strip() + " " + " ".join(placeholders), placeholders, source=source)
    return None


def suspicious_copy(source: str, translation: str) -> bool:
    return (
        source.strip() == translation.strip()
        and len(source) >= 32
        and len(WORD_RE.findall(source)) >= 5
    )


def strip_item_marker(value: str, marker: str) -> str:
    returned_markers = re.findall(r"MAPSAKE_ITEM_[0-9]+", value)
    if returned_markers != [marker]:
        raise ValueError(f"translation changed item marker {marker!r} to {returned_markers!r}")
    anchored = re.match(rf"^\s*{re.escape(marker)}\s*:\s*(.*)$", value, re.DOTALL)
    if anchored is None:
        raise ValueError(f"translation moved item marker {marker!r}")
    return anchored.group(1).strip()


def masked_placeholder_translation(model: str, locale: str, source: str, placeholders: list[str]) -> str:
    """Translate one string while making format arguments impossible to duplicate accidentally."""
    masked = source
    markers: list[str] = []
    tokens = re.findall(PLACEHOLDER_RE.pattern + r"|%%", source)
    for index, placeholder in enumerate(tokens, start=1):
        marker = f"MAPSAKE_ARGUMENT_{index}"
        masked = masked.replace(placeholder, marker, 1)
        markers.append(marker)

    schema = {
        "type": "object",
        "properties": {"value": {"type": "string"}},
        "required": ["value"],
    }
    prompt = f"""Translate only TEXT into concise native {LOCALES[locale]} UI language.
Return one JSON value. Copy every MAPSAKE_ARGUMENT_N token exactly once and unchanged.
TEXT: {masked}"""
    payload = json.dumps({
        "model": model,
        "prompt": prompt,
        "stream": False,
        "format": schema,
        "options": {"temperature": 0, "num_ctx": 8192, "num_predict": 4000},
    }).encode()
    translated = ""
    for attempt in range(1, 4):
        try:
            request = urllib.request.Request(
                "http://127.0.0.1:11434/api/generate",
                data=payload,
                headers={"Content-Type": "application/json"},
            )
            with urllib.request.urlopen(request, timeout=600) as response:
                outer = json.load(response)
            translated = json.loads(outer["response"], strict=False)["value"].strip()
            if all(translated.count(marker) == 1 for marker in markers):
                break
            raise ValueError(f"translation changed protected arguments: {translated!r}")
        except Exception:
            if attempt == 3:
                raise
            time.sleep(attempt * 2)
    for marker, placeholder in zip(markers, tokens):
        translated = translated.replace(marker, placeholder)
    return restore(translated, placeholders, source=source)


def restored_translation(model: str, locale: str, source: str, placeholders: list[str], initial: str) -> str:
    candidate = initial
    for attempt in range(3):
        try:
            restored = restore(candidate, placeholders, source=source)
            if suspicious_copy(source, restored):
                raise ValueError(f"{locale} copied a long English source")
            return restored
        except ValueError:
            if attempt == 2:
                recovered = restore_dropped_edge_arguments(
                    source, candidate, placeholders
                )
                if recovered is not None and not suspicious_copy(source, recovered):
                    return recovered
                if placeholders:
                    return masked_placeholder_translation(model, locale, source, placeholders)
                raise
            candidate = ollama_translate(model, [locale], [source])[locale][0]
    raise AssertionError("unreachable")


def ollama_translate(
    model: str,
    locales: list[str],
    inputs: list[str],
    attempts: int = 3,
    plural_categories: tuple[str, ...] | None = None,
) -> dict[str, list[str]]:
    item_markers = [f"MAPSAKE_ITEM_{index}" for index in range(1, len(inputs) + 1)]
    if plural_categories is None:
        anchored_inputs = [f"{marker}: {value}" for marker, value in zip(item_markers, inputs)]
        plural_guidance = ""
    else:
        anchored_inputs = [
            f"{marker}: [CLDR {category}] {value}"
            for marker, category, value in zip(item_markers, plural_categories, inputs)
        ]
        plural_guidance = """
Each input has a CLDR plural category. Inflect its translation for that exact category. Do not
include the bracketed CLDR label in the output; output only the item marker and translated phrase.
Use these representative counts to choose grammar: one=1, few=2, many=5. For a language with
few/many, other is a fractional count; otherwise other=2."""
    schema = {
        "type": "object",
        "properties": {
            locale: {
                "type": "array",
                "items": {"type": "string"},
                "minItems": len(inputs),
                "maxItems": len(inputs),
            }
            for locale in locales
        },
        "required": locales,
    }
    language_lines = ", ".join(f'{locale}={LOCALES[locale]}' for locale in locales)
    prompt = f"""Translate every English Mapsake UI string into each requested language.
Languages: {language_lines}
Return exactly {len(inputs)} strings per language in the original order.
Use concise, idiomatic native UI language, correct capitalization and punctuation.
Do not use em dashes.
{plural_guidance}
Every output string must retain its leading MAPSAKE_ITEM_N marker exactly once. Never use a
marker from another item. The marker is validation metadata, not text to translate.
Every translated sentence must use the target language; never copy English except unavoidable
brand, product, technical, airport, or geographic names.
Mapsake is a brand name. Keep Apple product names and every printf placeholder unchanged and in order.
Keep every escaped percent (%%) as two percent signs.
Keep every MAPSAKE_ARGUMENT_N marker exactly once and unchanged. It represents a required number
or text argument even when the sentence could otherwise be rewritten without it.
Atlas means a geographic travel atlas. "Lived" means a place the traveler lived in.
"Next" means a future or bucket-list destination. Do not add explanations.
"Record" means logging travel places, never audio recording. "Draw" means selecting places by
drawing on a geographic map. "Stamp" means a passport stamp. "Share" and "Sharing" mean sending a
travel card, map, or memory to another person. "Navy" is a dark-blue color when used with colors.
INPUT: {json.dumps(anchored_inputs, ensure_ascii=False)}"""
    payload = json.dumps({
        "model": model,
        "prompt": prompt,
        "stream": False,
        "format": schema,
        "options": {"temperature": 0.1, "num_ctx": 32768, "num_predict": 20000},
    }).encode()
    for attempt in range(1, attempts + 1):
        try:
            request = urllib.request.Request(
                "http://127.0.0.1:11434/api/generate",
                data=payload,
                headers={"Content-Type": "application/json"},
            )
            with urllib.request.urlopen(request, timeout=1800) as response:
                outer = json.load(response)
            result = json.loads(outer["response"], strict=False)
            for locale in locales:
                if len(result.get(locale, [])) != len(inputs):
                    raise ValueError(f"{locale} returned {len(result.get(locale, []))} of {len(inputs)} items")
                cleaned = []
                for index, (marker, value) in enumerate(zip(item_markers, result[locale])):
                    value = strip_item_marker(value, marker)
                    if plural_categories is not None:
                        label = f"[CLDR {plural_categories[index]}]"
                        if value.startswith(label):
                            value = value[len(label):].strip()
                    if "[CLDR" in value:
                        raise ValueError(f"{locale} leaked plural metadata: {value!r}")
                    cleaned.append(value)
                result[locale] = cleaned
            return result
        except Exception:
            if attempt == attempts:
                raise
            time.sleep(attempt * 2)
    raise AssertionError("unreachable")


def write_catalog(path: Path, data: dict) -> None:
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n")


def translate_simple_units(
    path: Path, data: dict, model: str, locales: list[str], batch_size: int,
    replace: bool, repair_copies: bool, key_regex: re.Pattern[str] | None, start_offset: int,
    placeholder_mode: str,
) -> None:
    pending: list[tuple[str, dict, str, list[str]]] = []
    for key, entry in data["strings"].items():
        if not key and not entry:
            continue
        source = source_value(key, entry)
        if not source:
            continue
        if key_regex is not None and key_regex.search(source) is None:
            continue
        if any("variations" in value for value in entry.get("localizations", {}).values()):
            continue
        existing = entry.get("localizations", {})
        needed = [
            locale for locale in locales
            if replace or locale not in existing or (
                repair_copies
                and "stringUnit" in existing.get(locale, {})
                and suspicious_copy(source, existing[locale]["stringUnit"].get("value", ""))
            )
        ]
        if not needed:
            continue
        protected, placeholders = protect(source)
        if placeholder_mode == "without" and placeholders:
            continue
        if placeholder_mode == "only" and not placeholders:
            continue
        pending.append((key, entry, protected, placeholders))

    for start in range(start_offset, len(pending), batch_size):
        batch = pending[start:start + batch_size]
        active = [
            locale for locale in locales
            if any(
                replace or locale not in entry.get("localizations", {}) or (
                    repair_copies
                    and "stringUnit" in entry.get("localizations", {}).get(locale, {})
                    and suspicious_copy(
                        source_value(key, entry),
                        entry["localizations"][locale]["stringUnit"].get("value", ""),
                    )
                )
                for key, entry, _, _ in batch
            )
        ]
        translated = ollama_translate(model, active, [item[2] for item in batch])
        for index, (_, entry, _, placeholders) in enumerate(batch):
            localizations = entry.setdefault("localizations", {})
            for locale in active:
                if not replace and locale in localizations and not (
                    repair_copies
                    and "stringUnit" in localizations[locale]
                    and suspicious_copy(source_value(batch[index][0], entry), localizations[locale]["stringUnit"].get("value", ""))
                ):
                    continue
                try:
                    value = restored_translation(
                        model, locale, batch[index][2], placeholders, translated[locale][index])
                except ValueError:
                    prior = localizations.get(locale, {}).get("stringUnit", {}).get("value", "")
                    if (
                        prior
                        and placeholders_match(placeholders, PLACEHOLDER_RE.findall(prior))
                        and not suspicious_copy(source_value(batch[index][0], entry), prior)
                    ):
                        # A strong existing translation is safer than a replacement that loses a
                        # format argument. The exhaustive release gate rechecks the retained unit.
                        continue
                    raise
                localizations[locale] = {"stringUnit": {"state": "translated", "value": value}}
        write_catalog(path, data)
        print(f"{path.name}: {min(start + len(batch), len(pending))}/{len(pending)} simple strings", flush=True)


def english_plural_forms(key: str, entry: dict) -> dict[str, str]:
    english = entry.get("localizations", {}).get("en", {}).get("variations", {}).get("plural", {})
    forms = {
        category: value.get("stringUnit", {}).get("value", key)
        for category, value in english.items()
    }
    return forms or {"one": key, "other": key}


def translate_plurals(
    path: Path, data: dict, model: str, locales: list[str], replace: bool,
    key_regex: re.Pattern[str] | None, placeholder_mode: str,
) -> None:
    for key, entry in data["strings"].items():
        if key_regex is not None and key_regex.search(source_value(key, entry)) is None:
            continue
        if not any("variations" in value for value in entry.get("localizations", {}).values()):
            continue
        localizations = entry.setdefault("localizations", {})
        locales_by_categories: dict[tuple[str, ...], list[str]] = {}
        for locale in locales:
            if replace or locale not in localizations:
                locales_by_categories.setdefault(PLURAL_CATEGORIES[locale], []).append(locale)

        for categories, active_locales in locales_by_categories.items():
            source_forms = english_plural_forms(key, entry)
            sources = [source_forms.get(category, source_forms.get("other", key)) for category in categories]
            protected = [protect(source) for source in sources]
            has_placeholders = any(item[1] for item in protected)
            if placeholder_mode == "without" and has_placeholders:
                continue
            if placeholder_mode == "only" and not has_placeholders:
                continue
            result = ollama_translate(
                model, active_locales, [item[0] for item in protected],
                plural_categories=categories,
            )
            for locale in active_locales:
                plural = {}
                for category, translated, (protected_source, placeholders) in zip(
                    categories, result[locale], protected
                ):
                    plural[category] = {"stringUnit": {
                        "state": "translated",
                        "value": restored_translation(
                            model, locale, protected_source, placeholders, translated
                        ),
                    }}
                localizations[locale] = {"variations": {"plural": plural}}
            write_catalog(path, data)
        print(f"{path.name}: plural {key}", flush=True)


def main() -> None:
    args = arguments()
    key_regex = re.compile(args.key_regex, re.IGNORECASE) if args.key_regex else None
    for path in CATALOGS:
        data = json.loads(path.read_text())
        if not args.plurals_only:
            translate_simple_units(
                path, data, args.model, args.locales, args.batch_size,
                args.replace, args.repair_copies, key_regex, args.start_offset,
                args.placeholder_mode,
            )
        translate_plurals(
            path, data, args.model, args.locales, args.replace, key_regex,
            args.placeholder_mode,
        )


if __name__ == "__main__":
    main()
