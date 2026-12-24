"""Wiring guards complement the real projection and Release UI tests."""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1] / "Mapsake/Mapsake"


class TerritoryInventoryWiring(unittest.TestCase):
    def test_inventory_projects_all_recorded_places(self):
        source = (ROOT / "Features/Atlas/PlacesBrowserView.swift").read_text()
        self.assertIn("CountryInventoryProjection.entries(", source)
        self.assertNotIn("counted.contains(iso)", source)
        self.assertIn('Text("Countries & Territories")', source)
        self.assertIn('"places.countSettings"', source)

    def test_count_changes_do_not_reaggregate_photo_days(self):
        source = (ROOT / "Features/Atlas/PlacesBrowserView.swift").read_text()
        self.assertNotIn(".onChange(of: appState.countSignature)", source)
        self.assertIn("if !hasLoadedVisitPresentation { refreshVisitPresentation() }", source)
        self.assertIn("appState.countryCounts(e.iso2)", source)

    def test_pdf_still_uses_counted_not_all_recorded_countries(self):
        source = (ROOT / "Features/Profile/ManageDataView.swift").read_text()
        self.assertIn("ProfileCountryListProjection.countryCodes(", source)


if __name__ == "__main__":
    unittest.main()
