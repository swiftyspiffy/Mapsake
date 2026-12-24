#!/usr/bin/env python3
import unittest

import translate_catalog


class TranslationProtectionTests(unittest.TestCase):
    def test_printf_arguments_may_reorder_but_not_change_type_or_position(self):
        self.assertTrue(translate_catalog.placeholders_match(
            ["%@", "%lld"], ["%2$lld", "%1$@"]
        ))
        self.assertFalse(
            translate_catalog.placeholders_match(["%@", "%lld"], ["%@", "%@"])
        )

    def test_unindexed_reordered_arguments_are_safely_indexed(self):
        value = translate_catalog.restore(
            "%@에서 %lld개 더 많은 국가를 방문했습니다.", ["%lld", "%@"]
        )
        self.assertEqual(value, "%2$@에서 %1$lld개 더 많은 국가를 방문했습니다.")

    def test_dropped_count_at_phrase_edge_is_recovered(self):
        self.assertEqual(
            translate_catalog.restore_dropped_edge_arguments(
                "%lld screenshots", "Скриншоты", ["%lld"]
            ),
            "%lld Скриншоты",
        )

    def test_item_markers_prevent_batch_alignment_drift(self):
        self.assertEqual(
            translate_catalog.strip_item_marker("MAPSAKE_ITEM_4: Переклад", "MAPSAKE_ITEM_4"),
            "Переклад",
        )
        with self.assertRaises(ValueError):
            translate_catalog.strip_item_marker("MAPSAKE_ITEM_5: Переклад", "MAPSAKE_ITEM_4")
        with self.assertRaises(ValueError):
            translate_catalog.strip_item_marker("Переклад MAPSAKE_ITEM_4", "MAPSAKE_ITEM_4")

    def test_internal_markers_cannot_leak_even_when_printf_arguments_are_preserved(self):
        for value in ["%lld MAPSAKE_ARGUMENT_2", "%lld MAPSAKE_ITEM_0"]:
            with self.assertRaises(ValueError):
                translate_catalog.restore(value, ["%lld"])

    def test_percent_literals_cannot_be_dropped_or_left_as_invalid_format_characters(self):
        source = "%lld countries · %lld%%"
        self.assertIsNone(translate_catalog.restore_dropped_edge_arguments("%lld%%", "Prosenttia", ["%lld"]))
        for value in ["%1$lld maata · %2$lld %", "%1$lld maata · %2$lld"]:
            with self.assertRaises(ValueError):
                translate_catalog.restore(value, ["%lld", "%lld"], source=source)
        for value in ["%1$lld maata · %2$lld %%", "%1$lld か国 · %2$lld％"]:
            self.assertEqual(translate_catalog.restore(value, ["%lld", "%lld"], source=source), value)


if __name__ == "__main__":
    unittest.main()
