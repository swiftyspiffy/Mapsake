#!/usr/bin/env python3
import unittest

import repair_catalog


class CatalogRepairTests(unittest.TestCase):
    def test_rejects_instruction_sized_expansion(self):
        self.assertTrue(repair_catalog.suspicious("Add to", "word " * 80))

    def test_human_reviewed_slavic_counts_keep_every_required_form(self):
        for (_, locale), forms in repair_catalog.HUMAN_REVIEWED_PLURALS.items():
            self.assertIn(locale, {"ru", "uk"})
            self.assertEqual(set(forms), {"one", "few", "many", "other"})
            self.assertNotEqual(forms["few"], forms["many"])
            self.assertTrue(all(value.count("%lld") == 1 for value in forms.values()))


if __name__ == "__main__":
    unittest.main()
