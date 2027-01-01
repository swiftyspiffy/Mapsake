#!/usr/bin/env python3
import json
import unittest

import validate_catalog


class LocalizedCatalogTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.strings = json.loads(validate_catalog.CATALOGS[0].read_text())["strings"]
        cls.ko = {
            key: entry["localizations"]["ko"]["stringUnit"]["value"]
            for key, entry in cls.strings.items()
            if "stringUnit" in entry.get("localizations", {}).get("ko", {})
        }

    def test_translations_keep_distinct_actions_and_notices(self):
        for locale in validate_catalog.LOCALES:
            with self.subTest(locale=locale):
                def label(key):
                    return self.strings[key]["localizations"][locale]["stringUnit"]["value"]

                self.assertNotEqual(label("Rewind"), label("Undo"))
                self.assertNotEqual(label("Lived"), label("Visited"))
                self.assertNotEqual(label("Your Lived Passport"), label("Your Visited Passport"))
                self.assertNotEqual(label("Homes"), label("Collections").rstrip(".。"))
                self.assertNotIn(label("Ocean"), validate_catalog.LOCALES)
                self.assertNotEqual(label("Full number and chip data removed"), "G20")
                self.assertIn("iCloud", label("Full iCloud sync diagnostics included"))

    def test_korean_passport_rewind_is_playback(self):
        self.assertIn(self.ko["Rewind"], self.ko["Rewind your map"])
        self.assertIn("돌아보기", self.ko["Rewind"])
        self.assertIn("동영상", self.ko["Create a video of your Rewind"])
        self.assertIn("거주", self.ko["Lived"])
        self.assertNotEqual(self.ko["Your Lived Passport"], self.ko["Your Visited Passport"])
        for key in ("Pin section", "Unpin section", "Pinned"):
            self.assertIn("고정", self.ko[key])

    def test_diagnostic_and_passport_notices_keep_their_subject(self):
        # These notices previously received translations from adjacent catalog entries.
        self.assertIn("iCloud", self.ko["Full iCloud sync diagnostics included"])
        self.assertIn("여권 번호", self.ko["Full number and chip data removed"])
        notice = next(v for k, v in self.ko.items() if k.startswith("The performance snapshot includes"))
        for term in ("CPU", "사진", "여권", "포함되지 않"):
            self.assertIn(term, notice)


class CatalogPresentationTests(unittest.TestCase):
    def test_formatted_percent_signs_allow_escaped_or_fullwidth_output(self):
        self.assertFalse(validate_catalog.escaped_percents_match("%lld%%", "%lld%"))
        self.assertFalse(validate_catalog.escaped_percents_match("%lld%%", "%lld"))
        self.assertTrue(validate_catalog.escaped_percents_match("%lld%%", "%lld%%"))
        self.assertTrue(validate_catalog.escaped_percents_match("%lld%%", "%lld％"))
        self.assertTrue(validate_catalog.escaped_percents_match("100%", "100％"))

    def test_detects_raw_computed_ui_and_error_fallbacks(self):
        source = '''
        Text(status ?? "Working…")
        errorText = localizedError ?? "Something went wrong."
        Text(icon ?? "🏠")
        Text(message ?? "")
        '''
        self.assertEqual(
            validate_catalog.raw_presentation_fallbacks(source),
            ["Working…", "Something went wrong."],
        )

    def test_allows_explicitly_localized_computed_fallbacks(self):
        source = '''
        Text(status ?? String(localized: "Working…"))
        errorText = localizedError ?? String(localized: "Something went wrong.")
        '''
        self.assertEqual(validate_catalog.raw_presentation_fallbacks(source), [])


if __name__ == "__main__":
    unittest.main()
