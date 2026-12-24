import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location("selector", Path(__file__).with_name("select-benchmark-simulator.py"))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class SimulatorSelectionTests(unittest.TestCase):
    first = "11111111-1111-1111-1111-111111111111"
    second = "22222222-2222-2222-2222-222222222222"
    row = "    iPhone 17 Pro Max ({}) (Shutdown)\n"

    def test_exact_name_and_booted_or_shutdown(self):
        for state in ["Shutdown", "Booted"]:
            self.assertEqual(module.select(self.row.format(self.first).replace("Shutdown", state), "iPhone 17 Pro Max"), self.first)

    def test_duplicates_require_the_explicit_identity(self):
        listing = self.row.format(self.first) + self.row.format(self.second)
        with self.assertRaises(ValueError): module.select(listing, "iPhone 17 Pro Max")
        self.assertEqual(module.select(listing, "iPhone 17 Pro Max", self.second.lower()), self.second)

    def test_absent_unavailable_wrong_name_and_wrong_id_fail(self):
        for listing, name, identifier in [
            ("", "iPhone 17 Pro Max", ""),
            (self.row.format(self.first).replace("Shutdown", "unavailable, runtime missing"), "iPhone 17 Pro Max", ""),
            (self.row.format(self.first), "iPhone 17 Pro", ""),
            (self.row.format(self.first), "iPhone 17 Pro Max", self.second),
        ]:
            with self.assertRaises(ValueError): module.select(listing, name, identifier)


if __name__ == "__main__": unittest.main()
