#!/usr/bin/env python3
import unittest

import validate_catalog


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
